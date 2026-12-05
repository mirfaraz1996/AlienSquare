import SwiftUI
import UIKit
import AudioToolbox
import CoreHaptics
import CoreImage
import CoreImage.CIFilterBuiltins

// MARK: - Vibration patterns ("Miss you" buzzes)

struct BuzzPattern: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    var emoji: String
    var times: [Double]          // when each buzz starts, in seconds
}

enum Buzz {
    static let presets: [BuzzPattern] = [
        BuzzPattern(id: "miss", name: "Miss you", emoji: "💗", times: [0, 0.22, 0.72, 0.94]),
        BuzzPattern(id: "heart", name: "Heartbeat", emoji: "❤️", times: [0, 0.18, 0.9, 1.08, 1.8, 1.98]),
        BuzzPattern(id: "think", name: "Thinking of you", emoji: "💭", times: [0, 0.15, 0.3]),
        BuzzPattern(id: "hug", name: "Hug", emoji: "🤗", times: [0, 0.6, 1.2]),
        BuzzPattern(id: "call", name: "Call me", emoji: "📞", times: [0, 0.12, 0.24, 0.36, 1.0, 1.12, 1.24, 1.36]),
    ]
    static let message = BuzzPattern(id: "msg", name: "Short double", emoji: "💬", times: [0, 0.15])

    static func custom() -> [BuzzPattern] {
        guard let d = UserDefaults.standard.data(forKey: "customBuzz"),
              let list = try? JSONDecoder().decode([BuzzPattern].self, from: d) else { return [] }
        return list
    }
    static var all: [BuzzPattern] { presets + custom() }
    static func find(_ id: String) -> BuzzPattern? { ([message] + all).first { $0.id == id } }

    private static var engine: CHHapticEngine?

    /// Plays a pattern. iPhone 8 and newer get real vibration bursts; iPhone 7 gets strong taps.
    /// In the background only the classic vibration works, so buzzes are spaced out a little
    /// (keeping the same rhythm) because each one lasts about 0.4 s.
    static func play(_ times: [Double], background: Bool = false) {
        let t = times.prefix(40).map { min(max($0, 0), 8) }
        if background {
            let gaps = zip(t.dropFirst(), t).map { $0 - $1 }.filter { $0 > 0 }
            let stretch = max(1, 0.45 / (gaps.min() ?? 0.45))
            for x in t {
                DispatchQueue.main.asyncAfter(deadline: .now() + min(x * stretch, 12)) {
                    AudioServicesPlaySystemSound(kSystemSoundID_Vibrate)
                }
            }
            return
        }
        if CHHapticEngine.capabilitiesForHardware().supportsHaptics {
            do {
                if engine == nil { engine = try CHHapticEngine() }
                try engine?.start()
                let events = t.map {
                    CHHapticEvent(eventType: .hapticContinuous, parameters: [
                        CHHapticEventParameter(parameterID: .hapticIntensity, value: 1),
                        CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.6),
                    ], relativeTime: $0, duration: 0.13)
                }
                let player = try engine?.makePlayer(with: CHHapticPattern(events: events, parameters: []))
                try player?.start(atTime: CHHapticTimeImmediate)
                return
            } catch {
                engine = nil
            }
        }
        let g = UIImpactFeedbackGenerator(style: .heavy)
        g.prepare()
        for x in t { DispatchQueue.main.asyncAfter(deadline: .now() + x) { g.impactOccurred() } }
    }
}

/// Little timeline of a pattern's buzzes.
struct BuzzDots: View {
    let times: [Double]
    var color: Color
    var body: some View {
        let end = max(times.last ?? 0, 0.3)
        ZStack(alignment: .leading) {
            Capsule().fill(color.opacity(0.12)).frame(width: 130, height: 4)
            ForEach(times.indices, id: \.self) { i in
                Capsule().fill(color).frame(width: 6, height: 12)
                    .offset(x: CGFloat(times[i] / end) * 124)
            }
        }
        .frame(width: 130, height: 12, alignment: .leading)
    }
}

// MARK: - Photo filters for Instants

enum PhotoFilter: String, CaseIterable, Identifiable {
    case original = "Original"
    case bright = "Bright"
    case glow = "Glow"
    case mono = "B&W"
    var id: String { rawValue }

    private static let ctx = CIContext()

