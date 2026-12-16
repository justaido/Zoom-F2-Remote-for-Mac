import Foundation

/// A MARK press stored by the F2: a `cue ` point (sample offset in the file) with an `adtl/labl` name ("01", "02", …).
public struct CueMarker: Equatable, Sendable {
    public var sample: UInt64
    public var label: String
}

extension BWF {
    /// Reads the F2's MARK points. They sit after the audio data, so the whole chunk list is walked.
    public static func markers(_ url: URL) throws -> [CueMarker] {
        let h = try FileHandle(forReadingFrom: url)
        defer { try? h.close() }
        let end = try h.seekToEnd()
        var offset: UInt64 = 12
        var points: [UInt32: UInt64] = [:]
        var labels: [UInt32: String] = [:]
        while offset + 8 <= end {
            try h.seek(toOffset: offset)
            guard let ch = try h.read(upToCount: 8), ch.count == 8 else { break }
            let id = String(decoding: ch[0..<4], as: UTF8.self)
            let size = UInt64(ch.le32(4))
            if id == "cue " || id == "LIST", size < 1 << 20, let b = try h.read(upToCount: Int(size)), b.count == Int(size) {
                if id == "cue ", b.count >= 4 {
                    let n = Int(b.le32(0))
                    for i in 0..<n where 4 + 24 * (i + 1) <= b.count {
                        let e = 4 + 24 * i
                        points[b.le32(e)] = UInt64(b.le32(e + 20))   // dwSampleOffset
                    }
                } else if id == "LIST", b.count >= 4, String(decoding: b[0..<4], as: UTF8.self) == "adtl" {
                    var p = 4
                    while p + 12 <= b.count {
                        let sid = String(decoding: b[p..<p + 4], as: UTF8.self)
                        let sz = Int(b.le32(p + 4))
                        if sid == "labl", sz >= 4, p + 8 + sz <= b.count {
                            let name = b[(p + 12)..<(p + 8 + sz)].prefix { $0 != 0 }
                            labels[b.le32(p + 8)] = String(decoding: name, as: UTF8.self)
                        }
                        p += 8 + sz + (sz & 1)
                    }
                }
            }
            offset += 8 + size + (size & 1)
        }
        return points.keys.sorted().map { CueMarker(sample: points[$0]!, label: labels[$0] ?? String(format: "%02d", $0)) }
    }
}

