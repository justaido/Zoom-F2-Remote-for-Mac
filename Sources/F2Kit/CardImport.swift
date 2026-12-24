import Foundation

/// A WAV on the card, matched against the REC log.
public struct CardClip: Identifiable, Equatable, Sendable {
    public var id: String { key }
    public let url: URL
    public let name: String
    public let size: UInt64
    public let info: BWFInfo
    /// The F2's own start (whole seconds, F2 clock).
    public let stamp: Date?
    public var take: TakeRecord?
    public var imported: Bool

    /// Identifies a recording across mounts: name + size + original timestamp.
    public var key: String { "\(name)|\(size)|\(info.originationDate)|\(info.timeReference)" }
    /// Exact start (Mac clock) when the REC log knows this take.
    public var correctedStart: Date? { take?.start }
    /// How far the corrected start is from the F2's stamp, in seconds.
    public var shift: Double? {
        guard let c = correctedStart, let s = stamp else { return nil }
        return c.timeIntervalSince(s)
    }
}

public enum CardScanner {
    /// The F2 keeps an `F2_Settings` folder on its card; its own volume label is F2_SD.
    public static func isF2Card(_ volume: URL) -> Bool {
        let fm = FileManager.default
        var dir: ObjCBool = false
        if fm.fileExists(atPath: volume.appendingPathComponent("F2_Settings").path, isDirectory: &dir), dir.boolValue { return true }
        return volume.lastPathComponent.uppercased().hasPrefix("F2_SD")
    }

    public static func mountedF2Cards() -> [URL] {
        let keys: [URLResourceKey] = [.volumeIsRemovableKey]
        let vols = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) ?? []
        return vols.filter(isF2Card)
    }

    /// Every WAV at the top of the card, newest first, matched against the log.
    public static func scan(_ volume: URL, log: [TakeRecord], imported: Set<String>) -> [CardClip] {
        let fm = FileManager.default
        let items = (try? fm.contentsOfDirectory(at: volume, includingPropertiesForKeys: [.fileSizeKey], options: [.skipsHiddenFiles])) ?? []
        var clips: [CardClip] = []
        for url in items where url.pathExtension.lowercased() == "wav" {
            guard let info = try? BWF.read(url) else { continue }
            let size = UInt64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            let name = url.deletingPathExtension().lastPathComponent
            var clip = CardClip(url: url, name: name, size: size, info: info, stamp: info.startDate(), take: nil, imported: false)
            clip.imported = imported.contains(clip.key)
            clips.append(clip)
        }
        match(&clips, log: log)
        return clips.sorted { ($0.stamp ?? .distantPast) > ($1.stamp ?? .distantPast) }
    }

    /// Pair clips with logged takes. A take matches when its file name agrees (or is unknown)
    /// and its Mac-clock start is within a few seconds of the F2's whole-second stamp.
    /// With matching names the window widens to 12 h, which covers an F2 clock that was never synced.
    public static func match(_ clips: inout [CardClip], log: [TakeRecord]) {
        var used = Set<UUID>()
        for i in clips.indices {
            guard let stamp = clips[i].stamp else { continue }
            let name = clips[i].name.lowercased()
            var best: (TakeRecord, Double)?
            for t in log where !used.contains(t.id) {
                let named = t.fileName.map { $0.lowercased().replacingOccurrences(of: ".wav", with: "") }
                if let n = named, n != name { continue }
                // The F2 truncates to whole seconds, so the true start is normally stamp + 0…1 s.
                let d = abs(t.start.timeIntervalSince(stamp) - 0.5)
                let limit = named == nil ? 3.0 : 12 * 3600
                guard d <= limit else { continue }
                if best == nil || d < best!.1 { best = (t, d) }
            }
            if let b = best { clips[i].take = b.0; used.insert(b.0.id) }
        }
    }
}

/// Remembers which recordings were already copied, so a card with hundreds of files only offers new ones.
public final class ImportRegistry {
    public let url: URL
    public private(set) var keys: Set<String> = []

    public init(url: URL = RecLog.defaultURL.deletingLastPathComponent().appendingPathComponent("imported.json")) {
        self.url = url
        if let d = try? Data(contentsOf: url), let k = try? JSONDecoder().decode(Set<String>.self, from: d) { keys = k }
    }

    public func add(_ key: String) {
        keys.insert(key)
        if let d = try? JSONEncoder().encode(keys) { try? d.write(to: url, options: .atomic) }
    }
}