    func apply(_ img: UIImage) -> UIImage {
        guard self != .original, let input = CIImage(image: img) else { return img }
        var out = input
        switch self {
        case .bright:   // lifts light and colour: fresh, sunny skin
            let e = CIFilter.exposureAdjust(); e.inputImage = out; e.ev = 0.35
            out = e.outputImage ?? out
            let v = CIFilter.vibrance(); v.inputImage = out; v.amount = 0.35
            out = v.outputImage ?? out
            let c = CIFilter.colorControls(); c.inputImage = out; c.contrast = 1.04; c.saturation = 1.05
            out = c.outputImage ?? out
        case .glow:     // softens skin, adds a warm glow
            let blur = CIFilter.gaussianBlur()
            blur.inputImage = out.clampedToExtent()
            blur.radius = Float(max(input.extent.width, input.extent.height) / 170)
            if let b = blur.outputImage?.cropped(to: input.extent) {
                let m = CIFilter.colorMatrix(); m.inputImage = b; m.aVector = CIVector(x: 0, y: 0, z: 0, w: 0.4)
                if let soft = m.outputImage { out = soft.composited(over: out) }
            }
            let c = CIFilter.colorControls(); c.inputImage = out
            c.brightness = 0.04; c.saturation = 1.08; c.contrast = 0.97
            out = c.outputImage ?? out
            let w = CIFilter.colorMatrix(); w.inputImage = out
            w.rVector = CIVector(x: 1.05, y: 0, z: 0, w: 0)
            w.gVector = CIVector(x: 0, y: 1.01, z: 0, w: 0)
            w.bVector = CIVector(x: 0, y: 0, z: 0.95, w: 0)
            out = w.outputImage ?? out
        case .mono:
            let n = CIFilter.photoEffectNoir(); n.inputImage = out
            out = n.outputImage ?? out
        case .original:
            break
        }
        guard let cg = Self.ctx.createCGImage(out, from: input.extent) else { return img }
        return UIImage(cgImage: cg)
    }
}

// MARK: - Main: owns the connection, shows the tabs, pushes the chat

private struct MomentGroup: Identifiable { let id = UUID(); let items: [Moment]; var start = 0 }

struct MainView: View {
    let account: Account
    let onChange: (Account?) -> Void
    @StateObject private var store: ChatStore
    @Environment(\.scenePhase) private var phase
    @AppStorage("theme2") private var themeID = "blush"
    @AppStorage("appearance") private var appearance = 0
    @AppStorage("nudgeID") private var nudgeID = "miss"
    @AppStorage("customBuzz") private var customData = Data()
    @AppStorage("seenMoments") private var seenRaw = ""
    @State private var tab = 0
    @State private var openChat = false
    @State private var showPatterns = false
    @State private var recordPattern = false
    @State private var composing = false
    @State private var viewing: MomentGroup?
    @State private var toast: String?
    @State private var pulse = false
    @State private var stayTimer: Task<Void, Never>?

    init(account: Account, onChange: @escaping (Account?) -> Void) {
        self.account = account
        self.onChange = onChange
        _store = StateObject(wrappedValue: ChatStore(account: account, peer: Config.other(account.me)))
    }

    private var theme: Theme { Theme.named(themeID) }
    private var scheme: ColorScheme? {
        if theme.forceDark { return .dark }
        return appearance == 1 ? .light : appearance == 2 ? .dark : nil
    }
    private var nudge: BuzzPattern { Buzz.find(nudgeID) ?? Buzz.presets[0] }
    private var seen: Set<Int> { Set(seenRaw.split(separator: ",").compactMap { Int($0) }) }
    private var freshInstants: Int { store.liveMoments(of: store.peer).filter { !seen.contains($0.id) }.count }

