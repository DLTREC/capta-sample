import SwiftUI
import AppKit

/// Controles del slicer, debajo de la onda.
struct SlicerPanel: View {
    @ObservedObject var slicer: SlicerModel
    var bpm: Double?
    var rechopPlaying: Bool
    var shortcutsEnabled = true
    var onRandomize: () -> Void
    var onPlayRechop: () -> Void
    var onUseRechop: () -> Void
    var onExportSlices: () -> Void
    var exportRechop: () -> URL?

    var body: some View {
        VStack(spacing: 10) {
            Picker("", selection: $slicer.mode) {
                ForEach(SliceMode.allCases) { m in Text(m.title).tag(m) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            params

            HStack(spacing: 8) {
                Text(slicer.computing ? "buscando…" : "\(slicer.sliceCount) slices")
                    .font(Theme.mono(12)).foregroundStyle(Theme.dim)
                if slicer.sliceCount > 1 {
                    Text("· teclas 1–9 o clic para tocarlos").font(.system(size: 11)).foregroundStyle(Theme.dim)
                }
                Spacer()
                Button(action: onExportSlices) {
                    Label("Exportar slices", systemImage: "square.and.arrow.up")
                        .font(.system(size: 12))
                }
                .buttonStyle(.bordered)
                .disabled(slicer.sliceCount < 2)
                .help("Guarda cada slice como WAV en una carpeta, listos para soltar en un Drum Rack o la Maschine")
            }

            HStack(spacing: 10) {
                Button(action: onRandomize) {
                    Label("Randomizar", systemImage: "dice")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Theme.onAccent)
                        .padding(.horizontal, 14).frame(height: 38)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.accent))
                }
                .buttonStyle(.plain)
                .disabled(slicer.sliceCount < 2)
                .keyboardShortcut(shortcutsEnabled ? KeyboardShortcut("x", modifiers: []) : nil)
                .help("Rechopea los slices en otro orden, manteniendo el groove (X)")

                Toggle("Repetir slices", isOn: $slicer.allowRepeat)
                    .toggleStyle(.switch).controlSize(.small).tint(Theme.accent)
                    .font(.system(size: 12))
                Spacer()
            }

            if let order = slicer.rechopOrder, let clip = slicer.rechopClip {
                rechopRow(order: order, clip: clip)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.card))
    }

    @ViewBuilder private var params: some View {
        switch slicer.mode {
        case .transients:
            HStack(spacing: 10) {
                Text("Sensibilidad").font(.system(size: 12)).foregroundStyle(Theme.dim)
                Slider(value: $slicer.sensitivity, in: 0...1).tint(Theme.accent)
            }
        case .grid:
            HStack(spacing: 10) {
                Picker("", selection: $slicer.division) {
                    Text("1/4").tag(4)
                    Text("1/8").tag(8)
                    Text("1/16").tag(16)
                    Text("1/32").tag(32)
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 200)
                Toggle("Ajustar a transientes", isOn: $slicer.snapToTransients)
                    .toggleStyle(.switch).controlSize(.small).tint(Theme.accent)
                    .font(.system(size: 12))
                Spacer()
            }
            if bpm == nil {
                Text("Para la grilla hace falta el BPM. Esperá el análisis o activalo en Ajustes.")
                    .font(.system(size: 11)).foregroundStyle(Theme.rec)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        case .equal:
            Picker("", selection: $slicer.equalCount) {
                Text("4").tag(4)
                Text("8").tag(8)
                Text("16").tag(16)
                Text("32").tag(32)
            }
            .pickerStyle(.segmented).labelsHidden()
        case .manual:
            HStack {
                Text("Clic en la onda para cortar · ⌥ clic borra el corte más cercano")
                    .font(.system(size: 12)).foregroundStyle(Theme.dim)
                Spacer()
                Button("Borrar todos") { slicer.manualCuts = [] }
                    .buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(Theme.dim)
                    .disabled(slicer.manualCuts.isEmpty)
            }
        }
    }

    private func rechopRow(order: [Int], clip: AudioClip) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Button(action: onPlayRechop) {
                    Image(systemName: rechopPlaying ? "stop.fill" : "play.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.bg)
                        .frame(width: 34, height: 34)
                        .background(Circle().fill(Theme.text))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(rechopPlaying ? "Parar rechopeo" : "Escuchar rechopeo")

                VStack(alignment: .leading, spacing: 2) {
                    Text("Rechopeo").font(.system(size: 13, weight: .semibold))
                    Text(order.map { String($0 + 1) }.joined(separator: " "))
                        .font(Theme.mono(11)).foregroundStyle(Theme.dim).lineLimit(1).truncationMode(.tail)
                }
                Spacer()
                Button("Usar como captura", action: onUseRechop)
                    .buttonStyle(.bordered).font(.system(size: 12))
                    .help("Lo carga como una captura nueva: podés guardarlo, renombrarlo y seguir slicing")
            }
            RechopStrip(clip: clip)
                .id(order)
                .frame(height: 34)
                .onDrag {
                    guard let url = exportRechop() else { return NSItemProvider() }
                    return NSItemProvider(object: url as NSURL)
                }
                .onHover { inside in if inside { NSCursor.openHand.push() } else { NSCursor.pop() } }
                .help("Arrastrá el rechopeo a tu sesión")
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.bg))
    }
}

/// Onda chiquita del rechopeo (se arrastra entera).
struct RechopStrip: View {
    let clip: AudioClip
    @State private var peaks: [Float] = []

    var body: some View {
        Canvas { ctx, size in
            let n = peaks.count
            guard n > 0 else { return }
            let bw = size.width / CGFloat(n)
            for (i, p) in peaks.enumerated() {
                let h = max(1.5, CGFloat(p) * size.height)
                ctx.fill(Path(CGRect(x: CGFloat(i) * bw, y: (size.height - h) / 2, width: max(1, bw - 1), height: h)),
                         with: .color(Theme.accent))
            }
        }
        .background(RoundedRectangle(cornerRadius: 6).fill(Theme.well))
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .onAppear(perform: refresh)
        .onChange(of: clip.frames) { _, _ in refresh() }
        .onChange(of: clip.samples.first) { _, _ in refresh() }
    }

    private func refresh() {
        let raw = clip.peaks(count: 120)
        let top = max(raw.max() ?? 1, 0.0001)
        peaks = raw.map { $0 / top }
    }
}
