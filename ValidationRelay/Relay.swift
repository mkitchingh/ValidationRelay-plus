//
//  Relay.swift
//  ValidationRelay
//
//  Created by James Gill on 3/25/24.
//

import Foundation
import Network
import NWWebSocket
import Security
import SwiftUI

func copyMobileGestaltString(_ key: String) -> String? {
    guard let answer = MGCopyAnswer(key as CFString) else {
        return nil
    }
    return answer.takeRetainedValue() as? String
}

func getIdentifiers() -> [String: String]? {
    var ustruct: utsname = utsname()
    uname(&ustruct)
    var ustruct2 = ustruct
    let machine = withUnsafePointer(to: &ustruct2.machine) {
        $0.withMemoryRebound(to: CChar.self, capacity: MemoryLayout.size(ofValue: ustruct.machine)) {
            String(cString: $0)
        }
    }
    guard let softwareBuildID = buildNumber(),
          let serialNumber = copyMobileGestaltString("SerialNumber") else {
        return nil
    }

    // Default: report the phone's real identity, which lets OpenBubbles offer
    // phone-number registration. The Mac serial is sent only for `activate`
    // (see buildActivationPayload).
    var identifiers = [
        "hardware_version": machine,
        "software_name": "iPhone OS",
        "software_version": UIDevice.current.systemVersion,
        "software_build_id": softwareBuildID,
        "unique_device_id": getPersistentDeviceUUID(),
        "serial_number": serialNumber
    ]
    // OpenBubbles builds Apple's device-activation request out of both bridge
    // answers: the device class and model come from `activate` (a Mac), while
    // the serial number, OS version and build come from here. Reporting the
    // phone's values for those three produces an inconsistent profile — an
    // iMac13,1 running iOS — which Apple's activation server refuses, leaving
    // no push certificate and the misleading "Token not found" that follows.
    // With this on, all four fields describe the same Mac as `activate`.
    // hardware_version and software_name stay the phone's, so OpenBubbles
    // still classifies the relay as an iPhone and keeps phone-number setup.
    if MacIdentityStore.isEnabled {
        let identity = MacIdentityStore.currentOrCreate()
        identifiers["serial_number"] = identity.serialNumber
        identifiers["unique_device_id"] = identity.uniqueDeviceID
        identifiers["software_version"] = MacIdentity.macProductVersion
        identifiers["software_build_id"] = MacIdentity.macBuildVersion
    }
    return identifiers
}

/// A stable per-device UUID used as `unique_device_id` in get-version-info and
/// get-validation-data. identifierForVendor is persistent for this app; fall
/// back to a stored random UUID if it is ever unavailable.
func getPersistentDeviceUUID() -> String {
    if let vendor = UIDevice.current.identifierForVendor?.uuidString, !vendor.isEmpty {
        return vendor.uppercased()
    }
    let defaults = UserDefaults.standard
    if let saved = defaults.string(forKey: "persistentDeviceUUID"), !saved.isEmpty {
        return saved
    }
    let newUUID = UUID().uuidString.uppercased()
    defaults.set(newUUID, forKey: "persistentDeviceUUID")
    return newUUID
}

/// The `activate` response payload: an iMac-identity `Serial` block. The 11/1
/// OpenBubbles release sends the `activate` bridge command and expects this
/// shape. The serial is the stored Mac identity (see MacIdentity.swift), so it
/// survives Copy / Enter Identity backup and restore.
func buildActivationPayload(serialNumber: String) -> [String: Any] {
    return [
        "Serial": [
            "activation_randomness": UUID().uuidString.uppercased(),
            "build_version": "22G513",
            "activation_state": "Unactivated",
            "device_class": "MacOS",
            "product_type": "iMac13,1",
            "product_version": "13.6.4",
            "serial_number": serialNumber,
            "unique_device_id": NSNull(),
            "activation_device": "MacOS",
            "ua": NSNull(),
        ] as [String: Any]
    ]
}

enum RegistrationSecretStore {
    private static let service = "app.openbubbles.ValidationRelay"
    private static let account = "registration-secret"

