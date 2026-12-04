@preconcurrency import AVFoundation
import RuckusCore

/// Plays short synthesized sounds and the lobby music on the TV, so there are no sound files
/// to source or license. Each player color buzzes at its own pitch (a pentatonic scale, so
/// any mix sounds fine).
///
/// TVs often play sound a little late (audio processing, soundbars), so sounds are only
/// feedback: nothing is ever judged by when a sound played.
@MainActor
final class TonePlayer {
    typealias Note = Synth.Note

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

    /// Background loops, rendered once each the first time they're wanted.
    enum MusicTrack: Sendable {
        /// Laid-back groove for the lobby and game setup.
        case lobby
        /// Bouncy, faster loop for board games (Pachisi).
        case boardGame

        /// Volume relative to the game sounds: background, not a party playlist. The board
        /// game loop sits a little lower so dice and knockouts cut through.
        var volume: Float {
            switch self {
            case .lobby: 0.3
            case .boardGame: 0.24
            }
        }
    }

    /// Music gets its own voice, kept well under the game sounds and conversation.
    private let musicNode = AVAudioPlayerNode()
    private var musicBuffers: [MusicTrack: AVAudioPCMBuffer] = [:]
    private var renderingMusic: Set<MusicTrack> = []
    /// The loop that should be playing (nil for silence).
    private var wantedTrack: MusicTrack?
    /// The loop scheduled on `musicNode`.
    private var playingTrack: MusicTrack?
    private var musicFade: Task<Void, Never>?

    init(voiceCount: Int = 6) {
        format = AVAudioFormat(standardFormatWithSampleRate: Synth.sampleRate, channels: 1)!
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
        engine.attach(musicNode)
        engine.connect(musicNode, to: engine.mainMixerNode, format: format)
        musicNode.volume = 0
        engine.mainMixerNode.outputVolume = 0.7
    }

