import Foundation

enum ParagraphMode: String, Hashable {
    case continuous, singleLineBreak, blankLine

    static let key = "dictation.paragraphMode"
    static let legacyKey = "dictation.automaticParagraphs"

    static func load(_ defaults: UserDefaults = .standard) -> Self {
        if let value = defaults.string(forKey: key), let mode = Self(rawValue: value) {
            return mode
        }
        return defaults.bool(forKey: legacyKey) ? .blankLine : .continuous
    }
}

struct TextFormatter {
    static func dictation(_ text: String, mode: ParagraphMode) -> String {
        if mode == .blankLine { return formatIntoParagraphs(text) }
        let clean = text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        return mode == .continuous ? clean : formatIntoParagraphs(clean, separator: "\n")
    }

    static func formatIntoParagraphs(_ text: String, separator: String = "\n\n") -> String {
        guard !text.isEmpty else { return text }
        
        var sentences: [String] = []
        var currentSentence = ""
        
        let chars = Array(text)
        var i = 0
        
        while i < chars.count {
            let char = chars[i]
            currentSentence.append(char)
            
            if char == "." || char == "!" || char == "?" {
                while i + 1 < chars.count && (chars[i + 1] == "»" || chars[i + 1] == "\"" || chars[i + 1] == "”" || chars[i + 1] == "’") {
                    i += 1
                    currentSentence.append(chars[i])
                }
                
                if i + 1 < chars.count && chars[i + 1].isWhitespace {
                    var nextIdx = i + 1
                    while nextIdx < chars.count && chars[nextIdx].isWhitespace {
                        nextIdx += 1
                    }
                    
                    if nextIdx < chars.count {
                        let nextChar = chars[nextIdx]
                        if nextChar.isUppercase || nextChar == "—" || nextChar == "–" || nextChar == "«" || nextChar == "\"" {
                            let trimmed = currentSentence.trimmingCharacters(in: .whitespaces)
                            if !trimmed.isEmpty { sentences.append(trimmed) }
                            currentSentence = ""
                        }
                    }
                }
            }
            i += 1
        }
        
        let lastTrimmed = currentSentence.trimmingCharacters(in: .whitespaces)
        if !lastTrimmed.isEmpty {
            sentences.append(lastTrimmed)
        }
        
        var paragraphs: [String] = []
        var currentParagraph: [String] = []
        
        for sentence in sentences {
            let isDialogue = sentence.hasPrefix("—") || sentence.hasPrefix("–") || sentence.hasPrefix("«—") || sentence.contains("— «")
            
            if (isDialogue && !currentParagraph.isEmpty) || currentParagraph.count >= 3 {
                paragraphs.append(currentParagraph.joined(separator: " "))
                currentParagraph = []
            }
            
            currentParagraph.append(sentence)
        }
        
        if !currentParagraph.isEmpty {
            paragraphs.append(currentParagraph.joined(separator: " "))
        }
        
        return paragraphs.joined(separator: separator)
    }
}
