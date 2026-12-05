import SwiftUI
import UIKit
import UserNotifications

// MARK: - Calendar helpers

enum CalKit {
    private static let fmt: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
    static func key(_ d: Date) -> String { fmt.string(from: d) }
    static func date(_ k: String) -> Date? { fmt.date(from: k) }
    static func startOfMonth(_ d: Date) -> Date {
        let cal = Calendar.current
        return cal.date(from: cal.dateComponents([.year, .month], from: d)) ?? d
    }
    static func countdown(_ days: Int) -> String {
        switch days {
        case 0: return "Today"
        case 1: return "Tomorrow"
        case let n where n > 1: return "\(n) days left"
        case let n: return "\(-n) days ago"
        }
    }
    /// Icons for dates (older dates that used emoji still show fine).
    static let emojis = ["gift.fill", "heart.fill", "sparkles", "star.fill", "airplane", "house.fill",
                         "graduationcap.fill", "fork.knife", "music.note", "camera.fill", "leaf.fill",
                         "film.fill", "cross.case.fill", "briefcase.fill", "bell.fill", "calendar"]
}

extension CalEvent {
    /// The next time this date happens (this year or next, for yearly ones).
    func nextDate(from now: Date = Date()) -> Date? {
        guard let d = CalKit.date(day) else { return nil }
        guard yearly else { return d }
        let cal = Calendar.current
        let start = cal.startOfDay(for: now)
        var comps = cal.dateComponents([.month, .day], from: d)
        var y = cal.component(.year, from: start)
        for _ in 0..<2 {
            comps.year = y
            if let c = cal.date(from: comps), c >= start { return c }
            y += 1
        }
        return nil
    }

    func daysLeft(from now: Date = Date()) -> Int? {
        guard let n = nextDate(from: now) else { return nil }
        let cal = Calendar.current
        return cal.dateComponents([.day], from: cal.startOfDay(for: now), to: cal.startOfDay(for: n)).day
    }

    func occurs(on date: Date) -> Bool {
        if !yearly { return day == CalKit.key(date) }
        guard let d = CalKit.date(day) else { return false }
        let cal = Calendar.current
        let a = cal.dateComponents([.month, .day], from: d)
        let b = cal.dateComponents([.month, .day], from: date)
        return a.month == b.month && a.day == b.day && date >= cal.startOfDay(for: d)
    }

    var reminderText: String? {
        guard let r = remind else { return nil }
        switch r {
        case 0: return "reminder on the day"
        case 1: return "reminder 1 day before"
        case 7: return "reminder 1 week before"
        default: return "reminder \(r) days before"
        }
    }
}

// MARK: - Reminders (scheduled on each phone, so they arrive even when Pair is closed)

enum Reminders {
    static func schedule(_ events: [CalEvent]) {
        let center = UNUserNotificationCenter.current()
        center.getPendingNotificationRequests { reqs in
            center.removePendingNotificationRequests(withIdentifiers: reqs.map(\.identifier).filter { $0.hasPrefix("cal-") })
            let cal = Calendar.current
            var count = 0
            for e in events {
                guard let r = e.remind, let next = e.nextDate() else { continue }
                for off in Set([0, r]).sorted(by: >) {
                    guard count < 60,
                          let day = cal.date(byAdding: .day, value: -off, to: next),
                          let at = cal.date(bySettingHour: 9, minute: 0, second: 0, of: day),
                          at > Date() else { continue }
                    let c = UNMutableNotificationContent()
                    c.title = e.title
                    c.body = off == 0 ? "It's today" : off == 1 ? "It's tomorrow" : "\(off) days to go"
                    c.sound = .default
                    let comps = cal.dateComponents([.year, .month, .day, .hour, .minute], from: at)
                    center.add(UNNotificationRequest(identifier: "cal-\(e.id)-\(off)", content: c,
                                                     trigger: UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)))
                    count += 1
                }
            }
        }
    }
}

