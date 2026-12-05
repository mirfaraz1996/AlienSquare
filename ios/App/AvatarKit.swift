import SwiftUI
import UIKit

// MARK: - Avatar data (synced between both phones)

struct AvatarLook: Codable, Equatable {
    var skin = 1
    var hair = "messy"
    var hairC = 0
    var face = "smile"
    var top = "sweater"
    var topC = 0
    var bottom = "pants"
    var botC = 8
    var shoeC = 1
    var extra = "none"
    var extraC = 4

    static func defaultLook(for name: String) -> AvatarLook {
        if name == Config.people.first { return AvatarLook() }
        return AvatarLook(skin: 0, hair: "long", hairC: 2, face: "smile", top: "blouse", topC: 1,
                          bottom: "skirt", botC: 5, shoeC: 8, extra: "headband", extraC: 6)
    }
}

/// Everyone's avatars and the shared couple scene, readable from any view.
final class AvatarBook: ObservableObject {
    static let shared = AvatarBook()
    @Published var looks: [String: AvatarLook] = [:]
    @Published var pose = "side"
    @Published var place = "studio"
    func look(_ name: String) -> AvatarLook { looks[name] ?? AvatarLook.defaultLook(for: name) }
}

// MARK: - Tiny vector engine: SVG-style path strings drawn with Canvas

enum Paint { case color(UInt32, Double), linear(UInt32, UInt32) }

struct Prim {
    let path: Path
    let paint: Paint
    let stroke: CGFloat?        // nil = fill
}

struct Builder {
    var prims: [Prim] = []
    var t: CGAffineTransform = .identity

    mutating func add(_ p: Path, _ paint: Paint, stroke: CGFloat? = nil) {
        prims.append(Prim(path: p.applying(t), paint: paint, stroke: stroke))
    }
    mutating func f(_ d: String, _ c: UInt32, _ a: Double = 1) { add(SVGPath.parse(d), .color(c, a)) }
    mutating func s(_ d: String, _ c: UInt32, _ w: CGFloat, _ a: Double = 1) { add(SVGPath.parse(d), .color(c, a), stroke: w) }
    mutating func circle(_ x: Double, _ y: Double, _ r: Double, _ c: UInt32, _ a: Double = 1) {
        add(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)), .color(c, a))
    }
    mutating func ellipse(_ x: Double, _ y: Double, _ rx: Double, _ ry: Double, _ c: UInt32, _ a: Double = 1) {
        add(Path(ellipseIn: CGRect(x: x - rx, y: y - ry, width: rx * 2, height: ry * 2)), .color(c, a))
    }
    mutating func rect(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ r: Double, _ c: UInt32, _ a: Double = 1) {
        add(Path(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerRadius: r), .color(c, a))
    }
    /// Runs `body` with an extra transform applied first.
    mutating func group(_ inner: CGAffineTransform, _ body: (inout Builder) -> Void) {
        let saved = t
        t = inner.concatenating(saved)
        body(&self)
        t = saved
    }
}

enum SVGPath {
    private static var cache: [String: Path] = [:]

    /// Parses absolute M, L, Q, C and Z commands.
    static func parse(_ d: String) -> Path {
        if let p = cache[d] { return p }
        var tokens: [String] = []
        var cur = ""
        func flush() { if !cur.isEmpty { tokens.append(cur); cur = "" } }
        for ch in d {
            if ch.isLetter && ch != "e" { flush(); tokens.append(String(ch)) }
            else if ch == " " || ch == "," || ch == "\n" { flush() }
            else if ch == "-" && !cur.isEmpty { flush(); cur = "-" }
            else { cur.append(ch) }
        }
        flush()
        var p = Path()
        var i = 0
        var cmd: Character = "M"
        func n() -> CGFloat {
            defer { i += 1 }
            return i < tokens.count ? CGFloat(Double(tokens[i]) ?? 0) : 0
        }
        func pt() -> CGPoint { let x = n(); let y = n(); return CGPoint(x: x, y: y) }
        while i < tokens.count {
            if let c = tokens[i].first, c.isLetter {
                cmd = c
                i += 1
                if c == "Z" || c == "z" { p.closeSubpath(); continue }
            }
            switch cmd {
            case "M": p.move(to: pt()); cmd = "L"
            case "L": p.addLine(to: pt())
            case "Q": let c1 = pt(); let e = pt(); p.addQuadCurve(to: e, control: c1)
            case "C": let c1 = pt(); let c2 = pt(); let e = pt(); p.addCurve(to: e, control1: c1, control2: c2)
            default: i += 1
            }
        }
        cache[d] = p
        return p
    }
}

