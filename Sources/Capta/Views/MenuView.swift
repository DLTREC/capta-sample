import SwiftUI
import AppKit

/// Lo que se abre al tocar el ícono de Capta en la barra de menú.
struct MenuView: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Capta").font(.system(size: 15, weight: .bold))
                Spacer()
                Circle().fill(state.listening ? Theme.accent : Theme.dim).frame(width: 7, height: 7)
                Text(state.listening ? "escuchando" : "sin escuchar").font(.system(size: 12)).foregroundStyle(Theme.dim)
            }
            Text(state.listening
                 ? "Guardando los últimos \(Int(state.bufferSeconds)) s de \(state.sourceLabel)"
                 : "Elegí una fuente para empezar")
                .font(.system(size: 12)).foregroundStyle(Theme.dim)

            Button { state.captureLast() } label: {
                HStack {
                    Image(systemName: "clock.arrow.circlepath")
                    Text("Capturar lo que sonó").fontWeight(.semibold)
                    Spacer()
                }
                .foregroundStyle(Theme.onAccent)
                .padding(.horizontal, 12).frame(height: 44)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.accent))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button { state.toggleRecording() } label: {
                HStack {
                    Circle().fill(Theme.rec).frame(width: 12, height: 12)
                    Text(state.recording ? "Parar grabación" : "Grabar desde ahora")
                    Spacer()
                }
                .padding(.horizontal, 12).frame(height: 40)
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Theme.line))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Divider()
            SectionLabel(text: "Fuente")
            HStack(spacing: 6) {
                ForEach(SourceKind.allCases) { kind in
                    Button {
                        state.sourceKind = kind
                        state.startListening()
                    } label: {
                        Pill(text: kind == .system ? "Sistema" : "Mic / placa", active: kind == state.sourceKind)
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
                Button { state.startListening() } label: { Image(systemName: "arrow.triangle.2.circlepath") }
                    .buttonStyle(.plain).foregroundStyle(Theme.dim).help("Reconectar")
            }

            Divider()
            menuLink("Abrir Capta  ⌃⌥⌘C") { state.tab = .captura; state.showWindow?() }
            menuLink("Biblioteca · \(state.library.count) samples") { state.tab = .biblioteca; state.showWindow?() }
            menuLink("Ajustes") { state.tab = .ajustes; state.showWindow?() }
            menuLink("Salir") { NSApp.terminate(nil) }
        }
        .padding(12)
        .frame(width: 300)
        .background(Theme.bg)
        .foregroundStyle(Theme.text)
        .preferredColorScheme(state.appearance.colorScheme)
    }

    private func menuLink(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 13)).frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 4)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
