import SwiftUI
import F2Kit

/// `F2Remote --snapshot <dir>` renders every screen to PNG with sample data, then exits.
/// Used to check layouts without screen-recording permission.
@MainActor
enum Snapshot {
    nonisolated(unsafe) static var active = false
    static func runIfRequested(_ m: AppModel) {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--snapshot"), i + 1 < args.count else { return }
        let dir = URL(fileURLWithPath: args[i + 1], isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        active = true
        let savedMode = m.meterModeRaw
        sample(m)
        m.meterMode = .pulse
        render(MainView().environmentObject(m), to: dir.appendingPathComponent("main-pulse.png"))
        m.meterMode = .scope
        render(MainView().environmentObject(m), to: dir.appendingPathComponent("main-scope.png"))
        render(SettingsView().environmentObject(m), to: dir.appendingPathComponent("settings.png"))
        render(ImportView().environmentObject(m), to: dir.appendingPathComponent("import.png"))
        render(MenuBarPanel().environmentObject(m), to: dir.appendingPathComponent("menubar.png"))
        m.meterModeRaw = savedMode
        exit(0)
    }

    private static func render<V: View>(_ v: V, to url: URL) {
        let r = ImageRenderer(content: v)
        r.scale = 1
        guard let img = r.nsImage, let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else { return }
        try? png.write(to: url)
    }

    private static func sample(_ m: AppModel) {
        m.link = .ready; m.product = "ZOOM F2"; m.firmware = "1.20"; m.rssi = -62; m.cardStatus = 2
        m.recording = true; m.elapsed = 754; m.currentFile = "261216_009"
        m.batteryLevel = 4; m.onBattery = true; m.batteryType = 0; m.remaining = .some(nil)
        m.recFormat = (3, 2); m.loCut = false; m.clockSyncedAt = Date().addingTimeInterval(-600)
        m.level = -18.4; m.stickyPeak = -4.2; m.barPeak = -9
        let now = Date()
        var h: [(Date, Double)] = []
        for i in 0..<150 {
            let x = Double(i)
            let db: Double = -30.0 + 14.0 * sin(x / 6.0) + Double(i % 7)
            h.append((now.addingTimeInterval(-12.0 + x * 0.08), db))
        }
        m.history = h
        m.sessionTakes = [SessionTake(id: UUID(), name: "261216_009", start: now.addingTimeInterval(-754), duration: 754),
                          SessionTake(id: UUID(), name: "261216_008", start: now.addingTimeInterval(-2000), duration: 41),
                          SessionTake(id: UUID(), name: "261216_007", start: now.addingTimeInterval(-3000), duration: 708)]
        m.usbConnected = false
        if let c = m.card { m.clips = CardScanner.scan(c, log: m.log.takes, imported: m.registry.keys); m.selected = Set(m.clips.filter { !$0.imported }.map(\.key)) }
        var s = F2Settings(); s.loCut = false; s.outputVolume = 65; s.recFormat = 1; s.fileNameType = 0; s.nextDateName = "261216_010.WAV"
        s.batteryType = 0; s.autoPowerOff = 3; s.bluetoothFunction = 0; s.bootVersion = "1.00"; s.systemVersion = "1.20"
        m.settings = s
    }
}

/// A ScrollView, except in snapshot mode (ImageRenderer cannot draw scroll views).
struct Scroll<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        if Snapshot.active { VStack(spacing: 0) { content; Spacer(minLength: 0) } } else { ScrollView { content } }
    }
}