    var body: some View {
        NavigationView {
            ZStack(alignment: .top) {
                TabView(selection: $tab) {
                    chatsTab
                        .tabItem { Label("Chats", systemImage: "bubble.left.and.bubble.right.fill") }
                        .badge(store.unread)
                        .tag(0)
                    instantsTab
                        .tabItem { Label("Instants", systemImage: "sparkles") }
                        .badge(freshInstants)
                        .tag(1)
                    DatesTab(store: store, theme: theme)
                        .tabItem { Label("Dates", systemImage: "calendar") }
                        .badge(store.upcoming.first?.daysLeft() == 0 ? 1 : 0)
                        .tag(2)
                    buzzTab
                        .tabItem { Label("Buzz", systemImage: "heart.circle.fill") }
                        .tag(3)
                    SettingsView(store: store, themeID: $themeID, appearance: $appearance,
                                 account: account, onChange: onChange, inSheet: false)
                        .tabItem { Label("Settings", systemImage: "gearshape.fill") }
                        .tag(4)
                }
                NavigationLink(destination: ChatView(store: store, account: account, onChange: onChange),
                               isActive: $openChat) { EmptyView() }
                    .hidden()
                if let t = toast {
                    Text(t)
                        .font(.subheadline.bold())
                        .padding(.horizontal, 18).padding(.vertical, 12)
                        .background(Capsule().fill(Color.card))
                        .shadow(color: .black.opacity(0.15), radius: 10, y: 4)
                        .padding(.top, 6)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .navigationBarHidden(true)
        }
        .navigationViewStyle(.stack)
        .tint(theme.accent)
        .font(.system(.body, design: .rounded))
        .preferredColorScheme(scheme)
        .sheet(isPresented: $showPatterns) { PatternsView(theme: theme).preferredColorScheme(scheme) }
        .sheet(isPresented: $recordPattern) {
            PatternRecorder(theme: theme) { p in
                customData = (try? JSONEncoder().encode(Buzz.custom() + [p])) ?? customData
                nudgeID = p.id
            }
            .preferredColorScheme(scheme)
        }
        .fullScreenCover(isPresented: $composing) {
            InstantComposer(theme: theme, peer: store.peer) { img, caption in
                store.postMoment(img, caption: caption)
                show("Instant shared ✨")
            }
        }
        .fullScreenCover(item: $viewing) { g in
            MomentViewer(moments: g.items, me: store.me, theme: theme, start: g.start,
                         onSeen: { id in if !seen.contains(id) { seenRaw += (seenRaw.isEmpty ? "" : ",") + String(id) } },
                         onHeart: { _ in store.send("❤️ Loved your instant", replyTo: nil) },
                         onDelete: { m in store.delete(m.id) })
        }
        .onAppear {
            store.onLive = { p in
                let away = !store.isActive
                if p.kind == "nudge" {
                    Buzz.play(p.buzz ?? Buzz.presets[0].times, background: away)
                } else if p.kind == "msg" && !(store.chatOpen && !away) {
                    let id = UserDefaults.standard.string(forKey: "msgBuzz") ?? "msg"
                    if id != "off", let b = Buzz.find(id) { Buzz.play(b.times, background: away) }
                } else if p.kind == "msg" {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                }
                if !away && p.kind == "event" {
                    show("📅 \(store.peer) marked \(p.emoji ?? "") \(p.text ?? "a date")")
                }
                if away && ["msg", "nudge", "moment", "event", "dayphoto"].contains(p.kind) {
                    LocalAlert.post(title: store.peer, body: LocalAlert.text(for: p))
                }
            }
            if !store.connected { store.connect() }
        }
        .onChange(of: phase) { p in
            store.isActive = (p == .active)
            if p == .active {
                stayTimer?.cancel()
                KeepAlive.shared.stop()
                if !store.connected { store.reconnectNow() }
                store.markRead()
            } else if p == .background {
                store.save()
                guard KeepAlive.enabled else { store.disconnect(); return }
                KeepAlive.shared.start()
                let mins = KeepAlive.minutes
                stayTimer?.cancel()
                if mins > 0 {
                    // After the chosen time, stop to save battery; Bark takes over.
                    stayTimer = Task {
                        try? await Task.sleep(nanoseconds: UInt64(mins) * 60_000_000_000)
                        if !Task.isCancelled && !store.isActive {
                            store.disconnect()
                            KeepAlive.shared.stop()
                        }
                    }
                }
            }
        }
    }

    private func show(_ text: String) {
        withAnimation(.spring()) { toast = text }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { withAnimation { toast = nil } }
    }

    private func sendNudge() {
        store.sendNudge(label: "\(nudge.emoji) \(nudge.name)", times: nudge.times)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        withAnimation(.spring(response: 0.25)) { pulse = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { withAnimation(.spring()) { pulse = false } }
        show("\(nudge.emoji) \(nudge.name) sent to \(store.peer)")
    }

    private func tabTitle(_ title: String, @ViewBuilder trailing: () -> some View) -> some View {
        HStack {
            Text(title).font(.system(size: 32, weight: .heavy, design: .rounded))
            Spacer()
            trailing()
        }
        .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 6)
    }

    private func circleButton(_ icon: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(theme.accent)
                .frame(width: 38, height: 38)
                .background(Circle().fill(theme.accent.opacity(0.12)))
        }
    }

    // MARK: Chats tab

    private var lastText: String {
        if store.peerTyping { return "typing…" }
        guard let m = store.messages.last(where: { $0.deleted != true }) else { return "Tap to say hi 👋" }
        return (m.sender == store.me && m.buzz == nil ? "You: " : "") + m.preview
    }
    private var lastTime: String {
        guard let d = store.messages.last?.date else { return "" }
        let cal = Calendar.current
        if cal.isDateInToday(d) { return d.formatted(date: .omitted, time: .shortened) }
        if cal.isDateInYesterday(d) { return "Yesterday" }
        return d.formatted(.dateTime.day().month(.abbreviated))
    }

    private var chatsTab: some View {
        ZStack(alignment: .bottomTrailing) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    tabTitle("Chats") { circleButton("camera.fill") { composing = true } }
                    if !store.connected, let p = store.problem {
                        Label(p, systemImage: "wifi.exclamationmark")
                            .font(.footnote.weight(.semibold)).foregroundColor(.white)
                            .padding(.horizontal, 14).padding(.vertical, 8)
                            .background(Capsule().fill(Color.orange))
                            .padding(.horizontal, 20).padding(.bottom, 6)
                            .onTapGesture { store.reconnectNow() }
                    }
                    // Instants strip (like stories)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 18) {
                            storyCircle(store.me)
                            storyCircle(store.peer)
                        }
                        .padding(.horizontal, 20).padding(.vertical, 10)
                    }
                    Divider().padding(.leading, 20)
                    // The chat
                    Button { openChat = true } label: { chatRow }
                        .buttonStyle(.plain)
                    Divider().padding(.leading, 92)
                    // Next special date
                    if let e = store.upcoming.first {
                        Button { tab = 2 } label: {
                            HStack(spacing: 12) {
                                Text(e.emoji).font(.system(size: 28))
                                    .frame(width: 48, height: 48)
                                    .background(Circle().fill(theme.start.opacity(0.12)))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(e.title).font(.subheadline.bold()).lineLimit(1)
                                    Text(e.nextDate()?.formatted(.dateTime.weekday(.wide).day().month(.wide)) ?? "")
                                        .font(.caption).foregroundColor(.secondary)
                                }
                                Spacer()
                                Text(CalKit.countdown(e.daysLeft() ?? 0))
                                    .font(.caption.bold()).foregroundColor(.white)
                                    .padding(.horizontal, 10).padding(.vertical, 6)
                                    .background(Capsule().fill(theme.gradient))
                            }
                            .padding(12)
                            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(theme.start.opacity(0.07)))
                        }
                        .buttonStyle(.plain)
                        .padding(.horizontal, 20).padding(.top, 16)
                    }
                    // Quick actions
                    HStack(spacing: 10) {
                        quickAction("\(nudge.emoji) \(nudge.name)", filled: true) { sendNudge() }
                        quickAction("📷 Instant", filled: false) { composing = true }
                    }
                    .padding(.horizontal, 20).padding(.top, 18)
                    Label("Your messages are end-to-end encrypted", systemImage: "lock.fill")
                        .font(.caption).foregroundColor(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 26)
                }
                .padding(.bottom, 90)
            }
            // Floating Miss you button
            Button { sendNudge() } label: {
                Image(systemName: "heart.fill")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundColor(.white)
                    .frame(width: 58, height: 58)
                    .background(Circle().fill(theme.gradient))
                    .shadow(color: theme.start.opacity(0.45), radius: 10, y: 5)
                    .scaleEffect(pulse ? 1.18 : 1)
            }
            .padding(20)
        }
        .background(Color.card.ignoresSafeArea())
    }

    private var chatRow: some View {
        HStack(spacing: 14) {
            ZStack(alignment: .bottomTrailing) {
                Avatar(name: store.peer, size: 58)
                if store.peerOnline {
                    Circle().fill(Color.green).frame(width: 14, height: 14)
                        .overlay(Circle().stroke(Color.card, lineWidth: 2.5))
                }
            }
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(store.peer).font(.system(size: 17, weight: .bold, design: .rounded))
                    Spacer()
                    Text(lastTime).font(.caption)
                        .foregroundColor(store.unread > 0 ? theme.accent : .secondary)
                }
                HStack(spacing: 4) {
                    if let m = store.messages.last, m.sender == store.me, m.deleted != true, m.buzz == nil,
                       !store.peerTyping {
                        Ticks(read: m.id <= store.peerReadUpTo, onBubble: false, accent: theme.accent)
                    }
                    Text(lastText).font(.subheadline).lineLimit(2)
                        .foregroundColor(store.peerTyping ? theme.accent : .secondary)
                    Spacer()
                    if store.unread > 0 {
                        Text("\(store.unread)")
                            .font(.caption.bold()).foregroundColor(.white)
                            .frame(minWidth: 22, minHeight: 22)
                            .padding(.horizontal, 3)
                            .background(Capsule().fill(theme.gradient))
                    }
                }
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 12)
        .contentShape(Rectangle())
    }

    private func quickAction(_ title: String, filled: Bool, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Text(title)
                .font(.subheadline.bold())
                .lineLimit(1)
                .foregroundColor(filled ? .white : theme.accent)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background(Capsule().fill(filled ? AnyShapeStyle(theme.gradient) : AnyShapeStyle(theme.accent.opacity(0.12))))
        }
        .buttonStyle(.plain)
    }

    private func storyCircle(_ name: String) -> some View {
        let list = store.liveMoments(of: name)
        let mine = name == store.me
        let fresh = !mine && list.contains { !seen.contains($0.id) }
        return Button {
            if list.isEmpty { if mine { composing = true } } else { viewing = MomentGroup(items: list) }
        } label: {
            VStack(spacing: 6) {
                ZStack(alignment: .bottomTrailing) {
                    Group {
                        if let last = list.last, let ui = ImageCache.get("mo\(last.id)", last.image) {
                            Image(uiImage: ui).resizable().scaledToFill()
                        } else {
                            Avatar(name: name, size: 62)
                        }
                    }
                    .frame(width: 62, height: 62)
                    .clipShape(Circle())
                    .padding(3)
                    .overlay(Circle().stroke(fresh ? AnyShapeStyle(theme.gradient)
                                             : AnyShapeStyle(Color.primary.opacity(list.isEmpty ? 0.08 : 0.25)),
                                             lineWidth: 2.5))
                    if mine {
                        Image(systemName: "plus.circle.fill")
                            .font(.system(size: 21))
                            .foregroundColor(theme.accent)
                            .background(Circle().fill(Color.card))
                    }
                }
                Text(mine ? (store.postingMoment ? "Posting…" : "My instant") : name)
                    .font(.caption.weight(fresh ? .bold : .medium))
                    .foregroundColor(fresh ? theme.accent : .primary)
            }
        }
        .buttonStyle(.plain)
    }

    // MARK: Instants tab

    private var instantsTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                tabTitle("Instants") { circleButton("camera.fill") { composing = true } }
                Button { composing = true } label: {
                    HStack(spacing: 14) {
                        Image(systemName: "camera.fill").font(.title2)
                            .frame(width: 54, height: 54)
                            .background(Circle().fill(Color.white.opacity(0.22)))
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Share an instant").font(.headline)
                            Text("Photo + Bright or Glow filter · gone in 24h").font(.caption).opacity(0.9)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.footnote.bold())
                    }
                    .foregroundColor(.white)
                    .padding(16)
                    .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(theme.gradient))
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 20)

                instantGrid(store.peer)
                instantGrid(store.me)
            }
            .padding(.bottom, 30)
        }
        .background(Color.card.ignoresSafeArea())
    }

    private func instantGrid(_ name: String) -> some View {
        let list = store.liveMoments(of: name)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Avatar(name: name, size: 28)
                Text(name == store.me ? "Yours" : name).font(.headline)
                Spacer()
                Text("\(list.count)").font(.caption).foregroundColor(.secondary)
            }
            if list.isEmpty {
                Text(name == store.me ? "You haven't shared an instant today." : "\(name) hasn't shared an instant today.")
                    .font(.subheadline).foregroundColor(.secondary)
                    .padding(.vertical, 18)
                    .frame(maxWidth: .infinity)
                    .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.field))
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                    ForEach(Array(list.enumerated()), id: \.element.id) { i, m in
                        Button { viewing = MomentGroup(items: list, start: i) } label: {
                            Color.field
                                .aspectRatio(0.75, contentMode: .fit)
                                .overlay(
                                    Group {
                                        if let ui = ImageCache.get("mo\(m.id)", m.image) {
                                            Image(uiImage: ui).resizable().scaledToFill()
                                        }
                                    })
                                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                .overlay(alignment: .topTrailing) {
                                    if name != store.me && !seen.contains(m.id) {
                                        Circle().fill(theme.gradient).frame(width: 12, height: 12).padding(8)
                                    }
                                }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(.horizontal, 20)
    }

    // MARK: Buzz tab

    private var buzzTab: some View {
        ScrollView {
            VStack(spacing: 22) {
                tabTitle("Buzz") { circleButton("slider.horizontal.3") { showPatterns = true } }
                VStack(spacing: 14) {
                    Button { sendNudge() } label: {
                        ZStack {
                            Circle().fill(theme.start.opacity(0.15)).frame(width: 210, height: 210)
                            Circle().fill(theme.gradient).frame(width: 160, height: 160)
                                .shadow(color: theme.start.opacity(0.45), radius: 18, y: 8)
                            VStack(spacing: 4) {
                                Text(nudge.emoji).font(.system(size: 50))
                                Text("Tap").font(.caption.bold()).foregroundColor(.white.opacity(0.9))
                            }
                        }
                        .scaleEffect(pulse ? 1.08 : 1)
                    }
                    .buttonStyle(.plain)
                    Text("Send \(nudge.name)").font(.title2.bold())
                    Text("\(store.peer)'s phone vibrates in this pattern").font(.subheadline).foregroundColor(.secondary)
                    BuzzDots(times: nudge.times, color: theme.accent)
                }
                .padding(.top, 6)

                VStack(alignment: .leading, spacing: 10) {
                    Text("Patterns").font(.headline).padding(.horizontal, 20)
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                        ForEach(Buzz.all) { p in
                            Button { nudgeID = p.id; Buzz.play(p.times) } label: {
                                HStack(spacing: 8) {
                                    Text(p.emoji).font(.title3)
                                    Text(p.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                                    Spacer(minLength: 0)
                                }
                                .padding(12)
                                .background(RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .fill(p.id == nudgeID ? theme.accent.opacity(0.16) : Color.field))
                                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .stroke(p.id == nudgeID ? theme.accent : Color.clear, lineWidth: 1.5))
                            }
                            .buttonStyle(.plain)
                        }
                        Button { recordPattern = true } label: {
                            Label("Make your own", systemImage: "plus")
                                .font(.subheadline.weight(.semibold))
                                .foregroundColor(theme.accent)
                                .frame(maxWidth: .infinity)
                                .padding(12)
                                .background(RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .strokeBorder(theme.accent.opacity(0.5), style: StrokeStyle(lineWidth: 1.5, dash: [5])))
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 20)
                }

                let recent = Array(store.messages.filter { $0.buzz != nil }.suffix(8).reversed())
                if !recent.isEmpty {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Recent").font(.headline).padding(.bottom, 8)
                        ForEach(recent) { m in
                            Button { Buzz.play(m.buzz ?? []) } label: {
                                HStack {
                                    Text(m.text).font(.subheadline.weight(.semibold))
                                    Text(m.sender == store.me ? "you sent" : "from \(m.sender)")
                                        .font(.caption).foregroundColor(.secondary)
                                    Spacer()
                                    Text(m.date.formatted(date: .omitted, time: .shortened))
                                        .font(.caption).foregroundColor(.secondary)
                                    Image(systemName: "waveform").foregroundColor(theme.accent)
                                }
                                .padding(.vertical, 10)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            Divider()
                        }
                    }
                    .padding(.horizontal, 20)
                }
            }
            .padding(.bottom, 30)
        }
        .background(Color.card.ignoresSafeArea())
    }
}

