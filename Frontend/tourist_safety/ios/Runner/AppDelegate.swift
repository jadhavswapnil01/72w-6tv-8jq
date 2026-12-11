import Flutter
import UIKit
import CoreBluetooth
import CoreLocation
import GoogleMaps // <--- ADDED THIS IMPORT

@main
@objc class AppDelegate: FlutterAppDelegate {
    // MARK: - Properties
    private let bleChannel = "com.example.tourist_safety/ble"
    private let emergencyServiceUUID = CBUUID(string: "19B10000-E8F2-537E-4F6C-D104768A1214")
    private let manufacturerId: UInt16 = 0xFFFF
    
    private var peripheralManager: CBPeripheralManager?
    private var centralManager: CBCentralManager?
    private var flutterChannel: FlutterMethodChannel?
    
    private var isAdvertising = false
    private var isScanning = false
    private var processedMessageIds = Set<String>()
    private var messageCleanupTimer: Timer?
    
    private var advertisingData: Data?
    
    // Message types - EXACTLY matching Android
    private let MSG_TYPE_SOS: UInt8 = 0x01
    private let MSG_TYPE_GROUP_SOS: UInt8 = 0x02
    private let MSG_TYPE_SOS_RESOLVED: UInt8 = 0x03
    
    private let MAX_BLE_PAYLOAD = 20
    private let MESSAGE_CLEANUP_INTERVAL: TimeInterval = 300.0 // 5 minutes
    
