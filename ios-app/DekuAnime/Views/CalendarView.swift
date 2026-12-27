import SwiftUI

struct CalendarView: View {
    @State private var newEpisodes: [NewEpisodeItem] = []
    @State private var calendarDays: [CalendarDay] = []
    @State private var selectedDate: String = ""
    @State private var isLoading: Bool = true
    @State private var errorMessage: String? = nil

    private let accent = Color(hex: "#10B981")
    private let bgColor = Color(hex: "#090B10")
    private let cardBg = Color(hex: "#141824")

    private var todayString: String {
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyy-MM-dd"
        fmt.locale = Locale(identifier: "en_US_POSIX")
        return fmt.string(from: Date())
    }

    private var activeDay: CalendarDay? {
        calendarDays.first(where: { $0.date == selectedDate }) ?? calendarDays.first
    }

    private var releasedEntries: [CalendarEntry] {
        activeDay?.entries.filter { $0.released } ?? []
    }

    private var upcomingEntries: [CalendarEntry] {
        activeDay?.entries.filter { !$0.released } ?? []
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    // 1. Neueste Episoden (Top section like AniWorld)
                    newEpisodesSection

                    // 2. Anime-Kalender with Day Selector
                    calendarSection
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 28)
            }
            .background(bgColor.ignoresSafeArea())
            .refreshable {
                await loadData(forceRefresh: true)
            }
            .task {
                if calendarDays.isEmpty && newEpisodes.isEmpty {
                    await loadData(forceRefresh: false)
                }
            }
            .navigationBarHidden(true)
        }
        .preferredColorScheme(.dark)
    }

    // MARK: - Section 1: Neueste Episoden

    private var newEpisodesSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Neueste Episoden")
                    .font(.title3.bold())
                    .foregroundColor(.white)
                Spacer()
                if !newEpisodes.isEmpty {
                    Text("\(newEpisodes.count) Uploads")
                        .font(.caption)
                        .foregroundColor(.gray)
                }
            }

            if isLoading && newEpisodes.isEmpty {
                HStack {
                    Spacer()
                    ProgressView().tint(accent)
                    Spacer()
                }
                .padding(.vertical, 24)
            } else if newEpisodes.isEmpty {
                Text("Keine neuen Episoden geladen.")
                    .font(.subheadline)
                    .foregroundColor(.gray)
                    .padding(.vertical, 12)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 12) {
                        ForEach(newEpisodes.prefix(25)) { ep in
                            NavigationLink(
                                destination: DetailView(
                                    anime: Anime(
                                        title: ep.title,
                                        posterURL: ep.posterURL,
                                        hasGermanDub: ep.isGermanDub,
                                        url: ep.seriesPath
                                    )
                                )
                            ) {
                                newEpisodeCard(ep)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    private func newEpisodeCard(_ ep: NewEpisodeItem) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .topLeading) {
                PosterImageView(url: ep.posterURL, width: 128, height: 174)

                // Top-left Episode Badge
                Text(String(format: "S%02d E%02d", ep.season, ep.episode))
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(Color.black.opacity(0.78))
                    .cornerRadius(6)
                    .padding(6)
            }
            .overlay(alignment: .bottomTrailing) {
                Text(ep.languageLabel)
                    .font(.system(size: 9, weight: .bold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(ep.isGermanDub ? accent : Color.blue.opacity(0.85))
                    .cornerRadius(5)
                    .padding(6)
            }

            Text(ep.title)
                .font(.caption.bold())
                .foregroundColor(.white)
                .lineLimit(2)
                .frame(width: 128, alignment: .leading)

            if !ep.timestamp.isEmpty {
                Text(shortTime(from: ep.timestamp))
                    .font(.system(size: 10))
                    .foregroundColor(.gray)
                    .lineLimit(1)
            }
        }
        .frame(width: 128)
    }

    // MARK: - Section 2: Anime-Kalender

    private var calendarSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Anime-Kalender")
                    .font(.title3.bold())
                    .foregroundColor(.white)
                Spacer()
                if let active = activeDay {
                    Text("\(active.entries.count) Einträge")
                        .font(.caption)
                        .foregroundColor(.gray)
                }
            }

            if isLoading && calendarDays.isEmpty {
                HStack {
                    Spacer()
                    ProgressView("Lade Kalender...")
                        .tint(accent)
                        .foregroundColor(.gray)
                    Spacer()
                }
                .padding(.vertical, 36)
            } else if calendarDays.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "calendar.badge.exclamationmark")
                        .font(.system(size: 36))
                        .foregroundColor(.gray)
                    Text(errorMessage ?? "Kalender konnte nicht geladen werden.")
                        .font(.subheadline)
                        .foregroundColor(.gray)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 32)
            } else {
                // Horizontal Day Strip (scrollable & auto-centered on today)
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(calendarDays) { day in
                                let isSelected = day.date == selectedDate
                                let isToday = day.date == todayString
                                Button {
                                    withAnimation(.easeInOut(duration: 0.18)) {
                                        selectedDate = day.date
                                    }
                                } label: {
                                    VStack(spacing: 4) {
                                        Text(isToday ? "HEUTE" : weekdayShort(day.date))
                                            .font(.system(size: 10, weight: .bold))
                                            .foregroundColor(isSelected ? .black : (isToday ? accent : .gray))
                                        Text(dayMonthShort(day.date))
                                            .font(.system(size: 13, weight: .bold))
                                            .foregroundColor(isSelected ? .black : .white)
                                        Text("\(day.entries.count)")
                                            .font(.system(size: 10, weight: .semibold))
                                            .foregroundColor(isSelected ? .black.opacity(0.75) : .gray)
                                    }
                                    .frame(width: 64, height: 64)
                                    .background(isSelected ? accent : cardBg)
                                    .cornerRadius(12)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 12)
                                            .stroke(isToday && !isSelected ? accent : Color.white.opacity(0.08), lineWidth: 1)
                                    )
                                }
                                .id(day.date)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    .onAppear {
                        if !selectedDate.isEmpty {
                            proxy.scrollTo(selectedDate, anchor: .center)
                        }
                    }
                }

                // Entries for selected day
                if let active = activeDay, active.entries.isEmpty {
                    Text("Für diesen Tag gibt es keine Einträge.")
                        .font(.subheadline)
                        .foregroundColor(.gray)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, 24)
                } else {
                    if !releasedEntries.isEmpty {
                        calendarGroupHeader(title: "Verfügbar / Geuploadet", count: releasedEntries.count, color: accent)
                        LazyVStack(spacing: 10) {
                            ForEach(releasedEntries) { entry in
                                NavigationLink(
                                    destination: DetailView(
                                        anime: Anime(
                                            title: entry.title,
                                            posterURL: entry.posterURL,
                                            hasGermanDub: entry.isGermanDub,
                                            url: entry.seriesPath
                                        )
                                    )
                                ) {
                                    calendarEntryRow(entry)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    if !upcomingEntries.isEmpty {
                        calendarGroupHeader(title: "Bald verfügbar", count: upcomingEntries.count, color: Color.orange)
                            .padding(.top, releasedEntries.isEmpty ? 0 : 8)
                        LazyVStack(spacing: 10) {
                            ForEach(upcomingEntries) { entry in
                                NavigationLink(
                                    destination: DetailView(
                                        anime: Anime(
                                            title: entry.title,
                                            posterURL: entry.posterURL,
                                            hasGermanDub: entry.isGermanDub,
                                            url: entry.seriesPath
                                        )
                                    )
                                ) {
                                    calendarEntryRow(entry)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
        }
    }

    private func calendarGroupHeader(title: String, count: Int, color: Color) -> some View {
        HStack(spacing: 8) {
            Circle()
                .fill(color)
                .frame(width: 8, height: 8)
            Text(title.uppercased())
                .font(.caption.bold())
                .foregroundColor(color)
                .tracking(0.6)
            Spacer()
            Text("\(count)")
                .font(.caption2.bold())
                .foregroundColor(.gray)
        }
        .padding(.top, 4)
    }

    private func calendarEntryRow(_ entry: CalendarEntry) -> some View {
        HStack(spacing: 12) {
            PosterImageView(url: entry.posterURL, width: 54, height: 76)

            VStack(alignment: .leading, spacing: 5) {
                Text(entry.title)
                    .font(.subheadline.bold())
                    .foregroundColor(.white)
                    .lineLimit(2)

                HStack(spacing: 8) {
                    Text(String(format: "Staffel %d • Folge %d", entry.season, entry.episode))
                        .font(.caption)
                        .foregroundColor(.gray)
                }

                HStack(spacing: 6) {
                    if !entry.time.isEmpty {
                        Label("\(entry.time) Uhr", systemImage: "clock")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundColor(.white.opacity(0.85))
                    }

                    Text(entry.shortLanguageTag)
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(entry.isGermanDub ? accent.opacity(0.9) : Color.blue.opacity(0.75))
                        .cornerRadius(4)

                    Text(entry.released ? "ONLINE" : "BALD")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundColor(entry.released ? accent : Color.orange)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background((entry.released ? accent : Color.orange).opacity(0.16))
                        .cornerRadius(4)
                }
            }

            Spacer(minLength: 4)

            Image(systemName: "chevron.right")
                .font(.caption.bold())
                .foregroundColor(.gray)
        }
        .padding(10)
        .background(cardBg)
        .cornerRadius(12)
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(Color.white.opacity(0.06), lineWidth: 1)
        )
    }

    // MARK: - Data & Date Helpers

    private func loadData(forceRefresh: Bool) async {
        await MainActor.run {
            isLoading = true
            errorMessage = nil
        }

        async let epsTask = try? AniworldEngine.shared.fetchNewEpisodes(forceRefresh: forceRefresh)
        async let calTask = try? AniworldEngine.shared.fetchCalendar(forceRefresh: forceRefresh)

        let eps = await epsTask ?? []
        let cal = await calTask ?? []

        await MainActor.run {
            self.newEpisodes = eps
            self.calendarDays = cal
            if self.selectedDate.isEmpty || !cal.contains(where: { $0.date == self.selectedDate }) {
                if cal.contains(where: { $0.date == todayString }) {
                    self.selectedDate = todayString
                } else {
                    self.selectedDate = cal.first?.date ?? ""
                }
            }
            self.isLoading = false
        }
    }

    private func parseDate(_ str: String) -> Date? {
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyy-MM-dd"
        fmt.locale = Locale(identifier: "en_US_POSIX")
        return fmt.date(from: str)
    }

    private func weekdayShort(_ dateStr: String) -> String {
        guard let d = parseDate(dateStr) else { return "" }
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "de_DE")
        fmt.dateFormat = "EE"
        return fmt.string(from: d).replacingOccurrences(of: ".", with: "").uppercased()
    }

    private func dayMonthShort(_ dateStr: String) -> String {
        guard let d = parseDate(dateStr) else { return dateStr }
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "de_DE")
        fmt.dateFormat = "dd.MM."
        return fmt.string(from: d)
    }

    private func shortTime(from timestamp: String) -> String {
        // "27.12.2026 20:12" -> "27.12. • 20:12"
        let parts = timestamp.split(separator: " ")
        if parts.count == 2 {
            let dateParts = parts[0].split(separator: ".")
            if dateParts.count >= 2 {
                return "\(dateParts[0]).\(dateParts[1]). • \(parts[1]) Uhr"
            }
        }
        return timestamp
    }
}
