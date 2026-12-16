import Foundation

/// One screen of the F2's own menu, as mirrored over Bluetooth (the way F2 Control changes settings).
public struct F2MenuScreen: Equatable, Sendable {
    /// 0 = list of sub-menus, 1 = choice list, 8 = info, 11 = choice applied, 15 = menu closed.
    public var style: Int = -1
    public var title = ""
    public var rows: [String] = []
    public var values: [String] = []
    /// In a choice list (style 1): the row that is currently set.
    public var current: Int?

    public func row(_ label: String) -> Int? {
        rows.firstIndex { $0.lowercased().hasPrefix(label.lowercased()) }
    }
    public func value(_ label: String) -> String? { row(label).flatMap { values.indices.contains($0) ? values[$0] : nil } }
}

/// Collects menu frames (EE … EC) into a screen.
///
/// Text frames are `[cmd][len][row][chunk][text…]`; odd commands (F3/F5/F7) carry 3-byte characters
/// (char, 0, 0), even ones (F2/F4/F6) plain bytes. Chunks are joined in order.
public struct F2MenuParser: Sendable {
    private var style = -1
    private var title: [Int: String] = [:]
    private var rows: [Int: [Int: String]] = [:]
    private var values: [Int: [Int: String]] = [:]
    private var current: Int?
    private var open = false

    public init() {}

    public static func isMenuFrame(_ v: [UInt8]) -> Bool {
        guard let c = v.first else { return false }
        return c == 0xEC || c == 0xED || c == 0xEE || c == 0xEF || (0xF1...0xF9).contains(c) || c == 0xFD || c == 0xE5
    }

    private static func text(_ v: [UInt8], wide: Bool) -> String {
        guard v.count > 4 else { return "" }
        let body = Array(v[4...])
        let chars = wide ? stride(from: 0, to: body.count, by: 3).map { body[$0] } : body
        return String(decoding: chars.filter { $0 != 0 }, as: UTF8.self)
    }

    /// Feed one notification. Returns the finished screen when the closing EC frame arrives.
    public mutating func feed(_ v: [UInt8]) -> F2MenuScreen? {
        guard let c = v.first else { return nil }
        switch c {
        case 0xEE:
            self = F2MenuParser()
            open = true
            style = v.count > 2 ? Int(v[2]) : -1
        case 0xED where v.count > 2: current = Int(v[2])
        case 0xF2, 0xF3 where v.count > 3:
            title[Int(v[3])] = Self.text(v, wide: c == 0xF3)
        case 0xF4, 0xF5 where v.count > 3:
            rows[Int(v[2]), default: [:]][Int(v[3])] = Self.text(v, wide: c == 0xF5)
        case 0xF6, 0xF7 where v.count > 3:
            values[Int(v[2]), default: [:]][Int(v[3])] = Self.text(v, wide: c == 0xF7)
        case 0xEC:
            guard open else { return nil }
            open = false
            let join = { (d: [Int: String]) in d.keys.sorted().map { d[$0]! }.joined() }
            let n = (rows.keys.max() ?? -1) + 1
            return F2MenuScreen(style: style, title: join(title),
                                rows: (0..<n).map { join(rows[$0] ?? [:]) },
                                values: (0..<n).map { join(values[$0] ?? [:]) },
                                current: current)
        default: break
        }
        return nil
    }
}

/// Drives the F2's menu over Bluetooth: `EB 01 7F` opens/refreshes, `EB 01 7E` goes back,
/// `EB 01 n` selects row n. Every call ends by closing the menu again.
@MainActor
public final class F2Menu {
    public enum MenuError: Error { case timeout, notFound(String), notApplied }

    private let send: ([UInt8]) -> Void
    private var parser = F2MenuParser()
    private var waiting: CheckedContinuation<F2MenuScreen?, Never>?
    private var busy = false
    /// True while the F2 shows its remote menu (it sends no live updates then).
    public private(set) var isOpen = false

    public init(send: @escaping ([UInt8]) -> Void) { self.send = send }

    /// Give every notification here; returns true if it was a menu frame.
    @discardableResult
    public func handle(_ v: [UInt8]) -> Bool {
        guard F2MenuParser.isMenuFrame(v) else { return false }
        if let s = parser.feed(v) {
            isOpen = s.style != 15
            if let w = waiting { waiting = nil; w.resume(returning: s) }
        }
        return true
    }

    /// The link dropped: release anyone waiting.
    public func reset() {
        parser = F2MenuParser()
        if let w = waiting { waiting = nil; w.resume(returning: nil) }
        busy = false
    }

