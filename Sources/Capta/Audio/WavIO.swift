import Foundation
import AVFoundation

/// Audio captado en memoria: estéreo intercalado (L,R,L,R…) en Float32.
struct AudioClip {
    var samples: [Float]
    var sampleRate: Double

    var frames: Int { samples.count / 2 }
    var duration: Double { Double(frames) / sampleRate }

    func slice(from start: Double, to end: Double) -> AudioClip {
        let a = max(0, min(frames, Int(start * sampleRate)))
        let b = max(a, min(frames, Int(end * sampleRate)))
        return AudioClip(samples: Array(samples[(a * 2)..<(b * 2)]), sampleRate: sampleRate)
    }

    /// Mezcla a mono para el análisis.
    var mono: [Float] {
        var out = [Float](repeating: 0, count: frames)
        for i in 0..<frames { out[i] = 0.5 * (samples[i * 2] + samples[i * 2 + 1]) }
        return out
    }

    /// Picos para dibujar la forma de onda.
    func peaks(count: Int) -> [Float] {
        guard frames > 0, count > 0 else { return [] }
        let per = max(1, frames / count)
        return (0..<count).map { bin in
            let s = bin * per
            let e = min(frames, s + per)
            var m: Float = 0
            var i = s
            while i < e {
                m = max(m, abs(samples[i * 2]), abs(samples[i * 2 + 1]))
                i += 1
            }
            return m
        }
    }

    func pcmBuffer() -> AVAudioPCMBuffer? {
        guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(max(1, frames))),
              let ch = buffer.floatChannelData else { return nil }
        buffer.frameLength = AVAudioFrameCount(frames)
        for i in 0..<frames {
            ch[0][i] = samples[i * 2]
            ch[1][i] = samples[i * 2 + 1]
        }
        return buffer
    }
}

enum WavIO {
    /// Guarda como WAV 24 bit en la frecuencia original (sin conversión).
    static func write(_ clip: AudioClip, to url: URL) throws {
        guard let buffer = clip.pcmBuffer() else { throw CAError.message("No se pudo preparar el audio para guardar") }
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: clip.sampleRate,
            AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 24,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ]
        let file = try AVAudioFile(forWriting: url, settings: settings,
                                   commonFormat: .pcmFormatFloat32, interleaved: false)
        try file.write(from: buffer)
    }

    static func read(_ url: URL) throws -> AudioClip {
        let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
        let format = file.processingFormat
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(file.length)) else {
            throw CAError.message("No se pudo leer el archivo")
        }
        try file.read(into: buffer)
        let n = Int(buffer.frameLength)
        let chs = Int(format.channelCount)
        guard let ch = buffer.floatChannelData else { throw CAError.message("Formato no soportado") }
        var out = [Float](repeating: 0, count: n * 2)
        for i in 0..<n {
            out[i * 2] = ch[0][i]
            out[i * 2 + 1] = chs > 1 ? ch[1][i] : ch[0][i]
        }
        return AudioClip(samples: out, sampleRate: format.sampleRate)
    }
}

/// Reproductor simple con loop para la ventana de captura.
final class ClipPlayer {
    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private var startedAt: Date?
    private var length: Double = 0
    private var startOffset: Double = 0
    private(set) var looping = false

    init() {
        engine.attach(node)
    }

    var isPlaying: Bool { node.isPlaying }

    /// Segundos dentro del fragmento que suena (contando desde su principio).
    var position: Double {
        guard let startedAt, isPlaying, length > 0 else { return 0 }
        let t = Date().timeIntervalSince(startedAt) + startOffset
        return looping ? t.truncatingRemainder(dividingBy: length) : min(t, length)
    }

    /// `startAt`: arranca desde ese segundo del fragmento (para mover el playhead).
    func play(_ clip: AudioClip, loop: Bool, startAt: Double = 0) {
        stop()
        guard let buffer = clip.pcmBuffer() else { return }
        engine.disconnectNodeOutput(node)
        engine.connect(node, to: engine.mainMixerNode, format: buffer.format)
        do { try engine.start() } catch { return }
        looping = loop
        length = clip.duration
        let startFrame = AVAudioFramePosition(max(0, min(clip.duration, startAt)) * clip.sampleRate)
        startOffset = Double(startFrame) / clip.sampleRate
        if startFrame > 0, startFrame < AVAudioFramePosition(clip.frames),
           let first = clip.slice(from: startOffset, to: clip.duration).pcmBuffer() {
            // Primera pasada desde el punto elegido, después el loop entero
            node.scheduleBuffer(first, at: nil, options: [], completionHandler: nil)
            if loop { node.scheduleBuffer(buffer, at: nil, options: [.loops], completionHandler: nil) }
        } else {
            startOffset = 0
            node.scheduleBuffer(buffer, at: nil, options: loop ? [.loops] : [], completionHandler: nil)
        }
        node.play()
        startedAt = Date()
    }

    func stop() {
        node.stop()
        startedAt = nil
    }
}