    static func read() -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    @discardableResult
    static func write(_ value: String) -> Bool {
        if value.isEmpty {
            let query: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccount as String: account
            ]
            let status = SecItemDelete(query as CFDictionary)
            return status == errSecSuccess || status == errSecItemNotFound
        }

        guard let data = value.data(using: .utf8) else {
            return false
        }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecSuccess {
            return true
        }
        guard updateStatus == errSecItemNotFound else {
            return false
        }

        var newItem = query
        newItem.merge(attributes) { _, new in new }
        return SecItemAdd(newItem as CFDictionary, nil) == errSecSuccess
    }
}

class RelayConnectionManager: ObservableObject {
    private static let fallbackRegistrationSecretKey = "savedRegistrationSecret"

    @Published var registrationCode: String = "None"
    @Published var connectionStatusMessage: String = ""
    @Published var logItems = LogItems()
    
    // These must all be saved together
    @AppStorage("savedRegistrationCode") public var savedRegistrationCode = ""
    @AppStorage("savedRegistrationURL") public var savedRegistrationURL = ""

    public var savedRegistrationSecret: String {
        get {
            if let keychainSecret = RegistrationSecretStore.read(),
               !keychainSecret.isEmpty {
                return keychainSecret
            }
            return UserDefaults.standard.string(
                forKey: Self.fallbackRegistrationSecretKey
            ) ?? ""
        }
        set {
            if newValue.isEmpty {
                _ = RegistrationSecretStore.write("")
                UserDefaults.standard.removeObject(
                    forKey: Self.fallbackRegistrationSecretKey
                )
            } else if RegistrationSecretStore.write(newValue) {
                UserDefaults.standard.removeObject(
                    forKey: Self.fallbackRegistrationSecretKey
                )
            } else {
                UserDefaults.standard.set(
                    newValue,
                    forKey: Self.fallbackRegistrationSecretKey
                )
                logItems.log(
                    "Keychain unavailable; using local app storage for relay credentials",
                    isError: true
                )
            }
        }
    }
    
    var currentURL: URL? = nil
    var connectionDelegate: RelayConnectionDelegate? = nil
    
    var reconnectWork: DispatchWorkItem? = nil
    var connectionTimeoutWork: DispatchWorkItem? = nil
    var watchdogTimer: DispatchSourceTimer? = nil
    var lastPongAt: Date? = nil
    var shouldReconnect = false
    
    var backoff: Int = 2
    let maxBackoff: Int = 64
    let connectionTimeout: TimeInterval = 30
    let watchdogInterval: TimeInterval = 30
    let staleConnectionInterval: TimeInterval = 90

    init() {
        if let legacySecret = UserDefaults.standard.string(
            forKey: Self.fallbackRegistrationSecretKey
        ),
           !legacySecret.isEmpty,
           RegistrationSecretStore.read() == nil {
            if RegistrationSecretStore.write(legacySecret) {
                UserDefaults.standard.removeObject(
                    forKey: Self.fallbackRegistrationSecretKey
                )
            }
        } else if RegistrationSecretStore.read() != nil {
            UserDefaults.standard.removeObject(
                forKey: Self.fallbackRegistrationSecretKey
            )
        }
        HealthMonitor.shared.log = { [weak self] message, isError in
            self?.logItems.log(message, isError: isError)
        }
    }

    func connectIfNeeded(_ url: URL) {
        if shouldReconnect, currentURL == url, connectionDelegate != nil {
            return
        }
        connect(url)
    }

    func refreshOnForeground(_ url: URL) {
        guard shouldReconnect, currentURL == url else {
            connect(url)
            return
        }
        if connectionStatusMessage != "Connected" ||
            lastPongAt.map({ Date().timeIntervalSince($0) > staleConnectionInterval }) == true {
            triggerReconnect()
        }
    }

