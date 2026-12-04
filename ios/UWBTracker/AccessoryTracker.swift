import Combine
import CoreBluetooth
import Foundation
import NearbyInteraction

final class AccessoryTracker: NSObject, ObservableObject {
    struct Accessory: Identifiable {
        let id: UUID
        let name: String
    }

    struct Reading {
        let distance: Float
        let direction: SIMD3<Float>?
    }

    @Published private(set) var accessories: [Accessory] = []
    @Published private(set) var status = "Ready to scan"
    @Published private(set) var scanning = false
    @Published private(set) var active = false
    @Published private(set) var reading: Reading?
    @Published private(set) var history: [Float] = []

    private static let service = CBUUID(string: "2E938FD0-6A61-11ED-A1EB-0242AC120002")
    private static let rx = CBUUID(string: "2E93998A-6A61-11ED-A1EB-0242AC120002")
    private static let tx = CBUUID(string: "2E939AF2-6A61-11ED-A1EB-0242AC120002")

    private enum Message: UInt8 {
        case configuration = 0x01
        case started = 0x02
        case stopped = 0x03
        case initialize = 0x0A
        case configureAndStart = 0x0B
        case stop = 0x0C
    }

    private var central: CBCentralManager?
    private var scanRequested = false
    private var discovered: [UUID: CBPeripheral] = [:]
    private var peripheral: CBPeripheral?
    private var writeCharacteristic: CBCharacteristic?
    private var session: NISession?
    private var configuration: NINearbyAccessoryConfiguration?
    private var timeout: DispatchWorkItem?
    private var stopping = false

    func scan() {
        guard !active, !scanning else { return }
        guard NISession.deviceCapabilities.supportsPreciseDistanceMeasurement else {
            status = "Nearby Interaction ranging requires a compatible iPhone."
            return
        }
        accessories.removeAll()
        discovered.removeAll()
        scanRequested = true
        status = "Checking Bluetooth"
        if let central {
            centralManagerDidUpdateState(central)
        } else {
            central = CBCentralManager(delegate: self, queue: .main)
        }
    }

    func connect(to accessory: Accessory) {
        guard !active, let central, central.state == .poweredOn,
              let candidate = discovered[accessory.id] else { return }
        central.stopScan()
        scanning = false
        scanRequested = false
        active = true
        status = "Connecting to \(accessory.name)"
        peripheral = candidate
        candidate.delegate = self
        armTimeout("Accessory connection timed out.")
        central.connect(candidate)
    }

    func stop() {
        guard !stopping else { return }
        if let peripheral, peripheral.state == .connected, writeCharacteristic != nil {
            stopping = true
            status = "Stopping"
            clearMeasurements()
            invalidateSession()
            armTimeout("Stopped", seconds: 2)
            send(.stop)
        } else {
            finish("Stopped")
        }
    }

    private func clearMeasurements() {
        reading = nil
        history.removeAll()
    }

    private func invalidateSession() {
        session?.delegate = nil
        session?.invalidate()
        session = nil
        configuration = nil
    }

    private func finish(_ message: String) {
        timeout?.cancel()
        timeout = nil
        scanRequested = false
        central?.stopScan()
        invalidateSession()
        if let peripheral {
            peripheral.delegate = nil
            central?.cancelPeripheralConnection(peripheral)
        }
        peripheral = nil
        writeCharacteristic = nil
        stopping = false
        active = false
        scanning = false
        accessories.removeAll()
        discovered.removeAll()
        clearMeasurements()
        status = message
    }

    private func armTimeout(_ message: String, seconds: TimeInterval = 20) {
        timeout?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.finish(message) }
        timeout = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    private func send(_ message: Message, payload: Data = Data()) {
        guard let peripheral, let writeCharacteristic else {
            finish("Accessory write characteristic is unavailable.")
            return
        }
        var packet = Data([message.rawValue])
        packet.append(payload)
        guard packet.count <= peripheral.maximumWriteValueLength(for: .withResponse) else {
            finish("The accessory Bluetooth connection cannot carry the configuration packet.")
            return
        }
        peripheral.writeValue(packet, for: writeCharacteristic, type: .withResponse)
    }
}

