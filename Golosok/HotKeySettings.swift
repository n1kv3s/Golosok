import SwiftUI
@preconcurrency import AppKit
import Carbon
import Observation

struct CancelShortcut: Codable, Equatable {
    let code: UInt32
    let mods: UInt32
    static let key = "hotkey.cancel"
    static func load(_ defaults: UserDefaults = .standard) -> Self? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(Self.self, from: $0) }
    }
}

@MainActor
@Observable
final class HotKeySettings {
    static let shared = HotKeySettings()

    var mode: HotKeyMode {
        didSet { NativeHotKeyManager.shared.mode = mode }
    }
    var hotKeyName: String = ""
    var isCapturing = false
    var isTaken = false

    var cancelTaken = false
    var capturingCancel = false
    var cancelShortcut = CancelShortcut.load() {
        didSet {
            if let cancelShortcut {
                UserDefaults.standard.set(try? JSONEncoder().encode(cancelShortcut), forKey: CancelShortcut.key)
            } else {
                UserDefaults.standard.removeObject(forKey: CancelShortcut.key)
            }
            cancelTaken = false
        }
    }

    private var monitor: Any?

    private init() {
        mode = NativeHotKeyManager.shared.mode
        hotKeyName = NativeHotKeyManager.shared.displayName()
    }

    func refreshName() {
        hotKeyName = NativeHotKeyManager.shared.displayName()
    }

    func reset() {
        _ = NativeHotKeyManager.shared.setHotKey(keyCode: 49, modifiers: UInt32(optionKey))
        refreshName()
    }

    func beginCapture(cancel: Bool = false) {
        guard monitor == nil, !NativeHotKeyManager.shared.cancelArmed else { return }
        capturingCancel = cancel
        cancelTaken = false
        isCapturing = !cancel
        isTaken = false
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            let keyCode = UInt32(event.keyCode)
            let modifiers = self.carbonModifiers(from: event.modifierFlags)
            // NSEvent local monitors fire on the main run loop, so only
            // Sendable primitives cross the isolation boundary.
            let consume = MainActor.assumeIsolated {
                self.handleCaptureEvent(keyCode: keyCode, modifiers: modifiers, isEscape: event.keyCode == 53)
            }
            return consume ? nil : event
        }
    }

    /// - Returns: `true` if the event was consumed as a new hotkey.
    private func handleCaptureEvent(keyCode: UInt32, modifiers: UInt32?, isEscape: Bool) -> Bool {
        if capturingCancel {
            let shortcut = CancelShortcut(code: keyCode, mods: modifiers ?? 0)
            if NativeHotKeyManager.shared.available(shortcut) {
                cancelShortcut = shortcut
            } else {
                cancelTaken = true
            }
            endCapture()
            return true
        }
        if isEscape {
            endCapture()
            return false
        }
        guard let carbon = modifiers else { return false }
        guard cancelShortcut != CancelShortcut(code: keyCode, mods: carbon) else {
            isTaken = true
            endCapture()
            return true
        }
        let succeeded = sameAsCurrent(keyCode: keyCode, carbon: carbon)
            || NativeHotKeyManager.shared.setHotKey(keyCode: keyCode, modifiers: carbon)
        isTaken = !succeeded
        if succeeded { refreshName() }
        endCapture()
        return succeeded
    }

    private func sameAsCurrent(keyCode: UInt32, carbon: UInt32) -> Bool {
        NativeHotKeyManager.shared.keyCode == keyCode && NativeHotKeyManager.shared.modifierFlags == carbon
    }

    private nonisolated func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32? {
        let allowed: NSEvent.ModifierFlags = [.command, .option, .control, .shift]
        let mods = flags.intersection(allowed)
        guard !mods.isEmpty else { return nil }
        var value: UInt32 = 0
        if mods.contains(.control) { value |= UInt32(controlKey) }
        if mods.contains(.option) { value |= UInt32(optionKey) }
        if mods.contains(.shift) { value |= UInt32(shiftKey) }
        if mods.contains(.command) { value |= UInt32(cmdKey) }
        return value
    }

    func endCapture() {
        if let m = monitor { NSEvent.removeMonitor(m); monitor = nil }
        capturingCancel = false
        isCapturing = false
    }
}