// MARK: - Instant composer (camera or library, filters, caption)

struct InstantComposer: View {
    let theme: Theme
    let peer: String
    var heading = "New instant"
    var blurb: String? = nil
    var shareLabel: String? = nil
    var onPost: (UIImage, String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var source: UIImage?
    @State private var previews: [PhotoFilter: UIImage] = [:]
    @State private var filter: PhotoFilter = .bright
    @State private var caption = ""
    @State private var showCamera = false
    @State private var showLibrary = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let img = previews[filter] ?? source {
                VStack(spacing: 14) {
                    HStack {
                        Button { source = nil; previews = [:] } label: {
                            Label("Retake", systemImage: "arrow.uturn.backward").font(.subheadline.bold())
                        }
                        Spacer()
                        Button { dismiss() } label: { Image(systemName: "xmark").font(.title3.bold()) }
                    }
                    .foregroundColor(.white)
                    .padding(.horizontal, 18).padding(.top, 8)

                    Image(uiImage: img).resizable().scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                        .overlay(alignment: .bottom) {
                            TextField("Add a caption…", text: $caption)
                                .foregroundColor(.white)
                                .padding(.horizontal, 16).padding(.vertical, 11)
                                .background(Capsule().fill(Color.black.opacity(0.45)))
                                .padding(14)
                        }
                        .padding(.horizontal, 10)
                        .frame(maxHeight: .infinity)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 12) {
                            ForEach(PhotoFilter.allCases) { f in
                                Button { withAnimation(.easeOut(duration: 0.15)) { filter = f } } label: {
                                    VStack(spacing: 5) {
                                        Image(uiImage: previews[f] ?? img).resizable().scaledToFill()
                                            .frame(width: 62, height: 62)
                                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                                                .stroke(filter == f ? Color.white : Color.clear, lineWidth: 2.5))
                                        Text(f.rawValue).font(.caption.weight(.semibold))
                                            .foregroundColor(filter == f ? .white : .white.opacity(0.6))
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, 16)
                    }

                    Button {
                        onPost(img, caption.trimmingCharacters(in: .whitespacesAndNewlines))
                        dismiss()
                    } label: {
                        Label(shareLabel ?? "Share with \(peer)", systemImage: "paperplane.fill")
                            .font(.headline).foregroundColor(.white)
                            .frame(maxWidth: .infinity).padding(15)
                            .background(Capsule().fill(theme.gradient))
                    }
                    .padding(.horizontal, 18).padding(.bottom, 10)
                }
            } else {
                VStack(spacing: 18) {
                    HStack { Spacer(); Button { dismiss() } label: { Image(systemName: "xmark").font(.title3.bold()) } }
                        .padding(.horizontal, 18)
                    Spacer()
                    Image(systemName: "sparkles").font(.system(size: 46)).foregroundColor(theme.accent)
                    Text(heading).font(.system(size: 30, weight: .heavy, design: .rounded))
                    Text(blurb ?? "Share a moment with \(peer).\nIt disappears after 24 hours.")
                        .multilineTextAlignment(.center).opacity(0.75)
                    Spacer()
                    Button { showCamera = true } label: {
                        Label("Take a photo", systemImage: "camera.fill")
                            .font(.headline).frame(maxWidth: .infinity).padding(16)
                            .background(Capsule().fill(theme.gradient))
                    }
                    Button { showLibrary = true } label: {
                        Label("Choose from library", systemImage: "photo.on.rectangle")
                            .font(.headline).frame(maxWidth: .infinity).padding(16)
                            .background(Capsule().fill(Color.white.opacity(0.15)))
                    }
                }
                .foregroundColor(.white)
                .padding(.horizontal, 24).padding(.bottom, 24)
            }
        }
        .font(.system(.body, design: .rounded))
        .fullScreenCover(isPresented: $showCamera) {
            CameraPicker(isPresented: $showCamera) { use($0) }.ignoresSafeArea()
        }
        .sheet(isPresented: $showLibrary) {
            PhotoPicker(isPresented: $showLibrary) { use($0) }
        }
    }

    private func use(_ img: UIImage) {
        let base = Photo.resized(img, maxSide: 1280)
        source = base
        filter = .bright
        previews = [:]
        DispatchQueue.global(qos: .userInitiated).async {
            var out: [PhotoFilter: UIImage] = [:]
            for f in PhotoFilter.allCases { out[f] = f.apply(base) }
            DispatchQueue.main.async { previews = out }
        }
    }
}

