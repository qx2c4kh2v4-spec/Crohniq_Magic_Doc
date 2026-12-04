import AppKit
#if FULL_EDITION
import CrohniqModules
#endif

/// Messenger apps whose recent chats the launcher list can show.
enum Messenger: Equatable {
    case whatsapp, signal

    static func of(bundleID: String?) -> Messenger? {
        guard Edition.readsOtherAppsData else { return nil }
        return switch bundleID {
        case WhatsAppChats.bundleID: .whatsapp
        case SignalChats.bundleID: .signal
        default: nil
        }
    }

    var bundleID: String { self == .whatsapp ? WhatsAppChats.bundleID : SignalChats.bundleID }
    var label: String { self == .whatsapp ? "WhatsApp" : "Signal" }

    func loadChats(limit: Int) -> (chats: [WhatsAppChat], error: String?) {
        self == .whatsapp ? WhatsAppChats.load(limit: limit) : SignalChats.load(limit: limit)
    }
}

/// One chat from a messenger's local database (WhatsApp or Signal).
struct WhatsAppChat: Identifiable, Equatable {
    let session: Int
    let jid: String
    let name: String
    let preview: String
    let date: Date
    let unread: Int
    let isGroup: Bool
    var messenger: Messenger = .whatsapp
    /// Signal: phone number of a one-to-one chat.
    var e164: String? = nil
    var id: String { jid }

    /// WhatsApp phone number of a one-to-one chat (used to prepare a reply), nil otherwise.
    var phone: String? {
        guard messenger == .whatsapp, jid.hasSuffix("@s.whatsapp.net") else { return nil }
        return jid.split(separator: "@").first.map(String.init)
    }

    /// Opens WhatsApp at this chat when the number is known (optionally with a prepared text), otherwise just the app.
    func open(text: String = "") {
        if messenger == .signal {
            if let e164, let url = URL(string: "sgnl://signal.me/#p/\(e164)") {
                NSWorkspace.shared.open(url)
            } else if let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: SignalChats.bundleID) {
                NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration())
            }
            return
        }
        var components = URLComponents(string: "whatsapp://send")!
        if let phone {
            components.queryItems = [URLQueryItem(name: "phone", value: phone)]
                + (text.isEmpty ? [] : [URLQueryItem(name: "text", value: text)])
        }
        if phone != nil, let url = components.url {
            NSWorkspace.shared.open(url)
        } else if let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: WhatsAppChats.bundleID) {
            NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration())
        }
    }
}

/// One message of a conversation.
struct WhatsAppMessage: Identifiable {
    let id: Int
    let fromMe: Bool
    let sender: String
    let text: String
    let date: Date
    /// Local photo file, when WhatsApp downloaded it.
    let image: URL?
    let isSystem: Bool
}

#if FULL_EDITION
/// WhatsApp chats via the CrohniqModules package (full edition only).
enum WhatsAppChats {
    static let bundleID = WhatsAppReader.bundleID

    static func load(limit: Int = 12) -> (chats: [WhatsAppChat], error: String?) {
        let result = WhatsAppReader.chats(limit: limit)
        return (result.chats.map { WhatsAppChat($0, messenger: .whatsapp) }, result.error)
    }

    /// The latest messages of one chat, oldest first.
    static func messages(of chat: WhatsAppChat, limit: Int = 60) -> (messages: [WhatsAppMessage], error: String?) {
        if chat.messenger == .signal { return SignalChats.messages(of: chat, limit: limit) }
        let result = WhatsAppReader.messages(session: chat.session, isGroup: chat.isGroup, limit: limit)
        return (result.messages.map(WhatsAppMessage.init), result.error)
    }
}

extension WhatsAppChat {
    init(_ chat: ModuleChat, messenger: Messenger) {
        self.init(session: chat.session, jid: chat.jid, name: chat.name, preview: chat.preview, date: chat.date,
                  unread: chat.unread, isGroup: chat.isGroup, messenger: messenger, e164: chat.e164)
    }
}

extension WhatsAppMessage {
    init(_ message: ModuleMessage) {
        self.init(id: message.id, fromMe: message.fromMe, sender: message.sender, text: message.text,
                  date: message.date, image: message.image, isSystem: message.isSystem)
    }
}
#else
enum WhatsAppChats {
    static let bundleID = "net.whatsapp.WhatsApp"
    static func load(limit: Int = 12) -> (chats: [WhatsAppChat], error: String?) { ([], nil) }
    static func messages(of chat: WhatsAppChat, limit: Int = 60) -> (messages: [WhatsAppMessage], error: String?) { ([], nil) }
}
#endif
