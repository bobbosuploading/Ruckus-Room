@preconcurrency import AVFoundation
import RuckusCore

/// Plays short synthesized sounds on the TV, so there are no sound files to source or license.
/// Each player color buzzes at its own pitch (a pentatonic scale, so any mix sounds fine).
///
/// TVs often play sound a little late (audio processing, soundbars), so sounds are only
/// feedback: nothing is ever judged by when a sound played.
@MainActor
final class TonePlayer {
    private let engine = AVAudioEngine()
    private let format: AVAudioFormat
    /// A few voices so quick sounds from several players overlap instead of queueing.
    private var voices: [AVAudioPlayerNode] = []
    private var nextVoice = 0
    private var buffers: [String: AVAudioPCMBuffer] = [:]
    private var isRunning = false

    init(voiceCount: Int = 4) {
        format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!
        for _ in 0..<voiceCount {
            let node = AVAudioPlayerNode()
            engine.attach(node)
            engine.connect(node, to: engine.mainMixerNode, format: format)
            voices.append(node)
        }
        engine.mainMixerNode.outputVolume = 0.6
    }

    /// C5 D5 E5 G5 A5 C6 D6 E6, in `PlayerColor.allCases` order.
    static func frequency(for color: PlayerColor) -> Double {
        let notes = [523.25, 587.33, 659.25, 783.99, 880.00, 1046.50, 1174.66, 1318.51]
        let index = PlayerColor.allCases.firstIndex(of: color) ?? 0
        return notes[index % notes.count]
    }

    func play(_ sound: GameSound) {
        switch sound {
        case .buzz(let color):
            playBuffer("buzz-\(color.rawValue)") { $0.notes([(Self.frequency(for: color), 0.18)], decay: 22) }
        case .lockIn:
            playBuffer("lockIn") { $0.notes([(1568, 0.06)], decay: 60, volume: 0.25) }
        case .correct:
            // Rising C-E-G-C.
            playBuffer("correct") { $0.notes([(523.25, 0.09), (659.25, 0.09), (783.99, 0.09), (1046.5, 0.28)], decay: 9) }
        case .wrong:
            // Two low, buzzy steps down.
            playBuffer("wrong") { $0.notes([(233.08, 0.18), (174.61, 0.36)], decay: 5, harmonics: [1, 0.5, 0.33, 0.25]) }
        case .timeUp:
            playBuffer("timeUp") { $0.notes([(880, 0.1), (0, 0.05), (880, 0.1), (0, 0.05), (659.25, 0.3)], decay: 8) }
        case .gameOver:
            playBuffer("gameOver") {
                $0.notes([(392, 0.12), (523.25, 0.12), (659.25, 0.12), (783.99, 0.24), (659.25, 0.12), (783.99, 0.5)], decay: 4)
            }
        }
    }

    func playBuzz(for color: PlayerColor) {
        play(.buzz(color))
    }

    private func playBuffer(_ key: String, make: (TonePlayer) -> AVAudioPCMBuffer) {
        guard startIfNeeded() else { return }
        let buffer = buffers[key] ?? make(self)
        buffers[key] = buffer
        let voice = voices[nextVoice]
        nextVoice = (nextVoice + 1) % voices.count
        voice.stop()
        voice.scheduleBuffer(buffer, at: nil)
        voice.play()
    }

    private func startIfNeeded() -> Bool {
        if isRunning, engine.isRunning { return true }
        do {
            // Ambient: mixes with other audio and respects the TV's volume.
            try AVAudioSession.sharedInstance().setCategory(.ambient)
            try AVAudioSession.sharedInstance().setActive(true)
            try engine.start()
            isRunning = true
        } catch {
            print("[TonePlayer] Couldn't start audio: \(error)")
            isRunning = false
        }
        return isRunning
    }

    /// A sequence of notes (frequency 0 = rest). Each note gets a fast attack and an
    /// exponential decay; `harmonics` are relative amplitudes of overtones 1, 2, 3…
    private func notes(
        _ notes: [(frequency: Double, duration: Double)],
        decay: Double,
        harmonics: [Double] = [1, 0.3],
        volume: Double = 0.5
    ) -> AVAudioPCMBuffer {
        let sampleRate = format.sampleRate
        let total = notes.reduce(0) { $0 + $1.duration }
        let frames = AVAudioFrameCount(total * sampleRate)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
        buffer.frameLength = frames
        let samples = buffer.floatChannelData![0]
        let attack = 0.005 * sampleRate
        let norm = harmonics.reduce(0, +)
        var offset = 0
        for note in notes {
            let count = min(Int(note.duration * sampleRate), Int(frames) - offset)
            for i in 0..<max(0, count) {
                var value = 0.0
                if note.frequency > 0 {
                    let t = Double(i) / sampleRate
                    let envelope = min(1, Double(i) / attack) * exp(-t * decay)
                    var wave = 0.0
                    for (n, amplitude) in harmonics.enumerated() {
                        wave += amplitude * sin(2 * .pi * note.frequency * Double(n + 1) * t)
                    }
                    value = volume * envelope * wave / norm
                }
                samples[offset + i] = Float(value)
            }
            offset += max(0, count)
        }
        return buffer
    }
}
