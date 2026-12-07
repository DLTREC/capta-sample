import SwiftUI
import AppKit

/// Estética estilo apps de Apple (Logic Pro reciente): grafito en oscuro, gris claro en diurno,
/// el color de acento del sistema, SF Pro / SF Mono y bordes sutiles.
enum Theme {
    static let bg = dynamic(light: 0xECECEE, dark: 0x1E1E20)        // fondo de ventana
    static let card = dynamic(light: 0xFFFFFF, dark: 0x2A2A2D)      // paneles
    static let well = dynamic(light: 0xF3F3F5, dark: 0x161618)      // fondo de la onda / medidores
    static let line = dynamic(light: 0xD5D5DA, dark: 0x3A3A3E)      // bordes y separadores
    static let text = dynamic(light: 0x1C1C1E, dark: 0xF2F2F4)
    static let dim = dynamic(light: 0x6C6C72, dark: 0x9A9AA0)
    static let barDim = dynamic(light: 0xC2C2C8, dark: 0x4A4A50)    // onda fuera de la selección

    /// Acento del sistema (el que elegiste en Ajustes del Sistema › Apariencia).
    static let accent = Color.accentColor
    static let onAccent = Color.white

    static let meterGreen = Color(nsColor: .systemGreen)
    static let warn = Color(nsColor: .systemYellow)
    static let rec = Color(nsColor: .systemRed)

    static func mono(_ size: CGFloat, _ weight: Font.Weight = .medium) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }

    private static func dynamic(light: UInt32, dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return NSColor(hex: isDark ? dark : light)
        })
    }
}

enum Appearance: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var title: String {
        switch self {
        case .system: return "Como el sistema"
        case .light: return "Diurno"
        case .dark: return "Nocturno"
        }
    }
    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
    var nsAppearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }
}

extension NSColor {
    convenience init(hex: UInt32) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
                  green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255,
                  alpha: 1)
    }
}

extension Color {
    init(hex: UInt32) { self.init(nsColor: NSColor(hex: hex)) }
}

/// Logo: cuadrado redondeado con el acento y una onda.
struct CaptaLogo: View {
    var size: CGFloat = 22
    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
            .fill(LinearGradient(colors: [Theme.accent.opacity(0.85), Theme.accent],
                                 startPoint: .top, endPoint: .bottom))
            .frame(width: size, height: size)
            .overlay(
                Image(systemName: "waveform")
                    .font(.system(size: size * 0.5, weight: .bold))
                    .foregroundStyle(Theme.onAccent)
            )
            .accessibilityHidden(true)
    }
}

struct Pill: View {
    var text: String
    var active = false
    var body: some View {
        Text(text)
            .font(.system(size: 12, weight: active ? .semibold : .regular))
            .padding(.horizontal, 10).padding(.vertical, 5)
            .foregroundStyle(active ? Theme.onAccent : Theme.text)
            .background(Capsule().fill(active ? Theme.accent : Theme.card))
            .overlay(Capsule().stroke(active ? .clear : Theme.line))
    }
}

struct SectionLabel: View {
    var text: String
    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 11, weight: .semibold))
            .tracking(0.6)
            .foregroundStyle(Theme.dim)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct IconButton: View {
    var systemName: String
    var label: String
    var tint: Color = Theme.text
    var size: CGFloat = 40
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: size * 0.38, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: size, height: size)
                .background(Circle().fill(Theme.card))
                .overlay(Circle().stroke(Theme.line, lineWidth: 0.5))
        }
        .buttonStyle(.plain)
        .focusable(false)
        .accessibilityLabel(label)
        .help(label)
    }
}