// MARK: - Instant viewer (tap right = next, left = back)

struct MomentViewer: View {
    let moments: [Moment]
    let me: String
    let theme: Theme
    var start = 0
    var onSeen: (Int) -> Void
    var onHeart: (Moment) -> Void
    var onDelete: (Moment) -> Void = { _ in }
    @Environment(\.dismiss) private var dismiss
    @State private var index = 0
    @State private var confirmDelete = false
    @State private var progress: Double = 0
    @State private var hearted: Set<Int> = []
    private let timer = Timer.publish(every: 0.05, on: .main, in: .common).autoconnect()

    var body: some View {
        let m = moments[min(index, moments.count - 1)]
        ZStack {
            Color.black.ignoresSafeArea()
            if let ui = ImageCache.get("mo\(m.id)", m.image) {
                Image(uiImage: ui).resizable().scaledToFit()
            }
            HStack(spacing: 0) {
                Color.clear.contentShape(Rectangle()).onTapGesture { back() }
                Color.clear.contentShape(Rectangle()).onTapGesture { next() }
            }
            VStack(spacing: 12) {
                HStack(spacing: 4) {
                    ForEach(moments.indices, id: \.self) { i in
                        GeometryReader { g in
                            Capsule().fill(Color.white.opacity(0.35))
                                .overlay(alignment: .leading) {
                                    Capsule().fill(Color.white)
                                        .frame(width: g.size.width * (i < index ? 1 : i == index ? progress : 0))
                                }
                        }
                        .frame(height: 3)
                    }
                }
                HStack(spacing: 10) {
                    Avatar(name: m.sender, size: 36)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(m.sender == me ? "You" : m.sender).font(.subheadline.bold())
                        Text(ago(m.date)).font(.caption).opacity(0.8)
                    }
                    Spacer()
                    if m.sender == me {
                        Button { confirmDelete = true } label: { Image(systemName: "trash").font(.title3.bold()) }
                            .padding(.trailing, 10)
                    }
                    Button { dismiss() } label: { Image(systemName: "xmark").font(.title3.bold()) }
                }
                Spacer()
                if !m.caption.isEmpty {
                    Text(m.caption)
                        .padding(.horizontal, 16).padding(.vertical, 10)
                        .background(Capsule().fill(Color.black.opacity(0.45)))
                }
                if m.sender != me {
                    Button {
                        if !hearted.contains(m.id) {
                            hearted.insert(m.id)
                            UINotificationFeedbackGenerator().notificationOccurred(.success)
                            onHeart(m)
                        }
                    } label: {
                        Image(systemName: hearted.contains(m.id) ? "heart.fill" : "heart")
                            .font(.system(size: 30, weight: .semibold))
                            .foregroundColor(hearted.contains(m.id) ? Color(hex: 0xFF4F7B) : .white)
                            .frame(width: 60, height: 60)
                            .background(Circle().fill(Color.black.opacity(0.35)))
                    }
                }
            }
            .foregroundColor(.white)
            .padding(16)
        }
        .font(.system(.body, design: .rounded))
        .onAppear { index = min(start, moments.count - 1); onSeen(moments[index].id) }
        .confirmationDialog("Delete this instant?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { onDelete(m); dismiss() }
        }
        .onReceive(timer) { _ in
            if confirmDelete { return }
            progress += 0.05 / 5
            if progress >= 1 { next() }
        }
    }

    private func ago(_ d: Date) -> String {
        let mins = max(0, Int(Date().timeIntervalSince(d) / 60))
        return mins < 1 ? "just now" : mins < 60 ? "\(mins)m ago" : "\(mins / 60)h ago"
    }
    private func next() {
        if index + 1 < moments.count {
            index += 1
            progress = 0
            onSeen(moments[index].id)
        } else {
            dismiss()
        }
    }
    private func back() {
        if index > 0 { index -= 1 }
        progress = 0
    }
}

