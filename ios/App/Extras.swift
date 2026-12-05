import SwiftUI
import UIKit
import AVFoundation
import LocalAuthentication

// MARK: - Stickers (drawn by the app: no downloads, no extra size)

struct Sticker: Identifiable { let id: String; let emoji: String; let caption: String? }

enum Stickers {
    static let packs: [(name: String, icon: String, items: [Sticker])] = [
        ("Love", "❤️", [
            Sticker(id: "love-1", emoji: "❤️", caption: "Love you"),
            Sticker(id: "love-2", emoji: "🥰", caption: "Miss you"),
            Sticker(id: "love-3", emoji: "😘", caption: "Mwah"),
            Sticker(id: "love-4", emoji: "🤗", caption: "Hugs"),
            Sticker(id: "love-5", emoji: "💌", caption: "For you"),
            Sticker(id: "love-6", emoji: "🌹", caption: nil),
            Sticker(id: "love-7", emoji: "💞", caption: "Us"),
            Sticker(id: "love-8", emoji: "🧸", caption: "Cuddle"),
        ]),
        ("Mood", "😂", [
            Sticker(id: "mood-1", emoji: "😂", caption: "LOL"),
            Sticker(id: "mood-2", emoji: "😴", caption: "Good night"),
            Sticker(id: "mood-3", emoji: "☀️", caption: "Good morning"),
            Sticker(id: "mood-4", emoji: "🥺", caption: "Pleeease"),
            Sticker(id: "mood-5", emoji: "😤", caption: "Hmph"),
            Sticker(id: "mood-6", emoji: "🤔", caption: "Hmm…"),
            Sticker(id: "mood-7", emoji: "🎉", caption: "Yay!"),
            Sticker(id: "mood-8", emoji: "👀", caption: "Saw that"),
        ]),
        ("Pair", "👽", [
            Sticker(id: "pair-1", emoji: "👽", caption: "Hi from space"),
            Sticker(id: "pair-2", emoji: "🟪", caption: "Square says hi"),
            Sticker(id: "pair-3", emoji: "🛸", caption: "On my way"),
            Sticker(id: "pair-4", emoji: "🍕", caption: "Food?"),
            Sticker(id: "pair-5", emoji: "☕️", caption: "Coffee?"),
            Sticker(id: "pair-6", emoji: "📞", caption: "Call me"),
            Sticker(id: "pair-7", emoji: "🎮", caption: "Game?"),
            Sticker(id: "pair-8", emoji: "🏠", caption: "Home"),
        ]),
    ]
    static func find(_ id: String) -> Sticker? {
        for pack in packs { if let s = pack.items.first(where: { $0.id == id }) { return s } }
        return nil
    }
}

struct StickerView: View {
    let sticker: Sticker
    var size: CGFloat = 110
    var gradient: LinearGradient

    var body: some View {
        VStack(spacing: -size * 0.08) {
            Text(sticker.emoji)
                .font(.system(size: size * 0.62))
                .shadow(color: .white, radius: 0, x: 2, y: 2)
                .shadow(color: .white, radius: 0, x: -2, y: -2)
                .shadow(color: .white, radius: 0, x: 2, y: -2)
                .shadow(color: .white, radius: 0, x: -2, y: 2)
                .shadow(color: .black.opacity(0.18), radius: 6, y: 4)
            if let c = sticker.caption {
                Text(c)
                    .font(.system(size: max(11, size * 0.13), weight: .heavy, design: .rounded))
                    .foregroundColor(.white)
                    .lineLimit(1)
                    .padding(.horizontal, 10).padding(.vertical, 4)
                    .background(Capsule().fill(gradient))
                    .overlay(Capsule().stroke(Color.white, lineWidth: 2.5))
                    .rotationEffect(.degrees(-5))
                    .shadow(color: .black.opacity(0.15), radius: 3, y: 2)
            }
        }
        .frame(width: size, height: size)
    }
}

