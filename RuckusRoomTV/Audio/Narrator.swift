@preconcurrency import AVFoundation
import RuckusCore

/// Reads trivia questions aloud on the TV with Apple's built-in speech voices
/// (`AVSpeechSynthesizer`). Apps can't use Siri's own voice, so this picks the best English
/// voices installed on the Apple TV, and lets the room pick a voice and a style.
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

        /// Speed relative to Apple's default. Normal sits a touch under the default, which
        /// rushes on the TV's speakers; small changes only, since big ones sound synthetic.
        var rate: Float {
            switch self {
            case .normal: AVSpeechUtteranceDefaultSpeechRate * 0.96
            case .lively: AVSpeechUtteranceDefaultSpeechRate * 1.04
            case .slow: AVSpeechUtteranceDefaultSpeechRate * 0.86
            }
        }

        /// Pitch stays close to 1: anything past about 1.1 is what makes a voice sound robotic.
        var pitch: Float {
            switch self {
            case .normal: 1.0
            case .lively: 1.07
            case .slow: 0.98
            }
        }

        /// The beat between the question and its answers.
        var pause: TimeInterval {
            switch self {
            case .normal: 0.45
            case .lively: 0.3
            case .slow: 0.7
            }
        }
    }

    /// A voice the room can pick, e.g. "Ava (US, Premium)".
    struct Voice: Equatable {
        let identifier: String
        let name: String
        let quality: AVSpeechSynthesisVoiceQuality

        /// Premium and Enhanced voices are the natural-sounding downloads; the default ones are
        /// the small, flatter voices every Apple TV ships with.
        var isNatural: Bool { quality == .enhanced || quality == .premium }
    }

    /// Up to six English voices, most natural first, preferring the TV's own accent. Novelty
    /// voices (whispers, robots), the old Eloquence voices (Eddy, Flo, Grandpa…), and Personal
    /// Voice are left out. Premium and Enhanced voices only show up once they've been
    /// downloaded in the Apple TV's Settings (see `docs/NARRATOR_VOICES.md`).
    static let voices: [Voice] = {
        let preferred = AVSpeechSynthesisVoice.currentLanguageCode().hasPrefix("en")
            ? AVSpeechSynthesisVoice.currentLanguageCode()
            : "en-US"
        let english = AVSpeechSynthesisVoice.speechVoices().filter {
            $0.language.hasPrefix("en")
                && !$0.voiceTraits.contains(.isNoveltyVoice)
                && !$0.voiceTraits.contains(.isPersonalVoice)
        }
        // The Eloquence voices sound the most robotic; keep them only if they're all there is.
        let modern = english.filter { !$0.identifier.contains(".eloquence.") }
        let candidates = modern.isEmpty ? english : modern
        let sorted = candidates.sorted { a, b in
            if a.quality != b.quality { return Narrator.rank(a.quality) > Narrator.rank(b.quality) }
            if (a.language == preferred) != (b.language == preferred) { return a.language == preferred }
            if Narrator.favorites.contains(a.name) != Narrator.favorites.contains(b.name) { return Narrator.favorites.contains(a.name) }
            return a.name < b.name
        }
        var seen = Set<String>()
        var picked: [Voice] = []
        for voice in sorted where picked.count < 6 {
            // One entry per name and accent, keeping its best quality.
            let key = "\(voice.name)|\(voice.language)"
            guard seen.insert(key).inserted else { continue }
            let region = voice.language.split(separator: "-").last.map(String.init) ?? voice.language
            let label = switch voice.quality {
            case .premium: "\(region), Premium"
            case .enhanced: "\(region), Enhanced"
            default: region
            }
            picked.append(Voice(identifier: voice.identifier, name: "\(voice.name) (\(label))", quality: voice.quality))
        }
        return picked
    }()

    /// Voices that sound most like a person when two voices share a quality level.
    private static let favorites: Set<String> = ["Ava", "Zoe", "Evan", "Nathan", "Joelle", "Noelle", "Samantha", "Allison", "Tom", "Serena", "Jamie", "Matilda", "Lee"]

    private static func rank(_ quality: AVSpeechSynthesisVoiceQuality) -> Int {
        switch quality {
        case .premium: 3
        case .enhanced: 2
        default: 1
        }
    }

    /// True when the TV only has the small built-in voices, so the setup screen can say how to
    /// download a better one.
    static var onlyBasicVoices: Bool { !voices.isEmpty && !voices.contains(where: \.isNatural) }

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
        speak([text], voice: identifier, style: style, delay: delay, then: onFinish)
    }

    /// Says each part in turn with a short beat between them (the style's pause), which sounds
    /// far less mechanical than one long run-on sentence. `onFinish` runs after the last part.
    @discardableResult
    func speak(_ parts: [String], voice identifier: String?, style: Style, delay: TimeInterval = 0, then onFinish: (() -> Void)? = nil) -> Bool {
        stop()
        let parts = parts.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard !parts.isEmpty, let voice = Self.voice(for: identifier), let speechVoice = AVSpeechSynthesisVoice(identifier: voice.identifier) else {
            return false
        }
        var last: AVSpeechUtterance?
        for (index, part) in parts.enumerated() {
            let utterance = AVSpeechUtterance(string: part)
            utterance.voice = speechVoice
            utterance.rate = style.rate
            utterance.pitchMultiplier = style.pitch
            utterance.preUtteranceDelay = index == 0 ? delay : 0
            utterance.postUtteranceDelay = index == parts.count - 1 ? 0 : style.pause
            synthesizer.speak(utterance)
            last = utterance
        }
        current = last.map(ObjectIdentifier.init)
        self.onFinish = onFinish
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