func hexShade(_ c: UInt32, _ f: Double) -> UInt32 {
    let r = min(255, max(0, Double((c >> 16) & 0xFF) * f))
    let g = min(255, max(0, Double((c >> 8) & 0xFF) * f))
    let b = min(255, max(0, Double(c & 0xFF) * f))
    return (UInt32(r.rounded()) << 16) | (UInt32(g.rounded()) << 8) | UInt32(b.rounded())
}
func hexLift(_ c: UInt32, _ a: Double) -> UInt32 {
    func ch(_ v: UInt32) -> UInt32 { UInt32((Double(v) + (255 - Double(v)) * a).rounded()) }
    return (ch((c >> 16) & 0xFF) << 16) | (ch((c >> 8) & 0xFF) << 8) | ch(c & 0xFF)
}
private func rot(_ deg: Double, _ cx: Double, _ cy: Double) -> CGAffineTransform {
    CGAffineTransform(translationX: cx, y: cy).rotated(by: deg * .pi / 180).translatedBy(x: -cx, y: -cy)
}

// MARK: - The art (same shapes as the preview page)

enum AvatarArt {
    static let skins: [UInt32] = [0xF7D7C2, 0xEFC3A4, 0xE0A985, 0xC98B66, 0xA26B4B, 0x7A4D36]
    static let hairColors: [UInt32] = [0x2E2522, 0x4A3328, 0x6B4630, 0x8C5A3C, 0xB98A5E, 0xD8B88A, 0x5B5468, 0x9E4B3B]
    static let cloth: [UInt32] = [0x4F6E9C, 0xF2E8DC, 0xE8B04B, 0xB9A6E0, 0x34466E, 0x6F8F5E, 0xD98C7A, 0xE7A9B5, 0x3B3B40, 0x9CC3C9]
    static let options: [String: [String]] = [
        "hair": ["swept", "messy", "long", "bob", "pigtails", "bun", "curly", "pony"],
        "face": ["smile", "grin", "happy", "wink", "calm"],
        "top": ["sweater", "hoodie", "blouse", "raglan", "puff", "overalls", "dress"],
        "bottom": ["pants", "shorts", "skirt"],
        "extra": ["none", "headband", "cap", "clip", "glasses", "beanie", "scarf"],
    ]
    static let names: [String: String] = [
        "swept": "Swept", "messy": "Messy", "long": "Long", "bob": "Bob", "pigtails": "Pigtails", "bun": "Bun",
        "curly": "Curly", "pony": "Ponytail", "smile": "Smile", "grin": "Grin", "happy": "Happy", "wink": "Wink",
        "calm": "Calm", "sweater": "Sweater", "hoodie": "Hoodie", "blouse": "Blouse", "raglan": "Raglan tee",
        "puff": "Puff sleeves", "overalls": "Overalls", "dress": "Dress", "pants": "Pants", "shorts": "Shorts",
        "skirt": "Skirt", "none": "None", "headband": "Headband", "cap": "Cap", "clip": "Hair clip",
        "glasses": "Glasses", "beanie": "Beanie", "scarf": "Scarf",
    ]
    static let poses: [(String, String)] = [("side", "Side by side"), ("hands", "Holding hands"), ("hug", "Hug"),
                                            ("wave", "Waving"), ("heart", "Making a heart")]
    static let places: [(String, String)] = [("studio", "Studio"), ("room", "Cozy room"), ("stars", "Starry night"),
                                             ("park", "Park"), ("sunset", "Sunset beach")]

