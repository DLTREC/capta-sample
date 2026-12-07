import Foundation
import Accelerate

enum SliceMode: String, CaseIterable, Identifiable {
    case transients, grid, equal, manual
    var id: String { rawValue }
    var title: String {
        switch self {
        case .transients: return "Transientes"
        case .grid: return "Grilla"
        case .equal: return "Iguales"
        case .manual: return "Manual"
        }
    }
}

/// Motor del slicer: dónde cortar, cómo rechopear y cómo exportar.
/// Todos los tiempos en segundos absolutos dentro de la captura.
enum Slicer {
    static let maxSlices = 64

    // MARK: Dónde cortar

    /// Ataques detectados entre `a` y `b`. `sensitivity` 0…1 (más alto = más cortes).
    static func transients(_ clip: AudioClip, from a: Double, to b: Double, sensitivity: Double) -> [Double] {
        let fs = clip.sampleRate
        let region = clip.slice(from: a, to: b).mono
        let hop = 256, win = 1024
        guard region.count > win * 2 else { return [] }
        let n = (region.count - win) / hop
        var energy = [Float](repeating: 0, count: n)
        region.withUnsafeBufferPointer { p in
            for i in 0..<n {
                var e: Float = 0
                vDSP_svesq(p.baseAddress! + i * hop, 1, &e, vDSP_Length(win))
                energy[i] = log1p(e * 1000)
            }
        }
        var flux = [Float](repeating: 0, count: n)
        for i in 1..<n { flux[i] = max(0, energy[i] - energy[i - 1]) }
        let top = flux.max() ?? 0
        guard top > 0 else { return [] }
        for i in 0..<n { flux[i] /= top }

        let s = Float(min(1, max(0, sensitivity)))
        let delta: Float = 0.04 + (1 - s) * 0.45
        let minGap = Int(0.06 * fs / Double(hop))        // 60 ms entre cortes
        let localWin = 12
        var hits: [(Int, Float)] = []
        var last = -minGap
        for i in 2..<(n - 2) {
            let lo = max(0, i - localWin), hi = min(n - 1, i + localWin)
            var mean: Float = 0
            for k in lo...hi { mean += flux[k] }
            mean /= Float(hi - lo + 1)
            let isPeak = flux[i] >= flux[i - 1] && flux[i] >= flux[i + 1] && flux[i] >= flux[i - 2] && flux[i] >= flux[i + 2]
            if isPeak && flux[i] > mean * 1.4 + delta && i - last >= minGap {
                hits.append((i, flux[i]))
                last = i
            }
        }
        // Si hay demasiados, nos quedamos con los más fuertes
        if hits.count > maxSlices - 1 {
            hits = Array(hits.sorted { $0.1 > $1.1 }.prefix(maxSlices - 1)).sorted { $0.0 < $1.0 }
        }
        // Un hop antes: la energía sube un poco después del ataque real
        return hits.map { a + Double(max(0, $0.0 - 1) * hop) / fs }
            .filter { $0 > a + 0.01 && $0 < b - 0.01 }
            .map { snapToQuiet(clip, $0) }
    }

    /// Cortes cada 1/4, 1/8, 1/16 o 1/32 según el BPM (en 4/4).
    static func grid(from a: Double, to b: Double, bpm: Double, division: Int) -> [Double] {
        guard bpm > 0, division > 0 else { return [] }
        let step = 60 / bpm * 4 / Double(division)
        guard step > 0.005 else { return [] }
        var out: [Double] = []
        var t = a + step
        while t < b - 0.005 && out.count < maxSlices - 1 {
            out.append(t)
            t += step
        }
        return out
    }

    static func equal(from a: Double, to b: Double, count: Int) -> [Double] {
        guard count > 1 else { return [] }
        let step = (b - a) / Double(count)
        return (1..<count).map { a + Double($0) * step }
    }

    /// Lleva cada corte de la grilla al ataque más cercano (si hay uno a menos de `tolerance`).
    static func snap(_ cuts: [Double], to onsets: [Double], tolerance: Double) -> [Double] {
        guard !onsets.isEmpty else { return cuts }
        return cuts.map { c in
            let nearest = onsets.min { abs($0 - c) < abs($1 - c) }!
            return abs(nearest - c) <= tolerance ? nearest : c
        }
    }

    /// Corre el corte al punto más silencioso de los 3 ms anteriores, para evitar clicks.
    static func snapToQuiet(_ clip: AudioClip, _ t: Double) -> Double {
        let center = Int(t * clip.sampleRate)
        let back = Int(0.003 * clip.sampleRate)
        guard clip.frames > 0, center > 0, center < clip.frames else { return t }
        var best = center, bestV = Float.greatestFiniteMagnitude
        for i in max(0, center - back)...min(clip.frames - 1, center) {
            let v = abs(clip.samples[i * 2]) + abs(clip.samples[i * 2 + 1])
            if v < bestV { bestV = v; best = i }
        }
        return Double(best) / clip.sampleRate
    }

    /// Bordes completos: inicio, cortes ordenados y fin.
    static func bounds(start a: Double, end b: Double, cuts: [Double]) -> [Double] {
        let inner = Array(Set(cuts.filter { $0 > a + 0.005 && $0 < b - 0.005 })).sorted()
        return [a] + inner + [b]
    }

    // MARK: Slices y rechopeo

    static func slices(_ clip: AudioClip, bounds: [Double]) -> [AudioClip] {
        guard bounds.count >= 2 else { return [] }
        return (0..<(bounds.count - 1)).map { faded(clip.slice(from: bounds[$0], to: bounds[$0 + 1])) }
    }