    /// C5 D5 E5 G5 A5 C6 D6 E6, then G4 A4 E4 D4 for the build-13 colors (below, not shriller),
    /// in `PlayerColor.allCases` order. Every player's buzz is a different note.
    static func frequency(for color: PlayerColor) -> Double {
        let notes = [523.25, 587.33, 659.25, 783.99, 880.00, 1046.50, 1174.66, 1318.51, 392.00, 440.00, 329.63, 293.66]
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
        case .diceRoll:
            // Dice rattling in a cup, tumbling across the table, and settling: wood clicks
            // that slow down, with a little shaker grit and a final thunk.
            playBuffer("diceRoll") { player in
                var notes: [Note] = []
                var t = 0.0
                var gap = 0.035
                let pitches = [1900.0, 1500, 2300, 1700, 2100, 1300, 2500, 1600]
                for i in 0..<16 {
                    notes.append(Note(start: t, duration: 0.06, frequency: pitches[i % pitches.count], timbre: .wood, volume: 0.22 - Double(i) * 0.006))
                    if i % 3 == 0 { notes.append(Note(start: t, duration: 0.05, frequency: 1, timbre: .shaker, volume: 0.12)) }
                    t += gap
                    gap *= 1.13
                }
                notes.append(Note(start: t + 0.03, duration: 0.12, frequency: 420, endFrequency: 260, timbre: .wood, volume: 0.32))
                notes.append(Note(start: t + 0.03, duration: 0.14, frequency: 160, endFrequency: 90, timbre: .pop, volume: 0.35))
                return player.render(notes)
            }
        case .diceShake:
            // Dice clattering in a cupped hand: a quick handful of clicks and grit.
            playBuffer("diceShake") { $0.render([
                Note(start: 0.00, duration: 0.05, frequency: 2100, timbre: .wood, volume: 0.16),
                Note(start: 0.04, duration: 0.05, frequency: 1600, timbre: .wood, volume: 0.13),
                Note(start: 0.07, duration: 0.06, frequency: 1, timbre: .shaker, volume: 0.14),
                Note(start: 0.11, duration: 0.05, frequency: 2400, timbre: .wood, volume: 0.15),
                Note(start: 0.16, duration: 0.05, frequency: 1800, timbre: .wood, volume: 0.12),
                Note(start: 0.19, duration: 0.06, frequency: 1, timbre: .shaker, volume: 0.12),
            ]) }
        case .knockout:
            // CRASH (a low boom with a burst of noise), a slide whistle as the piece flies
            // home, and a bonk when it lands in its yard.
            playBuffer("knockout") { player in
                var notes: [Note] = [
                    Note(start: 0, duration: 0.45, frequency: 220, endFrequency: 38, timbre: .pop, volume: 0.9),
                    Note(start: 0, duration: 0.3, frequency: 140, endFrequency: 60, timbre: .brass, volume: 0.25),
                ]
                for i in 0..<10 {
                    notes.append(Note(start: Double(i) * 0.022, duration: 0.08, frequency: 1, timbre: .shaker, volume: 0.5 - Double(i) * 0.04))
                }
                notes.append(Note(start: 0.35, duration: 0.85, frequency: 1800, endFrequency: 300, timbre: .whistle, volume: 0.28))
                notes.append(Note(start: 1.22, duration: 0.2, frequency: 260, endFrequency: 110, timbre: .pop, volume: 0.6))
                notes.append(Note(start: 1.22, duration: 0.12, frequency: 900, timbre: .wood, volume: 0.2))
                return player.render(notes)
            }
        case .surprise:
            // A rising whoosh and a sparkly "ta-da!".
            playBuffer("surprise") { $0.render([
                Note(start: 0, duration: 0.4, frequency: 400, endFrequency: 1600, timbre: .whistle, volume: 0.22),
                Note(start: 0.38, duration: 0.25, frequency: 1318.51, timbre: .bell, volume: 0.24),
                Note(start: 0.46, duration: 0.25, frequency: 1567.98, timbre: .bell, volume: 0.24),
                Note(start: 0.54, duration: 0.9, frequency: 2093.00, timbre: .bell, volume: 0.3),
                Note(start: 0.54, duration: 0.6, frequency: 523.25, timbre: .brass, volume: 0.22),
                Note(start: 0.54, duration: 0.6, frequency: 659.25, timbre: .brass, volume: 0.18),
                Note(start: 0.54, duration: 0.6, frequency: 783.99, timbre: .brass, volume: 0.18),
            ]) }
        case .explosion:
            // KABOOM: a deep boom that drops away, a blast of noise, a rumble underneath,
            // then crackling debris raining down.
            playBuffer("explosion") { player in
                var notes: [Note] = [
                    Note(start: 0, duration: 0.25, frequency: 220, endFrequency: 40, timbre: .pop, volume: 1.0),
                    Note(start: 0, duration: 1.4, frequency: 90, endFrequency: 30, timbre: .boom, volume: 0.9),
                    Note(start: 0.08, duration: 1.1, frequency: 60, endFrequency: 28, timbre: .boom, volume: 0.6),
                ]
                // The blast: a thick burst of noise that thins out.
                for i in 0..<22 {
                    notes.append(Note(start: Double(i) * 0.025, duration: 0.09, frequency: 1, timbre: .shaker, volume: 0.75 - Double(i) * 0.03))
                }
                // Debris: scattered clicks and little pops, slowing down.
                let pitches = [2400.0, 1700, 3100, 1300, 2700, 1900, 3400, 1500, 2200, 2900]
                var t = 0.35
                for i in 0..<14 {
                    notes.append(Note(start: t, duration: 0.05, frequency: pitches[i % pitches.count], timbre: .wood, volume: 0.2 - Double(i) * 0.011))
                    if i % 4 == 1 {
                        notes.append(Note(start: t, duration: 0.1, frequency: 300, endFrequency: 120, timbre: .pop, volume: 0.3))
                    }
                    t += 0.045 + Double(i) * 0.012
                }
                return player.render(notes)
            }
        case .fuseTick(let heat):
            // A sizzle and a tick, higher and sharper as the fuse burns down. Five steps of
            // heat, so only five buffers are ever made.
            let step = Int((min(1, max(0, heat)) * 4).rounded())
            playBuffer("fuse-\(step)") { $0.render([
                Note(start: 0, duration: 0.07, frequency: 1, timbre: .shaker, volume: 0.16 + Double(step) * 0.04),
                Note(start: 0, duration: 0.06, frequency: 900 + Double(step) * 250, timbre: .wood, volume: 0.18 + Double(step) * 0.04),
            ]) }
        case .go:
            // "GO!": two air-horn blasts, the second one longer.
            playBuffer("go") { player in
                var notes: [Note] = []
                for (start, length) in [(0.0, 0.18), (0.24, 0.6)] {
                    for (f, v) in [(349.23, 0.32), (440.0, 0.3), (523.25, 0.28), (174.61, 0.25)] {
                        notes.append(Note(start: start, duration: length, frequency: f * 0.97, endFrequency: f, timbre: .brass, volume: v))
                    }
                }
                return player.render(notes)
            }
        case .eliminated:
            // Out! A long sliding "wah-waaah" and a thud.
            playBuffer("eliminated") { $0.render([
                Note(start: 0.00, duration: 0.35, frequency: 262, endFrequency: 247, timbre: .wobblyBrass, volume: 0.4),
                Note(start: 0.38, duration: 0.9, frequency: 233, endFrequency: 110, timbre: .wobblyBrass, volume: 0.42),
                Note(start: 1.25, duration: 0.25, frequency: 150, endFrequency: 50, timbre: .pop, volume: 0.7),
            ]) }
        case .countdown(let secondsLeft):
            // A wood-block "tock" each second; the last three are higher, with a soft ping.
            if secondsLeft > 3 {
                playBuffer("tick") { $0.render([
                    Note(start: 0, duration: 0.1, frequency: 1100, timbre: .wood, volume: 0.3),
                ]) }
            } else {
                playBuffer("tickUrgent") { $0.render([
                    Note(start: 0, duration: 0.1, frequency: 1500, timbre: .wood, volume: 0.38),
                    Note(start: 0, duration: 0.25, frequency: 1046.50, timbre: .pluck, volume: 0.1),
                ]) }
            }
        }
    }

    func playBuzz(for color: PlayerColor) {
        play(.buzz(color))
    }

    // MARK: Music

    /// The lobby loop on or off (kept for callers that only know about the lobby).
    func setMusicPlaying(_ on: Bool) {
        setMusic(on ? .lobby : nil)
    }

    /// Fades to `track`, or out with nil. Each loop is rendered once, off the main thread, the
    /// first time it's wanted. Safe to call again after the app comes back from the background.
    func setMusic(_ track: MusicTrack?) {
        wantedTrack = track
        guard let track else {
            fadeMusic(to: 0, over: 1.2, thenStop: true)
            return
        }
        guard let buffer = musicBuffers[track] else {
            renderMusicIfNeeded(track)
            return
        }
        // After a trip to the background the engine was stopped: start the loop over.
        let wasRunning = engine.isRunning
        guard startIfNeeded() else { return }
        if !wasRunning || !musicNode.isPlaying || playingTrack != track {
            musicNode.volume = 0
            musicNode.stop()
            musicNode.scheduleBuffer(buffer, at: nil, options: .loops)
            musicNode.play()
            playingTrack = track
        }
        fadeMusic(to: track.volume, over: 2)
    }

    private func renderMusicIfNeeded(_ track: MusicTrack) {
        guard !renderingMusic.contains(track) else { return }
        renderingMusic.insert(track)
        Task { [weak self] in
            let samples = await Task.detached(priority: .utility) {
                switch track {
                case .lobby: Synth.render(LobbyMusic.notes(), loopLength: LobbyMusic.length)
                case .boardGame: Synth.render(BoardGameMusic.notes(), loopLength: BoardGameMusic.length)
                }
            }.value
            guard let self else { return }
            renderingMusic.remove(track)
            musicBuffers[track] = makeBuffer(samples)
            if wantedTrack == track { setMusic(track) }
        }
    }

    private func fadeMusic(to target: Float, over duration: Double, thenStop: Bool = false) {
        musicFade?.cancel()
        let node = musicNode
        musicFade = Task { [weak self] in
            let steps = 30
            let from = node.volume
            for step in 1...steps {
                try? await Task.sleep(for: .seconds(duration / Double(steps)))
                if Task.isCancelled { return }
                node.volume = from + (target - from) * Float(step) / Float(steps)
            }
            if thenStop, self?.wantedTrack == nil {
                node.stop()
                self?.playingTrack = nil
            }
        }
    }

    // MARK: Playback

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

    private func render(_ notes: [Note]) -> AVAudioPCMBuffer {
        makeBuffer(Synth.render(notes))
    }

    private func makeBuffer(_ samples: [Float]) -> AVAudioPCMBuffer {
        let frames = AVAudioFrameCount(samples.count)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: max(frames, 1))!
        buffer.frameLength = frames
        let out = buffer.floatChannelData![0]
        samples.withUnsafeBufferPointer { source in
            if let base = source.baseAddress {
                out.update(from: base, count: samples.count)
            }
        }
        return buffer
    }
}

