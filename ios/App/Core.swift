import Foundation
import CryptoKit
import CommonCrypto
import Security
import Network
import SwiftUI
import UIKit

// MARK: - Account: saved ONCE in the Keychain.
// The Keychain survives app refreshes and reinstalls (same Apple ID + same bundle ID),
// so you never have to set up again.

struct Account: Codable, Equatable {
    var me: String
    var server: String
    var key: Data       // message key, made from your phrase once. The phrase itself is never stored.
    var token: String   // server login: a one-way value that can't be turned back into the key
}

enum Keychain {
    private static func query(_ name: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "pair",
         kSecAttrAccount as String: name]
    }
    static func write(_ data: Data?, _ name: String) {
        SecItemDelete(query(name) as CFDictionary)
        guard let data else { return }
        var add = query(name)
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(add as CFDictionary, nil)
    }
    static func read(_ name: String) -> Data? {
        var q = query(name)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess else { return nil }
        return out as? Data
    }
    static func loadAccount() -> Account? {
        guard let d = read("account-v2") else { return nil }
        return try? JSONDecoder().decode(Account.self, from: d)
    }
    static func saveAccount(_ a: Account?) {
        write(a.flatMap { try? JSONEncoder().encode($0) }, "account-v2")
    }
}

// MARK: - Encryption

enum Vault {
    /// Slow on purpose (PBKDF2, 250,000 rounds) so a stolen server copy can't be brute-forced quickly.
    /// Takes about half a second, once, at setup.
    static func makeAccount(me: String, server: String, phrase: String) -> Account {
        var raw = [UInt8](repeating: 0, count: 32)
        let salt = Array("pair-v2-salt".utf8)
        _ = CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), phrase, phrase.utf8.count,
                                 salt, salt.count, CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                                 250_000, &raw, raw.count)
        let master = SymmetricKey(data: Data(raw))
        func derive(_ info: String) -> Data {
            HKDF<SHA256>.deriveKey(inputKeyMaterial: master, salt: Data("pair-v2".utf8),
                                   info: Data(info.utf8), outputByteCount: 32)
                .withUnsafeBytes { Data($0) }
        }
        let token = derive("auth").map { String(format: "%02x", $0) }.joined()
        return Account(me: me, server: server, key: derive("messages"), token: token)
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

// MARK: - Models

/// What's inside each encrypted event.
struct Payload: Codable {
    var kind: String            // "msg", "react", "edit", "delete", "nudge" or "moment"
    var text: String? = nil
    var replyTo: Int? = nil
    var target: Int? = nil      // message being reacted to
    var emoji: String? = nil    // "" removes the reaction
    var image: Data? = nil      // small JPEG
    var sticker: String? = nil  // sticker id
    var audio: Data? = nil      // voice note (AAC)
    var duration: Double? = nil
    var buzz: [Double]? = nil   // vibration pattern (tap times in seconds)
    var day: String? = nil      // calendar day "yyyy-MM-dd"
    var yearly: Bool? = nil
    var remind: Int? = nil      // reminder: days before (0 = on the day), nil = none
}

/// A date on the shared calendar.
struct CalEvent: Identifiable, Codable, Equatable {
    let id: Int
    let creator: String
    var title: String
    var emoji: String
    var day: String
    var yearly: Bool
    var remind: Int?
}

/// A photo saved on a calendar day (optionally attached to one of its dates).
struct DayPhoto: Identifiable, Codable, Equatable {
    let id: Int
    let sender: String
    let day: String
    let image: Data
    let caption: String
    let event: Int?
}

/// An Instant: a photo shared for 24 hours.
struct Moment: Identifiable, Codable, Equatable {
    let id: Int
    let sender: String
    let date: Date
    let image: Data
    let caption: String
    var isLive: Bool { Date().timeIntervalSince(date) < 24 * 3600 }
}

struct Msg: Identifiable, Equatable, Codable {
    let id: Int
    let sender: String
    let date: Date
    var text: String
    let replyTo: Int?
    var reactions: [String: String] = [:]   // person -> emoji
    var image: Data? = nil
    var sticker: String? = nil
    var audio: Data? = nil
    var duration: Double? = nil
    var edited: Bool? = nil
    var deleted: Bool? = nil
    var buzz: [Double]? = nil       // set for "Miss you" buzzes

