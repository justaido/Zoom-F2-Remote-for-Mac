import SwiftUI
import AppKit
import F2Kit

/// Window sizes, matching the design canvas.
enum WindowSize {
    static let main = CGSize(width: 1280, height: 720)
    static let settings = CGSize(width: 1280, height: 730)
    static let importerMin = CGSize(width: 1100, height: 460)
    static let topBar: CGFloat = 52
    /// Height macOS reserves for the (hidden) title bar.
    static let titleInset: CGFloat = 32
}

/// Common styling for every window: content runs under the (transparent) title bar so the
/// traffic lights sit inside our own top bar, as in the design.
struct WindowChrome: ViewModifier {
    var size: CGSize?
    var minSize: CGSize?
    func body(content: Content) -> some View {
        // The window adds the title-bar inset to whatever we ask for; our content extends under it,
        // so request the design size minus that inset and let the view fill upward.
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.ground)
            .foregroundStyle(Theme.bone)
            .font(.obel(13))
            .ignoresSafeArea()
            .frame(width: size?.width, height: size.map { $0.height - (Snapshot.active ? 0 : WindowSize.titleInset) })
            .frame(minWidth: minSize?.width, minHeight: minSize.map { $0.height - WindowSize.titleInset })
            .background(TitleBarFitter(height: WindowSize.topBar, size: size))
            .preferredColorScheme(.dark)
    }
}

/// Makes the macOS title bar as tall as our top bar and centres the traffic lights in it.
struct TitleBarFitter: NSViewRepresentable {
    let height: CGFloat
    var size: CGSize?
    func makeNSView(context: Context) -> NSView { Probe(height: height, size: size) }
    func updateNSView(_ v: NSView, context: Context) { (v as? Probe)?.fit() }

    final class Probe: NSView {
        let height: CGFloat
        let size: CGSize?
        private var observers: [NSObjectProtocol] = []
        init(height: CGFloat, size: CGSize?) { self.height = height; self.size = size; super.init(frame: .zero) }
        required init?(coder: NSCoder) { fatalError() }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            observers.forEach(NotificationCenter.default.removeObserver)
            observers = []
            guard let w = window else { return }
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.styleMask.insert(.fullSizeContentView)
            for n in [NSWindow.didResizeNotification, NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification, NSWindow.didExitFullScreenNotification] {
                observers.append(NotificationCenter.default.addObserver(forName: n, object: w, queue: .main) { [weak self] _ in self?.fit() })
            }
            DispatchQueue.main.async { self.fit() }
        }
        func fit() {
            guard let w = window, let close = w.standardWindowButton(.closeButton),
                  let bar = close.superview, let container = bar.superview, !w.styleMask.contains(.fullScreen) else { return }
            container.frame = NSRect(x: container.frame.minX, y: w.frame.height - height, width: container.frame.width, height: height)
            bar.frame = NSRect(x: bar.frame.minX, y: 0, width: bar.frame.width, height: height)
            var x: CGFloat = 18
            for type in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
                guard let b = w.standardWindowButton(type) else { continue }
                b.setFrameOrigin(NSPoint(x: x, y: (height - b.frame.height) / 2))
                x += 20
            }
        }
    }
}

/// Window top strip shared by all windows.
struct TopBar<Trailing: View>: View {
    @EnvironmentObject var m: AppModel
    let title: String
    @ViewBuilder var trailing: Trailing
    var body: some View {
        HStack(spacing: 16) {
            Color.clear.frame(width: 70, height: 1)   // traffic lights
            Text(title).font(.obel(14, .bold)).tracking(3.5)
            Spacer()
            HStack(spacing: 10) {
                Rectangle().fill(m.link == .ready ? Theme.ok : Theme.amber).frame(width: 8, height: 8)
                Text(m.linkLabel).font(.obel(12)).foregroundStyle(Theme.mid).lineLimit(1)
            }
            trailing
        }
        .padding(.trailing, 16).frame(height: WindowSize.topBar)
        .background { if !Snapshot.active { WindowDragArea() } }
        .overlay(alignment: .bottom) { HLine() }
    }
}

/// Lets the whole top bar move the window (buttons on top still get their clicks).
struct WindowDragArea: NSViewRepresentable {
    final class DragView: NSView {
        override var mouseDownCanMoveWindow: Bool { true }
        override func mouseDown(with e: NSEvent) {
            window?.performDrag(with: e)
        }
    }
    func makeNSView(context: Context) -> NSView { DragView() }
    func updateNSView(_ v: NSView, context: Context) {}
}

