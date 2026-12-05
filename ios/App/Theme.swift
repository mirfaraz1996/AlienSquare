import SwiftUI
import UIKit

// MARK: - Brand

enum Brand {
    static let name = "Pair"
    static let tagline = "Just the two of you."
    static let pink = Color(hex: 0xFF5F8F)
    static let purple = Color(hex: 0x8A63F2)
    static var gradient: LinearGradient {
        LinearGradient(colors: [pink, purple], startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

// MARK: - Themes

struct Theme: Identifiable, Equatable {
    let id: String
    let name: String
    let a: UInt32
    let b: UInt32
    let pattern: String          // SF Symbol used in the chat wallpaper
    var forceDark = false

    var start: Color { Color(hex: a) }
    var end: Color { Color(hex: b) }
    var accent: Color { Color(hex: a) }
    var gradient: LinearGradient {
        LinearGradient(colors: [start, end], startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    static let all: [Theme] = [
        Theme(id: "blush", name: "Blush", a: 0xFF5F8F, b: 0xFF9A6B, pattern: "heart.fill"),
        Theme(id: "ocean", name: "Ocean", a: 0x2F80ED, b: 0x00B4E6, pattern: "drop.fill"),
        Theme(id: "alien", name: "Alien", a: 0x16A34A, b: 0x65B812, pattern: "sparkles"),
        Theme(id: "square", name: "Square", a: 0x7C4DFF, b: 0xC060D0, pattern: "square.fill"),
        Theme(id: "sunset", name: "Sunset", a: 0xF26B1D, b: 0xFF4E6A, pattern: "sun.max.fill"),
        Theme(id: "midnight", name: "Midnight", a: 0x6A5AF9, b: 0xC55CF2, pattern: "moon.stars.fill", forceDark: true),
    ]
    static func named(_ id: String) -> Theme { all.first { $0.id == id } ?? all[0] }
}

// MARK: - Colours that adapt to light / dark

extension UIColor {
    convenience init(hex: UInt32) {
        self.init(red: CGFloat((hex >> 16) & 0xFF) / 255,
                  green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}

extension Color {
    static func dynamic(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: dark) : UIColor(hex: light) })
    }
    static let chatBG = dynamic(0xF4F2F7, 0x0D0D12)
    static let bubbleOther = dynamic(0xFFFFFF, 0x24242E)
    static let field = dynamic(0xEFEEF4, 0x1E1E27)
    static let card = dynamic(0xFFFFFF, 0x18181F)
}

// MARK: - Logo

struct LogoMark: View {
    var size: CGFloat = 88
    var onGradient = false

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
                .fill(onGradient ? AnyShapeStyle(Color.white.opacity(0.22)) : AnyShapeStyle(Brand.gradient))
            Image(systemName: "bubble.left.fill")
                .font(.system(size: size * 0.40, weight: .bold))
                .foregroundColor(.white.opacity(0.55))
                .offset(x: -size * 0.11, y: -size * 0.08)
            Image(systemName: "bubble.right.fill")
                .font(.system(size: size * 0.40, weight: .bold))
                .foregroundColor(.white)
                .offset(x: size * 0.11, y: size * 0.09)
        }
        .frame(width: size, height: size)
        .shadow(color: Brand.purple.opacity(onGradient ? 0 : 0.3), radius: size * 0.15, y: size * 0.08)
    }
}

// MARK: - Avatar

struct Avatar: View {
    let name: String
    var size: CGFloat = 42

    var body: some View {
        let t = Theme.named(name == "Alien" ? "alien" : "square")
        Text(Config.avatar(name))
            .font(.system(size: size * 0.5))
            .frame(width: size, height: size)
            .background(Circle().fill(t.gradient).opacity(0.22))
            .overlay(Circle().stroke(t.start.opacity(0.35), lineWidth: 1.5))
    }
}

// MARK: - Chat wallpaper (light pattern of the theme's symbol)

struct Wallpaper: View {
    let theme: Theme

    var body: some View {
        ZStack {
            Color.chatBG
            Canvas { ctx, size in
                guard let sym = ctx.resolveSymbol(id: 0) else { return }
                let step: CGFloat = 58
                var r = 0
                var y: CGFloat = 18
                while y < size.height + step {
                    var c = 0
                    var x: CGFloat = r % 2 == 0 ? 12 : 41
                    while x < size.width + step {
                        var g = ctx
                        g.translateBy(x: x, y: y)
                        g.rotate(by: .degrees(Double((r * 7 + c * 13) % 40) - 20))
                        let s: CGFloat = (r + c) % 3 == 0 ? 1.3 : 1
                        g.scaleBy(x: s, y: s)
                        g.draw(sym, at: .zero)
                        x += step
                        c += 1
                    }
                    y += step
                    r += 1
                }
            } symbols: {
                Image(systemName: theme.pattern)
                    .font(.system(size: 12))
                    .foregroundColor(theme.start.opacity(0.07))
                    .tag(0)
            }
        }
        .ignoresSafeArea()
    }
}

// MARK: - Bubble with a tail

struct BubbleShape: Shape {
    var mine: Bool
    var tail: Bool

    func path(in r: CGRect) -> Path {
        var p = Path(roundedRect: r, cornerRadius: 18, style: .continuous)
        guard tail else { return p }
        // x measured inwards from the bubble's outer edge, y upwards from the bottom
        func pt(_ dx: CGFloat, _ dy: CGFloat) -> CGPoint {
            CGPoint(x: mine ? r.maxX - dx : r.minX + dx, y: r.maxY - dy)
        }
        p.move(to: pt(12, 18))
        p.addQuadCurve(to: pt(-6, 0), control: pt(0, 4))
        p.addQuadCurve(to: pt(22, 1), control: pt(8, -1))
        p.closeSubpath()
        return p
    }
}

// MARK: - Small pieces

struct Ticks: View {
    let read: Bool
    var onBubble = true
    var accent: Color = .blue
    var body: some View {
        ZStack(alignment: .leading) {
            Image(systemName: "checkmark")
            if read { Image(systemName: "checkmark").offset(x: 5) }
        }
        .font(.system(size: 10, weight: .heavy))
        .padding(.trailing, read ? 5 : 0)
        .foregroundColor(onBubble
                         ? (read ? Color(hex: 0xBDF4FF) : Color.white.opacity(0.85))
                         : (read ? accent : Color.secondary))
    }
}

struct TypingDots: View {
    var body: some View {
        TimelineView(.animation) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate
            HStack(spacing: 5) {
                ForEach(0..<3) { i in
                    Circle()
                        .fill(Color.secondary)
                        .frame(width: 7, height: 7)
                        .opacity(0.35 + 0.65 * max(0, sin(t * 6 - Double(i) * 0.9)))
                        .offset(y: -2.5 * max(0, sin(t * 6 - Double(i) * 0.9)))
                }
            }
        }
    }
}

struct ThemeCard: View {
    let theme: Theme
    let selected: Bool

    var body: some View {
        let other = theme.forceDark ? Color(hex: 0x2A2A35) : Color.white
        VStack(spacing: 6) {
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(theme.forceDark ? Color(hex: 0x14141B) : Color(hex: 0xF4F2F7))
                Image(systemName: theme.pattern)
                    .font(.system(size: 34))
                    .foregroundColor(theme.start.opacity(0.12))
                VStack(spacing: 5) {
                    HStack { Capsule().fill(other).frame(width: 38, height: 11); Spacer() }
                    HStack { Spacer(); Capsule().fill(theme.gradient).frame(width: 46, height: 11) }
                    HStack { Capsule().fill(other).frame(width: 28, height: 11); Spacer() }
                }
                .padding(10)
            }
            .frame(height: 78)
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(selected ? theme.start : Color.primary.opacity(0.08), lineWidth: selected ? 3 : 1))
            HStack(spacing: 4) {
                if selected { Image(systemName: "checkmark.circle.fill").foregroundColor(theme.start) }
                Text(theme.name).font(.caption.weight(.semibold))
            }
        }
    }
}