    /// One-line description, used in reply previews.
    var preview: String {
        if deleted == true { return "Deleted message" }
        if buzz != nil { return text }
        if audio != nil { return "Voice message" }
        if let s = sticker { return "Sticker \(Stickers.find(s)?.emoji ?? "")" }
        if image != nil && text.isEmpty { return "Photo" }
        return text
    }
}

/// A message typed but not yet confirmed by the server (offline queue).
struct Pending: Identifiable, Codable {
    let id: String
    let body: String        // already encrypted
    let text: String
    let image: Data?
    let replyTo: Int?
    var sticker: String? = nil
    var audio: Data? = nil
    var moment: Bool? = nil
    var silent: Bool? = nil     // not a chat message (calendar items)
}

private struct Cache: Codable {
    var messages: [Msg]
    var pending: [Pending]
    var lastId: Int
    var peerRead: Int
    var sentRead: Int
    var moments: [Moment]? = nil
    var events: [CalEvent]? = nil
    var dayPhotos: [DayPhoto]? = nil
    var since: String? = nil
    var looks: [String: AvatarLook]? = nil
    var pose: String? = nil
    var place: String? = nil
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
    var online: [String]?
    var seen: [String: Double]?
}

enum Photo {
    /// Redraws a photo upright at a smaller size (also fixes camera rotation).
    static func resized(_ img: UIImage, maxSide: CGFloat) -> UIImage {
        let s = min(1, maxSide / max(img.size.width, img.size.height))
        let size = CGSize(width: img.size.width * s, height: img.size.height * s)
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1
        return UIGraphicsImageRenderer(size: size, format: fmt).image { _ in
            img.draw(in: CGRect(origin: .zero, size: size))
        }
    }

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
    @Published var pending: [Pending] = []
    @Published var peerTyping = false
    @Published var peerReadUpTo = 0
    @Published var connected = false
    @Published var problem: String?
    @Published var moments: [Moment] = []
    @Published var events: [CalEvent] = []
    @Published var togetherSince: String?           // "yyyy-MM-dd", shared by both of you
    @Published var dayPhotos: [DayPhoto] = []
    /// Called for live events from the other person (used for vibrations).
    var onLive: (@MainActor (Payload) -> Void)?
    /// True while the chat screen is open (messages count as read only then).
    var chatOpen = false
    @Published var peerOnline = false
    @Published var peerLastSeen: Date?

    let me: String
    let peer: String
    var isActive = true

    private let server: String
    private let key: SymmetricKey
    private let token: String
    private var socket: URLSessionWebSocketTask?
    private var lastId = 0
    @Published private(set) var myReadUpTo = 0
    private var lastTypingSent = Date.distantPast
    private var typingTask: Task<Void, Never>?
    private var saveTask: Task<Void, Never>?
    private var pingTask: Task<Void, Never>?
    private var flushed = false
    private var attempts = 0
    private let monitor = NWPathMonitor()

    init(account: Account, peer: String) {
        self.server = account.server
        self.me = account.me
        self.peer = peer
        self.key = SymmetricKey(data: account.key)
        self.token = account.token
        load()
        // Reconnect as soon as Wi-Fi / mobile data comes back.
        monitor.pathUpdateHandler = { [weak self] path in
            guard path.status == .satisfied else { return }
            Task { @MainActor in
                guard let self, self.isActive || KeepAlive.enabled, !self.connected else { return }
                self.attempts = 0
                self.connect()
            }
        }
        monitor.start(queue: DispatchQueue(label: "pair.net"))
    }

    deinit { monitor.cancel() }

    // MARK: Local cache (opens instantly, works offline)

