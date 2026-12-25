import Foundation
import Combine
import CocoaMQTT

// MARK: - Social models

struct SocialFriend: Identifiable, Equatable {
    let uid: String
    let name: String
    var id: String { uid }
}

struct SocialFriendRequest: Identifiable, Equatable {
    let uid: String
    let name: String
    let ts: Int64
    var id: String { uid }
}

struct SocialMember: Identifiable, Equatable {
    let uid: String
    let name: String
    var id: String { uid }
}

struct SocialGroup: Identifiable, Equatable {
    let gid: String
    let name: String
    let ownerUid: String
    let members: [SocialMember]
    var id: String { gid }
}

struct SocialEvent: Identifiable, Equatable {
    let id: String
    let gid: String
    let title: String
    let startsAt: Int64
    let lat: Double
    let lng: Double
    let radiusMeters: Int
    let createdBy: String
    let createdByName: String
    var key: String { gid + "/" + id }
}

struct SocialRsvp: Identifiable, Equatable {
    let uid: String
    let name: String
    let attending: Bool
    let ts: Int64
    var id: String { uid }
}

struct SocialDirectMessage: Identifiable, Equatable {
    let id: String
    let threadId: String
    let fromUid: String
    let fromName: String
    let toUid: String
    let text: String
    let ts: Int64
}

struct SocialGroupMessage: Identifiable, Equatable {
    let id: String
    let gid: String
    let fromUid: String
    let fromName: String
    let text: String
    let ts: Int64
}

// MARK: - Social client

/// Persistent social layer shared with Android. Uses its own MQTT connection on
/// the public HiveMQ broker under `zonenjagd/v1/social/` so the game session
/// client stays untouched. Protocol and behaviour mirror SocialClient.java.
final class SocialClient: NSObject, ObservableObject, CocoaMQTTDelegate {
    static let lookupOK = 0
    static let lookupInvalid = 1
    static let lookupNotFound = 2
    static let lookupExpired = 3
    static let lookupNetwork = 4
    static let lookupSelf = 5

    private static let root = "zonenjagd/v1/social/"
    private static let brokerHosts = ["mqtt-dashboard.com", "broker.hivemq.com"]
    private static let codeAlphabet = Array("ABCDEFGHJKLMNPQRSTUVWXYZ23456789")
    private static let codeLength = 8
    private static let codeTTLMs: Int64 = 20 * 60 * 1000
    private static let eventWindowBeforeMs: Int64 = 30 * 60 * 1000
    private static let eventDeleteAfterMs: Int64 = 15 * 60 * 1000
    private static let lookupTimeout: Double = 4.5

    private static let uidKey = "social_user_id"
    private static let codeKey = "social_friend_code"
    private static let codeExpiresKey = "social_friend_code_expires"
    private static let dmMessagesKeyPrefix = "social_dm_messages_"
    private static let groupMessagesKeyPrefix = "social_group_messages_"
    private static let deletedMessageIdsKey = "social_deleted_message_ids"

    private final class Checkin {
        let name: String
        let ts: Int64

        init(name: String, ts: Int64) {
            self.name = name
            self.ts = ts
        }
    }

    private final class PendingLookup {
        let code: String
        let callback: (Int, String?) -> Void
        var timeout: DispatchWorkItem?

        init(code: String, callback: @escaping (Int, String?) -> Void) {
            self.code = code
            self.callback = callback
        }
    }

    // Published UI state
    @Published private(set) var connected = false
    @Published private(set) var codeExpired = false
    @Published private(set) var changeTick = 0

    let myUid: String

    private let defaults: UserDefaults
    private var mqtt: CocoaMQTT?
    private var started = false
    private var connecting = false
    private var uriIndex = 0
    private var tickTimer: Timer?
    private var reconnectWork: DispatchWorkItem?
    private var connectWork: DispatchWorkItem?
    private var initialSyncUntil: Int64 = 0

    private var requestMap: [String: SocialFriendRequest] = [:]
    private var friendMap: [String: SocialFriend] = [:]
    private var myGroupIds: Set<String> = []
    private var groupDocs: [String: SocialGroup] = [:]
    private var allEvents: [String: SocialEvent] = [:]
    private var knownEventIds: Set<String> = []
    private var rsvpMaps: [String: [String: SocialRsvp]] = [:]
    private var checkinMaps: [String: [String: Checkin]] = [:]
    private var dmMessages: [String: [SocialDirectMessage]] = [:]
    private var groupMessages: [String: [SocialGroupMessage]] = [:]
    private var seenMessageIds: Set<String> = []
    private var deletedMessageIds: Set<String> = []
    private var eventWindowNotified: Set<String> = []
    private var notifiedCheckins: Set<String> = []
    private var localInside: [String: Bool] = [:]
    private var pendingLookups: [String: PendingLookup] = [:]

    private(set) var lastLat: Double?
    private(set) var lastLng: Double?

    override init() {
        let suite = UserDefaults(suiteName: AppPrefs.suiteName) ?? .standard
        defaults = suite
        let stored = suite.string(forKey: Self.uidKey) ?? ""
        if stored.isEmpty {
            let generated = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
            suite.set(generated, forKey: Self.uidKey)
            myUid = generated
        } else {
            myUid = stored
        }
        super.init()
        loadDeletedMessageIds()
        loadStoredMessages()
    }

    // MARK: - Lifecycle

    func start() {
        if Thread.isMainThread {
            startOnMain()
        } else {
            DispatchQueue.main.async { [weak self] in
                self?.startOnMain()
            }
        }
    }

    private func startOnMain() {
        guard !started else { return }
        started = true
        startTickTimer()
        runTick()
        connectAsync()
    }

    func stop() {
        if Thread.isMainThread {
            stopOnMain()
        } else {
            DispatchQueue.main.async { [weak self] in
                self?.stopOnMain()
            }
        }
    }

    private func stopOnMain() {
        guard started || mqtt != nil || connected || connecting else { return }
        started = false
        connecting = false
        tickTimer?.invalidate()
        tickTimer = nil
        reconnectWork?.cancel()
        reconnectWork = nil
        connectWork?.cancel()
        connectWork = nil
        cleanupClient()
        if connected {
            connected = false
            notifyChanged()
        }
    }

    /// Re-reads messages persisted by a background refresh while the main
    /// client was suspended, so the chat list is current when the app returns.
    func reloadStoredMessages() {
        let work = { [weak self] in
            guard let self = self else { return }
            self.loadDeletedMessageIds()
            self.dmMessages.removeAll()
            self.groupMessages.removeAll()
            self.seenMessageIds.removeAll()
            self.loadStoredMessages()
            self.notifyChanged()
        }
        if Thread.isMainThread {
            work()
        } else {
            DispatchQueue.main.async(execute: work)
        }
    }

