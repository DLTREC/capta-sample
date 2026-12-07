import Foundation
import AVFoundation

enum MatchMode: String, CaseIterable, Identifiable {
    case stretch, repitch
    var id: String { rawValue }
    var title: String { self == .stretch ? "Stretch" : "Re-Pitch" }
    var help: String {
        self == .stretch
            ? "Cambia el tempo sin tocar el tono (y transpone aparte si querés)"
            : "Como cinta o MPC: tempo y tono se mueven juntos"
    }
}

/// Qué hay que hacerle al sample para que caiga en el BPM y el tono del proyecto.
struct MatchPlan: Equatable {
    var rate: Double = 1          // >1 = más rápido
    var semitones: Int = 0        // transposición (solo Stretch)
    var tempoFactor: Double = 1   // ×2 / ÷2 elegido automáticamente
    var mode: MatchMode = .stretch
    var fromBPM: Double?
    var toBPM: Double?
    var fromKey: String?
    var toKey: String?

    var isIdentity: Bool { abs(rate - 1) < 0.0005 && semitones == 0 }

    /// Semitonos efectivos (en Re-Pitch el tono sigue al tempo).
    var effectiveSemitones: Double {
        mode == .repitch ? 12 * log2(rate) : Double(semitones)
    }

    var summary: String {
        var parts: [String] = []
        if let f = fromBPM, let t = toBPM, abs(rate - 1) >= 0.0005 {
            var s = "\(AppState.bpmText(f * tempoFactor)) → \(AppState.bpmText(t)) BPM"
            s += String(format: " (%@%.1f%%)", rate >= 1 ? "+" : "", (rate - 1) * 100)
            if tempoFactor != 1 { s += tempoFactor > 1 ? " ×2" : " ÷2" }
            parts.append(s)
        }
        if mode == .repitch, abs(rate - 1) >= 0.0005 {
            parts.append(String(format: "tono %@%.1f st", effectiveSemitones >= 0 ? "+" : "", effectiveSemitones))
        } else if let f = fromKey, let t = toKey, semitones != 0 {
            parts.append("\(f) → \(t) (\(semitones > 0 ? "+" : "")\(semitones) st)")
        }
        return parts.isEmpty ? "Ya está en tu proyecto" : parts.joined(separator: " · ")
    }
}

enum ProjectMatch {
    static let keys: [String] = Analysis.noteNames + Analysis.noteNames.map { $0 + "m" }

    /// "F#m" → (6, true)
    static func parseKey(_ k: String) -> (root: Int, minor: Bool)? {
        let minor = k.hasSuffix("m")
        let name = minor ? String(k.dropLast()) : k
        guard let root = Analysis.noteNames.firstIndex(of: name) else { return nil }
        return (root, minor)
    }

    /// Semitonos para ir de una tonalidad a otra por el camino más corto (-6…+5).
    /// Si el modo es distinto, usa la relativa (La menor → Do mayor no se transpone).
    static func semitones(from a: String, to b: String) -> Int? {
        guard let s = parseKey(a), let t = parseKey(b) else { return nil }
        var root = s.root
        if s.minor && !t.minor { root = (s.root + 3) % 12 }   // relativa mayor
        if !s.minor && t.minor { root = (s.root + 9) % 12 }   // relativa menor
        var d = (t.root - root + 12) % 12
        if d > 5 { d -= 12 }
        return d
    }

    static func plan(sampleBPM: Double?, sampleKey: String?,
                     projectBPM: Double, projectKey: String,
                     adjustTempo: Bool, adjustKey: Bool, mode: MatchMode) -> MatchPlan {
        var p = MatchPlan(mode: mode, fromBPM: sampleBPM, toBPM: projectBPM, fromKey: sampleKey, toKey: projectKey)
        if adjustTempo, let bpm = sampleBPM, bpm > 0, projectBPM > 0 {
            // Elegimos tempo normal, doble o mitad: el que menos estire
            let options: [Double] = [1, 2, 0.5]
            let best = options.min { abs(log(projectBPM / (bpm * $0))) < abs(log(projectBPM / (bpm * $1))) }!
            p.tempoFactor = best
            p.rate = projectBPM / (bpm * best)
        }
        if mode == .stretch, adjustKey, let k = sampleKey, let shift = semitones(from: k, to: projectKey) {
            p.semitones = shift
        }
        return p
    }

    /// Render offline con los procesadores de audio de macOS.
    static func render(_ clip: AudioClip, plan: MatchPlan) throws -> AudioClip {
        guard !plan.isIdentity, clip.frames > 0, let buffer = clip.pcmBuffer() else { return clip }
        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        let format = buffer.format
        let unit: AVAudioUnit
        if plan.mode == .repitch {
            let v = AVAudioUnitVarispeed()
            v.rate = Float(plan.rate)
            unit = v
        } else {
            let tp = AVAudioUnitTimePitch()
            tp.rate = Float(plan.rate)
            tp.pitch = Float(plan.semitones * 100)
            tp.overlap = 8
            unit = tp
        }
        engine.attach(player)
        engine.attach(unit)
        engine.connect(player, to: unit, format: format)
        engine.connect(unit, to: engine.mainMixerNode, format: format)
        let chunk: AVAudioFrameCount = 4096
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: chunk)
        try engine.start()
        player.scheduleBuffer(buffer, at: nil)
        player.play()
        defer { player.stop(); engine.stop() }

        let latency = Int((unit.latency + engine.mainMixerNode.latency) * clip.sampleRate)
        let target = Int((Double(clip.frames) / plan.rate).rounded())
        let total = target + latency
        guard let out = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: chunk) else {
            throw CAError.message("No se pudo preparar el render")
        }
        var result = [Float]()
        result.reserveCapacity(total * 2)
        var produced = 0
        var stalls = 0
        while produced < total {
            let want = AVAudioFrameCount(min(Int(chunk), total - produced))
            let status = try engine.renderOffline(want, to: out)
            switch status {
            case .success:
                let n = Int(out.frameLength)
                if let ch = out.floatChannelData {
                    let stereo = out.format.channelCount > 1
                    for i in 0..<n {
                        result.append(ch[0][i])
                        result.append(stereo ? ch[1][i] : ch[0][i])
                    }
                }
                produced += n
                stalls = 0
            case .insufficientDataFromInputNode, .cannotDoInCurrentContext:
                stalls += 1
                if stalls > 50 { produced = total }
            case .error:
                throw CAError.message("Falló el render del ajuste de tempo/tono")
            @unknown default:
                produced = total
            }
        }
        // Sacamos la latencia del procesador para que el primer golpe quede en su lugar
        let drop = min(latency, result.count / 2)
        let trimmed = Array(result[(drop * 2)...].prefix(target * 2))
        return AudioClip(samples: trimmed, sampleRate: clip.sampleRate)
    }
}
