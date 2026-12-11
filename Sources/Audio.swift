import Cocoa
import AVFoundation

@MainActor final class Jingle {
    static let shared = Jingle()
    private var engine: AVAudioEngine?
    private var player: AVAudioPlayerNode?

    private init() {}

    func play() {
        let sampleRate = 44_100.0
        let length = 2.1
        guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1) else { return }
        let frameCount = AVAudioFrameCount(sampleRate * length)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount),
              let samples = buffer.floatChannelData?[0] else { return }
        buffer.frameLength = frameCount

        let notes: [(start: Double, duration: Double)] = [
            (0.00, 0.24), (0.30, 0.24), (0.60, 0.36),
            (1.08, 0.24), (1.38, 0.24), (1.68, 0.36),
        ]
        let frequency = 659.25
        for i in 0..<Int(frameCount) {
            let time = Double(i) / sampleRate
            var value = 0.0
            for note in notes {
                let age = time - note.start
                guard age >= 0, age < note.duration else { continue }
                let attack = min(1, age / 0.008)
                let decay = exp(-7 * age / note.duration)
                let phase = 2 * Double.pi * frequency * age
                let bell = sin(phase) + 0.38 * sin(phase * 2.03) + 0.18 * sin(phase * 3.91)
                value += 0.11 * attack * decay * bell
            }
            samples[i] = Float(value)
        }

        let audioEngine: AVAudioEngine
        let audioPlayer: AVAudioPlayerNode
        if let engine = engine, let player = player {
            audioEngine = engine
            audioPlayer = player
        } else {
            audioEngine = AVAudioEngine()
            audioPlayer = AVAudioPlayerNode()
            audioEngine.attach(audioPlayer)
            audioEngine.connect(audioPlayer, to: audioEngine.mainMixerNode, format: format)
            engine = audioEngine
            player = audioPlayer
        }
        do {
            if !audioEngine.isRunning { try audioEngine.start() }
            audioPlayer.stop()
            audioPlayer.scheduleBuffer(buffer, at: nil, options: .interrupts, completionHandler: nil)
            audioPlayer.play()
        } catch {
            // Audio is optional; unavailable output stays silent.
        }
    }

    /// 圣诞老人登场专属欢快钟琴与雪橇铃铛和弦音效
    func playSantaArrival() {
        let sampleRate = 44100.0
        let duration = 2.4
        let frameCount = AVAudioFrameCount(sampleRate * duration)
        guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount),
              let samples = buffer.floatChannelData?[0] else { return }
        buffer.frameLength = frameCount

        // 欢快圣诞钟琴上行琶音 (C5-E5-G5-C6-E6) + 雪橇金铃轻响
        let chimeNotes: [(start: Double, dur: Double, freq: Double)] = [
            (0.00, 0.45, 523.25), (0.14, 0.45, 659.25), (0.28, 0.50, 783.99),
            (0.42, 0.65, 1046.50), (0.62, 0.85, 1318.51),
            (0.95, 0.35, 783.99), (1.12, 0.40, 1046.50), (1.30, 0.85, 1567.98),
        ]
        for i in 0..<Int(frameCount) {
            let time = Double(i) / sampleRate
            var v = 0.0
            for n in chimeNotes {
                let age = time - n.start
                guard age >= 0, age < n.dur else { continue }
                let att = min(1.0, age / 0.006)
                let dec = exp(-5.2 * age / n.dur)
                let p = 2 * Double.pi * n.freq * age
                let bell = sin(p) + 0.36 * sin(p * 2.01) + 0.16 * sin(p * 3.96)
                v += 0.10 * att * dec * bell
            }
            // 细碎清脆的雪橇银铃高频泛音
            let jingleEnv = exp(-1.2 * time) * (0.5 + 0.5 * sin(2 * Double.pi * 7.5 * time))
            let shimmer = sin(2 * Double.pi * 2637.0 * time) * 0.018 + sin(2 * Double.pi * 3136.0 * time) * 0.014
            samples[i] = Float(max(-0.85, min(0.85, v + shimmer * jingleEnv)))
        }

        let audioEngine: AVAudioEngine
        let audioPlayer: AVAudioPlayerNode
        if let engine = engine, let player = player {
            audioEngine = engine; audioPlayer = player
        } else {
            audioEngine = AVAudioEngine()
            audioPlayer = AVAudioPlayerNode()
            audioEngine.attach(audioPlayer)
            audioEngine.connect(audioPlayer, to: audioEngine.mainMixerNode, format: format)
            engine = audioEngine; player = audioPlayer
        }
        do {
            if !audioEngine.isRunning { try audioEngine.start() }
            audioPlayer.stop()
            audioPlayer.scheduleBuffer(buffer, at: nil, options: .interrupts, completionHandler: nil)
            audioPlayer.play()
        } catch {}
    }
}