public enum CardImporter {
    public struct Result: Sendable {
        public let destination: URL
        public let fixed: Bool
        /// The name was already taken in the folder, so this copy got a number: "261216_004 (2).WAV".
        public let renamed: Bool
    }

    /// `name` if it is free in `dir`, otherwise "name (2)", "name (3)"…
    static func freeURL(for name: String, in dir: URL) -> URL {
        let first = dir.appendingPathComponent(name)
        let ext = first.pathExtension, base = first.deletingPathExtension().lastPathComponent
        var url = first, n = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = dir.appendingPathComponent(ext.isEmpty ? "\(base) (\(n))" : "\(base) (\(n)).\(ext)")
            n += 1
        }
        return url
    }

    /// Copy one clip into `<folder>/<subfolder>/<name>.WAV`, never touching the card.
    /// An existing file is never replaced: the new copy gets a number instead.
    /// `subfolder` defaults to the recording date (yyyy-MM-dd).
    /// With `fixTimecode` and a matched take, the copy's bext TimeReference becomes the exact start.
    /// `progress` reports bytes copied for this file.
    public static func importClip(_ clip: CardClip, into folder: URL, subfolder: String? = nil, fixTimecode: Bool,
                                  progress: (UInt64) -> Void) throws -> Result {
        let fm = FileManager.default
        let day = clip.info.originationDate.isEmpty ? "undated" : clip.info.originationDate.replacingOccurrences(of: ":", with: "-")
        let dir = folder.appendingPathComponent(subfolder ?? day, isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let partial = dir.appendingPathComponent("." + clip.url.lastPathComponent + ".partial")
        try? fm.removeItem(at: partial)

        // Stream copy (an SD card is not on the same volume, so there is no clone to make).
        fm.createFile(atPath: partial.path, contents: nil)
        let src = try FileHandle(forReadingFrom: clip.url)
        let dst = try FileHandle(forWritingTo: partial)
        var copied: UInt64 = 0
        do {
            while let chunk = try src.read(upToCount: 8 << 20), !chunk.isEmpty {
                try dst.write(contentsOf: chunk)
                copied += UInt64(chunk.count)
                progress(copied)
            }
            try dst.synchronize()
        } catch {
            try? src.close(); try? dst.close(); try? fm.removeItem(at: partial); throw error
        }
        try src.close(); try dst.close()

        var fixed = false
        if fixTimecode, let start = clip.correctedStart {
            let samples = UInt64((Timecode.secondsSinceMidnight(start) * Double(clip.info.sampleRate)).rounded())
            try BWF.writeTimeReference(partial, samples: samples)
            fixed = true
        }
        // Keep the card file's dates on the copy.
        if let attrs = try? fm.attributesOfItem(atPath: clip.url.path) {
            var keep: [FileAttributeKey: Any] = [:]
            keep[.creationDate] = attrs[.creationDate]
            keep[.modificationDate] = attrs[.modificationDate]
            try? fm.setAttributes(keep, ofItemAtPath: partial.path)
        }
        // moveItem fails rather than replaces, so a file that appears in between is safe too.
        let dest = freeURL(for: clip.url.lastPathComponent, in: dir)
        do { try fm.moveItem(at: partial, to: dest) } catch { try? fm.removeItem(at: partial); throw error }
        return Result(destination: dest, fixed: fixed, renamed: dest.lastPathComponent != clip.url.lastPathComponent)
    }
}


/// Sessions are spans of time that start when the user presses NEW SESSION.
/// Each session gets its own import folder, named after its start: "Session 2026-12-16 21.27".
public struct SessionFolders: Sendable {
    public private(set) var starts: [Date]
    public init(starts: [Date]) { self.starts = starts.sorted() }

    public mutating func begin(_ d: Date) {
        guard !starts.contains(where: { abs($0.timeIntervalSince(d)) < 2 }) else { return }
        starts.append(d); starts.sort()
    }

    /// The session a recording starting at `date` belongs to, or nil if it predates every session.
    public func sessionStart(for date: Date) -> Date? { starts.last { $0 <= date.addingTimeInterval(1) } }

    public static func name(for start: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH.mm"
        return "Session " + f.string(from: start)
    }

    /// Folder for a clip: its session's folder, or the recording date for clips older than any session.
    public func folder(for clip: CardClip) -> String? {
        guard let t = clip.correctedStart ?? clip.stamp, let s = sessionStart(for: t) else { return nil }
        return Self.name(for: s)
    }
}
