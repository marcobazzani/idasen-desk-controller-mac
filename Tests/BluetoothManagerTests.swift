import Cocoa
import CoreBluetooth

// Compile the production manager against the recording CoreBluetooth module.
@MainActor final class DeskPeripheral {
    static var deskControlServiceUUID: CBUUID { CBUUID(string: "99FA0001-338A-1024-8A49-009C0215F78A") }
    let peripheral: CBPeripheral
    var controlCharacteristic: CBCharacteristic?
    var position: Float?
    var speed: Float = 0
    var onPositionChange: (Float) -> Void = { _ in }
    init(peripheral: CBPeripheral) { self.peripheral = peripheral }
}

// Only the movement controller's unrelated collaborators are replaced.
enum Position: Sendable { case sit, stand, custom(height: Float) }
@MainActor final class AutoStand {
    func update() {}
    func unschedule() {}
    func deskPositionChanged() {}
}
@MainActor final class Preferences {
    static let shared = Preferences()
    func forPosition(_ position: Position) -> Float { 100 }
}
extension Data {
    init?(hexString: String) { self.init() }
}
func dbg(_ message: @autoclosure () -> String) {}

@main
struct BluetoothManagerTests {
    @MainActor static func main() {
        let manager = BluetoothManager()
        let central = manager.centralManager!
        var changes: [CBPeripheral?] = []
        manager.onConnectedPeripheralChange = { changes.append($0) }
        let notifications = NSWorkspace.shared.notificationCenter
        func sleep() { notifications.post(name: NSWorkspace.willSleepNotification, object: nil) }
        func wake() { notifications.post(name: NSWorkspace.didWakeNotification, object: nil) }
        func discover(_ peripheral: CBPeripheral, name: String? = nil) {
            manager.centralManager(central, didDiscover: peripheral,
                                   advertisementData: name.map { [CBAdvertisementDataLocalNameKey: $0] } ?? [:],
                                   rssi: -50)
        }
        func waitForWake() { RunLoop.main.run(until: Date().addingTimeInterval(3.2)) }

        manager.reconnect()
        precondition(central.scanCount == 0 && central.connections.isEmpty, "Must wait for poweredOn")
        central.state = .poweredOn
        manager.centralManagerDidUpdateState(central)
        manager.startScanning()
        precondition(central.scanCount == 1, "Repeated starts must not duplicate scans")
        discover(CBPeripheral(name: "Headphones"))
        precondition(central.connections.isEmpty)

        let desk = CBPeripheral(name: nil)
        discover(desk, name: "IDASEN DESK")
        let otherDesk = CBPeripheral()
        discover(otherDesk)
        precondition(central.connections == [desk] && !central.isScanning, "Only one pending connection")
        manager.reconnect()
        precondition(central.connections.count == 1)
        manager.centralManager(central, didFailToConnect: otherDesk, error: nil)
        precondition(changes.isEmpty, "Ignore failures for untracked devices")
        desk.state = .connected
        manager.centralManager(central, didConnect: desk)
        precondition(manager.connectedPeripheral == desk)
        manager.centralManager(central, didDisconnectPeripheral: otherDesk, error: nil)
        precondition(manager.connectedPeripheral == desk, "Unrelated disconnect must not clear desk")

        sleep()
        precondition(central.cancellations == [desk] && !central.isScanning)
        precondition(manager.connectedPeripheral == nil && changes.last! == nil)
        discover(otherDesk)
        manager.centralManager(central, didConnect: desk)
        manager.centralManager(central, didDisconnectPeripheral: desk, error: nil)
        manager.startScanning()
        manager.centralManagerDidUpdateState(central)
        precondition(central.connections.count == 1 && central.scanCount == 1, "No work during sleep")

        let freshDesk = CBPeripheral(id: desk.identifier)
        central.retrievedPeripherals = [freshDesk]
        wake()
        manager.reconnect()
        manager.centralManagerDidUpdateState(central)
        precondition(central.connections.count == 1, "Wake must defer reconnect even if poweredOn arrives")
        waitForWake()
        precondition(central.connections == [desk, freshDesk], "Retrieve fresh peripheral using remembered UUID")
        precondition(central.retrievedIDs == [desk.identifier])

        // A sleep while connecting must cancel that attempt, too.
        sleep()
        precondition(central.cancellations == [desk, freshDesk])
        wake()
        sleep()
        waitForWake()
        precondition(central.connections.count == 2, "Sleep must cancel queued wake work")

        // Delay expires while Bluetooth is off; poweredOn must finish recovery later.
        central.state = .poweredOff
        manager.centralManagerDidUpdateState(central)
        wake()
        waitForWake()
        precondition(central.connections.count == 2)
        central.state = .poweredOn
        manager.centralManagerDidUpdateState(central)
        precondition(central.connections.count == 3)
        freshDesk.state = .connected
        manager.centralManager(central, didConnect: freshDesk)
        precondition(manager.connectedPeripheral == freshDesk)

        central.state = .resetting
        manager.centralManagerDidUpdateState(central)
        precondition(manager.connectedPeripheral == nil)
        let resetDesk = CBPeripheral(id: desk.identifier)
        central.retrievedPeripherals = [resetDesk]
        central.state = .poweredOn
        manager.centralManagerDidUpdateState(central)
        precondition(central.connections.last == resetDesk, "Reset must discard stale peripheral references")
        manager.centralManager(central, didFailToConnect: resetDesk, error: nil)
        manager.startScanning()
        precondition(central.connections.count == 5, "Popover retry must actually retry")

        let adoptingManager = BluetoothManager()
        let adoptingCentral = adoptingManager.centralManager!
        let adoptedDesk = CBPeripheral()
        adoptingCentral.alreadyConnected = [adoptedDesk]
        adoptingCentral.state = .poweredOn
        adoptingManager.centralManagerDidUpdateState(adoptingCentral)
        precondition(adoptingCentral.connections == [adoptedDesk] && adoptingCentral.scanCount == 0)

        // An unpaired desk must also stop scanning on sleep.
        let scanningManager = BluetoothManager()
        let scanningCentral = scanningManager.centralManager!
        scanningCentral.state = .poweredOn
        scanningManager.centralManagerDidUpdateState(scanningCentral)
        precondition(scanningCentral.isScanning)
        sleep()
        precondition(!scanningCentral.isScanning && scanningCentral.cancellations.isEmpty)

        let movingPeripheral = CBPeripheral()
        movingPeripheral.state = .connected
        let movingDesk = DeskPeripheral(peripheral: movingPeripheral)
        movingDesk.controlCharacteristic = CBCharacteristic()
        let controller = DeskController(desk: movingDesk)
        controller.startHoldingUp()
        precondition(movingPeripheral.writeCount == 1)
        controller.movingToPosition = .custom(height: 100)
        movingDesk.controlCharacteristic = nil
        controller.stopMoving()
        precondition(controller.currentMovingDirection == .none && controller.movingToPosition == nil)
        movingDesk.controlCharacteristic = CBCharacteristic()
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        precondition(movingPeripheral.writeCount == 1, "Missing characteristic must not leave the hold timer running")
        movingPeripheral.state = .disconnected
        controller.stopMoving()
        precondition(movingPeripheral.writeCount == 1, "No stop packet to a disconnected desk")
        movingPeripheral.state = .connected
        controller.stopMoving()
        precondition(movingPeripheral.writeCount == 2, "Connected desk must still receive stop")

        print("Bluetooth lifecycle checks passed (sleep, wake, cancellation, reset, single connection, retry, adoption)")
    }
}
