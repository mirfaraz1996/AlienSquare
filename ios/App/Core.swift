import Foundation
import CryptoKit
import Security
import SwiftUI
import UIKit

// MARK: - Encryption (everything is sealed on the phone before it leaves)

enum Vault {
    /// 256-bit key derived from the shared secret phrase. Never sent anywhere.
    static func key(_ pass: String) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: Data(pass.utf8)),
                               salt: Data("pair-v1".utf8),
                               info: Data("messages".utf8),
                               outputByteCount: 32)
    }
    /// Login token for the server (a hash, so the phrase itself never leaves the phone).
    static func token(_ pass: String) -> String {
        SHA256.hash(data: Data(("auth:" + pass).utf8)).map { String(format: "%02x", $0) }.joined()
    }
    static func seal(_ p: Payload, _ k: SymmetricKey) throws -> String {
        try ChaChaPoly.seal(JSONEncoder().encode(p), using: k).combined.base64EncodedString()
    }
    static func open(_ s: String, _ k: SymmetricKey) throws -> Payload {
        guard let d = Data(base64Encoded: s) else { throw CocoaError(.coderReadCorrupt) }
        let box = try ChaChaPoly.SealedBox(combined: d)
        return try JSONDecoder().decode(Payload.self, from: ChaChaPoly.open(box, using: k))
    }
}

enum Keychain {
    private static let account = "pair-pass"
    private static var base: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrAccount as String: account]
    }
    static func save(_ v: String) {
        SecItemDelete(base as CFDictionary)
        var add = base
        add[kSecValueData as String] = Data(v.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(add as CFDictionary, nil)
    }
    static func load() -> String? {
        var q = base
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }
}

// MARK: - Models

/// What's inside each encrypted event.
struct Payload: Codable {
    var kind: String            // "msg" or "react"
    var text: String? = nil
    var replyTo: Int? = nil
    var target: Int? = nil      // message being reacted to
    var emoji: String? = nil    // "" removes the reaction
    var image: Data? = nil      // small JPEG, encrypted along with everything else
}

struct Msg: Identifiable, Equatable, Codable {
    let id: Int
    let sender: String
    let date: Date
    let text: String
    let replyTo: Int?
    var reactions: [String: String] = [:]   // person -> emoji
    var image: Data? = nil
}

/// A message typed but not yet confirmed by the server (offline queue).
struct Pending: Identifiable, Codable {
    let id: String          // temporary id, lets the server ignore duplicates
    let body: String        // already encrypted
    let text: String
    let image: Data?
    let replyTo: Int?
}

private struct Cache: Codable {
    var messages: [Msg]
    var pending: [Pending]
    var lastId: Int
    var peerRead: Int
    var sentRead: Int
}

enum Photo {
    /// Shrinks a photo so it fits in one message (well under Cloudflare's 1 MB limit).
    static func jpeg(_ img: UIImage) -> Data? {
        for (side, q) in [(1280.0, 0.6), (1024.0, 0.5), (800.0, 0.4)] {
            let s = min(1, side / max(img.size.width, img.size.height))
            let size = CGSize(width: img.size.width * s, height: img.size.height * s)
            let fmt = UIGraphicsImageRendererFormat()
            fmt.scale = 1
            let out = UIGraphicsImageRenderer(size: size, format: fmt).image { _ in
                img.draw(in: CGRect(origin: .zero, size: size))
            }
            if let d = out.jpegData(compressionQuality: q), d.count < 380_000 { return d }
        }
        return nil
    }
}

private struct Row: Codable { let id: Int; let sender: String; let ts: Double; let body: String }
private struct Incoming: Codable {
    let t: String
    var rows: [Row]?
    var row: Row?
    var reads: [String: Int]?
    var from: String?
    var upTo: Int?
    var tmp: String?
}

// MARK: - Themes

enum AppTheme: String, CaseIterable, Identifiable {
    case peach, ocean, lavender, mint, night
    var id: String { rawValue }
    var name: String { rawValue.capitalized }
    var accent: Color {
        switch self {
        case .peach: Color(hex: 0xFF6F91)
        case .ocean: Color(hex: 0x2F86F6)
        case .lavender: Color(hex: 0x8A63F2)
        case .mint: Color(hex: 0x14A37F)
        case .night: Color(hex: 0xFF5C8A)
        }
    }
    var background: Color {
        switch self {
        case .peach: Color(hex: 0xFFF3F5)
        case .ocean: Color(hex: 0xEEF5FF)
        case .lavender: Color(hex: 0xF4F0FF)
        case .mint: Color(hex: 0xEDFAF4)
        case .night: Color(hex: 0x121219)
        }
    }
    var bubble: Color { self == .night ? Color(hex: 0x24242F) : .white }
    var isDark: Bool { self == .night }
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }
}

