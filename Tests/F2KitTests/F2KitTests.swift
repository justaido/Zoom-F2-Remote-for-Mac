import Foundation
import Testing
@testable import F2Kit

func bytes(_ s: String) -> [UInt8] { s.split(separator: " ").map { UInt8($0, radix: 16)! } }

@Suite struct PacketTests {
    @Test func fileNameFromRealPackets() {
        // Captured from an F2-BT (fw 1.20) right after REC.
        var p = F2PacketParser()
        #expect(p.parse(bytes("c0 10 00 00 21 00 32 00 00 36 00 00 31 00 00 32 00 00")).isEmpty)
        #expect(p.parse(bytes("c0 10 01 31 00 00 36 00 00 5f 00 00 30 00 00 30 00 00")).isEmpty)
        #expect(p.parse(bytes("c0 07 02 32 00 00 00 00 00")) == [.fileName("261216_002")])
    }

    @Test func statusElapsedPowerFormat() {
        var p = F2PacketParser()
        #expect(p.parse(bytes("92 01 01")) == [.recorderState(1)])
        #expect(p.parse(bytes("86 06 00 00 04 00 00 00")) == [.elapsed(seconds: 4)])
        #expect(p.parse(bytes("89 06 00 3b 3b 63 00 00")) == [.remaining(seconds: nil)])
        #expect(p.parse(bytes("88 03 03 00 00")) == [.power(level: 3, onBattery: true, batteryType: 0)])
        #expect(p.parse(bytes("88 03 04 01 03")) == [.power(level: 4, onBattery: false, batteryType: 3)])
        #expect(p.parse(bytes("98 02 03 02")) == [.recFormat(rate: 3, depth: 2)])
        #expect(p.parse(bytes("d3 06 31 2e 32 30 00 00")) == [.firmware("1.20")])
    }

    @Test func meterScale() {
        #expect(F2PacketParser.dB(fromMeter: 126) == 0)
        #expect(F2PacketParser.dB(fromMeter: 0) == -49)
        #expect(abs(F2PacketParser.dB(fromMeter: 63) - (-6.02)) < 0.01)
    }
}

@Suite struct TimecodeTests {
    @Test func formats() {
        let s: Double = 70873.794   // 19:41:13.794
        #expect(Timecode.string(seconds: s, fps: .fps25) == "19:41:13:19")
        #expect(Timecode.string(seconds: s, fps: .fps24) == "19:41:13:19")
        #expect(Timecode.string(seconds: s, fps: .fps120) == "19:41:13:095")
        #expect(Timecode.duration(3725) == "01:02:05")
    }
}

@Suite struct BWFTests {
    static func makeWAV(at url: URL, date: String, timeReference: UInt64, sampleRate: UInt32 = 48000, seconds: Int = 1) throws {
        func le32(_ v: UInt32) -> [UInt8] { withUnsafeBytes(of: v.littleEndian, Array.init) }
        func le16(_ v: UInt16) -> [UInt8] { withUnsafeBytes(of: v.littleEndian, Array.init) }
        var bext = [UInt8](repeating: 0, count: 602)
        for (i, b) in Array(date.utf8).enumerated() { bext[320 + i] = b }
        for (i, b) in Array("19:41:13".utf8).enumerated() { bext[330 + i] = b }
        withUnsafeBytes(of: timeReference.littleEndian) { for i in 0..<8 { bext[338 + i] = $0[i] } }
        let fmt = le16(3) + le16(1) + le32(sampleRate) + le32(sampleRate * 4) + le16(4) + le16(32)
        let data = [UInt8](repeating: 0, count: Int(sampleRate) * 4 * seconds)
        var body = Array("WAVE".utf8)
        body += Array("bext".utf8) + le32(UInt32(bext.count)) + bext
        body += Array("fmt ".utf8) + le32(16) + fmt
        body += Array("data".utf8) + le32(UInt32(data.count)) + data
        try Data(Array("RIFF".utf8) + le32(UInt32(body.count)) + body).write(to: url)
    }

    @Test func readAndPatch() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("bwf-\(UUID()).wav")
        defer { try? FileManager.default.removeItem(at: url) }
        let stamp: UInt64 = 70873 * 48000
        try Self.makeWAV(at: url, date: "2026-12-16", timeReference: stamp)
        let info = try BWF.read(url)
        #expect(info.sampleRate == 48000 && info.channels == 1 && info.bitsPerSample == 32)
        #expect(info.timeReference == stamp)
        #expect(info.duration == 1)
        let before = try Data(contentsOf: url)
        try BWF.writeTimeReference(url, samples: stamp + 38112)
        let after = try Data(contentsOf: url)
        #expect(try BWF.read(url).timeReference == stamp + 38112)
        // Only the 8 TimeReference bytes may differ.
        let diff = zip(before, after).enumerated().filter { $0.element.0 != $0.element.1 }.map(\.offset)
        #expect(diff.allSatisfy { UInt64($0) >= info.timeReferenceOffset && UInt64($0) < info.timeReferenceOffset + 8 })
    }
}

