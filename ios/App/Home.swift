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
        BuzzPattern(id: "miss", name: "Miss you", emoji: "heart.fill", times: [0, 0.22, 0.72, 0.94]),
        BuzzPattern(id: "heart", name: "Heartbeat", emoji: "waveform.path.ecg", times: [0, 0.18, 0.9, 1.08, 1.8, 1.98]),
        BuzzPattern(id: "think", name: "Thinking of you", emoji: "bubble.left.fill", times: [0, 0.15, 0.3]),
        BuzzPattern(id: "hug", name: "Hug", emoji: "person.2.fill", times: [0, 0.6, 1.2]),
        BuzzPattern(id: "call", name: "Call me", emoji: "phone.fill", times: [0, 0.12, 0.24, 0.36, 1.0, 1.12, 1.24, 1.36]),
    ]
    static let message = BuzzPattern(id: "msg", name: "Short double", emoji: "bubble.left.fill", times: [0, 0.15])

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
private struct MemoryViewer: Identifiable { let id = UUID(); let image: UIImage }

struct MainView: View {
    let account: Account
    let onChange: (Account?) -> Void
    @StateObject private var store: ChatStore
    @Environment(\.scenePhase) private var phase
    @AppStorage("theme2") private var themeID = "rose"
    @AppStorage("appearance") private var appearance = 0
    @AppStorage("nudgeID") private var nudgeID = "miss"
    @AppStorage("customBuzz") private var customData = Data()
    @AppStorage("seenMoments") private var seenRaw = ""
    @State private var tab = 0
    @State private var openChat = false
    @State private var showPatterns = false
    @State private var showSince = false
    @State private var showStudio = false
    @ObservedObject private var book = AvatarBook.shared
    @State private var composing = false
    @State private var newDate = false
    @State private var viewing: MomentGroup?
    @State private var memory: MemoryViewer?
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
    private var freshMoments: Int { store.liveMoments(of: store.peer).filter { !seen.contains($0.id) }.count }