// MARK: - Vibration patterns list and recorder

struct PatternsView: View {
    let theme: Theme
    @Environment(\.dismiss) private var dismiss
    @AppStorage("customBuzz") private var customData = Data()
    @AppStorage("nudgeID") private var nudgeID = "miss"
    @State private var recording = false

    private var custom: [BuzzPattern] { (try? JSONDecoder().decode([BuzzPattern].self, from: customData)) ?? [] }

    var body: some View {
        NavigationView {
            List {
                Section {
                    ForEach(Buzz.presets) { row($0) }
                } header: { Text("Ready-made") }
                Section {
                    ForEach(custom) { p in
                        row(p).swipeActions {
                            Button(role: .destructive) {
                                let left = custom.filter { $0.id != p.id }
                                customData = (try? JSONEncoder().encode(left)) ?? Data()
                                if nudgeID == p.id { nudgeID = "miss" }
                            } label: { Label("Delete", systemImage: "trash") }
                        }
                    }
                    Button { recording = true } label: {
                        Label("Create your own pattern", systemImage: "plus.circle.fill").font(.headline)
                    }
                } header: { Text("Yours") } footer: {
                    Text("Tap a pattern to feel it and choose it. The chosen one is what the Miss you button sends. Swipe left on your own patterns to delete them.")
                }
            }
            .navigationTitle("Vibration patterns")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .sheet(isPresented: $recording) {
                PatternRecorder(theme: theme) { p in
                    customData = (try? JSONEncoder().encode(custom + [p])) ?? customData
                    nudgeID = p.id
                }
            }
        }
        .tint(theme.accent)
        .font(.system(.body, design: .rounded))
    }