    private func beginConnection(_ url: URL) {
        let delegate = RelayConnectionDelegate(manager: self, url: url)
        connectionDelegate = delegate

        connectionTimeoutWork?.cancel()
        let work = DispatchWorkItem { [weak self, weak delegate] in
            guard let self,
                  let delegate,
                  self.connectionDelegate === delegate,
                  self.connectionStatusMessage != "Connected" else {
                return
            }
            self.connectionTimeoutWork = nil
            self.logItems.log("Websocket connection timed out", isError: true)
            self.triggerReconnect(delegate)
        }
        connectionTimeoutWork = work
        DispatchQueue.main.asyncAfter(
            deadline: .now() + connectionTimeout,
            execute: work
        )
    }

    func connect(_ url: URL) {
        let port = url.port.map { ":\($0)" } ?? ""
        logItems.log("Connecting to \(url.scheme ?? "wss")://\(url.host ?? "relay")\(port)")
        connectionStatusMessage = "Connecting..."
        currentURL = url
        shouldReconnect = true
        
        backoff = 2 // Reset backoff
        
        reconnectWork?.cancel()
        reconnectWork = nil
        connectionTimeoutWork?.cancel()
        connectionTimeoutWork = nil
        stopWatchdog()

        let oldDelegate = connectionDelegate
        connectionDelegate = nil
        oldDelegate?.disconnect()
        beginConnection(url)
    }

    func disconnect() {
        logItems.log("Disconnecting on request")
        connectionStatusMessage = ""
        HealthMonitor.shared.relayStopped()
        shouldReconnect = false
        currentURL = nil
        
        reconnectWork?.cancel()
        reconnectWork = nil
        connectionTimeoutWork?.cancel()
        connectionTimeoutWork = nil
        stopWatchdog()
        
        let oldDelegate = connectionDelegate
        connectionDelegate = nil
        oldDelegate?.disconnect()
    }

    func didConnect(_ delegate: RelayConnectionDelegate) {
        guard connectionDelegate === delegate else {
            return
        }

        logItems.log("Websocket did connect")
        connectionStatusMessage = "Connected"
        HealthMonitor.shared.connectionUp()
        connectionTimeoutWork?.cancel()
        connectionTimeoutWork = nil
        lastPongAt = Date()
        startWatchdog()
    }

    func didReceivePong(_ delegate: RelayConnectionDelegate) {
        guard connectionDelegate === delegate else {
            return
        }

        lastPongAt = Date()
        backoff = 2
    }

    func didDisconnect(_ delegate: RelayConnectionDelegate) {
        guard connectionDelegate === delegate else {
            return
        }

        logItems.log("Websocket did disconnect", isError: true)
        triggerReconnect()
    }

    func startWatchdog() {
        stopWatchdog()
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + watchdogInterval, repeating: watchdogInterval)
        timer.setEventHandler { [weak self] in
            guard let self,
                  self.shouldReconnect,
                  let lastPongAt = self.lastPongAt,
                  Date().timeIntervalSince(lastPongAt) > self.staleConnectionInterval else {
                return
            }

            self.logItems.log("Websocket heartbeat timed out", isError: true)
            self.triggerReconnect()
        }
        watchdogTimer = timer
        timer.resume()
    }

    func stopWatchdog() {
        watchdogTimer?.cancel()
        watchdogTimer = nil
        lastPongAt = nil
    }

    func triggerReconnect(_ delegate: RelayConnectionDelegate? = nil) {
        if let delegate, connectionDelegate !== delegate {
            return
        }
        guard shouldReconnect, currentURL != nil else {
            return
        }
        guard reconnectWork == nil else {
            return
        }

        logItems.log("Triggering reconnect")
        HealthMonitor.shared.connectionDropped()
        connectionStatusMessage = "Reconnecting..."
        connectionTimeoutWork?.cancel()
        connectionTimeoutWork = nil
        stopWatchdog()

        // Clear the active delegate before disconnecting it so its delayed
        // callbacks cannot schedule a second reconnect.
        let oldDelegate = connectionDelegate
        connectionDelegate = nil
        oldDelegate?.disconnect()
        print("Waiting for \(backoff) backoff seconds")
        
        let work = DispatchWorkItem { [weak self] in
            guard let self else {
                return
            }
            self.reconnectWork = nil
            guard self.shouldReconnect, let url = self.currentURL else {
                return
            }
            self.beginConnection(url)
        }
        // Wait a bit then try again
        DispatchQueue.main.asyncAfter(deadline: .now() + DispatchTimeInterval.seconds(backoff), execute: work)
        
        reconnectWork = work
        backoff = min(backoff * 2, maxBackoff)
    }
}

