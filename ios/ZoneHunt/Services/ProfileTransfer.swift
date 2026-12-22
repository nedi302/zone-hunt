import Foundation
import CocoaMQTT

/// One-time profile transfer over the public HiveMQ broker.
/// Matches ProfileTransfer.java: retained JSON under zonenjagd/v1/profile/<code>,
/// 24 hour TTL, two broker endpoints and one-time consume by clearing retained data.
enum ProfileTransfer {
    private static let brokerHosts = ["mqtt-dashboard.com", "broker.hivemq.com"]
    private static let topicRoot = "zonenjagd/v1/profile/"
    private static let alphabet = Array("ABCDEFGHJKLMNPQRSTUVWXYZ23456789")
    private static let codeLength = 12
    private static let ttlMs: Int64 = 24 * 60 * 60 * 1000
    private static let fetchTimeoutMs: Int64 = 9_000

    static let errorCode = 1
    static let errorNotFound = 2
    static let errorExpired = 3
    static let errorInvalid = 4
    static let errorNetwork = 5

    struct Profile {
        let name: String
        let distanceMeters: Double
        let expiresAt: Int64
    }

    static func generateCode() -> String {
        var result = ""
        for _ in 0..<codeLength {
            result.append(alphabet[Int.random(in: 0..<alphabet.count)])
        }
        return result
    }

    /// Accepts pasted codes with spaces, dashes or lower-case letters.
    static func normalizeCode(_ raw: String?) -> String {
        guard let raw = raw else { return "" }
        let upper = raw.uppercased(with: Locale(identifier: "en_US_POSIX"))
        return String(upper.filter { ch in
            guard let scalar = ch.unicodeScalars.first, ch.unicodeScalars.count == 1 else { return false }
            let v = scalar.value
            return (v >= 48 && v <= 57) || (v >= 65 && v <= 90)
        })
    }

    static func create(name rawName: String, distanceMeters: Double,
                       onCreated: @escaping (String, Int64) -> Void,
                       onError: @escaping (Int) -> Void) {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty {
            DispatchQueue.main.async { onError(errorInvalid) }
            return
        }
        let code = generateCode()
        let createdAt = AppTime.wallMs()
        let expiresAt = createdAt + ttlMs
        let distance = distanceMeters.isFinite ? max(0, distanceMeters) : 0
        let operation = ProfileCreateOperation(name: name, distance: distance,
                                               createdAt: createdAt, expiresAt: expiresAt,
                                               code: code, onCreated: onCreated, onError: onError)
        operation.start()
    }

    static func fetch(rawCode: String,
                      onFetched: @escaping (Profile) -> Void,
                      onError: @escaping (Int) -> Void) {
        let code = normalizeCode(rawCode)
        if code.count != codeLength {
            DispatchQueue.main.async { onError(errorCode) }
            return
        }
        let operation = ProfileFetchOperation(code: code, onFetched: onFetched, onError: onError)
        operation.start()
    }

    /// Clears the retained profile document so the code can only be used once.
    static func consume(_ rawCode: String) {
        let code = normalizeCode(rawCode)
        if code.count != codeLength { return }
        ProfileConsumeOperation(code: code).start()
    }

    fileprivate static func makeClient(host: String) -> CocoaMQTT {
        var compact = UUID().uuidString.replacingOccurrences(of: "-", with: "")
        if compact.count > 18 { compact = String(compact.prefix(18)) }
        let client = CocoaMQTT(clientID: "zj-profile-" + compact, host: host, port: 8883)
        client.enableSSL = true
        client.backgroundOnSocket = false
        client.cleanSession = true
        client.autoReconnect = false
        client.keepAlive = 30
        return client
    }

    fileprivate static var hosts: [String] { brokerHosts }
    fileprivate static var topicPrefix: String { topicRoot }
}

private class ProfileBrokerOperation: NSObject, CocoaMQTTDelegate {
    private var client: CocoaMQTT?
    private var attemptIndex = 0
    private var ready = false
    fileprivate var finished = false
    private var connectTimeout: DispatchWorkItem?
    private var selfRef: ProfileBrokerOperation?

    func start() {
        // Keep the operation alive until it finishes; every callback below
        // uses weak self and the broker delegate alone does not retain us.
        selfRef = self
        DispatchQueue.main.async { [weak self] in
            guard let self = self, !self.finished else { return }
            self.beginAttempt(0)
        }
    }