/// The tiny synthesizer behind every TV sound. Pure math on arrays, so it can run off the
/// main thread (the lobby loop takes a moment to render).
enum Synth {
    static let sampleRate = 44_100.0

    enum Timbre: Sendable {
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
        /// Soft electric piano, for chords.
        case keys
        /// Wood block or rim click.
        case wood
        /// A shaker hit (bright noise).
        case shaker
        /// A long, low explosion: a sine with rumbling noise that dies away slowly.
        case boom
    }

    struct Note: Sendable {
        var start: Double
        var duration: Double
        var frequency: Double
        /// Glides to this pitch over the note.
        var endFrequency: Double?
        var timbre: Timbre
        var volume: Double = 0.4
    }

    /// Mixes notes into mono samples. Phase is accumulated per sample so pitch glides stay
    /// smooth. With `loopLength`, the result is exactly that long and anything that rings past
    /// the end wraps around to the start, so the loop repeats without a seam.
    nonisolated static func render(_ notes: [Note], loopLength: Double? = nil) -> [Float] {
        let rate = sampleRate
        let total = loopLength ?? ((notes.map { $0.start + $0.duration }.max() ?? 0) + 0.05)
        let frames = max(1, Int(total * rate))
        var out = [Float](repeating: 0, count: frames)

        for note in notes {
            let first = Int(note.start * rate)
            var count = Int(note.duration * rate)
            if loopLength == nil { count = min(count, frames - first) }
            guard count > 0 else { continue }
            var phase = 0.0, modPhase = 0.0, vibratoPhase = 0.0
            var noise: UInt32 = 12345, lastNoise = 0.0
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
                case .keys:
                    modPhase += 2 * .pi * f / rate
                    sample = sin(phase + 0.8 * exp(-t * 4) * sin(modPhase))
                    envelope = min(1, t / 0.004) * exp(-t * 3)
                case .wood:
                    modPhase += 2 * .pi * f * 2.3 / rate
                    sample = sin(phase + 1.5 * sin(modPhase))
                    envelope = min(1, t / 0.0005) * exp(-t * 45)
                case .shaker:
                    // White noise from a fixed seed (same every hit), high-passed by differencing.
                    noise = noise &* 1_664_525 &+ 1_013_904_223
                    let white = Double(noise) / 2_147_483_648 - 1
                    sample = (white - lastNoise) * 0.5
                    lastNoise = white
                    envelope = min(1, t / 0.004) * exp(-t * 40)
                case .boom:
                    // Low-passed noise (a running average) for the rumble, under the sine.
                    noise = noise &* 1_664_525 &+ 1_013_904_223
                    let white = Double(noise) / 2_147_483_648 - 1
                    lastNoise = lastNoise * 0.97 + white * 0.03
                    sample = 0.7 * sin(phase) + 3.5 * lastNoise
                    envelope = min(1, t / 0.002) * exp(-t * 3.2)
                }
                // Short fade at the end of every note, so nothing clicks.
                let remaining = Double(count - i) / rate
                envelope *= min(1, remaining / 0.02)
                out[(first + i) % frames] += Float(note.volume * envelope * sample)
            }
        }
        // Soft clip in case several notes stack up.
        for i in 0..<frames { out[i] = Float(tanh(Double(out[i]))) }
        return out
    }
}

