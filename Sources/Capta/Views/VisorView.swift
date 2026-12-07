import SwiftUI

/// Visor en vivo plegable: espectro o estéreo, de lo que está sonando ahora.
struct VisorView: View {
    @EnvironmentObject var state: AppState
    @ObservedObject private var analyzer = Analyzer.shared
    @State private var mode = 0           // 0 espectro, 1 estéreo
    @State private var hover: CGPoint?

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) { state.showVisor.toggle() }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: state.showVisor ? "chevron.down" : "chevron.right")
                            .font(.system(size: 10, weight: .bold))
                        Text("VISOR").font(.system(size: 11, weight: .semibold)).tracking(0.6)
                    }
                    .foregroundStyle(Theme.dim)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focusable(false)
                Spacer()
                if state.showVisor {
                    Picker("", selection: $mode) {
                        Text("Espectro").tag(0)
                        Text("Estéreo").tag(1)
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize().controlSize(.small)
                }
            }
            if state.showVisor {
                ZStack(alignment: .topLeading) {
                    RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.well)
                    if mode == 0 { spectrumView } else { stereoView }
                }
                .frame(height: 150)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .onAppear { analyzer.start() }
                .onDisappear { analyzer.stop() }
            }
        }
    }

    // MARK: Espectro

    private let fMin = 20.0, fMax = 20_000.0
    private let dbTop: Float = -12, dbBottom: Float = -90

    private func xFor(_ f: Double, _ w: CGFloat) -> CGFloat {
        CGFloat(log10(f / fMin) / log10(fMax / fMin)) * w
    }
    private func fFor(_ x: CGFloat, _ w: CGFloat) -> Double {
        fMin * pow(fMax / fMin, Double(x / w))
    }

    private var spectrumView: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            ZStack(alignment: .topLeading) {
                Canvas { ctx, size in
                    // Grilla de frecuencias
                    for f in [50.0, 100, 200, 500, 1000, 2000, 5000, 10000] {
                        let x = xFor(f, size.width)
                        ctx.fill(Path(CGRect(x: x, y: 0, width: 0.5, height: size.height)), with: .color(Theme.line))
                        let label = f >= 1000 ? "\(Int(f / 1000))k" : "\(Int(f))"
                        ctx.draw(Text(label).font(.system(size: 8, design: .monospaced)).foregroundColor(Theme.dim),
                                 at: CGPoint(x: x + 9, y: size.height - 7))
                    }
                    let s = analyzer.spectrum
                    guard s.count > 2 else { return }
                    let binHz = analyzer.sampleRate / Double(Analyzer.fftSize)
                    // Un punto por píxel (más denso en graves, como un analizador real)
                    var path = Path()
                    let steps = Int(size.width)
                    for px in 0...steps {
                        let f = fFor(CGFloat(px), size.width)
                        let k = min(s.count - 1, max(1, Int(f / binHz)))
                        let v = (s[k] - dbBottom) / (dbTop - dbBottom)
                        let y = size.height * CGFloat(1 - min(1, max(0, v)))
                        if px == 0 { path.move(to: CGPoint(x: 0, y: y)) } else { path.addLine(to: CGPoint(x: CGFloat(px), y: y)) }
                    }
                    var fill = path
                    fill.addLine(to: CGPoint(x: size.width, y: size.height))
                    fill.addLine(to: CGPoint(x: 0, y: size.height))
                    fill.closeSubpath()
                    ctx.fill(fill, with: .linearGradient(
                        Gradient(colors: [Color(nsColor: .systemRed).opacity(0.55),
                                          Color(nsColor: .systemGreen).opacity(0.45),
                                          Color(nsColor: .systemBlue).opacity(0.5)]),
                        startPoint: .zero, endPoint: CGPoint(x: size.width, y: 0)))
                    ctx.stroke(path, with: .color(Theme.text.opacity(0.85)), lineWidth: 1.2)
                }
                if let p = hover {
                    let f = fFor(p.x, w)
                    Rectangle().fill(Theme.text.opacity(0.5)).frame(width: 1, height: h).offset(x: p.x)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(f >= 1000 ? String(format: "%.2f kHz", f / 1000) : String(format: "%.1f Hz", f))
                        Text(Analyzer.noteName(for: f))
                    }
                    .font(Theme.mono(11))
                    .padding(6)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Theme.card.opacity(0.92)))
                    .offset(x: min(p.x + 8, w - 130), y: 6)
                }
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case .active(let p): hover = p
                case .ended: hover = nil
                }
            }
        }
    }

    // MARK: Estéreo

    private var stereoView: some View {
        HStack(spacing: 10) {
            Canvas { ctx, size in
                let side = min(size.width, size.height)
                let c = CGPoint(x: size.width / 2, y: size.height / 2)
                let r = side / 2 - 6
                // Rombo de referencia (L, R, M, S)
                var diamond = Path()
                diamond.move(to: CGPoint(x: c.x, y: c.y - r))
                diamond.addLine(to: CGPoint(x: c.x + r, y: c.y))
                diamond.addLine(to: CGPoint(x: c.x, y: c.y + r))
                diamond.addLine(to: CGPoint(x: c.x - r, y: c.y))
                diamond.closeSubpath()
                ctx.stroke(diamond, with: .color(Theme.line), lineWidth: 1)
                ctx.fill(Path(CGRect(x: c.x - 0.25, y: c.y - r, width: 0.5, height: 2 * r)), with: .color(Theme.line))
                for (label, pt) in [("L", CGPoint(x: c.x - r * 0.72, y: c.y - r * 0.72)),
                                    ("R", CGPoint(x: c.x + r * 0.72, y: c.y - r * 0.72)),
                                    ("M", CGPoint(x: c.x, y: c.y - r - 0.1))] {
                    ctx.draw(Text(label).font(.system(size: 9, weight: .bold, design: .monospaced)).foregroundColor(Theme.dim), at: pt)
                }
                for (s, m) in analyzer.scope {
                    let x = c.x + CGFloat(s) * r
                    let y = c.y - CGFloat(m) * r
                    ctx.fill(Path(ellipseIn: CGRect(x: x - 1, y: y - 1, width: 2, height: 2)),
                             with: .color(Theme.accent.opacity(0.7)))
                }
            }
            // Correlación: +1 mono, 0 ancho, -1 fuera de fase
            VStack(spacing: 4) {
                Text("+1").font(.system(size: 8, design: .monospaced)).foregroundStyle(Theme.dim)
                GeometryReader { g in
                    let y = g.size.height * CGFloat((1 - analyzer.correlation) / 2)
                    ZStack(alignment: .top) {
                        RoundedRectangle(cornerRadius: 3).fill(Theme.card)
                        RoundedRectangle(cornerRadius: 2)
                            .fill(analyzer.correlation < 0 ? Theme.rec : Theme.meterGreen)
                            .frame(height: 4)
                            .offset(y: max(0, min(g.size.height - 4, y - 2)))
                    }
                }
                .frame(width: 10)
                Text("−1").font(.system(size: 8, design: .monospaced)).foregroundStyle(Theme.dim)
                Text(String(format: "%+.2f", analyzer.correlation)).font(Theme.mono(10))
            }
            .padding(.vertical, 8)
        }
        .padding(.horizontal, 10)
        .help("Correlación: +1 = mono, 0 = muy ancho, negativo = problemas de fase")
    }
}
