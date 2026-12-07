import SwiftUI
import AppKit

/// Elección de fuente: se usa en la primera pantalla y en Ajustes.
struct SourcePicker: View {
    @EnvironmentObject var state: AppState
    var compact = false
    @State private var inputs: [AudioSys.InputDevice] = []

    var body: some View {
        VStack(spacing: 8) {
            ForEach(SourceKind.allCases) { kind in
                Button { state.sourceKind = kind } label: { card(kind) }
                    .buttonStyle(.plain)
            }
            if state.sourceKind == .mic { micPicker }
        }
        .onAppear { inputs = AudioSys.inputDevices() }
    }

    private func card(_ kind: SourceKind) -> some View {
        let on = state.sourceKind == kind
        return HStack(spacing: 12) {
            Text(kind.tag)
                .font(Theme.mono(12))
                .foregroundStyle(on ? Theme.accent : Theme.dim)
                .frame(width: 36, height: 36)
                .background(RoundedRectangle(cornerRadius: 9).fill(Theme.bg))
            VStack(alignment: .leading, spacing: 2) {
                Text(kind.title).font(.system(size: 14, weight: .semibold))
                if !compact {
                    Text(kind.subtitle).font(.system(size: 12)).foregroundStyle(Theme.dim)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer()
            Image(systemName: on ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(on ? Theme.accent : Theme.line)
        }
        .padding(.horizontal, 14).padding(.vertical, compact ? 8 : 12)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.card))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(on ? Theme.accent : Theme.line))
        .contentShape(Rectangle())
    }

    private var micPicker: some View {
        HStack {
            Text("Entrada").foregroundStyle(Theme.dim)
            Picker("", selection: $state.micUID) {
                Text("Predeterminada del sistema").tag("")
                ForEach(inputs) { d in Text("\(d.name) · \(d.channels) ch").tag(d.uid) }
            }
            .labelsHidden()
            Button { inputs = AudioSys.inputDevices() } label: { Image(systemName: "arrow.clockwise") }
                .buttonStyle(.plain).accessibilityLabel("Actualizar dispositivos")
        }
        .font(.system(size: 13))
    }
}
