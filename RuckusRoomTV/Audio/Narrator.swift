@preconcurrency import AVFoundation
import RuckusCore

/// Reads trivia questions aloud on the TV with Apple's built-in speech voices
/// (`AVSpeechSynthesizer`). Apps can't use Siri's own voice, so this picks the best English
/// voices installed on the Apple TV, and lets the room pick a voice and a style. Better voices
/// can be downloaded on the TV (Settings > Accessibility > VoiceOver > Voice); the best
/// installed ones are listed first.
///
/// Speech mixes with the game sounds through the app's ambient audio session. Lobby music is
/// already off during trivia, so there's nothing to duck.
@MainActor
final class Narrator: NSObject {
    /// How the voice delivers its lines: speed and pitch on top of the chosen voice.
    enum Style: String, CaseIterable {
        case normal, lively, slow

        var name: String {
            switch self {
            case .normal: "Normal"
            case .lively: "Lively"
            case .slow: "Slow and clear"
            }
        }

        var next: Style {
            let all = Style.allCases
            return all[((all.firstIndex(of: self) ?? 0) + 1) % all.count]
        }

        // Small changes only: pushing a voice's pitch or speed far from its own is what makes
        // it sound robotic.
        var rate: Float {
            switch self {
            case .normal: AVSpeechUtteranceDefaultSpeechRate
            case .lively: AVSpeechUtteranceDefaultSpeechRate * 1.05
            case .slow: AVSpeechUtteranceDefaultSpeechRate * 0.9
            }
        }

        var pitch: Float {
            switch self {
            case .normal: 1.0
            case .lively: 1.06
            case .slow: 1.0
            }
        }
    }

    /// A voice the room can pick, e.g. "Ava (US)".
    struct Voice: Equatable {
        let identifier: String
        let name: String
    }

    /// Up to six English voices, best quality first, preferring the TV's own accent. Novelty
    /// voices (whispers, robots) and Personal Voice are left out.
    static let voices: [Voice] = {
        let preferred = AVSpeechSynthesisVoice.currentLanguageCode().hasPrefix("en")
            ? AVSpeechSynthesisVoice.currentLanguageCode()
            : "en-US"
        let english = AVSpeechSynthesisVoice.speechVoices().filter {
            $0.language.hasPrefix("en")
                && !$0.voiceTraits.contains(.isNoveltyVoice)
                && !$0.voiceTraits.contains(.isPersonalVoice)
        }
        let sorted = english.sorted { a, b in
            if a.quality != b.quality { return a.quality.rawValue > b.quality.rawValue }
            if (a.language == preferred) != (b.language == preferred) { return a.language == preferred }
            return a.name < b.name
        }
        var seen = Set<String>()
        var picked: [Voice] = []
        for voice in sorted where picked.count < 6 {
            // One entry per name and accent, keeping its best quality.
            let key = "\(voice.name)|\(voice.language)"
            guard seen.insert(key).inserted else { continue }
            let region = voice.language.split(separator: "-").last.map(String.init) ?? voice.language
            picked.append(Voice(identifier: voice.identifier, name: "\(voice.name) (\(region))"))
        }
        return picked
    }()

    var isAvailable: Bool { !Self.voices.isEmpty }

    /// The voice to use: the saved one if it's still installed, otherwise the best one.
    static func voice(for identifier: String?) -> Voice? {
        voices.first { $0.identifier == identifier } ?? voices.first
    }

    private let synthesizer = AVSpeechSynthesizer()
    private var current: ObjectIdentifier?
    private var onFinish: (() -> Void)?
    private var isPaused = false

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    /// Says `text`, replacing anything still being said. `onFinish` runs when it's all been
    /// said (not when it's stopped). Returns false when there's no voice to speak with.
    @discardableResult
    func speak(_ text: String, voice identifier: String?, style: Style, delay: TimeInterval = 0, then onFinish: (() -> Void)? = nil) -> Bool {
        stop()
        guard let voice = Self.voice(for: identifier), let speechVoice = AVSpeechSynthesisVoice(identifier: voice.identifier) else {
            return false
        }
        // SSML adds natural pauses between sentences and answer choices; plain text if a
        // voice can't take it.
        let utterance = AVSpeechUtterance(ssmlRepresentation: SpeechMarkup.ssml(text)) ?? AVSpeechUtterance(string: text)
        utterance.voice = speechVoice
        utterance.rate = style.rate
        utterance.pitchMultiplier = style.pitch
        utterance.preUtteranceDelay = delay
        current = ObjectIdentifier(utterance)
        self.onFinish = onFinish
        synthesizer.speak(utterance)
        return true
    }

    /// Follows the game's pause. Safe to call every tick.
    func setPaused(_ paused: Bool) {
        guard paused != isPaused else { return }
        isPaused = paused
        if paused {
            synthesizer.pauseSpeaking(at: .word)
        } else {
            synthesizer.continueSpeaking()
        }
    }

    func stop() {
        current = nil
        onFinish = nil
        isPaused = false
        if synthesizer.isSpeaking || synthesizer.isPaused {
            synthesizer.stopSpeaking(at: .immediate)
        }
    }

    private func didFinish(_ id: ObjectIdentifier) {
        guard id == current else { return }
        current = nil
        let finish = onFinish
        onFinish = nil
        finish?()
    }
}

extension Narrator: AVSpeechSynthesizerDelegate {
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor in self.didFinish(id) }
    }
}
