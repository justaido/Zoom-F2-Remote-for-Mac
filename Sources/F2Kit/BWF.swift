import Foundation

/// Minimal Broadcast WAV reader/patcher. The F2 writes `bext`, `fmt `, `PAD `, `data`, with no iXML,
/// so the bext TimeReference (samples since midnight) is the only timestamp to change.
public struct BWFInfo: Equatable, Sendable {
    public var sampleRate: Int
    public var channels: Int
    public var bitsPerSample: Int
    /// Samples since midnight, as written in the file.
    public var timeReference: UInt64
    /// "yyyy-mm-dd" from bext OriginationDate.
    public var originationDate: String
    public var originationTime: String
    public var dataBytes: UInt64
    /// File offset of the 8-byte TimeReference field.
    public var timeReferenceOffset: UInt64

    public var duration: Double {
        let frame = max(1, channels * bitsPerSample / 8)
        return Double(dataBytes) / Double(frame) / Double(max(1, sampleRate))
    }
    public var startSecondsSinceMidnight: Double { Double(timeReference) / Double(max(1, sampleRate)) }

    /// Absolute local start time from OriginationDate + TimeReference.
    public func startDate(calendar: Calendar = .current) -> Date? {
        let parts = originationDate.split(whereSeparator: { $0 == "-" || $0 == ":" || $0 == "/" }).compactMap { Int($0) }
        guard parts.count == 3, let day = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])) else { return nil }
        return day.addingTimeInterval(startSecondsSinceMidnight)
    }
}

public enum BWFError: Error, LocalizedError {
    case notWave, noBext, noFmt, truncated
    public var errorDescription: String? {
        switch self {
        case .notWave: return "Not a WAV file"
        case .noBext: return "No bext chunk (not a Broadcast WAV)"
        case .noFmt: return "No fmt chunk"
        case .truncated: return "File is truncated"
        }
    }
}

public enum BWF {
    public static func read(_ url: URL) throws -> BWFInfo {
        let h = try FileHandle(forReadingFrom: url)
        defer { try? h.close() }
        guard let head = try h.read(upToCount: 12), head.count == 12,
              head[0..<4] == Data("RIFF".utf8), head[8..<12] == Data("WAVE".utf8) else { throw BWFError.notWave }
        var offset: UInt64 = 12
        var info = BWFInfo(sampleRate: 0, channels: 0, bitsPerSample: 0, timeReference: 0, originationDate: "", originationTime: "", dataBytes: 0, timeReferenceOffset: 0)
        var haveBext = false, haveFmt = false
        while true {
            try h.seek(toOffset: offset)
            guard let ch = try h.read(upToCount: 8), ch.count == 8 else { break }
            let id = String(decoding: ch[0..<4], as: UTF8.self)
            let size = UInt64(ch.le32(4))
            let body = offset + 8
            switch id {
            case "bext":
                guard let b = try h.read(upToCount: 346), b.count == 346 else { throw BWFError.truncated }
                info.originationDate = String(decoding: b[320..<330], as: UTF8.self)
                info.originationTime = String(decoding: b[330..<338], as: UTF8.self)
                info.timeReference = UInt64(b.le32(338)) | UInt64(b.le32(342)) << 32
                info.timeReferenceOffset = body + 338
                haveBext = true
            case "fmt ":
                guard let f = try h.read(upToCount: 16), f.count == 16 else { throw BWFError.truncated }
                info.channels = Int(f.le16(2))
                info.sampleRate = Int(f.le32(4))
                info.bitsPerSample = Int(f.le16(14))
                haveFmt = true
            case "data":
                info.dataBytes = size
            default: break
            }
            if id == "data" { break }
            offset = body + size + (size & 1)
        }
        guard haveFmt else { throw BWFError.noFmt }
        guard haveBext else { throw BWFError.noBext }
        return info
    }

    /// Overwrite the bext TimeReference of a file in place. Only these 8 bytes change.
    public static func writeTimeReference(_ url: URL, samples: UInt64) throws {
        let info = try read(url)
        let h = try FileHandle(forUpdating: url)
        defer { try? h.close() }
        try h.seek(toOffset: info.timeReferenceOffset)
        var v = samples.littleEndian
        try h.write(contentsOf: Data(bytes: &v, count: 8))
        try h.synchronize()
    }
}

extension Data {
    func le16(_ i: Int) -> UInt16 { UInt16(self[startIndex + i]) | UInt16(self[startIndex + i + 1]) << 8 }
    func le32(_ i: Int) -> UInt32 {
        (0..<4).reduce(UInt32(0)) { $0 | UInt32(self[startIndex + i + $1]) << (8 * UInt32($1)) }
    }
}