    private func row(_ p: BuzzPattern) -> some View {
        HStack(spacing: 12) {
            Text(p.emoji).font(.title2)
            VStack(alignment: .leading, spacing: 6) {
                Text(p.name).font(.headline)
                BuzzDots(times: p.times, color: theme.accent)
            }
            Spacer()
            if nudgeID == p.id {
                Image(systemName: "checkmark.circle.fill").font(.title3).foregroundColor(theme.accent)
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .onTapGesture { nudgeID = p.id; Buzz.play(p.times) }
    }
}

struct PatternRecorder: View {
    let theme: Theme
    var onSave: (BuzzPattern) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var times: [Double] = []
    @State private var start: Date?
    @State private var name = ""
    @State private var emoji = "💗"
    @State private var pressed = false
    private let emojis = ["💗", "❤️", "🥰", "🤗", "💭", "😘", "🔥", "👋", "📞", "🌙", "⭐️", "🫶"]

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(spacing: 22) {
                    Text("Tap the circle in your rhythm.\nA pause of 4 seconds starts over.")
                        .multilineTextAlignment(.center).foregroundColor(.secondary)
                    Circle().fill(theme.gradient)
                        .frame(width: 190, height: 190)
                        .overlay(
                            VStack(spacing: 2) {
                                Text(times.isEmpty ? "Tap" : "\(times.count)")
                                    .font(.system(size: 46, weight: .heavy, design: .rounded))
                                if !times.isEmpty { Text("taps").font(.caption.bold()).opacity(0.85) }
                            }
                            .foregroundColor(.white))
                        .scaleEffect(pressed ? 0.9 : 1)
                        .animation(.spring(response: 0.15), value: pressed)
                        .gesture(DragGesture(minimumDistance: 0)
                            .onChanged { _ in if !pressed { pressed = true; tap() } }
                            .onEnded { _ in pressed = false })
                    if !times.isEmpty { BuzzDots(times: times, color: theme.accent) }
                    HStack(spacing: 12) {
                        Button { Buzz.play(times) } label: {
                            Label("Play", systemImage: "play.fill").padding(.horizontal, 18).padding(.vertical, 10)
                                .background(Capsule().fill(theme.accent.opacity(0.14)))
                        }
                        .disabled(times.isEmpty)
                        Button { times = []; start = nil } label: {
                            Label("Clear", systemImage: "arrow.counterclockwise").padding(.horizontal, 18).padding(.vertical, 10)
                                .background(Capsule().fill(Color.field))
                        }
                    }
                    .font(.subheadline.bold())
                    TextField("Name it (e.g. Goodnight)", text: $name)
                        .padding(14)
                        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.field))
                        .padding(.horizontal, 20)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(emojis, id: \.self) { e in
                                Button { emoji = e } label: {
                                    Text(e).font(.system(size: 28)).frame(width: 46, height: 46)
                                        .background(Circle().fill(emoji == e ? theme.accent.opacity(0.18) : Color.clear))
                                }
                            }
                        }
                        .padding(.horizontal, 20)
                    }
                }
                .padding(.vertical, 24)
            }
            .navigationTitle("New pattern")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        let n = name.trimmingCharacters(in: .whitespaces)
                        onSave(BuzzPattern(id: "c-" + String(UUID().uuidString.prefix(8)),
                                           name: n.isEmpty ? "My pattern" : n, emoji: emoji, times: times))
                        dismiss()
                    }
                    .disabled(times.isEmpty)
                }
            }
        }
        .tint(theme.accent)
        .font(.system(.body, design: .rounded))
    }

    private func tap() {
        let now = Date()
        if start == nil || now.timeIntervalSince(start!) - (times.last ?? 0) > 4 || times.count >= 30 {
            start = now
            times = []
        }
        times.append(now.timeIntervalSince(start!))
        UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
    }
}
