import SwiftUI
import UIKit

// MARK: - Decoded image cache (photos are decoded once, not on every redraw)

enum ImageCache {
    private static let cache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.countLimit = 120
        return c
    }()
    static func get(_ key: String, _ data: Data) -> UIImage? {
        if let i = cache.object(forKey: key as NSString) { return i }
        guard let i = UIImage(data: data) else { return nil }
        cache.setObject(i, forKey: key as NSString)
        return i
    }
}

private struct Viewer: Identifiable { let id = UUID(); let image: UIImage }

// MARK: - Chat screen

struct ChatView: View {
    @ObservedObject var store: ChatStore
    @StateObject private var player = Player()
    @AppStorage("theme2") private var themeID = "blush"
    @AppStorage("appearance") private var appearance = 0
    @AppStorage("textSize") private var textSize = 1
    @AppStorage("nudgeID") private var nudgeID = "miss"
    @AppStorage("hiddenMsgs") private var hiddenRaw = ""
    @Environment(\.dismiss) private var dismiss
    @State private var replyTo: Msg?
    @State private var editing: Msg?
    @State private var action: Msg?
    @State private var confirmDelete: Msg?
    @State private var showSettings = false
    @State private var showEmoji = false
    @State private var viewing: Viewer?
    @State private var atBottom = true
    @State private var newCount = 0
    @State private var focusTick = 0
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
    private var hidden: Set<Int> { Set(hiddenRaw.split(separator: ",").compactMap { Int($0) }) }

