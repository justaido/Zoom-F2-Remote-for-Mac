import AppKit
import SwiftUI
import F2Kit

/// Menu-bar item: "F2" plus a status dot. Orange = not connected, green = connected, red = recording.
/// Drawn as a non-template image so the dot keeps its colour; the text uses the menu bar's own label colour.
struct MenuBarLabel: View {
    @EnvironmentObject var m: AppModel
    var body: some View {
        let state: MenuBarIcon.State = m.recording ? .recording : (m.link == .ready ? .connected : .offline)
        let text = m.recording ? "F2 " + Timecode.duration(Double(m.elapsed)) : "F2"
        Image(nsImage: MenuBarIcon.image(text: text, state: state))
            .accessibilityLabel(state == .recording ? "F2 recording" : state == .connected ? "F2 connected" : "F2 not connected")
    }
}

enum MenuBarIcon {
    enum State { case offline, connected, recording }

    static func color(_ s: State) -> NSColor {
        switch s {
        case .offline: return NSColor(srgbRed: 1.0, green: 0.62, blue: 0.0, alpha: 1)     // orange
        case .connected: return NSColor(srgbRed: 0.19, green: 0.82, blue: 0.35, alpha: 1)  // green
        case .recording: return NSColor(srgbRed: 1.0, green: 0.23, blue: 0.19, alpha: 1)   // red
        }
    }

    static func image(text: String, state: State) -> NSImage {
        let font = NSFont(name: "Obel Mono", size: 13) ?? .monospacedSystemFont(ofSize: 13, weight: .semibold)
        let dot: CGFloat = 9, gap: CGFloat = 5, h: CGFloat = 18
        let textW = ceil((text as NSString).size(withAttributes: [.font: font]).width)
        let size = NSSize(width: dot + gap + textW, height: h)
        let img = NSImage(size: size, flipped: false) { _ in
            // Runs at draw time, so labelColor follows the menu bar's light/dark appearance.
            color(state).setFill()
            NSBezierPath(ovalIn: NSRect(x: 0, y: (h - dot) / 2, width: dot, height: dot)).fill()
            let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.labelColor]
            let th = (text as NSString).size(withAttributes: attrs).height
            (text as NSString).draw(at: NSPoint(x: dot + gap, y: (h - th) / 2), withAttributes: attrs)
            return true
        }
        img.isTemplate = false
        return img
    }
}

struct MenuBarPanel: View {
    @EnvironmentObject var m: AppModel
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Rectangle().fill(m.link == .ready ? Theme.bone : Theme.amber).frame(width: 7, height: 7)
                    Text(m.linkLabel).font(.obel(11)).foregroundStyle(Theme.mid).lineLimit(1)
                }
                HStack(alignment: .bottom) {
                    Text(Timecode.duration(Double(m.elapsed))).font(.obel(34, .medium)).monospacedDigit()
                        .foregroundStyle(m.recording ? Theme.bone : Theme.idle)
                    Spacer()
                    TimelineView(.animation(minimumInterval: 1.0 / 25)) { tl in
                        Text(Timecode.string(date: tl.date, fps: m.fps)).font(.obel(13)).foregroundStyle(Theme.mid).monospacedDigit()
                    }
                }
                PulseBar(level: m.level, peak: m.barPeak, segments: 36, gap: 2).frame(height: 14)
                HStack(spacing: 14) {
                    Button { m.toggleRec() } label: {
                        RecButtonFace(recording: m.recording, enabled: m.link == .ready, size: 56)
                            .scaleEffect(m.flashing.contains("rec") ? 0.9 : 1)
                            .animation(.easeOut(duration: 0.12), value: m.flashing.contains("rec"))
                    }.buttonStyle(.plain).disabled(m.link != .ready)
                    VStack(alignment: .leading, spacing: 4) {
                        Kicker(m.recording ? "Current file" : "Last file")
                        Text(m.currentFile.map { $0 + ".WAV" } ?? "—").font(.obel(18, .medium)).lineLimit(1)
                    }
                }
            }
            .padding(16)
            HLine()
            item("SYNC F2 CLOCK", "⌥⌘T") { m.syncClock() }
            item("DROP MARK", "⌥⌘M") { m.mark() }
            if m.card == nil && m.link == .ready {
                item("F2 FILES", "") { m.listF2Card(); show("import") }
            } else {
                item("IMPORT SD CARD", m.card == nil ? "NO CARD" : "") { show("import") }
            }
            item("SETTINGS", "") { show("settings") }
            item("OPEN MAIN WINDOW", "") { show("main") }
            HLine()
            item("QUIT", "⌘Q") { NSApp.terminate(nil) }
        }
        .frame(width: 340)
        .background(Theme.ground)
        .foregroundStyle(Theme.bone)
        .preferredColorScheme(.dark)
    }

    private func show(_ id: String) { openWindow(id: id); NSApp.activate(ignoringOtherApps: true) }

    private func item(_ label: String, _ hint: String, _ action: @escaping () -> Void) -> some View {
        MenuRow(label: label, hint: hint, action: action)
    }
}

private struct MenuRow: View {
    let label: String
    let hint: String
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            HStack {
                Text(label).font(.obel(12)).tracking(1)
                Spacer()
                Text(hint).font(.obel(11)).foregroundStyle(hover ? Theme.ground : Theme.dim)
            }
            .padding(.horizontal, 16).frame(height: 34)
            .foregroundStyle(hover ? Theme.ground : Theme.bone)
            .background(Rectangle().fill(hover ? Theme.bone : Theme.ground))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}