    private func beginAttempt(_ index: Int) {
        guard !finished else { return }
        attemptIndex = index
        ready = false
        let hosts = ProfileTransfer.hosts
        guard index < hosts.count else {
            finishNetworkError()
            return
        }
        let c = ProfileTransfer.makeClient(host: hosts[index])
        c.delegate = self
        client = c
        let timeout = DispatchWorkItem { [weak self, weak c] in
            guard let self = self, let c = c, self.client === c, !self.finished, !self.ready else { return }
            self.attemptFailed()
        }
        connectTimeout = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + 8.0, execute: timeout)
        if !c.connect() {
            DispatchQueue.main.async { [weak self, weak c] in
                guard let self = self, let c = c, self.client === c, !self.finished, !self.ready else { return }
                self.attemptFailed()
            }
        }
    }

    private func cancelConnectTimeout() {
        connectTimeout?.cancel()
        connectTimeout = nil
    }

    private func cleanupClient() {
        cancelConnectTimeout()
        let old = client
        client = nil
        ready = false
        old?.autoReconnect = false
        old?.delegate = nil
        old?.disconnect()
    }

    private func attemptFailed() {
        guard !finished else { return }
        cleanupClient()
        let next = attemptIndex + 1
        if next < ProfileTransfer.hosts.count {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                self?.beginAttempt(next)
            }
        } else {
            finishNetworkError()
        }
    }

    func finishNetworkError() {
        guard !finished else { return }
        finished = true
        cleanupClient()
        selfRef = nil
        networkError()
    }

    func finishCleanly(_ completion: () -> Void) {
        guard !finished else { return }
        finished = true
        cleanupClient()
        selfRef = nil
        completion()
    }

    func onReady(_ mqtt: CocoaMQTT) {}
    func onDisconnectedAfterReady() { finishNetworkError() }
    func onMessage(_ topic: String, _ text: String) {}
    func onPublishAck(_ id: UInt16) {}
    func networkError() {}

    func mqtt(_ mqtt: CocoaMQTT, didConnectAck ack: CocoaMQTTConnAck) {
        DispatchQueue.main.async { [weak self, weak mqtt] in
            guard let self = self, let mqtt = mqtt, self.client === mqtt, !self.finished, !self.ready else { return }
            if ack == .accept {
                self.ready = true
                self.cancelConnectTimeout()
                self.onReady(mqtt)
            } else {
                self.attemptFailed()
            }
        }
    }

    func mqtt(_ mqtt: CocoaMQTT, didPublishMessage message: CocoaMQTTMessage, id: UInt16) {}

    func mqtt(_ mqtt: CocoaMQTT, didPublishAck id: UInt16) {
        DispatchQueue.main.async { [weak self, weak mqtt] in
            guard let self = self, let mqtt = mqtt, self.client === mqtt, self.ready, !self.finished else { return }
            self.onPublishAck(id)
        }
    }

    func mqtt(_ mqtt: CocoaMQTT, didReceiveMessage message: CocoaMQTTMessage, id: UInt16) {
        DispatchQueue.main.async { [weak self, weak mqtt] in
            guard let self = self, let mqtt = mqtt, self.client === mqtt, self.ready, !self.finished else { return }
            let text = message.string ?? ""
            self.onMessage(message.topic, text)
        }
    }

    func mqtt(_ mqtt: CocoaMQTT, didSubscribeTopics success: NSDictionary, failed: [String]) {}
    func mqtt(_ mqtt: CocoaMQTT, didUnsubscribeTopics topics: [String]) {}
    func mqttDidPing(_ mqtt: CocoaMQTT) {}
    func mqttDidReceivePong(_ mqtt: CocoaMQTT) {}

    func mqttDidDisconnect(_ mqtt: CocoaMQTT, withError err: Error?) {
        DispatchQueue.main.async { [weak self, weak mqtt] in
            guard let self = self, let mqtt = mqtt, self.client === mqtt, !self.finished else { return }
            if self.ready {
                self.onDisconnectedAfterReady()
            } else {
                self.attemptFailed()
            }
        }
    }
}

private final class ProfileCreateOperation: ProfileBrokerOperation {
    private let name: String
    private let distance: Double
    private let createdAt: Int64
    private let expiresAt: Int64
    private let code: String
    private let onCreated: (String, Int64) -> Void
    private let onError: (Int) -> Void
    private var expectedPacketId: Int = 0
    private var ackTimeout: DispatchWorkItem?

    init(name: String, distance: Double, createdAt: Int64, expiresAt: Int64, code: String,
         onCreated: @escaping (String, Int64) -> Void, onError: @escaping (Int) -> Void) {
        self.name = name
        self.distance = distance
        self.createdAt = createdAt
        self.expiresAt = expiresAt
        self.code = code
        self.onCreated = onCreated
        self.onError = onError
    }