    private static func pick(_ list: [UInt32], _ i: Int) -> UInt32 { list[min(max(i, 0), list.count - 1)] }

    // Hair
    static func hairBack(_ c: AvatarLook, _ col: UInt32, _ b: inout Builder) {
        switch c.hair {
        case "long": b.f("M52 94 Q48 36 100 36 Q152 36 148 94 L154 198 Q126 208 100 204 Q74 208 46 198 Z", hexShade(col, 0.9))
        case "bob": b.f("M53 98 Q50 40 100 38 Q150 40 147 98 L150 142 Q100 152 50 142 Z", hexShade(col, 0.9))
        case "pigtails":
            b.ellipse(46, 134, 15, 30, col); b.ellipse(154, 134, 15, 30, col)
            b.ellipse(46, 134, 6, 20, hexLift(col, 0.12), 0.6)
        case "pony": b.f("M136 62 Q178 78 166 146 Q162 164 152 152 Q160 112 132 84 Z", hexShade(col, 0.92))
        case "bun":
            b.circle(100, 36, 19, col)
            b.s("M90 30 Q100 24 110 30", hexLift(col, 0.18), 3)
        case "curly":
            for (x, y) in [(58.0, 120.0), (142, 120), (54, 98), (146, 98)] { b.circle(x, y, 15, hexShade(col, 0.92)) }
        default: break
        }
    }

    static func hairFront(_ c: AvatarLook, _ col: UInt32, _ b: inout Builder) {
        let hl = hexLift(col, 0.16)
        switch c.hair {
        case "swept":
            b.f("M57 98 Q53 44 100 40 Q148 42 145 96 Q138 72 118 66 Q98 74 76 68 Q63 78 57 98 Z", col)
            b.s("M84 52 Q104 50 120 60", hl, 5)
        case "messy":
            b.f("M56 100 Q50 50 96 42 Q150 40 146 98 L138 80 L130 92 L120 74 L108 90 L98 72 L86 88 L76 74 L68 90 Z", col)
            b.s("M80 54 Q98 46 118 54", hl, 4)
        case "long":
            b.f("M55 104 Q53 40 100 40 Q147 40 145 104 Q136 66 102 60 Q100 64 98 60 Q64 66 55 104 Z", col)
            b.f("M55 96 Q50 140 58 176 Q66 178 70 172 Q62 134 66 92 Z", col)
            b.f("M145 96 Q150 140 142 176 Q134 178 130 172 Q138 134 134 92 Z", col)
            b.s("M74 56 Q86 50 96 52", hl, 4)
            b.s("M60 120 Q58 140 62 160", hl, 3, 0.7)
        case "pigtails", "pony":
            b.f("M57 102 Q55 42 100 42 Q145 42 143 102 Q134 66 102 60 Q100 64 98 60 Q66 66 57 102 Z", col)
            b.s("M74 56 Q86 50 96 52", hl, 4)
        case "bob":
            b.f("M55 106 Q53 44 100 42 Q147 44 145 106 Q140 72 112 64 Q92 84 55 106 Z", col)
            b.s("M110 52 Q126 54 136 66", hl, 4)
        case "bun":
            b.f("M57 100 Q55 44 100 44 Q145 44 143 100 Q132 70 100 66 Q68 70 57 100 Z", col)
        case "curly":
            for (x, y) in [(64.0, 72.0), (80, 56), (100, 50), (120, 56), (136, 72), (144, 90), (56, 90)] { b.circle(x, y, 15, col) }
            b.s("M64 74 Q100 60 136 74", col, 14)
        default: break
        }
    }