class RelayConnectionDelegate: WebSocketConnectionDelegate, ObservableObject {
    var connection: WebSocketConnection
    weak var manager: RelayConnectionManager?

    init(
        manager: RelayConnectionManager,
        url: URL
    ) {
        self.manager = manager
        connection = NWWebSocket(url: url, connectAutomatically: true)
        connection.delegate = self
        connection.ping(interval: 30)
    }
    
    func disconnect() {
        connection.disconnect(closeCode: .protocolCode(.normalClosure))
    }
    
    func webSocketDidConnect(connection: WebSocketConnection) {
        guard let manager else {
            return
        }
        manager.didConnect(self)
        var registerCommand = ["command": "register", "data": ["": ""]] as [String : Any]
        let savedSecret = manager.savedRegistrationSecret
        if manager.currentURL?.absoluteString == manager.savedRegistrationURL,
           !manager.savedRegistrationCode.isEmpty,
           !savedSecret.isEmpty {
            manager.logItems.log("Using saved registration credentials")
            registerCommand["data"] = [
                "code": manager.savedRegistrationCode,
                "secret": savedSecret
            ]
        } else if manager.currentURL?.absoluteString == manager.savedRegistrationURL {
            manager.logItems.log(
                "Saved registration credentials were incomplete; requesting a new code",
                isError: true
            )
            manager.savedRegistrationURL = ""
            manager.savedRegistrationCode = ""
            manager.savedRegistrationSecret = ""
            manager.registrationCode = "None"
        }
        do {
            let data = try JSONSerialization.data(withJSONObject: registerCommand)
            guard let message = String(data: data, encoding: .utf8) else {
                manager.logItems.log("Failed to encode registration request", isError: true)
                return
            }
            connection.send(string: message)
        } catch {
            manager.logItems.log("Failed to create registration request", isError: true)
        }
    }
    
    func webSocketDidDisconnect(connection: WebSocketConnection, closeCode: NWProtocolWebSocket.CloseCode, reason: Data?) {
        manager?.didDisconnect(self)
    }
    
    func webSocketViabilityDidChange(connection: WebSocketConnection, isViable: Bool) {
        if !isViable {
            manager?.logItems.log(
                "Websocket path is temporarily unavailable; waiting for heartbeat recovery"
            )
        }
    }
    
    func webSocketDidAttemptBetterPathMigration(result: Result<WebSocketConnection, NWError>) {
        // Respond to when a WebSocket connection migrates to a better network path
        // (e.g. A device moves from a cellular connection to a Wi-Fi connection)
        manager?.logItems.log("Websocket connection attempted network path migration")
    }
    
    func webSocketDidReceiveError(connection: WebSocketConnection, error: NWError) {
        manager?.logItems.log("Websocket error: \(error)", isError: true)
        manager?.triggerReconnect(self)
    }
    
    func webSocketDidReceivePong(connection: WebSocketConnection) {
        manager?.didReceivePong(self)
    }
    
    func webSocketDidReceiveMessage(connection: WebSocketConnection, string: String) {
        guard let manager else {
            return
        }
        guard let encodedMessage = string.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: encodedMessage, options: []) else {
            manager.logItems.log("Received an invalid relay message", isError: true)
            return
        }
        manager.didReceivePong(self)
        