@Suite struct MatchTests {
    @Test func trackerAndMatch() throws {
        let logURL = FileManager.default.temporaryDirectory.appendingPathComponent("log-\(UUID()).jsonl")
        defer { try? FileManager.default.removeItem(at: logURL) }
        let log = RecLog(url: logURL)
        let tracker = TakeTracker(log: log)
        let cal = Calendar.current
        let day = cal.date(from: DateComponents(year: 2026, month: 12, day: 16))!
        let press = day.addingTimeInterval(70873.786)

        tracker.recPressed(at: press)
        tracker.handle(.recorderState(1), at: press.addingTimeInterval(0.115))
        tracker.handle(.fileName("261216_004"), at: press.addingTimeInterval(0.117))
        tracker.handle(.recorderState(0), at: press.addingTimeInterval(4))
        #expect(log.takes.count == 1)
        #expect(log.takes[0].source == .mac)
        #expect(log.takes[0].fileName == "261216_004")

        // Reload from disk: the log survives restarts.
        let reloaded = RecLog(url: logURL)
        #expect(reloaded.takes == log.takes)

        // The card file says 19:41:13.000 (whole second).
        let wav = FileManager.default.temporaryDirectory.appendingPathComponent("261216_004.WAV")
        defer { try? FileManager.default.removeItem(at: wav) }
        try BWFTests.makeWAV(at: wav, date: "2026-12-16", timeReference: UInt64(70873) * 48000)
        let info = try BWF.read(wav)
        var clips = [CardClip(url: wav, name: "261216_004", size: 0, info: info, stamp: info.startDate(), take: nil, imported: false)]
        CardScanner.match(&clips, log: reloaded.takes)
        #expect(clips[0].take?.fileName == "261216_004")
        #expect(abs(clips[0].shift! - 0.786) < 0.001)

        // Import fixes the copy, never the original.
        let dest = FileManager.default.temporaryDirectory.appendingPathComponent("imp-\(UUID())")
        defer { try? FileManager.default.removeItem(at: dest) }
        let r = try CardImporter.importClip(clips[0], into: dest, fixTimecode: true) { _ in }
        #expect(r.fixed)
        #expect(try BWF.read(wav).timeReference == info.timeReference)
        let fixedTR = try BWF.read(r.destination).timeReference
        let want: Double = 70873.786 * 48000
        #expect(fixedTR == UInt64(want.rounded()))
        #expect(!r.renamed)

        // A second import with the same name keeps the first copy untouched and adds numbered ones.
        try Data("edited by hand".utf8).write(to: r.destination)
        let r2 = try CardImporter.importClip(clips[0], into: dest, fixTimecode: true) { _ in }
        let r3 = try CardImporter.importClip(clips[0], into: dest, fixTimecode: true) { _ in }
        #expect(r2.renamed && r2.destination.lastPathComponent == "261216_004 (2).WAV")
        #expect(r3.renamed && r3.destination.lastPathComponent == "261216_004 (3).WAV")
        #expect(try Data(contentsOf: r.destination) == Data("edited by hand".utf8))
        #expect(try BWF.read(r2.destination).timeReference == fixedTR)
        #expect(try FileManager.default.contentsOfDirectory(atPath: r.destination.deletingLastPathComponent().path).count == 3)
    }

    @Test func f2ButtonTakeUsesStatusLatency() {
        let log = RecLog(url: FileManager.default.temporaryDirectory.appendingPathComponent("log-\(UUID()).jsonl"))
        let t = TakeTracker(log: log)
        let now = Date()
        t.handle(.recorderState(1), at: now)
        #expect(log.takes[0].source == .f2Button)
        #expect(abs(log.takes[0].start.timeIntervalSince(now) + TakeTracker.statusLatency) < 0.0001)
    }

    @Test func noMatchFarAway() throws {
        let wav = FileManager.default.temporaryDirectory.appendingPathComponent("x-\(UUID()).WAV")
        defer { try? FileManager.default.removeItem(at: wav) }
        try BWFTests.makeWAV(at: wav, date: "2026-12-16", timeReference: 48000 * 3600)
        let info = try BWF.read(wav)
        var clips = [CardClip(url: wav, name: "x", size: 0, info: info, stamp: info.startDate(), take: nil, imported: false)]
        CardScanner.match(&clips, log: [TakeRecord(start: info.startDate()!.addingTimeInterval(30), source: .mac)])
        #expect(clips[0].take == nil)
    }
}

@Test func sessionFolders() {
    let d = { (s: Double) in Date(timeIntervalSince1970: 1_800_000_000 + s) }
    var f = SessionFolders(starts: [d(0)])
    f.begin(d(3600))
    #expect(f.sessionStart(for: d(-100)) == nil)
    #expect(f.sessionStart(for: d(10)) == d(0))
    #expect(f.sessionStart(for: d(3600.5)) == d(3600))
    #expect(f.sessionStart(for: d(99999)) == d(3600))
    #expect(SessionFolders.name(for: d(0)).hasPrefix("Session "))
}

private func hex(_ s: String) -> [UInt8] { s.split(separator: " ").map { UInt8($0, radix: 16)! } }

