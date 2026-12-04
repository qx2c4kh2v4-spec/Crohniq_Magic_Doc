#if FULL_EDITION
import Foundation
import CrohniqModules

/// Signal Desktop chats via the CrohniqModules package (full edition only).
enum SignalChats {
    static let bundleID = SignalReader.bundleID

    /// The key was already released by the keychain in this session.
    static var hasKey: Bool { SignalReader.hasKey }

    /// Asks the keychain for the key (macOS shows its dialog); returns an error text or nil on success.
    static func requestAccess() -> String? { SignalReader.requestAccess() }

    static func load(limit: Int = 12) -> (chats: [WhatsAppChat], error: String?) {
        let result = SignalReader.chats(limit: limit)
        return (result.chats.map { WhatsAppChat($0, messenger: .signal) }, result.error)
    }

    static func messages(of chat: WhatsAppChat, limit: Int = 60) -> (messages: [WhatsAppMessage], error: String?) {
        let result = SignalReader.messages(conversationID: chat.jid, isGroup: chat.isGroup, limit: limit)
        return (result.messages.map(WhatsAppMessage.init), result.error)
    }
}
#else
enum SignalChats {
    static let bundleID = "org.whispersystems.signal-desktop"
    static var hasKey: Bool { false }
    static func requestAccess() -> String? { nil }
    static func load(limit: Int = 12) -> (chats: [WhatsAppChat], error: String?) { ([], nil) }
    static func messages(of chat: WhatsAppChat, limit: Int = 60) -> (messages: [WhatsAppMessage], error: String?) { ([], nil) }
}
#endif
