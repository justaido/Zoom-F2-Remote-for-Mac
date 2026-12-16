import Foundation

/// One entry of the F2's card, as listed by its Finder over Bluetooth (names only: no size or length is sent).
public struct F2CardEntry: Equatable, Sendable, Identifiable {
    public var id: String { name }
    public var name: String
    public var isFolder: Bool
}

/// Collects the `BE` frames of one Finder entry.
/// First frame: `BE len 00 type nameLen_lo nameLen_hi text…`; next: `BE len idx text…`; text is (char,0,0) triples.
public struct F2FinderEntryParser: Sendable {
    private var type = 0
    private var expected = 0
    private var chars: [UInt8] = []
    public init() {}

    private static func wide(_ v: ArraySlice<UInt8>) -> [UInt8] {
        let a = Array(v)
        return stride(from: 0, to: a.count, by: 3).map { a[$0] }.filter { $0 != 0 }
    }

    /// Returns the entry once its whole name has arrived.
    public mutating func feed(_ v: [UInt8]) -> F2CardEntry? {
        guard v.first == 0xBE, v.count >= 3 else { return nil }
        if v[2] == 0 {
            guard v.count >= 6 else { return nil }
            type = Int(v[3])
            expected = max(0, Int(v[5]) << 7 | Int(v[4]))
            chars = Self.wide(v[6...])
        } else {
            chars += Self.wide(v[3...])
        }
        // nameLen counts 3 bytes per character plus a 3-byte terminator.
        guard (chars.count + 1) * 3 >= expected else { return nil }
        return F2CardEntry(name: String(decoding: chars, as: UTF8.self), isFolder: type == 4)
    }

    /// `C3` frames that set the list path ("SD CARD/" lists the card).
    public static func pathFrames(_ path: String) -> [[UInt8]] {
        var data: [UInt8] = []
        for u in path.utf8 { data += [u, 0, 0] }
        let n = data.count
        data.append(0)
        var frames: [[UInt8]] = []
        var off = 0, idx: UInt8 = 0
        while off < data.count {
            let k = min(15, data.count - off)
            let chunk = Array(data[off..<off + k])
            frames.append(idx == 0 ? [0xC3, UInt8(k + 3), 0, UInt8(n & 127), UInt8(n >> 7)] + chunk
                                   : [0xC3, UInt8(k + 1), idx] + chunk)
            off += k; idx += 1
        }
        return frames
    }
}

/// Lists the card in the F2 over Bluetooth, the way F2 Control's Finder does.
@MainActor
public final class F2Finder {
    public enum FinderError: Error { case timeout }

    private let send: ([UInt8]) -> Void
    private var parser = F2FinderEntryParser()
    private var expect: (([UInt8]) -> Bool)?
    private var waiting: CheckedContinuation<[UInt8]?, Never>?
    private var entryWait: CheckedContinuation<F2CardEntry?, Never>?

    public init(send: @escaping ([UInt8]) -> Void) { self.send = send }

    /// Give every notification here.
    public func handle(_ v: [UInt8]) {
        if v.first == 0xBE, let e = parser.feed(v), let w = entryWait { entryWait = nil; w.resume(returning: e) }
        if let match = expect, match(v), let w = waiting { expect = nil; waiting = nil; w.resume(returning: v) }
    }

    public func reset() {
        if let w = waiting { waiting = nil; expect = nil; w.resume(returning: nil) }
        if let w = entryWait { entryWait = nil; w.resume(returning: nil) }
    }

    private func request(_ frames: [[UInt8]], until match: @escaping ([UInt8]) -> Bool, timeout: Double = 3) async -> [UInt8]? {
        await withCheckedContinuation { (c: CheckedContinuation<[UInt8]?, Never>) in
            expect = match; waiting = c
            frames.forEach(send)
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(timeout * 1e9))
                if let self, let w = self.waiting { self.waiting = nil; self.expect = nil; w.resume(returning: nil) }
            }
        }
    }

    private func entry(_ i: Int) async -> F2CardEntry? {
        parser = F2FinderEntryParser()
        return await withCheckedContinuation { (c: CheckedContinuation<F2CardEntry?, Never>) in
            entryWait = c
            send([0xAD, 2, UInt8(i & 127), UInt8((i >> 7) & 127)])
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                if let self, let w = self.entryWait { self.entryWait = nil; w.resume(returning: nil) }
            }
        }
    }

    private static let ack: ([UInt8]) -> Bool = { $0.first == 0x80 }

    /// Lists `path` (default: the card). `progress` gets each entry as it arrives.
    public func list(_ path: String = "SD CARD/", progress: (F2CardEntry, Int, Int) -> Void = { _, _, _ in }) async throws -> [F2CardEntry] {
        defer {
            send([0x82, 0])
            send([0xCD, 1, 0])
            // Same as after the menu: make sure live updates (meter, elapsed, status) are on.
            for c: UInt8 in [0x8A, 0x8C, 0x8D, 0x8F, 0x90] { send([c, 1, 1]) }
        }
        guard await request([[0xCD, 1, 1]], until: Self.ack) != nil,
              await request([[0xAA, 0]], until: Self.ack) != nil,
              await request(F2FinderEntryParser.pathFrames(path), until: Self.ack) != nil,
              let count = await request([[0xBC, 0]], until: { $0.first == 0xBD && $0.count >= 4 })
        else { throw FinderError.timeout }
        let n = Int(count[3]) << 7 | Int(count[2])
        var out: [F2CardEntry] = []
        for i in 0..<n {
            guard let e = await entry(i) else { throw FinderError.timeout }
            out.append(e)
            progress(e, i + 1, n)
        }
        return out
    }
}