/// The lobby's background loop: an original, laid-back groove (Cmaj7, Am7, Dm7, G7 at
/// 100 BPM, 16 bars, about 38 s) on keys, bass, marimba and light percussion. Composed for
/// Ruckus Room and synthesized in the app, so there's nothing to license.
/// Preview it with `tools/audio/lobby_music.py`, which renders the same notes to a WAV.
enum LobbyMusic {
    static let bpm = 100.0
    static let bars = 16
    static let beat = 60 / bpm
    static let length = Double(bars * 4) * beat
    /// Off-beat eighths land a little late, for a gentle swing.
    static let swing = 0.06

    /// One chord per bar, repeating: bass root and chord tones (MIDI note numbers).
    static let progression: [(root: Int, chord: [Int])] = [
        (48, [64, 67, 71, 74]), // Cmaj9 (E G B D)
        (45, [60, 64, 67, 71]), // Am9   (C E G B)
        (50, [60, 65, 69, 72]), // Dm7   (C F A C)
        (43, [59, 62, 65, 69]), // G9    (B D F A)
    ]
    /// Bass: (beat, semitones above the root, length in beats).
    static let bass: [(Double, Int, Double)] = [(0, 0, 0.9), (1.5, 0, 0.4), (2, 7, 0.9), (3, 12, 0.4), (3.5, 10, 0.4)]
    /// Chord stabs: (beat, length in beats, volume per note).
    static let stabs: [(Double, Double, Double)] = [(0, 1.2, 0.06), (1.5, 0.4, 0.07), (3.5, 0.4, 0.07)]
    /// Marimba tune, one line per bar: (beat, MIDI note, length in beats). Phrase A plays in
    /// bars 5–8 and phrase B in bars 13–16; the other bars leave room to talk.
    static let phraseA: [[(Double, Int, Double)]] = [
        [(0, 76, 1), (1.5, 79, 0.5), (2, 81, 1.5)],
        [(0.5, 79, 0.5), (1, 76, 0.5), (2, 72, 1.5)],
        [(0, 74, 1), (1.5, 76, 0.5), (2, 77, 1), (3, 76, 0.5), (3.5, 74, 0.5)],
        [(0, 74, 1.5), (2, 71, 1), (3, 74, 1)],
    ]
    static let phraseB: [[(Double, Int, Double)]] = [
        [(0, 79, 1), (1, 81, 0.5), (1.5, 84, 1), (3, 81, 0.5), (3.5, 79, 0.5)],
        [(0, 76, 1.5), (2, 79, 0.5), (2.5, 76, 0.5), (3, 72, 1)],
        [(0.5, 74, 0.5), (1, 77, 0.5), (1.5, 81, 1), (3, 77, 0.5), (3.5, 76, 0.5)],
        [(0, 74, 2), (2.5, 79, 0.5), (3, 74, 0.5), (3.5, 71, 0.5)],
    ]

