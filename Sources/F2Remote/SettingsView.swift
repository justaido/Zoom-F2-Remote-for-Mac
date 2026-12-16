import SwiftUI
import F2Kit

/// Replaces Zoom's "F2 Editor". Recorder settings travel over USB (the F2 turns Bluetooth off while
/// it is plugged in), so they are editable only with the cable connected. Clock sync uses Bluetooth.
struct SettingsView: View {
    @EnvironmentObject var m: AppModel
    @State private var confirm: ConfirmRequest?
    var body: some View {
        VStack(spacing: 0) {
            TopBar(title: "SETTINGS") { EmptyView() }
            HStack(alignment: .top, spacing: 0) {
                VStack(spacing: 0) { recorderColumn; appColumn; Spacer(minLength: 0) }
                VLine()
                VStack(spacing: 0) { systemColumn; Spacer(minLength: 0) }
            }
        }
        .modifier(ConfirmOverlay(request: $confirm))
        .modifier(WindowChrome(size: WindowSize.settings))
    }

    private var s: F2Settings { m.settings }
    static let clockFormat: DateFormatter = { let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy/MM/dd  HH:mm:ss"; return f }()
    private var usb: Bool { m.usbConnected }

    // MARK: Recorder

    @ViewBuilder private var recorderColumn: some View {
        Header(text: "RECORDER", note: m.settingsMessage.isEmpty ? m.settingsLink : m.settingsMessage)
        Row("Lo cut") {
            options(["OFF", "ON 80 Hz"], current: s.loCut.map { $0 ? 1 : 0 } ?? m.loCut.map { $0 ? 1 : 0 }) { m.setSetting(.loCut, $0) }
        }
        Row("Output volume") {
            HStack(spacing: 6) {
                Seg(label: "−", selected: false, enabled: edit, minWidth: 44) { if let v = s.outputVolume { m.setOutputVolume(v - 1) } }
                Seg(label: "+", selected: false, enabled: edit, minWidth: 44) { if let v = s.outputVolume { m.setOutputVolume(v + 1) } }
                Text(s.outputVolumeDB.map { String(format: "%+d dB", $0) } ?? "—").font(.obel(20)).padding(.leading, 12)
            }
        }
        Row("Rec format") { options(["44.1 kHz / 32f", "48 kHz / 32f"], current: s.recFormat) { m.setSetting(.recFormat, $0) } }
        Row("File name") {
            VStack(alignment: .leading, spacing: 8) {
                options(["DATE", "USER DEFINED"], current: s.fileNameType) { m.setSetting(.fileNameType, $0) }
                Text("NEXT: " + ((s.fileNameType == 1 ? s.userName : s.nextDateName) ?? "—"))
                    .font(.obel(11)).foregroundStyle(Theme.dim)
            }
        }
    }

    // MARK: App

    @ViewBuilder private var appColumn: some View {
        Header(text: "F2 REMOTE", note: nil)
        Row("Timecode fps") {
            HStack(spacing: 6) { ForEach(FrameRate.allCases) { f in Seg(label: f.label, selected: m.fps == f, minWidth: 44) { m.fpsRaw = f.rawValue } } }
        }
        Row("Meter") {
            HStack(spacing: 6) { ForEach(MeterMode.allCases, id: \.self) { mode in Seg(label: mode.rawValue, selected: m.meterMode == mode) { m.meterMode = mode } } }
        }
        Row("SD import") {
            VStack(alignment: .leading, spacing: 8) {
                Button { m.chooseImportFolder() } label: {
                    Text(abbreviate(m.importFolderPath) + "/<SESSION>/").font(.obel(12)).lineLimit(1)
                        .padding(.horizontal, 10).frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                        .overlay(Rectangle().stroke(Theme.line))
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
                Check(label: "AUTO-IMPORT WHEN CARD MOUNTS", on: $m.autoImport)
                Check(label: "FIX TIMECODE ON IMPORT", on: $m.fixTimecode)
            }
        }
        Row("Hotkeys", last: true) { Text("REC / STOP ⌥⌘R · MARK ⌥⌘M · SYNC CLOCK ⌥⌘T").font(.obel(12)) }
    }

    // MARK: System

    @ViewBuilder private var systemColumn: some View {
        Header(text: "SYSTEM", note: nil)
        Row("Date / time") {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    TimelineView(.periodic(from: .now, by: 1)) { tl in
                        Text(Self.clockFormat.string(from: tl.date))
                            .font(.obel(18))
                    }
                    Text(m.clockLabel).font(.obel(11)).foregroundStyle(Theme.dim)
                }
                Spacer()
                HudButton(label: "SEND MAC TIME → F2") { m.syncClock() }.disabled(m.link != .ready)
            }
        }
        Row("Auto sync") { Check(label: "SEND MAC TIME ON EVERY CONNECT", on: $m.autoSyncClock) }
        Row("Battery type") {
            options(["ALKALINE", "NI-MH", "LITHIUM"], current: s.batteryType ?? m.batteryType) { m.setSetting(.batteryType, $0) }
        }
        Row("Auto power off") {
            options(["OFF", "5 MIN", "10 MIN", "30 MIN", "60 MIN"], current: s.autoPowerOff) { m.setSetting(.autoPowerOff, $0) }
        }
        Row("Bluetooth") {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    options(["F2 CONTROL", "TIMECODE"], current: s.bluetoothFunction, usbOnly: true) { m.midi.set(.bluetoothFunction, $0) }
                    Seg(label: "FORGET ULTRASYNC", selected: false, enabled: usb) { m.midi.execute(.forgetBluetoothDevice) }
                }
                Text(s.bluetoothFunction == 1
                     ? "TIMECODE MODE: THE F2 LISTENS FOR AN ULTRASYNC BLUE. REMOTE, METERS AND REC LOG STOP WORKING."
                     : "F2 CONTROL MODE: REQUIRED FOR F2 REMOTE (REC, METERS, REC LOG, TC FIX).")
                    .font(.obel(11)).foregroundStyle(s.bluetoothFunction == 1 ? Theme.amber : Theme.dim)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 6) {
                    Seg(label: "FORGET THIS F2 ON THE MAC", selected: false) { m.bt.forget() }
                }
            }
        }
        Header(text: "FIRMWARE", note: nil)
        Row("Installed") {
            HStack(spacing: 20) {
                Text("BOOT \(s.bootVersion ?? "—")")
                Text("SYSTEM \(s.systemVersion ?? m.firmware ?? "—")")
            }.font(.obel(13))
        }
        Header(text: "DANGER", note: "FORMAT ERASES EVERY TAKE ON THE CARD", color: Theme.orange)
        Row("Card + unit", last: true) {
            VStack(alignment: .leading, spacing: 10) {
                SlideToConfirm(label: "SLIDE TO FORMAT SD →", doneLabel: "CONFIRM…", enabled: edit) {
                    confirm = ConfirmRequest(title: "FORMAT SD CARD?",
                                             message: "Every recording on the card in the F2 will be erased. Takes you have not imported are lost for good.",
                                             button: "FORMAT CARD") { m.formatCard() }
                }
                SlideToConfirm(label: "SLIDE TO FACTORY RESET →", doneLabel: "CONFIRM…", enabled: usb) {
                    confirm = ConfirmRequest(title: "FACTORY RESET?",
                                             message: "All F2 settings go back to factory defaults: lo cut, output volume, format, file naming, battery type, auto power off and Bluetooth pairing. Recordings on the card are kept.",
                                             button: "RESET F2") { m.midi.execute(.factoryReset) }
                }
                if !usb { Text("FACTORY RESET NEEDS USB").font(.obel(11)).foregroundStyle(Theme.dim) }
            }
        }
    }

    // MARK: Helpers

    /// Settings both links can change: USB when plugged in, the F2's menu over Bluetooth otherwise.
    private var edit: Bool { m.canEditSettings }

    private func options(_ labels: [String], current: Int?, usbOnly: Bool = false, set: @escaping (Int) -> Void) -> some View {
        HStack(spacing: 6) {
            ForEach(labels.indices, id: \.self) { i in
                Seg(label: labels[i], selected: current == i, enabled: usbOnly ? usb : edit) { set(i) }
            }
        }
    }

    private func abbreviate(_ p: String) -> String { (p as NSString).abbreviatingWithTildeInPath }
}

