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
    @AppStorage("appLock") private var lockOn = false
    @State private var locked = UserDefaults.standard.bool(forKey: "appLock")
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            ZStack {
                content
                if lockOn && locked {
                    LockView { withAnimation { locked = false } }
                        .transition(.opacity)
                        .zIndex(1)
                }
            }
            .onChange(of: phase) { p in if p == .background && lockOn { locked = true } }
        }
    }

    @ViewBuilder private var content: some View {
            if let acc = account, Config.people.contains(acc.me) {
                MainView(account: acc) { updated in
                    Keychain.saveAccount(updated)
                    account = updated
                }
                .id(acc.me + acc.server + acc.token)
            } else {
                WelcomeView { acc in
                    Keychain.saveAccount(acc)
                    withAnimation { account = acc }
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
        ZStack {
            Brand.gradient.ignoresSafeArea()
            Circle().fill(Color.white.opacity(0.08)).frame(width: 340).offset(x: 160, y: -330)
            Circle().fill(Color.white.opacity(0.06)).frame(width: 260).offset(x: -170, y: 360)
            ScrollView {
                VStack(spacing: 22) {
                    VStack(spacing: 10) {
                        LogoMark(size: 84, onGradient: true)
                        Text(Brand.name).font(.system(size: 42, weight: .heavy, design: .rounded))
                        Text(Brand.tagline).font(.system(.body, design: .rounded)).opacity(0.9)
                    }
                    .foregroundColor(.white)
                    .padding(.top, 40)

                    VStack(alignment: .leading, spacing: 16) {
                        Text("Who's on this phone?").font(.headline)
                        HStack(spacing: 12) { ForEach(Config.people, id: \.self) { personCard($0) } }

                        Divider().padding(.vertical, 2)

                        Text("Your secret phrase").font(.headline)
                        field("Same phrase on both phones", $phrase)
                        field("Type it again", $again)
                        Group {
                            if !again.isEmpty && phrase != again {
                                Text("The two don't match yet").foregroundColor(.red)
                            } else {
                                Text("At least 8 characters. Only phones with this phrase can read your messages.")
                                    .foregroundColor(.secondary)
                            }
                        }
                        .font(.footnote)

                        if let e = error {
                            VStack(alignment: .leading, spacing: 6) {
                                Label(e, systemImage: "exclamationmark.triangle.fill")
                                    .font(.footnote).foregroundColor(.red)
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
                            .background(Group {
                                if canGo { Brand.gradient } else { Color.gray.opacity(0.35) }
                            })
                            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .foregroundColor(.white)
                        }
                        .disabled(!canGo || busy)
                    }
                    .padding(20)
                    .background(RoundedRectangle(cornerRadius: 28, style: .continuous).fill(Color.card))
                    .shadow(color: .black.opacity(0.15), radius: 24, y: 10)

                    Label("End-to-end encrypted. You'll only do this once.", systemImage: "lock.fill")
                        .font(.footnote).foregroundColor(.white.opacity(0.9))
                        .padding(.bottom, 24)
                }
                .padding(.horizontal, 20)
            }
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
        .background(Color.field, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func personCard(_ p: String) -> some View {
        let on = who == p
        return Button { withAnimation(.spring(response: 0.3)) { who = p } } label: {
            VStack(spacing: 8) {
                Avatar(name: p, size: 58)
                Text(p).font(.headline)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .background(RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(on ? Brand.pink.opacity(0.12) : Color.field))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(on ? Brand.pink : Color.clear, lineWidth: 2))
            .scaleEffect(on ? 1.03 : 1)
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

// MARK: - Chat

private struct Viewer: Identifiable { let id = UUID(); let image: UIImage }

struct ChatView: View {
    @ObservedObject var store: ChatStore
    @StateObject private var recorder = Recorder()
    @StateObject private var player = Player()
    @AppStorage("theme2") private var themeID = "blush"
    @AppStorage("appearance") private var appearance = 0   // 0 system, 1 light, 2 dark
    @AppStorage("textSize") private var textSize = 1        // 0 small, 1 medium, 2 large
    @AppStorage("nudgeID") private var nudgeID = "miss"
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool
    @State private var draft = ""
    @State private var replyTo: Msg?
    @State private var editing: Msg?
    @State private var confirmDelete: Msg?
    @State private var showPicker = false
    @State private var showCamera = false
    @State private var showSettings = false
    @State private var showEmoji = false
    @State private var viewing: Viewer?
    @State private var atBottom = true
    @State private var newCount = 0
    @State private var holding = false
    @State private var cancelDrag = false
    @State private var holdHint = false
    private let quick = ["👍", "❤️", "😂", "😮", "😢", "🙏"]
    private let account: Account
    private let onChange: (Account?) -> Void

    init(store: ChatStore, account: Account, onChange: @escaping (Account?) -> Void) {
        self.store = store
        self.account = account
        self.onChange = onChange
    }

    private var theme: Theme { Theme.named(themeID) }
    private var scheme: ColorScheme? {
        if theme.forceDark { return .dark }
        return appearance == 1 ? .light : appearance == 2 ? .dark : nil
    }
    private var textFont: Font { .system(size: [15, 17, 20][min(max(textSize, 0), 2)], design: .rounded) }

    var body: some View {
        VStack(spacing: 0) {
            header
            messageList
            if !store.connected, let p = store.problem { banner(p) }
            composer
        }
        .background(Wallpaper(theme: theme))
        .tint(theme.accent)
        .font(.system(.body, design: .rounded))
        .preferredColorScheme(scheme)
        .sheet(isPresented: $showSettings) {
            SettingsView(store: store, themeID: $themeID, appearance: $appearance,
                         account: account, onChange: onChange)
                .preferredColorScheme(scheme)
        }
        .fullScreenCover(item: $viewing) { v in PhotoViewer(image: v.image) }
        .confirmationDialog("Delete this message for both of you?",
                            isPresented: Binding(get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } }),
                            titleVisibility: .visible) {
            Button("Delete for everyone", role: .destructive) {
                if let m = confirmDelete { haptic(); store.delete(m.id) }
                confirmDelete = nil
            }
        }
        .navigationBarHidden(true)
        .onAppear { store.chatOpen = true; store.markRead() }
        .onDisappear { store.chatOpen = false; player.stop() }
    }

    // MARK: Header

    private var status: String {
        if store.peerTyping { return "typing…" }
        if !store.connected { return store.problem ?? "connecting…" }
        if store.peerOnline { return "online" }
        if let d = store.peerLastSeen { return "last seen " + lastSeen(d) }
        return "end-to-end encrypted"
    }
    private var dot: Color {
        if !store.connected { return .orange }
        return store.peerOnline || store.peerTyping ? .green : .gray
    }
    private func lastSeen(_ d: Date) -> String {
        let cal = Calendar.current
        let time = d.formatted(date: .omitted, time: .shortened)
        if cal.isDateInToday(d) { return "today at \(time)" }
        if cal.isDateInYesterday(d) { return "yesterday at \(time)" }
        return d.formatted(date: .abbreviated, time: .shortened)
    }

    private var header: some View {
        HStack(spacing: 10) {
            Button { dismiss() } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 19, weight: .bold))
                    .foregroundColor(theme.accent)
                    .frame(width: 30, height: 40)
            }
            ZStack(alignment: .bottomTrailing) {
                Avatar(name: store.peer, size: 44)
                Circle().fill(dot).frame(width: 12, height: 12)
                    .overlay(Circle().stroke(Color.card, lineWidth: 2))
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(store.peer).font(.system(size: 18, weight: .bold, design: .rounded))
                Text(status).font(.caption).lineLimit(1)
                    .foregroundColor(store.peerTyping ? theme.accent : .secondary)
            }
            Spacer()
            Button {
                let p = Buzz.find(nudgeID) ?? Buzz.presets[0]
                store.sendNudge(label: "\(p.emoji) \(p.name)", times: p.times)
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            } label: {
                Image(systemName: "heart.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(theme.gradient))
            }
            Button { showSettings = true } label: {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundColor(theme.accent)
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(theme.accent.opacity(0.12)))
            }
        }
        .padding(.leading, 8).padding(.trailing, 14).padding(.vertical, 10)
        .background(.bar)
        .overlay(Divider(), alignment: .bottom)
    }

    // MARK: Messages

    private var messageList: some View {
        ScrollViewReader { proxy in
            ZStack(alignment: .bottomTrailing) {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        Label("Messages are end-to-end encrypted", systemImage: "lock.fill")
                            .font(.caption2.weight(.medium)).foregroundColor(.secondary)
                            .padding(.horizontal, 12).padding(.vertical, 6)
                            .background(Capsule().fill(Color.bubbleOther.opacity(0.85)))
                            .padding(.vertical, 12)
                        if store.messages.isEmpty && store.pending.isEmpty { emptyState }
                        ForEach(Array(store.messages.enumerated()), id: \.element.id) { i, m in
                            let prev = i > 0 ? store.messages[i - 1] : nil
                            let next = i + 1 < store.messages.count ? store.messages[i + 1] : nil
                            if prev == nil || !Calendar.current.isDate(prev!.date, inSameDayAs: m.date) {
                                dayChip(m.date)
                            }
                            Group {
                                if m.buzz != nil { nudgePill(m) }
                                else { bubble(m, grouped: joins(prev, m), tail: !joins(m, next)) }
                            }
                            .id(m.id)
                        }
                        ForEach(store.pending.filter { $0.moment != true }) { p in pendingBubble(p).id(p.id) }
                        if store.peerTyping { typingBubble }
                        Color.clear.frame(height: 1).id("bottom")
                            .onAppear { atBottom = true; newCount = 0 }
                            .onDisappear { atBottom = false }
                    }
                    .padding(.horizontal, 12).padding(.bottom, 10)
                }
                .simultaneousGesture(TapGesture().onEnded {
                    if showEmoji { withAnimation(.easeOut(duration: 0.2)) { showEmoji = false } }
                    focused = false
                })
                .onChange(of: store.messages.count + store.pending.count) { _ in
                    let mineLast = !store.pending.isEmpty || store.messages.last?.sender == store.me
                    if atBottom || mineLast { scrollDown(proxy) } else { newCount += 1 }
                }
                .onChange(of: store.peerTyping) { t in if t && atBottom { scrollDown(proxy) } }
                .onChange(of: showEmoji) { _ in if atBottom { scrollDown(proxy) } }
                .onAppear { scrollDown(proxy, animated: false) }

                if !atBottom {
                    Button { scrollDown(proxy); newCount = 0 } label: {
                        ZStack(alignment: .topTrailing) {
                            Image(systemName: "chevron.down")
                                .font(.system(size: 15, weight: .bold))
                                .foregroundColor(theme.accent)
                                .frame(width: 42, height: 42)
                                .background(Circle().fill(Color.card))
                                .shadow(color: .black.opacity(0.15), radius: 6, y: 2)
                            if newCount > 0 {
                                Text("\(newCount)")
                                    .font(.caption2.bold()).foregroundColor(.white)
                                    .padding(.horizontal, 6).padding(.vertical, 3)
                                    .background(Capsule().fill(theme.gradient))
                                    .offset(x: 6, y: -6)
                            }
                        }
                    }
                    .padding(14)
                    .transition(.scale.combined(with: .opacity))
                }
            }
        }
    }

    private func nudgePill(_ m: Msg) -> some View {
        Button { Buzz.play(m.buzz ?? []) } label: {
            HStack(spacing: 6) {
                Text(m.text).fontWeight(.bold)
                Text(m.sender == store.me ? "· you sent" : "· from \(m.sender)").foregroundColor(.secondary)
                Image(systemName: "waveform").foregroundColor(theme.accent)
            }
            .font(.subheadline)
            .padding(.horizontal, 14).padding(.vertical, 8)
            .background(Capsule().fill(Color.bubbleOther))
            .shadow(color: .black.opacity(0.06), radius: 3, y: 1)
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
    }

    /// Two messages sit together (no gap, no tail between them).
    private func joins(_ a: Msg?, _ b: Msg?) -> Bool {
        guard let a, let b, a.buzz == nil, b.buzz == nil else { return false }
        return a.sender == b.sender && b.date.timeIntervalSince(a.date) < 300
            && Calendar.current.isDate(a.date, inSameDayAs: b.date)
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Avatar(name: store.peer, size: 84)
            Text("Say hi to \(store.peer)!").font(.title3.bold())
            Text("Only you two can ever read this chat.").font(.subheadline).foregroundColor(.secondary)
            HStack(spacing: 10) {
                Button { store.sendSticker("pair-1", replyTo: nil) } label: {
                    Text("👋  Wave").bold().padding(.horizontal, 18).padding(.vertical, 10)
                        .background(Capsule().fill(theme.gradient)).foregroundColor(.white)
                }
                Button { focused = false; withAnimation { showEmoji = true } } label: {
                    Text("✨ Stickers").bold().padding(.horizontal, 18).padding(.vertical, 10)
                        .background(Capsule().fill(theme.accent.opacity(0.12))).foregroundColor(theme.accent)
                }
            }
        }
        .padding(28)
        .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(Color.card.opacity(0.92)))
        .padding(.top, 50)
    }

    private func scrollDown(_ proxy: ScrollViewProxy, animated: Bool = true) {
        if animated { withAnimation(.easeOut(duration: 0.22)) { proxy.scrollTo("bottom", anchor: .bottom) } }
        else { proxy.scrollTo("bottom", anchor: .bottom) }
    }

    private func dayChip(_ d: Date) -> some View {
        let cal = Calendar.current
        let label = cal.isDateInToday(d) ? "Today"
            : cal.isDateInYesterday(d) ? "Yesterday"
            : d.formatted(.dateTime.weekday(.wide).day().month())
        return Text(label)
            .font(.caption.weight(.semibold)).foregroundColor(.secondary)
            .padding(.horizontal, 12).padding(.vertical, 5)
            .background(Capsule().fill(Color.bubbleOther.opacity(0.9)))
            .shadow(color: .black.opacity(0.05), radius: 2, y: 1)
            .padding(.vertical, 10)
    }

    // MARK: Bubbles

    @ViewBuilder private func bubble(_ m: Msg, grouped: Bool, tail: Bool) -> some View {
        let mine = m.sender == store.me
        let alive = m.deleted != true
        let bigEmoji = alive && m.sticker == nil && m.audio == nil && m.image == nil
            && m.replyTo == nil && TextKit.isBigEmoji(m.text)
        HStack(spacing: 0) {
            if mine { Spacer(minLength: 64) }
            Group {
                if !alive {
                    deletedBody(m, mine: mine, tail: tail)
                } else if let sid = m.sticker, let s = Stickers.find(sid) {
                    VStack(alignment: mine ? .trailing : .leading, spacing: 4) {
                        if let q = replied(m) { quote(q, mine: false).frame(maxWidth: 220) }
                        StickerView(sticker: s, size: 130, gradient: theme.gradient)
                        metaPill(m, mine)
                    }
                } else if bigEmoji {
                    VStack(alignment: mine ? .trailing : .leading, spacing: 2) {
                        Text(m.text).font(.system(size: 54))
                        metaPill(m, mine)
                    }
                } else {
                    regularBody(m, mine: mine, tail: tail)
                }
            }
            .overlay(alignment: mine ? .bottomLeading : .bottomTrailing) {
                if alive && !m.reactions.isEmpty {
                    Text(m.reactions.values.sorted().joined())
                        .font(.system(size: 13))
                        .padding(.horizontal, 6).padding(.vertical, 3)
                        .background(Capsule().fill(Color.bubbleOther))
                        .overlay(Capsule().stroke(Color.chatBG, lineWidth: 2))
                        .shadow(color: .black.opacity(0.1), radius: 2, y: 1)
                        .offset(x: mine ? -4 : 4, y: 16)
                }
            }
            .padding(.bottom, alive && !m.reactions.isEmpty ? 16 : 0)
            .onTapGesture(count: 2) { if alive { haptic(); store.react(m.id, "❤️") } }
            .simultaneousGesture(DragGesture(minimumDistance: 30).onEnded { g in
                if alive && g.translation.width > 60 && abs(g.translation.height) < 30 {
                    haptic(); editing = nil; replyTo = m
                }
            })
            .contextMenu { if alive { menu(for: m, mine: mine) } }
            if !mine { Spacer(minLength: 64) }
        }
        .padding(.top, grouped ? 1 : 8)
    }

    @ViewBuilder private func menu(for m: Msg, mine: Bool) -> some View {
        Button { editing = nil; replyTo = m; focused = true } label: {
            Label("Reply", systemImage: "arrowshape.turn.up.left")
        }
        if mine && !m.text.isEmpty && m.audio == nil && m.sticker == nil {
            Button {
                replyTo = nil; editing = m; draft = m.text; focused = true
            } label: { Label("Edit", systemImage: "pencil") }
        }
        if !m.text.isEmpty {
            Button { UIPasteboard.general.string = m.text } label: { Label("Copy", systemImage: "doc.on.doc") }
        }
        if let d = m.image, let ui = UIImage(data: d) {
            Button { UIImageWriteToSavedPhotosAlbum(ui, nil, nil, nil) } label: {
                Label("Save photo", systemImage: "square.and.arrow.down")
            }
        }
        Divider()
        ForEach(quick, id: \.self) { e in
            Button("\(e)  \(m.reactions[store.me] == e ? "Remove" : "React")") { haptic(); store.react(m.id, e) }
        }
        if mine {
            Divider()
            Button(role: .destructive) { confirmDelete = m } label: {
                Label("Delete for everyone", systemImage: "trash")
            }
        }
    }

    private func replied(_ m: Msg) -> Msg? {
        guard let rid = m.replyTo else { return nil }
        return store.messages.first { $0.id == rid }
    }

    private func regularBody(_ m: Msg, mine: Bool, tail: Bool) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            if let q = replied(m) { quote(q, mine: mine) }
            if let d = m.image, let ui = UIImage(data: d) {
                photo(ui).onTapGesture { viewing = Viewer(image: ui) }
            }
            if let a = m.audio {
                VoiceBubble(id: m.id, data: a, duration: m.duration ?? 0, mine: mine,
                            accent: theme.accent, player: player)
                HStack { Spacer(minLength: 0); meta(m, mine, onBubble: true) }
            } else if m.text.isEmpty {
                HStack { Spacer(minLength: 0); meta(m, mine, onBubble: true) }
            } else {
                HStack(alignment: .lastTextBaseline, spacing: 8) {
                    Text(TextKit.linkified(m.text))
                        .font(textFont)
                        .tint(mine ? .white : theme.accent)
                        .fixedSize(horizontal: false, vertical: true)
                    meta(m, mine, onBubble: true)
                }
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .foregroundColor(mine ? .white : .primary)
        .background(bubbleBackground(mine: mine, tail: tail))
    }

    private func deletedBody(_ m: Msg, mine: Bool, tail: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "nosign")
            Text(mine ? "You deleted this message" : "This message was deleted").italic()
            meta(m, false, onBubble: false)
        }
        .font(.subheadline)
        .foregroundColor(.secondary)
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(BubbleShape(mine: mine, tail: tail).fill(Color.bubbleOther.opacity(0.7)))
    }

    @ViewBuilder private func bubbleBackground(mine: Bool, tail: Bool) -> some View {
        if mine {
            BubbleShape(mine: true, tail: tail).fill(theme.gradient)
        } else {
            BubbleShape(mine: false, tail: tail).fill(Color.bubbleOther)
                .shadow(color: .black.opacity(0.06), radius: 1.5, y: 1)
        }
    }

    private func quote(_ q: Msg, mine: Bool) -> some View {
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 2).fill(mine ? Color.white : theme.accent).frame(width: 3)
            VStack(alignment: .leading, spacing: 1) {
                Text(q.sender == store.me ? "You" : q.sender).font(.caption.bold())
                    .foregroundColor(mine ? .white : theme.accent)
                Text(q.preview).font(.caption).lineLimit(2).opacity(0.85)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 5).padding(.trailing, 8).padding(.leading, 6)
        .background(RoundedRectangle(cornerRadius: 10)
            .fill(mine ? Color.white.opacity(0.18) : theme.accent.opacity(0.08)))
        .fixedSize(horizontal: false, vertical: true)
    }

    private func meta(_ m: Msg, _ mine: Bool, onBubble: Bool) -> some View {
        HStack(spacing: 3) {
            if m.edited == true { Text("edited") }
            Text(m.date.formatted(date: .omitted, time: .shortened))
            if mine && m.deleted != true {
                Ticks(read: m.id <= store.peerReadUpTo, onBubble: onBubble, accent: theme.accent)
            }
        }
        .font(.system(size: 11, weight: .medium, design: .rounded))
        .foregroundColor(mine && onBubble ? .white.opacity(0.85) : .secondary)
        .fixedSize()
    }

    /// Time + ticks in a small pill, for stickers and big emojis (no bubble behind them).
    private func metaPill(_ m: Msg, _ mine: Bool) -> some View {
        meta(m, mine, onBubble: false)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(Capsule().fill(Color.bubbleOther.opacity(0.9)))
    }

    private func photo(_ ui: UIImage) -> some View {
        Image(uiImage: ui).resizable().scaledToFit()
            .frame(maxWidth: 240, maxHeight: 320)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    // Waiting for the server (offline or still sending): faded, with a clock.
    @ViewBuilder private func pendingBubble(_ p: Pending) -> some View {
        HStack {
            Spacer(minLength: 64)
            if let sid = p.sticker, let s = Stickers.find(sid) {
                ZStack(alignment: .bottomTrailing) {
                    StickerView(sticker: s, size: 130, gradient: theme.gradient)
                    Image(systemName: "clock").font(.caption2.bold()).foregroundColor(.secondary)
                }
                .opacity(0.6)
            } else {
                VStack(alignment: .trailing, spacing: 4) {
                    if let d = p.image, let ui = UIImage(data: d) { photo(ui) }
                    HStack(alignment: .lastTextBaseline, spacing: 8) {
                        if p.audio != nil { Label("Voice message", systemImage: "mic.fill") }
                        if !p.text.isEmpty { Text(p.text).font(textFont) }
                        Image(systemName: "clock").font(.system(size: 10, weight: .bold))
                    }
                }
                .padding(.horizontal, 12).padding(.vertical, 8)
                .foregroundColor(.white)
                .background(BubbleShape(mine: true, tail: true).fill(theme.gradient).opacity(0.55))
            }
        }
        .padding(.top, 6)
    }

    private var typingBubble: some View {
        HStack {
            TypingDots()
                .padding(.horizontal, 16).padding(.vertical, 13)
                .background(BubbleShape(mine: false, tail: true).fill(Color.bubbleOther))
            Spacer()
        }
        .padding(.top, 8)
        .transition(.opacity)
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
            .padding(.horizontal, 16).padding(.vertical, 9)
            .background(Color.orange)
        }
    }

    // MARK: Composer

    private var composer: some View {
        VStack(spacing: 0) {
            if let e = editing {
                contextBar(icon: "pencil", title: "Editing message", text: e.preview) {
                    editing = nil; draft = ""
                }
            } else if let r = replyTo {
                contextBar(icon: "arrowshape.turn.up.left.fill",
                           title: "Replying to \(r.sender == store.me ? "yourself" : r.sender)", text: r.preview) {
                    replyTo = nil
                }
            }
            if holdHint {
                Text("Hold the mic to record, release to send")
                    .font(.caption).foregroundColor(.secondary)
                    .padding(.top, 6)
                    .transition(.opacity)
            }
            inputBar
            if showEmoji {
                EmojiPanel(gradient: theme.gradient,
                           onEmoji: { draft += $0 },
                           onSticker: { id in
                               haptic()
                               store.sendSticker(id, replyTo: replyTo?.id)
                               replyTo = nil
                           })
                    .transition(.move(edge: .bottom))
            }
        }
        .background(.bar)
    }

    private func contextBar(icon: String, title: String, text: String, onClose: @escaping () -> Void) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon).foregroundColor(theme.accent)
            RoundedRectangle(cornerRadius: 2).fill(theme.accent).frame(width: 3)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.caption.bold()).foregroundColor(theme.accent)
                Text(text).font(.caption).lineLimit(1).foregroundColor(.secondary)
            }
            Spacer()
            Button { withAnimation { onClose() } } label: {
                Image(systemName: "xmark.circle.fill").font(.title3).foregroundColor(.secondary)
            }
        }
        .frame(height: 42)
        .padding(.horizontal, 14).padding(.top, 6)
    }

    private var hasText: Bool { !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private var inputBar: some View {
        HStack(spacing: 8) {
            Menu {
                Button { showPicker = true } label: { Label("Photo library", systemImage: "photo.on.rectangle") }
                Button { showCamera = true } label: { Label("Camera", systemImage: "camera") }
                Button { focused = false; withAnimation { showEmoji = true } } label: {
                    Label("Stickers", systemImage: "face.smiling")
                }
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundColor(theme.accent)
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(theme.accent.opacity(0.12)))
            }
            .sheet(isPresented: $showPicker) {
                PhotoPicker(isPresented: $showPicker) { img in
                    haptic()
                    store.sendImage(img, replyTo: replyTo?.id)
                    replyTo = nil
                }
            }
            .fullScreenCover(isPresented: $showCamera) {
                CameraPicker(isPresented: $showCamera) { img in
                    haptic()
                    store.sendImage(img, replyTo: replyTo?.id)
                    replyTo = nil
                }
                .ignoresSafeArea()
            }

            if recorder.recording {
                HStack(spacing: 10) {
                    Circle().fill(Color.red).frame(width: 10, height: 10)
                        .scaleEffect(1 + CGFloat(recorder.level) * 0.7)
                    Text(VoiceBubble.time(recorder.elapsed))
                        .font(.system(size: 16, weight: .semibold, design: .rounded).monospacedDigit())
                    Spacer()
                    Text(cancelDrag ? "Release to cancel" : "‹ Slide to cancel")
                        .font(.footnote).foregroundColor(cancelDrag ? .red : .secondary)
                }
                .padding(.horizontal, 16).padding(.vertical, 10)
                .background(Capsule().fill(Color.field))
            } else {
                HStack(spacing: 8) {
                    TextField(editing != nil ? "Edit message" : "Message", text: $draft)
                        .font(textFont)
                        .focused($focused)
                        .onChange(of: draft) { d in if !d.isEmpty && editing == nil { store.typing() } }
                        .onChange(of: focused) { f in if f && showEmoji { withAnimation { showEmoji = false } } }
                        .onSubmit(sendDraft)
                        .submitLabel(.send)
                    Button {
                        if showEmoji {
                            withAnimation { showEmoji = false }
                            focused = true
                        } else {
                            focused = false
                            withAnimation(.easeOut(duration: 0.2)) { showEmoji = true }
                        }
                    } label: {
                        Image(systemName: showEmoji ? "keyboard" : "face.smiling")
                            .font(.system(size: 20)).foregroundColor(.secondary)
                    }
                }
                .padding(.horizontal, 16).padding(.vertical, 10)
                .background(Capsule().fill(Color.field))
            }

            if hasText || editing != nil {
                Button(action: sendDraft) {
                    Image(systemName: editing != nil ? "checkmark" : "paperplane.fill")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundColor(.white)
                        .rotationEffect(.degrees(editing != nil ? 0 : 45))
                        .offset(x: editing != nil ? 0 : -1)
                        .frame(width: 40, height: 40)
                        .background(Circle().fill(theme.gradient))
                        .opacity(hasText ? 1 : 0.4)
                }
                .disabled(!hasText)
                .transition(.scale)
            } else {
                micButton.transition(.scale)
            }
        }
        .animation(.spring(response: 0.25), value: hasText)
        .padding(.horizontal, 12).padding(.vertical, 8)
    }

    private var micButton: some View {
        Image(systemName: "mic.fill")
            .font(.system(size: 17, weight: .bold))
            .foregroundColor(.white)
            .frame(width: 40, height: 40)
            .background(Circle().fill(theme.gradient))
            .scaleEffect(holding ? 1.35 : 1)
            .animation(.spring(response: 0.25), value: holding)
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { g in
                    if !holding {
                        holding = true
                        holdHint = false
                        player.stop()
                        recorder.start()
                    }
                    cancelDrag = g.translation.width < -80
                }
                .onEnded { g in
                    holding = false
                    let wasRecording = recorder.recording
                    let send = g.translation.width >= -80
                    if let v = recorder.stop(send: send) {
                        haptic()
                        store.sendVoice(v.0, duration: v.1, replyTo: replyTo?.id)
                        replyTo = nil
                    } else if send && !wasRecording || (send && recorder.elapsed < 0.8) {
                        withAnimation { holdHint = true }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { withAnimation { holdHint = false } }
                    }
                    cancelDrag = false
                })
    }

    private func sendDraft() {
        let t = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        haptic()
        if let e = editing {
            if t != e.text { store.edit(e.id, t) }
            editing = nil
        } else {
            store.send(t, replyTo: replyTo?.id)
            replyTo = nil
        }
        draft = ""
    }

    private func haptic() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
}