// MARK: - Dates tab

struct EventDraft: Identifiable {
    let id = UUID()
    var eventID: Int?
    var title = ""
    var emoji = "gift.fill"
    var date = Date()
    var yearly = false
    var remind = 1          // -1 = none
}

private struct PhotoTarget: Identifiable { let id = UUID(); let day: String; let event: Int?; let label: String }
private struct DayViewer: Identifiable { let id = UUID(); let image: UIImage }

struct DatesTab: View {
    @ObservedObject var store: ChatStore
    let theme: Theme
    @State private var month = CalKit.startOfMonth(Date())
    @State private var selected = Calendar.current.startOfDay(for: Date())
    @State private var draft: EventDraft?
    @State private var photoFor: PhotoTarget?
    @State private var viewing: DayViewer?

    private var cal: Calendar { Calendar.current }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Text("Dates").font(.system(size: 32, weight: .bold, design: .rounded))
                    Spacer()
                    Button { draft = EventDraft(date: selected) } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundColor(.white)
                            .frame(width: 38, height: 38)
                            .background(Circle().fill(theme.gradient))
                    }
                }
                .padding(.horizontal, 20).padding(.top, 8)

                comingUp
                monthCard
                dayPanel
            }
            .padding(.bottom, 30)
        }
        .background(Color.page.ignoresSafeArea())
        .sheet(item: $draft) { d in
            EventEditor(draft: d, theme: theme,
                        onSave: { e in
                            store.saveEvent(id: e.eventID, title: e.title, emoji: e.emoji, date: e.date,
                                            yearly: e.yearly, remind: e.remind < 0 ? nil : e.remind)
                            selected = cal.startOfDay(for: e.date)
                            month = CalKit.startOfMonth(e.date)
                        },
                        onDelete: { id in store.delete(id) })
        }
        .fullScreenCover(item: $photoFor) { t in
            InstantComposer(theme: theme, peer: store.peer,
                            heading: "Add a photo",
                            blurb: "It's saved on \(t.label) for both of you.",
                            shareLabel: "Save to \(t.label)") { img, caption in
                store.addDayPhoto(img, day: t.day, caption: caption, event: t.event)
            }
        }
        .fullScreenCover(item: $viewing) { v in PhotoViewer(image: v.image) }
    }

    // MARK: Coming up

    @ViewBuilder private var comingUp: some View {
        let list = Array(store.upcoming.prefix(8))
        if let first = list.first {
            VStack(alignment: .leading, spacing: 10) {
                Button { jump(to: first) } label: {
                    HStack(spacing: 14) {
                        Glyph(value: first.emoji, size: 28, color: .white)
                            .frame(width: 64, height: 64)
                            .background(Circle().fill(Color.white.opacity(0.2)))
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Next up").font(.caption.bold()).opacity(0.85)
                            Text(first.title).font(.title3.bold()).lineLimit(1)
                            Text(first.nextDate()?.formatted(.dateTime.weekday(.wide).day().month(.wide)) ?? "")
                                .font(.caption).opacity(0.9)
                        }
                        Spacer(minLength: 0)
                        VStack(spacing: 0) {
                            let d = first.daysLeft() ?? 0
                            Text(d == 0 ? "Today" : "\(d)").font(.system(size: d == 0 ? 20 : 34, weight: .heavy, design: .rounded))
                            if d > 0 { Text(d == 1 ? "day" : "days").font(.caption.bold()).opacity(0.85) }
                        }
                    }
                    .foregroundColor(.white)
                    .padding(16)
                    .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(theme.gradient))
                    .shadow(color: theme.start.opacity(0.3), radius: 12, y: 6)
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 20)

                if list.count > 1 {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(Array(list.dropFirst().enumerated()), id: \.element.id) { i, e in
                                Button { jump(to: e) } label: {
                                    VStack(alignment: .leading, spacing: 5) {
                                        IconBadge(icon: e.emoji, color: theme.accent, size: 38)
                                        Text(e.title).font(.subheadline.bold()).lineLimit(1)
                                        Text(CalKit.countdown(e.daysLeft() ?? 0))
                                            .font(.caption.bold()).foregroundColor(theme.accent)
                                        Text(e.nextDate()?.formatted(.dateTime.day().month(.abbreviated)) ?? "")
                                            .font(.caption2).foregroundColor(.secondary)
                                    }
                                    .padding(14)
                                    .frame(width: 136, alignment: .leading)
                                    .background(RoundedRectangle(cornerRadius: 20, style: .continuous)
                                        .fill(Color.card))
                                    .shadow(color: .black.opacity(0.05), radius: 10, y: 3)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 20)
                    }
                }
            }
        } else {
            HStack(spacing: 14) {
                IconBadge(icon: "calendar.badge.plus", color: theme.accent, size: 52)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Mark your special days").font(.headline)
                    Text("Birthdays, anniversaries, trips… both of you will see them.")
                        .font(.caption).foregroundColor(.secondary)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Color.card))
            .shadow(color: .black.opacity(0.05), radius: 12, y: 4)
            .padding(.horizontal, 20)
        }
    }

    private func jump(to e: CalEvent) {
        guard let d = e.nextDate() else { return }
        withAnimation { month = CalKit.startOfMonth(d); selected = cal.startOfDay(for: d) }
    }

    // MARK: Month grid

    private var monthCard: some View {
        let first = month
        let count = cal.range(of: .day, in: .month, for: first)?.count ?? 30
        let offset = (cal.component(.weekday, from: first) - cal.firstWeekday + 7) % 7
        let symbols = cal.veryShortStandaloneWeekdaySymbols
        let heads = (0..<7).map { symbols[($0 + cal.firstWeekday - 1) % 7] }
        return VStack(spacing: 12) {
            HStack {
                Button { shiftMonth(-1) } label: { Image(systemName: "chevron.left").font(.headline) }
                Spacer()
                Text(first.formatted(.dateTime.month(.wide).year())).font(.headline)
                Spacer()
                Button { shiftMonth(1) } label: { Image(systemName: "chevron.right").font(.headline) }
            }
            .foregroundColor(theme.accent)
            .padding(.horizontal, 6)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 7), spacing: 6) {
                ForEach(0..<7, id: \.self) { i in
                    Text(heads[i]).font(.caption2.bold()).foregroundColor(.secondary)
                }
                ForEach(0..<(offset + count), id: \.self) { i in
                    if i < offset {
                        Color.clear.frame(height: 46)
                    } else if let d = cal.date(byAdding: .day, value: i - offset, to: first) {
                        dayCell(d)
                    }
                }
            }
            if !cal.isDate(month, equalTo: Date(), toGranularity: .month) {
                Button("Back to today") {
                    withAnimation { month = CalKit.startOfMonth(Date()); selected = cal.startOfDay(for: Date()) }
                }
                .font(.caption.bold())
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(Color.card))
        .shadow(color: .black.opacity(0.05), radius: 12, y: 4)
        .padding(.horizontal, 20)
        .gesture(DragGesture(minimumDistance: 30).onEnded { g in
            if g.translation.width < -50 { shiftMonth(1) } else if g.translation.width > 50 { shiftMonth(-1) }
        })
    }

    private func shiftMonth(_ n: Int) {
        if let m = cal.date(byAdding: .month, value: n, to: month) {
            withAnimation(.easeOut(duration: 0.2)) { month = m }
        }
    }

    private func dayCell(_ d: Date) -> some View {
        let key = CalKit.key(d)
        let evs = store.events.filter { $0.occurs(on: d) }
        let hasPhoto = store.dayPhotos.contains { $0.day == key }
        let isSel = cal.isDate(d, inSameDayAs: selected)
        let isToday = cal.isDateInToday(d)
        return Button { withAnimation(.easeOut(duration: 0.15)) { selected = cal.startOfDay(for: d) } } label: {
            VStack(spacing: 1) {
                Text("\(cal.component(.day, from: d))")
                    .font(.system(size: 15, weight: isToday || isSel ? .heavy : .medium, design: .rounded))
                    .foregroundColor(isSel ? .white : isToday ? theme.accent : .primary)
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(isSel ? AnyShapeStyle(theme.gradient) : AnyShapeStyle(Color.clear)))
                    .overlay(Circle().stroke(isToday && !isSel ? theme.accent : Color.clear, lineWidth: 1.5))
                HStack(spacing: 1) {
                    if !evs.isEmpty { Circle().fill(theme.accent).frame(width: 5, height: 5) }
                    if hasPhoto { Circle().fill(Color.secondary.opacity(0.6)).frame(width: 5, height: 5) }
                }
                .frame(height: 12)
            }
            .frame(maxWidth: .infinity, minHeight: 46)
        }
        .buttonStyle(.plain)
    }

    // MARK: Selected day

    private var dayPanel: some View {
        let key = CalKit.key(selected)
        let evs = store.events.filter { $0.occurs(on: selected) }
        let loose = store.dayPhotos.filter { $0.day == key && $0.event == nil }
        let label = selected.formatted(.dateTime.day().month(.wide))
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text(cal.isDateInToday(selected) ? "Today" : selected.formatted(.dateTime.weekday(.wide)))
                        .font(.caption.bold()).foregroundColor(theme.accent)
                    Text(selected.formatted(.dateTime.day().month(.wide).year())).font(.title3.bold())
                }
                Spacer()
                Button { photoFor = PhotoTarget(day: key, event: nil, label: label) } label: {
                    Image(systemName: "camera.fill").font(.system(size: 15, weight: .semibold))
                        .foregroundColor(theme.accent)
                        .frame(width: 38, height: 38)
                        .background(Circle().fill(theme.accent.opacity(0.12)))
                }
                Button { draft = EventDraft(date: selected) } label: {
                    Label("Mark", systemImage: "plus").font(.subheadline.bold())
                        .foregroundColor(.white)
                        .padding(.horizontal, 14).frame(height: 38)
                        .background(Capsule().fill(theme.gradient))
                }
            }

            if evs.isEmpty && loose.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "sparkles").font(.system(size: 26)).foregroundColor(theme.accent)
                    Text("Nothing here yet").font(.subheadline.bold())
                    Text("Mark this day or save a photo on it.").font(.caption).foregroundColor(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 20)
                .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color.card))
            }

            ForEach(evs) { e in eventRow(e, key: key, label: label) }

            if !loose.isEmpty {
                Text("Photos of the day").font(.subheadline.bold()).padding(.top, 4)
                photoGrid(loose)
            }
        }
        .padding(.horizontal, 20)
    }

    private func eventRow(_ e: CalEvent, key: String, label: String) -> some View {
        let photos = store.dayPhotos.filter { $0.event == e.id }
        let by = e.creator == store.me ? "You" : e.creator
        let details = [by == "You" ? "added by you" : "added by \(by)",
                       e.yearly ? "every year" : nil, e.reminderText].compactMap { $0 }.joined(separator: " · ")
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                IconBadge(icon: e.emoji, color: theme.accent, size: 52)
                VStack(alignment: .leading, spacing: 3) {
                    Text(e.title).font(.headline)
                    Text(details).font(.caption).foregroundColor(.secondary).lineLimit(2)
                    if let d = e.daysLeft(), d >= 0 {
                        Text(CalKit.countdown(d)).font(.caption.bold()).foregroundColor(theme.accent)
                    }
                }
                Spacer(minLength: 0)
                Button { photoFor = PhotoTarget(day: key, event: e.id, label: e.title) } label: {
                    Image(systemName: "camera.fill").font(.system(size: 14, weight: .semibold))
                        .foregroundColor(theme.accent)
                        .frame(width: 34, height: 34)
                        .background(Circle().fill(theme.accent.opacity(0.12)))
                }
            }
            .contentShape(Rectangle())
            .onTapGesture {
                draft = EventDraft(eventID: e.id, title: e.title, emoji: e.emoji,
                                   date: CalKit.date(e.day) ?? selected, yearly: e.yearly, remind: e.remind ?? -1)
            }
            if !photos.isEmpty { photoGrid(photos) }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color.card))
        .shadow(color: .black.opacity(0.06), radius: 8, y: 2)
    }

    private func photoGrid(_ photos: [DayPhoto]) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
            ForEach(photos) { p in
                VStack(alignment: .leading, spacing: 3) {
                    Color.field
                        .aspectRatio(1, contentMode: .fit)
                        .overlay(Group {
                            if let ui = ImageCache.get("dp\(p.id)", p.image) {
                                Image(uiImage: ui).resizable().scaledToFill()
                            }
                        })
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .onTapGesture {
                            if let ui = ImageCache.get("dp\(p.id)", p.image) { viewing = DayViewer(image: ui) }
                        }
                        .contextMenu {
                            if p.sender == store.me {
                                Button(role: .destructive) { store.delete(p.id) } label: {
                                    Label("Delete photo", systemImage: "trash")
                                }
                            }
                        }
                    if !p.caption.isEmpty {
                        Text(p.caption).font(.caption2).lineLimit(1).foregroundColor(.secondary)
                    }
                }
            }
        }
    }
}

