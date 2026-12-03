import Foundation

/// Turns a line for the TV's narrator into SSML with short pauses, which makes Apple's
/// speech voices sound much less flat: a breath after each sentence and a beat between
/// answer choices ("Paris, … London, … or Rome?") instead of reading straight through.
public enum SpeechMarkup {
    /// Pause after a sentence (". ", "? ", "! ").
    public static let sentenceBreak = 450
    /// Pause after a comma (between answer choices).
    public static let commaBreak = 220

    public static func ssml(_ text: String) -> String {
        var out = ""
        let chars = Array(text)
        for (index, char) in chars.enumerated() {
            out += escape(char)
            let nextIsSpace = index + 1 < chars.count && chars[index + 1].isWhitespace
            guard nextIsSpace else { continue }
            switch char {
            case ".", "?", "!": out += "<break time=\"\(sentenceBreak)ms\"/>"
            case ",", ";", ":": out += "<break time=\"\(commaBreak)ms\"/>"
            default: break
            }
        }
        return "<speak>\(out)</speak>"
    }

    private static func escape(_ char: Character) -> String {
        switch char {
        case "&": "&amp;"
        case "<": "&lt;"
        case ">": "&gt;"
        case "\"": "&quot;"
        case "'": "&apos;"
        default: String(char)
        }
    }
}
