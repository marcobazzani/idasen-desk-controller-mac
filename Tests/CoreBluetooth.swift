// Test-only CoreBluetooth module: records radio requests without touching hardware.
import Foundation

public enum CBManagerState: Int { case unknown, resetting, unsupported, unauthorized, poweredOff, poweredOn }
public enum CBPeripheralState { case disconnected, connecting, connected, disconnecting }
public let CBAdvertisementDataLocalNameKey = "LocalName"

public final class CBUUID: NSObject {
    public let uuidString: String
    public init(string: String) { uuidString = string; super.init() }
}

public final class CBCharacteristic: NSObject {
    public var uuid: CBUUID { CBUUID(string: "test-characteristic") }
}
public enum CBCharacteristicWriteType { case withResponse }

public final class CBPeripheral: NSObject {
    public private(set) var writeCount = 0
    public func writeValue(_ data: Data, for characteristic: CBCharacteristic, type: CBCharacteristicWriteType) {
        precondition(state == .connected)
        writeCount += 1
    }
    public let identifier: UUID
    public var name: String?
    public var state: CBPeripheralState = .disconnected
    public init(id: UUID = UUID(), name: String? = "Desk") {
        identifier = id
        self.name = name
        super.init()
    }
}

public protocol CBCentralManagerDelegate: AnyObject {
    func centralManagerDidUpdateState(_ central: CBCentralManager)
    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber)
    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral)
    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?)
    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?)
}

public final class CBCentralManager: NSObject {
    public var state: CBManagerState = .unknown
    public private(set) var isScanning = false
    public private(set) var scanCount = 0
    public private(set) var connections: [CBPeripheral] = []
    public private(set) var cancellations: [CBPeripheral] = []
    public var retrievedPeripherals: [CBPeripheral] = []
    public var alreadyConnected: [CBPeripheral] = []
    public private(set) var retrievedIDs: [UUID] = []

    public init(delegate: CBCentralManagerDelegate?, queue: DispatchQueue?) { super.init() }
    public func scanForPeripherals(withServices: [CBUUID]?, options: [String: Any]?) {
        precondition(state == .poweredOn)
        isScanning = true
        scanCount += 1
    }
    public func stopScan() { isScanning = false }
    public func connect(_ peripheral: CBPeripheral, options: [String: Any]?) {
        precondition(state == .poweredOn)
        connections.append(peripheral)
        peripheral.state = .connecting
    }
    public func cancelPeripheralConnection(_ peripheral: CBPeripheral) {
        precondition(state == .poweredOn)
        cancellations.append(peripheral)
        peripheral.state = .disconnecting
    }
    public func retrievePeripherals(withIdentifiers identifiers: [UUID]) -> [CBPeripheral] {
        retrievedIDs = identifiers
        return retrievedPeripherals.filter { identifiers.contains($0.identifier) }
    }
    public func retrieveConnectedPeripherals(withServices: [CBUUID]) -> [CBPeripheral] { alreadyConnected }
}