// MARK: - Add / edit a date

struct EventEditor: View {
    @State var draft: EventDraft
    let theme: Theme
    var onSave: (EventDraft) -> Void
    var onDelete: (Int) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var confirmDelete = false

    var body: some View {
        NavigationView {
            Form {
                Section {
                    HStack(spacing: 12) {
                        IconBadge(icon: draft.emoji, color: theme.accent, size: 58)
                        TextField("What's the occasion?", text: $draft.title)
                            .font(.title3.weight(.semibold))
                    }
                    .padding(.vertical, 4)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(CalKit.emojis, id: \.self) { e in
                                Button { draft.emoji = e } label: {
                                    Glyph(value: e, size: 18, color: draft.emoji == e ? theme.accent : .secondary)
                                        .frame(width: 44, height: 44)
                                        .background(Circle().fill(draft.emoji == e ? theme.accent.opacity(0.18) : Color.clear))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                Section {
                    DatePicker("Date", selection: $draft.date, displayedComponents: .date)
                        .datePickerStyle(.graphical)
                    Toggle(isOn: $draft.yearly) { Label("Every year", systemImage: "repeat") }
                }
                Section {
                    Picker("Remind us", selection: $draft.remind) {
                        Text("No reminder").tag(-1)
                        Text("On the day").tag(0)
                        Text("1 day before").tag(1)
                        Text("3 days before").tag(3)
                        Text("1 week before").tag(7)
                    }
                } footer: {
                    Text("Both phones get the reminder at 9 AM, even when Pair is closed.")
                }
                if let id = draft.eventID {
                    Section {
                        Button("Delete this date", role: .destructive) { confirmDelete = true }
                    }
                    .confirmationDialog("Delete this date for both of you?", isPresented: $confirmDelete,
                                        titleVisibility: .visible) {
                        Button("Delete", role: .destructive) { onDelete(id); dismiss() }
                    }
                }
            }
            .navigationTitle(draft.eventID == nil ? "Mark a date" : "Edit date")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        var d = draft
                        d.title = d.title.trimmingCharacters(in: .whitespaces)
                        onSave(d)
                        dismiss()
                    }
                    .font(.headline)
                    .disabled(draft.title.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .tint(theme.accent)
    }
}