struct MainView: View {
    @EnvironmentObject var m: AppModel
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        VStack(spacing: 0) {
            TopBar(title: "F2 REMOTE") {
                HudButton(label: m.card == nil && m.link == .ready ? "FILES" : "IMPORT", color: Theme.mid, height: 30) {
                    if m.card == nil && m.link == .ready { m.listF2Card() }
                    openWindow(id: "import")
                }
                HudButton(label: "SETTINGS", color: Theme.mid, height: 30) { openWindow(id: "settings") }
            }
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    TakeClock()
                    HLine()
                    MeterPanel().frame(maxHeight: .infinity)
                    HLine()
                    RecPanel()
                }
                VLine()
                VStack(spacing: 0) {
                    Telemetry()
                    HLine()
                    SessionTakes().frame(maxHeight: .infinity, alignment: .top)
                }
                .frame(width: 380)
            }
            HLine()
            StatusStrip()
        }
        .modifier(WindowChrome(size: WindowSize.main))
        .onChange(of: m.importRequest) { openWindow(id: "import") }
    }
}

/// Labels on one row; the take counter fills the left, the time-of-day block sits right.
struct TakeClock: View {
    @EnvironmentObject var m: AppModel
    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                Kicker("Current take /")
                Text(m.recording ? "RECORDING" : (m.link == .ready ? "STANDBY" : "OFFLINE"))
                    .font(.obel(11, .bold)).tracking(1.5)
                    .foregroundStyle(m.recording ? Theme.orange : Theme.mid)
                Spacer()
                Kicker("Time of day / master")
            }
            HStack(alignment: .bottom, spacing: 20) {
                Text(Timecode.duration(Double(m.elapsed)))
                    .font(.obel(92, .medium)).monospacedDigit()
                    .foregroundStyle(m.recording ? Theme.bone : Theme.idle)
                    .lineLimit(1).fixedSize()
                    .padding(.bottom, -8)
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 10) {
                    TimelineView(.animation(minimumInterval: 1.0 / Double(min(m.fps.rawValue, 30)))) { tl in
                        Text(Timecode.string(date: tl.date, fps: m.fps)).font(.obel(36, .medium)).monospacedDigit()
                    }
                    HStack(spacing: 6) {
                        Kicker("FPS").padding(.trailing, 4)
                        ForEach(FrameRate.allCases) { f in
                            Seg(label: f.label, selected: m.fps == f, minWidth: 34, height: 24, size: 11) { m.fpsRaw = f.rawValue }
                        }
                    }
                    Text(m.clockLabel).font(.obel(11)).foregroundStyle(Theme.dim)
                        .opacity(m.flashing.contains("clock") ? 0.4 : 1)
                        .contentShape(Rectangle())
                        .onTapGesture { m.flash("clock"); m.syncClock() }
                        .help("Click to send the Mac's time to the F2 now")
                }
            }
        }
        .padding(.horizontal, 26).padding(.top, 20).padding(.bottom, 18)
    }
}

struct MeterPanel: View {
    @EnvironmentObject var m: AppModel
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 18) {
                (Text(String(format: "%.1f", m.level)).foregroundStyle(Theme.bone) + Text(" dBFS"))
                Button { m.resetPeak() } label: {
                    Text("PK ") + Text(String(format: "%.1f", m.stickyPeak)).foregroundStyle(Theme.bone)
                }
                .buttonStyle(.plain).help("Click to reset the peak")
                Text("HR ") + Text(String(format: "%.1f", -m.stickyPeak)).foregroundStyle(Theme.bone)
                Spacer()
            }
            .font(.obel(13)).foregroundStyle(Theme.mid)
            Button { m.meterMode = m.meterMode == .pulse ? .scope : .pulse } label: {
                ZStack {
                    Rectangle().stroke(Theme.line, lineWidth: 1)
                    VStack(spacing: 8) {
                        if m.meterMode == .pulse {
                            PulseBar(level: m.level, peak: m.barPeak)
                            DBRuler()
                        } else {
                            ScopeTrail(history: { m.history }, peak: m.stickyPeak)
                        }
                    }
                    .padding(.horizontal, 20).padding(.top, 16).padding(.bottom, 8)
                    Brackets()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Level meter, click to switch style")
        }
        .padding(.horizontal, 26).padding(.vertical, 18)
    }
}

