import Foundation
import CoreBluetooth

/// Finds, connects to and controls the Chameleon gimbal over Bluetooth.
final class GimbalManager: NSObject, ObservableObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    enum LinkState: String {
        case bluetoothOff = "Bluetooth off"
        case idle = "Not connected"
        case scanning = "Searching…"
        case connecting = "Connecting…"
        case ready = "Connected"
    }

    @Published var state: LinkState = .idle
    @Published var deviceName = ""
    @Published var battery: Int?
    @Published var onExternalPower = false
    @Published var yaw: Double = 0
    @Published var pitch: Double = 0
    @Published var isTracking = false
    @Published var log: [String] = []

    // Tracking settings (changed in Settings).
    @Published var sport: Chameleon.Sport = Chameleon.sports[0]
    @Published var under14 = false
    @Published var yawLimit: Double = 90
    @Published var acceleration: Double = 800
    @Published var manualSpeed: Double = 40

    private var central: CBCentralManager!
    private var peripheral: CBPeripheral?
    private var writeChar: CBCharacteristic?
    private var reassembler = Chameleon.Reassembler()

    private var queue: [(data: Data, gap: TimeInterval, label: String)] = []
    private var pumping = false
    private var primed = false

    private var moveYaw = 0
    private var movePitch = 0
    private var moveTimer: Timer?

    private let frameGap: TimeInterval = 0.05

    override init() {
        super.init()
        central = CBCentralManager(delegate: self, queue: nil)
    }

    var modeID: UInt8 { under14 ? sport.youthMode : sport.adultMode }

    // MARK: - Connection

    func connect() {
        guard central.state == .poweredOn else {
            state = .bluetoothOff
            return
        }
        guard state == .idle else { return }
        // A gimbal that iOS already holds a connection to does not show up in a scan.
        let known = central.retrieveConnectedPeripherals(withServices: [CBUUID(string: Chameleon.serviceUUID)])
        if let existing = known.first {
            peripheral = existing
            deviceName = existing.name ?? "Gimbal"
            state = .connecting
            note("Found \(deviceName), connecting")
            existing.delegate = self
            central.connect(existing, options: nil)
            return
        }
        state = .scanning
        note("Searching for a gimbal named XbotGo-…")
        central.scanForPeripherals(withServices: nil, options: nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) { [weak self] in
            guard let self, self.state == .scanning else { return }
            self.central.stopScan()
            self.state = .idle
            self.note("No gimbal found. Turn it on, close the XbotGo app and try again.")
        }
    }

    func disconnect() {
        stopManualMove()
        if let peripheral { central.cancelPeripheralConnection(peripheral) }
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        if central.state == .poweredOn {
            if state == .bluetoothOff { state = .idle }
        } else {
            state = .bluetoothOff
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let advertised = advertisementData[CBAdvertisementDataLocalNameKey] as? String
        let name = peripheral.name ?? advertised ?? ""
        guard name.lowercased().hasPrefix("xbotgo"), state == .scanning else { return }
        central.stopScan()
        self.peripheral = peripheral
        deviceName = name
        state = .connecting
        note("Found \(name), connecting")
        peripheral.delegate = self
        central.connect(peripheral, options: nil)
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        peripheral.discoverServices([CBUUID(string: Chameleon.serviceUUID)])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        note("Could not connect: \(error?.localizedDescription ?? "unknown error")")
        cleanUp()
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        note("Disconnected")
        cleanUp()
    }

    private func cleanUp() {
        moveTimer?.invalidate()
        moveTimer = nil
        moveYaw = 0
        movePitch = 0
        peripheral = nil
        writeChar = nil
        queue = []
        pumping = false
        primed = false
        isTracking = false
        battery = nil
        reassembler.reset()
        state = central.state == .poweredOn ? .idle : .bluetoothOff
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard let service = peripheral.services?.first(where: { $0.uuid == CBUUID(string: Chameleon.serviceUUID) }) else {
            note("This device does not have the expected gimbal service")
            central.cancelPeripheralConnection(peripheral)
            return
        }
        peripheral.discoverCharacteristics(nil, for: service)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        for characteristic in service.characteristics ?? [] {
            if characteristic.uuid == CBUUID(string: Chameleon.writeUUID) {
                writeChar = characteristic
            }
            if characteristic.uuid == CBUUID(string: Chameleon.notifyUUID) {
                peripheral.setNotifyValue(true, for: characteristic)
            }
        }
        guard writeChar != nil else {
            note("Gimbal write channel not found")
            central.cancelPeripheralConnection(peripheral)
            return
        }
        state = .ready
        note("Connected")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            guard let self, self.state == .ready else { return }
            for frame in Chameleon.handshake() {
                self.send(frame, gap: 0.12, label: "handshake")
            }
            self.send(Chameleon.angleReporting(true), gap: 0.12, label: "angle reporting on")
            self.send(Chameleon.chooseMode(self.modeID), label: "mode \(self.modeID)")
        }
    }

    // MARK: - Sending

    private func send(_ data: Data, gap: TimeInterval? = nil, label: String) {
        queue.append((data: data, gap: gap ?? frameGap, label: label))
        pump()
    }

    /// Sends queued frames one at a time; the gimbal drops frames that arrive back to back.
    private func pump() {
        guard !pumping, !queue.isEmpty else { return }
        guard let peripheral, let writeChar, state == .ready else {
            queue = []
            return
        }
        pumping = true
        let item = queue.removeFirst()
        let type: CBCharacteristicWriteType = writeChar.properties.contains(.writeWithoutResponse) ? .withoutResponse : .withResponse
        peripheral.writeValue(item.data, for: writeChar, type: type)
        if !item.label.hasPrefix("move") {
            note("→ \(item.label)  [\(Chameleon.hex(item.data))]")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + item.gap) { [weak self] in
            self?.pumping = false
            self?.pump()
        }
    }

    // MARK: - Manual pan and tilt

    /// Percentages -100...100. Yaw positive = right, pitch positive = up. Call with 0, 0 to stop.
    func manualMove(yaw: Int, pitch: Int) {
        guard state == .ready, !isTracking else { return }
        let oldYaw = moveYaw
        let oldPitch = movePitch
        moveYaw = yaw
        movePitch = pitch
        if oldYaw != 0 && yaw == 0 { sendStop(.yaw) }
        if oldPitch != 0 && pitch == 0 { sendStop(.pitch) }
        if yaw == 0 && pitch == 0 {
            moveTimer?.invalidate()
            moveTimer = nil
            return
        }
        sendMoveFrames()
        if moveTimer == nil {
            moveTimer = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { [weak self] _ in
                self?.sendMoveFrames()
            }
        }
    }

    func stopManualMove() {
        manualMove(yaw: 0, pitch: 0)
    }

    private func sendMoveFrames() {
        // Skip a repeat if earlier frames are still waiting, so stops are never delayed.
        guard queue.count < 3 else { return }
        if moveYaw != 0 { send(Chameleon.move(.yaw, percent: moveYaw), label: "move yaw") }
        if movePitch != 0 { send(Chameleon.move(.pitch, percent: movePitch), label: "move pitch") }
    }

    private func sendStop(_ axis: Chameleon.Axis) {
        queue.removeAll { $0.label == "move \(axis == .yaw ? "yaw" : "pitch")" }
        send(Chameleon.stop(axis), label: "stop")
        send(Chameleon.stop(axis), label: "stop")
    }

    // MARK: - Tracking (runs on the gimbal itself)

    func startTracking() {
        guard state == .ready, !isTracking else { return }
        stopManualMove()
        if !primed {
            // The first start on a new connection keeps the old centre point;
            // a short start/stop cycle first avoids that.
            send(Chameleon.tracking(true), gap: 1.2, label: "tracking on (priming)")
            send(Chameleon.tracking(false), gap: 3.0, label: "tracking off (priming)")
            primed = true
        }
        send(Chameleon.chooseMode(modeID), gap: 0.4, label: "mode \(modeID)")
        send(Chameleon.trackingParams(acceleration: Int(acceleration), yawLimit: Int(yawLimit)), gap: 0.35, label: "tracking settings")
        send(Chameleon.tracking(true), label: "tracking on")
        isTracking = true
    }

    func stopTracking() {
        guard state == .ready else { return }
        send(Chameleon.tracking(false), label: "tracking off")
        isTracking = false
    }

    // MARK: - Receiving

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard let value = characteristic.value else { return }
        for frame in reassembler.feed(value) where frame.crcOK {
            handle(frame)
        }
    }

    private func handle(_ frame: Chameleon.Frame) {
        let p = frame.payload
        switch frame.opcode {
        case 0x42 where p.count >= 4:
            yaw = Double(Int16(bitPattern: UInt16(p[0]) | (UInt16(p[1]) << 8))) / 100
            pitch = Double(Int16(bitPattern: UInt16(p[2]) | (UInt16(p[3]) << 8))) / 100
        case 0x67 where p.count >= 1:
            battery = Int(p[0])
        case 0x66 where p.count >= 1:
            onExternalPower = p[0] == 1
        case 0x46 where p.count >= 3:
            note("← gimbal confirms: mode \(p[0]), tracking \(p[2] == 1 ? "on" : "off")")
        default:
            break
        }
    }

    private func note(_ text: String) {
        let stamp = Date().formatted(date: .omitted, time: .standard)
        log.append("\(stamp)  \(text)")
        if log.count > 200 { log.removeFirst(log.count - 200) }
    }
}