// MARK: - Emoji & sticker panel

enum EmojiSet {
    static let categories: [(icon: String, list: String)] = [
        ("😀", "😀😃😄😁😆😅🤣😂🙂🙃😉😊😇🥰😍🤩😘😗😚😙😋😛😜🤪😝🤗🤭🤫🤔🤐🤨😐😑😶😏😒🙄😬😌😔😪🤤😴😷🤒🤕🤢🥵🥶🥴😵🤯🤠🥳😎🤓🧐😕😟🙁😮😯😲😳🥺😦😧😨😰😥😢😭😱😖😣😞😓😩😫🥱😤😡😠🤬😈👿💀👻👽🤖💩🙈🙉🙊"),
        ("❤️", "❤️🧡💛💚💙💜🖤🤍🤎💔❣️💕💞💓💗💖💘💝💟💋💌💐🌹🥀🌷🌸💍👩‍❤️‍👨💏🫶"),
        ("👋", "👋🤚🖐✋🖖👌🤌🤏✌️🤞🤟🤘🤙👈👉👆👇☝️👍👎✊👊🤛🤜👏🙌👐🤲🙏✍️💪🦾"),
        ("🐶", "🐶🐱🐭🐹🐰🦊🐻🐼🐨🐯🦁🐮🐷🐸🐵🐔🐧🐦🐤🦆🦉🦄🐝🦋🐌🐞🐢🐍🐙🦀🐠🐬🐳🦈🐊🐘🦒🐕🐈🌵🌲🌴🌱🍀🍁🌻🌼🌙⭐️🌟✨⚡️🔥🌈☀️⛅️🌧❄️⛄️🌊"),
        ("🍕", "🍏🍎🍐🍊🍋🍌🍉🍇🍓🫐🍒🍑🥭🍍🥥🥝🍅🥑🌽🥕🥐🥯🍞🧀🥚🍳🥞🧇🥓🍔🍟🍕🌭🥪🌮🌯🍝🍜🍲🍛🍣🍱🥟🍤🍙🍚🍰🎂🧁🍫🍬🍭🍩🍪🍿☕️🍵🧋🥤🍺🍷🥂"),
        ("⚽️", "⚽️🏀🏈⚾️🎾🏐🎱🏓🏸🥊🎮🕹🎲🎯🎳🎸🎹🎤🎧🎬🎨🧩🚗🚕🏍✈️🚀🛸🚲⛵️🏠🏖🏔🗽🎡🎢📱💻⌚️📷💡📚✏️💼🎁🎈🎉🎊🏆🥇"),
    ]
}

struct EmojiPanel: View {
    let gradient: LinearGradient
    var onEmoji: (String) -> Void
    var onSticker: (String) -> Void
    @AppStorage("recentEmoji") private var recent = "❤️😂🥰👍🙏😘😭🔥"
    @State private var tab = 0        // 0 emoji, 1 stickers
    @State private var cat = 0

    private var emojiList: [String] {
        let src = cat == -1 ? recent : EmojiSet.categories[cat].list
        return src.map { String($0) }
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $tab) {
                Text("Emoji").tag(0)
                Text("Stickers").tag(1)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 6)

