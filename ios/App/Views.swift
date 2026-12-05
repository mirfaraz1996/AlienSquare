import SwiftUI
import UIKit
import PhotosUI

// MARK: - Fixed settings (edit here to change names or server)

enum Config {
    static let defaultServer = "https://aliensquare.mirfaraz1996.workers.dev"
    static let people = ["Alien", "Square"]
    static func avatar(_ name: String) -> String { name == "Alien" ? "👽" : "🟪" }
    static func other(_ name: String) -> String { people.first { $0 != name } ?? "" }
}

@main
struct PairApp: App {
    @State private var account = Keychain.loadAccount()

    var body: some Scene {
        WindowGroup {
            if let acc = account, Config.people.contains(acc.me) {
                ChatView(account: acc) { updated in
                    Keychain.saveAccount(updated)
                    account = updated
                }
                .id(acc.me + acc.server + acc.token)
            } else {
                WelcomeView { acc in
                    Keychain.saveAccount(acc)
                    account = acc
                }
            }
        }
    }
}

// MARK: - Welcome (shown once, ever)

struct WelcomeView: View {
    var onDone: (Account) -> Void
    @State private var who = ""
    @State private var phrase = ""
    @State private var again = ""
    @State private var show = false
    @State private var busy = false
    @State private var error: String?
    @State private var made: Account?

    private var canGo: Bool { !who.isEmpty && phrase.count >= 8 && phrase == again }

    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                Text("💬").font(.system(size: 60)).padding(.top, 36)
                VStack(spacing: 6) {
                    Text("Welcome to Pair").font(.system(size: 30, weight: .bold, design: .rounded))
                    Text("Set up once. You won't see this again.").foregroundColor(.secondary)
                }

                VStack(alignment: .leading, spacing: 10) {
                    Text("Who's using this phone?").font(.headline)
                    HStack(spacing: 14) { ForEach(Config.people, id: \.self) { personCard($0) } }
                }

                VStack(alignment: .leading, spacing: 10) {
                    Text("Secret phrase").font(.headline)
                    field("Same phrase on both phones", $phrase)
                    field("Type it again", $again)
                    if !again.isEmpty && phrase != again {
                        Text("The two don't match yet").font(.footnote).foregroundColor(.red)
                    } else {
                        Text("At least 8 characters. It locks your messages so only your two phones can read them.")
                            .font(.footnote).foregroundColor(.secondary)
                    }
                }

                if let e = error {
                    VStack(spacing: 8) {
                        Text(e).font(.footnote).foregroundColor(.red).multilineTextAlignment(.center)
                        if let acc = made, e.hasPrefix("No connection") {
                            Button("Continue offline") { onDone(acc) }.font(.footnote.bold())
                        }
                    }
                }

                Button(action: go) {
                    HStack(spacing: 8) {
                        if busy { ProgressView().tint(.white) }
                        Text(busy ? "Securing…" : "Start chatting").bold()
                    }
                    .frame(maxWidth: .infinity)
                    .padding(16)
                    .background(canGo ? Color(hex: 0xFF6F91) : Color.gray.opacity(0.35),
                                in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .foregroundColor(.white)
                }
                .disabled(!canGo || busy)
            }
            .padding(24)
        }
        .font(.system(.body, design: .rounded))
    }

    private func field(_ hint: String, _ text: Binding<String>) -> some View {
        HStack {
            Group {
                if show { TextField(hint, text: text) } else { SecureField(hint, text: text) }
            }
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            Button { show.toggle() } label: {
                Image(systemName: show ? "eye.slash" : "eye").foregroundColor(.secondary)
            }
        }
        .padding(14)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func personCard(_ p: String) -> some View {
        Button { who = p } label: {
            VStack(spacing: 8) {
                Text(Config.avatar(p)).font(.system(size: 42))
                Text(p).font(.headline)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 20)
            .background(RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(who == p ? Color(hex: 0xFF6F91).opacity(0.14) : Color(.secondarySystemBackground)))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(who == p ? Color(hex: 0xFF6F91) : Color.clear, lineWidth: 2))
        }
        .buttonStyle(.plain)
    }

    private func go() {
        busy = true
        error = nil
        let me = who, p = phrase
        Task {
            let acc = await Task.detached { Vault.makeAccount(me: me, server: Config.defaultServer, phrase: p) }.value
            made = acc
            let r = await ChatStore.check(server: acc.server, token: acc.token)
            busy = false
            if let r { error = r } else { onDone(acc) }
        }
    }
}

