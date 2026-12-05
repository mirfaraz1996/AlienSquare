import SwiftUI
import UIKit
import PhotosUI

// MARK: - Fixed settings (edit here to change names or server)

enum Config {
    static let defaultServer = "https://aliensquare.mirfaraz1996.workers.dev"
    static let people = ["Alien", "Square"]
    static func avatar(_ name: String) -> String { String(name.prefix(1)).uppercased() }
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

// MARK: - Settings

struct SettingsView: View {
    @ObservedObject var store: ChatStore
    @Binding var themeID: String
    @Binding var appearance: Int
    let account: Account
    var onChange: (Account?) -> Void
    var inSheet = true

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
    @AppStorage("stayMinutes") private var stayMinutes = 0
    @AppStorage("alertText") private var alertText = true
    @AppStorage("customBuzz") private var customData = Data()
    @State private var showSince = false
    @State private var showPatterns = false
    @State private var showStudio = false

    private var theme: Theme { Theme.named(themeID) }
    private var version: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "" }

    var body: some View {
        Group {
            if inSheet {
                NavigationView {
                    form
                        .navigationTitle("Settings")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                        }
                }
            } else {
                VStack(spacing: 0) {
                    HStack {
                        Text("You").font(.system(size: 32, weight: .bold, design: .rounded))
                        Spacer()
                    }
                    .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 4)
                    form
                }
                .background(Color(.systemGroupedBackground).ignoresSafeArea())
            }
        }
        .tint(theme.accent)
    }

    private var form: some View {
            Form {
                Section {
                    HStack(spacing: 14) {
                        Avatar(name: account.me, size: 60)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(account.me).font(.title3.bold())
                            Text("Paired with \(store.peer)")
                                .font(.subheadline).foregroundColor(.secondary)
                        }
                    }
                    .padding(.vertical, 6)
                    Button { showStudio = true } label: {
                        HStack {
                            Label("Edit my avatar", systemImage: "paintbrush")
                            Spacer()
                            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundColor(.secondary)
                        }
                    }
                    .foregroundColor(.primary)
                    Button { showSince = true } label: {
                        HStack {
                            Label("Together since", systemImage: "heart.circle")
                            Spacer()
                            Text(store.togetherSince.flatMap { CalKit.date($0) }?.formatted(date: .abbreviated, time: .omitted) ?? "Add")
                                .foregroundColor(.secondary)
                        }
                    }
                    .foregroundColor(.primary)
                    Button { showPatterns = true } label: {
                        HStack {
                            Label("Miss you patterns", systemImage: "waveform")
                            Spacer()
                            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundColor(.secondary)
                        }
                    }
                    .foregroundColor(.primary)
                }
                .sheet(isPresented: $showSince) {
                    SinceEditor(theme: theme, current: store.togetherSince.flatMap { CalKit.date($0) }) { d in
                        store.setTogetherSince(d)
                    }
                }
                .sheet(isPresented: $showPatterns) { PatternsView(theme: theme) }
                .sheet(isPresented: $showStudio) { AvatarStudio(store: store, theme: theme) }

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
                        Text("Short double").tag("msg")
                        ForEach(Buzz.all) { p in Text(p.name).tag(p.id) }
                    }
                    Button {
                        if let b = Buzz.find(msgBuzz) { Buzz.play(b.times) }
                    } label: { Label("Feel it", systemImage: "hand.tap") }
                    .disabled(msgBuzz == "off")
                } header: { Text("Vibrations") } footer: {
                    Text("Messages and Miss you buzzes vibrate in these patterns.")
                }

                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("Stay connected after leaving Pair", systemImage: "bolt.horizontal.circle")
                        Picker("Stay connected", selection: $stayMinutes) {
                            Text("Off").tag(0)
                            Text("30 min").tag(30)
                            Text("2 hours").tag(120)
                            Text("Always").tag(-1)
                        }
                        .pickerStyle(.segmented)
                    }
                    .padding(.vertical, 4)
                    .onChange(of: stayMinutes) { m in if m != 0 { LocalAlert.requestPermission() } }
                    if stayMinutes != 0 {
                        Toggle(isOn: $alertText) {
                            Label("Show message text in alerts", systemImage: "text.bubble")
                        }
                    }
                } header: { Text("Background") } footer: {
                    Text("While connected, buzzes vibrate and Pair shows its own alerts even when minimized or locked, and your music keeps playing. 30 min or 2 hours saves battery: after that Pair disconnects and Bark (below) takes over. Swiping Pair away or restarting the phone also hands over to Bark.")
                }

                Section {
                    HStack(spacing: 10) {
                        Circle().fill(store.connected ? Color.green : Color.orange).frame(width: 10, height: 10)
                        Text(store.connected ? "Connected · encrypted" : (store.problem ?? "Connecting…"))
                    }
                    Button(testing ? "Testing…" : "Test connection") {
                        testing = true
                        Task {
                            testResult = (await store.test()) ?? "All good. Connected and encrypted"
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
                        ForEach(Config.people, id: \.self) { p in Text(p).tag(p) }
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
            .onAppear { serverText = account.server }
            .alert("Log out of this phone?", isPresented: $confirmLogout) {
                Button("Log out", role: .destructive) { dismiss(); onChange(nil) }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Only needed to change your secret phrase. Messages stay safe on the server.")
            }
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
