import SwiftUI
import AppKit

struct SettingsView: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                VStack(spacing: 8) {
                    SectionLabel(text: "General")
                    VStack(spacing: 0) {
                        row {
                            Text("Apariencia")
                            Spacer()
                            Picker("", selection: $state.appearance) {
                                ForEach(Appearance.allCases) { a in Text(a.title).tag(a) }
                            }
                            .pickerStyle(.segmented).labelsHidden().fixedSize()
                        }
                        divider
                        row {
                            Toggle("Onda multibanda (graves rojo · medios verde · agudos azul)", isOn: $state.multibandWave)
                                .toggleStyle(.switch)
                        }
                        divider
                        row {
                            Toggle(isOn: $state.launchAtLogin) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Abrir al iniciar sesión")
                                    Text("Arranca escondida en la barra de menú, así ⌃⌥⌘C siempre responde")
                                        .font(.system(size: 11)).foregroundStyle(Theme.dim)
                                }
                            }
                            .toggleStyle(.switch)
                        }
                    }
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.card))
                }

                VStack(spacing: 8) {
                    SectionLabel(text: "Fuente")
                    SourcePicker(compact: true)
                    Button {
                        state.startListening()
                    } label: {
                        Label(state.listening ? "Aplicar y reconectar" : "Conectar", systemImage: "arrow.triangle.2.circlepath")
                            .frame(maxWidth: .infinity, minHeight: 34)
                    }
                    .buttonStyle(.bordered)
                    VStack(spacing: 0) {
                        row {
                            Toggle(isOn: $state.directCapture) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Captura directa (recomendado)")
                                    Text("Toma los canales 1-2 de tu salida sin la mezcla de macOS. Con placas de muchos canales evita que grabe más bajo.")
                                        .font(.system(size: 11)).foregroundStyle(Theme.dim)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            .toggleStyle(.switch)
                            .onChange(of: state.directCapture) { _, _ in state.startListening() }
                        }
                        if !state.captureInfo.isEmpty {
                            divider
                            row {
                                Text(state.captureInfo).font(Theme.mono(11)).foregroundStyle(Theme.dim)
                                    .textSelection(.enabled)
                                Spacer()
                            }
                        }
                    }
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.card))
                }

                VStack(spacing: 8) {
                    SectionLabel(text: "Captar lo que sonó")
                    Picker("", selection: $state.bufferSeconds) {
                        Text("15 s").tag(15.0)
                        Text("30 s").tag(30.0)
                        Text("60 s").tag(60.0)
                        Text("2 min").tag(120.0)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .onChange(of: state.bufferSeconds) { _, _ in
                        if state.listening { state.startListening() }
                    }
                }

                VStack(spacing: 0) {
                    row {
                        Text("Formato")
                        Spacer()
                        Text("WAV · frecuencia original · 24 bit").font(Theme.mono(12)).foregroundStyle(Theme.dim)
                    }
                    divider
                    row {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Carpeta de samples")
                            Text(state.folderURL.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                                .font(.system(size: 12)).foregroundStyle(Theme.dim)
                                .lineLimit(1).truncationMode(.middle)
                        }
                        Spacer()
                        Button("Mostrar") { state.revealFolder() }
                        Button("Cambiar…") { state.chooseFolder() }
                    }
                    divider
                    row {
                        Toggle("BPM y tono al captar", isOn: $state.analyzeOnCapture)
                            .toggleStyle(.switch).tint(Theme.accent)
                    }
                }
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.card))

                VStack(spacing: 8) {
                    SectionLabel(text: "Atajos")
                    VStack(spacing: 0) {
                        row {
                            Text("Abrir / cerrar Capta (desde cualquier app)")
                            Spacer()
                            Text("⌃⌥⌘C").font(Theme.mono(12)).foregroundStyle(Theme.accent)
                                .padding(.horizontal, 8).padding(.vertical, 4)
                                .background(RoundedRectangle(cornerRadius: 6).fill(Theme.bg))
                        }
                        divider
                        shortcutRow("Capturar lo que sonó", "C")
                        divider
                        shortcutRow("Grabar desde ahora / parar", "R")
                        divider
                        shortcutRow("Reproducir / parar", "Espacio")
                        divider
                        shortcutRow("Guardar en la biblioteca", "⌘S")
                        divider
                        shortcutRow("Slicer: tocar slices", "1 – 9")
                        divider
                        shortcutRow("Slicer: randomizar", "X")
                    }
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.card))
                }

                Button("Salir de Capta") { NSApp.terminate(nil) }
                    .buttonStyle(.plain).foregroundStyle(Theme.dim).padding(.vertical, 8)
            }
            .padding(.horizontal, 16).padding(.vertical, 14)
        }
    }

    private func row<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 8) { content() }
            .font(.system(size: 13))
            .padding(.horizontal, 14).frame(minHeight: 46)
    }

    private func shortcutRow(_ title: String, _ keys: String) -> some View {
        row {
            Text(title)
            Spacer()
            Text(keys).font(Theme.mono(12)).foregroundStyle(Theme.dim)
        }
    }

    private var divider: some View {
        Rectangle().fill(Theme.bg).frame(height: 1)
    }
}