    var body: some View {
        VStack(spacing: 0) {
            header
            messageList
            if !store.connected, let p = store.problem { banner(p) }
            Composer(store: store, theme: theme, textFont: textFont, player: player,
                     replyTo: $replyTo, editing: $editing, showEmoji: $showEmoji, focusTick: focusTick)
        }
        .background(Wallpaper(theme: theme))
        .overlay { if let m = action { actionSheet(m) } }
        .tint(theme.accent)
        .font(.system(.body, design: .rounded))
        .preferredColorScheme(scheme)
        .navigationBarHidden(true)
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
                HStack(spacing: 2) {
                    Image(systemName: "chevron.left").font(.system(size: 19, weight: .bold))
                    if store.unread > 0 && !store.chatOpen { Text("\(store.unread)").font(.subheadline.bold()) }
                }
                .foregroundColor(theme.accent)
                .frame(minWidth: 28, minHeight: 40)
            }
            ZStack(alignment: .bottomTrailing) {
                Avatar(name: store.peer, size: 42)
                Circle().fill(dot).frame(width: 12, height: 12)
                    .overlay(Circle().stroke(Color.card, lineWidth: 2))
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(store.peer).font(.system(size: 17, weight: .bold, design: .rounded))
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
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(width: 38, height: 38)
                    .background(Circle().fill(theme.gradient))
            }
            Button { showSettings = true } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundColor(theme.accent)
                    .frame(width: 38, height: 38)
                    .background(Circle().fill(theme.accent.opacity(0.12)))
            }
        }
        .padding(.leading, 8).padding(.trailing, 12).padding(.vertical, 8)
        .background(.bar)
        .overlay(Divider(), alignment: .bottom)
    }

    // MARK: Messages

    private var messageList: some View {
        let hide = hidden
        let list = store.messages.filter { !hide.contains($0.id) }
        return ScrollViewReader { proxy in
            ZStack(alignment: .bottomTrailing) {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        Label("Messages are end-to-end encrypted", systemImage: "lock.fill")
                            .font(.caption2.weight(.medium)).foregroundColor(.secondary)
                            .padding(.horizontal, 12).padding(.vertical, 6)
                            .background(Capsule().fill(Color.bubbleOther.opacity(0.85)))
                            .padding(.vertical, 12)
                        if list.isEmpty && store.pending.isEmpty { emptyState }
                        ForEach(Array(list.enumerated()), id: \.element.id) { i, m in
                            let prev = i > 0 ? list[i - 1] : nil
                            let next = i + 1 < list.count ? list[i + 1] : nil
                            if prev == nil || !Calendar.current.isDate(prev!.date, inSameDayAs: m.date) {
                                dayChip(m.date)
                            }
                            Group {
                                if m.buzz != nil { nudgePill(m) }
                                else { bubble(m, grouped: joins(prev, m), tail: !joins(m, next)) }
                            }
                            .id(m.id)
                        }
                        ForEach(store.pending.filter { $0.moment != true && $0.silent != true }) { p in pendingBubble(p).id(p.id) }
                        if store.peerTyping { typingBubble }
                        Color.clear.frame(height: 1).id("bottom")
                            .onAppear { atBottom = true; newCount = 0 }
                            .onDisappear { atBottom = false }
                    }
                    .padding(.horizontal, 10).padding(.bottom, 8)
                }
                .simultaneousGesture(TapGesture().onEnded {
                    if showEmoji { withAnimation(.easeOut(duration: 0.2)) { showEmoji = false } }
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                })
                .onChange(of: store.messages.count + store.pending.count) { _ in
                    let mineLast = !store.pending.isEmpty || store.messages.last?.sender == store.me
                    if atBottom || mineLast { scrollDown(proxy) } else { newCount += 1 }
                }
                .onChange(of: store.peerTyping) { t in if t && atBottom { scrollDown(proxy) } }
                .onChange(of: showEmoji) { _ in if atBottom { scrollDown(proxy) } }
                .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
                    if atBottom { DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { scrollDown(proxy) } }
                }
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
                }
            }
        }
    }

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
            Button { store.sendSticker("pair-1", replyTo: nil) } label: {
                Text("👋  Wave").bold().padding(.horizontal, 20).padding(.vertical, 10)
                    .background(Capsule().fill(theme.gradient)).foregroundColor(.white)
            }
        }
        .padding(28)
        .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(Color.card.opacity(0.94)))
        .padding(.top, 50)
    }

    private func scrollDown(_ proxy: ScrollViewProxy, animated: Bool = true) {
        if animated { withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo("bottom", anchor: .bottom) } }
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
            .background(Capsule().fill(Color.bubbleOther.opacity(0.92)))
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
            if mine { Spacer(minLength: 60) }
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
            .onLongPressGesture(minimumDuration: 0.3) { openActions(m) }
            .simultaneousGesture(DragGesture(minimumDistance: 30).onEnded { g in
                if alive && g.translation.width > 60 && abs(g.translation.height) < 30 {
                    haptic(); editing = nil; replyTo = m; focusTick += 1
                }
            })
            if !mine { Spacer(minLength: 60) }
        }
        .padding(.top, grouped ? 1 : 8)
    }

    private func openActions(_ m: Msg) {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { action = m }
    }

    private func replied(_ m: Msg) -> Msg? {
        guard let rid = m.replyTo else { return nil }
        return store.messages.first { $0.id == rid }
    }

    private func regularBody(_ m: Msg, mine: Bool, tail: Bool) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            if let q = replied(m) { quote(q, mine: mine) }
            if let d = m.image, let ui = ImageCache.get("m\(m.id)", d) {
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
        .background(BubbleShape(mine: mine, tail: tail).fill(Color.bubbleOther.opacity(0.75)))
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

    private func metaPill(_ m: Msg, _ mine: Bool) -> some View {
        meta(m, mine, onBubble: false)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(Capsule().fill(Color.bubbleOther.opacity(0.92)))
    }

    private func photo(_ ui: UIImage) -> some View {
        Image(uiImage: ui).resizable().scaledToFit()
            .frame(maxWidth: 240, maxHeight: 320)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func nudgePill(_ m: Msg) -> some View {
        HStack(spacing: 6) {
            Text(m.text).fontWeight(.bold)
            Text(m.sender == store.me ? "· you sent" : "· from \(m.sender)").foregroundColor(.secondary)
            Image(systemName: "waveform").foregroundColor(theme.accent)
        }
        .font(.subheadline)
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(Capsule().fill(Color.bubbleOther))
        .shadow(color: .black.opacity(0.06), radius: 3, y: 1)
        .onTapGesture { Buzz.play(m.buzz ?? []) }
        .onLongPressGesture(minimumDuration: 0.3) { openActions(m) }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
    }

    @ViewBuilder private func pendingBubble(_ p: Pending) -> some View {
        HStack {
            Spacer(minLength: 60)
            if let sid = p.sticker, let s = Stickers.find(sid) {
                ZStack(alignment: .bottomTrailing) {
                    StickerView(sticker: s, size: 130, gradient: theme.gradient)
                    Image(systemName: "clock").font(.caption2.bold()).foregroundColor(.secondary)
                }
                .opacity(0.6)
            } else {
                VStack(alignment: .trailing, spacing: 4) {
                    if let d = p.image, let ui = ImageCache.get("p\(p.id)", d) { photo(ui) }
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

    // MARK: Long-press panel (WhatsApp style)

    private func actionSheet(_ m: Msg) -> some View {
        let mine = m.sender == store.me
        let alive = m.deleted != true
        return ZStack(alignment: .bottom) {
            Color.black.opacity(0.35).ignoresSafeArea()
                .onTapGesture { closeActions() }
                .transition(.opacity)
            VStack(spacing: 10) {
                if alive && m.buzz == nil {
                    HStack(spacing: 2) {
                        ForEach(quick, id: \.self) { e in
                            Button {
                                haptic(); store.react(m.id, e); closeActions()
                            } label: {
                                Text(e).font(.system(size: 30))
                                    .frame(width: 50, height: 50)
                                    .background(Circle().fill(m.reactions[store.me] == e ? theme.accent.opacity(0.2) : Color.clear))
                            }
                        }
                    }
                    .padding(6)
                    .background(Capsule().fill(Color.card))
                    .shadow(color: .black.opacity(0.15), radius: 10, y: 4)
                }
                Text(m.preview)
                    .lineLimit(3)
                    .font(.subheadline)
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.card.opacity(0.9)))
                VStack(spacing: 0) {
                    if alive { actionRow("Reply", "arrowshape.turn.up.left") { editing = nil; replyTo = m; focusTick += 1 } }
                    if alive && !m.text.isEmpty && m.buzz == nil {
                        actionRow("Copy", "doc.on.doc") { UIPasteboard.general.string = m.text }
                    }
                    if alive && mine && !m.text.isEmpty && m.audio == nil && m.sticker == nil && m.buzz == nil {
                        actionRow("Edit", "pencil") { replyTo = nil; editing = m; focusTick += 1 }
                    }
                    if let d = m.image, let ui = ImageCache.get("m\(m.id)", d) {
                        actionRow("Save photo", "square.and.arrow.down") { UIImageWriteToSavedPhotosAlbum(ui, nil, nil, nil) }
                    }
                    if let b = m.buzz { actionRow("Feel it again", "waveform") { Buzz.play(b) } }
                    actionRow("Delete for me", "trash", destructive: true) {
                        hiddenRaw += (hiddenRaw.isEmpty ? "" : ",") + String(m.id)
                    }
                    if mine && alive {
                        actionRow("Delete for everyone", "trash.fill", destructive: true) { confirmDelete = m }
                    }
                }
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.card))
                Button { closeActions() } label: {
                    Text("Cancel").font(.headline)
                        .frame(maxWidth: .infinity).padding(15)
                        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.card))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 12).padding(.bottom, 10)
            .transition(.move(edge: .bottom))
        }
    }

    private func actionRow(_ title: String, _ icon: String, destructive: Bool = false,
                           _ act: @escaping () -> Void) -> some View {
        Button { closeActions(); act() } label: {
            HStack {
                Text(title)
                Spacer()
                Image(systemName: icon)
            }
            .font(.body.weight(.medium))
            .foregroundColor(destructive ? .red : .primary)
            .padding(.horizontal, 18).padding(.vertical, 14)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(Divider().padding(.leading, 18), alignment: .bottom)
    }

    private func closeActions() {
        withAnimation(.easeOut(duration: 0.2)) { action = nil }
    }

    private func haptic() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
}

// MARK: - Composer (its own view, so typing only redraws this bar: smooth keyboard)

struct Composer: View {
    @ObservedObject var store: ChatStore
    let theme: Theme
    let textFont: Font
    let player: Player
    @Binding var replyTo: Msg?
    @Binding var editing: Msg?
    @Binding var showEmoji: Bool
    let focusTick: Int

    @StateObject private var recorder = Recorder()
    @FocusState private var focused: Bool
    @State private var draft = ""
    @State private var showPicker = false
    @State private var showCamera = false
    @State private var holding = false
    @State private var cancelDrag = false
    @State private var holdHint = false

    private var hasText: Bool { !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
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
        .onChange(of: focusTick) { _ in focused = true }
        .onChange(of: editing?.id) { _ in draft = editing?.text ?? "" }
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
            Button { onClose() } label: {
                Image(systemName: "xmark.circle.fill").font(.title3).foregroundColor(.secondary)
            }
        }
        .frame(height: 42)
        .padding(.horizontal, 14).padding(.top, 6)
    }

    private var inputBar: some View {
        HStack(spacing: 8) {
            Menu {
                Button { showCamera = true } label: { Label("Camera", systemImage: "camera") }
                Button { showPicker = true } label: { Label("Photo library", systemImage: "photo.on.rectangle") }
                Button { focused = false; showEmoji = true } label: { Label("Stickers", systemImage: "face.smiling") }
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundColor(theme.accent)
                    .frame(width: 38, height: 38)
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
                        .onChange(of: focused) { f in if f && showEmoji { showEmoji = false } }
                        .onSubmit(sendDraft)
                        .submitLabel(.send)
                    Button {
                        if showEmoji {
                            showEmoji = false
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
                        .frame(width: 38, height: 38)
                        .background(Circle().fill(theme.gradient))
                        .opacity(hasText ? 1 : 0.4)
                }
                .disabled(!hasText)
            } else {
                micButton
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
    }

    private var micButton: some View {
        Image(systemName: "mic.fill")
            .font(.system(size: 17, weight: .bold))
            .foregroundColor(.white)
            .frame(width: 38, height: 38)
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
                    let send = g.translation.width >= -80
                    if let v = recorder.stop(send: send) {
                        haptic()
                        store.sendVoice(v.0, duration: v.1, replyTo: replyTo?.id)
                        replyTo = nil
                    } else if send {
                        holdHint = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { holdHint = false }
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
