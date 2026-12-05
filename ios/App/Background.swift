import Foundation
import AVFoundation
import UserNotifications

// MARK: - Stay connected in the background
// iOS freezes apps a few seconds after you leave them. Playing silent audio (mixed with your
// music, so nothing is interrupted) keeps Pair running, so it can still receive messages,
// vibrate in your patterns and show its own alerts while minimized or locked.
// It stops if you swipe Pair away in the app switcher or restart the phone.

@MainActor
final class KeepAlive {
    static let shared = KeepAlive()
    /// 0 = off, -1 = always, otherwise minutes to stay connected after leaving Pair.
    static var minutes: Int {
        let d = UserDefaults.standard
        if d.object(forKey: "stayMinutes") == nil && d.bool(forKey: "stayConnected") { d.set(120, forKey: "stayMinutes") }
        return d.integer(forKey: "stayMinutes")
    }
    static var enabled: Bool { minutes != 0 }

    private var player: AVAudioPlayer?
    private var observer: NSObjectProtocol?

    func start() {
        guard KeepAlive.enabled else { return }
        let s = AVAudioSession.sharedInstance()
        try? s.setCategory(.playback, mode: .default, options: [.mixWithOthers])
        try? s.setActive(true)
        if player == nil {
            player = try? AVAudioPlayer(data: KeepAlive.silence())
            player?.numberOfLoops = -1
            player?.volume = 0
        }
        player?.play()
        if observer == nil {
            // A phone call pauses all audio; start again when it ends.
            observer = NotificationCenter.default.addObserver(
                forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { n in
                guard let raw = n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                      AVAudioSession.InterruptionType(rawValue: raw) == .ended else { return }
                Task { @MainActor in KeepAlive.shared.start() }
            }
        }
    }

    func stop() {
        player?.stop()
    }

    /// Two seconds of silence as a tiny WAV file, made in memory.
    private static func silence(seconds: Int = 2, rate: Int = 8000) -> Data {
        let dataSize = seconds * rate * 2
        var d = Data()
        func u32(_ v: UInt32) { var x = v.littleEndian; withUnsafeBytes(of: &x) { d.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { var x = v.littleEndian; withUnsafeBytes(of: &x) { d.append(contentsOf: $0) } }
        d.append(contentsOf: Array("RIFF".utf8)); u32(UInt32(36 + dataSize))
        d.append(contentsOf: Array("WAVE".utf8))
        d.append(contentsOf: Array("fmt ".utf8)); u32(16); u16(1); u16(1)
        u32(UInt32(rate)); u32(UInt32(rate * 2)); u16(2); u16(16)
        d.append(contentsOf: Array("data".utf8)); u32(UInt32(dataSize))
        d.append(Data(count: dataSize))
        return d
    }
}

// MARK: - Pair's own alerts (no Bark needed while Pair is running)

enum LocalAlert {
    static func requestPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    /// Silent banner: the vibration comes from your pattern instead of the default sound.
    static func post(title: String, body: String) {
        let c = UNMutableNotificationContent()
        c.title = title
        c.body = body
        c.sound = nil
        c.threadIdentifier = "pair"
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: UUID().uuidString, content: c, trigger: nil))
    }

    static func text(for p: Payload) -> String {
        if p.kind == "nudge" { return "Sent you: \(p.text ?? "Miss you")" }
        if p.kind == "moment" { return "Shared a new moment" }
        if p.kind == "event" {
            let when = p.day.flatMap { CalKit.date($0) }?.formatted(.dateTime.day().month(.wide)) ?? ""
            return "Marked \(p.text ?? "a date") · \(when)"
        }
        if p.kind == "dayphoto" { return "Added a photo to your calendar" }
        if p.kind == "since" { return "Updated your anniversary" }
        guard UserDefaults.standard.object(forKey: "alertText") as? Bool ?? true else { return "New message" }
        if p.audio != nil { return "Voice message" }
        if let s = p.sticker { return "Sticker \(Stickers.find(s)?.emoji ?? "")" }
        if p.image != nil { return "Photo" }
        return p.text?.isEmpty == false ? p.text! : "New message"
    }
}