// MARK: - Live connection to the Cloudflare room

@MainActor
final class ChatStore: ObservableObject {
    @Published var messages: [Msg] = []
    @Published var peerTyping = false
    @Published var peerReadUpTo = 0
    @Published var connected = false
    @Published var pending: [Pending] = []
    @Published var problem: String?      // shown in the header instead of "connecting…"

    let me: String
    let peer: String
    var isActive = true

    private let server: String
    private let key: SymmetricKey
    private let token: String
    private var socket: URLSessionWebSocketTask?
    private var lastId = 0
    private var sentReadUpTo = 0
    private var lastTypingSent = Date.distantPast
    private var typingTask: Task<Void, Never>?
    private var saveTask: Task<Void, Never>?
    private var flushed = false
    private var attempts = 0

    init(server: String, me: String, peer: String, pass: String) {
        self.server = server
        self.me = me
        self.peer = peer
        self.key = Vault.key(pass)
        self.token = Vault.token(pass)
        load()
    }

    // MARK: Local cache (chats open instantly and work offline)

    private var cacheURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("pair-\(me).json")
    }

    private func load() {
        guard let d = try? Data(contentsOf: cacheURL),
              let c = try? JSONDecoder().decode(Cache.self, from: d) else { return }
        messages = c.messages; pending = c.pending; lastId = c.lastId
        peerReadUpTo = c.peerRead; sentReadUpTo = c.sentRead
    }

    func save() {
        let c = Cache(messages: messages, pending: pending, lastId: lastId,
                      peerRead: peerReadUpTo, sentRead: sentReadUpTo)
        try? FileManager.default.createDirectory(at: cacheURL.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        try? JSONEncoder().encode(c).write(to: cacheURL, options: [.atomic, .completeFileProtection])
    }

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            if !Task.isCancelled { save() }
        }
    }

    func connect() {
        flushed = false
        socket?.cancel()
        guard let base = ChatStore.baseURL(server),
              var c = URLComponents(url: base, resolvingAgainstBaseURL: false) else {
            problem = "Server URL looks wrong"; return
        }
        c.scheme = "wss"
        c.path = "/ws"
        c.queryItems = [
            URLQueryItem(name: "token", value: token),
            URLQueryItem(name: "user", value: me),
            URLQueryItem(name: "since", value: String(lastId)),
        ]
        guard let url = c.url else { return }
        let s = URLSession.shared.webSocketTask(with: url)
        socket = s
        s.resume()
        listen(s)
    }

    func disconnect() {
        save()
        socket?.cancel(with: .goingAway, reason: nil)
        socket = nil
        connected = false
    }

    private func listen(_ s: URLSessionWebSocketTask) {
        s.receive { [weak self] result in
            Task { @MainActor in
                guard let self, s === self.socket else { return }
                switch result {
                case .success(let msg):
                    self.connected = true
                    self.problem = nil
                    self.attempts = 0
                    if case .string(let text) = msg { self.handle(text) }
                    self.listen(s)
                case .failure:
                    self.connected = false
                    self.attempts += 1
                    let r = await ChatStore.check(server: self.server, token: self.token)
                    if s === self.socket { self.problem = r }
                    // retry with backoff: 1, 2, 4, 8 ... up to 30 seconds
                    let wait = min(30.0, pow(2.0, Double(min(self.attempts, 5) - 1)))
                    try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                    if s === self.socket { self.connect() }
                }
            }
        }
    }

    private func handle(_ text: String) {
        guard let inc = try? JSONDecoder().decode(Incoming.self, from: Data(text.utf8)) else { return }
        switch inc.t {
        case "history":
            for r in inc.rows ?? [] { apply(r) }
            let reads = inc.reads ?? [:]
            peerReadUpTo = max(peerReadUpTo, reads["read:" + peer] ?? 0)
            sentReadUpTo = max(sentReadUpTo, reads["read:" + me] ?? 0)
            if !flushed {   // resend anything typed while offline
                flushed = true
                for p in pending { sendRaw(["t": "ev", "body": p.body, "tmp": p.id, "notify": true]) }
            }
            markRead()
            scheduleSave()
        case "ev":
            if let tmp = inc.tmp { pending.removeAll { $0.id == tmp } }
            if let r = inc.row {
                apply(r)
                if r.sender == peer { peerTyping = false }
                markRead()
            }
            scheduleSave()
        case "read":
            if inc.from == peer, let u = inc.upTo { peerReadUpTo = max(peerReadUpTo, u) }
        case "typing":
            if inc.from == peer { showTyping() }
        default: break
        }
    }

    private func apply(_ r: Row) {
        guard r.id > lastId else { return }
        lastId = r.id
        guard let p = try? Vault.open(r.body, key) else { return }   // wrong phrase = unreadable
        switch p.kind {
        case "msg":
            messages.append(Msg(id: r.id, sender: r.sender,
                                date: Date(timeIntervalSince1970: r.ts / 1000),
                                text: p.text ?? "", replyTo: p.replyTo, image: p.image))
        case "react":
            if let t = p.target, let i = messages.firstIndex(where: { $0.id == t }) {
                let e = p.emoji ?? ""
                messages[i].reactions[r.sender] = e.isEmpty ? nil : e
            }
        default: break
        }
    }

    // MARK: Connection helpers

    /// Accepts "pair-server.x.workers.dev", "https://…/", etc. and returns https://host
    nonisolated static func baseURL(_ raw: String) -> URL? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if !s.contains("://") { s = "https://" + s }
        guard let c = URLComponents(string: s), let host = c.host, !host.isEmpty else { return nil }
        var out = URLComponents()
        out.scheme = "https"
        out.host = host
        out.port = c.port
        return out.url
    }

    /// nil = all good, otherwise a human-readable problem.
    nonisolated static func check(server: String, token: String) async -> String? {
        guard let base = baseURL(server),
              var c = URLComponents(url: base, resolvingAgainstBaseURL: false) else { return "Server URL looks wrong" }
        c.path = "/check"
        c.queryItems = [URLQueryItem(name: "token", value: token)]
        guard let url = c.url else { return "Server URL looks wrong" }
        var req = URLRequest(url: url)
        req.timeoutInterval = 10
        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            switch code {
            case 200: return nil
            case 401: return "Secret phrase doesn't match the server"
            case 404: return "Server is old. Redeploy it on Cloudflare"
            case 503: return String(data: data, encoding: .utf8) ?? "Server not set up"
            default: return "Server error \(code)"
            }
        } catch {
            return "Can't reach server. Check the URL or internet"
        }
    }

    // MARK: Actions

    func send(_ text: String, replyTo: Int?) {
        queue(Payload(kind: "msg", text: text, replyTo: replyTo))
    }

    func sendImage(_ img: UIImage, replyTo: Int?) {
        guard let jpg = Photo.jpeg(img) else { return }
        queue(Payload(kind: "msg", text: "", replyTo: replyTo, image: jpg))
    }

    /// Every message goes into the offline queue first; it leaves the queue once the server confirms it.
    private func queue(_ p: Payload) {
        guard let body = try? Vault.seal(p, key) else { return }
        let item = Pending(id: UUID().uuidString, body: body, text: p.text ?? "", image: p.image, replyTo: p.replyTo)
        pending.append(item)
        scheduleSave()
        sendRaw(["t": "ev", "body": body, "tmp": item.id, "notify": true])
    }

    func react(_ id: Int, _ emoji: String) {
        let current = messages.first { $0.id == id }?.reactions[me]
        sendEvent(Payload(kind: "react", target: id, emoji: current == emoji ? "" : emoji), notify: false)
    }

    func typing() {
        guard Date().timeIntervalSince(lastTypingSent) > 2 else { return }
        lastTypingSent = Date()
        sendRaw(["t": "typing"])
    }

    func markRead() {
        guard isActive, let last = messages.last(where: { $0.sender == peer }), last.id > sentReadUpTo else { return }
        sentReadUpTo = last.id
        sendRaw(["t": "read", "upTo": last.id])
    }

    private func showTyping() {
        peerTyping = true
        typingTask?.cancel()
        typingTask = Task {
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            if !Task.isCancelled { peerTyping = false }
        }
    }

    private func sendEvent(_ p: Payload, notify: Bool) {
        guard let body = try? Vault.seal(p, key) else { return }
        sendRaw(["t": "ev", "body": body, "notify": notify])
    }

    private func sendRaw(_ d: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: d),
              let s = String(data: data, encoding: .utf8) else { return }
        socket?.send(.string(s)) { _ in }
    }
}
