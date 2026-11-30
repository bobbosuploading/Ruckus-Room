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

    private let submixer = AVAudioMixerNode()
    /// A touch of room sound so it doesn't sound like an old game console.
    private let reverb = AVAudioUnitReverb()

    init(voiceCount: Int = 6) {
        format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!
        engine.attach(submixer)
        engine.attach(reverb)
        reverb.loadFactoryPreset(.mediumRoom)
        reverb.wetDryMix = 20
        engine.connect(submixer, to: reverb, format: nil)
        engine.connect(reverb, to: engine.mainMixerNode, format: nil)
        for _ in 0..<voiceCount {
            let node = AVAudioPlayerNode()
            engine.attach(node)
            engine.connect(node, to: submixer, format: format)
            voices.append(node)
        }
        engine.mainMixerNode.outputVolume = 0.7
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
            // A bright "bloop": a plucked note with a bell an octave up.
            let f = Self.frequency(for: color)
            playBuffer("buzz-\(color.rawValue)") { $0.render([
                Note(start: 0, duration: 0.3, frequency: f * 0.94, endFrequency: f, timbre: .pluck, volume: 0.5),
                Note(start: 0, duration: 0.35, frequency: f * 2, timbre: .bell, volume: 0.12),
            ]) }
        case .lockIn:
            // A little bubble pop.
            playBuffer("lockIn") { $0.render([
                Note(start: 0, duration: 0.08, frequency: 700, endFrequency: 1400, timbre: .pop, volume: 0.3),
            ]) }
        case .correct:
            // "Ding-ding-ding-DING!" on bells, over a warm chord.
            playBuffer("correct") { $0.render([
                Note(start: 0.00, duration: 0.3, frequency: 1046.50, timbre: .bell, volume: 0.28),
                Note(start: 0.08, duration: 0.3, frequency: 1318.51, timbre: .bell, volume: 0.28),
                Note(start: 0.16, duration: 0.3, frequency: 1567.98, timbre: .bell, volume: 0.28),
                Note(start: 0.24, duration: 0.9, frequency: 2093.00, timbre: .bell, volume: 0.32),
                Note(start: 0.24, duration: 0.7, frequency: 523.25, timbre: .pluck, volume: 0.2),
                Note(start: 0.24, duration: 0.7, frequency: 659.25, timbre: .pluck, volume: 0.2),
                Note(start: 0.24, duration: 0.7, frequency: 783.99, timbre: .pluck, volume: 0.2),
            ]) }
        case .wrong:
            // Sad trombone: three steps down and a wobbly last note.
            playBuffer("wrong") { $0.render([
                Note(start: 0.00, duration: 0.30, frequency: 196.00, timbre: .brass, volume: 0.4),
                Note(start: 0.32, duration: 0.30, frequency: 185.00, timbre: .brass, volume: 0.4),
                Note(start: 0.64, duration: 0.30, frequency: 174.61, timbre: .brass, volume: 0.4),
                Note(start: 0.96, duration: 0.90, frequency: 164.81, timbre: .wobblyBrass, volume: 0.42),
            ]) }
        case .timeUp:
            // Slide whistle down, then a bonk.
            playBuffer("timeUp") { $0.render([
                Note(start: 0, duration: 0.6, frequency: 1400, endFrequency: 350, timbre: .whistle, volume: 0.3),
                Note(start: 0.62, duration: 0.18, frequency: 200, endFrequency: 90, timbre: .pop, volume: 0.55),
            ]) }
        case .gameOver:
            // Brass fanfare ending on a big chord with a bell on top.
            playBuffer("gameOver") { $0.render([
                Note(start: 0.00, duration: 0.15, frequency: 392.00, timbre: .brass, volume: 0.35),
                Note(start: 0.17, duration: 0.15, frequency: 523.25, timbre: .brass, volume: 0.35),
                Note(start: 0.34, duration: 0.15, frequency: 659.25, timbre: .brass, volume: 0.35),
                Note(start: 0.51, duration: 0.35, frequency: 783.99, timbre: .brass, volume: 0.35),
                Note(start: 0.90, duration: 0.15, frequency: 659.25, timbre: .brass, volume: 0.35),
                Note(start: 1.07, duration: 1.10, frequency: 783.99, timbre: .brass, volume: 0.35),
                Note(start: 1.07, duration: 1.10, frequency: 261.63, timbre: .brass, volume: 0.2),
                Note(start: 1.07, duration: 1.10, frequency: 329.63, timbre: .brass, volume: 0.2),
                Note(start: 1.07, duration: 1.10, frequency: 392.00, timbre: .brass, volume: 0.2),
                Note(start: 1.07, duration: 1.20, frequency: 2093.00, timbre: .bell, volume: 0.2),
            ]) }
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

    enum Timbre {
        /// FM bell: bright, rings out.
        case bell
        /// Plucked, marimba-like.
        case pluck
        /// Brassy horn with a soft attack and a little vibrato.
        case brass
        /// Brass with a wide comic wobble.
        case wobblyBrass
        /// Slide whistle.
        case whistle
        /// Short pop or bonk (use a pitch sweep).
        case pop
    }

    struct Note {
        var start: Double
        var duration: Double
        var frequency: Double
        /// Glides to this pitch over the note.
        var endFrequency: Double?
        var timbre: Timbre
        var volume: Double = 0.4
    }

    /// Mixes notes into one buffer. Phase is accumulated per sample so pitch glides stay smooth.
    private func render(_ notes: [Note]) -> AVAudioPCMBuffer {
        let rate = format.sampleRate
        let total = (notes.map { $0.start + $0.duration }.max() ?? 0) + 0.05
        let frames = AVAudioFrameCount(total * rate)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
        buffer.frameLength = frames
        let out = buffer.floatChannelData![0]
        for i in 0..<Int(frames) { out[i] = 0 }

        for note in notes {
            let first = Int(note.start * rate)
            let count = min(Int(note.duration * rate), Int(frames) - first)
            guard count > 0 else { continue }
            var phase = 0.0, modPhase = 0.0, vibratoPhase = 0.0
            for i in 0..<count {
                let t = Double(i) / rate
                let progress = Double(i) / Double(count)
                var f = note.frequency
                if let end = note.endFrequency {
                    f = note.frequency * pow(end / note.frequency, progress) // exponential glide
                }
                // Vibrato for horns and whistles, starting after the attack.
                let (vibratoRate, vibratoDepth): (Double, Double) = switch note.timbre {
                case .brass: (5.5, t > 0.12 ? 0.006 : 0)
                case .wobblyBrass: (6.5, t > 0.1 ? 0.03 : 0)
                case .whistle: (7, 0.02)
                default: (0, 0)
                }
                vibratoPhase += 2 * .pi * vibratoRate / rate
                f *= 1 + vibratoDepth * sin(vibratoPhase)
                phase += 2 * .pi * f / rate

                var sample: Double
                var envelope: Double
                switch note.timbre {
                case .bell:
                    modPhase += 2 * .pi * f * 3.5 / rate
                    sample = sin(phase + 3 * exp(-t * 6) * sin(modPhase))
                    envelope = min(1, t / 0.003) * exp(-t * 3.5)
                case .pluck:
                    modPhase += 2 * .pi * f / rate
                    sample = sin(phase + 2 * exp(-t * 18) * sin(modPhase))
                    envelope = min(1, t / 0.002) * exp(-t * 8)
                case .brass, .wobblyBrass:
                    // Brighter as it swells, like a real horn.
                    let attack = min(1, t / 0.03)
                    sample = 0
                    for n in 1...8 {
                        let amplitude = pow(1.0 / Double(n), 1.6 - 0.6 * attack)
                        sample += amplitude * sin(phase * Double(n))
                    }
                    sample /= 1.8
                    envelope = attack * (0.85 + 0.15 * exp(-t * 8))
                case .whistle:
                    sample = sin(phase) + 0.08 * sin(2 * phase)
                    envelope = min(1, t / 0.02)
                case .pop:
                    sample = sin(phase)
                    envelope = min(1, t / 0.001) * exp(-t * 30)
                }
                // Short fade at the end of every note, so nothing clicks.
                let remaining = Double(count - i) / rate
                envelope *= min(1, remaining / 0.02)
                out[first + i] += Float(note.volume * envelope * sample)
            }
        }
        // Soft clip in case several notes stack up.
        for i in 0..<Int(frames) { out[i] = Float(tanh(Double(out[i]))) }
        return buffer
    }
}