/// REC: round dot in a square frame. While recording the frame fills and the dot goes dark.
struct RecButtonFace: View {
    let recording: Bool
    let enabled: Bool
    let size: CGFloat
    var body: some View {
        ZStack {
            Rectangle().fill(recording ? Theme.orange : Theme.ground)
            Rectangle().stroke(recording ? Theme.orange : (enabled ? Theme.border : Theme.line), lineWidth: 1.5)
            Circle().fill(recording ? Theme.ground : (enabled ? Theme.orange : Theme.border))
                .frame(width: size * 0.4, height: size * 0.4)
        }
        .frame(width: size, height: size)
        .contentShape(Rectangle())
    }
}

struct RecPanel: View {
    @EnvironmentObject var m: AppModel
    var body: some View {
        HStack(alignment: .center, spacing: 26) {
            Button { m.toggleRec() } label: {
                RecButtonFace(recording: m.recording, enabled: m.link == .ready, size: 116)
                    .scaleEffect(m.flashing.contains("rec") ? 0.93 : 1)
                    .overlay(Rectangle().stroke(Theme.bone, lineWidth: 2).opacity(m.flashing.contains("rec") ? 1 : 0))
                    .animation(.easeOut(duration: 0.12), value: m.flashing.contains("rec"))
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.space, modifiers: .shift)  // ⇧Space starts / stops while the window is in front
            .disabled(m.link != .ready)
            .accessibilityLabel(m.recording ? "Stop recording" : "Start recording")

            VStack(alignment: .leading, spacing: 10) {
                Kicker(m.recording ? "Current file" : "Last file")
                Text((m.currentFile ?? m.sessionTakes.first.map(\.name)).map { $0 + ".WAV" } ?? "—")
                    .font(.obel(44, .medium)).lineLimit(1).minimumScaleFactor(0.5)
                Text("TAKE \(String(format: "%02d", m.sessionTakes.count)) / \(m.formatLabel)")
                    .font(.obel(13)).foregroundStyle(Theme.mid)
            }
            Spacer()
            HudButton(label: "MARK", color: Theme.mid, height: 44, flash: m.flashing.contains("mark")) { m.mark() }
                .frame(width: 140)
                .disabled(!m.recording)
        }
        .padding(.horizontal, 26).padding(.vertical, 20)
    }
}

struct Telemetry: View {
    @EnvironmentObject var m: AppModel
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Kicker("Telemetry")
                Spacer()
                HudButton(label: m.link == .ready ? "RECONNECT" : "CONNECT", color: Theme.mid, height: 24, flash: m.flashing.contains("reconnect")) {
                    m.flash("reconnect"); m.reconnect()
                }
                .disabled(m.recording || m.usbConnected)
                .opacity(m.usbConnected ? 0.35 : 1)
                .help(m.usbConnected ? "Bluetooth is off on the F2 while the USB cable is connected" : "Drop the Bluetooth link and connect again")
            }
            .padding(.bottom, 6)
            if m.usbConnected {
                // Over USB the F2 switches Bluetooth off: only what F2 Editor's settings give is known.
                row("BATTERY", "N/A OVER USB", nil, color: Theme.idle)
                row("MICROSD CARD", "N/A OVER USB", nil, color: Theme.idle)
                row("REMAINING", "N/A OVER USB", nil, color: Theme.idle)
                row("REC FORMAT", m.usbFormatLabel, nil)
                row("LO CUT", m.loCutLabel, nil)
                row("SIGNAL STRENGTH", "N/A OVER USB", nil, color: Theme.idle)
            } else {
                row("BATTERY", m.batteryShort, m.batteryFill, color: m.link == .ready ? m.batteryColor : nil)
                row("MICROSD CARD", m.f2CardShort, nil,
                    color: m.link != .ready ? nil : m.cardStatus == 2 ? Theme.ok : m.cardStatus == 0 ? Theme.alarm : nil)
                row("REMAINING", m.remainingLabel, m.remaining.map { $0.map { min(1, Double($0) / 36000) } ?? 1 } ?? 0,
                    color: m.link == .ready ? m.remainingColor : nil)
                row("REC FORMAT", m.formatLong, nil)
                row("LO CUT", m.loCutLabel, nil)
                row("SIGNAL STRENGTH", m.rssi.map { "\($0) dBm" } ?? "—", m.rssi.map { min(1, max(0, Double($0 + 95) / 55)) } ?? 0,
                    color: m.link == .ready ? m.signalColor : nil)
            }
        }
        .padding(.horizontal, 26).padding(.top, 20).padding(.bottom, 16)
    }

    private func row(_ k: String, _ v: String, _ fill: Double?, warn: Bool = false, color: Color? = nil) -> some View {
        HStack(spacing: 14) {
            Kicker(k).frame(width: 150, alignment: .leading)
            ZStack(alignment: .leading) {
                if let fill {
                    Rectangle().fill(Theme.unlit)
                    GeometryReader { g in Rectangle().fill(color ?? (warn ? Theme.amber : Theme.bone)).frame(width: g.size.width * fill) }
                }
            }
            .frame(maxWidth: .infinity).frame(height: 3)
            Text(v).font(.obel(13)).foregroundStyle(color ?? (warn ? Theme.amber : Theme.bone)).lineLimit(1)
                .fixedSize().frame(minWidth: 100, alignment: .trailing)
        }
        .frame(height: 38)
        .overlay(alignment: .top) { HLine(color: Theme.hair) }
    }
}