    override func onReady(_ mqtt: CocoaMQTT) {
        let json: [String: Any] = [
            "v": 1,
            "name": name,
            "distance_m": distance,
            "created_at": createdAt,
            "expires_at": expiresAt
        ]
        expectedPacketId = mqtt.publish(ProfileTransfer.topicPrefix + code,
                                       withString: JSON.encode(json), qos: .qos1, retained: true)
        if expectedPacketId == 0 {
            finishNetworkError()
            return
        }
        let timeout = DispatchWorkItem { [weak self] in
            self?.finishNetworkError()
        }
        ackTimeout = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + 8.0, execute: timeout)
    }

    override func onPublishAck(_ id: UInt16) {
        if expectedPacketId != 0 && Int(id) != expectedPacketId { return }
        ackTimeout?.cancel()
        ackTimeout = nil
        let code = self.code
        let expiresAt = self.expiresAt
        let callback = self.onCreated
        finishCleanly {
            callback(code, expiresAt)
        }
    }

    override func networkError() {
        ackTimeout?.cancel()
        ackTimeout = nil
        let callback = onError
        DispatchQueue.main.async { callback(ProfileTransfer.errorNetwork) }
    }

    override func onDisconnectedAfterReady() { finishNetworkError() }
}

private final class ProfileFetchOperation: ProfileBrokerOperation {
    private let code: String
    private let onFetched: (ProfileTransfer.Profile) -> Void
    private let onError: (Int) -> Void
    private var fetchTimeout: DispatchWorkItem?

    init(code: String, onFetched: @escaping (ProfileTransfer.Profile) -> Void,
         onError: @escaping (Int) -> Void) {
        self.code = code
        self.onFetched = onFetched
        self.onError = onError
    }

    override func onReady(_ mqtt: CocoaMQTT) {
        _ = mqtt.subscribe(ProfileTransfer.topicPrefix + code, qos: .qos1)
        let timeout = DispatchWorkItem { [weak self] in
            self?.fail(ProfileTransfer.errorNotFound)
        }
        fetchTimeout = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + 9.0, execute: timeout)
    }

    override func onMessage(_ topic: String, _ text: String) {
        if topic != ProfileTransfer.topicPrefix + code { return }
        guard !finished else { return }
        fetchTimeout?.cancel()
        fetchTimeout = nil
        if text.isEmpty {
            fail(ProfileTransfer.errorNotFound)
            return
        }
        guard let json = JSON.decode(text) else {
            fail(ProfileTransfer.errorNetwork)
            return
        }
        let expiresAt = json.int64("expires_at", 0)
        if expiresAt <= AppTime.wallMs() {
            fail(ProfileTransfer.errorExpired)
            return
        }
        let name = json.str("name", "").trimmingCharacters(in: .whitespacesAndNewlines)
        let hasDistance = json["distance_m"] != nil && !(json["distance_m"] is NSNull)
        let distance = hasDistance ? json.dbl("distance_m", -1) : -1
        if name.isEmpty || distance < 0 || !distance.isFinite {
            fail(ProfileTransfer.errorInvalid)
            return
        }
        let profile = ProfileTransfer.Profile(name: name, distanceMeters: distance, expiresAt: expiresAt)
        let callback = onFetched
        finishCleanly { callback(profile) }
    }

    private func fail(_ error: Int) {
        guard !finished else { return }
        fetchTimeout?.cancel()
        fetchTimeout = nil
        let callback = onError
        finishCleanly { callback(error) }
    }

    override func networkError() {
        fetchTimeout?.cancel()
        fetchTimeout = nil
        let callback = onError
        DispatchQueue.main.async { callback(ProfileTransfer.errorNetwork) }
    }

    override func onDisconnectedAfterReady() { finishNetworkError() }
}

private final class ProfileConsumeOperation: ProfileBrokerOperation {
    private let code: String
    private var expectedPacketId: Int = 0
    private var ackTimeout: DispatchWorkItem?

    init(code: String) { self.code = code }

    override func onReady(_ mqtt: CocoaMQTT) {
        expectedPacketId = mqtt.publish(ProfileTransfer.topicPrefix + code,
                                       withString: "", qos: .qos1, retained: true)
        if expectedPacketId == 0 {
            finishNetworkError()
            return
        }
        let timeout = DispatchWorkItem { [weak self] in
            self?.ackTimeout = nil
            self?.finishCleanly {}
        }
        ackTimeout = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + 8.0, execute: timeout)
    }

    override func onPublishAck(_ id: UInt16) {
        if expectedPacketId != 0 && Int(id) != expectedPacketId { return }
        ackTimeout?.cancel()
        ackTimeout = nil
        finishCleanly {}
    }

    override func networkError() {
        ackTimeout?.cancel()
        ackTimeout = nil
    }
}