            if tab == 0 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        catButton(-1, "🕘")
                        ForEach(EmojiSet.categories.indices, id: \.self) { i in catButton(i, EmojiSet.categories[i].icon) }
                    }
                    .padding(.horizontal, 10)
                }
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 44), spacing: 2)], spacing: 4) {
                        ForEach(Array(emojiList.enumerated()), id: \.offset) { _, e in
                            Button {
                                onEmoji(e)
                                remember(e)
                            } label: { Text(e).font(.system(size: 30)).frame(width: 44, height: 44) }
                        }
                    }
                    .padding(.horizontal, 8).padding(.vertical, 6)
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(Stickers.packs.indices, id: \.self) { p in
                            let pack = Stickers.packs[p]
                            Text("\(pack.icon)  \(pack.name)").font(.subheadline.bold()).padding(.leading, 6)
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 82), spacing: 6)], spacing: 6) {
                                ForEach(pack.items) { s in
                                    Button { onSticker(s.id) } label: { StickerView(sticker: s, size: 80, gradient: gradient) }
                                        .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                    .padding(10)
                }
            }
        }
        .frame(height: 290)
        .background(.bar)
    }

    private func catButton(_ i: Int, _ icon: String) -> some View {
        Button { cat = i } label: {
            Text(icon).font(.system(size: 22)).frame(width: 40, height: 34)
                .background(RoundedRectangle(cornerRadius: 10).fill(cat == i ? Color.primary.opacity(0.1) : Color.clear))
        }
    }

    private func remember(_ e: String) {
        var list = recent.map { String($0) }.filter { $0 != e }
        list.insert(e, at: 0)
        recent = list.prefix(24).joined()
    }
}

// MARK: - Text helpers

enum TextKit {
    /// 1 to 3 emojis and nothing else: shown big, without a bubble.
    static func isBigEmoji(_ s: String) -> Bool {
        let t = s.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty, t.count <= 3 else { return false }
        return t.allSatisfy { ch in
            guard let first = ch.unicodeScalars.first else { return false }
            return first.properties.isEmojiPresentation
                || (ch.unicodeScalars.count > 1 && first.properties.isEmoji)
        }
    }

    /// Makes web links tappable.
    static func linkified(_ s: String) -> AttributedString {
        guard let det = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else {
            return AttributedString(s)
        }
        var out = AttributedString()
        var cursor = s.startIndex
        for m in det.matches(in: s, range: NSRange(s.startIndex..., in: s)) {
            guard let url = m.url, let r = Range(m.range, in: s), r.lowerBound >= cursor else { continue }
            out += AttributedString(String(s[cursor..<r.lowerBound]))
            var link = AttributedString(String(s[r]))
            link.link = url
            out += link
            cursor = r.upperBound
        }
        out += AttributedString(String(s[cursor...]))
        return out
    }
}

// MARK: - Voice recording

@MainActor
final class Recorder: ObservableObject {
    @Published var recording = false
    @Published var elapsed: TimeInterval = 0
    @Published var level: Float = 0
    static let maxSeconds: TimeInterval = 90

    private var rec: AVAudioRecorder?
    private var timer: Timer?
    private var wanted = false
    private var url: URL { FileManager.default.temporaryDirectory.appendingPathComponent("pair-voice.m4a") }

    func start() {
        wanted = true
        AVAudioSession.sharedInstance().requestRecordPermission { ok in
            Task { @MainActor in if ok && self.wanted { self.begin() } }
        }
    }

    private func begin() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetooth])
        try? session.setActive(true)
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 22050,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 24000,
        ]
        guard let r = try? AVAudioRecorder(url: url, settings: settings) else { return }
        r.isMeteringEnabled = true
        r.record(forDuration: Recorder.maxSeconds)
        rec = r
        elapsed = 0
        recording = true
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { _ in
            Task { @MainActor in
                guard let r = self.rec, r.isRecording else { return }
                self.elapsed = r.currentTime
                r.updateMeters()
                self.level = max(0, (r.averagePower(forChannel: 0) + 50) / 50)
            }
        }
    }

    /// Stops; returns the recording when `send` is true and it's long enough.
    func stop(send: Bool) -> (Data, Double)? {
        wanted = false
        let duration = elapsed
        rec?.stop()
        rec = nil
        timer?.invalidate()
        timer = nil
        let wasRecording = recording
        recording = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        guard send, wasRecording, duration >= 0.8, let d = try? Data(contentsOf: url) else { return nil }
        return (d, duration)
    }
}

// MARK: - Voice playback