struct SessionTakes: View {
    @EnvironmentObject var m: AppModel
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Kicker("Session takes")
                Spacer()
                Text("\(m.sessionTakes.count) TAKE\(m.sessionTakes.count == 1 ? "" : "S")").font(.obel(11)).tracking(1.2).foregroundStyle(Theme.dim)
                Button { m.newSession() } label: {
                    Text("NEW SESSION").font(.obel(11)).tracking(1.2).foregroundStyle(m.recording ? Theme.idle : Theme.mid)
                        .padding(.horizontal, 8).frame(height: 22).overlay(Rectangle().stroke(Theme.border))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain).disabled(m.recording)
                .help("Start a new session. The REC log and the timecode fix are not affected.")
            }
            .padding(.bottom, 10)
            Scroll {
                LazyVStack(spacing: 0) {
                    ForEach(Array(m.sessionTakes.enumerated()), id: \.element.id) { i, t in
                        takeRow(t, number: m.sessionTakes.count - i, live: i == 0 && m.recording)
                    }
                    if m.sessionTakes.isEmpty {
                        Text("NO TAKES IN THIS SESSION").font(.obel(11)).foregroundStyle(Theme.dim)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 14)
                            .overlay(alignment: .top) { HLine(color: Theme.hair) }
                    }
                }
            }
        }
        .padding(.horizontal, 26).padding(.top, 18)
    }

    private func takeRow(_ t: SessionTake, number: Int, live: Bool) -> some View {
        let tag = live ? "REC" : (m.isImported(t.name) ? "TC FIXED" : "LOGGED")
        return HStack(spacing: 18) {
            Text(String(format: "%02d", number)).font(.obel(13)).foregroundStyle(Theme.dim)
            VStack(alignment: .leading, spacing: 3) {
                Text(t.name).font(.obel(15, .medium)).foregroundStyle(live ? Theme.orange : Theme.bone)
                Text("TC \(Timecode.string(date: t.start, fps: m.fps)) / \(String(Timecode.duration(Double(t.duration)).dropFirst(3)))")
                    .font(.obel(11)).foregroundStyle(Theme.dim)
            }
            Spacer()
            Text(tag).font(.obel(11)).tracking(1.2)
                .foregroundStyle(live ? Theme.orange : Theme.bone)
                .padding(.horizontal, 8).frame(height: 24)
                .overlay(Rectangle().stroke(live ? Theme.orange : (tag == "TC FIXED" ? Theme.bone : Theme.border)))
        }
        .frame(height: 54)
        .overlay(alignment: .top) { HLine(color: Theme.hair) }
    }
}

/// Bottom status line, as in the design.
struct StatusStrip: View {
    @EnvironmentObject var m: AppModel
    var body: some View {
        HStack {
            Text(m.sessionSummary)
            Spacer()
            (Text("F2 / ") + Text(m.recording ? "RECORDING" : (m.link == .ready ? "STANDBY" : "OFFLINE"))
                .foregroundStyle(m.recording ? Theme.orange : (m.link == .ready ? Theme.mid : Theme.amber)))
            Spacer()
            Text("REC ⇧SPACE / ⌥⌘R  ·  MARK ⌥⌘M")
        }
        .font(.obel(12)).foregroundStyle(Theme.mid)
        .padding(.horizontal, 26).frame(height: 38)
    }
}