    // MARK: - Lifecycle
    override func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
    ) -> Bool {
        
        // <--- CRITICAL FIX START: Initialize Google Maps SDK --->
        GMSServices.provideAPIKey("REPLACE_WITH_KEY")
        // <--- CRITICAL FIX END --->

        GeneratedPluginRegistrant.register(with: self)
        
        guard let controller = window?.rootViewController as? FlutterViewController else {
            return super.application(application, didFinishLaunchingWithOptions: launchOptions)
        }
        
        setupMethodChannel(controller: controller)
        initializeBluetooth()
        startMessageCleanup()
        
        return super.application(application, didFinishLaunchingWithOptions: launchOptions)
    }
    
    private func setupMethodChannel(controller: FlutterViewController) {
        flutterChannel = FlutterMethodChannel(
            name: bleChannel,
            binaryMessenger: controller.binaryMessenger
        )
        
        flutterChannel?.setMethodCallHandler { [weak self] (call, result) in
            guard let self = self else { return }
            
            // FIX: Cast arguments to a Dictionary first
            let args = call.arguments as? [String: Any]
            
            switch call.method {
            case "checkBlePermissions":
                result(self.checkBlePermissions())
            case "requestBlePermissions":
                self.requestBlePermissions()
                result(nil)
            case "enableBluetooth":
                self.enableBluetooth()
                result(nil)
            case "startEmergencyBroadcast":
                // FIX: Access values from the 'args' dictionary
                let messageType = args?["messageType"] as? String ?? "SOS"
                let userId = args?["userId"] as? String ?? ""
                let groupId = args?["groupId"] as? String
                let latitude = args?["latitude"] as? Double ?? 0.0
                let longitude = args?["longitude"] as? Double ?? 0.0
                let timestamp = args?["timestamp"] as? Int64 ?? Int64(Date().timeIntervalSince1970 * 1000)
                
                let success = self.startEmergencyBroadcast(
                    messageType: messageType,
                    userId: userId,
                    groupId: groupId,
                    latitude: latitude,
                    longitude: longitude,
                    timestamp: timestamp
                )
                result(success)
            case "stopEmergencyBroadcast":
                self.stopEmergencyBroadcast()
                result(true)
            case "startEmergencyScanning":
                let success = self.startEmergencyScanning()
                result(success)
            case "stopEmergencyScanning":
                self.stopEmergencyScanning()
                result(true)
            case "isBleSupported":
                result(true) // iOS devices with BLE always support it
            case "isBluetoothEnabled":
                result(self.isBluetoothEnabled())
            default:
                result(FlutterMethodNotImplemented)
            }
        }
    }

    
    private func initializeBluetooth() {
        let queue = DispatchQueue(label: "com.tourist_safety.ble", qos: .userInitiated)
        centralManager = CBCentralManager(delegate: self, queue: queue)
        peripheralManager = CBPeripheralManager(delegate: self, queue: queue)
    }
    
    private func startMessageCleanup() {
        messageCleanupTimer = Timer.scheduledTimer(withTimeInterval: MESSAGE_CLEANUP_INTERVAL, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            let cutoffTime = Date().timeIntervalSince1970 * 1000 - 3600000 // 1 hour
            self.processedMessageIds = self.processedMessageIds.filter { messageId in
                let parts = messageId.split(separator: "_")
                guard let timestampStr = parts.last, let timestamp = Int64(timestampStr) else { return false }
                return timestamp >= Int64(cutoffTime)
            }
        }
    }
    
    // MARK: - Permissions
    private func checkBlePermissions() -> Bool {
        if #available(iOS 13.1, *) {
            // FIX: Removed .allowedWhenInUse (it does not exist in CBManagerAuthorization)
            return CBCentralManager.authorization == .allowedAlways
        } else {
            return CBPeripheralManager.authorizationStatus() == .authorized
        }
    }
    
    private func requestBlePermissions() {
        // iOS requests Bluetooth permissions automatically when you initialize CBCentralManager/CBPeripheralManager
        // We just need to ensure they're initialized
        if centralManager == nil {
            initializeBluetooth()
        }
    }
    
    private func enableBluetooth() {
        // On iOS, we can't programmatically enable Bluetooth
        // We can only check if it's enabled and notify the user
        if !isBluetoothEnabled() {
            sendToFlutter(method: "onBluetoothEnableResult", arguments: [
                "success": false,
                "error": "Please enable Bluetooth in Settings"
            ])
        } else {
            sendToFlutter(method: "onBluetoothEnableResult", arguments: ["success": true])
        }
    }
    
    private func isBluetoothEnabled() -> Bool {
        return centralManager?.state == .poweredOn
    }
    
    // MARK: - Broadcasting - EXACTLY matching Android implementation
    private func startEmergencyBroadcast(
        messageType: String,
        userId: String,
        groupId: String?,
        latitude: Double,
        longitude: Double,
        timestamp: Int64
    ) -> Bool {
        guard checkBlePermissions() else {
            print("BLE permissions not granted")
            sendToFlutter(method: "onBroadcastError", arguments: ["error": "permissions_required"])
            return false
        }
        
        guard isBluetoothEnabled() else {
            print("Bluetooth not enabled")
            sendToFlutter(method: "onBroadcastError", arguments: ["error": "bluetooth_disabled"])
            return false
        }
        
        if isAdvertising {
            print("Already advertising, stopping previous broadcast")
            stopEmergencyBroadcast()
            Thread.sleep(forTimeInterval: 0.2)
        }
        
        guard let serviceData = createServiceData(
            messageType: messageType,
            userId: userId,
            latitude: latitude,
            longitude: longitude,
            timestamp: timestamp
        ) else {
            sendToFlutter(method: "onBroadcastStarted", arguments: [
                "success": false,
                "errorMsg": "Payload creation failed"
            ])
            return false
        }
        
        advertisingData = serviceData
        
        // iOS uses manufacturer data in advertising
        let advertisementData: [String: Any] = [
            CBAdvertisementDataLocalNameKey: "EmergencySOS",
            CBAdvertisementDataServiceUUIDsKey: [emergencyServiceUUID],
            CBAdvertisementDataManufacturerDataKey: serviceData
        ]
        
        peripheralManager?.startAdvertising(advertisementData)
        
        return true
    }
    
    private func stopEmergencyBroadcast() {
        guard isAdvertising else { return }
        peripheralManager?.stopAdvertising()
        isAdvertising = false
        advertisingData = nil
        sendToFlutter(method: "onBroadcastStopped", arguments: ["success": true])
    }
    
    // MARK: - Payload Creation - EXACTLY matching Android byte structure
    private func createServiceData(
        messageType: String,
        userId: String,
        latitude: Double,
        longitude: Double,
        timestamp: Int64
    ) -> Data? {
        var buffer = Data(count: MAX_BLE_PAYLOAD)
        
        // Byte 0: Message type - EXACTLY matching Android
        let msgTypeByte: UInt8
        switch messageType {
        case "GROUP_SOS":
            msgTypeByte = MSG_TYPE_GROUP_SOS
        case "SOS_RESOLVED":
            msgTypeByte = MSG_TYPE_SOS_RESOLVED
        default:
            msgTypeByte = MSG_TYPE_SOS
        }
        buffer[0] = msgTypeByte
        
        // Bytes 1-6: BLE Hash (last 6 chars of userId, uppercase) - EXACTLY matching Android
        let bleHash = String(userId.suffix(6)).uppercased().padding(toLength: 6, withPad: "0", startingAt: 0)
        guard let hashData = bleHash.data(using: .utf8), hashData.count == 6 else {
            print("Failed to create hash data")
            return nil
        }
        buffer.replaceSubrange(1..<7, with: hashData)
        
        print("Broadcasting with BLE hash: \(bleHash) (from userId: \(userId))")
        
        // Bytes 7-10: Latitude (scaled by 1,000,000) - EXACTLY matching Android
        let latInt = Int32(latitude * 1_000_000)
        buffer[7] = UInt8((latInt >> 24) & 0xFF)
        buffer[8] = UInt8((latInt >> 16) & 0xFF)
        buffer[9] = UInt8((latInt >> 8) & 0xFF)
        buffer[10] = UInt8(latInt & 0xFF)
        
        // Bytes 11-14: Longitude (scaled by 1,000,000) - EXACTLY matching Android
        let lonInt = Int32(longitude * 1_000_000)
        buffer[11] = UInt8((lonInt >> 24) & 0xFF)
        buffer[12] = UInt8((lonInt >> 16) & 0xFF)
        buffer[13] = UInt8((lonInt >> 8) & 0xFF)
        buffer[14] = UInt8(lonInt & 0xFF)
        
        // Bytes 15-18: Timestamp (seconds) - EXACTLY matching Android
        let timestampInt = Int32(timestamp / 1000)
        buffer[15] = UInt8((timestampInt >> 24) & 0xFF)
        buffer[16] = UInt8((timestampInt >> 16) & 0xFF)
        buffer[17] = UInt8((timestampInt >> 8) & 0xFF)
        buffer[18] = UInt8(timestampInt & 0xFF)
        
        // Byte 19: Checksum - EXACTLY matching Android
        var checksum: UInt8 = 0
        for i in 0..<19 {
            checksum = checksum &+ buffer[i]
        }
        buffer[19] = checksum
        
        print("BLE Broadcast Payload (hex): \(buffer.hexString)")
        debugDecodePayload(buffer)
        
        return buffer
    }
    
    // MARK: - Scanning - EXACTLY matching Android implementation
    private func startEmergencyScanning() -> Bool {
        guard checkBlePermissions() else {
            print("BLE permissions not granted")
            sendToFlutter(method: "onScanError", arguments: ["error": "permissions_required"])
            return false
        }
        
        guard isBluetoothEnabled() else {
            print("Bluetooth not enabled")
            sendToFlutter(method: "onScanError", arguments: ["error": "bluetooth_disabled"])
            return false
        }
        
        if isScanning {
            print("Already scanning")
            return true
        }
        
        let options: [String: Any] = [
            CBCentralManagerScanOptionAllowDuplicatesKey: true
        ]
        
        centralManager?.scanForPeripherals(
            withServices: [emergencyServiceUUID],
            options: options
        )
        
        isScanning = true
        sendToFlutter(method: "onScanStarted", arguments: ["success": true])
        return true
    }
    
    private func stopEmergencyScanning() {
        guard isScanning else { return }
        centralManager?.stopScan()
        isScanning = false
        sendToFlutter(method: "onScanStopped", arguments: ["success": true])
    }
    
    // MARK: - Message Handling - EXACTLY matching Android decoding logic
    private func handleEmergencyMessage(advertisementData: [String: Any], rssi: NSNumber) {
        // Extract manufacturer data
        guard let manufacturerData = advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data else {
            return
        }
        
        // iOS manufacturer data includes 2-byte company identifier at the start
        // We need to skip it if present, or check if our data starts at index 0
        var serviceData: Data
        if manufacturerData.count >= MAX_BLE_PAYLOAD + 2 {
            // Skip first 2 bytes (manufacturer ID)
            serviceData = manufacturerData.subdata(in: 2..<(MAX_BLE_PAYLOAD + 2))
        } else if manufacturerData.count >= MAX_BLE_PAYLOAD {
            serviceData = manufacturerData.subdata(in: 0..<MAX_BLE_PAYLOAD)
        } else {
            print("Invalid service data size: \(manufacturerData.count)")
            return
        }
        
        // Verify checksum - EXACTLY matching Android
        var checksum: UInt8 = 0
        for i in 0..<19 {
            checksum = checksum &+ serviceData[i]
        }
        
        if checksum != serviceData[19] {
            print("Checksum mismatch - ignoring message")
            return
        }
        
        // Decode message type - EXACTLY matching Android
        let messageTypeByte = serviceData[0]
        let messageType: String
        switch messageTypeByte {
        case MSG_TYPE_SOS:
            messageType = "SOS"
        case MSG_TYPE_GROUP_SOS:
            messageType = "GROUP_SOS"
        case MSG_TYPE_SOS_RESOLVED:
            messageType = "SOS_RESOLVED"
        default:
            messageType = "SOS"
        }
        
        // Extract BLE hash - EXACTLY matching Android
        let userIdData = serviceData.subdata(in: 1..<7)
        guard let userId = String(data: userIdData, encoding: .utf8)?.trimmingCharacters(in: .whitespaces).uppercased() else {
            print("Failed to decode userId")
            return
        }
        
        // Decode latitude - EXACTLY matching Android
        let latInt = Int32(serviceData[7]) << 24 |
                     Int32(serviceData[8]) << 16 |
                     Int32(serviceData[9]) << 8 |
                     Int32(serviceData[10])
        let latitude = Double(latInt) / 1_000_000.0
        
        // Decode longitude - EXACTLY matching Android
        let lonInt = Int32(serviceData[11]) << 24 |
                     Int32(serviceData[12]) << 16 |
                     Int32(serviceData[13]) << 8 |
                     Int32(serviceData[14])
        let longitude = Double(lonInt) / 1_000_000.0
        
        // Decode timestamp - EXACTLY matching Android
        let timestampInt = Int32(serviceData[15]) << 24 |
                           Int32(serviceData[16]) << 16 |
                           Int32(serviceData[17]) << 8 |
                           Int32(serviceData[18])
        let timestamp = Int64(timestampInt) * 1000
        
        let messageId = "\(userId)_\(timestamp)"
        
        // Check for duplicates - EXACTLY matching Android
        if processedMessageIds.contains(messageId) {
            return
        }
        
        // Check message age - EXACTLY matching Android (30 minutes)
        let currentTime = Int64(Date().timeIntervalSince1970 * 1000)
        let messageAge = currentTime - timestamp
        if messageAge > 1800000 { // 30 minutes
            print("Ignoring old message: \(messageId)")
            return
        }
        
        processedMessageIds.insert(messageId)
        
        print("Received emergency: \(messageType) from hash \(userId) at \(latitude),\(longitude)")
        
        // Send to Flutter - EXACTLY matching Android
        sendToFlutter(method: "onEmergencyMessageReceived", arguments: [
            "messageType": messageType,
            "userId": userId,
            "groupId": NSNull(),
            "latitude": latitude,
            "longitude": longitude,
            "timestamp": timestamp,
            "rssi": rssi.intValue,
            "deviceAddress": "iOS-Device"
        ])
    }
    
    // MARK: - Utilities
    private func sendToFlutter(method: String, arguments: [String: Any]) {
        DispatchQueue.main.async { [weak self] in
            self?.flutterChannel?.invokeMethod(method, arguments: arguments)
        }
    }
    
    private func debugDecodePayload(_ payload: Data) {
        guard payload.count >= 20 else {
            print("Payload too short: \(payload.count)")
            return
        }
        
        let msgTypeByte = payload[0]
        let msgType: String
        switch msgTypeByte {
        case MSG_TYPE_SOS:
            msgType = "SOS"
        case MSG_TYPE_GROUP_SOS:
            msgType = "GROUP_SOS"
        case MSG_TYPE_SOS_RESOLVED:
            msgType = "SOS_RESOLVED"
        default:
            msgType = "UNKNOWN"
        }
        
        let userIdData = payload.subdata(in: 1..<7)
        let userId = String(data: userIdData, encoding: .utf8) ?? "UNKNOWN"
        
        let latInt = Int32(payload[7]) << 24 |
                     Int32(payload[8]) << 16 |
                     Int32(payload[9]) << 8 |
                     Int32(payload[10])
        let latitude = Double(latInt) / 1_000_000.0
        
        let lonInt = Int32(payload[11]) << 24 |
                     Int32(payload[12]) << 16 |
                     Int32(payload[13]) << 8 |
                     Int32(payload[14])
        let longitude = Double(lonInt) / 1_000_000.0
        
        let timestampInt = Int32(payload[15]) << 24 |
                           Int32(payload[16]) << 16 |
                           Int32(payload[17]) << 8 |
                           Int32(payload[18])
        let timestamp = Int64(timestampInt) * 1000
        
        let checksum = payload[19]
        
        print("Decoded BLE payload → Type=\(msgType), UserId=\(userId), Lat=\(latitude), Lon=\(longitude), Time=\(timestamp), Checksum=\(checksum)")
    }
    
    deinit {
        messageCleanupTimer?.invalidate()
        stopEmergencyBroadcast()
        stopEmergencyScanning()
    }
}

