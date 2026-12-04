import Flutter
import UIKit
import ESPProvision
import CoreBluetooth

public class SwiftFlutterEspBleProvPlugin: NSObject, FlutterPlugin {
    private let SCAN_BLE_DEVICES = "scanBleDevices"
    private let SCAN_PROVISION_QR = "scanProvisionQr"
    private let SCAN_WIFI_NETWORKS = "scanWifiNetworks"
    private let CUSTOM_CONFIGURE = "customConfigure"
    private let PROVISION_WIFI = "provisionWifi"
    private let OPEN_SESSION = "openSession"
    private let SEND_SESSION_DATA = "sendSessionData"
    private let CLOSE_SESSION = "closeSession"
    
    public static func register(with registrar: FlutterPluginRegistrar) {
        let channel = FlutterMethodChannel(name: "flutter_esp_ble_prov", binaryMessenger: registrar.messenger())
        let instance = SwiftFlutterEspBleProvPlugin()
        registrar.addMethodCallDelegate(instance, channel: channel)
        let sessionEvents = FlutterEventChannel(name: "flutter_esp_ble_prov/sessions", binaryMessenger: registrar.messenger())
        sessionEvents.setStreamHandler(BLESessionStore.shared)
    }
    

    public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        let provisionService = BLEProvisionService(result: result);
        let arguments = call.arguments as! [String: Any]
        // Security 2 only; NSNull when the Dart side passes null.
        let username = arguments["username"] as? String
        
        if(call.method == SCAN_BLE_DEVICES) {
            let prefix = arguments["prefix"] as! String
            provisionService.searchDevices(prefix: prefix)
        } else if (call.method == SCAN_PROVISION_QR) {
            //provisionService.
        } else if(call.method == SCAN_WIFI_NETWORKS) {
            let deviceName = arguments["deviceName"] as! String
            let proofOfPossession = arguments["proofOfPossession"] as! String
            provisionService.scanWifiNetworks(deviceName: deviceName, proofOfPossession: proofOfPossession, username: username)
        } else if(call.method == CUSTOM_CONFIGURE) {
            let deviceName = arguments["deviceName"] as! String
            let proofOfPossession = arguments["proofOfPossession"] as! String
            let path = arguments["path"] as! String
            let data = arguments["data"] as! String
            let ssid = arguments["ssid"] as! String
            let passphrase = arguments["passphrase"] as! String
            provisionService.customConfigure(
                deviceName: deviceName, 
                proofOfPossession: proofOfPossession, 
                path: path, 
                data: data,
                ssid: ssid,
                passphrase: passphrase,
                username: username
            )
        } else if (call.method == PROVISION_WIFI) {
            let deviceName = arguments["deviceName"] as! String
            let proofOfPossession = arguments["proofOfPossession"] as! String
            let ssid = arguments["ssid"] as! String
            let passphrase = arguments["passphrase"] as! String
            provisionService.provision(
                deviceName: deviceName,
                proofOfPossession: proofOfPossession,
                ssid: ssid,
                passphrase: passphrase,
                username: username
            )
        } else if (call.method == OPEN_SESSION) {
            BLESessionStore.shared.open(
                deviceName: arguments["deviceName"] as! String,
                proofOfPossession: arguments["proofOfPossession"] as! String,
                username: username,
                result: result
            )
        } else if (call.method == SEND_SESSION_DATA) {
            BLESessionStore.shared.send(
                deviceName: arguments["deviceName"] as! String,
                path: arguments["path"] as! String,
                data: arguments["data"] as! String,
                result: result
            )
        } else if (call.method == CLOSE_SESSION) {
            BLESessionStore.shared.close(deviceName: arguments["deviceName"] as! String, result: result)
        } else {
            result("iOS " + UIDevice.current.systemVersion)
        }
    }
    
}

protocol ProvisionService {
    var result: FlutterResult { get }
    func searchDevices(prefix: String) -> Void
    func scanWifiNetworks(deviceName: String, proofOfPossession: String, username: String?) -> Void
    func customConfigure(deviceName: String, proofOfPossession: String, path: String, data: String, ssid: String, passphrase: String, username: String?) -> Void
    func provision(deviceName: String, proofOfPossession: String, ssid: String, passphrase: String, username: String?) -> Void
}