// MARK: - Settings (⚙️ in the chat)

struct SettingsView: View {
    @ObservedObject var store: ChatStore
    @Binding var themeRaw: String
    let account: Account
    var onChange: (Account?) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var testing = false
    @State private var testResult: String?
    @State private var serverText = ""
    @State private var bark = UserDefaults.standard.string(forKey: "barkURL") ?? ""
    @State private var barkSaved = false
    @State private var confirmLogout = false

    var body: some View {
        NavigationView {
            Form {
                Section {
                    HStack(spacing: 10) {
                        Circle().fill(store.connected ? Color.green : Color.orange).frame(width: 10, height: 10)
                        Text(store.connected ? "Connected and encrypted" : (store.problem ?? "Connecting…"))
                    }
                    Button(testing ? "Testing…" : "Test connection") {
                        testing = true
                        Task {
                            testResult = (await store.test()) ?? "✅ All good"
                            testing = false
                            store.reconnectNow()
                        }
                    }
                    .disabled(testing)
                    if let r = testResult { Text(r).font(.footnote).foregroundColor(.secondary) }
                } header: { Text("Connection") }

                Section {
                    HStack(spacing: 0) {
                        ForEach(AppTheme.allCases) { t in
                            Button { themeRaw = t.rawValue } label: {
                                VStack(spacing: 5) {
                                    Circle().fill(t.accent).frame(width: 34, height: 34)
                                        .overlay(Circle().stroke(Color.primary, lineWidth: themeRaw == t.rawValue ? 3 : 0).padding(-4))
                                    Text(t.name).font(.caption2).foregroundColor(.secondary)
                                }
                                .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 6)
                } header: { Text("Theme") }

                Section {
                    TextField("https://api.day.app/…", text: $bark)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    Button(barkSaved ? "Saved ✓" : "Save") {
                        store.setBark(bark)
                        barkSaved = true
                    }
                } header: { Text("Notifications") } footer: {
                    Text("Install the free Bark app from the App Store, copy the address it shows, and paste it here. You'll get “New message from \(store.peer)” when Pair is closed. Message text is never sent to Bark.")
                }

                Section {
                    Picker("This phone is", selection: Binding(
                        get: { account.me },
                        set: { v in
                            guard v != account.me else { return }
                            var a = account; a.me = v
                            dismiss(); onChange(a)
                        })) {
                        ForEach(Config.people, id: \.self) { p in Text("\(Config.avatar(p)) \(p)").tag(p) }
                    }
                    .pickerStyle(.segmented)
                } header: { Text("This phone belongs to") }

                Section {
                    TextField("Server address", text: $serverText)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    Button("Save address") {
                        var a = account; a.server = serverText.trimmingCharacters(in: .whitespaces)
                        dismiss(); onChange(a)
                    }
                    .disabled(serverText == account.server || ChatStore.baseURL(serverText) == nil)
                } header: { Text("Server") }

                Section {
                    Button("Log out of this phone", role: .destructive) { confirmLogout = true }
                } footer: {
                    Text("Only needed to change your secret phrase. Messages stay safe on the server.")
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .onAppear { serverText = account.server }
            .alert("Log out of this phone?", isPresented: $confirmLogout) {
                Button("Log out", role: .destructive) { dismiss(); onChange(nil) }
                Button("Cancel", role: .cancel) {}
            }
        }
    }
}

// MARK: - Chat

private struct Viewer: Identifiable { let id = UUID(); let image: UIImage }

struct ChatView: View {
    @StateObject private var store: ChatStore
    @AppStorage("theme") private var themeRaw = AppTheme.peach.rawValue
    @Environment(\.scenePhase) private var phase
    @State private var draft = ""
    @State private var replyTo: Msg?
    @State private var showPicker = false
    @State private var showSettings = false
    @State private var viewing: Viewer?
    private let emojis = ["👍", "❤️", "😂", "😮", "😢", "🙏"]
    private let account: Account
    private let onChange: (Account?) -> Void

    init(account: Account, onChange: @escaping (Account?) -> Void) {
        self.account = account
        self.onChange = onChange
        _store = StateObject(wrappedValue: ChatStore(account: account, peer: Config.other(account.me)))
    }

    private var theme: AppTheme { AppTheme(rawValue: themeRaw) ?? .peach }
    private var status: String {
        if store.peerTyping { return "typing…" }
        if store.connected { return "online · encrypted" }
        return store.problem ?? "connecting…"
    }

    var body: some View {
        NavigationView {
            VStack(spacing: 0) {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            Label("Only you two can read these messages", systemImage: "lock.fill")
                                .font(.caption2).foregroundColor(.secondary).padding(.vertical, 12)
                            if store.messages.isEmpty && store.pending.isEmpty {
                                VStack(spacing: 8) {
                                    Text(Config.avatar(store.peer)).font(.system(size: 50))
                                    Text("Say hi to \(store.peer)").foregroundColor(.secondary)
                                }
                                .padding(.top, 80)
                            }
                            ForEach(Array(store.messages.enumerated()), id: \.element.id) { i, m in
                                let prev = i > 0 ? store.messages[i - 1] : nil
                                if prev == nil || !Calendar.current.isDate(prev!.date, inSameDayAs: m.date) {
                                    dayChip(m.date)
                                }
                                bubble(m, grouped: prev != nil && prev!.sender == m.sender
                                       && m.date.timeIntervalSince(prev!.date) < 300
                                       && Calendar.current.isDate(prev!.date, inSameDayAs: m.date))
                                    .id(m.id)
                            }
                            ForEach(store.pending) { p in pendingBubble(p).id(p.id) }
                            if store.peerTyping { typingBubble.id("typing") }
                        }
                        .padding(.horizontal, 10).padding(.bottom, 8)
                    }
                    .onChange(of: store.messages.count + store.pending.count) { _ in scrollDown(proxy) }
                    .onChange(of: store.peerTyping) { t in if t { scrollDown(proxy) } }
                    .onAppear { scrollDown(proxy, animated: false) }
                }
                if !store.connected, let p = store.problem { banner(p) }
                if let r = replyTo { replyBar(r) }
                inputBar
            }
            .background(theme.background.ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    HStack(spacing: 10) {
                        Text(Config.avatar(store.peer))
                            .font(.system(size: 20))
                            .frame(width: 34, height: 34)
                            .background(theme.accent.opacity(0.15), in: Circle())
                        VStack(alignment: .leading, spacing: 0) {
                            Text(store.peer).font(.headline)
                            Text(status).font(.caption).lineLimit(1)
                                .foregroundColor(store.peerTyping ? theme.accent : .secondary)
                        }
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button { showSettings = true } label: { Image(systemName: "gearshape.fill") }
                }
            }
            .sheet(isPresented: $showSettings) {
                SettingsView(store: store, themeRaw: $themeRaw, account: account, onChange: onChange)
                    .preferredColorScheme(theme.isDark ? .dark : .light)
            }
            .fullScreenCover(item: $viewing) { v in PhotoViewer(image: v.image) }
        }
        .navigationViewStyle(.stack)
        .tint(theme.accent)
        .font(.system(.body, design: .rounded))
        .preferredColorScheme(theme.isDark ? .dark : .light)
        .onAppear { store.connect() }
        .onChange(of: phase) { p in
            store.isActive = (p == .active)
            if p == .active { store.reconnectNow(); store.markRead() }
            else if p == .background { store.disconnect() }
        }
    }

    private func scrollDown(_ proxy: ScrollViewProxy, animated: Bool = true) {
        let target: AnyHashable? = store.peerTyping ? AnyHashable("typing")
            : (store.pending.last.map { AnyHashable($0.id) } ?? store.messages.last.map { AnyHashable($0.id) })
        guard let t = target else { return }
        if animated { withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(t, anchor: .bottom) } }
        else { proxy.scrollTo(t, anchor: .bottom) }
    }