    var body: some View {
        NavigationView {
            ZStack(alignment: .top) {
                TabView(selection: $tab) {
                    usTab
                        .tabItem { Label("Us", systemImage: "heart.fill") }
                        .badge(store.unread)
                        .tag(0)
                    momentsTab
                        .tabItem { Label("Moments", systemImage: "photo.on.rectangle.angled") }
                        .badge(freshMoments)
                        .tag(1)
                    DatesTab(store: store, theme: theme)
                        .tabItem { Label("Dates", systemImage: "calendar") }
                        .badge(store.upcoming.first?.daysLeft() == 0 ? 1 : 0)
                        .tag(2)
                    SettingsView(store: store, themeID: $themeID, appearance: $appearance,
                                 account: account, onChange: onChange, inSheet: false)
                        .tabItem { Label("You", systemImage: "person.crop.circle") }
                        .tag(3)
                }
                NavigationLink(destination: ChatView(store: store, account: account, onChange: onChange),
                               isActive: $openChat) { EmptyView() }
                    .hidden()
                if let t = toast {
                    Label(t, systemImage: "checkmark.circle.fill")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 18).padding(.vertical, 12)
                        .background(Capsule().fill(Color.card))
                        .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
                        .padding(.top, 6)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .navigationBarHidden(true)
        }
        .navigationViewStyle(.stack)
        .tint(theme.accent)
        .preferredColorScheme(scheme)
        .sheet(isPresented: $showPatterns) { PatternsView(theme: theme).preferredColorScheme(scheme) }
        .sheet(isPresented: $showStudio) {
            AvatarStudio(store: store, theme: theme).preferredColorScheme(scheme)
        }
        .sheet(isPresented: $showSince) {
            SinceEditor(theme: theme, current: store.togetherSince.flatMap { CalKit.date($0) }) { d in
                store.setTogetherSince(d)
                show("Anniversary saved")
            }
            .preferredColorScheme(scheme)
        }
        .sheet(isPresented: $newDate) {
            EventEditor(draft: EventDraft(), theme: theme,
                        onSave: { e in
                            store.saveEvent(id: nil, title: e.title, emoji: e.emoji, date: e.date,
                                            yearly: e.yearly, remind: e.remind < 0 ? nil : e.remind)
                            show("Date added")
                        },
                        onDelete: { _ in })
                .preferredColorScheme(scheme)
        }
        .fullScreenCover(isPresented: $composing) {
            InstantComposer(theme: theme, peer: store.peer) { img, caption in
                store.postMoment(img, caption: caption)
                show("Moment shared")
            }
        }
        .fullScreenCover(item: $viewing) { g in
            MomentViewer(moments: g.items, me: store.me, theme: theme, start: g.start,
                         onSeen: { id in if !seen.contains(id) { seenRaw += (seenRaw.isEmpty ? "" : ",") + String(id) } },
                         onHeart: { _ in store.send("❤️ Loved your moment", replyTo: nil) },
                         onDelete: { m in store.delete(m.id) })
        }
        .fullScreenCover(item: $memory) { m in PhotoViewer(image: m.image) }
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
                if !away && p.kind == "event" { show("\(store.peer) added \(p.text ?? "a date")") }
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
        store.sendNudge(label: nudge.name, times: nudge.times)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        withAnimation(.spring(response: 0.25)) { pulse = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { withAnimation(.spring()) { pulse = false } }
        show("\(nudge.name) sent to \(store.peer)")
    }

    private func pageTitle(_ title: String, subtitle: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            if let s = subtitle {
                Text(s).font(.subheadline.weight(.medium)).foregroundColor(.secondary)
            }
            Text(title).font(.system(size: 32, weight: .bold, design: .rounded))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Us (home)

    private var presence: (String, Color) {
        if store.peerTyping { return ("\(store.peer) is typing…", theme.accent) }
        if !store.connected { return (store.problem ?? "Connecting…", .orange) }
        if store.peerOnline { return ("\(store.peer) is online", .green) }
        if let d = store.peerLastSeen {
            let t = Calendar.current.isDateInToday(d) ? d.formatted(date: .omitted, time: .shortened)
                : d.formatted(.dateTime.day().month(.abbreviated))
            return ("Last seen \(t)", .gray)
        }
        return ("End-to-end encrypted", .gray)
    }

    private var greeting: String {
        let h = Calendar.current.component(.hour, from: Date())
        return h < 12 ? "Good morning, \(store.me)" : h < 18 ? "Good afternoon, \(store.me)" : "Good evening, \(store.me)"
    }

    private var usTab: some View {
        ScrollView {
            VStack(spacing: 16) {
                pageTitle("Us", subtitle: greeting)
                    .padding(.top, 8)

                // Couple card: your avatars together
                VStack(spacing: 14) {
                    ZStack(alignment: .topTrailing) {
                        CoupleScene(a: book.look(Config.people[0]), b: book.look(Config.people[1]),
                                    pose: book.pose, place: book.place)
                            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                            .onTapGesture { showStudio = true }
                        Button { showStudio = true } label: {
                            Label("Edit", systemImage: "paintbrush.fill")
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 10).padding(.vertical, 6)
                                .background(Capsule().fill(.ultraThinMaterial))
                        }
                        .padding(10)
                    }
                    Text("\(store.me) & \(store.peer)").font(.system(size: 20, weight: .bold, design: .rounded))
                    if let d = store.daysTogether, d >= 0 {
                        VStack(spacing: 2) {
                            Text("\(d)")
                                .font(.system(size: 46, weight: .heavy, design: .rounded))
                                .foregroundStyle(theme.gradient)
                            Text(d == 1 ? "day together" : "days together")
                                .font(.subheadline.weight(.medium)).foregroundColor(.secondary)
                        }
                    } else {
                        Button { showSince = true } label: {
                            Label("Add the day you got together", systemImage: "calendar.badge.plus")
                                .font(.subheadline.weight(.semibold))
                                .padding(.horizontal, 16).padding(.vertical, 10)
                                .background(Capsule().fill(theme.soft))
                        }
                    }
                    HStack(spacing: 6) {
                        Circle().fill(presence.1).frame(width: 8, height: 8)
                        Text(presence.0).font(.caption.weight(.medium)).foregroundColor(.secondary)
                    }
                }
                .frame(maxWidth: .infinity)
                .pairCard(padding: 12, radius: 28)
                .onLongPressGesture { showSince = true }

                // Messages
                Button { openChat = true } label: { messageCard }
                    .buttonStyle(.plain)

                // Quick actions
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                    actionTile(icon: "heart.fill", title: nudge.name, subtitle: "Hold for patterns", filled: true) {
                        sendNudge()
                    }
                    .simultaneousGesture(LongPressGesture(minimumDuration: 0.5).onEnded { _ in showPatterns = true })
                    actionTile(icon: "bubble.left.and.bubble.right.fill", title: "Message", subtitle: "Open chat") {
                        openChat = true
                    }
                    actionTile(icon: "camera.fill", title: "Moment", subtitle: "Share a photo") { composing = true }
                    actionTile(icon: "calendar.badge.plus", title: "Add a date", subtitle: "Plan something") { newDate = true }
                }

                // Next date
                if let e = store.upcoming.first {
                    Button { tab = 2 } label: {
                        HStack(spacing: 14) {
                            IconBadge(icon: e.emoji, color: theme.accent, size: 48)
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Next up").font(.caption.weight(.semibold)).foregroundColor(.secondary)
                                Text(e.title).font(.headline).lineLimit(1)
                                Text(e.nextDate()?.formatted(.dateTime.weekday(.wide).day().month(.wide)) ?? "")
                                    .font(.caption).foregroundColor(.secondary)
                            }
                            Spacer()
                            VStack(spacing: 0) {
                                let d = e.daysLeft() ?? 0
                                Text(d == 0 ? "Today" : "\(d)")
                                    .font(.system(size: d == 0 ? 18 : 28, weight: .heavy, design: .rounded))
                                    .foregroundColor(theme.accent)
                                if d > 0 { Text(d == 1 ? "day" : "days").font(.caption2.weight(.semibold)).foregroundColor(.secondary) }
                            }
                        }
                        .pairCard()
                    }
                    .buttonStyle(.plain)
                }

                // Recent moments
                let recent = Array((store.moments.filter { $0.isLive }).suffix(10).reversed())
                if !recent.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        SectionHeader(title: "Today's moments", action: "See all") { tab = 1 }
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 10) {
                                ForEach(recent) { m in
                                    Button { viewing = MomentGroup(items: store.moments.filter { $0.isLive && $0.sender == m.sender },
                                                                   start: store.moments.filter { $0.isLive && $0.sender == m.sender }.firstIndex(of: m) ?? 0) } label: {
                                        momentThumb(m, width: 96, height: 128)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                    .pairCard()
                }

                Label("Private and end-to-end encrypted", systemImage: "lock.fill")
                    .font(.caption).foregroundColor(.secondary)
                    .padding(.top, 4)
            }
            .padding(.horizontal, 16).padding(.bottom, 24)
        }
        .background(Color.page.ignoresSafeArea())
    }

    private var lastText: String {
        if store.peerTyping { return "typing…" }
        guard let m = store.messages.last(where: { $0.deleted != true }) else { return "Say hello" }
        return (m.sender == store.me && m.buzz == nil ? "You: " : "") + m.preview
    }
    private var lastTime: String {
        guard let d = store.messages.last?.date else { return "" }
        let cal = Calendar.current
        if cal.isDateInToday(d) { return d.formatted(date: .omitted, time: .shortened) }
        if cal.isDateInYesterday(d) { return "Yesterday" }
        return d.formatted(.dateTime.day().month(.abbreviated))
    }

    private var messageCard: some View {
        HStack(spacing: 14) {
            ZStack(alignment: .bottomTrailing) {
                Avatar(name: store.peer, size: 52)
                if store.peerOnline {
                    Circle().fill(Color.green).frame(width: 13, height: 13)
                        .overlay(Circle().stroke(Color.card, lineWidth: 2.5))
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(store.peer).font(.headline)
                    Spacer()
                    Text(lastTime).font(.caption)
                        .foregroundColor(store.unread > 0 ? theme.accent : .secondary)
                }
                HStack(spacing: 4) {
                    if let m = store.messages.last, m.sender == store.me, m.deleted != true, m.buzz == nil,
                       !store.peerTyping {
                        Ticks(read: m.id <= store.peerReadUpTo, onBubble: false, accent: theme.accent)
                    }
                    Text(lastText).font(.subheadline).lineLimit(1)
                        .foregroundColor(store.peerTyping ? theme.accent : .secondary)
                    Spacer()
                    if store.unread > 0 {
                        Text("\(store.unread)")
                            .font(.caption.bold()).foregroundColor(.white)
                            .frame(minWidth: 22, minHeight: 22)
                            .padding(.horizontal, 3)
                            .background(Capsule().fill(theme.accent))
                    } else {
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundColor(.secondary)
                    }
                }
            }
        }
        .pairCard()
    }

    private func actionTile(icon: String, title: String, subtitle: String, filled: Bool = false,
                            _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            VStack(alignment: .leading, spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundColor(filled ? theme.accent : .white)
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(filled ? AnyShapeStyle(Color.white) : AnyShapeStyle(theme.gradient)))
                    .scaleEffect(filled && pulse ? 1.15 : 1)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline).lineLimit(1)
                    Text(subtitle).font(.caption).lineLimit(1)
                        .foregroundColor(filled ? .white.opacity(0.85) : .secondary)
                }
            }
            .foregroundColor(filled ? .white : .primary)
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(filled ? AnyShapeStyle(theme.gradient) : AnyShapeStyle(Color.card)))
            .shadow(color: filled ? theme.start.opacity(0.3) : .black.opacity(0.05), radius: 12, y: 4)
        }
        .buttonStyle(.plain)
    }

    private func momentThumb(_ m: Moment, width: CGFloat, height: CGFloat) -> some View {
        Color.field
            .frame(width: width, height: height)
            .overlay(Group {
                if let ui = ImageCache.get("mo\(m.id)", m.image) { Image(uiImage: ui).resizable().scaledToFill() }
            })
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(alignment: .bottomLeading) {
                Avatar(name: m.sender, size: 24)
                    .overlay(Circle().stroke(Color.white, lineWidth: 1.5))
                    .padding(6)
            }
            .overlay(alignment: .topTrailing) {
                if m.sender != store.me && !seen.contains(m.id) {
                    Circle().fill(theme.accent).frame(width: 10, height: 10)
                        .overlay(Circle().stroke(Color.white, lineWidth: 1.5)).padding(7)
                }
            }
    }

    // MARK: Moments (24-hour photos + photos saved on your calendar)

    private var momentsTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                pageTitle("Moments", subtitle: "Shared for 24 hours")
                    .padding(.top, 8)

                Button { composing = true } label: {
                    HStack(spacing: 14) {
                        Image(systemName: "camera.fill").font(.system(size: 20, weight: .semibold))
                            .frame(width: 48, height: 48)
                            .background(Circle().fill(Color.white.opacity(0.2)))
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Share a moment").font(.headline)
                            Text("Bright, Glow or B&W filter").font(.caption).opacity(0.9)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.footnote.weight(.bold))
                    }
                    .foregroundColor(.white)
                    .padding(16)
                    .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(theme.gradient))
                    .shadow(color: theme.start.opacity(0.3), radius: 12, y: 4)
                }
                .buttonStyle(.plain)

                momentSection(store.peer)
                momentSection(store.me)

                let memories = Array(store.dayPhotos.suffix(30).reversed())
                VStack(alignment: .leading, spacing: 10) {
                    SectionHeader(title: "Memories", action: "Calendar") { tab = 2 }
                    if memories.isEmpty {
                        Text("Photos you save on calendar days collect here.")
                            .font(.subheadline).foregroundColor(.secondary)
                            .padding(.vertical, 8)
                    } else {
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                            ForEach(memories) { p in
                                Button {
                                    if let ui = ImageCache.get("dp\(p.id)", p.image) { memory = MemoryViewer(image: ui) }
                                } label: {
                                    Color.field
                                        .aspectRatio(1, contentMode: .fit)
                                        .overlay(Group {
                                            if let ui = ImageCache.get("dp\(p.id)", p.image) {
                                                Image(uiImage: ui).resizable().scaledToFill()
                                            }
                                        })
                                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                        .overlay(alignment: .bottomLeading) {
                                            Text(CalKit.date(p.day)?.formatted(.dateTime.day().month(.abbreviated)) ?? "")
                                                .font(.caption2.weight(.semibold)).foregroundColor(.white)
                                                .padding(.horizontal, 6).padding(.vertical, 3)
                                                .background(Capsule().fill(Color.black.opacity(0.45)))
                                                .padding(6)
                                        }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .pairCard()
            }
            .padding(.horizontal, 16).padding(.bottom, 24)
        }
        .background(Color.page.ignoresSafeArea())
    }

    private func momentSection(_ name: String) -> some View {
        let list = store.liveMoments(of: name)
        let mine = name == store.me
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Avatar(name: name, size: 26)
                Text(mine ? "Yours" : name).font(.headline)
                if mine && store.postingMoment {
                    ProgressView().scaleEffect(0.7)
                }
                Spacer()
                Text(list.isEmpty ? "" : "\(list.count)").font(.caption).foregroundColor(.secondary)
            }
            if list.isEmpty {
                Text(mine ? "You haven't shared a moment today." : "\(name) hasn't shared a moment today.")
                    .font(.subheadline).foregroundColor(.secondary)
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                    ForEach(Array(list.enumerated()), id: \.element.id) { i, m in
                        Button { viewing = MomentGroup(items: list, start: i) } label: {
                            Color.field
                                .aspectRatio(0.75, contentMode: .fit)
                                .overlay(Group {
                                    if let ui = ImageCache.get("mo\(m.id)", m.image) {
                                        Image(uiImage: ui).resizable().scaledToFill()
                                    }
                                })
                                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                .overlay(alignment: .topTrailing) {
                                    if !mine && !seen.contains(m.id) {
                                        Circle().fill(theme.accent).frame(width: 10, height: 10)
                                            .overlay(Circle().stroke(Color.white, lineWidth: 1.5)).padding(7)
                                    }
                                }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .pairCard()
    }
}

// MARK: - Anniversary

struct SinceEditor: View {
    let theme: Theme
    let current: Date?
    var onSave: (Date) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var date = Date()

    var body: some View {
        NavigationView {
            Form {
                Section {
                    DatePicker("Together since", selection: $date, in: ...Date(), displayedComponents: .date)
                        .datePickerStyle(.graphical)
                } footer: {
                    Text("Shown on both phones as your days-together counter.")
                }
            }
            .navigationTitle("Your anniversary")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { onSave(date); dismiss() }.font(.headline)
                }
            }
            .onAppear { if let c = current { date = c } }
        }
        .tint(theme.accent)
    }
}

// MARK: - Instant composer (camera or library, filters, caption)

struct InstantComposer: View {
    let theme: Theme
    let peer: String
    var heading = "New moment"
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
                    Image(systemName: "camera.aperture").font(.system(size: 46, weight: .light)).foregroundColor(theme.accent)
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
    }

    private func row(_ p: BuzzPattern) -> some View {
        HStack(spacing: 12) {
            IconBadge(icon: p.emoji, color: theme.accent, size: 42)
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
    @State private var emoji = "heart.fill"
    @State private var pressed = false
    private let emojis = ["heart.fill", "sparkles", "moon.fill", "sun.max.fill", "star.fill", "bolt.fill",
                          "flame.fill", "hand.wave.fill", "phone.fill", "bubble.left.fill", "music.note", "leaf.fill"]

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
                                    Glyph(value: e, size: 20, color: emoji == e ? theme.accent : .secondary)
                                        .frame(width: 46, height: 46)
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