private class BLEProvisionService: ProvisionService {
    fileprivate var result: FlutterResult
    
    init(result: @escaping FlutterResult) {
        self.result = result
    }
    
    func searchDevices(prefix: String) {
        ESPProvisionManager.shared.searchESPDevices(devicePrefix: prefix, transport:.ble, security:.secure2) { deviceList, error in
            if(error != nil) {
                ESPErrorHandler.handle(error: error!, result: self.result)
                return
            }
            // ESPProvision matches the prefix against the advertised local name,
            // falling back to peripheral.name when an advertisement arrives
            // without one. peripheral.name is the GAP name iOS cached from the
            // last connection, so a device set up from this phone keeps
            // matching "PROV_" after it renames itself (e.g. to its control
            // service name) and shows up as provisionable. The name is only in
            // the scan response, which often arrives after the advertisement.
            // Only trust the name the device is advertising now.
            let lowerPrefix = prefix.lowercased()
            let advertising = (deviceList ?? []).filter { device in
                guard let localName = device.advertisementData?[CBAdvertisementDataLocalNameKey] as? String else {
                    return false
                }
                return localName.lowercased().hasPrefix(lowerPrefix)
            }
            self.result(advertising.map { $0.name })
        }
    }
    
    func scanWifiNetworks(deviceName: String, proofOfPossession: String, username: String?) {
        self.connect(deviceName: deviceName, proofOfPossession: proofOfPossession, username: username) {
            device in
            device?.scanWifiList { wifiList, error in
                if(error != nil) {
                    NSLog("Error scanning wifi networks, deviceName: \(deviceName) ")
                    ESPErrorHandler.handle(error: error!, result: self.result)
                }
                self.result(wifiList?.map({(networks: ESPWifiNetwork) -> String in return networks.ssid}))
                device?.disconnect()
            }
        }
    }

    func customConfigure(deviceName: String, proofOfPossession: String, path: String, data: String, ssid: String, passphrase: String, username: String?) {
        self.connect(deviceName: deviceName, proofOfPossession: proofOfPossession, username: username) {
            device in
            guard let encodedData = data.data(using: .utf8) else {
               return self.result("error could not encode data")
            }
            device?.sendData(path: path, data: encodedData) {
                (data, error) in
                if let error = error {
                    // Report an error here
                    NSLog("Failed to configure device. path: \(path), data: \(encodedData) ")
                    self.result("error: \(error.description)")
                } else {
                    if let data = data {
                        // Check the result here
                        self.result(String(data:data, encoding: .utf8))
                    }
                }
                device?.disconnect()
            }
            /*
            device?.provision(ssid: ssid, passPhrase: passphrase) { status in
                switch status {
                case .success:
                    NSLog("Success provisioning device. ssid: \(ssid), deviceName: \(deviceName) ")
                    self.result(true)
                case .configApplied:
                    NSLog("Wifi config applied device. ssid: \(ssid), deviceName: \(deviceName) ")
                case .failure:
                    NSLog("Failed to provision device. ssid: \(ssid), deviceName: \(deviceName) ")
                    self.result(false)
                }
            }*/
        }
    }
    
    func provision(deviceName: String, proofOfPossession: String, ssid: String, passphrase: String, username: String?) {
        self.connect(deviceName: deviceName, proofOfPossession: proofOfPossession, username: username){
            device in
            device?.provision(ssid: ssid, passPhrase: passphrase) { status in
                switch status {
                case .success:
                    NSLog("Success provisioning device. ssid: \(ssid), deviceName: \(deviceName) ")
                    self.result(true)
                    device?.disconnect()
                case .configApplied:
                    NSLog("Wifi config applied device. ssid: \(ssid), deviceName: \(deviceName) ")
                case .failure:
                    NSLog("Failed to provision device. ssid: \(ssid), deviceName: \(deviceName) ")
                    self.result(false)
                    device?.disconnect()
                }
            }
        }
    }
    
