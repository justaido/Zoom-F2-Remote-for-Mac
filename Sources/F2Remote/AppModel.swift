import SwiftUI
import AppKit
import F2Kit

enum MeterMode: String, CaseIterable { case pulse = "PULSE BAR", scope = "SCOPE TRAIL" }

struct SessionTake: Identifiable {
    let id: UUID
    var name: String
    let start: Date
    var duration: Int
}

@MainActor
final class AppModel: ObservableObject {
    // MARK: Navigation and preferences
    /// Bumped when a card mounts with auto-import on; the main window opens the import window.
    @Published var importRequest = 0
    @Published var fpsRaw: Int = Pref.int("fps", 25) { didSet { Pref.set("fps", fpsRaw) } }
    @Published var meterModeRaw: String = Pref.string("meterMode", MeterMode.pulse.rawValue) { didSet { Pref.set("meterMode", meterModeRaw) } }
    @Published var autoSyncClock: Bool = Pref.bool("autoSyncClock", true) { didSet { Pref.set("autoSyncClock", autoSyncClock) } }
    @Published var autoImport: Bool = Pref.bool("autoImport", false) { didSet { Pref.set("autoImport", autoImport) } }
    @Published var fixTimecode: Bool = Pref.bool("fixTimecode", true) { didSet { Pref.set("fixTimecode", fixTimecode) } }
    @Published var importFolderPath: String = Pref.string("importFolder", (NSHomeDirectory() as NSString).appendingPathComponent("Movies/F2 Imports")) { didSet { Pref.set("importFolder", importFolderPath) } }

    var fps: FrameRate { FrameRate(rawValue: fpsRaw) ?? .fps25 }
    var meterMode: MeterMode {
        get { MeterMode(rawValue: meterModeRaw) ?? .pulse }
        set { meterModeRaw = newValue.rawValue }
    }

    // MARK: Bluetooth link
    @Published var link: F2Link.State = .searching
    @Published var rssi: Int?
    @Published var product = "ZOOM F2"
    @Published var firmware: String?
    @Published var recording = false
    @Published var elapsed = 0
    @Published var remaining: Int?? = nil
    @Published var batteryLevel: Int?
    @Published var onBattery = true
    @Published var batteryType: Int?
    @Published var cardStatus: Int?
    @Published var recFormat: (rate: Int, depth: Int)?
    @Published var currentFile: String?
    @Published var loCut: Bool?
    @Published var clockSyncedAt: Date?
    @Published var sessionTakes: [SessionTake] = []
    /// Takes since this moment form the session. Survives restarts; NEW SESSION moves it to now.
    @Published var sessionStart: Date = Date(timeIntervalSince1970: Pref.double("sessionStart", Date().timeIntervalSince1970)) {
        didSet { Pref.set("sessionStart", sessionStart.timeIntervalSince1970) }
    }
    /// Every session start so far; imports go into one folder per session.
    private var sessions = SessionFolders(starts: (UserDefaults.standard.array(forKey: "sessionStarts") as? [Double] ?? []).map { Date(timeIntervalSince1970: $0) }) {
        didSet { UserDefaults.standard.set(sessions.starts.map(\.timeIntervalSince1970), forKey: "sessionStarts") }
    }
    var currentSessionFolder: String { SessionFolders.name(for: sessionStart) }

    /// Which session a card clip belongs to, for grouping in the import list.
    struct SessionGroup: Equatable { let id: String; let title: String; let folder: String }
    func sessionGroup(_ c: CardClip) -> SessionGroup {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX")
        guard let t = c.correctedStart ?? c.stamp else { return SessionGroup(id: "undated", title: "UNDATED", folder: "undated") }
        if let s = sessions.sessionStart(for: t), let i = sessions.starts.firstIndex(of: s) {
            f.dateFormat = "yyyy-MM-dd  HH:mm"
            return SessionGroup(id: "s\(i)", title: "SESSION \(String(format: "%02d", sessionNumber(s)))  /  \(f.string(from: s))", folder: SessionFolders.name(for: s))
        }
        f.dateFormat = "yyyy-MM-dd"
        let day = f.string(from: t)
        return SessionGroup(id: "d" + day, title: "BEFORE SESSIONS  /  \(day)", folder: day)
    }