    private func dayChip(_ d: Date) -> some View {
        let cal = Calendar.current
        let label = cal.isDateInToday(d) ? "Today"
            : cal.isDateInYesterday(d) ? "Yesterday"
            : d.formatted(date: .abbreviated, time: .omitted)
        return Text(label)
            .font(.caption.weight(.semibold)).foregroundColor(.secondary)
            .padding(.horizontal, 10).padding(.vertical, 4)
            .background(theme.bubble.opacity(0.9), in: Capsule())
            .padding(.vertical, 10)
    }

    private func banner(_ text: String) -> some View {
        Button { store.reconnectNow() } label: {
            HStack(spacing: 8) {
                Image(systemName: "wifi.exclamationmark")
                Text(text).lineLimit(1)
                Spacer()
                Text("Retry").bold()
            }
            .font(.footnote)
            .foregroundColor(.white)
            .padding(.horizontal, 14).padding(.vertical, 8)
            .background(Color.orange)
        }
    }

    // One chat bubble: quote, photo, text, time + tick, reactions, menu.
    @ViewBuilder private func bubble(_ m: Msg, grouped: Bool) -> some View {
        let mine = m.sender == store.me
        HStack {
            if mine { Spacer(minLength: 56) }
            VStack(alignment: .trailing, spacing: 3) {
                if let rid = m.replyTo, let q = store.messages.first(where: { $0.id == rid }) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(q.sender).font(.caption.bold())
                        Text(q.image != nil && q.text.isEmpty ? "📷 Photo" : q.text).font(.caption).lineLimit(2)
                    }
                    .padding(.horizontal, 8).padding(.vertical, 5)
                    .background(Color.black.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
                }
                if let d = m.image, let ui = UIImage(data: d) {
                    photo(ui).onTapGesture { viewing = Viewer(image: ui) }
                }
                if !m.text.isEmpty { Text(m.text).frame(minWidth: 20, alignment: .leading) }
                HStack(spacing: 3) {
                    Text(m.date, style: .time)
                    if mine {
                        Image(systemName: m.id <= store.peerReadUpTo ? "checkmark.circle.fill" : "checkmark")
                    }
                }
                .font(.caption2).opacity(0.7)
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .foregroundColor(mine ? .white : .primary)
            .background(mine ? theme.accent : theme.bubble,
                        in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .shadow(color: .black.opacity(mine ? 0 : 0.04), radius: 2, y: 1)
            .overlay(alignment: mine ? .bottomLeading : .bottomTrailing) {
                if !m.reactions.isEmpty {
                    Text(m.reactions.values.sorted().joined())
                        .font(.caption)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(theme.bubble, in: Capsule())
                        .shadow(color: .black.opacity(0.12), radius: 2, y: 1)
                        .offset(x: mine ? -6 : 6, y: 14)
                }
            }
            .padding(.bottom, m.reactions.isEmpty ? 0 : 14)
            .onTapGesture(count: 2) { haptic(); store.react(m.id, "❤️") }
            .simultaneousGesture(DragGesture(minimumDistance: 30).onEnded { g in
                if g.translation.width > 60 && abs(g.translation.height) < 30 { haptic(); replyTo = m }
            })
            .contextMenu {
                Button { replyTo = m } label: { Label("Reply", systemImage: "arrowshape.turn.up.left") }
                ForEach(emojis, id: \.self) { e in Button(e) { haptic(); store.react(m.id, e) } }
                if !m.text.isEmpty {
                    Button { UIPasteboard.general.string = m.text } label: { Label("Copy", systemImage: "doc.on.doc") }
                }
            }
            if !mine { Spacer(minLength: 56) }
        }
        .padding(.top, grouped ? 0 : 6)
    }

    private func photo(_ ui: UIImage) -> some View {
        Image(uiImage: ui).resizable().scaledToFit()
            .frame(maxWidth: 230, maxHeight: 300)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    // Waiting for the server (offline or still sending): faded, with a clock.
    private func pendingBubble(_ p: Pending) -> some View {
        HStack {
            Spacer(minLength: 56)
            VStack(alignment: .trailing, spacing: 3) {
                if let d = p.image, let ui = UIImage(data: d) { photo(ui) }
                if !p.text.isEmpty { Text(p.text) }
                Image(systemName: "clock").font(.caption2).opacity(0.75)
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .foregroundColor(.white)
            .background(theme.accent.opacity(0.6), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .padding(.top, 4)
    }

    private var typingBubble: some View {
        HStack {
            HStack(spacing: 4) {
                ForEach(0..<3) { _ in Circle().fill(Color.secondary).frame(width: 7, height: 7) }
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
            .background(theme.bubble, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            Spacer()
        }
        .padding(.top, 6)
    }

    private func replyBar(_ r: Msg) -> some View {
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 2).fill(theme.accent).frame(width: 3)
            VStack(alignment: .leading, spacing: 1) {
                Text("Replying to \(r.sender == store.me ? "yourself" : r.sender)")
                    .font(.caption.bold()).foregroundColor(theme.accent)
                Text(r.image != nil && r.text.isEmpty ? "📷 Photo" : r.text)
                    .font(.caption).lineLimit(1).foregroundColor(.secondary)
            }
            Spacer()
            Button { replyTo = nil } label: { Image(systemName: "xmark.circle.fill").foregroundColor(.secondary) }
        }
        .frame(height: 40)
        .padding(.horizontal, 14).padding(.vertical, 6)
        .background(.bar)
    }

    private var hasText: Bool { !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private var inputBar: some View {
        HStack(spacing: 10) {
            Button { showPicker = true } label: {
                Image(systemName: "plus.circle.fill").font(.system(size: 28))
            }
            .sheet(isPresented: $showPicker) {
                PhotoPicker(isPresented: $showPicker) { img in
                    haptic()
                    store.sendImage(img, replyTo: replyTo?.id)
                    replyTo = nil
                }
            }
            HStack(spacing: 6) {
                TextField("Message", text: $draft)
                    .onChange(of: draft) { d in if !d.isEmpty { store.typing() } }
                    .onSubmit(sendDraft)
                Menu {
                    ForEach(emojis, id: \.self) { e in Button(e) { draft += e } }
                } label: { Image(systemName: "face.smiling").foregroundColor(.secondary) }
            }
            .padding(.horizontal, 14).padding(.vertical, 9)
            .background(theme.bubble, in: Capsule())
            .overlay(Capsule().stroke(Color.primary.opacity(0.08)))
            if hasText {
                Button(action: sendDraft) {
                    Image(systemName: "arrow.up.circle.fill").font(.system(size: 32))
                }
                .transition(.scale.combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.15), value: hasText)
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(.bar)
    }

    private func sendDraft() {
        let t = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        haptic()
        store.send(t, replyTo: replyTo?.id)
        draft = ""
        replyTo = nil
    }

    private func haptic() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
}

// MARK: - Full-screen photo (pinch to zoom, save)

struct PhotoViewer: View {
    let image: UIImage
    @Environment(\.dismiss) private var dismiss
    @State private var scale: CGFloat = 1
    @State private var saved = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            Image(uiImage: image).resizable().scaledToFit()
                .scaleEffect(scale)
                .gesture(MagnificationGesture()
                    .onChanged { scale = max(1, $0) }
                    .onEnded { _ in withAnimation { scale = 1 } })
            VStack {
                HStack {
                    Button { dismiss() } label: {
                        Image(systemName: "xmark").font(.title3.bold()).padding(12)
                            .background(.ultraThinMaterial, in: Circle())
                    }
                    Spacer()
                    Button {
                        UIImageWriteToSavedPhotosAlbum(image, nil, nil, nil)
                        saved = true
                    } label: {
                        Image(systemName: saved ? "checkmark" : "square.and.arrow.down")
                            .font(.title3.bold()).padding(12)
                            .background(.ultraThinMaterial, in: Circle())
                    }
                }
                .foregroundColor(.white)
                .padding()
                Spacer()
            }
        }
    }
}

// MARK: - Photo picker (works on iOS 14+)

struct PhotoPicker: UIViewControllerRepresentable {
    @Binding var isPresented: Bool
    var onPick: (UIImage) -> Void

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var c = PHPickerConfiguration()
        c.filter = .images
        c.selectionLimit = 1
        let vc = PHPickerViewController(configuration: c)
        vc.delegate = context.coordinator
        return vc
    }
    func updateUIViewController(_ vc: PHPickerViewController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        let parent: PhotoPicker
        init(_ p: PhotoPicker) { parent = p }
        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            parent.isPresented = false
            guard let provider = results.first?.itemProvider,
                  provider.canLoadObject(ofClass: UIImage.self) else { return }
            provider.loadObject(ofClass: UIImage.self) { obj, _ in
                if let img = obj as? UIImage {
                    DispatchQueue.main.async { self.parent.onPick(img) }
                }
            }
        }
    }
}