    // The SDK picks Security 0/1/2 from the device's proto-ver response, so
    // .secure2 here doesn't force it. The username must never be nil: for a
    // Security 2 device the SDK would then ask a delegate this plugin doesn't
    // set, and the call would never complete. An empty one fails cleanly.
    private func connect(deviceName: String, proofOfPossession: String, username: String?, completionHandler: @escaping (ESPDevice?) -> Void) {
        ESPProvisionManager.shared.createESPDevice(deviceName: deviceName, transport: .ble, security: .secure2, proofOfPossession: proofOfPossession, username: username ?? "") { espDevice, error in
            
            if(error != nil) {
                ESPErrorHandler.handle(error: error!, result: self.result)
            }
            espDevice?.connect { status in
                switch status {
                case .connected:
                    completionHandler(espDevice!)
                case let .failedToConnect(error):
                    ESPErrorHandler.handle(error: error, result: self.result)
                default:
                    self.result(FlutterError(code: "DEVICE_DISCONNECTED", message: nil, details: nil))
                }
            }
        }
    }
    
}

// Long-lived sessions with provisioned devices (e.g. a control service), so a
// run of requests pays for the BLE connection and Security 2 handshake once
// rather than per request. Method calls arrive on the main thread and SDK
// callbacks are moved back to it, so `sessions` needs no lock.
private class BLESessionStore: NSObject, FlutterStreamHandler {
    static let shared = BLESessionStore()

    private var sessions: [String: ESPDevice] = [:]

    // Sink for session events to Flutter, while it's listening.
    private var events: FlutterEventSink?

