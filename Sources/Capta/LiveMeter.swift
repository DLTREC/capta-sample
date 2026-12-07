import Foundation
import Combine

/// Medidor en vivo de lo que está sonando ahora (lee del buffer de escucha).
/// Va aparte del estado general para que refrescar 20 veces por segundo no redibuje toda la app.
@MainActor
final class LiveMeter: ObservableObject {
    static let shared = LiveMeter()

    @Published var peakL: Double = -.infinity   // dBFS (con caída suave)
    @Published var peakR: Double = -.infinity
    @Published var rmsL: Double = -.infinity
    @Published var rmsR: Double = -.infinity
    @Published var shortTerm: Double = -.infinity  // LUFS, últimos 3 s
    @Published var clipped = false
    @Published var macVolume: Float?      // volumen de la Mac, para avisar si está bajo

    private var timer: Timer?
    private var tick = 0
    weak var source: RingBuffer?

    func start(_ ring: RingBuffer) {
        source = ring
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.update() }
        }
    }

    func stop() {
        timer?.invalidate(); timer = nil
        source = nil
        peakL = -.infinity; peakR = -.infinity; rmsL = -.infinity; rmsR = -.infinity
        shortTerm = -.infinity; clipped = false
    }

    private func update() {
        guard let ring = source else { return }
        let block = ring.snapshot(lastSeconds: 0.05)
        var pl: Float = 0, pr: Float = 0, sl: Double = 0, sr: Double = 0
        let n = block.count / 2
        if n > 0 {
            for i in 0..<n {
                let l = block[i * 2], r = block[i * 2 + 1]
                pl = max(pl, abs(l)); pr = max(pr, abs(r))
                sl += Double(l * l); sr += Double(r * r)
            }
            if pl >= 1 || pr >= 1 { clipped = true }
        }
        // Caída de ~20 dB por segundo, como un medidor de pico real
        let fall = 1.0
        peakL = max(Loudness.db(Double(pl)), (peakL.isFinite ? peakL : -90) - fall)
        peakR = max(Loudness.db(Double(pr)), (peakR.isFinite ? peakR : -90) - fall)
        if n > 0 {
            rmsL = Loudness.db(sqrt(sl / Double(n)))
            rmsR = Loudness.db(sqrt(sr / Double(n)))
        }
        tick += 1
        if tick % 20 == 1 { macVolume = AudioSys.outputVolume() }
        if tick % 10 == 0 { // short-term cada medio segundo
            let samples = ring.snapshot(lastSeconds: 3)
            let sampleRate = ring.sampleRate
            Task.detached(priority: .utility) {
                let st = Loudness.currentShortTerm(AudioClip(samples: samples, sampleRate: sampleRate))
                await MainActor.run { LiveMeter.shared.shortTerm = st }
            }
        }
    }

    func resetClip() { clipped = false }
}
