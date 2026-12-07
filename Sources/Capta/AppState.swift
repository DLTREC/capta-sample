import Foundation
import AppKit
import SwiftUI

enum SourceKind: String, CaseIterable, Codable, Identifiable {
    case system, mic
    var id: String { rawValue }
    var title: String {
        switch self {
        case .system: return "Todo el sistema"
        case .mic: return "Micrófono o placa"
        }
    }
    var subtitle: String {
        switch self {
        case .system: return "Todo lo que suena en la Mac: Spotify, Tidal, YouTube, Ableton, Logic…"
        case .mic: return "Una entrada física: el mic de la Mac o tu placa (ej. Apollo Twin)"
        }
    }
    var tag: String {
        switch self {
        case .system: return "SYS"
        case .mic: return "MIC"
        }
    }
}

enum MainTab: String { case captura, biblioteca, ajustes }

struct SampleItem: Codable, Identifiable, Equatable {
    var id = UUID()
    var fileName: String
    var source: String
    var date: Date
    var duration: Double
    var analysis = Analysis.Result()

    var displayName: String { (fileName as NSString).deletingPathExtension }
}

@MainActor
final class AppState: ObservableObject {
    static let shared = AppState()

    // MARK: Ajustes (persisten)
    @Published var onboardingDone = UserDefaults.standard.bool(forKey: "onboardingDone") {
        didSet { UserDefaults.standard.set(onboardingDone, forKey: "onboardingDone") }
    }
    @Published var sourceKind = SourceKind(rawValue: UserDefaults.standard.string(forKey: "sourceKind") ?? "") ?? .system {
        didSet { UserDefaults.standard.set(sourceKind.rawValue, forKey: "sourceKind") }
    }
    @Published var micUID = UserDefaults.standard.string(forKey: "micUID") ?? "" {
        didSet { UserDefaults.standard.set(micUID, forKey: "micUID") }
    }
    @Published var bufferSeconds = UserDefaults.standard.object(forKey: "bufferSeconds") as? Double ?? 60 {
        didSet { UserDefaults.standard.set(bufferSeconds, forKey: "bufferSeconds") }
    }
    @Published var folderPath = UserDefaults.standard.string(forKey: "folderPath")
        ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Music/Capta").path {
        didSet { UserDefaults.standard.set(folderPath, forKey: "folderPath") }
    }
    @Published var analyzeOnCapture = UserDefaults.standard.object(forKey: "analyzeOnCapture") as? Bool ?? true {
        didSet { UserDefaults.standard.set(analyzeOnCapture, forKey: "analyzeOnCapture") }
    }
    @Published var normalizeOnExport = UserDefaults.standard.object(forKey: "normalizeOnExport") as? Bool ?? true {
        didSet { UserDefaults.standard.set(normalizeOnExport, forKey: "normalizeOnExport") }
    }
    @Published var normalizeMode = NormalizeMode(rawValue: UserDefaults.standard.string(forKey: "normalizeMode") ?? "") ?? .peak1 {
        didSet { UserDefaults.standard.set(normalizeMode.rawValue, forKey: "normalizeMode") }
    }
    @Published var appearance = Appearance(rawValue: UserDefaults.standard.string(forKey: "appearance") ?? "") ?? .system {
        didSet { UserDefaults.standard.set(appearance.rawValue, forKey: "appearance"); applyAppearance() }
    }
    /// Arranca escondida en la barra de menú al prender la Mac, así ⌃⌥⌘C siempre responde.
    @Published var launchAtLogin = UserDefaults.standard.object(forKey: "launchAtLogin") as? Bool ?? true {
        didSet { UserDefaults.standard.set(launchAtLogin, forKey: "launchAtLogin"); LoginItem.set(launchAtLogin) }
    }

    func applyAppearance() {
        NSApp.appearance = appearance.nsAppearance
    }

    // Llevar a mi proyecto
    @Published var matchEnabled = UserDefaults.standard.bool(forKey: "matchEnabled") {
        didSet { UserDefaults.standard.set(matchEnabled, forKey: "matchEnabled") }
    }
    @Published var projectBPM = UserDefaults.standard.object(forKey: "projectBPM") as? Double ?? 90 {
        didSet { UserDefaults.standard.set(projectBPM, forKey: "projectBPM") }
    }
    @Published var projectKey = UserDefaults.standard.string(forKey: "projectKey") ?? "Am" {
        didSet { UserDefaults.standard.set(projectKey, forKey: "projectKey") }
    }
    @Published var matchTempo = UserDefaults.standard.object(forKey: "matchTempo") as? Bool ?? true {
        didSet { UserDefaults.standard.set(matchTempo, forKey: "matchTempo") }
    }
    @Published var matchKey = UserDefaults.standard.object(forKey: "matchKey") as? Bool ?? true {
        didSet { UserDefaults.standard.set(matchKey, forKey: "matchKey") }
    }
    @Published var matchMode = MatchMode(rawValue: UserDefaults.standard.string(forKey: "matchMode") ?? "") ?? .stretch {
        didSet { UserDefaults.standard.set(matchMode.rawValue, forKey: "matchMode") }
    }

    /// Plan de ajuste para la captura actual (nil si está apagado).
    var matchPlan: MatchPlan? {
        guard matchEnabled, let item = current else { return nil }
        let p = ProjectMatch.plan(sampleBPM: item.analysis.bpm, sampleKey: item.analysis.key,
                                  projectBPM: projectBPM, projectKey: projectKey,
                                  adjustTempo: matchTempo, adjustKey: matchKey, mode: matchMode)
        return p.isIdentity ? nil : p
    }

    var folderURL: URL { URL(fileURLWithPath: folderPath, isDirectory: true) }

    /// Las capturas viven acá hasta que tocás Guardar.
    let tempURL: URL = {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("Capta", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }()

    // MARK: Estado
    @Published var tab: MainTab = .captura
    @Published var listening = false
    @Published var recording = false
    @Published var errorMessage: String?
    @Published var current: SampleItem?
    @Published var currentClip: AudioClip?
    @Published var library: [SampleItem] = []
    @Published var analyzing = false
    @Published var captureInfo = ""
    @Published var showVisor = UserDefaults.standard.object(forKey: "showVisor") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showVisor, forKey: "showVisor") }
    }
    /// Onda coloreada por bandas (graves rojo, medios verde, agudos azul), como MiniMeters.
    @Published var multibandWave = UserDefaults.standard.object(forKey: "multibandWave") as? Bool ?? true {
        didSet { UserDefaults.standard.set(multibandWave, forKey: "multibandWave") }
    }
    /// Captura directa (sin la mezcla estéreo de macOS). Ver TapSource.
    @Published var directCapture = UserDefaults.standard.object(forKey: "directCapture") as? Bool ?? true {
        didSet { UserDefaults.standard.set(directCapture, forKey: "directCapture") }
    }

    var showWindow: (() -> Void)?

    private var tap: TapSource?
    private var input: InputSource?
    private var ring: RingBuffer?

    private init() {
        loadLibrary()
    }

    // MARK: Fuente actual

    var sourceLabel: String {
        switch sourceKind {
        case .system: return "Sistema"
        case .mic: return micUID.isEmpty ? "Micrófono" : (AudioSys.inputDevices().first { $0.uid == micUID }?.name ?? "Entrada")
        }
    }

    // MARK: Escucha (buffer siempre activo)

    func startListening() {
        stopListening()
        errorMessage = nil
        let kind = sourceKind
        Task {
            do {
                switch kind {
                case .system:
                    let t = TapSource()
                    let sr = try t.prepare(.system, direct: directCapture)
                    let r = RingBuffer(sampleRate: sr, seconds: bufferSeconds)
                    try t.start(into: r)
                    tap = t; ring = r
                    captureInfo = t.info
                    LiveMeter.shared.start(r)
                case .mic:
                    guard await InputSource.requestMicPermission() else {
                        throw CAError.message("Capta necesita permiso de micrófono. Activalo en Ajustes del Sistema › Privacidad y seguridad › Micrófono.")
                    }
                    let i = InputSource()
                    let sr = try i.prepare(deviceUID: micUID.isEmpty ? nil : micUID)
                    let r = RingBuffer(sampleRate: sr, seconds: bufferSeconds)
                    try i.start(into: r)
                    input = i; ring = r
                    captureInfo = "\(sourceLabel) · \(Int(sr)) Hz"
                    LiveMeter.shared.start(r)
                }
                listening = true
            } catch {
                listening = false
                errorMessage = error.localizedDescription
            }
        }
    }

    func stopListening() {
        tap?.stop(); tap = nil
        input?.stop(); input = nil
        ring = nil
        LiveMeter.shared.stop()
        listening = false
        recording = false
    }

    // MARK: Capturar

    /// Botón "Capturar": toma lo que sonó en los últimos N segundos (como Capture Recording de Logic).
    func captureLast() {
        guard let ring else {
            errorMessage = "Capta no está escuchando. Tocá Reconectar en Ajustes."
            return
        }
        let samples = ring.snapshot()
        guard !samples.isEmpty else {
            errorMessage = "Todavía no sonó nada."
            return
        }
        load(AudioClip(samples: samples, sampleRate: ring.sampleRate))
    }

    func toggleRecording() {
        guard let ring else {
            errorMessage = "Capta no está escuchando. Tocá Reconectar en Ajustes."
            return
        }
        if ring.isRecording {
            let samples = ring.stopRecording()
            recording = false
            if !samples.isEmpty { load(AudioClip(samples: samples, sampleRate: ring.sampleRate)) }
        } else {
            ring.startRecording()
            recording = true
        }
    }

    /// Carga la captura en la ventana como archivo temporal (no entra a la biblioteca hasta Guardar).
    func load(_ clip: AudioClip) {
        discardIfUnsaved()
        let base = "\(sourceLabel) \(Self.fileDate.string(from: Date()))"
        let url = uniqueURL(base: sanitize(base), in: tempURL)
        do {
            try WavIO.write(clip, to: url)
        } catch {
            errorMessage = "No se pudo preparar la captura: \(error.localizedDescription)"
            return
        }
        let item = SampleItem(fileName: url.lastPathComponent, source: sourceLabel, date: Date(), duration: clip.duration)
        current = item
        currentClip = clip
        tab = .captura
        errorMessage = nil
        showWindow?()

        guard analyzeOnCapture else { return }
        analyzing = true
        let id = item.id
        Task.detached(priority: .userInitiated) {
            let result = Analysis.analyze(clip)
            await MainActor.run {
                let state = AppState.shared
                state.analyzing = false
                if state.current?.id == id { state.current?.analysis = result }
                if let idx = state.library.firstIndex(where: { $0.id == id }) {
                    state.library[idx].analysis = result
                    state.saveLibrary()
                }
            }
        }
    }

    // MARK: Guardar / descartar / borrar

    func isSaved(_ item: SampleItem) -> Bool { library.contains { $0.id == item.id } }
    var currentIsSaved: Bool { current.map(isSaved) ?? false }

    func url(for item: SampleItem) -> URL {
        (isSaved(item) ? folderURL : tempURL).appendingPathComponent(item.fileName)
    }

    /// Mueve la captura a tu carpeta y la suma a la biblioteca.
    func saveCurrent() {
        guard var item = current, !isSaved(item) else { return }
        let fm = FileManager.default
        try? fm.createDirectory(at: folderURL, withIntermediateDirectories: true)
        let dest = uniqueURL(base: item.displayName, in: folderURL)
        do {
            try fm.moveItem(at: tempURL.appendingPathComponent(item.fileName), to: dest)
        } catch {
            errorMessage = "No se pudo guardar: \(error.localizedDescription)"
            return
        }
        item.fileName = dest.lastPathComponent
        library.insert(item, at: 0)
        current = item
        saveLibrary()
    }

    /// Descarta la captura actual si no se guardó.
    func discardIfUnsaved() {
        guard let item = current, !isSaved(item) else { return }
        try? FileManager.default.removeItem(at: tempURL.appendingPathComponent(item.fileName))
        current = nil
        currentClip = nil
    }

    /// Manda el archivo a la Papelera (se puede recuperar desde ahí).
    func delete(_ item: SampleItem) {
        if isSaved(item) {
            try? FileManager.default.trashItem(at: folderURL.appendingPathComponent(item.fileName), resultingItemURL: nil)
            library.removeAll { $0.id == item.id }
            saveLibrary()
        } else {
            try? FileManager.default.removeItem(at: tempURL.appendingPathComponent(item.fileName))
        }
        if current?.id == item.id { current = nil; currentClip = nil }
    }

    func open(_ item: SampleItem) {
        do {
            let clip = try WavIO.read(url(for: item))
            if current?.id != item.id { discardIfUnsaved() }
            currentClip = clip
            current = item
            tab = .captura
        } catch {
            errorMessage = "No encuentro \(item.fileName) en la carpeta."
        }
    }

    // MARK: Renombrar (también renombra el WAV)

    func rename(_ item: SampleItem, to newName: String) {
        let clean = sanitize(newName.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !clean.isEmpty, clean != item.displayName else { return }
        let dir = isSaved(item) ? folderURL : tempURL
        let dest = uniqueURL(base: clean, in: dir)
        do {
            try FileManager.default.moveItem(at: dir.appendingPathComponent(item.fileName), to: dest)
        } catch {
            errorMessage = "No se pudo renombrar: \(error.localizedDescription)"
            return
        }
        var updated = item
        updated.fileName = dest.lastPathComponent
        if let idx = library.firstIndex(where: { $0.id == item.id }) {
            library[idx] = updated
            saveLibrary()
        }
        if current?.id == item.id { current = updated }
    }

    // MARK: BPM / tono manual

    func scaleBPM(_ factor: Double) {
        guard var c = current, let bpm = c.analysis.bpm else { return }
        c.analysis.bpm = (bpm * factor * 2).rounded() / 2
        update(c)
    }

    func swapRelativeKey() {
        guard var c = current, let k = c.analysis.key, let r = c.analysis.relativeKey else { return }
        c.analysis.key = r
        c.analysis.relativeKey = k
        update(c)
    }

    private func update(_ item: SampleItem) {
        current = item
        if let idx = library.firstIndex(where: { $0.id == item.id }) {
            library[idx] = item
            saveLibrary()
        }
    }

    // MARK: Exportar recorte (para arrastrar a Ableton / Logic)

    /// Recorte listo para exportar o escuchar: con la normalización aplicada si está activada.
    func processedSelection(start: Double, end: Double, stats: Loudness.Stats?) -> AudioClip? {
        guard let clip = currentClip else { return nil }
        let piece = clip.slice(from: start, to: end)
        guard piece.frames > 0 else { return nil }
        return finalize(piece, stats: stats)
    }

    /// Ajuste al proyecto (si está activo) y después normalización (si está activa).
    func finalize(_ clip: AudioClip, stats: Loudness.Stats? = nil) -> AudioClip {
        var out = clip
        var s = stats
        if let plan = matchPlan {
            do {
                out = try ProjectMatch.render(out, plan: plan)
                s = nil
            } catch {
                errorMessage = error.localizedDescription
            }
        }
        if normalizeOnExport {
            out = out.applyingGain(db: normalizeMode.gain(for: s ?? Loudness.analyze(out)).db)
        }
        return out
    }

    /// BPM y tono para el nombre del archivo (los del proyecto si se ajustó).
    private func exportTags(_ item: SampleItem) -> String {
        var bpm = item.analysis.bpm
        var key = item.analysis.key
        if let plan = matchPlan {
            if matchTempo, plan.fromBPM != nil { bpm = projectBPM }
            if plan.mode == .stretch, matchKey, plan.fromKey != nil { key = projectKey }
            if plan.mode == .repitch { key = nil }
        }
        var t = ""
        if let bpm { t += " \(Self.bpmText(bpm))bpm" }
        if let key { t += " \(key)" }
        return t
    }

    func exportSelection(start: Double, end: Double, stats: Loudness.Stats? = nil) -> URL? {
        guard let item = current, let piece = processedSelection(start: start, end: end, stats: stats) else { return nil }
        let dir = folderURL.appendingPathComponent("Recortes", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = uniqueURL(base: item.displayName + exportTags(item), in: dir)
        do { try WavIO.write(piece, to: url); return url } catch { return nil }
    }

    // MARK: Slicer: exportar slices y rechopeo


    /// Cada slice como WAV numerado en Slices/<nombre>/, y abre la carpeta.
    func exportSlices(_ pieces: [AudioClip]) {
        guard let item = current, !pieces.isEmpty else { return }
        let base = item.displayName + exportTags(item)
        let dir = uniqueFolder(base: base, in: folderURL.appendingPathComponent("Slices", isDirectory: true))
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            for (i, p) in pieces.enumerated() {
                let name = String(format: "%02d", i + 1) + " " + item.displayName + ".wav"
                try WavIO.write(finalize(p), to: dir.appendingPathComponent(name))
            }
            NSWorkspace.shared.open(dir)
        } catch {
            errorMessage = "No se pudieron exportar los slices: \(error.localizedDescription)"
        }
    }

    /// El loop rechopeado como WAV en Recortes (para arrastrarlo a la sesión).
    func exportRechop(_ clip: AudioClip, order: [Int]) -> URL? {
        guard let item = current else { return nil }
        let dir = folderURL.appendingPathComponent("Recortes", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = uniqueURL(base: item.displayName + " rechop" + exportTags(item), in: dir)
        do { try WavIO.write(finalize(clip), to: url); return url } catch { return nil }
    }

    private func uniqueFolder(base: String, in dir: URL) -> URL {
        var url = dir.appendingPathComponent(sanitize(base), isDirectory: true)
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = dir.appendingPathComponent("\(sanitize(base)) \(n)", isDirectory: true)
            n += 1
        }
        return url
    }

    // MARK: Carpeta

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Usar esta carpeta"
        panel.directoryURL = folderURL
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let url = panel.url {
            folderPath = url.path
            loadLibrary()
        }
    }

    func revealFolder() {
        try? FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
        NSWorkspace.shared.open(folderURL)
    }

    // MARK: Biblioteca (índice en la carpeta)

    private var libraryURL: URL { folderURL.appendingPathComponent(".capta-biblioteca.json") }

    func loadLibrary() {
        guard let data = try? Data(contentsOf: libraryURL),
              let items = try? JSONDecoder.capta.decode([SampleItem].self, from: data) else {
            library = []
            return
        }
        let fm = FileManager.default
        library = items.filter { fm.fileExists(atPath: folderURL.appendingPathComponent($0.fileName).path) }
    }

    func saveLibrary() {
        try? FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
        if let data = try? JSONEncoder.capta.encode(library) { try? data.write(to: libraryURL) }
    }

    // MARK: Utilidades

    static let fileDate: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "es_AR")
        f.dateFormat = "d MMM HH.mm.ss"
        return f
    }()

    nonisolated static func bpmText(_ bpm: Double) -> String {
        bpm.truncatingRemainder(dividingBy: 1) == 0 ? String(Int(bpm)) : String(format: "%.1f", bpm)
    }

    private func sanitize(_ s: String) -> String {
        s.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
    }

    private func uniqueURL(base: String, in dir: URL) -> URL {
        var url = dir.appendingPathComponent(base + ".wav")
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = dir.appendingPathComponent("\(base) \(n).wav")
            n += 1
        }
        return url
    }
}

extension JSONEncoder {
    static let capta: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = .prettyPrinted
        return e
    }()
}

extension JSONDecoder {
    static let capta: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()
}