    /// Nuevo orden al azar. Sin repetir = permutación; con repetir = cualquier slice en cada lugar.
    static func randomOrder(count: Int, allowRepeat: Bool) -> [Int] {
        guard count > 1 else { return Array(0..<count) }
        if allowRepeat {
            return (0..<count).map { _ in Int.random(in: 0..<count) }
        }
        var order = Array(0..<count)
        repeat { order.shuffle() } while order == Array(0..<count)
        return order
    }

    /// Arma el loop rechopeado respetando el largo de cada lugar del original (así se mantiene el groove):
    /// en el lugar i suena el slice order[i], recortado o completado con silencio.
    static func rechop(_ clip: AudioClip, bounds: [Double], order: [Int]) -> AudioClip {
        let pieces = slices(clip, bounds: bounds)
        guard !pieces.isEmpty, order.count == pieces.count else { return clip }
        var out: [Float] = []
        out.reserveCapacity(Int((bounds.last! - bounds.first!) * clip.sampleRate) * 2 + 16)
        for slot in 0..<pieces.count {
            let slotFrames = pieces[slot].frames
            let src = pieces[order[slot]]
            let take = min(slotFrames, src.frames)
            out.append(contentsOf: faded(AudioClip(samples: Array(src.samples[0..<(take * 2)]), sampleRate: clip.sampleRate)).samples)
            if slotFrames > take {
                out.append(contentsOf: [Float](repeating: 0, count: (slotFrames - take) * 2))
            }
        }
        return AudioClip(samples: out, sampleRate: clip.sampleRate)
    }

    /// Fundido de 2 ms al principio y al final de cada slice (sin clicks).
    static func faded(_ clip: AudioClip) -> AudioClip {
        var c = clip
        let f = min(c.frames / 2, Int(0.002 * c.sampleRate))
        guard f > 0 else { return c }
        for i in 0..<f {
            let g = Float(i) / Float(f)
            c.samples[i * 2] *= g
            c.samples[i * 2 + 1] *= g
            let j = c.frames - 1 - i
            c.samples[j * 2] *= g
            c.samples[j * 2 + 1] *= g
        }
        return c
    }
}

/// Estado del slicer en la pantalla de captura.
@MainActor
final class SlicerModel: ObservableObject {
    @Published var enabled = false
    @Published var mode: SliceMode = .transients
    @Published var sensitivity = 0.5
    @Published var division = 16
    @Published var snapToTransients = true
    @Published var equalCount = 8
    @Published var manualCuts: [Double] = []
    @Published var allowRepeat = false

    @Published private(set) var bounds: [Double] = []      // incluye inicio y fin
    @Published private(set) var rechopOrder: [Int]?
    @Published private(set) var rechopClip: AudioClip?
    @Published var computing = false

    var sliceCount: Int { max(0, bounds.count - 1) }

    func reset() {
        manualCuts = []
        bounds = []
        rechopOrder = nil
        rechopClip = nil
    }

    /// Recalcula los cortes (en segundo plano para transientes).
    func recompute(clip: AudioClip, start a: Double, end b: Double, bpm: Double?) async {
        let mode = self.mode, sens = sensitivity, div = division, snap = snapToTransients
        let count = equalCount, manual = manualCuts
        computing = true
        let result: [Double] = await Task.detached(priority: .userInitiated) { () -> [Double] in
            switch mode {
            case .transients:
                return Slicer.transients(clip, from: a, to: b, sensitivity: sens)
            case .grid:
                guard let bpm else { return [] }
                var cuts = Slicer.grid(from: a, to: b, bpm: bpm, division: div)
                if snap {
                    let onsets = Slicer.transients(clip, from: a, to: b, sensitivity: 0.7)
                    cuts = Slicer.snap(cuts, to: onsets, tolerance: 60 / bpm * 4 / Double(div) / 4)
                }
                return cuts
            case .equal:
                return Slicer.equal(from: a, to: b, count: count)
            case .manual:
                return manual
            }
        }.value
        computing = false
        let newBounds = Slicer.bounds(start: a, end: b, cuts: result)
        if newBounds != bounds {
            bounds = newBounds
            rechopOrder = nil
            rechopClip = nil
        }
    }

    func randomize(clip: AudioClip) {
        guard sliceCount > 1 else { return }
        let order = Slicer.randomOrder(count: sliceCount, allowRepeat: allowRepeat)
        rechopOrder = order
        rechopClip = Slicer.rechop(clip, bounds: bounds, order: order)
    }

    func clearRechop() {
        rechopOrder = nil
        rechopClip = nil
    }

    /// Manual: agrega un corte o borra el más cercano.
    func toggleManualCut(at t: Double, remove: Bool) {
        if remove {
            guard let nearest = manualCuts.min(by: { abs($0 - t) < abs($1 - t) }) else { return }
            manualCuts.removeAll { $0 == nearest }
        } else if manualCuts.count < Slicer.maxSlices - 1 {
            manualCuts.append(t)
        }
    }

    func sliceIndex(at t: Double) -> Int? {
        guard bounds.count >= 2 else { return nil }
        for i in 0..<(bounds.count - 1) where t >= bounds[i] && t < bounds[i + 1] { return i }
        return nil
    }

    func slice(_ i: Int, of clip: AudioClip) -> AudioClip? {
        guard i >= 0, i < sliceCount else { return nil }
        return Slicer.faded(clip.slice(from: bounds[i], to: bounds[i + 1]))
    }
}
