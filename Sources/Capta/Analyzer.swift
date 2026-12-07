import Foundation
import Accelerate

/// Visor en vivo (espectro + estéreo), estilo MiniMeters. Lee del buffer de escucha ~30 veces por segundo.
@MainActor
final class Analyzer: ObservableObject {
    static let shared = Analyzer()

    static let fftSize = 4096
    @Published private(set) var spectrum: [Float] = []        // dB por bin (suavizado, con tilt)
    @Published private(set) var scope: [(Float, Float)] = []  // puntos (lado, centro) normalizados
    @Published private(set) var correlation: Float = 0
    private(set) var sampleRate: Double = 48_000

    private var timer: Timer?
    private var users = 0
    private let fft = vDSP.FFT(log2n: 12, radix: .radix2, ofType: DSPSplitComplex.self)!
    private let window = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized,
                                     count: Analyzer.fftSize, isHalfWindow: false)
    private var smooth: [Float] = []

    func start() {
        users += 1
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.update() }
        }
    }

    func stop() {
        users = max(0, users - 1)
        guard users == 0 else { return }
        timer?.invalidate(); timer = nil
    }

    private func update() {
        guard let ring = LiveMeter.shared.source else { return }
        sampleRate = ring.sampleRate
        let n = Self.fftSize
        let block = ring.snapshot(lastSeconds: Double(n) / ring.sampleRate)
        let frames = block.count / 2
        guard frames >= n else { return }

        // Mono para el espectro, L/R para el estéreo
        var mono = [Float](repeating: 0, count: n)
        var sl = 0.0, sr = 0.0, slr = 0.0
        var pts: [(Float, Float)] = []
        pts.reserveCapacity(n / 4)
        var maxAmp: Float = 0.0001
        for i in 0..<n {
            let l = block[i * 2], r = block[i * 2 + 1]
            mono[i] = 0.5 * (l + r)
            sl += Double(l * l); sr += Double(r * r); slr += Double(l * r)
            if i % 4 == 0 {
                let side = (l - r) * 0.7071, mid = (l + r) * 0.7071
                pts.append((side, mid))
                maxAmp = max(maxAmp, abs(side), abs(mid))
            }
        }
        correlation = (sl > 0 && sr > 0) ? Float(slr / sqrt(sl * sr)) : 0
        let norm = 1 / max(maxAmp, 0.05)
        scope = pts.map { ($0.0 * norm, $0.1 * norm) }

        // Espectro
        var frame = [Float](repeating: 0, count: n)
        vDSP.multiply(mono, window, result: &frame)
        var real = [Float](repeating: 0, count: n / 2)
        var imag = [Float](repeating: 0, count: n / 2)
        var mags = [Float](repeating: 0, count: n / 2)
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
        // A dB, con tilt de 4.5 dB/octava (como MiniMeters) y suavizado
        let scale = Float(4) / Float(n * n)
        let binHz = Float(sampleRate) / Float(n)
        var db = [Float](repeating: -120, count: n / 2)
        for k in 1..<(n / 2) {
            let f = Float(k) * binHz
            let tilt = 4.5 * log2(max(f, 20) / 1000)
            db[k] = 10 * log10(mags[k] * scale + 1e-12) + tilt
        }
        if smooth.count != db.count { smooth = db }
        for k in 0..<db.count { smooth[k] = max(db[k], smooth[k] * 0.82 + db[k] * 0.18) }
        spectrum = smooth
    }

    /// Frecuencia → nota y cents ("A#1 + 41 cents").
    static func noteName(for f: Double) -> String {
        guard f > 0 else { return "" }
        let midi = 69 + 12 * log2(f / 440)
        let nearest = Int(midi.rounded())
        let cents = Int(((midi - Double(nearest)) * 100).rounded())
        let name = Analysis.noteNames[((nearest % 12) + 12) % 12] + String(nearest / 12 - 1)
        return cents == 0 ? name : "\(name) \(cents > 0 ? "+" : "−") \(abs(cents)) cents"
    }
}

extension AudioClip {
    /// Color por banda para cada barra de la onda: rojo = graves, verde = medios, azul = agudos.
    func bandColors(count: Int) -> [(r: Double, g: Double, b: Double)] {
        guard frames > 0, count > 0 else { return [] }
        let per = max(1, frames / count)
        // Filtros de un polo: pasa bajos 250 Hz y pasa altos 4 kHz; medios = lo que queda
        let aLow = Float(exp(-2 * Double.pi * 250 / sampleRate))
        let aHigh = Float(exp(-2 * Double.pi * 4000 / sampleRate))
        var low: Float = 0, lp4k: Float = 0
        var out: [(Double, Double, Double)] = []
        out.reserveCapacity(count)
        var el = 0.0, em = 0.0, eh = 0.0, n = 0
        for i in 0..<frames {
            let x = 0.5 * (samples[i * 2] + samples[i * 2 + 1])
            low = (1 - aLow) * x + aLow * low
            lp4k = (1 - aHigh) * x + aHigh * lp4k
            let high = x - lp4k
            let mid = lp4k - low
            el += Double(low * low); em += Double(mid * mid); eh += Double(high * high)
            n += 1
            if n == per {
                // Los agudos y medios tienen menos energía: los realzamos para que se vean
                let l = sqrt(el), m = sqrt(em) * 1.6, h = sqrt(eh) * 3.0
                let top = max(l, m, h, 1e-9)
                out.append((l / top, m / top, h / top))
                el = 0; em = 0; eh = 0; n = 0
                if out.count == count { break }
            }
        }
        while out.count < count { out.append(out.last ?? (1, 1, 1)) }
        return out
    }
}