// MARK: - Settings

struct SettingsView: View {
    @ObservedObject var store: ChatStore
    @Binding var themeID: String
    @Binding var appearance: Int
    let account: Account
    var onChange: (Account?) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var testing = false
    @State private var testResult: String?
    @State private var serverText = ""
    @State private var bark = UserDefaults.standard.string(forKey: "barkURL") ?? ""
    @State private var barkSaved = false
    @State private var confirmLogout = false
    @AppStorage("textSize") private var textSize = 1
    @AppStorage("appLock") private var lockOn = false
    @AppStorage("msgBuzz") private var msgBuzz = "msg"
    @AppStorage("customBuzz") private var customData = Data()

    private var theme: Theme { Theme.named(themeID) }
    private var version: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "" }

    var body: some View {
        NavigationView {
            Form {
                Section {
                    HStack(spacing: 14) {
                        Avatar(name: account.me, size: 60)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(account.me).font(.title3.bold())
                            Text("Paired with \(store.peer) \(Config.avatar(store.peer))")
                                .font(.subheadline).foregroundColor(.secondary)
                        }
                    }
                    .padding(.vertical, 6)
                }

                Section {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 3), spacing: 14) {
                        ForEach(Theme.all) { t in
                            Button { withAnimation { themeID = t.id } } label: {
                                ThemeCard(theme: t, selected: t.id == themeID)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 8)
                    Picker("Appearance", selection: $appearance) {
                        Text("System").tag(0)
                        Text("Light").tag(1)
                        Text("Dark").tag(2)
                    }
                    .pickerStyle(.segmented)
                    .disabled(theme.forceDark)
                } header: { Text("Theme") } footer: {
                    if theme.forceDark { Text("Midnight is always dark.") }
                }

                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Text size")
                        Picker("Text size", selection: $textSize) {
                            Text("Small").tag(0)
                            Text("Medium").tag(1)
                            Text("Large").tag(2)
                        }
                        .pickerStyle(.segmented)
                    }
                    .padding(.vertical, 4)
                    Toggle(isOn: $lockOn) {
                        Label("Lock with Face ID / passcode", systemImage: "lock.shield")
                    }
                } header: { Text("Chats") }

                Section {
                    Picker("New message vibration", selection: $msgBuzz) {
                        Text("Off").tag("off")
                        Text("💬 Short double").tag("msg")
                        ForEach(Buzz.all) { p in Text("\(p.emoji) \(p.name)").tag(p.id) }
                    }
                    Button {
                        if let b = Buzz.find(msgBuzz) { Buzz.play(b.times) }
                    } label: { Label("Feel it", systemImage: "hand.tap") }
                    .disabled(msgBuzz == "off")
                } header: { Text("Vibrations") } footer: {
                    Text("Messages and Miss you buzzes vibrate in these patterns while Pair is open. Make your own patterns from the home screen. iOS doesn't let any app vibrate while it's closed; use Bark below if you want an alert then.")
                }

                Section {
                    HStack(spacing: 10) {
                        Circle().fill(store.connected ? Color.green : Color.orange).frame(width: 10, height: 10)
                        Text(store.connected ? "Connected · encrypted" : (store.problem ?? "Connecting…"))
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
                    TextField("https://api.day.app/…", text: $bark)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    Button(barkSaved ? "Saved ✓" : "Save") {
                        store.setBark(bark)
                        barkSaved = true
                    }
                } header: { Text("Notifications") } footer: {
                    Text("Install the free Bark app, copy the address it shows, and paste it here. You'll get “New message from \(store.peer)” when Pair is closed. Message text is never sent.")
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
                    HStack(spacing: 14) {
                        LogoMark(size: 44)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(Brand.name) \(version)").font(.headline)
                            Text("End-to-end encrypted with ChaCha20-Poly1305. Your key never leaves your phones.")
                                .font(.caption).foregroundColor(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                    Button("Log out of this phone", role: .destructive) { confirmLogout = true }
                } header: { Text("About") }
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
            } message: {
                Text("Only needed to change your secret phrase. Messages stay safe on the server.")
            }
        }
        .tint(theme.accent)
        .font(.system(.body, design: .rounded))
    }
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
                    .onEnded { _ in withAnimation(.spring()) { scale = 1 } })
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
