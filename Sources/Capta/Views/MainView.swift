import SwiftUI
import AppKit

struct MainView: View {
    @EnvironmentObject var state: AppState
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Group {
            if state.onboardingDone {
                VStack(spacing: 0) {
                    header
                    tabs
                    if let msg = state.errorMessage { errorBanner(msg) }
                    switch state.tab {
                    case .captura: CaptureView()
                    case .biblioteca: LibraryView()
                    case .ajustes: SettingsView()
                    }
                }
            } else {
                OnboardingView()
            }
        }
        .frame(minWidth: 420, idealWidth: 440, minHeight: 640, idealHeight: 860)
        .background(Theme.bg)
        .foregroundStyle(Theme.text)
        .preferredColorScheme(state.appearance.colorScheme)
    }

    private var header: some View {
        HStack(spacing: 10) {
            CaptaLogo()
            Text("Capta").font(.system(size: 17, weight: .bold))
            Spacer()
            Circle().fill(state.listening ? Theme.accent : Theme.dim).frame(width: 7, height: 7)
            Text(state.listening ? "escuchando · \(Int(state.bufferSeconds)) s" : "sin escuchar")
                .font(.system(size: 12)).foregroundStyle(Theme.dim)
            Button {
                state.appearance = scheme == .dark ? .light : .dark
            } label: {
                Image(systemName: scheme == .dark ? "sun.max" : "moon")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.dim)
                    .frame(width: 28, height: 28)
                    .background(Circle().fill(Theme.card))
                    .overlay(Circle().stroke(Theme.line, lineWidth: 0.5))
            }
            .buttonStyle(.plain)
            .focusable(false)
            .help(scheme == .dark ? "Modo diurno" : "Modo nocturno")
            .accessibilityLabel(scheme == .dark ? "Pasar a modo diurno" : "Pasar a modo nocturno")
        }
        .padding(.horizontal, 16)
        .padding(.top, 30) // deja lugar a los botones de la ventana
        .padding(.bottom, 12)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.line.opacity(0.6)).frame(height: 1) }
    }

    private var tabs: some View {
        HStack(spacing: 4) {
            tabButton("Captura", .captura)
            tabButton("Biblioteca", .biblioteca)
            tabButton("Ajustes", .ajustes)
        }
        .padding(4)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.card))
        .padding(.horizontal, 16)
        .padding(.top, 12)
    }

    private func tabButton(_ title: String, _ tab: MainTab) -> some View {
        Button { state.tab = tab } label: {
            Text(title)
                .font(.system(size: 13, weight: state.tab == tab ? .semibold : .regular))
                .foregroundStyle(state.tab == tab ? Theme.text : Theme.dim)
                .frame(maxWidth: .infinity, minHeight: 32)
                .background(RoundedRectangle(cornerRadius: 7).fill(state.tab == tab ? Theme.line : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
    }

    private func errorBanner(_ msg: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.rec)
            Text(msg).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button { state.errorMessage = nil } label: { Image(systemName: "xmark") }
                .buttonStyle(.plain).foregroundStyle(Theme.dim).accessibilityLabel("Cerrar aviso")
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.rec.opacity(0.12)))
        .padding(.horizontal, 16).padding(.top, 10)
    }
}