    private func startTickTimer() {
        tickTimer?.invalidate()
        let timer = Timer(timeInterval: 5.0, repeats: true) { [weak self] _ in
            self?.runTick()
        }
        RunLoop.main.add(timer, forMode: .common)
        tickTimer = timer
    }

    private func connectAsync() {
        guard started, !connected, !connecting else { return }
        connecting = true
        reconnectWork?.cancel()
        reconnectWork = nil
        cleanupClient()
        let host = Self.brokerHosts[uriIndex % Self.brokerHosts.count]
        let clientId = "zj-social-ios-" + shortUid() + "-" + String(Int.random(in: 1000...9999))
        let client = CocoaMQTT(clientID: clientId, host: host, port: 8883)
        client.enableSSL = true
        client.backgroundOnSocket = false
        client.cleanSession = true
        client.autoReconnect = false
        client.keepAlive = 30
        client.delegate = self
        mqtt = client

        let timeout = DispatchWorkItem { [weak self, weak client] in
            guard let self = self, let client = client, self.mqtt === client, !self.connected else { return }
            self.failConnection(client)
        }
        connectWork = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + 8.0, execute: timeout)

        if !client.connect() {
            DispatchQueue.main.async { [weak self, weak client] in
                guard let self = self, let client = client, self.mqtt === client else { return }
                self.failConnection(client)
            }
        }
    }

    private func cleanupClient() {
        connectWork?.cancel()
        connectWork = nil
        let old = mqtt
        mqtt = nil
        old?.delegate = nil
        old?.autoReconnect = false
        old?.disconnect()
    }

    private func failConnection(_ client: CocoaMQTT) {
        guard mqtt === client else { return }
        connecting = false
        connected = false
        cleanupClient()
        uriIndex += 1
        notifyChanged()
        scheduleReconnect(4.0)
    }

    private func scheduleReconnect(_ delay: Double) {
        guard started else { return }
        reconnectWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.reconnectWork = nil
            self?.connectAsync()
        }
        reconnectWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func shortUid() -> String {
        return myUid.count <= 8 ? myUid : String(myUid.prefix(8))
    }

    private func subscribeAll(_ client: CocoaMQTT) {
        let topics = [
            Self.root + "request/" + myUid + "/+",
            Self.root + "friend/" + myUid + "/+",
            Self.root + "mygroups/" + myUid + "/+",
            Self.root + "dmto/" + myUid,
            Self.root + "groupchat/+",
            Self.root + "group/+",
            Self.root + "event/+/+",
            Self.root + "rsvp/+/+/+",
            Self.root + "checkin/+/+/+",
            Self.root + "dmdelete/" + myUid + "/+",
            Self.root + "groupdelete/+/+",
            Self.root + "dmto/" + myUid + "/+"
        ]
        for topic in topics {
            _ = client.subscribe(topic, qos: .qos1)
        }
    }

    @discardableResult
    private func publishJson(_ topic: String, _ object: [String: Any], retained: Bool) -> Bool {
        guard let client = mqtt, connected else { return false }
        let packetId = client.publish(topic, withString: JSON.encode(object), qos: .qos1, retained: retained)
        return packetId >= 0
    }

    @discardableResult
    private func publishClear(_ topic: String, retained: Bool) -> Bool {
        guard let client = mqtt, connected else { return false }
        let packetId = client.publish(topic, withString: "", qos: .qos1, retained: retained)
        return packetId >= 0
    }

    // MARK: - CocoaMQTTDelegate

    func mqtt(_ mqtt: CocoaMQTT, didConnectAck ack: CocoaMQTTConnAck) {
        DispatchQueue.main.async { [weak self, weak mqtt] in
            guard let self = self, let mqtt = mqtt, self.mqtt === mqtt else { return }
            if ack == .accept {
                self.connecting = false
                self.connected = true
                self.uriIndex = 0
                self.connectWork?.cancel()
                self.connectWork = nil
                self.initialSyncUntil = AppTime.wallMs() + 4000
                self.subscribeAll(mqtt)
                self.republishActiveCode()
                self.notifyChanged()
            } else {
                self.failConnection(mqtt)
            }
        }
    }

    func mqtt(_ mqtt: CocoaMQTT, didPublishMessage message: CocoaMQTTMessage, id: UInt16) {}

    func mqtt(_ mqtt: CocoaMQTT, didPublishAck id: UInt16) {}

    func mqtt(_ mqtt: CocoaMQTT, didReceiveMessage message: CocoaMQTTMessage, id: UInt16) {
        let topic = message.topic
        let text = message.string ?? ""
        DispatchQueue.main.async { [weak self, weak mqtt] in
            guard let self = self, let mqtt = mqtt, self.mqtt === mqtt else { return }
            self.handleMessage(topic, text)
        }
    }

    func mqtt(_ mqtt: CocoaMQTT, didSubscribeTopics success: NSDictionary, failed: [String]) {}

    func mqtt(_ mqtt: CocoaMQTT, didUnsubscribeTopics topics: [String]) {}

    func mqttDidPing(_ mqtt: CocoaMQTT) {}

    func mqttDidReceivePong(_ mqtt: CocoaMQTT) {}

    func mqttDidDisconnect(_ mqtt: CocoaMQTT, withError err: Error?) {
        DispatchQueue.main.async { [weak self, weak mqtt] in
            guard let self = self, let mqtt = mqtt, self.mqtt === mqtt else { return }
            self.connecting = false
            self.connected = false
            self.cleanupClient()
            self.notifyChanged()
            self.scheduleReconnect(4.0)
        }
    }

    // MARK: - Identity / preferences

    var myName: String {
        let raw = AppPrefs.playerName
        let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.isEmpty ? "Player" : clean
    }

    private func notifyChanged() {
        if Thread.isMainThread {
            changeTick &+= 1
        } else {
            DispatchQueue.main.async { [weak self] in
                self?.changeTick &+= 1
            }
        }
    }

    private func normalizedName(_ value: String, fallback: String = "Player") -> String {
        return value.isEmpty ? fallback : value
    }

    // MARK: - Friend code

    var friendCodeExpiresAt: Int64 {
        guard let number = defaults.object(forKey: Self.codeExpiresKey) as? NSNumber else { return 0 }
        return number.int64Value
    }

    var friendCode: String {
        let expires = friendCodeExpiresAt
        let code = defaults.string(forKey: Self.codeKey) ?? ""
        if code.isEmpty || expires <= AppTime.wallMs() { return "" }
        return code
    }

    @discardableResult
    func createFriendCode(force: Bool) -> String {
        let now = AppTime.wallMs()
        let existing = defaults.string(forKey: Self.codeKey) ?? ""
        let existingExpires = friendCodeExpiresAt
        if !force && !existing.isEmpty && existingExpires > now {
            return existing
        }
        if !existing.isEmpty {
            clearRetainedCode(existing)
        }
        let code = Self.randomCode()
        let expiresAt = now + Self.codeTTLMs
        defaults.set(code, forKey: Self.codeKey)
        defaults.set(NSNumber(value: expiresAt), forKey: Self.codeExpiresKey)
        codeExpired = false
        publishCodeDocument(code, expiresAt: expiresAt)
        notifyChanged()
        return code
    }

    private func publishCodeDocument(_ code: String, expiresAt: Int64) {
        publishJson(Self.root + "code/" + code, [
            "uid": myUid,
            "name": myName,
            "expiresAt": expiresAt,
            "ts": AppTime.wallMs()
        ], retained: true)
    }

    private func clearRetainedCode(_ code: String) {
        publishClear(Self.root + "code/" + code, retained: true)
    }

    private func republishActiveCode() {
        let now = AppTime.wallMs()
        let code = defaults.string(forKey: Self.codeKey) ?? ""
        let expires = friendCodeExpiresAt
        if !code.isEmpty && expires > now {
            publishCodeDocument(code, expiresAt: expires)
        }
    }

    private static func randomCode() -> String {
        var result = ""
        for _ in 0..<codeLength {
            result.append(codeAlphabet[Int.random(in: 0..<codeAlphabet.count)])
        }
        return result
    }

    static func normalizeCode(_ raw: String?) -> String {
        guard let raw = raw else { return "" }
        let upper = raw.uppercased(with: Locale(identifier: "en_US_POSIX"))
        var result = ""
        for scalar in upper.unicodeScalars {
            let value = scalar.value
            if (value >= 65 && value <= 90) || (value >= 48 && value <= 57) {
                if let converted = UnicodeScalar(value) {
                    result.append(Character(converted))
                }
            }
        }
        return result
    }

    // MARK: - Lookup & friend requests

    func lookupAndRequest(rawCode: String, callback: @escaping (Int, String?) -> Void) {
        let code = Self.normalizeCode(rawCode)
        if code.count != Self.codeLength {
            callback(Self.lookupInvalid, nil)
            return
        }
        guard connected else {
            callback(Self.lookupNetwork, nil)
            return
        }
        if let old = pendingLookups.removeValue(forKey: code) {
            old.timeout?.cancel()
        }
        let pending = PendingLookup(code: code, callback: callback)
        pendingLookups[code] = pending
        let topic = Self.root + "code/" + code
        if let client = mqtt {
            _ = client.subscribe(topic, qos: .qos1)
        }
        let timeout = DispatchWorkItem { [weak self] in
            self?.finishLookupTimeout(code)
        }
        pending.timeout = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.lookupTimeout, execute: timeout)
    }

    private func finishLookupTimeout(_ code: String) {
        guard let pending = pendingLookups.removeValue(forKey: code) else { return }
        pending.timeout?.cancel()
        unsubscribeLookup(code)
        pending.callback(Self.lookupNotFound, nil)
    }

    private func unsubscribeLookup(_ code: String) {
        guard let client = mqtt, connected else { return }
        _ = client.unsubscribe(Self.root + "code/" + code)
    }

    private func handleLookupMessage(_ code: String, _ payload: String) {
        guard let pending = pendingLookups.removeValue(forKey: code) else { return }
        pending.timeout?.cancel()
        unsubscribeLookup(code)
        let trimmed = payload.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            pending.callback(Self.lookupNotFound, nil)
            return
        }
        guard let o = JSON.decode(payload) else {
            pending.callback(Self.lookupNotFound, nil)
            return
        }
        let expires = o.int64("expiresAt", 0)
        let now = AppTime.wallMs()
        if expires <= now {
            publishClear(Self.root + "code/" + code, retained: true)
            pending.callback(Self.lookupExpired, nil)
            return
        }
        let targetUid = o.str("uid", "")
        let targetName = normalizedName(o.str("name", "Player"))
        if targetUid.isEmpty {
            pending.callback(Self.lookupNotFound, nil)
            return
        }
        if targetUid == myUid {
            pending.callback(Self.lookupSelf, nil)
            return
        }
        publishJson(Self.root + "request/" + targetUid + "/" + myUid, [
            "fromUid": myUid,
            "fromName": myName,
            "toUid": targetUid,
            "ts": now
        ], retained: true)
        pending.callback(Self.lookupOK, targetName)
    }

    var requests: [SocialFriendRequest] {
        return requestMap.values.sorted {
            if $0.ts != $1.ts { return $0.ts > $1.ts }
            return $0.uid < $1.uid
        }
    }

    var friends: [SocialFriend] {
        return friendMap.values.sorted {
            let left = $0.name.lowercased()
            let right = $1.name.lowercased()
            if left != right { return left < right }
            return $0.uid < $1.uid
        }
    }

    func friend(withUid uid: String) -> SocialFriend? {
        return friendMap[uid]
    }

    func acceptRequest(_ request: SocialFriendRequest) {
        let now = AppTime.wallMs()
        publishJson(Self.root + "friend/" + myUid + "/" + request.uid, [
            "uid": myUid,
            "friendUid": request.uid,
            "name": request.name,
            "ts": now
        ], retained: true)
        publishJson(Self.root + "friend/" + request.uid + "/" + myUid, [
            "uid": request.uid,
            "friendUid": myUid,
            "name": myName,
            "ts": now
        ], retained: true)
        publishClear(Self.root + "request/" + myUid + "/" + request.uid, retained: true)
        requestMap.removeValue(forKey: request.uid)
        friendMap[request.uid] = SocialFriend(uid: request.uid,
                                              name: normalizedName(request.name))
        notifyChanged()
    }

    func declineRequest(_ request: SocialFriendRequest) {
        publishClear(Self.root + "request/" + myUid + "/" + request.uid, retained: true)
        requestMap.removeValue(forKey: request.uid)
        notifyChanged()
    }

    func removeFriend(_ friend: SocialFriend) {
        publishClear(Self.root + "friend/" + myUid + "/" + friend.uid, retained: true)
        publishClear(Self.root + "friend/" + friend.uid + "/" + myUid, retained: true)
        friendMap.removeValue(forKey: friend.uid)
        notifyChanged()
    }

    // MARK: - Groups

    var groups: [SocialGroup] {
        var list: [SocialGroup] = []
        for gid in myGroupIds {
            if let group = groupDocs[gid] {
                list.append(group)
            }
        }
        return list.sorted {
            let left = $0.name.lowercased()
            let right = $1.name.lowercased()
            if left != right { return left < right }
            return $0.gid < $1.gid
        }
    }

    func group(withGid gid: String) -> SocialGroup? {
        return myGroupIds.contains(gid) ? groupDocs[gid] : nil
    }

    func groupName(_ gid: String) -> String {
        return groupDocs[gid]?.name ?? ""
    }

    @discardableResult
    func createGroup(name rawName: String, selectedFriends: [SocialFriend]) -> SocialGroup? {
        var clean = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.isEmpty { return nil }
        if clean.count > 40 { clean = String(clean.prefix(40)) }
        let gid = "g" + Self.randomHex(12)
        var members: [SocialMember] = []
        var seen = Set<String>()
        members.append(SocialMember(uid: myUid, name: myName))
        seen.insert(myUid)
        for friend in selectedFriends where seen.insert(friend.uid).inserted {
            members.append(SocialMember(uid: friend.uid, name: normalizedName(friend.name)))
        }
        let group = SocialGroup(gid: gid, name: clean, ownerUid: myUid, members: members)
        groupDocs[gid] = group
        myGroupIds.insert(gid)
        publishGroupDoc(group)
        for member in members {
            publishGroupMarker(member.uid, gid: gid, present: true)
        }
        notifyChanged()
        return group
    }

    private func publishGroupDoc(_ group: SocialGroup) {
        let memberArray: [[String: Any]] = group.members.map {
            ["uid": $0.uid, "name": $0.name]
        }
        publishJson(Self.root + "group/" + group.gid, [
            "gid": group.gid,
            "name": group.name,
            "ownerUid": group.ownerUid,
            "ownerName": myName,
            "members": memberArray,
            "updatedAt": AppTime.wallMs()
        ], retained: true)
    }

    private func publishGroupMarker(_ uid: String, gid: String, present: Bool) {
        let topic = Self.root + "mygroups/" + uid + "/" + gid
        if !present {
            publishClear(topic, retained: true)
            return
        }
        publishJson(topic, [
            "uid": uid,
            "gid": gid,
            "ts": AppTime.wallMs()
        ], retained: true)
    }

    func addGroupMember(_ group: SocialGroup, friend: SocialFriend) {
        if group.members.contains(where: { $0.uid == friend.uid }) { return }
        var members = group.members
        members.append(SocialMember(uid: friend.uid, name: normalizedName(friend.name)))
        let updated = SocialGroup(gid: group.gid, name: group.name,
                                  ownerUid: group.ownerUid, members: members)
        groupDocs[group.gid] = updated
        publishGroupDoc(updated)
        publishGroupMarker(friend.uid, gid: group.gid, present: true)
        notifyChanged()
    }

    func leaveGroup(_ group: SocialGroup) {
        if group.ownerUid == myUid {
            deleteGroup(group)
            return
        }
        let remaining = group.members.filter { $0.uid != myUid }
        if !remaining.isEmpty {
            let updated = SocialGroup(gid: group.gid, name: group.name,
                                      ownerUid: group.ownerUid, members: remaining)
            groupDocs[group.gid] = updated
            publishGroupDoc(updated)
        }
        publishGroupMarker(myUid, gid: group.gid, present: false)
        myGroupIds.remove(group.gid)
        groupDocs.removeValue(forKey: group.gid)
        clearLocalGroupData(group.gid)
        notifyChanged()
    }

    func deleteGroup(_ group: SocialGroup) {
        publishClear(Self.root + "group/" + group.gid, retained: true)
        for member in group.members {
            publishGroupMarker(member.uid, gid: group.gid, present: false)
        }
        publishGroupMarker(myUid, gid: group.gid, present: false)
        myGroupIds.remove(group.gid)
        groupDocs.removeValue(forKey: group.gid)
        clearLocalGroupData(group.gid)
        notifyChanged()
    }

    private func clearLocalGroupData(_ gid: String) {
        let keys = allEvents.values.filter { $0.gid == gid }.map { $0.key }
        for key in keys {
            allEvents.removeValue(forKey: key)
            knownEventIds.remove(key)
            rsvpMaps.removeValue(forKey: key)
            checkinMaps.removeValue(forKey: key)
            eventWindowNotified.remove(key)
            localInside.removeValue(forKey: key)
            notifiedCheckins = Set(notifiedCheckins.filter { !$0.hasPrefix(key + "/") })
        }
        groupMessages.removeValue(forKey: gid)
        persistGroupMessages(gid)
    }

    // MARK: - Messages & mutes

    func threadId(for otherUid: String) -> String {
        return myUid <= otherUid
            ? "dm_" + myUid + "_" + otherUid
            : "dm_" + otherUid + "_" + myUid
    }

    private func threadIdWith(_ uidA: String, _ uidB: String) -> String {
        return uidA <= uidB
            ? "dm_" + uidA + "_" + uidB
            : "dm_" + uidB + "_" + uidA
    }

    func directMessages(threadId: String) -> [SocialDirectMessage] {
        // Retained offline messages can arrive in any broker order; sort by
        // timestamp while keeping insertion order for equal timestamps.
        let list = dmMessages[threadId] ?? []
        return list.enumerated().sorted { left, right in
            if left.element.ts != right.element.ts {
                return left.element.ts < right.element.ts
            }
            return left.offset < right.offset
        }.map { $0.element }
    }

    @discardableResult
    func sendDM(to friendUid: String, rawText: String) -> Bool {
        let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        if friendUid.isEmpty || text.isEmpty || !connected { return false }
        let now = AppTime.wallMs()
        let thread = threadId(for: friendUid)
        let id = "m" + Self.randomHex(12)
        let message = SocialDirectMessage(id: id, threadId: thread, fromUid: myUid,
                                          fromName: myName, toUid: friendUid,
                                          text: text, ts: now)
        let payload: [String: Any] = [
            "id": id,
            "threadId": thread,
            "fromUid": myUid,
            "fromName": myName,
            "toUid": friendUid,
            "text": text,
            "ts": now
        ]
        if !publishJson(Self.root + "dmto/" + friendUid + "/" + id,
                        payload, retained: true) {
            return false
        }
        // Legacy live topic keeps older app versions working while online.
        publishJson(Self.root + "dmto/" + friendUid, payload, retained: false)
        seenMessageIds.insert(id)
        dmMessages[thread, default: []].append(message)
        persistDirectMessages(thread)
        notifyChanged()
        return true
    }

    func messages(forGroup gid: String) -> [SocialGroupMessage] {
        return groupMessages[gid] ?? []
    }

    @discardableResult
    func sendGroupMessage(gid: String, rawText: String) -> Bool {
        let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        if gid.isEmpty || text.isEmpty || !connected || !myGroupIds.contains(gid) {
            return false
        }
        let now = AppTime.wallMs()
        let id = "m" + Self.randomHex(12)
        let message = SocialGroupMessage(id: id, gid: gid, fromUid: myUid,
                                         fromName: myName, text: text, ts: now)
        publishJson(Self.root + "groupchat/" + gid, [
            "id": id,
            "gid": gid,
            "fromUid": myUid,
            "fromName": myName,
            "text": text,
            "ts": now
        ], retained: false)
        seenMessageIds.insert(id)
        groupMessages[gid, default: []].append(message)
        persistGroupMessages(gid)
        notifyChanged()
        return true
    }

    @discardableResult
    func deleteDirectMessage(friendUid: String, messageId: String, forEveryone: Bool) -> Bool {
        if friendUid.isEmpty || messageId.isEmpty { return false }
        let thread = threadId(for: friendUid)
        guard let list = dmMessages[thread],
              let target = list.first(where: { $0.id == messageId }) else {
            return false
        }
        if forEveryone {
            if target.fromUid != myUid || !connected { return false }
            let ok = publishJson(Self.root + "dmdelete/" + friendUid + "/" + target.id, [
                "id": target.id,
                "threadId": thread,
                "fromUid": target.fromUid,
                "fromName": target.fromName,
                "toUid": friendUid,
                "deletedBy": myUid,
                "ts": AppTime.wallMs()
            ], retained: true)
            if !ok { return false }
            // Remove the retained mailbox copy so an offline recipient never
            // receives a message that was deleted for everyone.
            publishClear(Self.root + "dmto/" + friendUid + "/" + target.id, retained: true)
        }
        deletedMessageIds.insert(target.id)
        persistDeletedMessageIds()
        let updated = list.filter { $0.id != target.id }
        if updated.isEmpty {
            dmMessages.removeValue(forKey: thread)
        } else {
            dmMessages[thread] = updated
        }
        persistDirectMessages(thread)
        notifyChanged()
        return true
    }

    @discardableResult
    func deleteGroupMessage(gid: String, messageId: String, forEveryone: Bool) -> Bool {
        if gid.isEmpty || messageId.isEmpty { return false }
        guard let list = groupMessages[gid],
              let target = list.first(where: { $0.id == messageId }) else {
            return false
        }
        if forEveryone {
            if target.fromUid != myUid || !connected || !myGroupIds.contains(gid) {
                return false
            }
            let ok = publishJson(Self.root + "groupdelete/" + gid + "/" + target.id, [
                "id": target.id,
                "gid": gid,
                "fromUid": target.fromUid,
                "fromName": target.fromName,
                "deletedBy": myUid,
                "ts": AppTime.wallMs()
            ], retained: true)
            if !ok { return false }
        }
        deletedMessageIds.insert(target.id)
        persistDeletedMessageIds()
        let updated = list.filter { $0.id != target.id }
        if updated.isEmpty {
            groupMessages.removeValue(forKey: gid)
        } else {
            groupMessages[gid] = updated
        }
        persistGroupMessages(gid)
        notifyChanged()
        return true
    }

    func isDMMuted(threadId: String) -> Bool {
        return defaults.bool(forKey: "social_mute_dm_" + threadId)
    }

    func setDMMuted(threadId: String, muted: Bool) {
        defaults.set(muted, forKey: "social_mute_dm_" + threadId)
        notifyChanged()
    }

    func isGroupMuted(_ gid: String) -> Bool {
        return defaults.bool(forKey: "social_mute_group_" + gid)
    }

    func setGroupMuted(_ gid: String, muted: Bool) {
        defaults.set(muted, forKey: "social_mute_group_" + gid)
        notifyChanged()
    }

    // MARK: - Chat history persistence & deletion

    private func loadStoredMessages() {
        let all = defaults.dictionaryRepresentation()
        for (key, value) in all {
            guard let json = value as? String else { continue }
            if key.hasPrefix(Self.dmMessagesKeyPrefix) {
                let threadId = String(key.dropFirst(Self.dmMessagesKeyPrefix.count))
                guard let array = Self.decodeObjectArray(json) else { continue }
                var list: [SocialDirectMessage] = []
                for o in array {
                    let id = (o["id"] as? String) ?? ""
                    let fromUid = (o["fromUid"] as? String) ?? ""
                    let text = (o["text"] as? String) ?? ""
                    if id.isEmpty || fromUid.isEmpty || text.isEmpty
                        || deletedMessageIds.contains(id) {
                        continue
                    }
                    let fromName = (o["fromName"] as? String) ?? "Player"
                    let toUid = (o["toUid"] as? String) ?? ""
                    let ts = (o["ts"] as? NSNumber)?.int64Value ?? 0
                    list.append(SocialDirectMessage(id: id, threadId: threadId,
                                                    fromUid: fromUid, fromName: fromName,
                                                    toUid: toUid, text: text, ts: ts))
                    seenMessageIds.insert(id)
                }
                if !list.isEmpty {
                    dmMessages[threadId] = list
                }
            } else if key.hasPrefix(Self.groupMessagesKeyPrefix) {
                let gid = String(key.dropFirst(Self.groupMessagesKeyPrefix.count))
                guard let array = Self.decodeObjectArray(json) else { continue }
                var list: [SocialGroupMessage] = []
                for o in array {
                    let id = (o["id"] as? String) ?? ""
                    let fromUid = (o["fromUid"] as? String) ?? ""
                    let text = (o["text"] as? String) ?? ""
                    if id.isEmpty || fromUid.isEmpty || text.isEmpty
                        || deletedMessageIds.contains(id) {
                        continue
                    }
                    let fromName = (o["fromName"] as? String) ?? "Player"
                    let ts = (o["ts"] as? NSNumber)?.int64Value ?? 0
                    list.append(SocialGroupMessage(id: id, gid: gid, fromUid: fromUid,
                                                   fromName: fromName, text: text, ts: ts))
                    seenMessageIds.insert(id)
                }
                if !list.isEmpty {
                    groupMessages[gid] = list
                }
            }
        }
    }

    private static func decodeObjectArray(_ json: String) -> [[String: Any]]? {
        guard let data = json.data(using: .utf8) else { return nil }
        guard let raw = try? JSONSerialization.jsonObject(with: data, options: []),
              let array = raw as? [[String: Any]] else { return nil }
        return array
    }

    private func persistDirectMessages(_ threadId: String) {
        guard let list = dmMessages[threadId], !list.isEmpty else {
            defaults.removeObject(forKey: Self.dmMessagesKeyPrefix + threadId)
            return
        }
        let array: [[String: Any]] = list.map { message in
            [
                "id": message.id,
                "threadId": message.threadId,
                "fromUid": message.fromUid,
                "fromName": message.fromName,
                "toUid": message.toUid,
                "text": message.text,
                "ts": message.ts
            ]
        }
        if let data = try? JSONSerialization.data(withJSONObject: array, options: []),
           let json = String(data: data, encoding: .utf8) {
            defaults.set(json, forKey: Self.dmMessagesKeyPrefix + threadId)
        }
    }

    private func persistGroupMessages(_ gid: String) {
        guard let list = groupMessages[gid], !list.isEmpty else {
            defaults.removeObject(forKey: Self.groupMessagesKeyPrefix + gid)
            return
        }
        let array: [[String: Any]] = list.map { message in
            [
                "id": message.id,
                "gid": message.gid,
                "fromUid": message.fromUid,
                "fromName": message.fromName,
                "text": message.text,
                "ts": message.ts
            ]
        }
        if let data = try? JSONSerialization.data(withJSONObject: array, options: []),
           let json = String(data: data, encoding: .utf8) {
            defaults.set(json, forKey: Self.groupMessagesKeyPrefix + gid)
        }
    }

    private func loadDeletedMessageIds() {
        deletedMessageIds = Set(defaults.stringArray(forKey: Self.deletedMessageIdsKey) ?? [])
    }

    private func persistDeletedMessageIds() {
        defaults.set(Array(deletedMessageIds), forKey: Self.deletedMessageIdsKey)
    }

    private func removeDirectMessageById(_ id: String, ownerUid: String, threadHint: String) -> Bool {
        var threads: [String] = []
        if !threadHint.isEmpty && dmMessages[threadHint] != nil {
            threads.append(threadHint)
        } else {
            threads = Array(dmMessages.keys)
        }
        for thread in threads {
            guard let list = dmMessages[thread] else { continue }
            var removed = false
            let updated = list.filter { message in
                let matches = message.id == id
                    && (ownerUid.isEmpty || ownerUid == message.fromUid)
                if matches { removed = true }
                return !matches
            }
            if removed {
                if updated.isEmpty {
                    dmMessages.removeValue(forKey: thread)
                } else {
                    dmMessages[thread] = updated
                }
                persistDirectMessages(thread)
                return true
            }
        }
        return false
    }

    private func removeGroupMessageById(_ id: String, gid: String, ownerUid: String) -> Bool {
        guard let list = groupMessages[gid] else { return false }
        var removed = false
        let updated = list.filter { message in
            let matches = message.id == id
                && (ownerUid.isEmpty || ownerUid == message.fromUid)
            if matches { removed = true }
            return !matches
        }
        if !removed { return false }
        if updated.isEmpty {
            groupMessages.removeValue(forKey: gid)
        } else {
            groupMessages[gid] = updated
        }
        persistGroupMessages(gid)
        return true
    }

    // MARK: - Events & RSVP

    var events: [SocialEvent] {
        let now = AppTime.wallMs()
        return allEvents.values.filter {
            myGroupIds.contains($0.gid) && now <= $0.startsAt + Self.eventDeleteAfterMs
        }.sorted {
            if $0.startsAt != $1.startsAt { return $0.startsAt < $1.startsAt }
            return $0.id < $1.id
        }
    }

    func events(forGroup gid: String) -> [SocialEvent] {
        return events.filter { $0.gid == gid }
    }

    @discardableResult
    func createEvent(gid: String, rawTitle: String, startsAt: Int64,
                     lat: Double, lng: Double, radiusMeters: Int) -> SocialEvent? {
        var title = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if gid.isEmpty || !myGroupIds.contains(gid) || title.isEmpty || !connected {
            return nil
        }
        if title.count > 60 { title = String(title.prefix(60)) }
        let radius = max(30, min(5000, radiusMeters))
        let id = "e" + Self.randomHex(10)
        let now = AppTime.wallMs()
        let event = SocialEvent(id: id, gid: gid, title: title, startsAt: startsAt,
                                lat: lat, lng: lng, radiusMeters: radius,
                                createdBy: myUid, createdByName: myName)
        publishJson(Self.root + "event/" + gid + "/" + id, [
            "id": id,
            "gid": gid,
            "title": title,
            "startsAt": startsAt,
            "lat": lat,
            "lng": lng,
            "radiusMeters": radius,
            "createdBy": myUid,
            "createdByName": myName,
            "createdAt": now
        ], retained: true)
        allEvents[event.key] = event
        knownEventIds.insert(event.key)
        notifyChanged()
        return event
    }

    func deleteEvent(_ event: SocialEvent) {
        let key = event.key
        clearEventDocuments(event, key: key)
        allEvents.removeValue(forKey: key)
        knownEventIds.remove(key)
        rsvpMaps.removeValue(forKey: key)
        checkinMaps.removeValue(forKey: key)
        eventWindowNotified.remove(key)
        localInside.removeValue(forKey: key)
        notifiedCheckins = Set(notifiedCheckins.filter { !$0.hasPrefix(key + "/") })
        notifyChanged()
    }

    private func clearEventDocuments(_ event: SocialEvent, key: String) {
        publishClear(Self.root + "event/" + event.gid + "/" + event.id, retained: true)
        if let eventRsvps = rsvpMaps[key] {
            for uid in eventRsvps.keys {
                publishClear(Self.root + "rsvp/" + event.gid + "/" + event.id + "/" + uid,
                             retained: true)
            }
        }
        if let eventCheckins = checkinMaps[key] {
            for uid in eventCheckins.keys {
                publishClear(Self.root + "checkin/" + event.gid + "/" + event.id + "/" + uid,
                             retained: true)
            }
        }
    }

    func rsvps(for event: SocialEvent) -> [SocialRsvp] {
        guard let map = rsvpMaps[event.key] else { return [] }
        return map.values.sorted {
            if $0.attending != $1.attending { return $0.attending }
            let left = $0.name.lowercased()
            let right = $1.name.lowercased()
            if left != right { return left < right }
            return $0.uid < $1.uid
        }
    }

    func myRsvp(for event: SocialEvent) -> SocialRsvp? {
        return rsvpMaps[event.key]?[myUid]
    }

    func setRsvp(for event: SocialEvent, attending: Bool) {
        guard connected else { return }
        let now = AppTime.wallMs()
        let key = event.key
        let rsvp = SocialRsvp(uid: myUid, name: myName, attending: attending, ts: now)
        rsvpMaps[key, default: [:]][myUid] = rsvp
        publishJson(Self.root + "rsvp/" + event.gid + "/" + event.id + "/" + myUid, [
            "uid": myUid,
            "name": myName,
            "attending": attending,
            "ts": now
        ], retained: true)
        notifyChanged()
    }

    // MARK: - Location & geofence

    func updateLocation(lat: Double, lng: Double) {
        if Thread.isMainThread {
            lastLat = lat
            lastLng = lng
        } else {
            DispatchQueue.main.async { [weak self] in
                self?.lastLat = lat
                self?.lastLng = lng
            }
        }
    }

    var hasLocation: Bool {
        return lastLat != nil && lastLng != nil
    }

    private func runTick() {
        let now = AppTime.wallMs()
        let code = defaults.string(forKey: Self.codeKey) ?? ""
        let expires = friendCodeExpiresAt
        if !code.isEmpty && expires <= now {
            clearRetainedCode(code)
            defaults.removeObject(forKey: Self.codeKey)
            defaults.removeObject(forKey: Self.codeExpiresKey)
            codeExpired = true
            notifyChanged()
        }
        let eventsSnapshot = Array(allEvents.values)
        var changed = false
        for event in eventsSnapshot {
            let key = event.key
            let windowStart = event.startsAt - Self.eventWindowBeforeMs
            let deleteAt = event.startsAt + Self.eventDeleteAfterMs
            if now > deleteAt {
                clearEventDocuments(event, key: key)
                allEvents.removeValue(forKey: key)
                knownEventIds.remove(key)
                rsvpMaps.removeValue(forKey: key)
                checkinMaps.removeValue(forKey: key)
                eventWindowNotified.remove(key)
                localInside.removeValue(forKey: key)
                notifiedCheckins = Set(notifiedCheckins.filter { !$0.hasPrefix(key + "/") })
                changed = true
                continue
            }
            if !myGroupIds.contains(event.gid) { continue }
            if now >= windowStart && now <= deleteAt {
                if eventWindowNotified.insert(key).inserted {
                    changed = true
                    if !isInitialSync() && !isGroupMuted(event.gid) {
                        notifyEventWindow(event)
                    }
                }
                checkGeofence(event, key: key, now: now)
            }
        }
        if changed {
            notifyChanged()
        }
        if started && !connected && !connecting {
            scheduleReconnect(1.5)
        }
    }

    private func checkGeofence(_ event: SocialEvent, key: String, now: Int64) {
        guard let lat = lastLat, let lng = lastLng else { return }
        let distance = Geo.distance(lat, lng, event.lat, event.lng)
        let inside = distance <= max(1.0, Double(event.radiusMeters))
        let wasInside = localInside[key] ?? false
        if inside == wasInside { return }
        localInside[key] = inside
        publishJson(Self.root + "checkin/" + event.gid + "/" + event.id + "/" + myUid, [
            "uid": myUid,
            "name": myName,
            "gid": event.gid,
            "eventId": event.id,
            "inside": inside,
            "ts": now
        ], retained: true)
        if inside {
            notifiedCheckins.insert(key + "/" + myUid + "/" + String(now))
            if !isGroupMuted(event.gid) {
                AppNotifications.shared.post(
                    id: Self.notificationId(10000, key + myUid),
                    title: L10n.t("notif_event_enter_title"),
                    body: event.title)
            }
            notifyChanged()
        }
    }

    private func isInitialSync() -> Bool {
        return AppTime.wallMs() < initialSyncUntil
    }

    // MARK: - Message routing

    private func handleMessage(_ topic: String, _ payload: String) {
        guard topic.hasPrefix(Self.root) else { return }
        let rest = String(topic.dropFirst(Self.root.count))
        let parts = rest.split(separator: "/").map(String.init)
        if parts.count == 2 && parts[0] == "code" {
            handleLookupMessage(parts[1], payload)
            return
        }
        let empty = payload.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        var o: [String: Any]? = nil
        if !empty {
            guard let parsed = JSON.decode(payload) else { return }
            o = parsed
        }
        let now = AppTime.wallMs()
        var changed = false

        if parts.count == 3 && parts[0] == "request" {
            guard parts[1] == myUid else { return }
            let fromUid = parts[2]
            if empty {
                if requestMap.removeValue(forKey: fromUid) != nil { changed = true }
            } else if let o = o {
                let ts = o.int64("ts", now)
                let name = normalizedName(o.str("fromName", "Player"))
                requestMap[fromUid] = SocialFriendRequest(uid: fromUid, name: name, ts: ts)
                changed = true
            }
        } else if parts.count == 3 && parts[0] == "friend" {
            guard parts[1] == myUid else { return }
            let friendUid = parts[2]
            if empty {
                if friendMap.removeValue(forKey: friendUid) != nil { changed = true }
            } else if let o = o {
                let name = normalizedName(o.str("name", friendUid))
                friendMap[friendUid] = SocialFriend(uid: friendUid, name: name)
                requestMap.removeValue(forKey: friendUid)
                changed = true
            }
        } else if parts.count == 3 && parts[0] == "mygroups" {
            guard parts[1] == myUid else { return }
            let gid = parts[2]
            if empty {
                if myGroupIds.remove(gid) != nil {
                    clearLocalGroupData(gid)
                    changed = true
                }
            } else {
                if myGroupIds.insert(gid).inserted { changed = true }
            }
        } else if parts.count == 2 && parts[0] == "group" {
            let gid = parts[1]
            if empty {
                groupDocs.removeValue(forKey: gid)
                if myGroupIds.remove(gid) != nil {
                    publishGroupMarker(myUid, gid: gid, present: false)
                    clearLocalGroupData(gid)
                }
                changed = true
            } else if let o = o, let group = parseGroup(gid, o) {
                groupDocs[gid] = group
                changed = true
            }
        } else if parts.count == 3 && parts[0] == "dmdelete" {
            guard parts[1] == myUid, !empty, let o = o else { return }
            let messageId = parts[2]
            let ownerUid = o.str("fromUid", "")
            deletedMessageIds.insert(messageId)
            persistDeletedMessageIds()
            changed = removeDirectMessageById(messageId, ownerUid: ownerUid,
                                              threadHint: o.str("threadId", ""))
        } else if parts.count == 3 && parts[0] == "groupdelete" {
            guard !empty, let o = o else { return }
            let gid = parts[1]
            let messageId = parts[2]
            let ownerUid = o.str("fromUid", "")
            deletedMessageIds.insert(messageId)
            persistDeletedMessageIds()
            changed = removeGroupMessageById(messageId, gid: gid, ownerUid: ownerUid)
        } else if (parts.count == 2 || parts.count == 3) && parts[0] == "dmto" {
            guard parts[1] == myUid, !empty, let o = o else { return }
            // Every retained mailbox copy is acknowledged and cleared as soon
            // as it reaches the recipient, even when it is a duplicate.
            if parts.count == 3 {
                publishClear(topic, retained: true)
            }
            let fromUid = o.str("fromUid", "")
            let fromName = o.str("fromName", "Player")
            let toUid = o.str("toUid", myUid)
            let text = o.str("text", "")
            var threadId = o.str("threadId", "")
            if threadId.isEmpty {
                threadId = threadIdWith(fromUid, toUid)
            }
            let ts = o.int64("ts", now)
            var id = o.str("id", "")
            if id.isEmpty {
                id = "r" + String(ts) + fromUid
            }
            if o.boolean("deleted", false) {
                deletedMessageIds.insert(id)
                persistDeletedMessageIds()
                if removeDirectMessageById(id, ownerUid: fromUid, threadHint: threadId) {
                    changed = true
                }
                if changed { notifyChanged() }
                return
            }
            if seenMessageIds.contains(id) || deletedMessageIds.contains(id)
                || text.isEmpty || fromUid.isEmpty {
                return
            }
            seenMessageIds.insert(id)
            let message = SocialDirectMessage(id: id, threadId: threadId, fromUid: fromUid,
                                              fromName: fromName, toUid: toUid,
                                              text: text, ts: ts)
            dmMessages[threadId, default: []].append(message)
            persistDirectMessages(threadId)
            changed = true
            if fromUid != myUid && !isDMMuted(threadId: threadId) {
                AppNotifications.shared.post(
                    id: Self.notificationId(4000, threadId),
                    title: fromName,
                    body: text)
            }
        } else if parts.count == 2 && parts[0] == "groupchat" {
            guard !empty, let o = o else { return }
            let gid = parts[1]
            guard myGroupIds.contains(gid) else { return }
            let fromUid = o.str("fromUid", "")
            let fromName = o.str("fromName", "Player")
            let text = o.str("text", "")
            let ts = o.int64("ts", now)
            var id = o.str("id", "")
            if id.isEmpty { id = "r" + String(ts) + fromUid }
            if o.boolean("deleted", false) {
                deletedMessageIds.insert(id)
                persistDeletedMessageIds()
                if removeGroupMessageById(id, gid: gid, ownerUid: fromUid) {
                    changed = true
                }
                if changed { notifyChanged() }
                return
            }
            if seenMessageIds.contains(id) || deletedMessageIds.contains(id)
                || text.isEmpty || fromUid.isEmpty {
                return
            }
            seenMessageIds.insert(id)
            let message = SocialGroupMessage(id: id, gid: gid, fromUid: fromUid,
                                             fromName: fromName, text: text, ts: ts)
            groupMessages[gid, default: []].append(message)
            persistGroupMessages(gid)
            changed = true
            if fromUid != myUid && !isGroupMuted(gid) {
                let name = groupName(gid)
                let title = name.isEmpty ? fromName : name + " \u{00B7} " + fromName
                AppNotifications.shared.post(
                    id: Self.notificationId(5000, gid),
                    title: title,
                    body: text)
            }
        } else if parts.count == 3 && parts[0] == "event" {
            let gid = parts[1]
            let eventId = parts[2]
            let key = gid + "/" + eventId
            if empty {
                if allEvents.removeValue(forKey: key) != nil { changed = true }
                knownEventIds.remove(key)
                rsvpMaps.removeValue(forKey: key)
                checkinMaps.removeValue(forKey: key)
                eventWindowNotified.remove(key)
                localInside.removeValue(forKey: key)
                notifiedCheckins = Set(notifiedCheckins.filter { !$0.hasPrefix(key + "/") })
            } else if let o = o, let event = parseEvent(gid, eventId, o) {
                let isNew = knownEventIds.insert(key).inserted
                allEvents[key] = event
                changed = true
                if isNew && myGroupIds.contains(gid) && !isInitialSync()
                    && event.createdBy != myUid && !isGroupMuted(gid) {
                    AppNotifications.shared.post(
                        id: Self.notificationId(7000, key),
                        title: L10n.t("notif_event_new_title"),
                        body: L10n.t("notif_event_new_text", event.title, groupName(gid)))
                }
            }
        } else if parts.count == 4 && parts[0] == "rsvp" {
            let gid = parts[1]
            let eventId = parts[2]
            let uid = parts[3]
            let key = gid + "/" + eventId
            if empty {
                if var map = rsvpMaps[key], map.removeValue(forKey: uid) != nil {
                    rsvpMaps[key] = map
                    changed = true
                }
            } else if let o = o {
                let name = normalizedName(o.str("name", "Player"))
                let attending = o.boolean("attending", false)
                let ts = o.int64("ts", now)
                let rsvp = SocialRsvp(uid: uid, name: name, attending: attending, ts: ts)
                rsvpMaps[key, default: [:]][uid] = rsvp
                changed = true
            }
        } else if parts.count == 4 && parts[0] == "checkin" {
            let gid = parts[1]
            let eventId = parts[2]
            let uid = parts[3]
            let key = gid + "/" + eventId
            var map = checkinMaps[key] ?? [:]
            if empty {
                if map.removeValue(forKey: uid) != nil {
                    checkinMaps[key] = map
                    changed = true
                }
            } else if let o = o {
                let inside = o.boolean("inside", false)
                if !inside {
                    if map.removeValue(forKey: uid) != nil {
                        checkinMaps[key] = map
                        changed = true
                    }
                } else {
                    let name = o.str("name", "Player")
                    let ts = o.int64("ts", now)
                    map[uid] = Checkin(name: name, ts: ts)
                    checkinMaps[key] = map
                    changed = true
                    let ckey = key + "/" + uid + "/" + String(ts)
                    if uid != myUid && myGroupIds.contains(gid) && !isInitialSync()
                        && notifiedCheckins.insert(ckey).inserted && !isGroupMuted(gid) {
                        let title = allEvents[key]?.title ?? ""
                        AppNotifications.shared.post(
                            id: Self.notificationId(10000, key + uid + String(ts)),
                            title: L10n.t("notif_event_member_title", name),
                            body: L10n.t("notif_event_member_text", title))
                    }
                }
            }
        }
        if changed {
            notifyChanged()
        }
    }

    private func parseGroup(_ gid: String, _ o: [String: Any]) -> SocialGroup? {
        let name = o.str("name", "")
        if name.isEmpty { return nil }
        var ownerUid = o.str("ownerUid", "")
        var members: [SocialMember] = []
        for item in o.objects("members") {
            let uid = item.str("uid", "")
            if !uid.isEmpty {
                members.append(SocialMember(uid: uid,
                                            name: normalizedName(item.str("name", "Player"))))
            }
        }
        if ownerUid.isEmpty, let first = members.first {
            ownerUid = first.uid
        }
        return SocialGroup(gid: gid, name: name, ownerUid: ownerUid, members: members)
    }

    private func parseEvent(_ gid: String, _ id: String, _ o: [String: Any]) -> SocialEvent? {
        let title = o.str("title", "")
        if title.isEmpty { return nil }
        let startsAt = o.int64("startsAt", 0)
        let lat = o.dbl("lat", 0)
        let lng = o.dbl("lng", 0)
        let radius = max(30, min(5000, o.int("radiusMeters", 150)))
        let createdBy = o.str("createdBy", "")
        let createdByName = normalizedName(o.str("createdByName", "Player"))
        return SocialEvent(id: id, gid: gid, title: title, startsAt: startsAt,
                           lat: lat, lng: lng, radiusMeters: radius,
                           createdBy: createdBy, createdByName: createdByName)
    }

    private func notifyEventWindow(_ event: SocialEvent) {
        AppNotifications.shared.post(
            id: Self.notificationId(7000, event.key),
            title: L10n.t("notif_event_window_title", event.title),
            body: L10n.t("notif_event_window_text", groupName(event.gid)))
    }

    // MARK: - Helpers

    private static func randomHex(_ length: Int) -> String {
        let raw = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        return String(raw.prefix(length))
    }

    private static func notificationId(_ base: Int, _ key: String) -> Int {
        var hash: UInt32 = 2166136261
        for byte in key.utf8 {
            hash ^= UInt32(byte)
            hash = hash &* 16777619
        }
        return base + Int(hash % 1000)
    }
}
