import Foundation
import Accelerate

/// Análisis propio (sin librerías de terceros, así no hay problemas de licencia).
/// BPM por autocorrelación de la envolvente de ataques; tonalidad por cromagrama + perfiles de Krumhansl.
enum Analysis {
    struct Result: Codable, Equatable {
        var bpm: Double?
        var key: String?          // ej. "F#m"
        var relativeKey: String?  // ej. "A"
    }

    static let noteNames = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]

    static func analyze(_ clip: AudioClip) -> Result {
        let mono = clip.mono
        guard mono.count > Int(clip.sampleRate) else { return Result() } // menos de 1 s: no alcanza
        let bpm = estimateBPM(mono, sampleRate: clip.sampleRate)
        let (key, rel) = estimateKey(mono, sampleRate: clip.sampleRate)
        return Result(bpm: bpm, key: key, relativeKey: rel)
    }

    // MARK: BPM

    static func estimateBPM(_ x: [Float], sampleRate: Double) -> Double? {
        let hop = 512
        let win = 1024
        guard x.count > win * 4 else { return nil }
        let nFrames = (x.count - win) / hop
        var energy = [Float](repeating: 0, count: nFrames)
        x.withUnsafeBufferPointer { p in
            for f in 0..<nFrames {
                var e: Float = 0
                vDSP_svesq(p.baseAddress! + f * hop, 1, &e, vDSP_Length(win))
                energy[f] = log1p(e * 100)
            }
        }
        // Flujo de ataques: diferencia positiva
        var onset = [Float](repeating: 0, count: nFrames)
        for i in 1..<nFrames { onset[i] = max(0, energy[i] - energy[i - 1]) }
        var mean: Float = 0
        vDSP_meanv(onset, 1, &mean, vDSP_Length(nFrames))
        onset = onset.map { $0 - mean }

        let fps = sampleRate / Double(hop)
        let minLag = Int(fps * 60 / 190)
        let maxLag = min(nFrames - 1, Int(fps * 60 / 60))
        guard maxLag > minLag else { return nil }

        var best = 0.0, bestLag = 0
        for lag in minLag...maxLag {
            var s: Float = 0
            onset.withUnsafeBufferPointer { p in
                vDSP_dotpr(p.baseAddress!, 1, p.baseAddress! + lag, 1, &s, vDSP_Length(nFrames - lag))
            }
            let bpm = 60 * fps / Double(lag)
            // Leve preferencia por el rango 80–160, el más común
            let weight = (bpm >= 80 && bpm <= 160) ? 1.0 : 0.85
            let score = Double(s) / Double(nFrames - lag) * weight
            if score > best { best = score; bestLag = lag }
        }
        guard bestLag > 0, best > 0 else { return nil }
        // Afinamos con interpolación parabólica alrededor del pico
        func ac(_ lag: Int) -> Double {
            guard lag > 0, lag < nFrames else { return 0 }
            var s: Float = 0
            onset.withUnsafeBufferPointer { p in
                vDSP_dotpr(p.baseAddress!, 1, p.baseAddress! + lag, 1, &s, vDSP_Length(nFrames - lag))
            }
            return Double(s) / Double(nFrames - lag)
        }
        let a = ac(bestLag - 1), b = ac(bestLag), c = ac(bestLag + 1)
        let denom = a - 2 * b + c
        let offset = denom != 0 ? 0.5 * (a - c) / denom : 0
        let lag = Double(bestLag) + max(-0.5, min(0.5, offset))
        let bpm = 60 * fps / lag
        return (bpm * 2).rounded() / 2 // a medio BPM
    }

    // MARK: Tonalidad

    private static let majorProfile: [Float] = [6.35, 2.23, 3.48, 2.33, 4.38, 4.09, 2.52, 5.19, 2.39, 3.66, 2.29, 2.88]
    private static let minorProfile: [Float] = [6.33, 2.68, 3.52, 5.38, 2.60, 3.53, 2.54, 4.75, 3.98, 2.69, 3.34, 3.17]

    static func estimateKey(_ x: [Float], sampleRate: Double) -> (String?, String?) {
        let n = 8192
        let log2n = vDSP_Length(13)
        guard x.count >= n, let fft = vDSP.FFT(log2n: log2n, radix: .radix2, ofType: DSPSplitComplex.self) else { return (nil, nil) }
        let window = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: n, isHalfWindow: false)
        var chroma = [Float](repeating: 0, count: 12)

        // Mapa bin → clase de altura (55 Hz a 5 kHz)
        var binPitch = [Int](repeating: -1, count: n / 2)
        for k in 1..<(n / 2) {
            let f = Double(k) * sampleRate / Double(n)
            if f < 55 || f > 5000 { continue }
            let midi = 69 + 12 * log2(f / 440)
            binPitch[k] = ((Int(midi.rounded()) % 12) + 12) % 12
        }

        var real = [Float](repeating: 0, count: n / 2)
        var imag = [Float](repeating: 0, count: n / 2)
        var mags = [Float](repeating: 0, count: n / 2)
        var frame = [Float](repeating: 0, count: n)
        var start = 0
        while start + n <= x.count {
            vDSP.multiply(x[start..<(start + n)], window[0..<n], result: &frame)
            real.withUnsafeMutableBufferPointer { rp in
                imag.withUnsafeMutableBufferPointer { ip in
                    var split = DSPSplitComplex(realp: rp.baseAddress!, imagp: ip.baseAddress!)
                    frame.withUnsafeBufferPointer { fp in
                        fp.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: n / 2) {
                            vDSP_ctoz($0, 2, &split, 1, vDSP_Length(n / 2))
                        }
                    }
                    let input = split
                    fft.forward(input: input, output: &split)
                    vDSP.squareMagnitudes(split, result: &mags)
                }
            }
            for k in 1..<(n / 2) where binPitch[k] >= 0 {
                chroma[binPitch[k]] += sqrt(mags[k])
            }
            start += n
        }

        guard chroma.reduce(0, +) > 0 else { return (nil, nil) }

        var bestScore: Float = -.infinity
        var bestRoot = 0
        var bestMinor = false
        for root in 0..<12 {
            for minor in [false, true] {
                let profile = minor ? minorProfile : majorProfile
                let rotated = (0..<12).map { profile[($0 - root + 12) % 12] }
                let score = correlation(chroma, rotated)
                if score > bestScore { bestScore = score; bestRoot = root; bestMinor = minor }
            }
        }
        let key = noteNames[bestRoot] + (bestMinor ? "m" : "")
        let rel = bestMinor ? noteNames[(bestRoot + 3) % 12] : noteNames[(bestRoot + 9) % 12] + "m"
        return (key, rel)
    }

    private static func correlation(_ a: [Float], _ b: [Float]) -> Float {
        let ma = vDSP.mean(a), mb = vDSP.mean(b)
        var num: Float = 0, da: Float = 0, db: Float = 0
        for i in 0..<a.count {
            let x = a[i] - ma, y = b[i] - mb
            num += x * y; da += x * x; db += y * y
        }
        return da > 0 && db > 0 ? num / sqrt(da * db) : 0
    }
}
