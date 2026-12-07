import SwiftUI

/// "Llevar a mi proyecto": BPM y tono de tu sesión, y Capta estira / transpone el sample.
struct ProjectMatchRow: View {
    @EnvironmentObject var state: AppState
    var item: SampleItem

    private static let bpmFormat: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.minimumFractionDigits = 0
        f.maximumFractionDigits = 2
        f.minimum = 40
        f.maximum = 250
        return f
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Toggle(isOn: $state.matchEnabled) {
                    Text("Llevar a mi proyecto").font(.system(size: 13, weight: .semibold))
                }
                .toggleStyle(.switch).tint(Theme.accent).controlSize(.small)
                Spacer()
                if state.matchEnabled {
                    TextField("BPM", value: $state.projectBPM, formatter: Self.bpmFormat)
                        .textFieldStyle(.roundedBorder)
                        .font(Theme.mono(13))
                        .frame(width: 64)
                        .multilineTextAlignment(.trailing)
                    Text("BPM").font(.system(size: 11)).foregroundStyle(Theme.dim)
                    Picker("", selection: $state.projectKey) {
                        ForEach(ProjectMatch.keys, id: \.self) { k in Text(k).tag(k) }
                    }
                    .labelsHidden()
                    .frame(width: 70)
                    .disabled(state.matchMode == .repitch || !state.matchKey)
                }
            }

            if state.matchEnabled {
                HStack(spacing: 12) {
                    Picker("", selection: $state.matchMode) {
                        ForEach(MatchMode.allCases) { m in Text(m.title).tag(m) }
                    }
                    .pickerStyle(.segmented).labelsHidden().frame(width: 170)
                    .help(state.matchMode.help)
                    Toggle("Tempo", isOn: $state.matchTempo)
                        .toggleStyle(.checkbox).font(.system(size: 12))
                    if state.matchMode == .stretch {
                        Toggle("Tono", isOn: $state.matchKey)
                            .toggleStyle(.checkbox).font(.system(size: 12))
                    }
                    Spacer()
                }

                HStack(spacing: 6) {
                    Image(systemName: "arrow.right.circle").foregroundStyle(Theme.accent)
                    Text(summary).font(Theme.mono(12)).foregroundStyle(Theme.text)
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                }
                if let warning { Text(warning).font(.system(size: 11)).foregroundStyle(Theme.warn) }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.card))
        .help("Se aplica al escuchar, al arrastrar, a los slices y al rechopeo. El archivo guardado queda original.")
    }

    private var plan: MatchPlan {
        ProjectMatch.plan(sampleBPM: item.analysis.bpm, sampleKey: item.analysis.key,
                          projectBPM: state.projectBPM, projectKey: state.projectKey,
                          adjustTempo: state.matchTempo, adjustKey: state.matchKey, mode: state.matchMode)
    }

    private var summary: String {
        if item.analysis.bpm == nil && item.analysis.key == nil {
            return state.analyzing ? "Esperando el análisis de BPM y tono…" : "Sin BPM ni tono detectados"
        }
        return plan.summary
    }

    private var warning: String? {
        let p = plan
        if state.matchTempo && item.analysis.bpm == nil { return "No hay BPM detectado: el tempo queda igual." }
        if abs(p.rate - 1) > 0.25 { return "Es un estirón grande: puede sonar con artefactos." }
        if p.mode == .stretch && abs(p.semitones) >= 5 { return "Transposición grande: revisá cómo suena." }
        return nil
    }
}
