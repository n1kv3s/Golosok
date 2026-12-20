import Foundation

// Only keep enough information to recognize the same player and item in memory.
struct PlaybackSnapshot {
    let bundleIdentifier: String?
    var processIdentifier: Int? = nil
    let parentApplicationBundleIdentifier: String?
    let title: String?
    let artist: String?
    let contentItemIdentifier: String?
    let uniqueIdentifier: String?
    let playing: Bool
    let elapsedTime: Double?

    var identifiable: Bool {
        (bundleIdentifier != nil || processIdentifier != nil) &&
        [title, contentItemIdentifier, uniqueIdentifier].contains { !($0 ?? "").isEmpty }
    }

    func matches(_ other: Self) -> Bool {
        guard bundleIdentifier == other.bundleIdentifier, processIdentifier == other.processIdentifier,
              parentApplicationBundleIdentifier == other.parentApplicationBundleIdentifier,
              title == other.title, artist == other.artist,
              uniqueIdentifier == other.uniqueIdentifier else { return false }
        // Some players replace the queue item ID when the playback rate changes.
        if playing != other.playing, let title, !title.isEmpty { return true }
        return identifiable && contentItemIdentifier == other.contentItemIdentifier
    }
}

protocol PlaybackControl {
    func snapshot() -> PlaybackSnapshot?
    func send(_ command: PlaybackCommand) -> Bool
}

enum PlaybackCommand: String { case play = "0", pause = "1" }

struct NowPlayingControl: PlaybackControl {
    let script: URL?
    let framework: URL?

    init(bundle: Bundle = .main) {
        script = bundle.url(forResource: "mediaremote-adapter", withExtension: "pl")
        framework = bundle.privateFrameworksURL?.appendingPathComponent("MediaRemoteAdapter.framework")
    }

    private func run(_ arguments: [String]) -> Data? {
        guard let script, let framework else { return nil }
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        task.arguments = [script.path, framework.path] + arguments
        let output = Pipe()
        task.standardOutput = output
        task.standardError = FileHandle.nullDevice
        task.standardInput = FileHandle.nullDevice
        do { try task.run() } catch { return nil }
        let timeout = DispatchWorkItem { if task.isRunning { task.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 2, execute: timeout)
        defer { timeout.cancel() }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        return task.terminationStatus == 0 ? data : nil
    }

    func snapshot() -> PlaybackSnapshot? {
        guard let data = run(["get", "--no-artwork", "--allow-missing-title"]) else { return nil }
        return Self.decode(data)
    }

    static func decode(_ data: Data) -> PlaybackSnapshot? {
        guard let fields = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let playing = fields["playing"] as? Bool else { return nil }
        func identifier(_ key: String) -> String? {
            fields[key] as? String ?? (fields[key] as? NSNumber)?.stringValue
        }
        return PlaybackSnapshot(bundleIdentifier: fields["bundleIdentifier"] as? String,
            processIdentifier: fields["processIdentifier"] as? Int,
            parentApplicationBundleIdentifier: fields["parentApplicationBundleIdentifier"] as? String,
            title: fields["title"] as? String, artist: fields["artist"] as? String,
            contentItemIdentifier: identifier("contentItemIdentifier"),
            uniqueIdentifier: identifier("uniqueIdentifier"), playing: playing,
            elapsedTime: (fields["elapsedTime"] as? NSNumber)?.doubleValue)
    }

    func send(_ command: PlaybackCommand) -> Bool {
        run(["send", command.rawValue]) != nil
    }
}

// Access exclusively on the recording media queue. Never toggle blindly.
final class PlaybackSession {
    private let control: PlaybackControl
    private var paused: PlaybackSnapshot?
    init(_ control: PlaybackControl) { self.control = control }

    func begin(stillRecording: () -> Bool) {
        guard paused == nil, stillRecording(), let before = control.snapshot(),
              before.playing, before.identifiable, stillRecording(),
              control.send(.pause) else { return }
        for delay in [0.0, 0.08, 0.16] {
            if delay > 0 { Thread.sleep(forTimeInterval: delay) }
            guard let after = control.snapshot() else { continue }
            guard before.matches(after) else { return }
            if !after.playing {
                paused = after
                return
            }
        }
    }

    func end() {
        guard let original = paused else { return }
        paused = nil
        guard let current = control.snapshot(), !current.playing, original.matches(current) else { return }
        if let a = original.elapsedTime, let b = current.elapsedTime, abs(a - b) > 1 { return }
        _ = control.send(.play)
    }
}

final class RecordingMedia: @unchecked Sendable {
    static let shared = RecordingMedia()
    private let queue = DispatchQueue(label: "dev.n1kv3s.Golosok.playback", qos: .userInitiated)
    private let session = PlaybackSession(NowPlayingControl())
    private let lock = NSLock()
    private var generation = 0

    func begin() {
        let id = lock.withLock { generation += 1; return generation }
        queue.async { [self] in
            session.begin { lock.withLock { generation == id } }
        }
    }

    func end() {
        lock.withLock { generation += 1 }
        queue.async { [self] in session.end() }
    }

    func finishBeforeExit() {
        end()
        let done = DispatchSemaphore(value: 0)
        queue.async { done.signal() }
        _ = done.wait(timeout: .now() + 2)
    }
}