private struct Header: View {
    let text: String
    let note: String?
    var color: Color = Theme.bone
    var body: some View {
        HStack {
            Text(text).font(.obel(13, .bold)).tracking(2.5).foregroundStyle(color)
            Spacer()
            if let n = note { Text(n).font(.obel(11)).foregroundStyle(Theme.dim) }
        }
        .padding(.horizontal, 20).padding(.vertical, 14)
        .overlay(alignment: .bottom) { HLine() }
    }
}

private struct Row<Content: View>: View {
    let key: String
    var last = false
    @ViewBuilder var content: Content
    init(_ key: String, last: Bool = false, @ViewBuilder content: () -> Content) { self.key = key; self.last = last; self.content = content() }
    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            Kicker(key).frame(width: 150, alignment: .leading)
            content
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20).padding(.vertical, 13)
        .overlay(alignment: .bottom) { if !last { HLine(color: Theme.hair) } }
    }
}

struct Check: View {
    let label: String
    @Binding var on: Bool
    var body: some View {
        Button { on.toggle() } label: {
            HStack(spacing: 10) {
                ZStack {
                    Rectangle().stroke(Theme.bone, lineWidth: 1).frame(width: 14, height: 14)
                    if on { Rectangle().fill(Theme.bone).frame(width: 8, height: 8) }
                }
                Text(label).font(.obel(12))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Drag the handle all the way right to confirm. Releasing early snaps back.
struct SlideToConfirm: View {
    let label: String
    let doneLabel: String
    var enabled = true
    let action: () -> Void
    @State private var x: CGFloat = 0
    @State private var done = false
    private let knob: CGFloat = 34

    var body: some View {
        GeometryReader { g in
            let travel = g.size.width - knob - 6
            ZStack(alignment: .leading) {
                Rectangle().fill(Theme.ground)
                Rectangle().fill(Theme.orange.opacity(0.22)).frame(width: x + knob + 3)
                Text(done ? doneLabel : label).font(.obel(12)).tracking(1.2)
                    .foregroundStyle(Theme.bone).frame(maxWidth: .infinity)
                Rectangle().fill(Theme.orange).frame(width: knob, height: g.size.height - 6)
                    .offset(x: 3 + x)
                    .gesture(DragGesture(minimumDistance: 0)
                        .onChanged { v in guard enabled, !done else { return }; x = min(travel, max(0, v.translation.width)) }
                        .onEnded { _ in
                            guard enabled, !done else { return }
                            if x >= travel - 2 {
                                done = true; action()
                                DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { withAnimation(.easeOut(duration: 0.2)) { done = false; x = 0 } }
                            } else {
                                withAnimation(.easeOut(duration: 0.2)) { x = 0 }
                            }
                        })
            }
            .overlay(Rectangle().stroke(Theme.orange, lineWidth: 1))
        }
        .frame(width: 320, height: 40)
        .opacity(enabled ? 1 : 0.4)
        .accessibilityElement()
        .accessibilityLabel(label)
        .accessibilityAction(named: "Confirm") { if enabled { action() } }
    }
}
