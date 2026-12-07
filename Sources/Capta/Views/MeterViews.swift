import SwiftUI

private let meterFloor = -48.0
private let warn = Theme.warn

private func fraction(_ db: Double) -> CGFloat {
    guard db.isFinite else { return 0 }
    return CGFloat(min(1, max(0, (db - meterFloor) / -meterFloor)))
}

/// Barras L/R de lo que suena ahora: pico (color) + RMS (relleno tenue) + LUFS short-term.
struct LiveMeterStrip: View {
    @ObservedObject var meter = LiveMeter.shared

    var body: some View {
        HStack(spacing: 10) {
            VStack(spacing: 3) {
                bar("L", peak: meter.peakL, rms: meter.rmsL)
                bar("R", peak: meter.peakR, rms: meter.rmsR)
                scale
            }
            VStack(alignment: .trailing, spacing: 1) {
                Text(Loudness.text(meter.shortTerm)).font(Theme.mono(15)).foregroundStyle(Theme.text)
                Text("LUFS S").font(.system(size: 9, weight: .semibold)).foregroundStyle(Theme.dim)
            }
            .frame(width: 54, alignment: .trailing)
            if let v = meter.macVolume, v < 0.98 {
                VStack(alignment: .trailing, spacing: 1) {
                    Text("\(Int((v * 100).rounded()))%").font(Theme.mono(13)).foregroundStyle(Theme.warn)
                    Text("VOL MAC").font(.system(size: 9, weight: .semibold)).foregroundStyle(Theme.dim)
                }
                .help("El volumen de la Mac no está al máximo. Si tu salida aplica el volumen antes de la captura, Capta graba más bajo. Probá subirlo a 100% y controlar el nivel desde la placa.")
            }
            Button { meter.resetClip() } label: {
                Circle().fill(meter.clipped ? Theme.rec : Theme.line).frame(width: 10, height: 10)
            }
            .buttonStyle(.plain)
            .help(meter.clipped ? "Clipeó (0 dBFS). Clic para resetear" : "Sin clip")
            .accessibilityLabel(meter.clipped ? "Clipeó, tocá para resetear" : "Sin clip")
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.card))
    }

    private func bar(_ label: String, peak: Double, rms: Double) -> some View {
        HStack(spacing: 6) {
            Text(label).font(Theme.mono(9)).foregroundStyle(Theme.dim).frame(width: 8)
            GeometryReader { g in
                let w = g.size.width
                ZStack(alignment: .leading) {
                    Rectangle().fill(Theme.well)
                    Rectangle()
                        .fill(LinearGradient(stops: [
                            .init(color: Theme.meterGreen, location: 0),
                            .init(color: Theme.meterGreen, location: 0.86),
                            .init(color: warn, location: 0.88),
                            .init(color: warn, location: 0.97),
                            .init(color: Theme.rec, location: 0.98)
                        ], startPoint: .leading, endPoint: .trailing))
                        .frame(width: w)
                        .mask(alignment: .leading) { Rectangle().frame(width: fraction(peak) * w) }
                    Rectangle().fill(Theme.text.opacity(0.22)).frame(width: fraction(rms) * w)
                }
                .clipShape(RoundedRectangle(cornerRadius: 2))
            }
            .frame(height: 6)
        }
    }

    private var scale: some View {
        HStack(spacing: 6) {
            Spacer().frame(width: 8)
            GeometryReader { g in
                ZStack(alignment: .topLeading) {
                    ForEach([-48, -36, -24, -12, -6, 0], id: \.self) { v in
                        Text("\(v)").font(.system(size: 8, design: .monospaced)).foregroundStyle(Theme.dim)
                            .fixedSize()
                            .offset(x: fraction(Double(v)) * g.size.width - (v == 0 ? 6 : 8))
                    }
                }
            }
            .frame(height: 10)
        }
    }
}

/// Datos del recorte seleccionado.
struct SelectionStatsRow: View {
    var stats: Loudness.Stats?

    var body: some View {
        HStack(spacing: 6) {
            cell("PICO", stats.map { Loudness.text($0.peakDB) }, "dBFS", warnIf: (stats?.peakDB ?? -99) > -0.1)
            cell("RMS", stats.map { Loudness.text($0.rmsDB) }, "dBFS")
            cell("INTEGRADO", stats.map { Loudness.text($0.integratedLUFS) }, "LUFS")
            cell("SHORT MÁX", stats.map { Loudness.text($0.shortTermMaxLUFS) }, "LUFS")
        }
    }

    private func cell(_ label: String, _ value: String?, _ unit: String, warnIf: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.system(size: 9, weight: .semibold)).tracking(0.4).foregroundStyle(Theme.dim)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value ?? "…").font(Theme.mono(14)).foregroundStyle(warnIf ? Theme.rec : Theme.text)
                Text(unit).font(.system(size: 9)).foregroundStyle(Theme.dim)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8).padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 9).fill(Theme.card))
    }
}

/// Normalizar al exportar: interruptor + objetivo + cuánto va a subir o bajar.
struct NormalizeRow: View {
    @EnvironmentObject var state: AppState
    var stats: Loudness.Stats?

    var body: some View {
        HStack(spacing: 10) {
            Toggle(isOn: $state.normalizeOnExport) {
                Text("Normalizar").font(.system(size: 13, weight: .semibold))
            }
            .toggleStyle(.switch).tint(Theme.accent).controlSize(.small)

            Picker("", selection: $state.normalizeMode) {
                ForEach(NormalizeMode.allCases) { m in Text(m.title).tag(m) }
            }
            .labelsHidden()
            .fixedSize()
            .disabled(!state.normalizeOnExport)

            Spacer()
            if state.normalizeOnExport, let s = stats {
                let g = state.normalizeMode.gain(for: s)
                VStack(alignment: .trailing, spacing: 1) {
                    Text((g.db >= 0 ? "+" : "") + String(format: "%.1f dB", g.db))
                        .font(Theme.mono(13)).foregroundStyle(Theme.accent)
                    if g.limitedByPeak {
                        Text("tope: pico -1 dBFS").font(.system(size: 9)).foregroundStyle(warn)
                    }
                }
            }
        }
        .padding(.horizontal, 12).frame(minHeight: 40)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.card))
        .help("Se aplica al escuchar y al arrastrar el recorte. El archivo guardado queda sin tocar.")
    }
}