// MARK: - CBCentralManagerDelegate
extension AppDelegate: CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        print("Central Manager state: \(central.state.rawValue)")
        
        let isEnabled = central.state == .poweredOn
        sendToFlutter(method: "onBluetoothStateChanged", arguments: ["enabled": isEnabled])
        
        if !isEnabled && isScanning {
            isScanning = false
        }
    }
    
    func centralManager(
        _ central: CBCentralManager,
        didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any],
        rssi RSSI: NSNumber
    ) {
        handleEmergencyMessage(advertisementData: advertisementData, rssi: RSSI)
    }
}

// MARK: - CBPeripheralManagerDelegate
extension AppDelegate: CBPeripheralManagerDelegate {
    func peripheralManagerDidUpdateState(_ peripheral: CBPeripheralManager) {
        print("Peripheral Manager state: \(peripheral.state.rawValue)")
        
        if peripheral.state == .poweredOn && advertisingData != nil {
            // Re-start advertising if we have data
            isAdvertising = false
        } else if peripheral.state != .poweredOn && isAdvertising {
            isAdvertising = false
        }
    }
    
    func peripheralManagerDidStartAdvertising(_ peripheral: CBPeripheralManager, error: Error?) {
        if let error = error {
            print("Advertising failed: \(error.localizedDescription)")
            isAdvertising = false
            sendToFlutter(method: "onBroadcastStarted", arguments: [
                "success": false,
                "errorMsg": error.localizedDescription
            ])
        } else {
            print("Advertising started successfully")
            isAdvertising = true
            sendToFlutter(method: "onBroadcastStarted", arguments: ["success": true])
        }
    }
}

// MARK: - Data Extension
extension Data {
    var hexString: String {
        return map { String(format: "%02X", $0) }.joined(separator: " ")
    }
}