import Foundation

/// One recorded take, as seen from the Mac.
public struct TakeRecord: Codable, Equatable, Identifiable, Sendable {
    public enum Source: String, Codable, Sendable {
        /// REC was sent from this app. Measured: first sample within ±11 ms of the send.
        case mac
        /// REC was pressed on the recorder; start estimated from the status message.
        case f2Button
    }
    public var id: UUID
    /// Mac-clock time of the first audio sample.
    public var start: Date
    public var source: Source
    public var fileName: String?
    public var stop: Date?
    /// When the F2 clock was last set from the Mac before this take (nil if never in this session).
    public var clockSyncedAt: Date?

    public init(id: UUID = UUID(), start: Date, source: Source, fileName: String? = nil, stop: Date? = nil, clockSyncedAt: Date? = nil) {
        self.id = id; self.start = start; self.source = source; self.fileName = fileName; self.stop = stop; self.clockSyncedAt = clockSyncedAt
    }

    public var accuracyLabel: String { source == .mac ? "MAC REC ±11 ms" : "F2 BUTTON ±50 ms" }
}

/// Append-only log on disk (JSON lines). Survives quitting the app: the import can run days later.
public final class RecLog {
    public let url: URL
    public private(set) var takes: [TakeRecord] = []

    public static var defaultURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("F2 Remote", isDirectory: true)
        return dir.appendingPathComponent("rec-log.jsonl")
    }

    public init(url: URL = RecLog.defaultURL) {
        self.url = url
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        load()
    }

    private static let encoder: JSONEncoder = { let e = JSONEncoder(); e.dateEncodingStrategy = .millisecondsSince1970; e.outputFormatting = .sortedKeys; return e }()
    private static let decoder: JSONDecoder = { let d = JSONDecoder(); d.dateDecodingStrategy = .millisecondsSince1970; return d }()

    private func load() {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return }
        var byID: [UUID: TakeRecord] = [:]
        var order: [UUID] = []
        for line in text.split(separator: "\n") {
            guard let t = try? Self.decoder.decode(TakeRecord.self, from: Data(line.utf8)) else { continue }
            if byID[t.id] == nil { order.append(t.id) }
            byID[t.id] = t   // later lines update earlier ones
        }
        takes = order.compactMap { byID[$0] }
    }

    /// Insert or update a take. Each change is appended as a new line, the last line wins.
    public func save(_ t: TakeRecord) {
        if let i = takes.firstIndex(where: { $0.id == t.id }) { takes[i] = t } else { takes.append(t) }
        guard var data = try? Self.encoder.encode(t) else { return }
        data.append(0x0A)
        if !FileManager.default.fileExists(atPath: url.path) { FileManager.default.createFile(atPath: url.path, contents: nil) }
        if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(data); try? h.close() }
    }
}

/// Turns REC presses and recorder messages into takes with an exact start time.
public final class TakeTracker {
    /// Delay from sending REC to the first sample. Measured with 3 beep tests: −11, +8, +7 ms.
    public static let macSendLatency: TimeInterval = 0.0
    /// Delay from the first sample to the "recording" status message. Measured ~0.12 s after a Mac REC;
    /// assumed the same for the recorder's own button.
    public static let statusLatency: TimeInterval = 0.12

    public let log: RecLog
    public private(set) var current: TakeRecord?
    public var clockSyncedAt: Date?
    private var pendingPress: Date?

    public init(log: RecLog) { self.log = log }

    /// Call right before sending REC from the Mac.
    public func recPressed(at t: Date = Date()) { if current == nil { pendingPress = t } }

    public func handle(_ e: F2Event, at t: Date = Date()) {
        switch e {
        case .recorderState(let s) where s == 1:
            guard current == nil else { return }
            let take: TakeRecord
            if let p = pendingPress, t.timeIntervalSince(p) < 2.5, t >= p {
                take = TakeRecord(start: p.addingTimeInterval(Self.macSendLatency), source: .mac, clockSyncedAt: clockSyncedAt)
            } else {
                take = TakeRecord(start: t.addingTimeInterval(-Self.statusLatency), source: .f2Button, clockSyncedAt: clockSyncedAt)
            }
            pendingPress = nil
            current = take
            log.save(take)
        case .recorderState(let s) where s == 0:
            guard var c = current else { return }
            c.stop = t
            log.save(c)
            current = nil
        case .fileName(let name):
            guard var c = current, c.fileName == nil, t.timeIntervalSince(c.start) < 10 else { return }
            c.fileName = name
            current = c
            log.save(c)
        default:
            break
        }
    }
}
