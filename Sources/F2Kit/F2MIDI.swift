import Foundation
import CoreMIDI

/// Recorder settings read over USB (the protocol Zoom's "F2 Editor" uses). See docs/PROTOCOL-USB-MIDI.md.
public struct F2Settings: Equatable, Sendable {
    public var loCut: Bool?
    /// Raw output volume; dB = raw − 50 (65 = +15 dB, as F2 Editor shows).
    public var outputVolume: Int?
    /// 0 = 44.1 kHz / 32f, 1 = 48 kHz / 32f
    public var recFormat: Int?
    /// 0 = date, 1 = user defined
    public var fileNameType: Int?
    public var nextDateName: String?
    public var userName: String?
    /// 0 alkaline, 1 Ni-MH, 2 lithium
    public var batteryType: Int?
    /// 0 off, 1 5 min, 2 10 min, 3 30 min, 4 60 min
    public var autoPowerOff: Int?
    /// 0 F2 Control, 1 Timecode (UltraSync BLUE)
    public var bluetoothFunction: Int?
    public var bootVersion: String?
    public var systemVersion: String?
    public init() {}

    public var outputVolumeDB: Int? { outputVolume.map { $0 - 50 } }
}

public enum F2Param: UInt8, CaseIterable, Sendable {
    case loCut = 1, outputVolume = 2, recFormat = 3, fileNameType = 4, fileNameAuto = 5, fileNameUser = 6,
         dateTime = 7, batteryType = 8, autoPowerOff = 9, bluetoothFunction = 10
}

public enum F2Function: UInt8, Sendable {
    case formatCard = 0x66, factoryReset = 0x67, forgetBluetoothDevice = 0x68, unmountCard = 0x69
}

/// USB MIDI link to the F2. Present only while the recorder is plugged in by USB
/// (Bluetooth is off then, so the two links never run at the same time).
public final class F2MIDI {
    public var onConnected: ((Bool) -> Void)?
    public var onSettings: ((F2Settings) -> Void)?
    public var onTraffic: ((Bool, [UInt8]) -> Void)?

    public private(set) var connected = false { didSet { if connected != oldValue { onConnected?(connected) } } }
    public private(set) var settings = F2Settings() { didSet { onSettings?(settings) } }

    private var client = MIDIClientRef()
    private var inPort = MIDIPortRef()
    private var outPort = MIDIPortRef()
    private var source: MIDIEndpointRef = 0
    private var dest: MIDIEndpointRef = 0
    private var device: UInt8?
    private var sysex: [UInt8] = []

    public init() {
        MIDIClientCreateWithBlock("F2 Remote" as CFString, &client) { [weak self] note in
            if note.pointee.messageID == .msgSetupChanged { DispatchQueue.main.async { self?.refresh() } }
        }
        MIDIInputPortCreateWithBlock(client, "F2 in" as CFString, &inPort) { [weak self] list, _ in
            var bytes: [UInt8] = []
            for p in list.unsafeSequence() {
                bytes += withUnsafeBytes(of: p.pointee.data) { Array($0.prefix(Int(p.pointee.length))) }
            }
            DispatchQueue.main.async { self?.receive(bytes) }
        }
        MIDIOutputPortCreate(client, "F2 out" as CFString, &outPort)
        refresh()
    }

    /// Look for the F2's MIDI ports; connect when it appears, reset when it goes.
    public func refresh() {
        let src = Self.endpoint(count: MIDIGetNumberOfSources(), get: MIDIGetSource)
        let dst = Self.endpoint(count: MIDIGetNumberOfDestinations(), get: MIDIGetDestination)
        guard let src, let dst else {
            if source != 0 { MIDIPortDisconnectSource(inPort, source) }
            source = 0; dest = 0; device = nil; connected = false; settings = F2Settings()
            return
        }
        if src != source {
            if source != 0 { MIDIPortDisconnectSource(inPort, source) }
            source = src
            MIDIPortConnectSource(inPort, src, nil)
        }
        if dst != dest || device == nil {
            dest = dst
            send([0xF0, 0x7E, 0x00, 0x06, 0x01, 0xF7])   // identity request → device id
        }
    }

