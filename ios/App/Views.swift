import SwiftUI
import UIKit
import PhotosUI

@main
struct PairApp: App {
    @AppStorage("server") private var server = ""
    @AppStorage("me") private var me = ""
    @AppStorage("peer") private var peer = ""
    @State private var pass = Keychain.load() ?? ""

    var body: some Scene {
        WindowGroup {
            if server.isEmpty || me.isEmpty || peer.isEmpty || pass.isEmpty || me == peer {
                SetupView { s, m, p, pw in
                    Keychain.save(pw)
                    pass = pw; server = s; me = m; peer = p
                }
            } else {
                ChatView(server: server, me: me, peer: peer, pass: pass)
                    .id(server + me + peer + pass)
            }
        }
    }
}

// MARK: - First-launch setup

struct SetupView: View {
    var onSave: (String, String, String, String) -> Void
    @State private var server = UserDefaults.standard.string(forKey: "lastServer") ?? ""
    @State private var nameA = UserDefaults.standard.string(forKey: "nameA") ?? ""
    @State private var nameB = UserDefaults.standard.string(forKey: "nameB") ?? ""
    @State private var mine = 0
    @State private var pass = ""
    @State private var testing = false
    @State private var result: String?

    private func clean(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var a: String { clean(nameA) }
    private var b: String { clean(nameB) }
    private var valid: Bool {
        !a.isEmpty && !b.isEmpty && a.lowercased() != b.lowercased()
            && pass.count >= 12 && ChatStore.baseURL(server) != nil
    }

    var body: some View {
        NavigationView {
            Form {
                Section("Server") {
                    TextField("pair-server.yourname.workers.dev", text: $server)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                }
                Section {
                    TextField("First name (e.g. Ali)", text: $nameA)
                    TextField("Second name (e.g. Sara)", text: $nameB)
                } header: { Text("The two of you") } footer: {
                    Text("Type both names the same way, in the same order, on both phones.")
                }
                Section("This phone belongs to") {
                    Picker("This phone belongs to", selection: $mine) {
                        Text(a.isEmpty ? "First" : a).tag(0)
                        Text(b.isEmpty ? "Second" : b).tag(1)
                    }
                    .pickerStyle(.segmented)
                }
                Section {
                    SecureField("Shared secret phrase", text: $pass)
                } header: { Text("Secret") } footer: {
                    Text("Use the same long phrase (12+ characters) on both phones. It encrypts every message and never leaves the phone.")
                }
                Section {
                    Button(testing ? "Testing…" : "Test connection") {
                        testing = true
                        Task {
                            let r = await ChatStore.check(server: server, token: Vault.token(pass))
                            result = r ?? "✅ Connected. Server and phrase are correct"
                            testing = false
                        }
                    }
                    .disabled(testing || ChatStore.baseURL(server) == nil || pass.isEmpty)
                    if let r = result { Text(r).font(.footnote) }
                    Button("Start chatting") {
                        UserDefaults.standard.set(clean(server), forKey: "lastServer")
                        UserDefaults.standard.set(a, forKey: "nameA")
                        UserDefaults.standard.set(b, forKey: "nameB")
                        onSave(clean(server), mine == 0 ? a : b, mine == 0 ? b : a, pass)
                    }
                    .disabled(!valid)
                }
            }
            .navigationTitle("Set up Pair")
        }
        .font(.system(.body, design: .rounded))
    }
}

// MARK: - Chat

struct ChatView: View {
    @StateObject private var store: ChatStore
    @AppStorage("theme") private var themeRaw = AppTheme.peach.rawValue
    @Environment(\.scenePhase) private var phase
    @State private var draft = ""
    @State private var replyTo: Msg?
    @State private var showPicker = false
    private let emojis = ["👍", "❤️", "😂", "😮", "😢", "🙏"]

    init(server: String, me: String, peer: String, pass: String) {
        _store = StateObject(wrappedValue: ChatStore(server: server, me: me, peer: peer, pass: pass))
    }

    private var theme: AppTheme { AppTheme(rawValue: themeRaw) ?? .peach }
    private var status: String {
        if store.peerTyping { return "typing…" }
        if store.connected { return "connected" }
        return store.problem ?? "connecting…"
    }