        // Save registration code
        if let jsonDict = json as? [String: Any] {
            if jsonDict["command"] as? String == "response",
               let data = jsonDict["data"] as? [String: Any] {
                if let code = data["code"] as? String,
                   let secret = data["secret"] as? String,
                   code.range(
                    of: #"^[23456789ABCDEFGHJKLMNPQRSTUVWXYZ]{4}(-[23456789ABCDEFGHJKLMNPQRSTUVWXYZ]{4}){3}$"#,
                    options: .regularExpression
                   ) != nil,
                   secret.range(
                    of: #"^[A-Za-z0-9+/_-]{1,128}={0,2}$"#,
                    options: .regularExpression
                   ) != nil {
                    HealthMonitor.shared.registered(
                        code: code,
                        previous: manager.savedRegistrationCode
                    )
                    manager.registrationCode = code
                    if manager.savedRegistrationCode != code {
                        manager.logItems.log("Received new registration credentials")
                    }
                    manager.savedRegistrationCode = code
                    manager.savedRegistrationSecret = secret
                    manager.savedRegistrationURL = manager.currentURL?.absoluteString ?? ""
                } else if data["code"] != nil || data["secret"] != nil {
                    manager.logItems.log("Rejected malformed registration credentials", isError: true)
                }
            }
            if let command = jsonDict["command"] as? String,
               command == "get-version-info" || command == "get-validation-data"
                || command == "activate" || command == "sign-data" {
                guard let requestID = jsonDict["id"] else {
                    manager.logItems.log("Received a relay request without an id", isError: true)
                    return
                }
                if command == "get-version-info" {
                    guard let identifiers = getIdentifiers() else {
                        manager.logItems.log("Failed to read device identifiers", isError: true)
                        HealthMonitor.shared.identifiersFailed()
                        return
                    }
                    HealthMonitor.shared.identifiersSucceeded()
                    let versionInfo = ["command": "response", "data": ["versions": identifiers], "id": requestID] as [String : Any]
                    manager.logItems.log("Sending device version information")
                    sendJSON(versionInfo, connection: connection)
                }
                if command == "get-validation-data" {
                    manager.logItems.log("Generating validation data")
                    generateValidationData { [weak self, weak manager] result in
                        DispatchQueue.main.async {
                            guard let self,
                                  let manager,
                                  manager.connectionDelegate === self else {
                                return
                            }
                            switch result {
                            case .success(let validationData):
                                manager.logItems.log("Generated validation data")
                                HealthMonitor.shared.validationSucceeded()
                                let response = [
                                    "command": "response",
                                    "data": ["data": validationData.base64EncodedString()],
                                    "id": requestID
                                ] as [String : Any]
                                self.sendJSON(response, connection: connection)
                            case .failure(let error):
                                manager.logItems.log(
                                    "Failed to generate validation data: \(error.localizedDescription)",
                                    isError: true
                                )
                                HealthMonitor.shared.validationFailed(error.localizedDescription)
                            }
                        }
                    }
                }
                if command == "activate" {
                    let serial = MacIdentityStore.currentOrCreate().serialNumber
                    let response = [
                        "command": "response",
                        "data": buildActivationPayload(serialNumber: serial),
                        "id": requestID
                    ] as [String : Any]
                    manager.logItems.log("Sending activation info (serial \(serial))")
                    sendJSON(response, connection: connection)
                }
                if command == "sign-data" {
                    let response = [
                        "command": "response",
                        "data": [String: Any](),
                        "id": requestID
                    ] as [String : Any]
                    manager.logItems.log("Sending empty sign-data response")
                    sendJSON(response, connection: connection)
                }
            }
        }
        // Respond to a WebSocket connection receiving a `String` message
    }
    
    func webSocketDidReceiveMessage(connection: WebSocketConnection, data: Data) {
        manager?.logItems.log("Received an unexpected binary relay message", isError: true)
    }

    private func sendJSON(_ object: [String: Any], connection: WebSocketConnection) {
        do {
            let data = try JSONSerialization.data(withJSONObject: object)
            guard let message = String(data: data, encoding: .utf8) else {
                manager?.logItems.log("Failed to encode relay response", isError: true)
                return
            }
            connection.send(string: message)
        } catch {
            manager?.logItems.log("Failed to create relay response", isError: true)
        }
    }
}