    private var cacheURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("pair-v3-\(me).json")
    }

    private func load() {
        guard let d = try? Data(contentsOf: cacheURL),
              let c = try? JSONDecoder().decode(Cache.self, from: d) else { return }
        messages = c.messages; pending = c.pending; lastId = c.lastId
        peerReadUpTo = c.peerRead; myReadUpTo = c.sentRead
        moments = (c.moments ?? []).filter { $0.isLive }
        events = c.events ?? []
        dayPhotos = c.dayPhotos ?? []
        togetherSince = c.since
        let book = AvatarBook.shared
        book.looks = c.looks ?? [:]
        book.pose = c.pose ?? "side"
        book.place = c.place ?? "studio"
    }

    func save() {
        let c = Cache(messages: messages, pending: pending, lastId: lastId,
                      peerRead: peerReadUpTo, sentRead: myReadUpTo,
                      moments: moments.filter { $0.isLive },
                      events: events, dayPhotos: dayPhotos, since: togetherSince,
                      looks: AvatarBook.shared.looks, pose: AvatarBook.shared.pose, place: AvatarBook.shared.place)
        try? FileManager.default.createDirectory(at: cacheURL.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        try? JSONEncoder().encode(c).write(to: cacheURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            if !Task.isCancelled { save() }
        }
    }

    // MARK: Connection

    func connect() {
        flushed = false
        socket?.cancel()
        guard let base = ChatStore.baseURL(server),
              var c = URLComponents(url: base, resolvingAgainstBaseURL: false) else {
            problem = "Server address looks wrong"; return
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
        // Keep-alive: catches dead connections that iOS doesn't report.
        pingTask?.cancel()
        pingTask = Task { [weak self] in
            while !Task.isCancelled {
                let wait: UInt64 = (self?.isActive ?? true) ? 25_000_000_000 : 50_000_000_000   // lighter in background
                try? await Task.sleep(nanoseconds: wait)
                guard let self, let sock = self.socket, sock === s else { return }
                sock.sendPing { err in
                    guard err != nil else { return }
                    Task { @MainActor in if sock === self.socket { self.connected = false; self.connect() } }
                }
            }
        }
    }

    func reconnectNow() { attempts = 0; connect() }

    func disconnect() {
        save()
        pingTask?.cancel()
        socket?.cancel(with: .goingAway, reason: nil)
        socket = nil
        connected = false
        peerOnline = false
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
                    // retry with backoff: 1, 2, 4, 8, 16, 30 seconds
                    let wait = min(30.0, pow(2.0, Double(min(self.attempts, 6) - 1)))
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
            myReadUpTo = max(myReadUpTo, reads["read:" + me] ?? 0)
            if !flushed {   // resend anything typed while offline
                flushed = true
                for p in pending { sendRaw(["t": "ev", "body": p.body, "tmp": p.id, "notify": true]) }
                if let bark = UserDefaults.standard.string(forKey: "barkURL") { sendRaw(["t": "bark", "url": bark]) }
            }
            markRead()
            scheduleSave()
            Reminders.schedule(events)
        case "ev":
            if let tmp = inc.tmp { pending.removeAll { $0.id == tmp } }
            if let r = inc.row {
                if let p = apply(r) {
                    if r.sender == peer { onLive?(p) }
                    if p.kind == "event" || p.kind == "delete" { Reminders.schedule(events) }
                }
                if r.sender == peer { peerTyping = false; peerOnline = true }
                markRead()
            }
            scheduleSave()
        case "read":
            if inc.from == peer, let u = inc.upTo { peerReadUpTo = max(peerReadUpTo, u) }
        case "typing":
            if inc.from == peer { showTyping(); peerOnline = true }
        case "presence":
            let wasOnline = peerOnline
            peerOnline = (inc.online ?? []).contains(peer)
            if let ts = inc.seen?["seen:" + peer] { peerLastSeen = Date(timeIntervalSince1970: ts / 1000) }
            if wasOnline && !peerOnline && peerLastSeen == nil { peerLastSeen = Date() }
            if !peerOnline { peerTyping = false }
        default: break
        }
    }

    @discardableResult
    private func apply(_ r: Row) -> Payload? {
        guard r.id > lastId else { return nil }
        lastId = r.id
        guard let p = try? Vault.open(r.body, key) else { return nil }
        let date = Date(timeIntervalSince1970: r.ts / 1000)
        switch p.kind {
        case "nudge":
            messages.append(Msg(id: r.id, sender: r.sender, date: date, text: p.text ?? "Miss you",
                                replyTo: nil, buzz: p.buzz ?? []))
        case "event":
            if let t = p.target, let i = events.firstIndex(where: { $0.id == t }) {
                events[i].title = p.text ?? events[i].title
                events[i].emoji = p.emoji ?? events[i].emoji
                events[i].day = p.day ?? events[i].day
                events[i].yearly = p.yearly ?? false
                events[i].remind = p.remind
            } else if p.target == nil, let d = p.day {
                events.append(CalEvent(id: r.id, creator: r.sender, title: p.text ?? "", emoji: p.emoji ?? "calendar",
                                       day: d, yearly: p.yearly ?? false, remind: p.remind))
            }
        case "since":
            togetherSince = p.day
        case "avatar":
            if let t = p.text, let d = t.data(using: .utf8), let look = try? JSONDecoder().decode(AvatarLook.self, from: d) {
                AvatarBook.shared.looks[r.sender] = look
            }
        case "scene":
            let parts = (p.text ?? "").split(separator: "|").map(String.init)
            if parts.count == 2 { AvatarBook.shared.pose = parts[0]; AvatarBook.shared.place = parts[1] }
        case "dayphoto":
            if let img = p.image, let d = p.day {
                dayPhotos.append(DayPhoto(id: r.id, sender: r.sender, day: d, image: img,
                                          caption: p.text ?? "", event: p.target))
            }
        case "moment":
            if let img = p.image {
                moments.append(Moment(id: r.id, sender: r.sender, date: date, image: img, caption: p.text ?? ""))
                moments.removeAll { !$0.isLive }
            }
        case "msg":
            messages.append(Msg(id: r.id, sender: r.sender,
                                date: Date(timeIntervalSince1970: r.ts / 1000),
                                text: p.text ?? "", replyTo: p.replyTo, image: p.image,
                                sticker: p.sticker, audio: p.audio, duration: p.duration))
        case "edit":
            if let t = p.target, let i = messages.firstIndex(where: { $0.id == t }), messages[i].sender == r.sender {
                messages[i].text = p.text ?? ""
                messages[i].edited = true
            }
        case "delete":
            moments.removeAll { $0.id == p.target && $0.sender == r.sender }
            events.removeAll { $0.id == p.target }                       // shared: either of you can remove a date
            dayPhotos.removeAll { $0.id == p.target && $0.sender == r.sender }
            if let t = p.target, let i = messages.firstIndex(where: { $0.id == t }), messages[i].sender == r.sender {
                messages[i].deleted = true
                messages[i].text = ""
                messages[i].image = nil
                messages[i].audio = nil
                messages[i].sticker = nil
                messages[i].reactions = [:]
            }
        case "react":
            if let t = p.target, let i = messages.firstIndex(where: { $0.id == t }) {
                let e = p.emoji ?? ""
                messages[i].reactions[r.sender] = e.isEmpty ? nil : e
            }
        default: break
        }
        return p
    }

    // MARK: Helpers

    /// Accepts "x.workers.dev", "https://x.workers.dev/", etc. and returns https://host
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

    /// nil = all good, otherwise a plain-English problem.
    nonisolated static func check(server: String, token: String) async -> String? {
        guard let base = baseURL(server),
              var c = URLComponents(url: base, resolvingAgainstBaseURL: false) else { return "Server address looks wrong" }
        c.path = "/check"
        c.queryItems = [URLQueryItem(name: "token", value: token)]
        guard let url = c.url else { return "Server address looks wrong" }
        var req = URLRequest(url: url)
        req.timeoutInterval = 10
        do {
            let (_, resp) = try await URLSession.shared.data(for: req)
            switch (resp as? HTTPURLResponse)?.statusCode ?? 0 {
            case 200: return nil
            case 401: return "Wrong secret phrase. It must match the other phone"
            case 404: return "Server is out of date. Redeploy it"
            case let code: return "Server error \(code)"
            }
        } catch {
            return "No connection. Retrying…"
        }
    }

    func test() async -> String? { await ChatStore.check(server: server, token: token) }

    // MARK: Actions

    func send(_ text: String, replyTo: Int?) {
        queue(Payload(kind: "msg", text: text, replyTo: replyTo))
    }

    func sendImage(_ img: UIImage, replyTo: Int?) {
        guard let jpg = Photo.jpeg(img) else { return }
        queue(Payload(kind: "msg", text: "", replyTo: replyTo, image: jpg))
    }

    func sendSticker(_ id: String, replyTo: Int?) {
        queue(Payload(kind: "msg", text: "", replyTo: replyTo, sticker: id))
    }

    func sendVoice(_ data: Data, duration: Double, replyTo: Int?) {
        queue(Payload(kind: "msg", text: "", replyTo: replyTo, audio: data, duration: duration))
    }

    func edit(_ id: Int, _ text: String) {
        guard let body = try? Vault.seal(Payload(kind: "edit", text: text, target: id), key) else { return }
        sendRaw(["t": "ev", "body": body, "notify": false])
    }

    func delete(_ id: Int) {
        guard let body = try? Vault.seal(Payload(kind: "delete", target: id), key) else { return }
        sendRaw(["t": "ev", "body": body, "notify": false])
    }

    /// Every message goes into the offline queue first and leaves it once the server confirms it.
    private func queue(_ p: Payload, moment: Bool = false, silent: Bool = false) {
        guard let body = try? Vault.seal(p, key) else { return }
        let item = Pending(id: UUID().uuidString, body: body, text: p.text ?? "", image: p.image,
                           replyTo: p.replyTo, sticker: p.sticker, audio: p.audio, moment: moment ? true : nil,
                           silent: silent ? true : nil)
        pending.append(item)
        scheduleSave()
        sendRaw(["t": "ev", "body": body, "tmp": item.id, "notify": true])
    }

    func react(_ id: Int, _ emoji: String) {
        let current = messages.first { $0.id == id }?.reactions[me]
        guard let body = try? Vault.seal(Payload(kind: "react", target: id, emoji: current == emoji ? "" : emoji), key) else { return }
        sendRaw(["t": "ev", "body": body, "notify": false])
    }

    func setBark(_ url: String) {
        let u = url.trimmingCharacters(in: .whitespacesAndNewlines)
        if u.isEmpty { UserDefaults.standard.removeObject(forKey: "barkURL") }
        else { UserDefaults.standard.set(u, forKey: "barkURL") }
        sendRaw(["t": "bark", "url": u])
    }

    func typing() {
        guard Date().timeIntervalSince(lastTypingSent) > 2 else { return }
        lastTypingSent = Date()
        sendRaw(["t": "typing"])
    }

    var unread: Int {
        messages.filter { $0.sender == peer && $0.id > myReadUpTo && $0.deleted != true }.count
    }

    func liveMoments(of person: String) -> [Moment] {
        moments.filter { $0.sender == person && $0.isLive }
    }

    var postingMoment: Bool { pending.contains { $0.moment == true } }

    // MARK: Calendar

    func saveEvent(id: Int?, title: String, emoji: String, date: Date, yearly: Bool, remind: Int?) {
        LocalAlert.requestPermission()
        queue(Payload(kind: "event", text: title, target: id, emoji: emoji,
                      day: CalKit.key(date), yearly: yearly, remind: remind), silent: true)
    }

    func addDayPhoto(_ img: UIImage, day: String, caption: String, event: Int?) {
        guard let jpg = Photo.jpeg(img) else { return }
        queue(Payload(kind: "dayphoto", text: caption, target: event, image: jpg, day: day), silent: true)
    }

    func saveAvatar(_ look: AvatarLook) {
        AvatarBook.shared.looks[me] = look          // show it right away
        guard let d = try? JSONEncoder().encode(look), let s = String(data: d, encoding: .utf8) else { return }
        queue(Payload(kind: "avatar", text: s), silent: true)
    }

    func saveScene(pose: String, place: String) {
        AvatarBook.shared.pose = pose
        AvatarBook.shared.place = place
        queue(Payload(kind: "scene", text: "\(pose)|\(place)"), silent: true)
    }

    func setTogetherSince(_ date: Date) {
        queue(Payload(kind: "since", day: CalKit.key(date)), silent: true)
    }

    var daysTogether: Int? {
        guard let s = togetherSince, let d = CalKit.date(s) else { return nil }
        let cal = Calendar.current
        return cal.dateComponents([.day], from: cal.startOfDay(for: d), to: cal.startOfDay(for: Date())).day
    }

    /// Dates from today on, soonest first.
    var upcoming: [CalEvent] {
        events.filter { ($0.daysLeft() ?? -1) >= 0 }.sorted { ($0.daysLeft() ?? 0) < ($1.daysLeft() ?? 0) }
    }

    func sendNudge(label: String, times: [Double]) {
        queue(Payload(kind: "nudge", text: label, buzz: times))
    }

    func postMoment(_ img: UIImage, caption: String) {
        guard let jpg = Photo.jpeg(img) else { return }
        queue(Payload(kind: "moment", text: caption, image: jpg), moment: true)
    }

    func markRead() {
        guard isActive, chatOpen, let last = messages.last(where: { $0.sender == peer }), last.id > myReadUpTo else { return }
        myReadUpTo = last.id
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

    private func sendRaw(_ d: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: d),
              let s = String(data: data, encoding: .utf8) else { return }
        socket?.send(.string(s)) { _ in }
    }
}