    // Face
    static func face(_ c: AvatarLook, _ b: inout Builder) {
        let ink: UInt32 = 0x3A2C2A, mouth: UInt32 = 0x9B5149
        func eye(_ x: Double) { b.ellipse(x, 100, 3.6, 4.6, ink) }
        func shut(_ x: Double) { b.s("M\(x - 5) 101 Q\(x) 96 \(x + 5) 101", ink, 2.6) }
        func brows() { b.s("M78 89 Q84 86 90 88 M110 88 Q116 86 122 89", hexShade(pick(hairColors, c.hairC), 0.95), 2.6, 0.75) }
        func blush() { b.ellipse(76, 112, 7, 4.5, 0xE9877E, 0.28); b.ellipse(124, 112, 7, 4.5, 0xE9877E, 0.28) }
        func nose() { b.s("M98 108 Q100 110 102 108", hexShade(pick(skins, c.skin), 0.82), 2.4) }
        func smile() { b.s("M93 117 Q100 122 107 117", mouth, 2.6) }
        brows()
        switch c.face {
        case "grin": eye(84); eye(116); blush(); nose(); b.f("M92 115 Q100 115 108 115 Q107 124 100 124 Q93 124 92 115 Z", mouth)
        case "happy": shut(84); shut(116); blush(); nose(); smile()
        case "wink": eye(84); shut(116); blush(); nose(); smile()
        case "calm": eye(84); eye(116); nose(); b.s("M95 118 L105 118", mouth, 2.6)
        default: eye(84); eye(116); blush(); nose(); smile()
        }
    }

    // Accessories on the head
    static func extra(_ c: AvatarLook, _ b: inout Builder) {
        let col = pick(cloth, c.extraC)
        switch c.extra {
        case "headband":
            b.s("M58 78 Q100 46 142 78", col, 7)
            b.f("M118 58 L106 50 L108 66 Z M118 58 L130 50 L128 66 Z", col)
            b.circle(118, 58, 4, hexShade(col, 0.85))
        case "cap":
            b.f("M56 82 Q56 36 100 36 Q144 36 144 82 Z", col)
            b.f("M60 84 Q100 72 140 84 Q146 92 132 92 Q100 84 68 92 Q54 92 60 84 Z", hexShade(col, 0.78))
            b.circle(100, 38, 4, hexShade(col, 0.8))
            b.s("M72 52 Q90 44 104 46", hexLift(col, 0.2), 4)
        case "clip":
            b.group(rot(-25, 130, 65)) { $0.rect(122, 62, 16, 6, 3, col) }
        case "glasses":
            let g: UInt32 = 0x3A2C2A
            b.circle(84, 100, 10, 0xFFFFFF, 0.18); b.circle(116, 100, 10, 0xFFFFFF, 0.18)
            b.add(Path(ellipseIn: CGRect(x: 74, y: 90, width: 20, height: 20)), .color(g, 1), stroke: 2.4)
            b.add(Path(ellipseIn: CGRect(x: 106, y: 90, width: 20, height: 20)), .color(g, 1), stroke: 2.4)
            b.s("M94 99 Q100 96 106 99", g, 2.4)
        case "beanie":
            b.f("M55 86 Q55 30 100 30 Q145 30 145 86 Z", col)
            b.rect(52, 74, 96, 16, 8, hexShade(col, 0.86))
            b.circle(100, 27, 10, hexShade(col, 0.86))
        default: break
        }
    }

    // Arms: returns path and hand position
    static func arm(_ side: String, _ kind: String) -> (String, Double, Double) {
        let m: Double = side == "L" ? -1 : 1
        let sx = 100 + 36 * m
        let p: [Double]
        switch kind {
        case "up": p = [sx + 38 * m, 134, sx + 44 * m, 98]
        case "heart": p = [sx + 40 * m, 112, sx + 46 * m, 44]
        case "out": p = [sx + 24 * m, 184, sx + 46 * m, 204]
        case "hug": p = [sx + 32 * m, 172, sx + 60 * m, 182]
        default: p = [sx + 10 * m, 190, sx + 8 * m, 222]
        }
        return ("M\(sx) 164 Q\(p[0]) \(p[1]) \(p[2]) \(p[3])", p[2], p[3])
    }

