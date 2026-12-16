import Foundation

struct ChatMessage: Identifiable {
    static let scopeAll = "ALL"
    static let scopeTeam = "TEAM"

    var id = UUID().uuidString
    var senderId = ""
    var senderName = ""
    var role = ""
    var scope = ChatMessage.scopeAll
    var text = ""
    var timestamp: Int64 = 0

    var isTeam: Bool { scope == Self.scopeTeam }

    static func from(_ o: [String: Any]) -> ChatMessage {
        var m = ChatMessage()
        m.id = o.str("msgId")
        m.senderId = o.str("senderId", o.str("pid"))
        m.senderName = o.str("name", "Player")
        m.role = o.str("role")
        m.scope = o.str("scope") == scopeTeam ? scopeTeam : scopeAll
        m.text = o.str("text")
        m.timestamp = o.int64("ts")
        return m
    }

    var json: [String: Any] {
        return [
            "msgId": id,
            "senderId": senderId,
            "name": senderName,
            "role": role,
            "scope": scope,
            "text": text,
            "ts": timestamp
        ]
    }
}