@MainActor
final class Player: NSObject, ObservableObject, AVAudioPlayerDelegate {
    @Published var playingID: Int?
    @Published var progress: Double = 0
    private var player: AVAudioPlayer?
    private var timer: Timer?

    func toggle(id: Int, data: Data) {
        if playingID == id { stop(); return }
        stop()
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
        try? AVAudioSession.sharedInstance().setActive(true)
        guard let p = try? AVAudioPlayer(data: data) else { return }
        p.delegate = self
        p.play()
        player = p
        playingID = id
        timer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { _ in
            Task { @MainActor in
                guard let p = self.player, p.duration > 0 else { return }
                self.progress = p.currentTime / p.duration
            }
        }
    }

    func stop() {
        player?.stop()
        player = nil
        timer?.invalidate()
        timer = nil
        playingID = nil
        progress = 0
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in self.stop() }
    }
}

struct VoiceBubble: View {
    let id: Int
    let data: Data
    let duration: Double
    let mine: Bool
    let accent: Color
    @ObservedObject var player: Player

    private var playing: Bool { player.playingID == id }

    var body: some View {
        HStack(spacing: 10) {
            Button { player.toggle(id: id, data: data) } label: {
                Image(systemName: playing ? "pause.fill" : "play.fill")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundColor(mine ? accent : .white)
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(mine ? Color.white : accent))
            }
            .buttonStyle(.plain)
            HStack(spacing: 2) {
                ForEach(0..<26, id: \.self) { i in
                    let h = 6 + CGFloat((i * 37 + id * 11) % 17)
                    let done = playing && Double(i) / 26 < player.progress
                    Capsule()
                        .fill(mine ? Color.white.opacity(done ? 1 : 0.5) : accent.opacity(done ? 1 : 0.35))
                        .frame(width: 3, height: h)
                }
            }
            Text(Self.time(playing ? duration * player.progress : duration))
                .font(.system(size: 12, weight: .semibold, design: .rounded).monospacedDigit())
                .opacity(0.85)
        }
    }

    static func time(_ t: Double) -> String {
        let s = Int(t.rounded())
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

// MARK: - Camera

struct CameraPicker: UIViewControllerRepresentable {
    @Binding var isPresented: Bool
    var onPick: (UIImage) -> Void

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let c = UIImagePickerController()
        c.sourceType = UIImagePickerController.isSourceTypeAvailable(.camera) ? .camera : .photoLibrary
        c.delegate = context.coordinator
        return c
    }
    func updateUIViewController(_ vc: UIImagePickerController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: CameraPicker
        init(_ p: CameraPicker) { parent = p }
        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let img = info[.originalImage] as? UIImage { parent.onPick(img) }
            parent.isPresented = false
        }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { parent.isPresented = false }
    }
}

// MARK: - App lock (Face ID / Touch ID / passcode)

struct LockView: View {
    var onUnlock: () -> Void
    @State private var failed = false

    var body: some View {
        ZStack {
            Brand.gradient.ignoresSafeArea()
            VStack(spacing: 18) {
                LogoMark(size: 84, onGradient: true)
                Text("Pair is locked").font(.system(size: 26, weight: .bold, design: .rounded))
                Button(action: unlock) {
                    Label("Unlock", systemImage: "faceid")
                        .font(.headline)
                        .padding(.horizontal, 26).padding(.vertical, 13)
                        .background(Capsule().fill(Color.white.opacity(0.22)))
                }
                if failed { Text("Try again").font(.footnote).opacity(0.85) }
            }
            .foregroundColor(.white)
        }
        .onAppear(perform: unlock)
    }

    private func unlock() {
        let ctx = LAContext()
        var err: NSError?
        guard ctx.canEvaluatePolicy(.deviceOwnerAuthentication, error: &err) else { onUnlock(); return }
        ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Unlock your chats") { ok, _ in
            DispatchQueue.main.async { if ok { onUnlock() } else { failed = true } }
        }
    }
}
