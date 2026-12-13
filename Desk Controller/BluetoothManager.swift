//
//  BluetoothManager.swift
//  Desk Controller
//
//  Created by David Williames on 11/1/21.
//

import Cocoa
@preconcurrency import CoreBluetooth

@MainActor
class BluetoothManager: NSObject {

    static let shared = BluetoothManager()

    private(set) var centralManager: CBCentralManager?
    var onCentralManagerStateChange: (CBCentralManager?) -> Void = { _ in }
    var onConnectedPeripheralChange: (CBPeripheral?) -> Void = { _ in }

    private var pendingPeripheral: CBPeripheral?
    private(set) var connectedPeripheral: CBPeripheral?
    private var knownPeripheralID: UUID?
    private var isSleeping = false
    private var wakeTimer: Timer?

    override init() {
        super.init()
        let notifications = NSWorkspace.shared.notificationCenter
        notifications.addObserver(self, selector: #selector(systemWillSleep),
                                  name: NSWorkspace.willSleepNotification, object: nil)
        notifications.addObserver(self, selector: #selector(systemDidWake),
                                  name: NSWorkspace.didWakeNotification, object: nil)
        startScanning()
    }

    func startScanning() {
        if centralManager == nil {
            centralManager = CBCentralManager(delegate: self, queue: nil)
        } else {
            reconnect()
        }
    }

    func reconnect() {
        guard !isSleeping, wakeTimer == nil,
              let central = centralManager, central.state == .poweredOn,
              pendingPeripheral == nil, connectedPeripheral == nil else { return }

        if let id = knownPeripheralID,
           let peripheral = central.retrievePeripherals(withIdentifiers: [id]).first {
            connect(peripheral, using: central)
            return
        }

        let alreadyConnected = central.retrieveConnectedPeripherals(
            withServices: [DeskPeripheral.deskControlServiceUUID]
        )
        if let desk = alreadyConnected.first {
            connect(desk, using: central)
        } else if !central.isScanning {
            dbg("Bluetooth: starting desk scan")
            central.scanForPeripherals(withServices: nil, options: nil)
        }
    }

    private func connect(_ peripheral: CBPeripheral, using central: CBCentralManager) {
        central.stopScan()
        pendingPeripheral = peripheral
        knownPeripheralID = peripheral.identifier
        dbg("Bluetooth: connecting to desk")
        central.connect(peripheral, options: nil)
    }

    private func clearConnection() {
        connectedPeripheral = nil
        pendingPeripheral = nil
        onConnectedPeripheralChange(nil)
    }

    @objc private func systemWillSleep() {
        isSleeping = true
        wakeTimer?.invalidate()
        wakeTimer = nil
        dbg("Bluetooth: suspending for sleep")
        let peripheral = connectedPeripheral ?? pendingPeripheral
        // Stop movement via the connection callback before cancelling the link.
        clearConnection()
        if let central = centralManager, central.state == .poweredOn {
            central.stopScan()
            if let peripheral {
                central.cancelPeripheralConnection(peripheral)
            }
        }
    }

    @objc private func systemDidWake() {
        isSleeping = false
        wakeTimer?.invalidate()
        // shortcut: fixed 3s wake grace; use a readiness signal if Core Bluetooth exposes one.
        let timer = Timer(timeInterval: 3, repeats: false) { @Sendable [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.wakeTimer = nil
                dbg("Bluetooth: resuming after wake")
                self.reconnect()
            }
        }
        wakeTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }
}

extension BluetoothManager: CBCentralManagerDelegate {

    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        MainActor.assumeIsolated {
            guard central === centralManager else { return }
            dbg("Bluetooth: state = \(central.state.rawValue)")
            if central.state != .poweredOn {
                // Core Bluetooth invalidates peripheral objects when its controller resets.
                clearConnection()
            }
            onCentralManagerStateChange(central)
            reconnect()
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String : Any], rssi RSSI: NSNumber) {
        let localName = advertisementData[CBAdvertisementDataLocalNameKey] as? String
        MainActor.assumeIsolated {
            guard central === centralManager, central.state == .poweredOn,
                  !isSleeping, wakeTimer == nil, central.isScanning,
                  pendingPeripheral == nil, connectedPeripheral == nil else { return }

            let looksLikeDesk = (peripheral.name?.lowercased().contains("desk") ?? false)
                || (localName?.lowercased().contains("desk") ?? false)
            guard looksLikeDesk else { return }
            connect(peripheral, using: central)
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        MainActor.assumeIsolated {
            guard central === centralManager, central.state == .poweredOn,
                  !isSleeping, wakeTimer == nil, peripheral == pendingPeripheral else { return }
            connectedPeripheral = peripheral
            pendingPeripheral = nil
            dbg("Bluetooth: desk connected")
            onConnectedPeripheralChange(peripheral)
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        MainActor.assumeIsolated {
            guard central === centralManager,
                  peripheral == connectedPeripheral || peripheral == pendingPeripheral else { return }
            dbg("Bluetooth: desk disconnected (\(String(describing: error)))")
            clearConnection()
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        MainActor.assumeIsolated {
            guard central === centralManager, peripheral == pendingPeripheral else { return }
            dbg("Bluetooth: connection failed (\(String(describing: error)))")
            clearConnection()
        }
    }
}
