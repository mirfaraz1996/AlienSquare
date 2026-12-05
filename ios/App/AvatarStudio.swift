import SwiftUI

/// Dress up your avatar and choose the couple pose and place. Changes sync to the other phone.
struct AvatarStudio: View {
    @ObservedObject var store: ChatStore
    @ObservedObject private var book = AvatarBook.shared
    let theme: Theme
    @Environment(\.dismiss) private var dismiss
    @State private var look = AvatarLook()
    @State private var pose = "side"
    @State private var place = "studio"
    @State private var cat = "hair"

    private let cats: [(String, String)] = [("hair", "Hair"), ("face", "Face"), ("top", "Top"),
                                            ("bottom", "Bottom"), ("extra", "Extras")]

    var body: some View {
        NavigationView {
            VStack(spacing: 0) {
                // Live preview
                VStack(spacing: 10) {
                    CoupleScene(a: store.me == Config.people.first ? look : book.look(store.peer),
                                b: store.me == Config.people.first ? book.look(store.peer) : look,
                                pose: pose, place: place)
                        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                    chips(AvatarArt.poses, selected: pose) { pose = $0 }
                    chips(AvatarArt.places, selected: place) { place = $0 }
                }
                .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 10)

                // Categories
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(cats, id: \.0) { c in
                            Button { withAnimation(.easeOut(duration: 0.15)) { cat = c.0 } } label: {
                                Text(c.1).font(.subheadline.weight(.semibold))
                                    .padding(.horizontal, 14).frame(height: 36)
                                    .background(Capsule().fill(cat == c.0 ? Color.primary : Color.field))
                                    .foregroundColor(cat == c.0 ? Color(.systemBackground) : .primary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 16)
                }
                .padding(.bottom, 8)

                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        switch cat {
                        case "hair":
                            optionGrid("hair", "Style")
                            swatches(AvatarArt.hairColors, "Colour", \.hairC)
                        case "face":
                            optionGrid("face", "Expression")
                            swatches(AvatarArt.skins, "Skin", \.skin)
                        case "top":
                            optionGrid("top", "Style")
                            swatches(AvatarArt.cloth, "Colour", \.topC)
                        case "bottom":
                            optionGrid("bottom", "Style")
                            swatches(AvatarArt.cloth, "Colour", \.botC)
                            swatches(AvatarArt.cloth, "Shoes", \.shoeC)
                        default:
                            optionGrid("extra", "Accessory")
                            swatches(AvatarArt.cloth, "Colour", \.extraC)
                        }
                        Button { surprise() } label: {
                            Label("Surprise me", systemImage: "shuffle")
                                .font(.subheadline.weight(.semibold))
                                .padding(.horizontal, 16).frame(height: 40)
                                .background(Capsule().fill(theme.soft))
                        }
                    }
                    .padding(.horizontal, 16).padding(.bottom, 30)
                }
            }
            .background(Color.page.ignoresSafeArea())
            .navigationTitle("Your avatar")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        store.saveAvatar(look)
                        if pose != book.pose || place != book.place { store.saveScene(pose: pose, place: place) }
                        UINotificationFeedbackGenerator().notificationOccurred(.success)
                        dismiss()
                    }
                    .font(.headline)
                }
            }
            .onAppear {
                look = book.look(store.me)
                pose = book.pose
                place = book.place
            }
        }
        .tint(theme.accent)
    }

    private func chips(_ list: [(String, String)], selected: String, _ pick: @escaping (String) -> Void) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(list, id: \.0) { item in
                    Button { withAnimation(.easeOut(duration: 0.2)) { pick(item.0) } } label: {
                        Text(item.1).font(.caption.weight(.semibold))
                            .padding(.horizontal, 12).frame(height: 32)
                            .background(Capsule().fill(selected == item.0 ? theme.accent : Color.card))
                            .foregroundColor(selected == item.0 ? .white : .primary)
                            .overlay(Capsule().stroke(Color.hairline, lineWidth: selected == item.0 ? 0 : 1))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func optionGrid(_ key: String, _ title: String) -> some View {
        let list = AvatarArt.options[key] ?? []
        let bodyPart = key == "top" || key == "bottom"
        return VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.caption.weight(.semibold)).foregroundColor(.secondary)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 78), spacing: 8)], spacing: 8) {
                ForEach(list, id: \.self) { v in
                    let preview = with(key, v)
                    let on = value(key) == v
                    Button { withAnimation(.easeOut(duration: 0.15)) { look = preview } } label: {
                        VStack(spacing: 2) {
                            VectorCanvas(prims: AvatarArt.single(preview).prims,
                                         box: bodyPart ? CGRect(x: 24, y: 120, width: 152, height: 176)
                                                       : CGRect(x: 36, y: 20, width: 128, height: 128))
                                .aspectRatio(1, contentMode: .fit)
                            Text(AvatarArt.names[v] ?? v).font(.caption2.weight(.semibold))
                                .foregroundColor(.secondary).lineLimit(1)
                                .padding(.bottom, 6)
                        }
                        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.card))
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .stroke(on ? theme.accent : Color.hairline, lineWidth: on ? 2.5 : 1))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func swatches(_ colors: [UInt32], _ title: String, _ key: WritableKeyPath<AvatarLook, Int>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.caption.weight(.semibold)).foregroundColor(.secondary)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(colors.indices, id: \.self) { i in
                        Button { look[keyPath: key] = i } label: {
                            Circle().fill(Color(hex: colors[i]))
                                .frame(width: 36, height: 36)
                                .overlay(Circle().stroke(Color.card, lineWidth: 2))
                                .overlay(Circle().stroke(look[keyPath: key] == i ? theme.accent : Color.hairline,
                                                         lineWidth: look[keyPath: key] == i ? 2.5 : 1).padding(-3))
                        }
                        .buttonStyle(.plain)
                        .padding(3)
                    }
                }
            }
        }
    }

    private func value(_ key: String) -> String {
        switch key {
        case "hair": return look.hair
        case "face": return look.face
        case "top": return look.top
        case "bottom": return look.bottom
        default: return look.extra
        }
    }

    private func with(_ key: String, _ v: String) -> AvatarLook {
        var l = look
        switch key {
        case "hair": l.hair = v
        case "face": l.face = v
        case "top": l.top = v
        case "bottom": l.bottom = v
        default: l.extra = v
        }
        return l
    }

    private func surprise() {
        func r(_ k: String) -> String { (AvatarArt.options[k] ?? ["none"]).randomElement() ?? "none" }
        withAnimation {
            look.hair = r("hair"); look.face = r("face"); look.top = r("top"); look.bottom = r("bottom"); look.extra = r("extra")
            look.hairC = Int.random(in: 0..<AvatarArt.hairColors.count)
            look.topC = Int.random(in: 0..<AvatarArt.cloth.count)
            look.botC = Int.random(in: 0..<AvatarArt.cloth.count)
            look.shoeC = Int.random(in: 0..<AvatarArt.cloth.count)
            look.extraC = Int.random(in: 0..<AvatarArt.cloth.count)
        }
    }
}