    static func frequency(midi: Int) -> Double {
        440 * pow(2, Double(midi - 69) / 12)
    }

    /// Seconds from the top of the loop.
    static func time(bar: Int, beat: Double) -> Double {
        let offbeat = (beat * 2).truncatingRemainder(dividingBy: 2) == 1
        return (Double(bar * 4) + beat + (offbeat ? swing : 0)) * self.beat
    }

    nonisolated static func notes() -> [Synth.Note] {
        var notes: [Synth.Note] = []
        func add(_ start: Double, _ beats: Double, _ frequency: Double, _ timbre: Synth.Timbre, _ volume: Double, glideTo: Double? = nil) {
            notes.append(Synth.Note(start: start, duration: beats * beat, frequency: frequency, endFrequency: glideTo, timbre: timbre, volume: volume))
        }
        for bar in 0..<bars {
            let (root, chord) = progression[bar % progression.count]
            for (b, interval, length) in bass {
                add(time(bar: bar, beat: b), length, frequency(midi: root + interval), .pluck, 0.32)
            }
            for (b, length, volume) in stabs {
                for midi in chord {
                    add(time(bar: bar, beat: b), length, frequency(midi: midi), .keys, volume)
                }
            }
            // Soft kick on 1 and 3, rim click on 2 and 4, shaker on every eighth.
            for b in [0.0, 2] { add(time(bar: bar, beat: b), 0.25 / beat, 110, .pop, 0.55, glideTo: 45) }
            for b in [1.0, 3] { add(time(bar: bar, beat: b), 0.08 / beat, 1700, .wood, 0.10) }
            for eighth in 0..<8 {
                add(time(bar: bar, beat: Double(eighth) / 2), 0.09 / beat, 1, .shaker, eighth % 2 == 1 ? 0.10 : 0.06)
            }
            let phrase = (4..<8).contains(bar) ? phraseA : (12..<16).contains(bar) ? phraseB : nil
            for (b, midi, length) in phrase?[bar % 4] ?? [] {
                add(time(bar: bar, beat: b), length, frequency(midi: midi), .pluck, 0.22)
            }
            // A soft bell on each chord in bars 9–12.
            if (8..<12).contains(bar), let top = chord.last {
                add(time(bar: bar, beat: 0), 2, frequency(midi: top + 12), .bell, 0.06)
            }
        }
        return notes
    }
}

