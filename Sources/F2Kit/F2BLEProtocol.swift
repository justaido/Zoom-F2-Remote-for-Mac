import Foundation
import CoreBluetooth

/// The "F2 Control" Bluetooth LE protocol of the Zoom F2-BT. See docs/PROTOCOL-BLE.md.
/// Every packet is `[cmd][payload length][payload…]`.
public enum F2BLE {
    public static let service = CBUUID(string: "efbb3936-af1b-738e-2e45-da926442beec")
    /// Write without response only; a write with response is rejected by the F2.
    public static let writeChar = CBUUID(string: "52fbb8fd-959b-a6bd-bf4a-95219236d757")
    public static let notifyChar = CBUUID(string: "b3ab1410-43f0-b1a5-de48-77dc0dfa293e")

    public enum Key: UInt8 { case rec = 0, play = 1, stop = 2, next = 3, prev = 4, mark = 5 }

    /// Key press and release, as the official app sends them.
    public static func key(_ k: Key) -> [[UInt8]] { [[0xA2, 1, k.rawValue], [0xA3, 1, k.rawValue]] }

    /// Set the recorder clock. The F2 only keeps whole seconds, so send it on a second boundary.
    public static func setClock(_ date: Date, calendar: Calendar = .current) -> [UInt8] {
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        return [0xA9, 6, UInt8(c.second!), UInt8(c.minute!), UInt8(c.hour!), UInt8(c.day!), UInt8(c.month!), UInt8(c.year! % 100)]
    }

    public static func headphoneVolume(_ v: UInt8) -> [UInt8] { [0xA1, 2, 0x35, v] }

    /// Connect handshake in the order the official app uses (it identifies as app version 1.4.0.30).
    public static var handshake: [[UInt8]] {
        var ver = [UInt8](repeating: 0, count: 20); ver[0] = 0xD1; ver[1] = 0x12
        for (i, b) in Array("1.4.0.30".utf8).enumerated() { ver[2 + i] = b }
        return [[0xB6, 0], [0xBA, 0], [0x80, 1, 0], ver, [0xD2, 0], [0x80, 1, 0],
                [0x91, 0], [0x95, 1, 0], [0x97, 1, 0], [0xC5, 0], [0xC8, 0], [0xAE, 0],
                [0x8A, 1, 1], [0x8C, 1, 1], [0x8D, 1, 1], [0x8F, 1, 1], [0x90, 1, 1], [0xB4, 1, 0], [0xCA, 0]]
    }

    public static let sampleRates = ["44.1 kHz", "47.952 kHz", "47.952 kHz F", "48 kHz", "48.048 kHz", "48.048 kHz F", "88.2 kHz", "96 kHz", "192 kHz"]
    public static let bitDepths = ["16-bit", "24-bit", "32f"]
    public static let batteryTypes = ["ALKALINE", "NI-MH", "LITHIUM"]
}

public enum F2Event: Equatable, Sendable {
    case meter(dB: Double)
    /// 0 = stopped, 1 = recording (verified). Other values are passed through.
    case recorderState(Int)
    case elapsed(seconds: Int)
    /// nil when the F2 shows "more than 99 hours".
    case remaining(seconds: Int?)
    /// level: 0…4 (4 = full); onBattery false when powered over USB.
    case power(level: Int, onBattery: Bool, batteryType: Int)
    case cardStatus(Int)
    case recFormat(rate: Int, depth: Int)
    case product(String)
    case firmware(String)
    case fileName(String)
    case loCut(Bool)
    case headphoneVolume(Int)
    case fileCount(Int)
    case ack
    case other([UInt8])
}

/// Turns notification packets into events. Keeps state for names split across packets.
public struct F2PacketParser {
    private var nameChars: [UInt8] = []
    public init() {}

    public static func dB(fromMeter v: UInt8) -> Double {
        v == 0 ? -49 : max(-49, min(0, 20 * log10(Double(v) / 126)))
    }

    public mutating func parse(_ v: [UInt8]) -> [F2Event] {
        guard let cmd = v.first else { return [] }
        switch cmd {
        case 0x80: return [.ack]
        case 0x83 where v.count >= 3: return [.meter(dB: Self.dB(fromMeter: v[2]))]
        case 0x86 where v.count >= 8:
            return [.elapsed(seconds: (Int(v[7]) << 7 | Int(v[6])) * 3600 + Int(v[5]) * 60 + Int(v[4]))]
        case 0x89 where v.count >= 7 && v[2] == 0:
            let h = Int(v[6]) << 7 | Int(v[5])
            return [.remaining(seconds: h >= 99 ? nil : h * 3600 + Int(v[4]) * 60 + Int(v[3]))]
        case 0x88 where v.count >= 5:
            return [.power(level: Int(v[2]), onBattery: v[3] == 0 && v[4] != 3, batteryType: Int(v[4]))]
        case 0x92 where v.count >= 3: return [.recorderState(Int(v[2]))]
        case 0x96 where v.count >= 3: return [.cardStatus(Int(v[2]))]
        case 0x98 where v.count >= 4: return [.recFormat(rate: Int(v[2]), depth: Int(v[3]))]
        case 0xBB: return [.product(Self.ascii(v.dropFirst(2)))]
        case 0xD3: return [.firmware(Self.ascii(v.dropFirst(2)))]
        case 0xBD where v.count >= 4: return [.fileCount(Int(v[2]) | Int(v[3]) << 7)]
        case 0xA1 where v.count >= 4:
            if v[2] == 7 { return [.loCut(v[3] != 0)] }
            if v[2] == 0x35 { return [.headphoneVolume(Int(v[3]))] }
            return [.other(v)]
        case 0xBF, 0xC0:
            return parseNameChunk(v)
        default: return [.other(v)]
        }
    }

    /// File names arrive as chunks: `[cmd][len][index][triples…]`, one character per triple
    /// `(char, 0, 0)`. Chunk 0 starts with a 3-byte header. A zero character ends the name.
    private mutating func parseNameChunk(_ v: [UInt8]) -> [F2Event] {
        guard v.count >= 3 else { return [] }
        let index = v[2]
        var i = 3
        if index == 0 { nameChars = []; i += 3 }
        while i < v.count {
            let c = v[i]
            if c == 0 {
                let name = String(decoding: nameChars, as: UTF8.self)
                nameChars = []
                return name.isEmpty ? [] : [.fileName(name)]
            }
            nameChars.append(c)
            i += 3
        }
        return []
    }

    private static func ascii<S: Sequence>(_ s: S) -> String where S.Element == UInt8 {
        String(decoding: s.prefix { $0 != 0 }, as: UTF8.self)
    }
}