    // MARK: Meter
    @Published var level: Double = -49
    @Published var stickyPeak: Double = -49
    @Published var barPeak: Double = -49
    private var barPeakAt = Date.distantPast
    /// (time, dB) for the last 12 s, for the scope trail.
    var history: [(Date, Double)] = []

    // MARK: USB settings
    @Published var usbConnected = false
    @Published var settings = F2Settings()

    // MARK: Card import
    @Published var card: URL?
    @Published var clips: [CardClip] = []
    @Published var selected: Set<String> = []
    @Published var importing = false
    @Published var importProgress: Double = 0
    @Published var importMessage = "READY"
    @Published var scanning = false

    let bt = F2Link()
    let midi = F2MIDI()
    lazy var menu = F2Menu(send: { [weak self] b in self?.bt.send(b) })
    lazy var finder = F2Finder(send: { [weak self] b in self?.bt.send(b) })
    /// Card contents read from the F2 over Bluetooth (names only), oldest first as the F2 lists them.
    @Published var f2Entries: [F2CardEntry] = []
    @Published var f2ListState = ""
    @Published var f2ListedAt: Date?
    /// A Bluetooth menu operation is running (settings change, read or format).
    @Published var menuBusy = false
    @Published var settingsMessage = ""
    @Published var headphoneVolume: Int?
    let log = RecLog()
    let registry = ImportRegistry()
    lazy var tracker = TakeTracker(log: log)
    private var meterTimer: Timer?
    private var rateTimer: Timer?
    private var eventCount = 0
    @Published var bleRate = 0

