import SwiftUI
import AppKit

struct LibraryView: View {
    @EnvironmentObject var state: AppState
    @State private var query = ""
    @State private var compatibleKey = false
    @State private var editingID: UUID?
    @State private var nameDraft = ""
    @FocusState private var nameFocused: Bool

    private var items: [SampleItem] {
        state.library.filter { item in
            let q = query.trimmingCharacters(in: .whitespaces).lowercased()
            let matchesQuery = q.isEmpty
                || item.fileName.lowercased().contains(q)
                || item.source.lowercased().contains(q)
                || (item.analysis.key?.lowercased() == q)
                || (item.analysis.bpm.map { AppState.bpmText($0) == q } ?? false)
            let matchesKey: Bool = {
                guard compatibleKey, let key = state.current?.analysis.key else { return true }
                let rel = state.current?.analysis.relativeKey
                return item.analysis.key == key || item.analysis.key == rel
            }()
            return matchesQuery && matchesKey
        }
    }

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(Theme.dim)
                TextField("Buscar por nombre, BPM o tono…", text: $query)
                    .textFieldStyle(.plain)
            }
            .padding(.horizontal, 12).frame(height: 40)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.card))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Theme.line))

            HStack(spacing: 6) {
                if let key = state.current?.analysis.key {
                    Button { compatibleKey.toggle() } label: {
                        Pill(text: "Compatibles con \(key)", active: compatibleKey)
                    }.buttonStyle(.plain)
                }
                Spacer()
                Button { state.revealFolder() } label: { Pill(text: "Abrir carpeta") }.buttonStyle(.plain)
            }

            if items.isEmpty {
                Spacer()
                Text(state.library.isEmpty
                     ? "Tu biblioteca está vacía.\nCapturá algo y tocá Guardar."
                     : "No hay samples con ese filtro.")
                    .multilineTextAlignment(.center).foregroundStyle(Theme.dim)
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(items) { item in row(item) }
                    }
                }
            }

            Text("Clic para abrir · clic en el nombre para renombrar · arrastrá a tu sesión")
                .font(.system(size: 12)).foregroundStyle(Theme.dim)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, 12)
        }
        .padding(.horizontal, 16).padding(.top, 12)
    }

    private func row(_ item: SampleItem) -> some View {
        let selected = state.current?.id == item.id
        return HStack(spacing: 12) {
            Image(systemName: selected ? "waveform" : "play.fill").font(.system(size: 12))
                .frame(width: 34, height: 34)
                .background(Circle().fill(selected ? Theme.accent.opacity(0.2) : Theme.line))
                .foregroundStyle(selected ? Theme.accent : Theme.text)

            VStack(alignment: .leading, spacing: 2) {
                if editingID == item.id {
                    TextField("Nombre", text: $nameDraft)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13, weight: .semibold))
                        .focused($nameFocused)
                        .onSubmit { commit(item) }
                        .onExitCommand { editingID = nil }
                        .onChange(of: nameFocused) { _, f in if !f { commit(item) } }
                } else {
                    Text(item.displayName)
                        .font(.system(size: 13, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                        .onTapGesture { beginEdit(item) }
                        .help("Clic para cambiarle el nombre")
                }
                Text("\(item.source) · \(item.date.formatted(date: .abbreviated, time: .shortened)) · \(CaptureView.fmt(item.duration))")
                    .font(.system(size: 12)).foregroundStyle(Theme.dim).lineLimit(1)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(item.analysis.bpm.map(AppState.bpmText) ?? "—").foregroundStyle(Theme.accent)
                Text(item.analysis.key ?? "—")
            }
            .font(Theme.mono(12))
            Button { state.delete(item) } label: {
                Image(systemName: "trash").font(.system(size: 13))
                    .foregroundStyle(Theme.dim)
                    .frame(width: 30, height: 30)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Mover \(item.displayName) a la Papelera")
            .help("Mover a la Papelera")
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(selected ? Theme.line : Theme.card))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(selected ? Theme.accent.opacity(0.6) : .clear))
        .contentShape(Rectangle())
        .onTapGesture {
            if editingID == nil { state.open(item) }
        }
        .onDrag {
            NSItemProvider(object: state.folderURL.appendingPathComponent(item.fileName) as NSURL)
        }
        .contextMenu {
            Button("Abrir en Capta") { state.open(item) }
            Button("Renombrar") { beginEdit(item) }
            Button("Mostrar en Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([state.folderURL.appendingPathComponent(item.fileName)])
            }
            Divider()
            Button("Mover a la Papelera", role: .destructive) { state.delete(item) }
        }
    }

    private func beginEdit(_ item: SampleItem) {
        nameDraft = item.displayName
        editingID = item.id
        DispatchQueue.main.async { nameFocused = true }
    }

    private func commit(_ item: SampleItem) {
        guard editingID == item.id else { return }
        editingID = nil
        state.rename(item, to: nameDraft)
    }
}