    /// One full character in a 200 × 300 box.
    static func character(_ c: AvatarLook, _ b: inout Builder, arms: (String, String) = ("down", "down"),
                          tilt: Double = 0, armBehind: String = "") {
        let sk = pick(skins, c.skin), hc = pick(hairColors, c.hairC)
        let tc = pick(cloth, c.topC), bc = pick(cloth, c.botC), sc = pick(cloth, c.shoeC)
        let sleeve = c.top == "dress" ? sk : tc
        let head = rot(tilt, 100, 146)

        func drawArm(_ side: String, _ b: inout Builder) {
            let (d, x, y) = arm(side, side == "L" ? arms.0 : arms.1)
            b.s(d, sleeve, 21)
            b.circle(x, y, 9.5, sk)
        }

        b.group(head) { hairBack(c, hc, &$0) }
        if armBehind == "L" { drawArm("L", &b) }
        if armBehind == "R" { drawArm("R", &b) }

        // Legs
        let skirtish = c.top == "dress" || c.bottom == "skirt"
        if skirtish || c.bottom == "shorts" {
            b.rect(77, 240, 18, 46, 8, sk); b.rect(105, 240, 18, 46, 8, sk)
            if c.bottom == "shorts" && c.top != "dress" {
                b.f("M64 232 L136 232 L138 262 L104 262 L100 248 L96 262 L62 262 Z", bc)
            }
        } else {
            b.rect(70, 232, 29, 58, 11, bc); b.rect(101, 232, 29, 58, 11, bc)
            b.rect(99, 232, 2, 40, 0, hexShade(bc, 0.85))
        }
        b.f("M64 296 Q64 284 82 284 Q100 284 100 296 Z", sc)
        b.f("M100 296 Q100 284 118 284 Q136 284 136 296 Z", sc)

        // Torso
        let bodyCol: UInt32 = c.top == "raglan" ? 0xF2E8DC : tc
        b.f("M56 180 Q56 152 84 148 L116 148 Q144 152 144 180 L146 238 Q146 244 140 244 L60 244 Q54 244 54 238 Z", bodyCol)
        b.f("M128 156 Q144 166 144 238 L130 238 Q134 196 128 156 Z", hexShade(bodyCol, 0.93))
        let neck = "M84 148 Q100 162 116 148"
        switch c.top {
        case "sweater":
            b.f(neck, sk); b.s(neck, hexShade(tc, 0.82), 5)
            b.rect(54, 232, 92, 10, 4, hexShade(tc, 0.88))
        case "hoodie":
            b.f("M70 154 Q100 138 130 154 Q120 172 100 172 Q80 172 70 154 Z", hexShade(tc, 0.86))
            b.s("M93 168 L92 192 M107 168 L108 192", hexLift(tc, 0.55), 2.6)
            b.f("M76 210 L124 210 L120 230 L80 230 Z", hexShade(tc, 0.9))
        case "blouse":
            b.f("M86 148 Q100 160 114 148", sk)
            b.f("M78 148 Q78 166 98 162 L100 152 L102 162 Q122 166 122 148 Z", 0xFFFFFF)
            for y in [180.0, 196, 212] { b.circle(100, y, 2.6, hexShade(tc, 0.75)) }
        case "raglan":
            b.f("M86 148 Q100 160 114 148", sk); b.s("M86 148 Q100 160 114 148", tc, 5)
            b.f("M56 180 Q56 152 84 148 L66 184 Z M144 180 Q144 152 116 148 L134 184 Z", tc)
        case "puff":
            b.rect(84, 148, 32, 14, 4, sk)
            b.circle(60, 164, 17, hexLift(tc, 0.08)); b.circle(140, 164, 17, hexLift(tc, 0.08))
        case "overalls":
            b.f("M86 148 Q100 160 114 148", sk)
            b.rect(72, 186, 56, 56, 6, bc)
            b.s("M76 188 L70 152 M124 188 L130 152", bc, 9)
            b.circle(78, 192, 3, hexLift(bc, 0.4)); b.circle(122, 192, 3, hexLift(bc, 0.4))
            b.rect(88, 200, 24, 16, 3, hexShade(bc, 0.9))
        case "dress":
            b.f("M86 148 Q100 160 114 148", sk)
            b.f("M62 218 L138 218 L154 268 Q100 280 46 268 Z", tc)
            b.s("M62 218 L138 218", hexShade(tc, 0.85), 5)
        default: break
        }
        if c.bottom == "skirt" && c.top != "dress" {
            b.f("M60 232 L140 232 L152 266 Q100 276 48 266 Z", bc)
            b.s("M60 232 L140 232", hexShade(bc, 0.85), 5)
        }
        if c.extra == "scarf" {
            let s = pick(cloth, c.extraC)
            b.f("M74 146 Q100 164 126 146 L128 160 Q100 176 72 160 Z", s)
            b.rect(112, 160, 14, 34, 5, hexShade(s, 0.9))
        }
        if armBehind != "L" { drawArm("L", &b) }
        if armBehind != "R" { drawArm("R", &b) }

        // Head
        b.group(head) { h in
            h.rect(88, 124, 24, 28, 8, hexShade(sk, 0.92))
            if c.hair != "long" && c.hair != "bob" {
                h.ellipse(59, 100, 7, 10, hexShade(sk, 0.96)); h.ellipse(141, 100, 7, 10, hexShade(sk, 0.96))
            }
            h.ellipse(100, 94, 42, 46, sk)
            face(c, &h)
            hairFront(c, hc, &h)
            extra(c, &h)
        }
    }