extension AccessoryTracker: CBCentralManagerDelegate, CBPeripheralDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        if central.state == .poweredOn {
            guard scanRequested else { return }
            scanRequested = false
            scanning = true
            status = "Scanning for Qorvo accessories"
            central.scanForPeripherals(withServices: [Self.service])
            armTimeout("No accessory selected. Scan again with the Qorvo board powered on.", seconds: 45)
        } else if central.state != .unknown && central.state != .resetting {
            switch central.state {
            case .poweredOff: finish("Turn on Bluetooth, then scan again.")
            case .unauthorized: finish("Allow Bluetooth access in Settings, then scan again.")
            default: finish("Bluetooth is unavailable.")
            }
        } else if active || scanning {
            finish("Bluetooth reset. Scan again to reconnect.")
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard scanning, discovered[peripheral.identifier] == nil else { return }
        discovered[peripheral.identifier] = peripheral
        let name = advertisementData[CBAdvertisementDataLocalNameKey] as? String
            ?? peripheral.name ?? "Qorvo accessory"
        accessories.append(Accessory(id: peripheral.identifier, name: name))
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard peripheral === self.peripheral else { return }
        status = "Discovering accessory services"
        peripheral.discoverServices([Self.service])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        guard peripheral === self.peripheral else { return }
        finish(error?.localizedDescription ?? "Could not connect to the accessory.")
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        guard peripheral === self.peripheral else { return }
        finish(stopping ? "Stopped" : "Accessory disconnected. Scan again to reconnect.")
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard peripheral === self.peripheral else { return }
        guard error == nil, let service = peripheral.services?.first(where: { $0.uuid == Self.service }) else {
            finish(error?.localizedDescription ?? "Qorvo Nearby Interaction service was not found.")
            return
        }
        peripheral.discoverCharacteristics([Self.rx, Self.tx], for: service)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard peripheral === self.peripheral else { return }
        guard error == nil,
              let rx = service.characteristics?.first(where: { $0.uuid == Self.rx }),
              let tx = service.characteristics?.first(where: { $0.uuid == Self.tx }),
              rx.properties.contains(.write),
              tx.properties.contains(.notify) || tx.properties.contains(.indicate) else {
            finish(error?.localizedDescription ?? "The accessory does not expose the required Bluetooth characteristics.")
            return
        }
        writeCharacteristic = rx
        peripheral.setNotifyValue(true, for: tx)
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic,
                    error: Error?) {
        guard peripheral === self.peripheral, characteristic.uuid == Self.tx, !stopping else { return }
        guard error == nil, characteristic.isNotifying else {
            finish(error?.localizedDescription ?? "Could not subscribe to accessory messages.")
            return
        }
        status = "Waiting for accessory configuration"
        armTimeout("Accessory configuration timed out.")
        send(.initialize)
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral === self.peripheral, characteristic.uuid == Self.rx, let error else { return }
        finish(stopping ? "Stopped" : "Accessory write failed: \(error.localizedDescription)")
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral === self.peripheral, characteristic.uuid == Self.tx else { return }
        if let error {
            finish(stopping ? "Stopped" : error.localizedDescription)
            return
        }
        guard let packet = characteristic.value, let id = packet.first,
              let message = Message(rawValue: id) else { return }
        if message == .stopped {
            finish(stopping ? "Stopped" : "Accessory stopped ranging. Scan again to reconnect.")
            return
        }
        guard !stopping else { return }
        switch message {
        case .configuration:
            guard session == nil else { return }
            do {
                let configuration = try NINearbyAccessoryConfiguration(data: Data(packet.dropFirst()))
                let session = NISession()
                session.delegateQueue = .main
                session.delegate = self
                self.configuration = configuration
                self.session = session
                status = "Starting Nearby Interaction"
                armTimeout("Nearby Interaction setup timed out.")
                session.run(configuration)
            } catch {
                finish("Invalid accessory configuration: \(error.localizedDescription)")
            }
        case .started:
            if reading == nil { status = "Waiting for the first UWB reading" }
        default:
            break
        }
    }
}

extension AccessoryTracker: NISessionDelegate {
    func session(_ session: NISession, didGenerateShareableConfigurationData data: Data, for object: NINearbyObject) {
        guard session === self.session, object.discoveryToken == configuration?.accessoryDiscoveryToken else { return }
        armTimeout("No UWB readings received. Check the accessory firmware and distance.")
        send(.configureAndStart, payload: data)
    }

    func session(_ session: NISession, didUpdate nearbyObjects: [NINearbyObject]) {
        guard session === self.session,
              let object = nearbyObjects.first(where: { $0.discoveryToken == configuration?.accessoryDiscoveryToken }) else { return }
        guard let distance = object.distance, distance.isFinite, distance >= 0 else {
            reading = nil
            status = "Waiting for a UWB reading"
            return
        }
        reading = Reading(distance: distance, direction: object.direction)
        history.append(distance)
        if history.count > 60 { history.removeFirst() }
        if status != "Ranging" { status = "Ranging" }
        armTimeout("UWB readings stopped. Scan again to reconnect.", seconds: 10)
    }

    func session(_ session: NISession, didRemove nearbyObjects: [NINearbyObject], reason: NINearbyObject.RemovalReason) {
        guard session === self.session,
              nearbyObjects.contains(where: { $0.discoveryToken == configuration?.accessoryDiscoveryToken }) else { return }
        finish("UWB accessory lost. Scan again to reconnect.")
    }

    func sessionWasSuspended(_ session: NISession) {
        guard session === self.session else { return }
        finish("Ranging was suspended. Scan again to reconnect.")
    }

    func session(_ session: NISession, didInvalidateWith error: Error) {
        guard session === self.session else { return }
        finish("Nearby Interaction ended: \(error.localizedDescription)")
    }
}
