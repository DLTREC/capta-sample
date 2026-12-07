import Foundation

/// Medición de loudness según ITU-R BS.1770-4 / EBU R128 (código propio).
enum Loudness {
    struct Stats: Equatable {
        var peakDB: Double = -.infinity        // pico de muestra, dBFS
        var rmsDB: Double = -.infinity         // RMS, dBFS
        var integratedLUFS: Double = -.infinity
        var shortTermMaxLUFS: Double = -.infinity
    }

    // MARK: Filtro K (dos biquads), coeficientes para cualquier frecuencia de muestreo

    struct Biquad {
        var b0, b1, b2, a1, a2: Double
        var z1 = 0.0, z2 = 0.0
        mutating func process(_ x: Double) -> Double {
            let y = b0 * x + z1
            z1 = b1 * x - a1 * y + z2
            z2 = b2 * x - a2 * y
            return y
        }
    }

    static func kFilters(sampleRate fs: Double) -> (Biquad, Biquad) {
        // Etapa 1: shelf de agudos (+4 dB)
        var f0 = 1681.974450955533
        let G = 3.999843853973347
        var Q = 0.7071752369554196
        var K = tan(Double.pi * f0 / fs)
        let Vh = pow(10, G / 20)
        let Vb = pow(Vh, 0.4996667741545416)
        var a0 = 1 + K / Q + K * K
        let shelf = Biquad(b0: (Vh + Vb * K / Q + K * K) / a0,
                           b1: 2 * (K * K - Vh) / a0,
                           b2: (Vh - Vb * K / Q + K * K) / a0,
                           a1: 2 * (K * K - 1) / a0,
                           a2: (1 - K / Q + K * K) / a0)
        // Etapa 2: pasa altos (~38 Hz)
        f0 = 38.13547087602444
        Q = 0.5003270373238773
        K = tan(Double.pi * f0 / fs)
        a0 = 1 + K / Q + K * K
        let hp = Biquad(b0: 1, b1: -2, b2: 1,
                        a1: 2 * (K * K - 1) / a0,
                        a2: (1 - K / Q + K * K) / a0)
        return (shelf, hp)
    }

    /// Energía K-ponderada por bloques de 100 ms (sumando canales).
    private static func blockEnergies(_ clip: AudioClip) -> (energies: [Double], blockSeconds: Double) {
        let fs = clip.sampleRate
        let step = max(1, Int(fs * 0.1))
        var (sL1, sL2) = kFilters(sampleRate: fs)
        var (sR1, sR2) = kFilters(sampleRate: fs)
        var out: [Double] = []
        out.reserveCapacity(clip.frames / step + 1)
        var acc = 0.0, n = 0
        clip.samples.withUnsafeBufferPointer { s in
            for i in 0..<clip.frames {
                let l = sL2.process(sL1.process(Double(s[i * 2])))
                let r = sR2.process(sR1.process(Double(s[i * 2 + 1])))
                acc += l * l + r * r
                n += 1
                if n == step { out.append(acc / Double(step)); acc = 0; n = 0 }
            }
        }
        return (out, 0.1)
    }

    private static func lufs(_ meanSquare: Double) -> Double {
        meanSquare > 0 ? -0.691 + 10 * log10(meanSquare) : -.infinity
    }

    private static func windowMean(_ e: [Double], from i: Int, count: Int) -> Double {
        var s = 0.0
        for k in i..<(i + count) { s += e[k] }
        return s / Double(count)
    }

    /// Integrado (bloques de 400 ms con 75% de solapamiento, gating absoluto -70 y relativo -10).
    static func integrated(fromBlocks e: [Double]) -> Double {
        guard e.count >= 4 else { return e.isEmpty ? -.infinity : lufs(e.reduce(0, +) / Double(e.count)) }
        let gates = (0...(e.count - 4)).map { windowMean(e, from: $0, count: 4) }
        let abs = gates.filter { lufs($0) > -70 }
        guard !abs.isEmpty else { return -.infinity }
        let relThreshold = lufs(abs.reduce(0, +) / Double(abs.count)) - 10
        let rel = abs.filter { lufs($0) > relThreshold }
        guard !rel.isEmpty else { return -.infinity }
        return lufs(rel.reduce(0, +) / Double(rel.count))
    }