    static func heart(_ x: Double, _ y: Double, _ s: Double, _ c: UInt32, _ a: Double, _ b: inout Builder) {
        b.group(CGAffineTransform(a: s, b: 0, c: 0, d: s, tx: x, ty: y)) {
            $0.f("M0 6 C0 -2 10 -4 12 3 C14 -4 24 -2 24 6 C24 14 12 20 12 22 C12 20 0 14 0 6 Z", c, a)
        }
    }

    static func place(_ p: String, _ b: inout Builder) {
        switch p {
        case "room":
            b.rect(0, 0, 400, 300, 0, 0xF1E3D6); b.rect(0, 236, 400, 64, 0, 0xDFC6AE)
            b.rect(254, 44, 104, 92, 8, 0x3E4A73); b.circle(330, 70, 11, 0xF6E7BC)
            b.s("M254 90 L358 90 M306 44 L306 136", 0xF1E3D6, 6)
            b.s("M20 30 Q120 60 230 30", 0xC4A88F, 2)
            let bulbs: [UInt32] = [0xE8B04B, 0xE7A9B5, 0x9CC3C9]
            for (i, x) in [30.0, 62, 94, 126, 158, 190, 222].enumerated() { b.circle(x, 36 + Double(i % 2) * 10, 5, bulbs[i % 3]) }
            b.rect(40, 176, 26, 62, 6, 0xC08A68); b.circle(53, 162, 22, 0x6F8F5E)
        case "stars":
            b.rect(0, 0, 400, 300, 0, 0x2B3156); b.circle(332, 62, 24, 0xF6E7BC); b.circle(343, 55, 22, 0x2B3156)
            for i in 0..<26 {
                b.circle(Double((i * 67) % 400), Double((i * 41) % 170), i % 3 == 0 ? 2 : 1.3, 0xFFFFFF, 0.45 + Double(i % 4) * 0.12)
            }
            b.f("M0 244 Q120 208 220 234 Q320 258 400 226 L400 300 L0 300 Z", 0x3B4675)
        case "park":
            b.rect(0, 0, 400, 300, 0, 0xDCEAF0); b.circle(70, 62, 24, 0xF2D488)
            b.f("M0 226 Q200 188 400 226 L400 300 L0 300 Z", 0xA9C79A)
            b.rect(318, 146, 15, 70, 5, 0x9A7054); b.circle(325, 132, 32, 0x7FA36D)
        case "sunset":
            b.add(Path(CGRect(x: 0, y: 0, width: 400, height: 300)), .linear(0xEDB0A6, 0xF5D5AE))
            b.circle(200, 200, 44, 0xFBE3AE); b.rect(0, 200, 400, 42, 0, 0xA3BCD8)
            b.f("M0 242 Q200 230 400 242 L400 300 L0 300 Z", 0xEFD8B6)
        default:
            b.rect(0, 0, 400, 300, 0, 0xF3EEE8); b.circle(200, 168, 140, 0xE7DED3)
        }
    }