    private static func endpoint(count: Int, get: (Int) -> MIDIEndpointRef) -> MIDIEndpointRef? {
        for i in 0..<count {
            let e = get(i)
            var name: Unmanaged<CFString>?
            MIDIObjectGetStringProperty(e, kMIDIPropertyDisplayName, &name)
            if let n = name?.takeRetainedValue() as String?, n == "F2" || n.hasPrefix("F2 ") || n.contains("ZOOM F2") { return e }
        }
        return nil
    }

    // MARK: Requests

    public func requestAll() {
        guard let dev = device else { return }
        var delay = 0.0
        for which: UInt8 in [0, 1] { later(delay) { self.send([0xF0, 0x52, 0x00, dev, 0x10, which, 0xF7]) }; delay += 0.05 }
        for p in F2Param.allCases where p != .dateTime {
            later(delay) { self.send([0xF0, 0x52, 0x00, dev, 0x46, p.rawValue, 0xF7]) }; delay += 0.05
        }
    }

    /// Change one setting, then read it back so the UI shows what the recorder accepted.
    public func set(_ p: F2Param, _ value: Int) {
        guard let dev = device else { return }
        send([0xF0, 0x52, 0x00, dev, 0x31, p.rawValue, UInt8(value & 0x7F), UInt8((value >> 7) & 0x7F), 0xF7])
        later(0.15) { self.send([0xF0, 0x52, 0x00, dev, 0x46, p.rawValue, 0xF7]) }
    }

    public func execute(_ f: F2Function) {
        guard let dev = device else { return }
        send([0xF0, 0x52, 0x00, dev, f.rawValue, 0xF7])
    }

    private func later(_ s: Double, _ f: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: f) }

    private func send(_ bytes: [UInt8]) {
        guard dest != 0 else { return }
        onTraffic?(true, bytes)
        let size = MemoryLayout<MIDIPacketList>.size + bytes.count
        let raw = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: MemoryLayout<MIDIPacketList>.alignment)
        defer { raw.deallocate() }
        let list = raw.bindMemory(to: MIDIPacketList.self, capacity: 1)
        let pkt = MIDIPacketListInit(list)
        _ = MIDIPacketListAdd(list, size, pkt, 0, bytes.count, bytes)
        MIDISend(outPort, dest, list)
    }

    // MARK: Replies

    private func receive(_ bytes: [UInt8]) {
        for b in bytes {
            if b == 0xF0 { sysex = [] }
            sysex.append(b)
            if b == 0xF7 { handle(sysex); sysex = [] }
        }
    }

    private func handle(_ m: [UInt8]) {
        onTraffic?(false, m)
        // Identity reply: F0 7E 00 06 02 52 <dev> … F7
        if m.count >= 7, m[1] == 0x7E, m[3] == 0x06, m[4] == 0x02, m[5] == 0x52 {
            device = m[6]
            connected = true
            requestAll()
            return
        }
        guard m.count >= 7, m[1] == 0x52, m[3] == device else { return }
        let body = Array(m[5..<(m.count - 1)])
        switch m[4] {
        case 0x11 where !body.isEmpty:   // version: which, ASCII
            let text = String(decoding: body.dropFirst().prefix { $0 != 0 }, as: UTF8.self)
            if body[0] == 0 { settings.bootVersion = text } else { settings.systemVersion = text }
        case 0x45 where !body.isEmpty:   // parameter: id, value…
            let value = body.count > 1 ? Int(body[1]) | (body.count > 2 && body[0] != 5 && body[0] != 6 ? Int(body[2]) << 7 : 0) : 0
            let text = String(decoding: body.dropFirst().prefix { $0 != 0 }, as: UTF8.self)
            var s = settings
            switch F2Param(rawValue: body[0]) {
            case .loCut: s.loCut = value != 0
            case .outputVolume: s.outputVolume = value
            case .recFormat: s.recFormat = value
            case .fileNameType: s.fileNameType = value
            case .fileNameAuto: s.nextDateName = text
            case .fileNameUser: s.userName = text
            case .batteryType: s.batteryType = value
            case .autoPowerOff: s.autoPowerOff = value
            case .bluetoothFunction: s.bluetoothFunction = value
            default: break
            }
            settings = s
        default: break
        }
    }
}