    private func step(_ code: UInt8?, timeout: Double = 3) async -> F2MenuScreen? {
        await withCheckedContinuation { (c: CheckedContinuation<F2MenuScreen?, Never>) in
            waiting = c
            if let code { send([0xEB, 1, code]) }
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(timeout * 1e9))
                if let self, let w = self.waiting { self.waiting = nil; w.resume(returning: nil) }
            }
        }
    }

    /// Open the menu and climb to its top screen.
    private func root() async throws -> F2MenuScreen {
        guard var s = await step(0x7F) else { throw MenuError.timeout }
        if s.style == 15 { guard let r = await step(0x7F) else { throw MenuError.timeout }; s = r }
        var n = 0
        while s.title != "Menu", n < 6 {
            guard let up = await step(0x7E) else { throw MenuError.timeout }
            if up.style == 15 { guard let r = await step(0x7F) else { throw MenuError.timeout }; s = r } else { s = up }
            n += 1
        }
        return s
    }

    /// Close a menu that was left open (for example by a format that outlasted us).
    public func closeIfOpen() {
        guard isOpen, !busy else { return }
        Task { try? await exclusive { await close() } }
    }

    private func close() async {
        for _ in 0..<6 {
            guard let s = await step(0x7E) else { break }
            if s.style == 15 { break }
        }
        // Leaving the menu stops the F2's live updates (meter, elapsed time, status);
        // F2 Control turns them back on the same way after every menu visit.
        for c: UInt8 in [0x8A, 0x8C, 0x8D, 0x8F, 0x90] { send([c, 1, 1]) }
    }

    private func enter(_ s: F2MenuScreen, _ label: String) async throws -> F2MenuScreen {
        guard let i = s.row(label) else { throw MenuError.notFound(label) }
        guard let next = await step(UInt8(i)) else { throw MenuError.timeout }
        return next
    }

    private func exclusive<T>(_ body: () async throws -> T) async throws -> T {
        while busy { try await Task.sleep(nanoseconds: 50_000_000) }
        busy = true
        defer { busy = false }
        return try await body()
    }

    /// Walk `path` from the top menu, pick `option` (row label prefix), then close the menu.
    public func choose(_ path: [String], option: String) async throws {
        try await exclusive {
            var s = try await root()
            do {
                for p in path { s = try await enter(s, p) }
                let r = try await enter(s, option)
                guard r.style == 11 || r.style == 0 || r.style == 1 else { throw MenuError.notApplied }
            } catch { await close(); throw error }
            await close()
        }
    }

    /// System → SD Card Format → Execute. Erases the card in the F2.
    public func formatCard() async throws {
        try await exclusive {
            var s = try await root()
            do {
                s = try await enter(s, "System")
                s = try await enter(s, "SD Card Format")
                guard s.row("Execute") != nil else { throw MenuError.notFound("Execute") }
                _ = try await enter(s, "Execute")
            } catch { await close(); throw error }
            // Formatting takes ~10 s or more. The F2 ignores the menu while it works, then shows
            // the System screen again: wait for that before closing, or the menu stays open.
            _ = await step(nil, timeout: 180)
            await close()
        }
    }

    /// Read current values: Lo Cut, Rec Format, Rec File Name, Battery Type, Auto Power Off.
    public func readSettings() async throws -> [String: String] {
        try await exclusive {
            var out: [String: String] = [:]
            let top = try await root()
            do {
                let lo = try await enter(top, "Lo Cut")
                out["Lo Cut"] = lo.value("On/Off")
                _ = await step(0x7E)
                let rec = try await enter(top, "Rec Settings")
                out["Rec Format"] = rec.value("Rec Format")
                out["Rec File Name"] = rec.value("Rec File Name")
                _ = await step(0x7E)
                let sys = try await enter(top, "System")
                out["Battery Type"] = sys.value("Battery Type")
                out["Auto Power Off"] = sys.value("Auto Power Off")
            } catch { await close(); throw error }
            await close()
            return out
        }
    }
}

/// Labels the F2 menu uses, mapped to the indices F2Settings / F2 Editor use.
public enum F2MenuLabels {
    public static let loCut = ["Off", "On"]
    public static let recFormat = ["44.1k", "48k"]
    public static let fileName = ["Date", "User Defined"]
    public static let battery = ["Alkaline", "Ni-MH", "Lithium"]
    public static let autoPowerOff = ["Off", "5min", "10min", "30min", "60min"]

    public static func index(_ value: String?, in labels: [String]) -> Int? {
        guard let v = value?.lowercased() else { return nil }
        return labels.firstIndex { v.hasPrefix($0.lowercased()) }
    }

    /// Apply values from `F2Menu.readSettings()` to settings.
    public static func apply(_ d: [String: String], to s: inout F2Settings) {
        if let i = index(d["Lo Cut"], in: loCut) { s.loCut = i == 1 }
        if let i = index(d["Rec Format"], in: recFormat) { s.recFormat = i }
        if let i = index(d["Rec File Name"], in: fileName) { s.fileNameType = i }
        if let n = d["Rec File Name"], let a = n.firstIndex(of: "("), let b = n.firstIndex(of: ".") , a < b {
            s.nextDateName = String(n[n.index(after: a)..<b])
        }
        if let i = index(d["Battery Type"], in: battery) { s.batteryType = i }
        if let i = index(d["Auto Power Off"], in: autoPowerOff) { s.autoPowerOff = i }
    }

    /// Menu path and option label for a setting change.
    public static func route(_ p: F2Param, _ value: Int) -> (path: [String], option: String)? {
        switch p {
        case .loCut: return (["Lo Cut", "On/Off"], loCut[safe: value] ?? "")
        case .recFormat: return (["Rec Settings", "Rec Format"], recFormat[safe: value] ?? "")
        case .fileNameType: return (["Rec Settings", "Rec File Name"], fileName[safe: value] ?? "")
        case .batteryType: return (["System", "Battery Type"], battery[safe: value] ?? "")
        case .autoPowerOff: return (["System", "Auto Power Off"], autoPowerOff[safe: value] ?? "")
        default: return nil
        }
    }
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}