/// The board games' background loop: an original, bouncy tune (F, Dm, B♭, C at 124 BPM,
/// 8 bars, about 15 s) on marimba and bass with claps, shaker and a little bell call-and-
/// answer. Busier than the lobby loop so a board game feels like a game, but kept under the
/// dice and knockout sounds. Composed for Ruckus Room and synthesized in the app.
enum BoardGameMusic {
    static let bpm = 124.0
    static let bars = 8
    static let beat = 60 / bpm
    static let length = Double(bars * 4) * beat

    /// Bass root and chord tones per bar (MIDI), two bars per chord.
    static let progression: [(root: Int, chord: [Int])] = [
        (41, [65, 69, 72]), // F   (F A C)
        (38, [62, 65, 69]), // Dm  (D F A)
        (46, [62, 65, 70]), // Bb  (D F Bb)
        (48, [64, 67, 72]), // C   (E G C)
    ]
    /// Marimba hook, the same rhythm every bar on the chord's notes: (beat, chord tone index, octave up).
    static let hook: [(Double, Int, Int)] = [(0, 0, 1), (0.5, 1, 1), (1, 2, 1), (1.75, 1, 1), (2.5, 2, 1), (3, 0, 2), (3.5, 2, 1)]
    /// A bell answer on the second bar of each chord: (beat, MIDI offset from the chord's top note).
    static let answer: [(Double, Int)] = [(2, 12), (2.5, 7), (3, 12), (3.5, 14)]

    static func frequency(midi: Int) -> Double {
        440 * pow(2, Double(midi - 69) / 12)
    }

    nonisolated static func notes() -> [Synth.Note] {
        var notes: [Synth.Note] = []
        func add(_ bar: Int, _ beatInBar: Double, _ beats: Double, _ frequency: Double, _ timbre: Synth.Timbre, _ volume: Double, glideTo: Double? = nil) {
            let start = (Double(bar * 4) + beatInBar) * beat
            notes.append(Synth.Note(start: start, duration: beats * beat, frequency: frequency, endFrequency: glideTo, timbre: timbre, volume: volume))
        }
        for bar in 0..<bars {
            let (root, chord) = progression[(bar / 2) % progression.count]
            // Bouncy bass: root on the beat, fifth on the "and".
            for b in 0..<4 {
                add(bar, Double(b), 0.45, frequency(midi: root), .pluck, 0.34)
                add(bar, Double(b) + 0.5, 0.3, frequency(midi: root + 7), .pluck, 0.18)
            }
            for (b, tone, octave) in hook {
                add(bar, b, 0.45, frequency(midi: chord[tone] + 12 * (octave - 1)), .pluck, 0.2)
            }
            if bar % 2 == 1, let top = chord.last {
                for (b, offset) in answer { add(bar, b, 0.5, frequency(midi: top + offset - 12), .bell, 0.07) }
            }
            // Kick on every beat, clap (wood + noise) on 2 and 4, shaker sixteenths.
            for b in 0..<4 { add(bar, Double(b), 0.2 / beat, 120, .pop, 0.5, glideTo: 48) }
            for b in [1.0, 3] {
                add(bar, b, 0.08 / beat, 1200, .wood, 0.12)
                add(bar, b, 0.1 / beat, 1, .shaker, 0.16)
            }
            for sixteenth in 0..<16 {
                add(bar, Double(sixteenth) / 4, 0.06 / beat, 1, .shaker, sixteenth % 2 == 0 ? 0.05 : 0.08)
            }
            // A slide-whistle swoop into the top of the loop, on the last beat.
            if bar == bars - 1 {
                add(bar, 3, 0.9, 600, .whistle, 0.08, glideTo: 1400)
            }
        }
        return notes
    }
}