    var body: some View {
        NavigationView {
            VStack(spacing: 0) {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 6) {
                            Label("Messages are end-to-end encrypted", systemImage: "lock.fill")
                                .font(.caption).foregroundStyle(.secondary).padding(.vertical, 10)
                            ForEach(store.messages) { m in bubble(m).id(m.id) }
                            ForEach(store.pending) { p in pendingBubble(p).id(p.id) }
                        }
                        .padding(.horizontal, 10).padding(.bottom, 6)
                    }
                    .onChange(of: store.messages.count + store.pending.count) { _ in
                        withAnimation {
                            if let p = store.pending.last { proxy.scrollTo(p.id, anchor: .bottom) }
                            else if let id = store.messages.last?.id { proxy.scrollTo(id, anchor: .bottom) }
                        }
                    }
                }
                if let r = replyTo { replyBar(r) }
                inputBar
            }
            .background(theme.background.ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    VStack(spacing: 0) {
                        Text(store.peer).font(.headline)
                        Text(status).font(.caption).lineLimit(1)
                            .foregroundStyle(store.peerTyping ? theme.accent
                                             : (store.problem != nil && !store.connected ? Color.red : Color.secondary))
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Menu {
                        Picker("Theme", selection: $themeRaw) {
                            ForEach(AppTheme.allCases) { Text($0.name).tag($0.rawValue) }
                        }
                        Button("Change setup", role: .destructive) {
                            UserDefaults.standard.removeObject(forKey: "server")
                        }
                    } label: { Image(systemName: "paintpalette.fill") }
                }
            }
        }
        .tint(theme.accent)
        .font(.system(.body, design: .rounded))
        .preferredColorScheme(theme.isDark ? .dark : .light)
        .onAppear { store.connect() }
        .onChange(of: phase) { p in
            store.isActive = (p == .active)
            if p == .active { store.connect(); store.markRead() }
            else if p == .background { store.disconnect() }
        }
    }

    // One chat bubble: quote, text, time + tick, reactions, menu.
    @ViewBuilder private func bubble(_ m: Msg) -> some View {
        let mine = m.sender == store.me
        HStack {
            if mine { Spacer(minLength: 50) }
            VStack(alignment: .trailing, spacing: 3) {
                if let rid = m.replyTo, let q = store.messages.first(where: { $0.id == rid }) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(q.sender).font(.caption.bold())
                        Text(q.image != nil && q.text.isEmpty ? "📷 Photo" : q.text).font(.caption).lineLimit(2)
                    }
                    .padding(6)
                    .background(Color.black.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                }
                if let d = m.image, let ui = UIImage(data: d) { photo(ui) }
                if !m.text.isEmpty { Text(m.text) }
                HStack(spacing: 3) {
                    Text(m.date, style: .time)
                    if mine {
                        Image(systemName: m.id <= store.peerReadUpTo ? "checkmark.circle.fill" : "checkmark")
                    }
                }
                .font(.caption2).opacity(0.75)
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .foregroundStyle(mine ? Color.white : Color.primary)
            .background(mine ? theme.accent : theme.bubble,
                        in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(alignment: mine ? .bottomLeading : .bottomTrailing) {
                if !m.reactions.isEmpty {
                    Text(m.reactions.values.sorted().joined())
                        .font(.caption)
                        .padding(.horizontal, 5).padding(.vertical, 2)
                        .background(.regularMaterial, in: Capsule())
                        .offset(y: 14)
                }
            }
            .padding(.bottom, m.reactions.isEmpty ? 0 : 12)
            .onTapGesture(count: 2) { store.react(m.id, "❤️") }
            .simultaneousGesture(DragGesture(minimumDistance: 30).onEnded { g in
                if g.translation.width > 60 && abs(g.translation.height) < 30 { replyTo = m } // swipe right = reply
            })
            .contextMenu {
                Button { replyTo = m } label: { Label("Reply", systemImage: "arrowshape.turn.up.left") }
                ForEach(emojis, id: \.self) { e in Button(e) { store.react(m.id, e) } }
                Button { UIPasteboard.general.string = m.text } label: { Label("Copy", systemImage: "doc.on.doc") }
            }
            if !mine { Spacer(minLength: 50) }
        }
    }

    private func photo(_ ui: UIImage) -> some View {
        Image(uiImage: ui).resizable().scaledToFit()
            .frame(maxWidth: 220, maxHeight: 280)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    // A message waiting for the server (offline or still sending): shown faded with a clock.
    private func pendingBubble(_ p: Pending) -> some View {
        HStack {
            Spacer(minLength: 50)
            VStack(alignment: .trailing, spacing: 3) {
                if let d = p.image, let ui = UIImage(data: d) { photo(ui) }
                if !p.text.isEmpty { Text(p.text) }
                Image(systemName: "clock").font(.caption2).opacity(0.75)
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .foregroundStyle(Color.white)
            .background(theme.accent.opacity(0.7), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
    }

    private func replyBar(_ r: Msg) -> some View {
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 2).fill(theme.accent).frame(width: 3)
            VStack(alignment: .leading, spacing: 1) {
                Text("Replying to \(r.sender)").font(.caption.bold()).foregroundStyle(theme.accent)
                Text(r.image != nil && r.text.isEmpty ? "📷 Photo" : r.text).font(.caption).lineLimit(1).foregroundStyle(.secondary)
            }
            Spacer()
            Button { replyTo = nil } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
        }
        .frame(height: 40)
        .padding(.horizontal, 12).padding(.vertical, 6)
        .background(.bar)
    }

    private var inputBar: some View {
        HStack(spacing: 8) {
            Menu {
                ForEach(emojis, id: \.self) { e in Button(e) { draft += e } }
            } label: { Image(systemName: "face.smiling").font(.title2) }
            Button { showPicker = true } label: {
                Image(systemName: "photo.on.rectangle").font(.title3)
            }
            .sheet(isPresented: $showPicker) {
                PhotoPicker(isPresented: $showPicker) { img in
                    store.sendImage(img, replyTo: replyTo?.id)
                    replyTo = nil
                }
            }
            TextField("Message", text: $draft)
                .padding(.horizontal, 14).padding(.vertical, 9)
                .background(theme.bubble, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .onChange(of: draft) { d in if !d.isEmpty { store.typing() } }
            Button(action: sendDraft) {
                Image(systemName: "arrow.up.circle.fill").font(.system(size: 34))
            }
            .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(.bar)
    }

    private func sendDraft() {
        let t = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        store.send(t, replyTo: replyTo?.id)
        draft = ""
        replyTo = nil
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
