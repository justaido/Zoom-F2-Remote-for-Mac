import Foundation
import CoreBluetooth

/// Bluetooth LE link to one Zoom F2-BT.
///
/// Connection strategy (the fix for "F2 Control can't find the recorder"):
/// - The recorder's identifier is remembered after the first connection.
/// - On start, a pending connect to the remembered recorder is issued *and* a scan runs, so either
///   path wins. A pending connect never times out: macOS completes it the moment the F2 advertises.
/// - After a disconnect the link reconnects by itself and says so.
public final class F2Link: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    public enum State: Equatable {
        case bluetoothOff
        case searching
        case connecting
        case handshaking
        case ready
    }

    public var onState: ((State) -> Void)?
    public var onEvent: ((F2Event) -> Void)?
    public var onRSSI: ((Int) -> Void)?
    /// Raw traffic for debugging: (outgoing?, bytes). Meter packets are not reported.
    public var onTraffic: ((Bool, [UInt8]) -> Void)?
    /// Every notification, unparsed (menu and Finder frames).
    public var onRaw: (([UInt8]) -> Void)?

    public private(set) var state: State = .searching { didSet { if state != oldValue { onState?(state) } } }

    private var central: CBCentralManager!
    private var peripheral: CBPeripheral?
    private var writer: CBCharacteristic?
    private var queue: [Data] = []
    private var busy = false
    private var parser = F2PacketParser()
    private var rssiTimer: Timer?
    private var handshakeWork: [DispatchWorkItem] = []
    private let defaultsKey = "F2Link.rememberedPeripheral"
    /// True while the F2 dumps its parameters after `A7 00`; each one must be acknowledged,
    /// otherwise the recorder keeps waiting (and ignores its own buttons).
    private var paramDump = false

    public override init() {
        super.init()
        central = CBCentralManager(delegate: self, queue: .main)
    }

    public var rememberedID: UUID? {
        get { UserDefaults.standard.string(forKey: defaultsKey).flatMap(UUID.init) }
        set { UserDefaults.standard.set(newValue?.uuidString, forKey: defaultsKey) }
    }

    /// Drop the link and connect again (the disconnect handler reconnects by itself).
    public func reconnect() {
        if let p = peripheral, p.state == .connected || p.state == .connecting {
            central.cancelPeripheralConnection(p)
        } else {
            central.stopScan()
            start()
        }
    }

    /// Forget the remembered recorder and search again.
    public func forget() {
        rememberedID = nil
        if let p = peripheral { central.cancelPeripheralConnection(p) }
        peripheral = nil
        start()
    }

    // MARK: Sending

    public func send(_ bytes: [UInt8]) { queue.append(Data(bytes)); pump() }

    public func press(_ key: F2BLE.Key) { F2BLE.key(key).forEach(send) }

    /// Send the Mac clock to the F2 exactly at the start of the next whole second.
    /// Calls `done` with the second that was sent.
    public func syncClock(done: ((Date) -> Void)? = nil) {
        let now = Date().timeIntervalSince1970
        let next = (now + 0.05).rounded(.down) + 1
        DispatchQueue.main.asyncAfter(deadline: .now() + (next - now)) { [weak self] in
            let d = Date(timeIntervalSince1970: next)
            self?.send(F2BLE.setClock(d))
            done?(d)
        }
    }

    private func pump() {
        guard !busy, let p = peripheral, let w = writer, !queue.isEmpty else { return }
        let d = queue.removeFirst()
        busy = true
        onTraffic?(true, [UInt8](d))
        p.writeValue(d, for: w, type: .withoutResponse)
        // No write callback for this write type; pace writes like the official app's ack loop.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { [weak self] in self?.busy = false; self?.pump() }
    }

    // MARK: Connection

    private func start() {
        guard central.state == .poweredOn else { state = .bluetoothOff; return }
        state = .searching
        if let id = rememberedID, let known = central.retrievePeripherals(withIdentifiers: [id]).first {
            attach(known)
        }
        central.scanForPeripherals(withServices: [F2BLE.service])
    }

    private func attach(_ p: CBPeripheral) {
        peripheral = p
        p.delegate = self
        central.connect(p)
    }

    public func centralManagerDidUpdateState(_ c: CBCentralManager) {
        if c.state == .poweredOn { start() } else { state = .bluetoothOff; resetLink() }
    }

    public func centralManager(_ c: CBCentralManager, didDiscover p: CBPeripheral, advertisementData: [String: Any], rssi: NSNumber) {
        c.stopScan()
        if let old = peripheral, old.identifier != p.identifier { c.cancelPeripheralConnection(old) }
        rememberedID = p.identifier
        onRSSI?(rssi.intValue)
        if peripheral?.identifier != p.identifier || p.state == .disconnected { attach(p) }
        state = .connecting
    }

    public func centralManager(_ c: CBCentralManager, didConnect p: CBPeripheral) {
        c.stopScan()
        rememberedID = p.identifier
        state = .handshaking
        p.discoverServices([F2BLE.service])
    }

    public func centralManager(_ c: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) {
        resetLink(); c.connect(p)
    }

    public func centralManager(_ c: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) {
        resetLink()
        state = .searching
        c.connect(p)                                        // pending: completes when the F2 is back
        c.scanForPeripherals(withServices: [F2BLE.service]) // in case its identity changed
    }

    private func resetLink() {
        writer = nil; queue.removeAll(); busy = false; parser = F2PacketParser(); paramDump = false
        handshakeWork.forEach { $0.cancel() }; handshakeWork = []
        rssiTimer?.invalidate(); rssiTimer = nil
    }

    public func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
        guard let s = p.services?.first(where: { $0.uuid == F2BLE.service }) else { return }
        p.discoverCharacteristics([F2BLE.writeChar, F2BLE.notifyChar], for: s)
    }

    public func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor s: CBService, error: Error?) {
        for ch in s.characteristics ?? [] {
            if ch.uuid == F2BLE.writeChar { writer = ch }
            if ch.uuid == F2BLE.notifyChar { p.setNotifyValue(true, for: ch) }
        }
    }

    public func peripheral(_ p: CBPeripheral, didUpdateNotificationStateFor ch: CBCharacteristic, error: Error?) {
        guard error == nil, ch.isNotifying else { return }
        // The official app waits for each reply; spacing the steps 150 ms apart has the same effect.
        let steps = F2BLE.handshake
        for (i, s) in steps.enumerated() {
            let w = DispatchWorkItem { [weak self] in self?.send(s) }
            handshakeWork.append(w)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15 * Double(i), execute: w)
        }
        let done = DispatchWorkItem { [weak self] in
            guard let self else { return }
            // Phase 2, as the official app does it: request all parameters, acknowledge each.
            self.paramDump = true
            self.send([0xA7, 0])
            self.state = .ready
            self.rssiTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.peripheral?.readRSSI() }
        }
        handshakeWork.append(done)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15 * Double(steps.count) + 0.3, execute: done)
    }

    public func peripheral(_ p: CBPeripheral, didReadRSSI RSSI: NSNumber, error: Error?) {
        if error == nil { onRSSI?(RSSI.intValue) }
    }

    public func peripheral(_ p: CBPeripheral, didUpdateValueFor ch: CBCharacteristic, error: Error?) {
        guard let d = ch.value, !d.isEmpty else { return }
        let v = [UInt8](d)
        if v[0] != 0x83 { onTraffic?(false, v) }
        if paramDump, v[0] == 0xA1 { send([0x80, 1, 0]) }
        if paramDump, v[0] == 0x82 { send([0x80, 1, 0]); paramDump = false }
        onRaw?(v)
        for e in parser.parse(v) { onEvent?(e) }
    }
}
