import SwiftUI
import AppKit

/// Primera vez: de dónde capta y dónde guarda.
struct OnboardingView: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                CaptaLogo(size: 44).padding(.top, 34)
                VStack(alignment: .leading, spacing: 6) {
                    Text("¿De dónde querés captar?")
                        .font(.system(size: 26, weight: .bold))
                    Text("Elegí la fuente. La cambiás cuando quieras desde la barra de menú o en Ajustes.")
                        .foregroundStyle(Theme.dim)
                }

                SourcePicker()

                HStack(spacing: 12) {
                    Image(systemName: "folder").foregroundStyle(Theme.accent).font(.system(size: 18))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Dónde se guardan los samples").font(.system(size: 14, weight: .semibold))
                        Text(state.folderURL.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                            .font(.system(size: 12)).foregroundStyle(Theme.dim).lineLimit(1).truncationMode(.middle)
                    }
                    Spacer()
                    Button("Elegir…") { state.chooseFolder() }
                }
                .padding(.horizontal, 14).padding(.vertical, 12)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.card))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Theme.line))

                Text("macOS te va a pedir permiso de audio o de micrófono según lo que elijas. Se da una sola vez.")
                    .font(.system(size: 12)).foregroundStyle(Theme.dim)

                Button {
                    state.onboardingDone = true
                    state.startListening()
                } label: {
                    Text("Dar permisos y empezar")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.onAccent)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.accent))
                }
                .buttonStyle(.plain)
                .padding(.bottom, 22)
            }
            .padding(.horizontal, 22)
        }
    }
}
