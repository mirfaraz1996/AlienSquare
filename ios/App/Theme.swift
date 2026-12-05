import SwiftUI
import UIKit

// MARK: - Brand

enum Brand {
    static let name = "Pair"
    static let tagline = "A little world for two."
    static let rose = Color(hex: 0xE5566F)
    static let coral = Color(hex: 0xF2836B)
    static var gradient: LinearGradient {
        LinearGradient(colors: [rose, coral], startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

// MARK: - Themes (one accent colour each, calm neutral backgrounds)

struct Theme: Identifiable, Equatable {
    let id: String
    let name: String
    let a: UInt32
    let b: UInt32
    let pattern: String          // SF Symbol in the faint chat wallpaper
    var forceDark = false

    var start: Color { Color(hex: a) }
    var end: Color { Color(hex: b) }
    var accent: Color { Color(hex: a) }
    var soft: Color { Color(hex: a).opacity(0.12) }
    var gradient: LinearGradient {
        LinearGradient(colors: [start, end], startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    static let all: [Theme] = [
        Theme(id: "rose", name: "Rose", a: 0xE5566F, b: 0xF2836B, pattern: "heart.fill"),
        Theme(id: "lavender", name: "Lavender", a: 0x7B68EE, b: 0xA07CF0, pattern: "sparkles"),
        Theme(id: "ocean", name: "Ocean", a: 0x2F7DE1, b: 0x3FA6E8, pattern: "drop.fill"),
        Theme(id: "sage", name: "Sage", a: 0x3E9B78, b: 0x6BB58C, pattern: "leaf.fill"),
        Theme(id: "sunset", name: "Sunset", a: 0xE9673F, b: 0xF29B4B, pattern: "sun.max.fill"),
        Theme(id: "midnight", name: "Midnight", a: 0xE5566F, b: 0x9B6CF2, pattern: "moon.fill", forceDark: true),
    ]
    /// Older theme names map onto the new set.
    static func named(_ id: String) -> Theme {
        let map = ["blush": "rose", "alien": "sage", "square": "lavender"]
        let key = map[id] ?? id
        return all.first { $0.id == key } ?? all[0]
    }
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
    static let page = dynamic(0xF6F3F0, 0x0E0E11)        // warm off-white / near black
    static let chatBG = dynamic(0xF3F0EC, 0x0E0E11)
    static let card = dynamic(0xFFFFFF, 0x1A1A1F)
    static let bubbleOther = dynamic(0xFFFFFF, 0x24242B)
    static let field = dynamic(0xF0ECE8, 0x232329)
    static let hairline = dynamic(0xE7E2DD, 0x2C2C33)
}

// MARK: - Shared building blocks

extension View {
    /// White rounded card with a soft shadow.
    func pairCard(padding: CGFloat = 16, radius: CGFloat = 22) -> some View {
        self
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(Color.card))
            .shadow(color: .black.opacity(0.05), radius: 12, y: 4)
    }
}

/// Shows an SF Symbol when given a symbol name, otherwise the text (older emoji data).
struct Glyph: View {
    let value: String
    var size: CGFloat = 18
    var color: Color = .primary

    var body: some View {
        if UIImage(systemName: value) != nil {
            Image(systemName: value)
                .font(.system(size: size, weight: .semibold))
                .foregroundColor(color)
        } else {
            Text(value).font(.system(size: size * 1.1))
        }
    }
}

/// Icon in a soft tinted circle.
struct IconBadge: View {
    let icon: String
    var color: Color
    var size: CGFloat = 44
    var body: some View {
        Glyph(value: icon, size: size * 0.42, color: color)
            .frame(width: size, height: size)
            .background(Circle().fill(color.opacity(0.13)))
    }
}

struct SectionHeader: View {
    let title: String
    var action: String? = nil
    var onAction: (() -> Void)? = nil
    var body: some View {
        HStack {
            Text(title).font(.system(size: 13, weight: .semibold)).foregroundColor(.secondary)
                .textCase(.uppercase)
            Spacer()
            if let a = action, let go = onAction {
                Button(a, action: go).font(.subheadline.weight(.semibold))
            }
        }
    }
}

// MARK: - Logo

struct LogoMark: View {
    var size: CGFloat = 88
    var onGradient = false

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
                .fill(onGradient ? AnyShapeStyle(Color.white.opacity(0.2)) : AnyShapeStyle(Brand.gradient))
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
    }
}

// MARK: - Avatars (initials)

struct Avatar: View {
    let name: String
    var size: CGFloat = 42
    @ObservedObject private var book = AvatarBook.shared

    private var tint: Color {
        name == Config.people.first ? Color(hex: 0xE3E9F2) : Color(hex: 0xF4E4E6)
    }

    var body: some View {
        AvatarHead(look: book.look(name))
            .frame(width: size, height: size)
            .background(tint)
            .clipShape(Circle())
    }
}

/// The two of you, overlapping, with a small heart between.
struct CoupleAvatars: View {
    let me: String
    let peer: String
    var size: CGFloat = 64
    var accent: Color

    var body: some View {
        ZStack {
            Avatar(name: me, size: size)
                .overlay(Circle().stroke(Color.card, lineWidth: 3))
                .offset(x: -size * 0.36)
            Avatar(name: peer, size: size)
                .overlay(Circle().stroke(Color.card, lineWidth: 3))
                .offset(x: size * 0.36)
            Image(systemName: "heart.fill")
                .font(.system(size: size * 0.22, weight: .bold))
                .foregroundColor(.white)
                .frame(width: size * 0.42, height: size * 0.42)
                .background(Circle().fill(accent))
                .overlay(Circle().stroke(Color.card, lineWidth: 2.5))
                .offset(y: size * 0.34)
        }
        .frame(width: size * 1.75, height: size * 1.15)
    }
}

// MARK: - Chat wallpaper (very faint pattern)

struct Wallpaper: View {
    let theme: Theme

    var body: some View {
        ZStack {
            Color.chatBG
            Canvas { ctx, size in
                guard let sym = ctx.resolveSymbol(id: 0) else { return }
                let step: CGFloat = 64
                var r = 0
                var y: CGFloat = 20
                while y < size.height + step {
                    var c = 0
                    var x: CGFloat = r % 2 == 0 ? 14 : 46
                    while x < size.width + step {
                        var g = ctx
                        g.translateBy(x: x, y: y)
                        g.rotate(by: .degrees(Double((r * 7 + c * 13) % 30) - 15))
                        g.draw(sym, at: .zero)
                        x += step
                        c += 1
                    }
                    y += step
                    r += 1
                }
            } symbols: {
                Image(systemName: theme.pattern)
                    .font(.system(size: 11))
                    .foregroundColor(theme.start.opacity(0.05))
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
        let other = theme.forceDark ? Color(hex: 0x2A2A33) : Color.white
        VStack(spacing: 6) {
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(theme.forceDark ? Color(hex: 0x131317) : Color(hex: 0xF3F0EC))
                VStack(spacing: 5) {
                    HStack { Capsule().fill(other).frame(width: 38, height: 11); Spacer() }
                    HStack { Spacer(); Capsule().fill(theme.gradient).frame(width: 46, height: 11) }
                    HStack { Capsule().fill(other).frame(width: 28, height: 11); Spacer() }
                }
                .padding(10)
            }
            .frame(height: 74)
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(selected ? theme.start : Color.primary.opacity(0.08), lineWidth: selected ? 2.5 : 1))
            HStack(spacing: 4) {
                if selected { Image(systemName: "checkmark.circle.fill").foregroundColor(theme.start) }
                Text(theme.name).font(.caption.weight(.semibold))
            }
        }
    }
}
