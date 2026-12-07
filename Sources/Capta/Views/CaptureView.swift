import SwiftUI
import AppKit

struct CaptureView: View {
    @EnvironmentObject var state: AppState
    @State private var selStart = 0.0   // 0…1
    @State private var selEnd = 1.0
    @State private var loop = true
    @State private var playing = false
    @State private var peaks: [Float] = []
    @State private var bandColors: [Color] = []
    @State private var editingName = false
    @State private var nameDraft = ""
    @FocusState private var nameFocused: Bool
    @State private var selStats: Loudness.Stats?
    @StateObject private var slicer = SlicerModel()
    @State private var playOffset: Double?      // desde dónde suena (segundos) para dibujar el playhead
    @State private var rechopPlaying = false
    @State private var playRate = 1.0
    private static let player = ClipPlayer()

    private var slicerKey: String {
        let bpm = state.current?.analysis.bpm ?? 0
        return "\(state.current?.id.uuidString ?? "-")|\(selStart)|\(selEnd)|\(slicer.enabled)|\(slicer.mode.rawValue)|\(slicer.sensitivity)|\(slicer.division)|\(slicer.snapToTransients)|\(slicer.equalCount)|\(slicer.manualCuts)|\(bpm)"
    }

    private var statsKey: String { "\(state.current?.id.uuidString ?? "-")|\(selStart)|\(selEnd)" }

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                sourceRow
                LiveMeterStrip()
                VisorView()
                captureButton
                if let item = state.current, let clip = state.currentClip {
                    titleRow(item, clip)
                    chips(item)
                    waveform(item, clip)
                    slicerSection(item, clip)
                    SelectionStatsRow(stats: selStats)
                    NormalizeRow(stats: selStats)
                    ProjectMatchRow(item: item)
                    transport(clip)
                } else {
                    emptyState
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 16)
        }
        .scrollIndicators(.never)
        .onAppear { refreshPeaks() }
        .onChange(of: state.current?.id) { _, _ in
            selStart = 0; selEnd = 1
            editingName = false
            selStats = nil
            slicer.reset()
            stop()
            refreshPeaks()
        }
        .task(id: slicerKey) {
            guard slicer.enabled, let clip = state.currentClip else { return }
            try? await Task.sleep(nanoseconds: 200_000_000)
            guard !Task.isCancelled else { return }
            await slicer.recompute(clip: clip, start: selStart * clip.duration, end: selEnd * clip.duration,
                                   bpm: state.current?.analysis.bpm)
        }
        .onReceive(NotificationCenter.default.publisher(for: .captaTogglePlay)) { _ in
            if !editingName { togglePlay() }
        }
        .onChange(of: state.normalizeOnExport) { _, _ in replayIfPlaying() }
        .onChange(of: state.normalizeMode) { _, _ in replayIfPlaying() }
        .onChange(of: state.matchEnabled) { _, _ in replayIfPlaying() }
        .onChange(of: state.matchMode) { _, _ in replayIfPlaying() }
        .onChange(of: state.projectKey) { _, _ in replayIfPlaying() }
        .onChange(of: state.projectBPM) { _, _ in replayIfPlaying() }
        .onChange(of: state.matchTempo) { _, _ in replayIfPlaying() }
        .onChange(of: state.matchKey) { _, _ in replayIfPlaying() }
        .task(id: statsKey) {
            // Espera a que termines de mover las manijas y mide el recorte
            try? await Task.sleep(nanoseconds: 150_000_000)
            guard !Task.isCancelled, let clip = state.currentClip else { return }
            let piece = clip.slice(from: selStart * clip.duration, to: selEnd * clip.duration)
            let stats = await Task.detached(priority: .userInitiated) { Loudness.analyze(piece) }.value
            if !Task.isCancelled { selStats = stats }
        }
    }

    private func replayIfPlaying() {
        guard playing, let clip = state.currentClip else { return }
        if rechopPlaying { rechopPlaying = false; toggleRechop() } else { play(clip) }
    }

    // MARK: Fuente

    private var sourceRow: some View {
        HStack {
            Menu {
                ForEach(SourceKind.allCases) { kind in
                    Button(kind.title) { state.sourceKind = kind; state.startListening() }
                }
            } label: {
                Label("Fuente: \(state.sourceLabel)", systemImage: "waveform.path")
                    .font(.system(size: 13))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .padding(.horizontal, 12).frame(height: 34)
            .background(Capsule().fill(Theme.card))
            .overlay(Capsule().stroke(Theme.line))
            Spacer()
            if state.recording {
                HStack(spacing: 6) {
                    Circle().fill(Theme.rec).frame(width: 8, height: 8)
                    Text("grabando").font(.system(size: 12)).foregroundStyle(Theme.rec)
                }
            }
        }
    }

    // MARK: Capturar (la estrella)

    private var captureButton: some View {
        Button { state.captureLast() } label: {
            HStack(spacing: 10) {
                Image(systemName: "clock.arrow.circlepath").font(.system(size: 18, weight: .semibold))
                VStack(alignment: .leading, spacing: 1) {
                    Text("Capturar lo que sonó").font(.system(size: 15, weight: .semibold))
                    Text("Últimos \(Int(state.bufferSeconds)) s").font(.system(size: 12)).opacity(0.7)
                }
                Spacer()
                Text("C").font(Theme.mono(13)).padding(.horizontal, 7).padding(.vertical, 3)
                    .background(RoundedRectangle(cornerRadius: 5).stroke(Theme.onAccent.opacity(0.5)))
            }
            .foregroundStyle(Theme.onAccent)
            .padding(.horizontal, 14).frame(height: 50)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(state.listening ? Theme.accent : Theme.dim))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .keyboardShortcut(editingName ? nil : KeyboardShortcut("c", modifiers: []))
        .disabled(!state.listening)
        .help("Toma lo que sonó en los últimos \(Int(state.bufferSeconds)) segundos")
    }

    // MARK: Nombre (doble clic para renombrar)

    private func titleRow(_ item: SampleItem, _ clip: AudioClip) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                if editingName {
                    TextField("Nombre", text: $nameDraft)
                        .textFieldStyle(.plain)
                        .font(.system(size: 14, weight: .semibold))
                        .focused($nameFocused)
                        .onSubmit { commitRename(item) }
                        .onExitCommand { editingName = false }
                        .onChange(of: nameFocused) { _, focused in if !focused { commitRename(item) } }
                } else {
                    Text(item.displayName)
                        .font(.system(size: 14, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                        .onTapGesture(count: 2) { beginRename(item) }
                        .help("Doble clic para cambiarle el nombre")
                }
                Text("\(String(format: "%.1f", clip.duration)) s · WAV \(Int(clip.sampleRate / 1000)) kHz / 24 bit")
                    .font(.system(size: 12)).foregroundStyle(Theme.dim)
            }
            Spacer()
            if state.currentIsSaved {
                Label("Guardado", systemImage: "checkmark")
                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.accent)
            } else {
                Button { state.saveCurrent() } label: {
                    Text("Guardar").font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.onAccent)
                        .padding(.horizontal, 12).frame(height: 32)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Theme.accent))
                }
                .buttonStyle(.plain)
                .keyboardShortcut(editingName ? nil : KeyboardShortcut("s", modifiers: .command))
                .help("Guardar en la biblioteca (⌘S)")
            }
            IconButton(systemName: "trash", label: state.currentIsSaved ? "Mover a la Papelera" : "Descartar", size: 32) {
                state.delete(item)
            }
        }
    }

    private func beginRename(_ item: SampleItem) {
        nameDraft = item.displayName
        editingName = true
        DispatchQueue.main.async { nameFocused = true }
    }

    private func commitRename(_ item: SampleItem) {
        guard editingName else { return }
        editingName = false
        state.rename(item, to: nameDraft)
    }

    // MARK: BPM / tono

    private func chips(_ item: SampleItem) -> some View {
        HStack(spacing: 8) {
            chip(label: "BPM",
                 value: item.analysis.bpm.map(AppState.bpmText) ?? (state.analyzing ? "…" : "—")) {
                smallButton("÷2") { state.scaleBPM(0.5) }
                smallButton("×2") { state.scaleBPM(2) }
            }
            chip(label: "Tono", value: item.analysis.key ?? (state.analyzing ? "…" : "—")) {
                if let rel = item.analysis.relativeKey {
                    smallButton("o \(rel)") { state.swapRelativeKey() }
                        .help("Si es la relativa, tocá para cambiar")
                }
            }
        }
    }

    private func chip<Extra: View>(label: String, value: String, @ViewBuilder extra: () -> Extra) -> some View {
        HStack(spacing: 6) {
            Text(label.uppercased()).font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.dim)
            Text(value).font(Theme.mono(18)).foregroundStyle(Theme.accent)
            Spacer(minLength: 4)
            extra()
        }
        .padding(.horizontal, 10).frame(height: 44)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.card))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Theme.line))
    }

    private func smallButton(_ t: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(t).font(.system(size: 12)).padding(.horizontal, 7).frame(minWidth: 30, minHeight: 26)
                .background(RoundedRectangle(cornerRadius: 6).fill(Theme.bg))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.line))
        }.buttonStyle(.plain)
    }

    // MARK: Onda (recorte con las manijas, arrastre desde la selección)

    private func waveform(_ item: SampleItem, _ clip: AudioClip) -> some View {
        VStack(spacing: 4) {
            TimelineView(.periodic(from: .now, by: 1.0 / 30)) { _ in
                WaveformTrimView(peaks: peaks, start: $selStart, end: $selEnd,
                                 playhead: playheadFraction(clip),
                                 markers: markerFractions(clip),
                                 colors: state.multibandWave ? bandColors : [],
                                 onTap: { frac in tapWave(at: frac, clip: clip) },
                                 exportSelection: {
                    state.exportSelection(start: selStart * clip.duration, end: selEnd * clip.duration, stats: selStats)
                })
            }
            .frame(height: 140)
            HStack {
                Text("inicio \(Self.fmt(selStart * clip.duration)) · dura \(Self.fmt((selEnd - selStart) * clip.duration))")
                Spacer()
                Text("arrastrá la selección a tu sesión")
            }
            .font(.system(size: 11, design: .monospaced)).foregroundStyle(Theme.dim)
        }
        .onChange(of: selStart) { _, _ in if playing && !rechopPlaying && !state.matchEnabled { play(clip) } }
        .onChange(of: selEnd) { _, _ in if playing && !rechopPlaying && !state.matchEnabled { play(clip) } }
    }

    // MARK: Transporte: loop · play · rec · todo

    private func transport(_ clip: AudioClip) -> some View {
        VStack(spacing: 14) {
            HStack(spacing: 6) {
                capsuleButton("arrow.left.and.right", "Seleccionar todo") { selStart = 0; selEnd = 1 }
                capsuleButton("repeat", loop ? "Loop activado" : "Loop desactivado", tint: loop ? Theme.accent : Theme.dim) {
                    loop.toggle()
                    if playing { play(clip) }
                }
                Button { playing ? stop() : play(clip) } label: {
                    Image(systemName: playing ? "stop.fill" : "play.fill")
                        .font(.system(size: 17))
                        .foregroundStyle(Theme.bg)
                        .frame(width: 46, height: 46)
                        .background(Circle().fill(Theme.text))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(playing ? "Parar" : "Reproducir")
                capsuleButton("backward.end.fill", "Volver al inicio") { if playing { play(clip) } }
                capsuleButton("square.and.arrow.down", state.currentIsSaved ? "Guardado" : "Guardar (⌘S)",
                              tint: state.currentIsSaved ? Theme.accent : Theme.text) { state.saveCurrent() }
            }
            .padding(4)
            .background(Capsule().fill(Theme.card))
            .overlay(Capsule().stroke(Theme.line, lineWidth: 0.5))

            recButton(size: 58)
        }
        .frame(maxWidth: .infinity)
    }

    private func capsuleButton(_ icon: String, _ label: String, tint: Color = Theme.text, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 40, height: 40)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .help(label)
        .accessibilityLabel(label)
    }

    private func recButton(size: CGFloat) -> some View {
        Button { state.toggleRecording() } label: {
            ZStack {
                Circle().stroke(Theme.rec, lineWidth: 2).frame(width: size, height: size)
                if state.recording {
                    RoundedRectangle(cornerRadius: 4).fill(Theme.rec).frame(width: size * 0.36, height: size * 0.36)
                } else {
                    Circle().fill(Theme.rec).frame(width: size * 0.6, height: size * 0.6)
                }
            }
        }
        .buttonStyle(.plain)
        .keyboardShortcut(editingName ? nil : KeyboardShortcut("r", modifiers: []))
        .disabled(!state.listening)
        .accessibilityLabel(state.recording ? "Parar grabación" : "Grabar desde ahora")
        .help(state.recording ? "Parar grabación (R)" : "Grabar desde ahora (R)")
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Spacer(minLength: 24)
            Image(systemName: "waveform").font(.system(size: 40)).foregroundStyle(Theme.accent)
            Text("Cuando suene algo que te guste,\ntocá Capturar")
                .multilineTextAlignment(.center).font(.system(size: 16, weight: .semibold))
            Text("Capta está escuchando \(state.sourceLabel) y guarda los últimos \(Int(state.bufferSeconds)) segundos. También podés grabar desde ahora.")
                .multilineTextAlignment(.center).font(.system(size: 13)).foregroundStyle(Theme.dim)
            recButton(size: 52)
            if !state.listening {
                Button("Reconectar") { state.startListening() }
                    .buttonStyle(.borderedProminent)
            }
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: Reproducción

    private func play(_ clip: AudioClip, from t: Double? = nil) {
        guard let piece = state.processedSelection(start: selStart * clip.duration,
                                                   end: selEnd * clip.duration, stats: selStats) else { return }
        let rate = state.matchPlan?.rate ?? 1
        let startAt = t.map { max(0, ($0 - selStart * clip.duration) / rate) } ?? 0
        Self.player.play(piece, loop: loop, startAt: startAt)
        playing = true
        rechopPlaying = false
        playOffset = selStart * clip.duration
        playRate = rate
    }

    private func togglePlay() {
        guard let clip = state.currentClip else { return }
        playing ? stop() : play(clip)
    }

    private func playSlice(_ i: Int, clip: AudioClip) {
        guard let raw = slicer.slice(i, of: clip) else { return }
        Self.player.play(state.finalize(raw), loop: false)
        playing = true
        rechopPlaying = false
        playOffset = slicer.bounds[i]
        playRate = state.matchPlan?.rate ?? 1
    }

    private func toggleRechop() {
        if rechopPlaying { stop(); return }
        guard let r = slicer.rechopClip else { return }
        Self.player.play(state.finalize(r), loop: loop)
        playing = true
        rechopPlaying = true
        playOffset = nil
    }

    private func stop() {
        Self.player.stop()
        playing = false
        rechopPlaying = false
    }

    private func playheadFraction(_ clip: AudioClip) -> Double? {
        guard playing, clip.duration > 0 else { return nil }
        if !Self.player.isPlaying {
            DispatchQueue.main.async { playing = false; rechopPlaying = false }
            return nil
        }
        guard let off = playOffset else { return nil }
        return (off + Self.player.position * playRate) / clip.duration
    }

    // MARK: Slicer

    private func markerFractions(_ clip: AudioClip) -> [Double] {
        guard slicer.enabled, slicer.bounds.count > 2, clip.duration > 0 else { return [] }
        return slicer.bounds.dropFirst().dropLast().map { $0 / clip.duration }
    }

    private func tapWave(at frac: Double, clip: AudioClip) {
        let t = min(max(0, frac), 1) * clip.duration
        guard slicer.enabled else {
            // Clic en la onda: mueve el playhead y reproduce desde ahí
            let a = selStart * clip.duration, b = selEnd * clip.duration
            play(clip, from: min(max(t, a), b - 0.01))
            return
        }
        if slicer.mode == .manual {
            guard t > selStart * clip.duration, t < selEnd * clip.duration else { return }
            slicer.toggleManualCut(at: t, remove: NSEvent.modifierFlags.contains(.option))
        } else if let i = slicer.sliceIndex(at: t) {
            playSlice(i, clip: clip)
        }
    }

    @ViewBuilder
    private func slicerSection(_ item: SampleItem, _ clip: AudioClip) -> some View {
        if slicer.enabled {
            VStack(spacing: 6) {
                HStack {
                    SectionLabel(text: "Slicer")
                    Button { slicer.enabled = false; slicer.reset() } label: {
                        Image(systemName: "xmark").font(.system(size: 11))
                    }
                    .buttonStyle(.plain).foregroundStyle(Theme.dim).accessibilityLabel("Cerrar slicer")
                }
                SlicerPanel(slicer: slicer,
                            bpm: item.analysis.bpm,
                            rechopPlaying: rechopPlaying,
                            shortcutsEnabled: !editingName,
                            onRandomize: {
                                slicer.randomize(clip: clip)
                                if rechopPlaying || playing { stop(); toggleRechop() }
                            },
                            onPlayRechop: toggleRechop,
                            onUseRechop: {
                                if let r = slicer.rechopClip { stop(); state.load(r) }
                            },
                            onExportSlices: {
                                state.exportSlices(Slicer.slices(clip, bounds: slicer.bounds))
                            },
                            exportRechop: {
                                guard let r = slicer.rechopClip, let o = slicer.rechopOrder else { return nil }
                                return state.exportRechop(r, order: o)
                            })
            }
            .background(sliceKeys(clip))
        } else {
            Button { slicer.enabled = true } label: {
                Label("Slicear este recorte", systemImage: "scissors")
                    .font(.system(size: 13, weight: .semibold))
                    .frame(maxWidth: .infinity, minHeight: 36)
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Theme.line))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    /// Teclas 1–9 tocan los slices.
    private func sliceKeys(_ clip: AudioClip) -> some View {
        ZStack {
            ForEach(0..<min(9, slicer.sliceCount), id: \.self) { i in
                Button("") { playSlice(i, clip: clip) }
                    .keyboardShortcut(editingName ? nil : KeyboardShortcut(KeyEquivalent(Character(String(i + 1))), modifiers: []))
                    .opacity(0)
                    .frame(width: 0, height: 0)
                    .accessibilityHidden(true)
            }
        }
    }

    private func refreshPeaks() {
        guard let clip = state.currentClip else { peaks = []; bandColors = []; return }
        let raw = clip.peaks(count: 160)
        let top = max(raw.max() ?? 1, 0.0001)
        peaks = raw.map { $0 / top }
        bandColors = []
        let id = state.current?.id
        Task.detached(priority: .userInitiated) {
            let c = clip.bandColors(count: 160)
            await MainActor.run {
                guard AppState.shared.current?.id == id else { return }
                // Mezcla RGB, con un piso para que ninguna barra quede negra
                bandColors = c.map { Color(.sRGB, red: 0.25 + 0.75 * $0.r, green: 0.25 + 0.75 * $0.g, blue: 0.3 + 0.7 * $0.b) }
            }
        }
    }

    static func fmt(_ s: Double) -> String {
        let m = Int(s) / 60
        let rest = s - Double(m * 60)
        return String(format: "%d:%05.2f", m, rest)
    }
}

/// Forma de onda: las manijas recortan y la zona seleccionada se arrastra a la sesión.
struct WaveformTrimView: View {
    let peaks: [Float]
    @Binding var start: Double
    @Binding var end: Double
    var playhead: Double?
    var markers: [Double] = []           // cortes del slicer (0…1)
    var colors: [Color] = []             // multibanda (vacío = color de acento)
    var onTap: ((Double) -> Void)? = nil
    var exportSelection: () -> URL?

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.well)
                    .contentShape(Rectangle())
                    .simultaneousGesture(SpatialTapGesture(coordinateSpace: .named("wave"))
                        .onEnded { v in onTap?(Double(v.location.x / w)) })
                Canvas { ctx, size in
                    let n = peaks.count
                    guard n > 0 else { return }
                    let inset: CGFloat = 8
                    let bw = (size.width - inset * 2) / CGFloat(n)
                    for (i, p) in peaks.enumerated() {
                        let frac = (Double(i) + 0.5) / Double(n)
                        let inside = frac >= start && frac <= end
                        let h = max(2, CGFloat(p) * size.height * 0.9)
                        let rect = CGRect(x: inset + CGFloat(i) * bw, y: (size.height - h) / 2,
                                          width: max(1, bw - 1), height: h)
                        let color: Color
                        if colors.count == n {
                            color = inside ? colors[i] : colors[i].opacity(0.3)
                        } else {
                            color = inside ? Theme.accent : Theme.barDim
                        }
                        ctx.fill(Path(roundedRect: rect, cornerRadius: 1), with: .color(color))
                    }
                }
                .allowsHitTesting(false)

                // Zona seleccionada: se agarra y se suelta en Ableton / Logic / Finder
                Rectangle().fill(Theme.accent.opacity(0.16))
                    .frame(width: max(0, CGFloat(end - start) * w))
                    .contentShape(Rectangle())
                    .offset(x: CGFloat(start) * w)
                    .onDrag {
                        guard let url = exportSelection() else { return NSItemProvider() }
                        return NSItemProvider(object: url as NSURL)
                    }
                    .simultaneousGesture(SpatialTapGesture(coordinateSpace: .named("wave"))
                        .onEnded { v in onTap?(Double(v.location.x / w)) })
                    .onHover { inside in
                        if inside { NSCursor.openHand.push() } else { NSCursor.pop() }
                    }
                    .help("Arrastrá para soltar el recorte en tu sesión")

                if !markers.isEmpty {
                    Canvas { ctx, size in
                        let edges = [start] + markers + [end]
                        for m in markers {
                            let x = CGFloat(m) * size.width
                            ctx.fill(Path(CGRect(x: x - 0.75, y: 0, width: 1.5, height: size.height)),
                                     with: .color(Theme.text.opacity(0.85)))
                        }
                        if edges.count <= 33 {
                            for i in 0..<(edges.count - 1) {
                                let cx = CGFloat((edges[i] + edges[i + 1]) / 2) * size.width
                                ctx.draw(Text("\(i + 1)").font(.system(size: 9, weight: .bold, design: .monospaced))
                                            .foregroundColor(Theme.text.opacity(0.8)),
                                         at: CGPoint(x: cx, y: 9))
                            }
                        }
                    }
                    .allowsHitTesting(false)
                }

                handle(x: CGFloat(start) * w) { x in start = min(max(0, Double(x / w)), end - 0.01) }
                handle(x: CGFloat(end) * w) { x in end = max(min(1, Double(x / w)), start + 0.01) }
                if let p = playhead {
                    Rectangle().fill(Theme.text).frame(width: 2).offset(x: CGFloat(p) * w - 1).allowsHitTesting(false)
                }
            }
            .coordinateSpace(name: "wave")
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Theme.line, lineWidth: 1).allowsHitTesting(false))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    private func handle(x: CGFloat, onDrag: @escaping (CGFloat) -> Void) -> some View {
        ZStack {
            Rectangle().fill(Color.clear).frame(width: 18)
            Rectangle().fill(Theme.accent).frame(width: 3)
        }
        .contentShape(Rectangle())
        .offset(x: x - 9)
        .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("wave"))
            .onChanged { v in onDrag(v.location.x) })
        .onHover { inside in
            if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
        }
    }
}