    /// Short-term: ventana de 3 s (30 bloques). Devuelve el máximo y el último valor.
    static func shortTerm(fromBlocks e: [Double]) -> (max: Double, last: Double) {
        let w = 30
        guard !e.isEmpty else { return (-.infinity, -.infinity) }
        if e.count < w {
            let v = lufs(e.reduce(0, +) / Double(e.count))
            return (v, v)
        }
        var sum = e[0..<w].reduce(0, +)
        var best = sum
        for i in w..<e.count {
            sum += e[i] - e[i - w]
            best = max(best, sum)
        }
        return (lufs(best / Double(w)), lufs(sum / Double(w)))
    }

    static func peakAndRMS(_ clip: AudioClip) -> (peak: Double, rms: Double) {
        var peak: Float = 0
        var sq: Double = 0
        for v in clip.samples {
            let a = abs(v)
            if a > peak { peak = a }
            sq += Double(v) * Double(v)
        }
        let n = max(1, clip.samples.count)
        return (db(Double(peak)), db(sqrt(sq / Double(n))))
    }

    static func analyze(_ clip: AudioClip) -> Stats {
        guard clip.frames > 0 else { return Stats() }
        let (p, r) = peakAndRMS(clip)
        let (e, _) = blockEnergies(clip)
        return Stats(peakDB: p, rmsDB: r,
                     integratedLUFS: integrated(fromBlocks: e),
                     shortTermMaxLUFS: shortTerm(fromBlocks: e).max)
    }

    /// Short-term actual (últimos 3 s) para el medidor en vivo.
    static func currentShortTerm(_ clip: AudioClip) -> Double {
        shortTerm(fromBlocks: blockEnergies(clip).energies).last
    }

    static func db(_ linear: Double) -> Double { linear > 0 ? 20 * log10(linear) : -.infinity }

    static func text(_ v: Double, decimals: Int = 1) -> String {
        v.isFinite ? String(format: "%.\(decimals)f", v) : "-∞"
    }
}

/// Cómo normalizar el recorte al exportar.
enum NormalizeMode: String, CaseIterable, Identifiable {
    case peak1 = "peak1", peak03 = "peak03", lufs14 = "lufs14", lufs9 = "lufs9"
    var id: String { rawValue }
    var title: String {
        switch self {
        case .peak1: return "Pico -1 dBFS"
        case .peak03: return "Pico -0.3 dBFS"
        case .lufs14: return "-14 LUFS"
        case .lufs9: return "-9 LUFS"
        }
    }

    /// Ganancia en dB a aplicar. Para LUFS nunca deja que el pico pase de -1 dBFS (sin limitador).
    func gain(for s: Loudness.Stats) -> (db: Double, limitedByPeak: Bool) {
        guard s.peakDB.isFinite else { return (0, false) }
        switch self {
        case .peak1: return (-1 - s.peakDB, false)
        case .peak03: return (-0.3 - s.peakDB, false)
        case .lufs14, .lufs9:
            guard s.integratedLUFS.isFinite else { return (0, false) }
            let target = self == .lufs14 ? -14.0 : -9.0
            let wanted = target - s.integratedLUFS
            let ceiling = -1 - s.peakDB
            return wanted > ceiling ? (ceiling, true) : (wanted, false)
        }
    }
}

extension AudioClip {
    func applyingGain(db: Double) -> AudioClip {
        guard db != 0 else { return self }
        let g = Float(pow(10, db / 20))
        return AudioClip(samples: samples.map { $0 * g }, sampleRate: sampleRate)
    }
}