    func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
        self.events = events
        return nil
    }

    func onCancel(withArguments arguments: Any?) -> FlutterError? {
        events = nil
        return nil
    }

    func open(deviceName: String, proofOfPossession: String, username: String?, result: @escaping FlutterResult) {
        if let device = sessions[deviceName], device.isSessionEstablished() {
            result(nil)
            return
        }
        sessions.removeValue(forKey: deviceName)?.disconnect()

        // The SDK can report a connection status more than once, but a
        // FlutterResult may only be called once.
        var finished = false
        let finish: (Any?, ESPDevice?) -> Void = { value, session in
            DispatchQueue.main.async {
                if finished { return }
                finished = true
                if let session = session {
                    self.sessions[deviceName] = session
                }
                result(value)
            }
        }

        // A device found by an earlier scan is connected to directly, which
        // skips the SDK's fixed 5 s scan. If that fails quickly (e.g. its
        // GATT table changed), scan for it again; if it doesn't answer within
        // knownConnectLimit, it's out of range and a scan wouldn't find it.
        if let device = known[deviceName] {
            let attempt = UUID()
            knownAttempt[deviceName] = attempt
            let timeout = DispatchWorkItem {
                guard self.knownAttempt[deviceName] == attempt else { return }
                self.knownAttempt.removeValue(forKey: deviceName)
                device.disconnect()
                finish(FlutterError(code: "DEVICE_NOT_FOUND", message: "\(deviceName) did not answer", details: nil), nil)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + knownConnectLimit, execute: timeout)
            connectForControl(device, deviceName: deviceName, proofOfPossession: proofOfPossession, username: username) { error in
                DispatchQueue.main.async {
                    guard self.knownAttempt[deviceName] == attempt else { return }
                    self.knownAttempt.removeValue(forKey: deviceName)
                    timeout.cancel()
                    if error != nil {
                        if self.known[deviceName] === device {
                            self.known.removeValue(forKey: deviceName)
                        }
                        self.scanAndConnect(deviceName: deviceName, proofOfPossession: proofOfPossession, username: username, finish: finish)
                    } else {
                        finish(nil, device)
                    }
                }
            }
            return
        }
        scanAndConnect(deviceName: deviceName, proofOfPossession: proofOfPossession, username: username, finish: finish)
    }

    // Devices found by a scan, by name, so later sessions can reconnect
    // without scanning (SDK 3.2's post-provision local control).
    private var known: [String: ESPDevice] = [:]
    // The direct connection in progress per name, so a late callback from an
    // abandoned one is ignored.
    private var knownAttempt: [String: UUID] = [:]
    private let knownConnectLimit: TimeInterval = 10

    private func scanAndConnect(deviceName: String, proofOfPossession: String, username: String?, finish: @escaping (Any?, ESPDevice?) -> Void) {
        // As in BLEProvisionService.connect, the username must never be nil.
        ESPProvisionManager.shared.createESPDevice(deviceName: deviceName, transport: .ble, security: .secure2, proofOfPossession: proofOfPossession, username: username ?? "") { espDevice, error in
            guard let device = espDevice, error == nil else {
                finish(FlutterError(code: error.map { String($0.code) } ?? "DEVICE_NOT_FOUND", message: error?.description ?? "\(deviceName) not found", details: nil), nil)
                return
            }
            self.connectForControl(device, deviceName: deviceName, proofOfPossession: proofOfPossession, username: username) { error in
                DispatchQueue.main.async {
                    if let error = error {
                        finish(error, nil)
                    } else {
                        self.known[deviceName] = device
                        finish(nil, device)
                    }
                }
            }
        }
    }

    // Connects and sets up the Security 2 session. Calls back once, with nil
    // on success.
    private func connectForControl(_ device: ESPDevice, deviceName: String, proofOfPossession: String, username: String?, completion: @escaping (FlutterError?) -> Void) {
        device.proofOfPossession = proofOfPossession
        device.username = username ?? ""
        device.bleDelegate = SessionDelegate(deviceName: deviceName, device: device)
        var called = false
        device.connectBleForLocalControl { status in
            if called { return }
            called = true
            switch status {
            case .connected:
                completion(nil)
            case let .failedToConnect(error):
                completion(FlutterError(code: String(error.code), message: error.description, details: nil))
            default:
                completion(FlutterError(code: "DEVICE_DISCONNECTED", message: nil, details: nil))
            }
        }
    }

    func send(deviceName: String, path: String, data: String, result: @escaping FlutterResult) {
        guard let device = sessions[deviceName], device.isSessionEstablished() else {
            result(FlutterError(code: "NO_SESSION", message: "No open session with \(deviceName)", details: nil))
            return
        }
        guard let encodedData = data.data(using: .utf8) else {
            result(FlutterError(code: "ENCODING_FAILED", message: "Could not encode data", details: nil))
            return
        }
        device.sendData(path: path, data: encodedData) { response, error in
            DispatchQueue.main.async {
                if let error = error {
                    result(FlutterError(code: "SEND_FAILED", message: error.description, details: nil))
                } else {
                    result(response.flatMap { String(data: $0, encoding: .utf8) })
                }
            }
        }
    }

    func close(deviceName: String, result: @escaping FlutterResult) {
        sessions.removeValue(forKey: deviceName)?.disconnect()
        result(nil)
    }

    // Forgets a session once its device disconnects, unless it has already
    // been replaced.
    fileprivate func dropSession(deviceName: String, device: ESPDevice) {
        if sessions[deviceName] === device {
            sessions.removeValue(forKey: deviceName)
            events?(["deviceName": deviceName, "event": "disconnected"])
        }
    }
}

// Holds its device weakly: the device holds this delegate strongly.
private class SessionDelegate: ESPBLEDelegate {
    let deviceName: String
    weak var device: ESPDevice?

    init(deviceName: String, device: ESPDevice) {
        self.deviceName = deviceName
        self.device = device
    }

    func peripheralConnected() {}

    func peripheralDisconnected(peripheral: CBPeripheral, error: Error?) {
        DispatchQueue.main.async {
            guard let device = self.device else { return }
            BLESessionStore.shared.dropSession(deviceName: self.deviceName, device: device)
        }
    }

    func peripheralFailedToConnect(peripheral: CBPeripheral?, error: Error?) {}
}

private class ESPErrorHandler {
    static func handle(error: ESPError, result: FlutterResult) {
        result(FlutterError(code: String(error.code), message: error.description, details: nil))
    }
}