    /// The two of you in a 400 × 300 scene.
    static func scene(_ a: AvatarLook, _ bLook: AvatarLook, pose: String, place p: String) -> Builder {
        var b = Builder()
        place(p, &b)
        var lx = 62.0, rx = 170.0
        var la: (String, String) = ("down", "down"), ra: (String, String) = ("down", "down")
        var lt = 0.0, rt = 0.0, behind = ""
        switch pose {
        case "hands": la = ("down", "out"); ra = ("out", "down"); lx = 60; rx = 186
        case "hug": la = ("down", "hug"); ra = ("hug", "down"); lt = 8; rt = -8; behind = "L"; lx = 72; rx = 150
        case "wave": la = ("up", "down"); ra = ("down", "up")
        case "heart": la = ("down", "heart"); ra = ("heart", "down"); lt = 5; rt = -5; lx = 60; rx = 186
        default: break
        }
        let s = 0.76, y = 56.0
        b.ellipse(200, y + 294 * s, 118, 9, 0x000000, 0.07)
        b.group(CGAffineTransform(a: s, b: 0, c: 0, d: s, tx: rx, ty: y)) { character(bLook, &$0, arms: ra, tilt: rt, armBehind: behind) }
        b.group(CGAffineTransform(a: s, b: 0, c: 0, d: s, tx: lx, ty: y)) { character(a, &$0, arms: la, tilt: lt) }
        if pose == "heart" {
            heart(185, 50, 1.3, 0xD9707F, 1, &b)
        } else {
            heart(190, 30, 0.9, 0xD9707F, 0.9, &b); heart(214, 16, 0.55, 0xE7A9B5, 0.9, &b)
        }
        return b
    }

    static func single(_ c: AvatarLook) -> Builder {
        var b = Builder()
        character(c, &b)
        return b
    }
}

// MARK: - Drawing views

/// Draws a Builder's shapes, fitting the given view box into the view.
struct VectorCanvas: View {
    let prims: [Prim]
    let box: CGRect

    var body: some View {
        Canvas { ctx, size in
            let k = max(size.width / box.width, size.height / box.height)
            ctx.translateBy(x: (size.width - box.width * k) / 2 - box.minX * k,
                            y: (size.height - box.height * k) / 2 - box.minY * k)
            ctx.scaleBy(x: k, y: k)
            for p in prims {
                let shading: GraphicsContext.Shading
                switch p.paint {
                case .color(let c, let a): shading = .color(Color(hex: c).opacity(a))
                case .linear(let c1, let c2):
                    shading = .linearGradient(Gradient(colors: [Color(hex: c1), Color(hex: c2)]),
                                              startPoint: CGPoint(x: 0, y: 0), endPoint: CGPoint(x: 0, y: 300))
                }
                if let w = p.stroke {
                    ctx.stroke(p.path, with: shading, style: StrokeStyle(lineWidth: w, lineCap: .round, lineJoin: .round))
                } else {
                    ctx.fill(p.path, with: shading)
                }
            }
        }
    }
}

/// Head and shoulders, for chats and lists.
struct AvatarHead: View {
    let look: AvatarLook
    var body: some View {
        VectorCanvas(prims: AvatarArt.single(look).prims, box: CGRect(x: 36, y: 26, width: 128, height: 128))
    }
}

/// The couple scene.
struct CoupleScene: View {
    let a: AvatarLook
    let b: AvatarLook
    let pose: String
    let place: String
    var body: some View {
        VectorCanvas(prims: AvatarArt.scene(a, b, pose: pose, place: place).prims,
                     box: CGRect(x: 0, y: 0, width: 400, height: 300))
            .aspectRatio(4 / 3, contentMode: .fit)
    }
}