    init() {
        bt.onState = { [weak self] s in Task { @MainActor in self?.linkChanged(s) } }
        bt.onEvent = { [weak self] e in Task { @MainActor in self?.handle(e) } }
        bt.onRaw = { [weak self] v in Task { @MainActor in self?.menu.handle(v); self?.finder.handle(v) } }
        bt.onRSSI = { [weak self] r in Task { @MainActor in self?.rssi = r } }
        bt.onTraffic = { out, bytes in TrafficLog.shared.write("BLE", out, bytes) }
        midi.onTraffic = { out, bytes in TrafficLog.shared.write("USB", out, bytes) }
        midi.onConnected = { [weak self] c in Task { @MainActor in self?.usbConnected = c } }
        midi.onSettings = { [weak self] s in Task { @MainActor in self?.settings = s } }
        meterTimer = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.decayPeak() }
        }
        rateTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in guard let self else { return }; self.bleRate = self.eventCount; self.eventCount = 0 }
        }
        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(forName: NSWorkspace.didMountNotification, object: nil, queue: .main) { [weak self] n in
            let url = n.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL
            Task { @MainActor in self?.volumeMounted(url) }
        }
        ws.addObserver(forName: NSWorkspace.didUnmountNotification, object: nil, queue: .main) { [weak self] n in
            let url = n.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL
            Task { @MainActor in self?.volumeUnmounted(url) }
        }
        if let c = CardScanner.mountedF2Cards().first { card = c; rescan() }
        if UserDefaults.standard.object(forKey: "sessionStart") == nil { sessionStart = Calendar.current.startOfDay(for: Date()) }
        if sessions.starts.isEmpty { sessions.begin(sessionStart) }
        loadSession()
    }

    /// Rebuild the session list from the REC log (newest first).
    private func loadSession() {
        sessionTakes = log.takes.filter { $0.start >= sessionStart }.reversed().map {
            SessionTake(id: $0.id, name: $0.fileName ?? "—", start: $0.start, duration: Int(($0.stop ?? $0.start).timeIntervalSince($0.start)))
        }
    }

    func newSession() {
        guard !recording else { return }
        beginSession(at: Date())
        sessionTakes = []
    }

    private func beginSession(at d: Date, formatted: Bool = false) {
        sessionStart = d
        sessions.begin(d)
        if formatted {
            formatStarts.append(d.timeIntervalSince1970)
            UserDefaults.standard.set(formatStarts, forKey: "formatSessionStarts")
        }
    }

    /// Session starts that followed a card format: numbering restarts at 01 there.
    private var formatStarts: [Double] = UserDefaults.standard.array(forKey: "formatSessionStarts") as? [Double] ?? []

    /// Session number on the current card: counts sessions since the last format.
    func sessionNumber(_ start: Date) -> Int {
        let t = start.timeIntervalSince1970
        let since = formatStarts.filter { $0 <= t + 0.001 }.max() ?? -Double.infinity
        return sessions.starts.filter { $0.timeIntervalSince1970 >= since - 0.001 && $0 <= start }.count
    }

    /// A file name the card already used means the card was formatted (numbering restarted):
    /// start a new session so the new takes get their own import folder and never overwrite older copies.
    private func checkNumberingRestart(_ name: String) {
        // Only names used since the last format count: older cards reuse the same numbers.
        let since = formatStarts.max().map { Date(timeIntervalSince1970: $0) } ?? .distantPast
        guard let current = tracker.current,
              log.takes.contains(where: { $0.fileName == name && $0.id != current.id && $0.start >= since }) else { return }
        beginSession(at: current.start.addingTimeInterval(-1), formatted: true)
        sessionTakes.removeAll { $0.id != current.id }
    }

    // MARK: Transport

    func toggleRec() { flash("rec"); recording ? stop() : rec() }

    /// Buttons light up briefly when their action runs, also from shortcuts or the menu bar.
    @Published var flashing: Set<String> = []
    func flash(_ id: String) {
        flashing.insert(id)
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 180_000_000)
            self.flashing.remove(id)
        }
    }

    func rec() {
        guard link == .ready, !recording else { return }
        tracker.recPressed(at: Date())
        bt.press(.rec)
    }

    func stop() { guard link == .ready else { return }; bt.press(.stop) }
    func mark() { guard link == .ready, recording else { return }; flash("mark"); bt.press(.mark) }

    // MARK: Settings — USB when the cable is in, otherwise the F2's own menu over Bluetooth

    /// Settings that both links can change.
    var canEditSettings: Bool { usbConnected || (link == .ready && !recording && !menuBusy) }
    var settingsLink: String {
        if usbConnected { return "USB · CHANGES APPLY NOW" }
        if link == .ready { return recording ? "STOP RECORDING TO CHANGE" : (menuBusy ? "TALKING TO F2…" : "BLUETOOTH · CHANGES APPLY NOW") }
        return "CONNECT THE F2 TO CHANGE"
    }

    func setSetting(_ p: F2Param, _ value: Int) {
        if usbConnected { midi.set(p, value); return }
        guard link == .ready, !recording, let r = F2MenuLabels.route(p, value) else { return }
        applyLocally(p, value)                     // show the choice at once
        if menuBusy { pendingSetting = (p, value); return }   // last click wins, runs next
        runMenu("SETTING \(r.option.uppercased())…") {
            try await self.menu.choose(r.path, option: r.option)
            await self.readSettingsOverBluetooth(quiet: true)
        }
    }

    private var pendingSetting: (F2Param, Int)?

    private func applyLocally(_ p: F2Param, _ v: Int) {
        switch p {
        case .loCut: settings.loCut = v == 1
        case .recFormat: settings.recFormat = v
        case .fileNameType: settings.fileNameType = v
        case .batteryType: settings.batteryType = v
        case .autoPowerOff: settings.autoPowerOff = v
        default: break
        }
    }

    /// Output (headphone) volume, raw value as F2 Editor uses (dB = raw − 50).
    func setOutputVolume(_ raw: Int) {
        let v = max(0, min(80, raw))
        if usbConnected { midi.set(.outputVolume, v); return }
        guard link == .ready else { return }
        bt.send(F2BLE.headphoneVolume(UInt8(v)))
        headphoneVolume = v
        settings.outputVolume = v
    }

    /// Reads the card's file names from the F2 over Bluetooth (about 0.1 s per file).
    func listF2Card() {
        guard link == .ready, !usbConnected, !recording, !menuBusy else { return }
        menuBusy = true
        f2ListState = "OPENING FINDER…"
        var partial: [F2CardEntry] = []
        Task { @MainActor in
            do {
                let all = try await finder.list { e, i, n in
                    partial.append(e)
                    self.f2ListState = "READING \(i) / \(n)"
                    if i % 10 == 0 || i == n { self.f2Entries = partial }
                }
                f2Entries = all
                f2ListedAt = Date()
                f2ListState = ""
            } catch {
                f2ListState = "F2 DID NOT ANSWER — TRY AGAIN"
            }
            menuBusy = false
        }
    }

    /// What the app knows about a file on the F2: its REC log entry, if any.
    func logEntry(forF2File name: String) -> TakeRecord? {
        let base = (name as NSString).deletingPathExtension
        return log.takes.last { $0.fileName == base }
    }

    func formatCard() {
        if !recording { beginSession(at: Date(), formatted: true); sessionTakes = [] }
        if usbConnected { midi.execute(.formatCard); return }
        guard link == .ready, !recording else { return }
        runMenu("FORMATTING SD…") { try await self.menu.formatCard() }
    }

    func readSettingsOverBluetooth(quiet: Bool = false) async {
        guard link == .ready, !usbConnected, !recording else { return }
        if !quiet { menuBusy = true; settingsMessage = "READING F2 MENU…" }
        defer { if !quiet { menuBusy = false } }
        do {
            let d = try await menu.readSettings()
            var s = settings
            F2MenuLabels.apply(d, to: &s)
            if let h = headphoneVolume { s.outputVolume = h }
            settings = s
            if !quiet { settingsMessage = "" }
        } catch {
            settingsMessage = "F2 MENU DID NOT ANSWER"
        }
    }

    private func runMenu(_ label: String, _ work: @escaping () async throws -> Void) {
        guard !menuBusy else { return }
        menuBusy = true; settingsMessage = label
        Task { @MainActor in
            do { try await work(); settingsMessage = "DONE" }
            catch { settingsMessage = "F2 MENU DID NOT ANSWER — TRY AGAIN" }
            menuBusy = false
            if let (p, v) = pendingSetting { pendingSetting = nil; setSetting(p, v); return }
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            if settingsMessage == "DONE" { settingsMessage = "" }
        }
    }

    func syncClock() {
        guard link == .ready else { return }
        bt.syncClock { [weak self] d in Task { @MainActor in self?.clockSyncedAt = d; self?.tracker.clockSyncedAt = d } }
    }

    func reconnect() {
        guard !recording, !usbConnected else { return }
        menu.reset(); finder.reset(); menuBusy = false
        bt.reconnect()
    }

    func resetPeak() { stickyPeak = level }

    // MARK: Events

    private func linkChanged(_ s: F2Link.State) {
        link = s
        if s == .ready, autoSyncClock { syncClock() }
        if s == .ready, !usbConnected {
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                await self.readSettingsOverBluetooth()
            }
        }
        if s != .ready { recording = false; level = -49; menu.reset(); finder.reset(); menuBusy = false }
    }

    private func handle(_ e: F2Event) {
        eventCount += 1
        tracker.handle(e)
        switch e {
        case .meter(let db):
            if let last = lastMeterAt, Date().timeIntervalSince(last) > 2 {
                TrafficLog.shared.note(String(format: "meter gap %.1f s", Date().timeIntervalSince(last)))
            }
            lastMeterAt = Date()
            level = db
            stickyPeak = max(stickyPeak, db)
            if db >= barPeak { barPeak = db; barPeakAt = Date() }
            let now = Date()
            history.append((now, db))
            if let first = history.first, now.timeIntervalSince(first.0) > 12.5 {
                history.removeFirst(history.prefix { now.timeIntervalSince($0.0) > 12 }.count)
            }
        case .recorderState(let s):
            let was = recording
            recording = s == 1
            if recording && !was { stickyPeak = level }
            if recording && !was, let t = tracker.current {
                elapsed = 0
                sessionTakes.insert(SessionTake(id: t.id, name: "…", start: t.start, duration: 0), at: 0)
            }
            if !recording && was, let i = sessionTakes.indices.first {
                sessionTakes[i].duration = elapsed
            }
        case .fileName(let n):
            currentFile = n
            if recording { checkNumberingRestart(n) }
            if recording, let i = sessionTakes.indices.first, sessionTakes[i].name == "…" { sessionTakes[i].name = n }
        case .elapsed(let s):
            if recording { elapsed = s; if let i = sessionTakes.indices.first { sessionTakes[i].duration = s } }
        case .remaining(let r): remaining = .some(r)
        case .power(let level, let bat, let type):
            batteryLevel = level; onBattery = bat; if bat { batteryType = type }
        case .cardStatus(let c): cardStatus = c
        case .recFormat(let r, let d): recFormat = (r, d)
        case .product(let p): product = p
        case .firmware(let f): firmware = f
        case .loCut(let on): loCut = on
        case .headphoneVolume(let v): headphoneVolume = v
        default: break
        }
    }

    /// Pulse-bar peak: holds 3 s, then falls back into the bar.
    private var lastMeterAt: Date?
    private var lastMeterKick: Date?

    /// The F2 sends the meter all the time while connected. If it goes quiet, ask for it again.
    private func meterWatchdog() {
        guard link == .ready, !usbConnected, !menuBusy, let last = lastMeterAt,
              Date().timeIntervalSince(last) > 3,
              lastMeterKick.map({ Date().timeIntervalSince($0) > 5 }) ?? true else { return }
        lastMeterKick = Date()
        if menu.isOpen {
            TrafficLog.shared.note("meter silent: F2 menu left open, closing it")
            menu.closeIfOpen()
        } else {
            TrafficLog.shared.note("meter silent, re-enabling live updates")
            for c: UInt8 in [0x8A, 0x8C, 0x8D, 0x8F, 0x90] { bt.send([c, 1, 1]) }
        }
    }

    private func decayPeak() {
        meterWatchdog()
        if Date().timeIntervalSince(barPeakAt) > 3, barPeak > level {
            barPeak = max(level, barPeak - 0.5)
        }
    }

    // MARK: Card

    private func volumeMounted(_ url: URL?) {
        guard let url, CardScanner.isF2Card(url) else { return }
        card = url
        rescan { [weak self] in
            guard let self, self.autoImport else { return }
            self.importRequest += 1
            NSApp.activate(ignoringOtherApps: true)
            self.startImport()
        }
    }

    private func volumeUnmounted(_ url: URL?) {
        guard let url, url == card else { return }
        card = nil; clips = []; selected = []
    }

    func rescan(then: (() -> Void)? = nil) {
        guard let card else { return }
        scanning = true
        let takes = log.takes, keys = registry.keys
        Task.detached {
            let found = CardScanner.scan(card, log: takes, imported: keys)
            await MainActor.run {
                self.clips = found
                self.selected = Set(found.filter { !$0.imported }.map(\.key))
                self.scanning = false
                then?()
            }
        }
    }

    var newCount: Int { clips.filter { !$0.imported }.count }

    func startImport() {
        let chosen = clips.filter { selected.contains($0.key) }
        guard !chosen.isEmpty, !importing else { return }
        importing = true; importProgress = 0; importMessage = "COPYING + STAMPING…"
        let total = max(1, chosen.reduce(UInt64(0)) { $0 + $1.size })
        let folder = URL(fileURLWithPath: importFolderPath, isDirectory: true)
        let fix = fixTimecode
        let sessions = self.sessions
        Task.detached {
            var done: UInt64 = 0, fixed = 0, renamed = 0, failed = 0
            for clip in chosen {
                do {
                    let base = done
                    let r = try CardImporter.importClip(clip, into: folder, subfolder: sessions.folder(for: clip), fixTimecode: fix) { bytes in
                        let p = Double(base + bytes) / Double(total)
                        Task { @MainActor in self.importProgress = p }
                    }
                    if r.fixed { fixed += 1 }
                    if r.renamed { renamed += 1 }
                    await MainActor.run { self.registry.add(clip.key) }
                } catch { failed += 1 }
                done += clip.size
            }
            let ok = chosen.count - failed
            let fixedCount = fixed, renamedCount = renamed, failedCount = failed
            await MainActor.run {
                self.importing = false
                self.importProgress = 1
                self.importMessage = "DONE · \(ok) COPIED · \(fixedCount) TC FIXED"
                    + (renamedCount > 0 ? " · \(renamedCount) RENAMED, NAME WAS TAKEN" : "") + (failedCount > 0 ? " · \(failedCount) FAILED" : "")
                self.rescan()
            }
        }
    }

    /// Permanently removes the selected clips from the card. Imported copies are not touched.
    func deleteSelected() {
        let chosen = clips.filter { selected.contains($0.key) }
        var failed = 0
        for c in chosen {
            do { try FileManager.default.removeItem(at: c.url); selected.remove(c.key) } catch { failed += 1 }
        }
        importMessage = "DELETED \(chosen.count - failed) FROM CARD" + (failed > 0 ? " · \(failed) FAILED (CARD LOCKED?)" : "")
        importProgress = 0
        rescan()
    }

    func revealImports() {
        NSWorkspace.shared.open(URL(fileURLWithPath: importFolderPath, isDirectory: true))
    }

    func chooseImportFolder() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false; p.canCreateDirectories = true
        p.directoryURL = URL(fileURLWithPath: importFolderPath)
        if p.runModal() == .OK, let u = p.url { importFolderPath = u.path }
    }

    // MARK: Labels

    var linkLabel: String {
        switch link {
        case .bluetoothOff: return "BLUETOOTH OFF"
        case .searching: return usbConnected ? "USB / BLUETOOTH OFF ON F2" : "SEARCHING"
        case .connecting: return "CONNECTING"
        case .handshaking: return "HANDSHAKE"
        case .ready:
            return "BLUETOOTH / \(product)"
        }
    }

    var formatLabel: String {
        guard let f = recFormat else { return "—" }
        let rate = F2BLE.sampleRates.indices.contains(f.rate) ? F2BLE.sampleRates[f.rate] : "?"
        let depth = F2BLE.bitDepths.indices.contains(f.depth) ? F2BLE.bitDepths[f.depth] : "?"
        return "\(rate) \(depth) MONO"
    }

    var batteryLabel: String {
        guard let l = batteryLevel else { return "—" }
        if !onBattery { return "USB POWER" }
        let type = batteryType.flatMap { F2BLE.batteryTypes.indices.contains($0) ? F2BLE.batteryTypes[$0] : nil } ?? ""
        return "\(max(0, l - 1))/3 \(type)"
    }

    var remainingLabel: String {
        switch remaining {
        case .none: return "—"
        case .some(.none): return "> 99 H"
        case .some(.some(let s)): return Timecode.duration(Double(s))
        }
    }

    var batteryShort: String {
        guard let l = batteryLevel else { return "—" }
        if !onBattery { return "USB" }
        let t = ["ALK", "NIMH", "LI"]
        return "\(batteryType.flatMap { t.indices.contains($0) ? t[$0] : nil } ?? "") \(max(0, l - 1))/3"
    }

    var f2CardShort: String {
        guard link == .ready, let c = cardStatus else { return "—" }
        return c == 0 ? "NO CARD" : c == 2 ? "INSTALLED" : "STATUS \(c)"
    }

    var formatShort: String {
        guard let f = recFormat else { return "—" }
        let r = ["44.1k", "47.95k", "47.95kF", "48k", "48.05k", "48.05kF", "88.2k", "96k", "192k"]
        let d = ["16", "24", "32f"]
        return "\(r.indices.contains(f.rate) ? r[f.rate] : "?") / \(d.indices.contains(f.depth) ? d[f.depth] : "?")"
    }

    var batteryFill: Double {
        guard onBattery else { return batteryLevel == nil ? 0 : 1 }
        return batteryLevel.map { Double(max(0, $0 - 1)) / 3 } ?? 0
    }

    var batteryColor: Color {
        guard onBattery, let l = batteryLevel else { return Theme.ok }
        let shown = max(0, l - 1)          // what the row displays, 0…3
        return shown >= 3 ? Theme.ok : shown == 2 ? Theme.amber : Theme.alarm
    }

    var remainingColor: Color? {
        switch remaining {
        case .some(.none): return Theme.ok
        case .some(.some(let s)): return s >= 3600 ? Theme.ok : s >= 600 ? Theme.amber : Theme.alarm
        case .none: return nil
        }
    }

    var signalColor: Color? {
        guard let r = rssi else { return nil }
        return r >= -75 ? Theme.ok : r >= -85 ? Theme.amber : Theme.alarm
    }

    /// The name the F2 will give the next take: the last file + 1 on the same day, else what the F2 reported.
    var nextFileName: String {
        let today: String = { let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyMMdd"; return f.string(from: Date()) }()
        let last = recording ? currentFile : (currentFile ?? log.takes.last?.fileName)
        if settings.fileNameType != 1, let last, last.count == 10, last.hasPrefix(today + "_"),
           let n = Int(last.suffix(3)) {
            return String(format: "%@_%03d.WAV", today, n + 1)
        }
        if let n = settings.nextDateName { return n.uppercased().hasSuffix(".WAV") ? n : n + ".WAV" }
        return "—"
    }

    /// Rec format from the USB settings (F2 Editor offers 44.1 or 48 kHz, both 32-bit float).
    var usbFormatLabel: String {
        switch settings.recFormat {
        case 0: return "44.1 kHz / 32-bit float"
        case 1: return "48 kHz / 32-bit float"
        default: return "—"
        }
    }

    var formatLong: String {
        guard let f = recFormat else { return "—" }
        let r = ["44.1 kHz", "47.952 kHz", "47.952 kHz (pull-down)", "48 kHz", "48.048 kHz", "48.048 kHz (pull-up)", "88.2 kHz", "96 kHz", "192 kHz"]
        let d = ["16-bit", "24-bit", "32-bit float"]
        return "\(r.indices.contains(f.rate) ? r[f.rate] : "?") / \(d.indices.contains(f.depth) ? d[f.depth] : "?")"
    }

    var loCutLabel: String {
        guard link == .ready || usbConnected, let on = settings.loCut ?? loCut else { return "—" }
        return on ? "ON" : "OFF"
    }

    var autoPowerOffLabel: String {
        let o = ["OFF", "5 MIN", "10 MIN", "30 MIN", "60 MIN"]
        guard let i = settings.autoPowerOff, o.indices.contains(i) else { return "—" }
        return o[i]
    }

    /// Length of a take the app recorded, from the REC log.
    func loggedLength(_ t: TakeRecord?) -> String {
        guard let t, let stop = t.stop else { return "—" }
        return Timecode.duration(stop.timeIntervalSince(t.start))
    }

    var sessionSummary: String {
        let n = String(format: "%02d", max(1, sessionNumber(sessionStart)))
        let total = sessionTakes.reduce(0) { $0 + $1.duration }
        return "SESSION \(n) / \(sessionTakes.count) TAKES / \(Timecode.duration(Double(total))) RECORDED"
    }

    var clockShort: String {
        guard let d = clockSyncedAt else { return link == .ready ? "NOT SET" : "—" }
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "HH:mm:ss"
        return f.string(from: d)
    }

    /// True once a take with this file name has been copied by the importer.
    func isImported(_ name: String) -> Bool { registry.keys.contains { $0.hasPrefix(name + "|") } }

    /// The F2's own card, as reported over Bluetooth (not the Mac's mounted volumes).
    var f2CardLabel: String {
        guard link == .ready, let c = cardStatus else { return "—" }
        switch c {
        case 0: return "NO CARD"
        case 2: return "INSTALLED / " + remainingLabel
        default: return "STATUS \(c)"
        }
    }

    var clockLabel: String {
        guard let d = clockSyncedAt else { return "F2 CLOCK NOT SYNCED THIS SESSION" }
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "HH:mm:ss"
        return "F2 CLOCK SET \(f.string(from: d)) / SRC MAC NTP"
    }
}

