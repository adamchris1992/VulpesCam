import CoreBluetooth
import Foundation

/// Bluetooth Low Energy scanner/listener for Tentacle Sync wireless timecode.
@MainActor
final class TentacleSyncService: NSObject, ObservableObject {
    enum ConnectionState: Equatable {
        case idle
        case scanning
        case synced(deviceName: String)
        case bluetoothUnavailable
    }

    @Published private(set) var state: ConnectionState = .idle
    @Published private(set) var syncedTimecode: String?

    private var centralManager: CBCentralManager?
    private var shouldScanWhenPoweredOn = false

    var statusLabel: String {
        switch state {
        case .idle:
            return "BLE IDLE"
        case .scanning:
            return "SCANNING..."
        case .synced(let name):
            return "SYNC: \(name)"
        case .bluetoothUnavailable:
            return "BLE OFF"
        }
    }

    func startScanning() {
        shouldScanWhenPoweredOn = true
        if centralManager == nil {
            centralManager = CBCentralManager(delegate: self, queue: nil)
        } else if centralManager?.state == .poweredOn {
            beginBLEScan()
        }
    }

    func stopScanning() {
        shouldScanWhenPoweredOn = false
        centralManager?.stopScan()
        if case .scanning = state {
            state = .idle
        }
    }

    private func beginBLEScan() {
        state = .scanning
        centralManager?.scanForPeripherals(
            withServices: nil,
            options: [CBCentralManagerScanOptionAllowDuplicatesKey: true]
        )
    }
}

extension TentacleSyncService: CBCentralManagerDelegate {
    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        let currentState = central.state
        Task { @MainActor [weak self] in
            guard let self else { return }
            switch currentState {
            case .poweredOn:
                if self.shouldScanWhenPoweredOn {
                    self.beginBLEScan()
                }
            case .poweredOff, .unauthorized, .unsupported:
                self.state = .bluetoothUnavailable
            default:
                break
            }
        }
    }

    nonisolated func centralManager(
        _ central: CBCentralManager,
        didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any],
        rssi RSSI: NSNumber
    ) {
        let localName = (advertisementData[CBAdvertisementDataLocalNameKey] as? String) ?? peripheral.name ?? ""
        guard localName.localizedCaseInsensitiveContains("tentacle") else { return }

        let mfgData = advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data
        let parsedTC = Self.parseTentacleTimecode(from: mfgData)

        Task { @MainActor [weak self] in
            guard let self else { return }
            self.state = .synced(deviceName: localName.isEmpty ? "Tentacle" : localName)
            if let parsedTC {
                self.syncedTimecode = parsedTC
            }
        }
    }

    private nonisolated static func parseTentacleTimecode(from data: Data?) -> String? {
        guard let data, data.count >= 6 else { return nil }
        let bytes = [UInt8](data)
        let tail = Array(bytes.suffix(4))
        let h = min(Int(tail[0]), 23)
        let m = min(Int(tail[1]), 59)
        let s = min(Int(tail[2]), 59)
        let f = min(Int(tail[3]), 59)
        return String(format: "%02d:%02d:%02d:%02d", h, m, s, f)
    }
}
