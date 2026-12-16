import SwiftUI

/// 48 one-dB segments (−48…−1 dBFS). The peak segment holds 3 s, then drops back into the bar.
struct PulseBar: View {
    let level: Double
    let peak: Double
    var segments = 48
    var gap: CGFloat = 3
    var body: some View {
        Canvas { ctx, size in
            let w = (size.width - gap * CGFloat(segments - 1)) / CGFloat(segments)
            for i in 0..<segments {
                let th = Double(-segments + i)
                let lit = level >= th || abs(peak - th) < 0.5
                let r = CGRect(x: CGFloat(i) * (w + gap), y: 0, width: w, height: size.height)
                ctx.fill(Path(r), with: .color(lit ? Theme.meterColor(th) : Theme.unlit))
            }
        }
    }
}

/// The last 12 seconds of level as a trace. Amber dashes: −12 dB. Dotted bone line: the sticky peak.
struct ScopeTrail: View {
    let history: () -> [(Date, Double)]
    let peak: Double
    var window: TimeInterval = 12
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { tl in
            Canvas { ctx, size in
                let y = { (db: Double) -> CGFloat in size.height - CGFloat((db + 49) / 49) * (size.height - 6) - 3 }
                for f in [0.25, 0.5, 0.75] {
                    var g = Path(); g.move(to: CGPoint(x: 0, y: size.height * f)); g.addLine(to: CGPoint(x: size.width, y: size.height * f))
                    ctx.stroke(g, with: .color(Theme.grid), lineWidth: 1)
                }
                var warn = Path(); warn.move(to: CGPoint(x: 0, y: y(-12))); warn.addLine(to: CGPoint(x: size.width, y: y(-12)))
                ctx.stroke(warn, with: .color(Theme.amber), style: StrokeStyle(lineWidth: 1, dash: [3, 5]))

                let now = tl.date
                var trace = Path()
                var started = false
                for (t, db) in history() {
                    let age = now.timeIntervalSince(t)
                    guard age <= window else { continue }
                    let p = CGPoint(x: size.width * CGFloat(1 - age / window), y: y(db))
                    if started { trace.addLine(to: p) } else { trace.move(to: p); started = true }
                }
                ctx.stroke(trace, with: .color(Theme.bone), style: StrokeStyle(lineWidth: 1.5, lineJoin: .miter))

                let py = y(peak)
                var pk = Path(); pk.move(to: CGPoint(x: 0, y: py)); pk.addLine(to: CGPoint(x: size.width, y: py))
                ctx.stroke(pk, with: .color(Theme.bone), style: StrokeStyle(lineWidth: 1, dash: [1, 3]))
                ctx.draw(Text(String(format: "PK %.1f", peak)).font(.obel(11)).foregroundStyle(Theme.bone),
                         at: CGPoint(x: size.width - 4, y: max(8, py - 8)), anchor: .trailing)
            }
        }
    }
}

/// dB ruler under the meters.
struct DBRuler: View {
    var body: some View {
        GeometryReader { g in
            ForEach([-48, -36, -24, -12, -6, 0], id: \.self) { db in
                Text("\(db)").font(.obel(10)).foregroundStyle(Theme.dim)
                    .position(x: max(10, min(g.size.width - 6, g.size.width * CGFloat(Double(db + 48) / 48))), y: 6)
            }
        }
        .frame(height: 12)
    }
}

/// Corner brackets that frame a meter, HUD style.
struct Brackets: View {
    var len: CGFloat = 10
    var body: some View {
        GeometryReader { g in
            Path { p in
                let w = g.size.width, h = g.size.height
                p.move(to: CGPoint(x: 0, y: len)); p.addLine(to: .zero); p.addLine(to: CGPoint(x: len, y: 0))
                p.move(to: CGPoint(x: w - len, y: 0)); p.addLine(to: CGPoint(x: w, y: 0)); p.addLine(to: CGPoint(x: w, y: len))
                p.move(to: CGPoint(x: 0, y: h - len)); p.addLine(to: CGPoint(x: 0, y: h)); p.addLine(to: CGPoint(x: len, y: h))
                p.move(to: CGPoint(x: w - len, y: h)); p.addLine(to: CGPoint(x: w, y: h)); p.addLine(to: CGPoint(x: w, y: h - len))
            }
            .stroke(Theme.mid, lineWidth: 1)
        }
    }
}