enum Pref {
    static func int(_ k: String, _ d: Int) -> Int { UserDefaults.standard.object(forKey: k) as? Int ?? d }
    static func double(_ k: String, _ d: Double) -> Double { UserDefaults.standard.object(forKey: k) as? Double ?? d }
    static func bool(_ k: String, _ d: Bool) -> Bool { UserDefaults.standard.object(forKey: k) as? Bool ?? d }
    static func string(_ k: String, _ d: String) -> String { UserDefaults.standard.string(forKey: k) ?? d }
    static func set(_ k: String, _ v: Any) { UserDefaults.standard.set(v, forKey: k) }
}

/// Raw protocol traffic, for debugging: ~/Library/Logs/F2 Remote/traffic.log (meter packets excluded).
final class TrafficLog: @unchecked Sendable {
    static let shared = TrafficLog()
    private let q = DispatchQueue(label: "traffic-log")
    private let url: URL
    private let fmt: ISO8601DateFormatter = { let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f }()
    private init() {
        let dir = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0].appendingPathComponent("Logs/F2 Remote")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        url = dir.appendingPathComponent("traffic.log")
        if let size = try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int, size > 5_000_000 {
            try? FileManager.default.removeItem(at: dir.appendingPathComponent("traffic.old.log"))
            try? FileManager.default.moveItem(at: url, to: dir.appendingPathComponent("traffic.old.log"))
        }
    }
    func note(_ text: String) { append("\(fmt.string(from: Date())) NOTE \(text)\n") }

    func write(_ ch: String, _ out: Bool, _ bytes: [UInt8]) {
        append("\(fmt.string(from: Date())) \(ch) \(out ? ">" : "<") \(bytes.map { String(format: "%02x", $0) }.joined(separator: " "))\n")
    }

    private func append(_ line: String) {
        q.async {
            if !FileManager.default.fileExists(atPath: self.url.path) { FileManager.default.createFile(atPath: self.url.path, contents: nil) }
            if let h = try? FileHandle(forWritingTo: self.url) { h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close() }
        }
    }
}