@Test func menuParserRealFrames() {
    // Captured from the F2 (fw 1.20) after EB 01 7F.
    let frames = [
        "ee 01 00", "f3 0e 00 00 4d 00 00 65 00 00 6e 00 00 75 00 00", "ef 01 04",
        "f5 11 00 00 46 00 00 69 00 00 6e 00 00 64 00 00 65 00 00", "f5 05 00 01 72 00 00",
        "f5 11 01 00 4c 00 00 6f 00 00 20 00 00 43 00 00 75 00 00", "f5 05 01 01 74 00 00",
        "f5 11 02 00 52 00 00 65 00 00 63 00 00 20 00 00 53 00 00", "f5 11 02 01 65 00 00 74 00 00 74 00 00 69 00 00 6e 00 00",
        "f5 08 02 02 67 00 00 73 00 00",
        "f5 11 03 00 53 00 00 79 00 00 73 00 00 74 00 00 65 00 00", "f5 05 03 01 6d 00 00", "ec 00",
    ].map(hex)
    var p = F2MenuParser()
    var screen: F2MenuScreen?
    for f in frames { if let s = p.feed(f) { screen = s } }
    #expect(screen?.title == "Menu")
    #expect(screen?.rows == ["Finder", "Lo Cut", "Rec Settings", "System"])
    #expect(screen?.row("System") == 3)

    var s = F2Settings()
    F2MenuLabels.apply(["Lo Cut": "On", "Rec Format": "48k/32bit Float", "Rec File Name": "Date (261216_001.WAV)",
                        "Battery Type": "Alkaline", "Auto Power Off": "30min"], to: &s)
    #expect(s.loCut == true && s.recFormat == 1 && s.fileNameType == 0 && s.batteryType == 0 && s.autoPowerOff == 3)
    #expect(s.nextDateName == "261216_001")
    #expect(F2MenuLabels.route(.autoPowerOff, 4)?.option == "60min")
}

@Test func markersRead() throws {
    // Minimal BWF: bext (TR = 10:00:00 at 48 kHz) + fmt + 1 s of mono float + cue/adtl like the F2 writes.
    func le32(_ v: UInt32) -> [UInt8] { withUnsafeBytes(of: v.littleEndian, Array.init) }
    func le16(_ v: UInt16) -> [UInt8] { withUnsafeBytes(of: v.littleEndian, Array.init) }
    func chunk(_ id: String, _ b: [UInt8]) -> [UInt8] { Array(id.utf8) + le32(UInt32(b.count)) + b + (b.count % 2 == 1 ? [0] : []) }
    var bext = [UInt8](repeating: 0, count: 602)
    let tr = UInt64(36000 * 48000)
    bext.replaceSubrange(320..<330, with: Array("2026-12-16".utf8))
    bext.replaceSubrange(338..<346, with: withUnsafeBytes(of: tr.littleEndian, Array.init))
    let fmt = le16(3) + le16(1) + le32(48000) + le32(192000) + le16(4) + le16(32)
    let cue = le32(2) + le32(1) + le32(4800) + Array("data".utf8) + le32(0) + le32(0) + le32(4800)
                      + le32(2) + le32(24000) + Array("data".utf8) + le32(0) + le32(0) + le32(24000)
    let adtl = Array("adtl".utf8) + chunk("labl", le32(1) + Array("01".utf8) + [0, 0]) + chunk("labl", le32(2) + Array("02".utf8) + [0, 0])
    let body = Array("WAVE".utf8) + chunk("bext", bext) + chunk("fmt ", fmt) + chunk("data", [UInt8](repeating: 0, count: 192000)) + chunk("cue ", cue) + chunk("LIST", adtl)
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("f2tl-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let wav = dir.appendingPathComponent("261216_010.WAV")
    try Data(Array("RIFF".utf8) + le32(UInt32(body.count)) + body).write(to: wav)

    #expect(try BWF.markers(wav) == [CueMarker(sample: 4800, label: "01"), CueMarker(sample: 24000, label: "02")])
}

@Test func finderRealFrames() {
    var p = F2FinderEntryParser()
    #expect(p.feed(hex("be 10 00 00 21 00 32 00 00 36 00 00 31 00 00 32 00 00")) == nil)
    #expect(p.feed(hex("be 10 01 31 00 00 36 00 00 5f 00 00 30 00 00 30 00 00")) == nil)
    #expect(p.feed(hex("be 07 02 31 00 00 00 00 00")) == F2CardEntry(name: "261216_001", isFolder: false))
    var q = F2FinderEntryParser()
    _ = q.feed(hex("be 10 00 04 18 00 53 00 00 44 00 00 20 00 00 43 00 00"))
    #expect(q.feed(hex("be 0d 01 41 00 00 52 00 00 44 00 00 00 00 00")) == F2CardEntry(name: "SD CARD", isFolder: true))
    // Path frames exactly as the F2 accepted them.
    #expect(F2FinderEntryParser.pathFrames("SD CARD/") == [
        hex("c3 12 00 18 00 53 00 00 44 00 00 20 00 00 43 00 00 41 00 00"),
        hex("c3 0b 01 52 00 00 44 00 00 2f 00 00 00"),
    ])
}
