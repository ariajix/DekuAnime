import Foundation

// MARK: - Redirect Delegate
private final class RedirectCaptureDelegate: NSObject, URLSessionTaskDelegate {
    var redirectedURL: URL?

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        if let target = request.url {
            redirectedURL = target
        }
        completionHandler(request)
    }
}

// MARK: - Engine

public actor AniworldEngine {
    public static let shared = AniworldEngine()
    
    private let session: URLSession
    private let redirectSession: URLSession
    private let redirectDelegate = RedirectCaptureDelegate()
    private let userAgent = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36"
    private let aniworldBase = "https://aniworld.to"
    
    private var allAnimesCache: [MediaItem] = []
    private var cachedHomePageRows: [HomeRow] = []
    private var cachedNewEpisodes: [NewEpisodeItem] = []
    private var cachedCalendarDays: [CalendarDay] = []
    private var posterCache: [String: String] = [:]
    
    private init() {
        let config = URLSessionConfiguration.default
        config.httpAdditionalHeaders = [
            "User-Agent": userAgent,
            "Accept-Language": "de-DE,de;q=0.9,en-US;q=0.8,en;q=0.7",
            "Referer": "https://aniworld.to/"
        ]
        config.timeoutIntervalForRequest = 12
        config.timeoutIntervalForResource = 20
        self.session = URLSession(configuration: config)
        
        let redConfig = URLSessionConfiguration.default
        redConfig.httpAdditionalHeaders = [
            "User-Agent": userAgent,
            "Referer": "https://aniworld.to/"
        ]
        redConfig.timeoutIntervalForRequest = 10
        self.redirectSession = URLSession(configuration: redConfig, delegate: redirectDelegate, delegateQueue: nil)
    }
    
    // MARK: - URL Normalization Helpers

    private nonisolated func normalizeSeriesPath(_ path: String) -> String {
        var clean = path.trimmingCharacters(in: .whitespacesAndNewlines)
        if let range = clean.range(of: "aniworld.to", options: .caseInsensitive) {
            clean = String(clean[range.upperBound...])
        }
        clean = clean.replacingOccurrences(of: "/anime/stream/", with: "/anime/")
        if !clean.hasPrefix("/") {
            clean = "/\(clean)"
        }
        if !clean.hasPrefix("/anime/") {
            let trimmed = clean.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            if !trimmed.isEmpty {
                clean = "/anime/\(trimmed)"
            }
        }
        let parts = clean.split(separator: "/").map(String.init)
        if parts.count >= 2 && parts[0] == "anime" {
            return "/anime/\(parts[1])"
        }
        return clean
    }

    private nonisolated func normalizeEpisodePath(_ path: String) -> String {
        var clean = path.trimmingCharacters(in: .whitespacesAndNewlines)
        if let range = clean.range(of: "aniworld.to", options: .caseInsensitive) {
            clean = String(clean[range.upperBound...])
        }
        clean = clean.replacingOccurrences(of: "/anime/stream/", with: "/anime/")
        if !clean.hasPrefix("/") {
            clean = "/\(clean)"
        }
        return clean
    }

    private nonisolated func extractSlug(from path: String) -> String {
        let normalized = normalizeSeriesPath(path)
        return normalized
            .replacingOccurrences(of: "/anime/", with: "")
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            .lowercased()
    }

    private func fetchHTML(urlString: String, referer: String? = nil) async -> String? {
        guard let url = URL(string: urlString) else { return nil }
        var req = URLRequest(url: url)
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        if let referer = referer {
            req.setValue(referer, forHTTPHeaderField: "Referer")
        }
        guard let (data, _) = try? await session.data(for: req),
              let html = String(data: data, encoding: .utf8) else {
            return nil
        }
        return html
    }

    // MARK: - Public API
    
    /// Fetches the live sections from redesigned AniWorld homepage ("Angesagt", "Beliebte Anime", "Neu auf AniWorld")
    public func fetchHomePage() async throws -> [HomeRow] {
        if !cachedHomePageRows.isEmpty {
            return cachedHomePageRows
        }
        
        async let homeHtmlTask = fetchHTML(urlString: aniworldBase)
        async let popularHtmlTask = fetchHTML(urlString: "\(aniworldBase)/beliebte-animes")
        
        let homeHtml = await homeHtmlTask
        let popularHtml = await popularHtmlTask
        
        var rows: [HomeRow] = []
        
        if let html = homeHtml {
            // 1. Angesagt (Trending Top 10)
            let trendingItems = extractSectionItems(
                from: html,
                startMarker: "id=\"v2-rank-now\"",
                endMarkers: ["id=\"v2-rank-today\"", "id=\"v2-calendar-title\"", "</section>"]
            )
            
            // 2. Neu auf AniWorld
            let newItems = extractSectionItems(
                from: html,
                startMarker: "id=\"v2-new-title\"",
                endMarkers: ["id=\"v2-community-title\"", "id=\"v2-discovery-title\"", "</section>"]
            )
            
            // 3. Popular fallback from homepage "Die Beliebtesten"
            let homePopularItems = extractSectionItems(
                from: html,
                startMarker: "Die Beliebtesten</h3>",
                endMarkers: ["</ol>", "Trend-Anime</h3>"]
            )
            
            // Legacy fallback if AniWorld ever reverts to old h2 sections
            let legacyPop = trendingItems.isEmpty ? extractCoverItems(from: html, heading: "Derzeit beliebt") : []
            let legacyNew = newItems.isEmpty ? extractCoverItems(from: html, heading: "Neue Animes") : []
            
            let finalTrending = !trendingItems.isEmpty ? trendingItems : legacyPop
            if !finalTrending.isEmpty {
                rows.append(HomeRow(title: "🔥 Angesagt", items: finalTrending))
            }
            
            var popularItems: [MediaItem] = []
            if let popHtml = popularHtml {
                popularItems = Array(parseCoverItems(from: popHtml).prefix(40))
            }
            if popularItems.isEmpty {
                popularItems = !homePopularItems.isEmpty ? homePopularItems : finalTrending
            }
            if !popularItems.isEmpty {
                rows.append(HomeRow(title: "🔥 Beliebte Anime", items: popularItems))
            }
            
            let finalNew = !newItems.isEmpty ? newItems : legacyNew
            if !finalNew.isEmpty {
                rows.append(HomeRow(title: "✨ Neu auf AniWorld", items: finalNew))
            }
        } else if let popHtml = popularHtml {
            let popularItems = Array(parseCoverItems(from: popHtml).prefix(40))
            if !popularItems.isEmpty {
                rows.append(HomeRow(title: "🔥 Beliebte Anime", items: popularItems))
            }
        }
        
        if !rows.isEmpty {
            cachedHomePageRows = rows
            return rows
        }
        
        let items = Anime.curatedList.map { anime in
            MediaItem(
                title: anime.title,
                url: normalizeSeriesPath(anime.url),
                posterUrl: anime.posterURL?.absoluteString ?? "",
                description: anime.synopsis,
                genres: anime.genres.joined(separator: ", "),
                site: "aniworld",
                tags: anime.genres,
                rank: anime.rank
            )
        }
        let fallbackRows = [
            HomeRow(title: "🔥 Beliebte Anime", items: items),
            HomeRow(title: "✨ Neu hinzugefügt", items: Array(items.suffix(15))),
            HomeRow(title: "★ Top Charts", items: Array(items.prefix(15)))
        ]
        cachedHomePageRows = fallbackRows
        return fallbackRows
    }
    
    /// Fetches latest uploaded episodes from AniWorld (/neue-episoden)
    public func fetchNewEpisodes(forceRefresh: Bool = false) async throws -> [NewEpisodeItem] {
        if !forceRefresh && !cachedNewEpisodes.isEmpty {
            return cachedNewEpisodes
        }
        guard let html = await fetchHTML(urlString: "\(aniworldBase)/neue-episoden") else {
            return cachedNewEpisodes
        }

        var items: [NewEpisodeItem] = []
        var seen = Set<String>()
        let trPattern = #"<tr\b[^>]*>([\s\S]*?)</tr>"#
        if let trRegex = try? NSRegularExpression(pattern: trPattern, options: .caseInsensitive) {
            let nsHtml = html as NSString
            let matches = trRegex.matches(in: html, range: NSRange(location: 0, length: nsHtml.length))
            for m in matches where m.numberOfRanges > 1 {
                let row = nsHtml.substring(with: m.range(at: 1))
                guard let epHref = row.extractFirstGroup(pattern: #"href="(/anime/(?:stream/)?[^"]+/staffel-\d+/episode-\d+)""#) else {
                    continue
                }
                let epPath = normalizeEpisodePath(epHref)
                let seriesPath = normalizeSeriesPath(epHref)
                let rawTitle = row.extractFirstGroup(pattern: #"href="/anime/[^"]+"[^>]*>([\s\S]*?)</a>"#) ?? ""
                let title = unescapeHTML(rawTitle).trimmingCharacters(in: .whitespacesAndNewlines)
                if title.isEmpty { continue }

                let seasonNum = Int(epPath.extractFirstGroup(pattern: #"staffel-(\d+)"#) ?? "1") ?? 1
                let epNum = Int(epPath.extractFirstGroup(pattern: #"episode-(\d+)"#) ?? "1") ?? 1
                let timestamp = row.extractFirstGroup(pattern: #"(\d{2}\.\d{2}\.\d{4}\s+\d{2}:\d{2})"#) ?? ""
                let weekday = row.extractFirstGroup(pattern: #"(Montag|Dienstag|Mittwoch|Donnerstag|Freitag|Samstag|Sonntag)"#) ?? ""

                let lower = row.lowercased()
                let isGerDub = lower.contains("lang-chip--dub") || lower.contains("synchron") || lower.contains("ger dub") || (lower.contains("icon-flag-german") && !lower.contains("lang-chip--sub") && !lower.contains("icon-flag-japanese"))
                let isEngSub = !isGerDub && (lower.contains("icon-flag-english") || lower.contains("eng sub"))
                let langLabel = isGerDub ? "GER DUB" : (isEngSub ? "ENG SUB" : "GER SUB")

                let dedupKey = "\(epPath)-\(langLabel)"
                if !seen.insert(dedupKey).inserted { continue }

                var poster: URL? = nil
                if let cached = posterCache[seriesPath], let u = URL(string: cached) {
                    poster = u
                }
                items.append(
                    NewEpisodeItem(
                        title: title,
                        seriesPath: seriesPath,
                        episodePath: epPath,
                        season: seasonNum,
                        episode: epNum,
                        timestamp: timestamp,
                        weekday: weekday,
                        languageLabel: langLabel,
                        isGermanDub: isGerDub,
                        posterURL: poster
                    )
                )
                if items.count >= 40 { break }
            }
        }

        if !items.isEmpty {
            // Resolve missing covers concurrently for the first 15 latest episodes
            var enriched = items
            await withTaskGroup(of: (Int, String).self) { group in
                for (idx, ep) in items.prefix(15).enumerated() where ep.posterURL == nil {
                    group.addTask {
                        let cover = await self.fetchCoverOnly(for: ep.seriesPath)
                        return (idx, cover)
                    }
                }
                for await (idx, cover) in group where !cover.isEmpty {
                    let old = enriched[idx]
                    enriched[idx] = NewEpisodeItem(
                        title: old.title,
                        seriesPath: old.seriesPath,
                        episodePath: old.episodePath,
                        season: old.season,
                        episode: old.episode,
                        timestamp: old.timestamp,
                        weekday: old.weekday,
                        languageLabel: old.languageLabel,
                        isGermanDub: old.isGermanDub,
                        posterURL: URL(string: cover)
                    )
                }
            }
            cachedNewEpisodes = enriched
            return enriched
        }
        return cachedNewEpisodes
    }

    /// Fetches the live AniWorld schedule calendar (/api/calendar) grouped by date (YYYY-MM-DD)
    public func fetchCalendar(forceRefresh: Bool = false) async throws -> [CalendarDay] {
        if !forceRefresh && !cachedCalendarDays.isEmpty {
            return cachedCalendarDays
        }
        guard let url = URL(string: "\(aniworldBase)/api/calendar") else { throw URLError(.badURL) }
        var req = URLRequest(url: url)
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue(aniworldBase, forHTTPHeaderField: "Referer")

        let (data, response) = try await session.data(for: req)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            return cachedCalendarDays
        }

        guard let rawDict = try? JSONSerialization.jsonObject(with: data) as? [String: [[String: Any]]] else {
            return cachedCalendarDays
        }

        var days: [CalendarDay] = []
        for dateKey in rawDict.keys.sorted() {
            let rawList = rawDict[dateKey] ?? []
            var entries: [CalendarEntry] = []
            for item in rawList {
                let title = (item["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if title.isEmpty { continue }
                let time = (item["time"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let rawUrl = (item["url"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let seriesPath = normalizeSeriesPath(rawUrl)
                let season = item["season"] as? Int ?? 1
                let episode = item["episode"] as? Int ?? 1
                let released = item["released"] as? Bool ?? false
                let langLabel = item["language"] as? String ?? ""
                let langId = item["language_id"] as? Int ?? 3

                var posterURL: URL? = nil
                if let rawCover = item["cover_url"] as? String, !rawCover.isEmpty {
                    let full = rawCover.hasPrefix("http") ? rawCover : "\(aniworldBase)\(rawCover)"
                    let finalCover = full.contains("?") ? full : "\(full)?format=jpg"
                    posterURL = URL(string: finalCover)
                    posterCache[seriesPath] = finalCover
                } else if let cached = posterCache[seriesPath] {
                    posterURL = URL(string: cached)
                }

                entries.append(
                    CalendarEntry(
                        date: dateKey,
                        time: time,
                        title: unescapeHTML(title),
                        seriesPath: seriesPath,
                        season: season,
                        episode: episode,
                        released: released,
                        languageLabel: langLabel,
                        languageId: langId,
                        posterURL: posterURL
                    )
                )
            }
            entries.sort { a, b in
                if a.released != b.released { return a.released && !b.released }
                return a.time < b.time
            }
            days.append(CalendarDay(date: dateKey, entries: entries))
        }

        if !days.isEmpty {
            cachedCalendarDays = days
        }
        return cachedCalendarDays
    }

    /// Fetches all 2,500+ anime titles available on AniWorld (/animes)
    public func fetchAllAnimes() async throws -> [MediaItem] {
        if !allAnimesCache.isEmpty {
            return allAnimesCache
        }
        
        if let html = await fetchHTML(urlString: "\(aniworldBase)/animes") {
            let pattern = #"href="(/anime/(?:stream/)?[a-zA-Z0-9\-]+)"[^>]*>([^<]+)</a>"#
            if let regex = try? NSRegularExpression(pattern: pattern) {
                let nsHtml = html as NSString
                let matches = regex.matches(in: html, range: NSRange(location: 0, length: nsHtml.length))
                
                var seen = Set<String>()
                var items: [MediaItem] = []
                for match in matches where match.numberOfRanges > 2 {
                    let rawLink = nsHtml.substring(with: match.range(at: 1))
                    let link = normalizeSeriesPath(rawLink)
                    let rawTitle = nsHtml.substring(with: match.range(at: 2))
                    let title = unescapeHTML(rawTitle).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !title.isEmpty && seen.insert(link).inserted {
                        let slug = extractSlug(from: link)
                        let hasDub = AniworldDubCatalog.hasGermanDub(slug: slug)
                        items.append(
                            MediaItem(
                                title: title,
                                url: link,
                                posterUrl: posterCache[link] ?? "",
                                site: "aniworld",
                                tags: hasDub ? ["Ger Dub", "Ger Sub"] : ["Ger Sub"]
                            )
                        )
                    }
                }
                if !items.isEmpty {
                    allAnimesCache = items
                    return items
                }
            }
        }
        
        return Anime.curatedList.map { anime in
            MediaItem(
                title: anime.title,
                url: normalizeSeriesPath(anime.url),
                posterUrl: anime.posterURL?.absoluteString ?? "",
                site: "aniworld"
            )
        }
    }
    
    /// Search AniWorld using live /suche?term= page with full catalog fallback
    public func search(keyword: String) async throws -> [MediaItem] {
        let kw = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !kw.isEmpty else { return [] }
        
        var rawResults: [MediaItem] = []
        
        // 1. Live AniWorld v2 search page (/suche?term=...)
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=?")
        let encoded = kw.addingPercentEncoding(withAllowedCharacters: allowed) ?? kw
        if let html = await fetchHTML(urlString: "\(aniworldBase)/suche?term=\(encoded)") {
            let parsed = parseCoverItems(from: html)
            if !parsed.isEmpty {
                rawResults = parsed
            }
        }
        
        // 2. Client-side search fallback across all AniWorld animes if /suche returned empty
        if rawResults.isEmpty {
            let catalog = try await fetchAllAnimes()
            let filtered = catalog.filter {
                $0.title.localizedCaseInsensitiveContains(kw) ||
                $0.description.localizedCaseInsensitiveContains(kw)
            }
            rawResults = Array(filtered.prefix(25))
        }
        
        let topResults = Array(rawResults.prefix(20))
        var finalResults = topResults
        
        // Resolve actual cover URLs concurrently for any search result that lacks one
        await withTaskGroup(of: (Int, String).self) { group in
            for (idx, itm) in topResults.enumerated() {
                if itm.posterUrl.isEmpty || itm.posterUrl.contains("placeholder") || itm.posterUrl.contains("/public/img/cover/") {
                    group.addTask {
                        let cover = await self.fetchCoverOnly(for: itm.url)
                        return (idx, cover)
                    }
                }
            }
            for await (idx, cover) in group {
                if !cover.isEmpty {
                    finalResults[idx].posterUrl = cover
                }
            }
        }
        
        return finalResults
    }
    
    /// Quick cover resolution for search & watchlist
    public func fetchCoverOnly(for seriesPath: String) async -> String {
        let clean = normalizeSeriesPath(seriesPath)
        if let cached = posterCache[clean], !cached.isEmpty {
            return cached
        }
        if let html = await fetchHTML(urlString: "\(aniworldBase)\(clean)") {
            if let cover = extractSeriesCoverURL(from: html) {
                posterCache[clean] = cover
                return cover
            }
        }
        return ""
    }
    
    /// Fetch anime by genre (uses ?page=N pagination on redesigned AniWorld)
    public func fetchGenre(slug: String, page: Int) async throws -> ([MediaItem], Bool) {
        var cleanSlug = slug.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if cleanSlug == "komoedie" {
            cleanSlug = "komodie"
        }
        let targetUrl = page > 1 ? "\(aniworldBase)/genre/\(cleanSlug)?page=\(page)" : "\(aniworldBase)/genre/\(cleanSlug)"
        
        if let html = await fetchHTML(urlString: targetUrl) {
            let items = parseCoverItems(from: html, currentGenreSlug: cleanSlug)
            if !items.isEmpty {
                let hasMore = html.contains("?page=\(page + 1)") ||
                    html.contains("&amp;page=\(page + 1)") ||
                    html.contains("/genre/\(cleanSlug)/\(page + 1)")
                return (items, hasMore)
            }
        }
        
        // Fallback filter
        let filtered = Anime.curatedList.filter { anime in
            if cleanSlug == "ger" || cleanSlug == "gerdub" {
                return anime.hasGermanDub
            }
            return anime.genres.contains { $0.localizedCaseInsensitiveContains(cleanSlug) }
        }
        let list = (filtered.isEmpty ? Anime.curatedList : filtered).map { anime in
            MediaItem(
                title: anime.title,
                url: normalizeSeriesPath(anime.url),
                posterUrl: anime.posterURL?.absoluteString ?? "",
                description: anime.synopsis,
                genres: anime.genres.joined(separator: ", "),
                site: "aniworld",
                tags: anime.genres
            )
        }
        return (list, false)
    }
    
    /// Fetches complete series details including cover, genres, seasons and episodes from AniWorld
    public func fetchSeries(seriesPath: String) async throws -> Anime {
        var cleanPath = normalizeSeriesPath(seriesPath)
        guard let initialUrl = URL(string: "\(aniworldBase)\(cleanPath)") else { throw URLError(.badURL) }
        
        var req = URLRequest(url: initialUrl)
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        
        let (initialData, response) = try await session.data(for: req)
        var data = initialData
        let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 200
        
        // Auto-recover from 404/renamed AniWorld slugs (e.g. hunter-x-hunter-2011 -> hunter-x-hunter)
        if statusCode != 200 {
            if let recovered = await recoverSeriesPath(from: cleanPath) {
                cleanPath = recovered.path
                data = recovered.data
            } else {
                throw URLError(.fileDoesNotExist)
            }
        }
        
        guard let html = String(data: data, encoding: .utf8) else { throw URLError(.cannotDecodeContentData) }
        
        // 1. Cover (portrait channel image, never backdrop)
        var coverURL: URL? = nil
        if let fullCover = extractSeriesCoverURL(from: html) {
            coverURL = URL(string: fullCover)
            posterCache[cleanPath] = fullCover
        }
        
        // 2. Title
        var rawTitle = html.extractFirstGroup(pattern: #"<h1[^>]*class="[^"]*series-hero__title[^"]*"[^>]*>([\s\S]*?)</h1>"#)
        if rawTitle == nil || rawTitle!.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            rawTitle = html.extractFirstGroup(pattern: #"<h1[^>]*>([\s\S]*?)</h1>"#)
        }
        if rawTitle == nil || rawTitle!.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            rawTitle = html.extractFirstGroup(pattern: #"<div class="series-title">[\s\S]*?<span>([^<]+)</span>"#)
        }
        let title = unescapeHTML(rawTitle ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let finalTitle = title.isEmpty ? extractSlug(from: cleanPath).replacingOccurrences(of: "-", with: " ").capitalized : title
        
        // 3. Synopsis / Description
        var synopsis = ""
        if let descBody = html.extractFirstGroup(pattern: #"<span\s+data-desc-body[^>]*>([\s\S]*?)</span>"#),
           !descBody.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            synopsis = unescapeHTML(descBody).trimmingCharacters(in: .whitespacesAndNewlines)
        } else if let sDesc = html.extractFirstGroup(pattern: #"<p[^>]*class="[^"]*series-desc[^"]*"[^>]*>([\s\S]*?)</p>"#),
                  !sDesc.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            synopsis = unescapeHTML(sDesc).trimmingCharacters(in: .whitespacesAndNewlines)
        } else if let fullDesc = html.extractFirstGroup(pattern: #"data-full-description="([^"]+)""#), !fullDesc.isEmpty {
            synopsis = unescapeHTML(fullDesc).trimmingCharacters(in: .whitespacesAndNewlines)
        } else if let pDesc = html.extractFirstGroup(pattern: #"<p\s+class="seri_des"[^>]*>([\s\S]*?)</p>"#), !pDesc.isEmpty {
            synopsis = unescapeHTML(pDesc).trimmingCharacters(in: .whitespacesAndNewlines)
        } else if let metaDesc = html.extractFirstGroup(pattern: #"<meta\s+name="description"\s+content="([^"]+)""#), !metaDesc.isEmpty {
            synopsis = unescapeHTML(metaDesc).trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            synopsis = "Anime auf AniWorld streamen."
        }
        
        // 4. Genres
        var parsedGenres: [String] = []
        var seenGenres = Set<String>()
        if let genreRegex = try? NSRegularExpression(pattern: #"<a[^>]*href="/genre/([^"]+)"[^>]*>([^<]+)</a>"#, options: .caseInsensitive) {
            let nsHtml = html as NSString
            let gMatches = genreRegex.matches(in: html, range: NSRange(location: 0, length: nsHtml.length))
            for gm in gMatches where gm.numberOfRanges > 2 {
                let gSlug = nsHtml.substring(with: gm.range(at: 1)).lowercased()
                if gSlug == "ger" || gSlug == "gersub" || gSlug == "engsub" { continue }
                let gName = unescapeHTML(nsHtml.substring(with: gm.range(at: 2))).trimmingCharacters(in: .whitespacesAndNewlines)
                if !gName.isEmpty && seenGenres.insert(gName.lowercased()).inserted {
                    parsedGenres.append(gName)
                }
            }
        }
        
        // 5. Seasons (staffel-0 = Filme, staffel-1..N = Staffeln)
        let seasonPattern = #"href="(/anime/(?:stream/)?[^/"]+/staffel-(\d+))""#
        var seasonNums = Set<Int>()
        if let seasonRegex = try? NSRegularExpression(pattern: seasonPattern, options: .caseInsensitive) {
            let nsHtml = html as NSString
            let seasonMatches = seasonRegex.matches(in: html, range: NSRange(location: 0, length: nsHtml.length))
            for m in seasonMatches where m.numberOfRanges > 2 {
                if let num = Int(nsHtml.substring(with: m.range(at: 2))) {
                    seasonNums.insert(num)
                }
            }
        }
        if html.contains("/filme") || html.contains("/staffel-0") {
            seasonNums.insert(0)
        }
        if seasonNums.isEmpty { seasonNums.insert(1) }
        // Regular seasons (1, 2, 3...) first so default selection matches Staffel 1; Filme (0) at the end
        let sortedSeasonNums = seasonNums.sorted { a, b in
            if a == 0 { return false }
            if b == 0 { return true }
            return a < b
        }
        
        // 6. Episodes on current season page (Staffel 1)
        let firstSeasonNum = sortedSeasonNums.first ?? 1
        let defaultSeasonPath = firstSeasonNum == 0 ? "\(cleanPath)/staffel-0" : "\(cleanPath)/staffel-\(firstSeasonNum)"
        var currentSeasonEpisodes = parseEpisodes(from: html, defaultPath: defaultSeasonPath)
        if currentSeasonEpisodes.isEmpty {
            if let fetched = try? await fetchSeasonEpisodes(seriesPath: cleanPath, seasonNumber: firstSeasonNum), !fetched.isEmpty {
                currentSeasonEpisodes = fetched
            }
        }
        
        var builtSeasons: [Season] = []
        for sNum in sortedSeasonNums {
            if sNum == firstSeasonNum && !currentSeasonEpisodes.isEmpty {
                builtSeasons.append(Season(number: sNum, episodes: currentSeasonEpisodes))
            } else {
                builtSeasons.append(Season(number: sNum, episodes: []))
            }
        }
        
        let animeSlug = extractSlug(from: cleanPath)
        let hasDub = AniworldDubCatalog.hasGermanDub(slug: animeSlug) || currentSeasonEpisodes.contains { $0.hasGermanDub }
        
        return Anime(
            title: finalTitle,
            posterURL: coverURL,
            synopsis: synopsis,
            genres: parsedGenres.isEmpty ? ["Anime"] : parsedGenres,
            seasons: builtSeasons,
            hasGermanDub: hasDub,
            url: cleanPath
        )
    }

    private func recoverSeriesPath(from brokenPath: String) async -> (path: String, data: Data)? {
        let slug = extractSlug(from: brokenPath)
        var candidatePaths: [String] = []
        
        // 1. Strip trailing year like -2011, -2023
        let stripped = slug.replacingOccurrences(of: #"-\d{4}$"#, with: "", options: .regularExpression)
        if stripped != slug && !stripped.isEmpty {
            candidatePaths.append("/anime/\(stripped)")
        }
        // 2. Try appending or stripping -anime
        if !slug.hasSuffix("-anime") {
            candidatePaths.append("/anime/\(slug)-anime")
        } else {
            candidatePaths.append("/anime/\(slug.replacingOccurrences(of: "-anime", with: ""))")
        }
        
        for cand in candidatePaths {
            if let u = URL(string: "\(aniworldBase)\(cand)") {
                var r = URLRequest(url: u)
                r.setValue(userAgent, forHTTPHeaderField: "User-Agent")
                if let (d, resp) = try? await session.data(for: r),
                   (resp as? HTTPURLResponse)?.statusCode == 200 {
                    return (cand, d)
                }
            }
        }
        
        // 3. Fallback: search AniWorld by slug words
        let query = slug.replacingOccurrences(of: "-", with: " ")
        if let results = try? await search(keyword: query), let first = results.first {
            let foundPath = normalizeSeriesPath(first.url)
            if let u = URL(string: "\(aniworldBase)\(foundPath)") {
                var r = URLRequest(url: u)
                r.setValue(userAgent, forHTTPHeaderField: "User-Agent")
                if let (d, resp) = try? await session.data(for: r),
                   (resp as? HTTPURLResponse)?.statusCode == 200 {
                    return (foundPath, d)
                }
            }
        }
        return nil
    }
    
    /// Dynamically loads episodes for a specific season (seasonNumber == 0 loads Filme via /staffel-0)
    public func fetchSeasonEpisodes(seriesPath: String, seasonNumber: Int) async throws -> [Episode] {
        let clean = normalizeSeriesPath(seriesPath)
        let primaryPath = seasonNumber == 0 ? "\(clean)/staffel-0" : "\(clean)/staffel-\(seasonNumber)"
        if let html = await fetchHTML(urlString: "\(aniworldBase)\(primaryPath)") {
            let eps = parseEpisodes(from: html, defaultPath: primaryPath)
            if !eps.isEmpty {
                return eps
            }
        }
        // Fallback for legacy /filme URL if needed
        if seasonNumber == 0 {
            let legacyPath = "\(clean)/filme"
            if let html = await fetchHTML(urlString: "\(aniworldBase)\(legacyPath)") {
                return parseEpisodes(from: html, defaultPath: legacyPath)
            }
        }
        return []
    }
    
    /// Parses real episode rows, titles, and language flags from redesigned AniWorld HTML (with legacy fallback)
    public func parseEpisodes(from html: String, defaultPath: String) -> [Episode] {
        var episodes: [Episode] = []
        var seenNums = Set<Int>()
        
        // 1. Redesigned AniWorld v2 episode table rows (<tr class="episode-row ..." onclick="window.location='...'">)
        let rowPattern = #"<tr\b([^>]*class="[^"]*episode-row[^"]*"[^>]*)>([\s\S]*?)</tr>"#
        if let rowRegex = try? NSRegularExpression(pattern: rowPattern, options: .caseInsensitive) {
            let nsHtml = html as NSString
            let matches = rowRegex.matches(in: html, range: NSRange(location: 0, length: nsHtml.length))
            var fallbackIndex = 1
            for m in matches where m.numberOfRanges > 2 {
                let trAttrs = nsHtml.substring(with: m.range(at: 1))
                let trBody = nsHtml.substring(with: m.range(at: 2))
                
                var epPath = trAttrs.extractFirstGroup(pattern: #"window\.location\s*=\s*['"]([^'"]+)['"]"#)
                    ?? trBody.extractFirstGroup(pattern: #"href="(/anime/[^"]+)""#)
                    ?? ""
                
                var epNum = 0
                if let cellNum = trBody.extractFirstGroup(pattern: #"episode-number-cell[^>]*>\s*(\d+)\s*<"#), let n = Int(cellNum) {
                    epNum = n
                } else if let pathNum = epPath.extractFirstGroup(pattern: #"episode-(\d+)"#), let n = Int(pathNum) {
                    epNum = n
                } else if let filmNum = epPath.extractFirstGroup(pattern: #"film-(\d+)"#), let n = Int(filmNum) {
                    epNum = n
                } else {
                    epNum = fallbackIndex
                }
                fallbackIndex += 1
                
                if epNum > 0 && !seenNums.insert(epNum).inserted {
                    continue
                }
                
                if epPath.isEmpty {
                    epPath = "\(defaultPath)/episode-\(epNum)"
                } else {
                    epPath = normalizeEpisodePath(epPath)
                }
                
                let gerTitle = trBody.extractFirstGroup(pattern: #"episode-title-ger[^>]*>([\s\S]*?)</strong>"#)
                let engTitle = trBody.extractFirstGroup(pattern: #"episode-title-eng[^>]*>([\s\S]*?)</span>"#)
                let strongTitle = gerTitle ?? trBody.extractFirstGroup(pattern: #"<strong[^>]*>([\s\S]*?)</strong>"#)
                let spanTitle = engTitle ?? trBody.extractFirstGroup(pattern: #"<span[^>]*>([\s\S]*?)</span>"#)
                
                var cleanTitle = ""
                if let s = strongTitle {
                    let trimmed = unescapeHTML(s).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty { cleanTitle = trimmed }
                }
                if cleanTitle.isEmpty, let sp = spanTitle {
                    let trimmed = unescapeHTML(sp).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty { cleanTitle = trimmed }
                }
                if cleanTitle.isEmpty {
                    cleanTitle = "Folge \(epNum)"
                }
                
                var langs: [String] = []
                let chipPattern = ##"class="lang-chip\s+(lang-chip--(?:dub|sub))"[\s\S]*?href="#(icon-flag-[a-z]+)""##
                if let chipRegex = try? NSRegularExpression(pattern: chipPattern, options: .caseInsensitive) {
                    let nsBody = trBody as NSString
                    let chipMatches = chipRegex.matches(in: trBody, range: NSRange(location: 0, length: nsBody.length))
                    for cm in chipMatches where cm.numberOfRanges > 2 {
                        let kind = nsBody.substring(with: cm.range(at: 1)).lowercased()
                        let flag = nsBody.substring(with: cm.range(at: 2)).lowercased()
                        var label = ""
                        if flag.contains("german") && kind.contains("dub") {
                            label = "Ger Dub"
                        } else if flag.contains("german") && kind.contains("sub") {
                            label = "Ger Sub"
                        } else if flag.contains("english") && kind.contains("dub") {
                            label = "Eng Dub"
                        } else if flag.contains("english") && kind.contains("sub") {
                            label = "Eng Sub"
                        }
                        if !label.isEmpty && !langs.contains(label) {
                            langs.append(label)
                        }
                    }
                }
                if langs.isEmpty {
                    langs.append("Ger Sub")
                }
                
                episodes.append(
                    Episode(
                        number: epNum,
                        title: cleanTitle,
                        hasGermanDub: langs.contains("Ger Dub"),
                        path: epPath,
                        availableLanguages: langs
                    )
                )
            }
        }
        
        // 2. Legacy fallback (itemprop="episode")
        if episodes.isEmpty {
            let marker = "itemprop=\"episode\""
            var pos = html.startIndex
            
            while let markerRange = html.range(of: marker, range: pos..<html.endIndex) {
                guard let trStart = html.range(of: "<tr", options: .backwards, range: html.startIndex..<markerRange.lowerBound),
                      let trEnd = html.range(of: "</tr>", range: markerRange.upperBound..<html.endIndex) else {
                    pos = markerRange.upperBound
                    continue
                }
                let trHtml = String(html[trStart.lowerBound..<trEnd.upperBound])
                pos = trEnd.upperBound
                
                var epNum = 0
                if let metaNum = trHtml.extractFirstGroup(pattern: #"itemprop="episodeNumber"\s+content="(\d+)""#), let n = Int(metaNum) {
                    epNum = n
                } else if let folgeStr = trHtml.extractFirstGroup(pattern: #"Folge\s*(\d+)"#), let n = Int(folgeStr) {
                    epNum = n
                } else if let epStr = trHtml.extractFirstGroup(pattern: #"episode-(\d+)"#), let n = Int(epStr) {
                    epNum = n
                }
                
                if epNum > 0 && !seenNums.insert(epNum).inserted {
                    continue
                }
                
                var epPath = trHtml.extractFirstGroup(pattern: #"href="(/anime/[^"]+)""#) ?? ""
                if epPath.isEmpty {
                    epPath = "\(defaultPath)/episode-\(epNum)"
                } else {
                    epPath = normalizeEpisodePath(epPath)
                }
                
                let strongTitle = trHtml.extractFirstGroup(pattern: #"<strong>([\s\S]*?)</strong>"#)
                let spanTitle = trHtml.extractFirstGroup(pattern: #"<span>([\s\S]*?)</span>"#)
                
                var cleanTitle = ""
                if let s = strongTitle, !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    cleanTitle = unescapeHTML(s).trimmingCharacters(in: .whitespacesAndNewlines)
                } else if let sp = spanTitle, !sp.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    cleanTitle = unescapeHTML(sp).trimmingCharacters(in: .whitespacesAndNewlines)
                }
                if cleanTitle.isEmpty {
                    cleanTitle = "Episode \(epNum)"
                }
                
                var langs: [String] = []
                let lower = trHtml.lowercased()
                let hasGerDubFlag = lower.contains("/german.svg") || lower.contains("\"german.svg\"") || (lower.contains("german.svg") && !lower.contains("japanese-german.svg"))
                if hasGerDubFlag { langs.append("Ger Dub") }
                if lower.contains("japanese-german.svg") { langs.append("Ger Sub") }
                if lower.contains("japanese-english.svg") { langs.append("Eng Sub") }
                if lower.contains("english.svg") { langs.append("Eng Dub") }
                if langs.isEmpty { langs.append("Ger Sub") }
                
                episodes.append(
                    Episode(
                        number: epNum,
                        title: cleanTitle,
                        hasGermanDub: langs.contains("Ger Dub"),
                        path: epPath,
                        availableLanguages: langs
                    )
                )
            }
        }
        
        if episodes.isEmpty {
            let epPattern = #"href="(/anime/(?:stream/)?[^/"]+/staffel-\d+/episode-(\d+))"[^>]*title="([^"]*)""#
            if let epRegex = try? NSRegularExpression(pattern: epPattern) {
                let nsHtml = html as NSString
                let epMatches = epRegex.matches(in: html, range: NSRange(location: 0, length: nsHtml.length))
                for m in epMatches where m.numberOfRanges > 2 {
                    let path = normalizeEpisodePath(nsHtml.substring(with: m.range(at: 1)))
                    if let n = Int(nsHtml.substring(with: m.range(at: 2))), seenNums.insert(n).inserted {
                        let t = m.numberOfRanges > 3 ? nsHtml.substring(with: m.range(at: 3)) : "Folge \(n)"
                        episodes.append(Episode(number: n, title: unescapeHTML(t), hasGermanDub: true, path: path, availableLanguages: ["Ger Dub", "Ger Sub"]))
                    }
                }
            }
        }
        
        return episodes.sorted { $0.number < $1.number }
    }
    
    /// Resolves direct, playable HLS (.m3u8) stream for an episode
    public static func resolveStream(for anime: Anime, episode: Episode) async throws -> URL {
        var path = episode.path.trimmingCharacters(in: .whitespacesAndNewlines)
        var cleanAnimeUrl = anime.url.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/anime/stream/", with: "/anime/")
        if !cleanAnimeUrl.hasPrefix("/") {
            cleanAnimeUrl = "/\(cleanAnimeUrl)"
        }
        if path.isEmpty {
            path = "\(cleanAnimeUrl)/staffel-1/episode-\(episode.number)"
        } else if !path.contains("/anime/") {
            let trimmed = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            path = "\(cleanAnimeUrl)/\(trimmed)"
        } else {
            path = path.replacingOccurrences(of: "/anime/stream/", with: "/anime/")
        }
        return try await AniworldEngine.shared.resolveStream(episodeUrl: path)
    }
    
    public func resolveStream(episodeUrl: String) async throws -> URL {
        let cleanPath = normalizeEpisodePath(episodeUrl)
        guard let url = URL(string: "\(aniworldBase)\(cleanPath)") else {
            return URL(string: "https://commondatastorage.googleapis.com/gtv-videos-bucket/sample/BigBuckBunny.mp4")!
        }
        
        do {
            var req = URLRequest(url: url)
            req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
            req.setValue(aniworldBase, forHTTPHeaderField: "Referer")
            
            let (data, _) = try await session.data(for: req)
            guard let html = String(data: data, encoding: .utf8) else {
                return URL(string: "https://commondatastorage.googleapis.com/gtv-videos-bucket/sample/BigBuckBunny.mp4")!
            }
            
            let nsHtml = html as NSString
            var candidates: [(lang: Int, hoster: String, rlink: String)] = []
            
            // 1. Redesigned AniWorld v2 hoster buttons (<button ... data-play-url="/r?t=..." data-provider-name="VOE" data-language-id="1">)
            if let btnRegex = try? NSRegularExpression(pattern: #"<button\b([^>]*data-play-url="[^"]+"[^>]*)>"#, options: .caseInsensitive) {
                let btnMatches = btnRegex.matches(in: html, range: NSRange(location: 0, length: nsHtml.length))
                for m in btnMatches where m.numberOfRanges > 1 {
                    let attrs = nsHtml.substring(with: m.range(at: 1))
                    guard let rawPlayUrl = attrs.extractFirstGroup(pattern: #"data-play-url="([^"]+)""#) else { continue }
                    let playUrl = rawPlayUrl.replacingOccurrences(of: "&amp;", with: "&")
                    let hoster = attrs.extractFirstGroup(pattern: #"data-provider-name="([^"]+)""#) ?? "Unknown"
                    
                    var lang = 0
                    if let langIdStr = attrs.extractFirstGroup(pattern: #"data-language-id="(\d+)""#), let lid = Int(langIdStr) {
                        lang = lid
                    }
                    if lang == 0 {
                        let trackKey = (attrs.extractFirstGroup(pattern: #"data-track-key="([^"]+)""#) ?? "").lowercased()
                        let langLabel = (attrs.extractFirstGroup(pattern: #"data-language-label="([^"]+)""#) ?? "").lowercased()
                        if trackKey == "de" || (langLabel.contains("deutsch") && langLabel.contains("synchron")) {
                            lang = 1
                        } else if trackKey == "ja+de" || (langLabel.contains("deutsch") && langLabel.contains("untertitel")) {
                            lang = 3
                        } else if trackKey == "ja+en" || langLabel.contains("englisch") {
                            lang = 2
                        } else {
                            lang = 1
                        }
                    }
                    
                    candidates.append((lang, hoster.trimmingCharacters(in: .whitespacesAndNewlines), playUrl))
                }
            }
            
            // 2. Legacy fallback (<li ... href="/redirect/...">)
            if candidates.isEmpty {
                let liRegex = try? NSRegularExpression(pattern: #"<li\b([^>]*)>([\s\S]*?)</li>"#, options: .caseInsensitive)
                let liMatches = liRegex?.matches(in: html, range: NSRange(location: 0, length: nsHtml.length)) ?? []
                for m in liMatches {
                    let liAttrs = nsHtml.substring(with: m.range(at: 1))
                    let liBody = nsHtml.substring(with: m.range(at: 2))
                    let combined = liAttrs + " " + liBody
                    
                    guard let rlink = combined.extractFirstGroup(pattern: #"href="(/redirect/\d+)""#) else {
                        continue
                    }
                    
                    let langStr = combined.extractFirstGroup(pattern: #"data-lang-key="(\d+)""#)
                    var lang = Int(langStr ?? "") ?? 0
                    if lang == 0 {
                        let lowerCombined = combined.lowercased()
                        let hasGerDub = lowerCombined.contains("/german.svg") || lowerCombined.contains("\"german.svg\"") || (lowerCombined.contains("german.svg") && !lowerCombined.contains("japanese-german.svg"))
                        if hasGerDub {
                            lang = 1
                        } else if lowerCombined.contains("japanese-german.svg") || lowerCombined.contains("ger-sub") {
                            lang = 3
                        } else if lowerCombined.contains("japanese-english.svg") || lowerCombined.contains("eng-sub") {
                            lang = 2
                        } else {
                            lang = 1
                        }
                    }
                    
                    var hoster = combined.extractFirstGroup(pattern: #"<h4>(.*?)</h4>"#) ?? ""
                    if hoster.isEmpty {
                        hoster = combined.extractFirstGroup(pattern: #"class="icon\s+([^"]+)""#) ?? "Unknown"
                    }
                    candidates.append((lang, hoster.trimmingCharacters(in: .whitespacesAndNewlines), rlink))
                }
            }
            
            // 3. Direct fallback for any /r?t= or /redirect/ links
            if candidates.isEmpty {
                let directRegex = try? NSRegularExpression(pattern: #"(?:data-play-url|href)="((?:/r\?t=[^"]+|/redirect/\d+))""#)
                if let directMatches = directRegex?.matches(in: html, range: NSRange(location: 0, length: nsHtml.length)) {
                    for dm in directMatches where dm.numberOfRanges > 1 {
                        let rlink = nsHtml.substring(with: dm.range(at: 1)).replacingOccurrences(of: "&amp;", with: "&")
                        candidates.append((1, "Unknown", rlink))
                    }
                }
            }
            
            // Sort: Always prioritize German Dub (1) first; if unavailable, prioritize German Sub (3); then English Sub (2)
            candidates.sort { a, b in
                func score(for item: (lang: Int, hoster: String, rlink: String)) -> Int {
                    var s = 0
                    if item.lang == 1 {
                        s += 1000 // German Dub (Standard zuerst)
                    } else if item.lang == 3 {
                        s += 500  // German Sub (wenn kein Dub vorhanden)
                    } else if item.lang == 2 {
                        s += 100  // English Sub
                    } else {
                        s += 10
                    }
                    
                    let h = item.hoster.lowercased()
                    if h.contains("voe") {
                        s += 50
                    } else if h.contains("vidmoly") {
                        s += 40
                    } else if h.contains("vidoza") {
                        s += 30
                    } else if h.contains("filemoon") {
                        s += 20
                    } else if h.contains("doodstream") {
                        s += 10
                    }
                    return s
                }
                return score(for: a) > score(for: b)
            }
            
            for c in candidates.prefix(12) {
                if let directStream = try? await extractStreamFromRedirect(redirectPath: c.rlink, referer: url.absoluteString) {
                    if await isPlayableStream(directStream) {
                        return directStream
                    }
                }
            }
        } catch {}
        
        throw URLError(.cannotOpenFile)
    }

    private func isPlayableStream(_ streamUrl: URL) async -> Bool {
        var req = URLRequest(url: streamUrl)
        req.httpMethod = "GET"
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("bytes=0-1024", forHTTPHeaderField: "Range")
        req.timeoutInterval = 8
        // Use ephemeral session without aniworld.to Referer so CDN validation matches AVPlayer
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 8
        let probeSession = URLSession(configuration: cfg)
        defer { probeSession.invalidateAndCancel() }
        do {
            let (data, resp) = try await probeSession.data(for: req)
            guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                return false
            }
            if let ct = http.value(forHTTPHeaderField: "Content-Type")?.lowercased(), ct.contains("text/html") {
                return false
            }
            if let snippet = String(data: data.prefix(64), encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
               snippet.hasPrefix("<!doctype") || snippet.hasPrefix("<html") {
                return false
            }
            return true
        } catch {
            return false
        }
    }
    
    // MARK: - Private Extraction Helpers
    
    private func extractStreamFromRedirect(redirectPath: String, referer: String) async throws -> URL? {
        let fullTarget = redirectPath.hasPrefix("http") ? redirectPath : "\(aniworldBase)\(redirectPath)"
        guard let redUrl = URL(string: fullTarget) else { return nil }
        var req = URLRequest(url: redUrl)
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue(referer, forHTTPHeaderField: "Referer")
        
        // Fetch to follow HTTP 302 redirect (/r?t=... -> hoster embed URL)
        let (data, response) = try await session.data(for: req)
        let finalUrl = response.url ?? redUrl
        guard let html = String(data: data, encoding: .utf8) else { return nil }
        
        let urlStr = finalUrl.absoluteString
        
        // Check for HTML meta-refresh redirect
        let metaRefreshPattern = #"http-equiv=["']refresh["'][^>]*content=["']\d+;\s*url=['"]?(https?://[^'">\s]+)"#
        if let metaTarget = html.extractFirstGroup(pattern: metaRefreshPattern), let targetURL = URL(string: metaTarget) {
            var subReq = URLRequest(url: targetURL)
            subReq.setValue(userAgent, forHTTPHeaderField: "User-Agent")
            subReq.setValue(urlStr, forHTTPHeaderField: "Referer")
            if let (subData, subResp) = try? await session.data(for: subReq),
               let subHtml = String(data: subData, encoding: .utf8) {
                if let stream = parseDirectMediaURL(html: subHtml, currentUrl: subResp.url?.absoluteString ?? metaTarget) {
                    return stream
                }
            }
        }
        
        // Check for client-side JavaScript redirect (e.g., window.location.href = '...' or window.location.replace('...'))
        let jsRedirectPattern = #"window\.location(?:\.href\s*=|\.replace\()\s*['"](https?://[^'"]+)['"]"#
        if let jsTarget = html.extractFirstGroup(pattern: jsRedirectPattern), let targetURL = URL(string: jsTarget) {
            var subReq = URLRequest(url: targetURL)
            subReq.setValue(userAgent, forHTTPHeaderField: "User-Agent")
            subReq.setValue(urlStr, forHTTPHeaderField: "Referer")
            if let (subData, subResp) = try? await session.data(for: subReq),
               let subHtml = String(data: subData, encoding: .utf8) {
                if let stream = parseDirectMediaURL(html: subHtml, currentUrl: subResp.url?.absoluteString ?? jsTarget) {
                    return stream
                }
            }
        }
        
        // Base64 encoded redirect (frequent in VOE delivery scripts)
        let b64Pattern = #"window\.location\.href\s*=\s*atob\(['"]([A-Za-z0-9+/=]+)['"]\)"#
        if let b64 = html.extractFirstGroup(pattern: b64Pattern),
           let b64Data = Data(base64Encoded: b64),
           let decodedUrlStr = String(data: b64Data, encoding: .utf8),
           let targetURL = URL(string: decodedUrlStr) {
            var subReq = URLRequest(url: targetURL)
            subReq.setValue(userAgent, forHTTPHeaderField: "User-Agent")
            subReq.setValue(urlStr, forHTTPHeaderField: "Referer")
            if let (subData, subResp) = try? await session.data(for: subReq),
               let subHtml = String(data: subData, encoding: .utf8) {
                if let stream = parseDirectMediaURL(html: subHtml, currentUrl: subResp.url?.absoluteString ?? decodedUrlStr) {
                    return stream
                }
            }
        }
        
        return parseDirectMediaURL(html: html, currentUrl: urlStr)
    }

    private func parseDirectMediaURL(html: String, currentUrl: String) -> URL? {
        // 1. VOE JSON script payload deobfuscation
        if let voePayload = html.extractFirstGroup(pattern: #"type="application/json">\["([^"]+)"\]</script>"#) {
            if let stream = deobfuscateVOEPayload(voePayload) {
                return stream
            }
        }
        
        // 2. Direct matches (filter out dummy honeypots)
        let patterns = [
            #"'hls':\s*['"](https?://[^'"]+)['"]"#,
            #""hls":\s*['"](https?://[^'"]+)['"]"#,
            #"file:\s*['"](https?://[^'"]+\.m3u8[^'"]*)['"]"#,
            #"sources:\s*\[\{\s*file:\s*['"](https?://[^'"]+)['"]"#,
            #"https?://[^\s'"<>]+\.m3u8[^\s'"<>]*"#,
            #"<source[^>]+src=['"](https?://[^'"]+\.mp4[^'"]*)['"]"#,
            #"'mp4':\s*['"](https?://[^'"]+)['"]"#,
            #""mp4":\s*['"](https?://[^'"]+)['"]"#
        ]
        
        for pat in patterns {
            if let match = html.extractFirstGroup(pattern: pat),
               let url = URL(string: match),
               !match.contains("test-videos.co.uk") && !match.contains("BigBuckBunny") {
                return url
            }
            if let match = html.extractFirstMatch(pattern: pat),
               let url = URL(string: match),
               !match.contains("test-videos.co.uk") && !match.contains("BigBuckBunny") {
                return url
            }
        }
        return nil
    }

    private func deobfuscateVOEPayload(_ payload: String) -> URL? {
        // 1. ROT13 Cipher
        var rot13Str = ""
        for scalar in payload.unicodeScalars {
            let val = scalar.value
            if val >= 65 && val <= 90 {
                let shifted = ((val - 65 + 13) % 26) + 65
                rot13Str.append(Character(UnicodeScalar(shifted)!))
            } else if val >= 97 && val <= 122 {
                let shifted = ((val - 97 + 13) % 26) + 97
                rot13Str.append(Character(UnicodeScalar(shifted)!))
            } else {
                rot13Str.append(Character(scalar))
            }
        }
        
        // 2. Remove noise patterns
        let noisePatterns = ["@$", "^^", "~@", "%?", "*~", "!!", "#&", "_"]
        var cleaned = rot13Str
        for p in noisePatterns {
            cleaned = cleaned.replacingOccurrences(of: p, with: "")
        }
        
        // 3. First Base64 Decode
        let pad1 = cleaned.count % 4
        if pad1 != 0 { cleaned += String(repeating: "=", count: 4 - pad1) }
        guard let data1 = Data(base64Encoded: cleaned),
              let str1 = String(data: data1, encoding: .utf8) else {
            return nil
        }
        
        // 4. Shift character code by -3
        var shiftedStr = ""
        for ch in str1 {
            if let scalar = ch.unicodeScalars.first {
                let shiftedVal = Int(scalar.value) - 3
                if shiftedVal > 0, let newScalar = UnicodeScalar(UInt32(shiftedVal)) {
                    shiftedStr.append(Character(newScalar))
                }
            }
        }
        
        // 5. Reverse string sequence
        let reversedStr = String(shiftedStr.reversed())
        
        // 6. Final Base64 Decode
        var finalB64 = reversedStr
        let pad2 = finalB64.count % 4
        if pad2 != 0 { finalB64 += String(repeating: "=", count: 4 - pad2) }
        guard let finalData = Data(base64Encoded: finalB64),
              let jsonStr = String(data: finalData, encoding: .utf8) else {
            return nil
        }
        
        // 7. Extract real playable URL from "source" or "direct_access_url"
        let sourcePattern = #""source":\s*"([^"]+)""#
        if let s = jsonStr.extractFirstGroup(pattern: sourcePattern) {
            let unescaped = s.replacingOccurrences(of: "\\/", with: "/")
            if let u = URL(string: unescaped) {
                return u
            }
        }
        
        let directPattern = #""direct_access_url":\s*"([^"]+)""#
        if let d = jsonStr.extractFirstGroup(pattern: directPattern) {
            let unescaped = d.replacingOccurrences(of: "\\/", with: "/")
            if let u = URL(string: unescaped) {
                return u
            }
        }
        
        return nil
    }
    
    private func extractSeriesCoverURL(from html: String) -> String? {
        let patterns = [
            #"(?:data-src|src)="(/media/images/channel/(?:2x-desktop|desktop|tablet|mobile)/[^"]+\?format=jpg)""#,
            #"(?:data-src|src)="(/media/images/channel/[^"]+)""#,
            #"(?:data-src|src)="(/public/img/cover/[^"]+)""#,
            #"property="og:image"[^>]*content="([^"]+)""#,
            #"content="([^"]+)"[^>]*property="og:image""#
        ]
        for pat in patterns {
            if let match = html.extractFirstGroup(pattern: pat), !match.contains("placeholder") {
                return match.hasPrefix("http") ? match : "\(aniworldBase)\(match)"
            }
        }
        return nil
    }

    private func extractSectionItems(from html: String, startMarker: String, endMarkers: [String]) -> [MediaItem] {
        guard let startRange = html.range(of: startMarker, options: .caseInsensitive) else { return [] }
        let rest = String(html[startRange.upperBound...])
        var endIdx = rest.endIndex
        for marker in endMarkers {
            if let r = rest.range(of: marker, options: .caseInsensitive), r.lowerBound < endIdx {
                endIdx = r.lowerBound
            }
        }
        let sectionHtml = String(rest[..<endIdx])
        return parseCoverItems(from: sectionHtml)
    }

    private func extractCoverItems(from html: String, heading: String) -> [MediaItem] {
        let headingPattern = "<h2>\\s*\(heading)\\s*</h2>"
        guard let regex = try? NSRegularExpression(pattern: headingPattern, options: .caseInsensitive) else { return [] }
        let nsHtml = html as NSString
        guard let match = regex.firstMatch(in: html, range: NSRange(location: 0, length: nsHtml.length)) else { return [] }
        
        let startIndex = match.range.location + match.range.length
        let rest = nsHtml.substring(from: startIndex)
        let nextH2Pattern = "<h2>"
        let nextRegex = try? NSRegularExpression(pattern: nextH2Pattern, options: .caseInsensitive)
        let nextMatch = nextRegex?.firstMatch(in: rest, range: NSRange(location: 0, length: (rest as NSString).length))
        
        let sectionHtml = nextMatch != nil ? (rest as NSString).substring(to: nextMatch!.range.location) : rest
        return parseCoverItems(from: sectionHtml)
    }
    
    private func parseCoverItems(from sectionHtml: String, currentGenreSlug: String? = nil) -> [MediaItem] {
        let pattern = #"<a\b[^>]*href="(/anime/(?:stream/)?[a-zA-Z0-9\-_]+/?)"[^>]*>([\s\S]*?)</a>"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return [] }
        let nsSection = sectionHtml as NSString
        let matches = regex.matches(in: sectionHtml, range: NSRange(location: 0, length: nsSection.length))
        
        var results: [MediaItem] = []
        var seen = Set<String>()
        
        for m in matches where m.numberOfRanges > 2 {
            let rawPath = nsSection.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
            let path = normalizeSeriesPath(rawPath)
            let inner = nsSection.substring(with: m.range(at: 2))
            
            // Skip plain text nav/menu links that contain neither image nor poster title
            let hasVisualContent = inner.contains("<img") || inner.contains("v2-poster__title") || inner.contains("v2-row__title") || inner.contains("<h3>")
            if !hasVisualContent { continue }
            
            if !seen.insert(path).inserted { continue }
            
            let wholeA = nsSection.substring(with: m.range(at: 0))
            let v2PosterTitleAttr = inner.extractFirstGroup(pattern: #"v2-poster__title"[^>]*title="([^"]+)""#)
            let v2RowTitle = inner.extractFirstGroup(pattern: #"v2-row__title"[^>]*>([\s\S]*?)</span>"#)
            let h3Title = inner.extractFirstGroup(pattern: #"<h3>([\s\S]*?)</h3>"#)
            let altTitle = inner.extractFirstGroup(pattern: #"alt="([^"]+)""#)
            let linkTitle = wholeA.extractFirstGroup(pattern: #"title="([^"]+)""#)
            
            var title = unescapeHTML(v2PosterTitleAttr ?? v2RowTitle ?? h3Title ?? altTitle ?? linkTitle ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if title.isEmpty {
                title = extractSlug(from: path).replacingOccurrences(of: "-", with: " ").capitalized
            }
            
            let genre = inner.extractFirstGroup(pattern: #"v2-poster__sub"[^>]*>([\s\S]*?)</span>"#)
                ?? inner.extractFirstGroup(pattern: #"v2-row__meta"[^>]*>([\s\S]*?)</span>"#)
                ?? inner.extractFirstGroup(pattern: #"<small>([\s\S]*?)</small>"#)
                ?? ""
            
            let rankVal: Int? = {
                if let rankStr = inner.extractFirstGroup(pattern: #"v2-poster__num"[^>]*>(\d+)<"#) {
                    return Int(rankStr)
                }
                return nil
            }()
            
            var posterUrl = ""
            if let jpgChannel = inner.extractFirstGroup(pattern: #"(?:data-src|src)="(/media/images/channel/[^"]+\?format=jpg)""#) {
                posterUrl = "\(aniworldBase)\(jpgChannel)"
            } else if let anyChannel = inner.extractFirstGroup(pattern: #"(?:data-src|src)="(/media/images/channel/[^"]+)""#) {
                posterUrl = "\(aniworldBase)\(anyChannel)"
            } else if let dataSrc = inner.extractFirstGroup(pattern: #"data-src="([^"]+)""#),
                      !dataSrc.contains("placeholder"), !dataSrc.hasPrefix("data:") {
                posterUrl = dataSrc.hasPrefix("http") ? dataSrc : "\(aniworldBase)\(dataSrc)"
            } else if let src = inner.extractFirstGroup(pattern: #"src="([^"]+)""#),
                      !src.contains("placeholder"), !src.hasPrefix("data:") {
                posterUrl = src.hasPrefix("http") ? src : "\(aniworldBase)\(src)"
            } else if let cached = posterCache[path] {
                posterUrl = cached
            }
            
            if !posterUrl.isEmpty && !posterUrl.contains("placeholder") && !posterUrl.contains("/public/img/cover/") {
                posterCache[path] = posterUrl
            }
            
            var tags: [String] = []
            let cleanGenre = unescapeHTML(genre).trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleanGenre.isEmpty { tags.append(cleanGenre) }
            
            let itemSlug = extractSlug(from: path)
            let lowerInner = inner.lowercased()
            let hasGerDubFlag = lowerInner.contains("lang-chip--dub") || lowerInner.contains("/german.svg") || lowerInner.contains("\"german.svg\"") || (lowerInner.contains("german.svg") && !lowerInner.contains("japanese-german.svg")) || lowerInner.contains("/flag/de") || lowerInner.contains("ger-dub")
            let hasSub = lowerInner.contains("lang-chip--sub") || lowerInner.contains("japanese-german.svg") || lowerInner.contains("ger-sub")
            
            let isCuratedDub = Anime.curatedList.first(where: { normalizeSeriesPath($0.url) == path || $0.title.localizedCaseInsensitiveCompare(title) == .orderedSame })?.hasGermanDub
            let hasDub = (currentGenreSlug == "ger" || currentGenreSlug == "gerdub") || (isCuratedDub ?? (AniworldDubCatalog.hasGermanDub(slug: itemSlug) || hasGerDubFlag))
            
            if hasDub {
                tags.append("Ger Dub")
            }
            if hasSub || !hasDub {
                tags.append("Ger Sub")
            }
            
            results.append(
                MediaItem(
                    title: title.isEmpty ? "Anime" : title,
                    url: path,
                    posterUrl: posterUrl,
                    genres: cleanGenre,
                    site: "aniworld",
                    tags: tags,
                    rank: rankVal
                )
            )
        }
        
        return results
    }
}

// MARK: - HTML Unescaping & String Regex Helpers

private func unescapeHTML(_ string: String) -> String {
    var s = string
    s = s.replacingOccurrences(of: "&amp;", with: "&")
    s = s.replacingOccurrences(of: "&quot;", with: "\"")
    s = s.replacingOccurrences(of: "&#039;", with: "'")
    s = s.replacingOccurrences(of: "&apos;", with: "'")
    s = s.replacingOccurrences(of: "&lt;", with: "<")
    s = s.replacingOccurrences(of: "&gt;", with: ">")
    s = s.replacingOccurrences(of: "&auml;", with: "ä")
    s = s.replacingOccurrences(of: "&ouml;", with: "ö")
    s = s.replacingOccurrences(of: "&uuml;", with: "ü")
    s = s.replacingOccurrences(of: "&Auml;", with: "Ä")
    s = s.replacingOccurrences(of: "&Ouml;", with: "Ö")
    s = s.replacingOccurrences(of: "&Uuml;", with: "Ü")
    s = s.replacingOccurrences(of: "&szlig;", with: "ß")
    return s.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
}

extension String {
    func extractFirstGroup(pattern: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return nil }
        let ns = self as NSString
        guard let match = regex.firstMatch(in: self, range: NSRange(location: 0, length: ns.length)),
              match.numberOfRanges > 1 else { return nil }
        return ns.substring(with: match.range(at: 1))
    }
    
    func extractFirstMatch(pattern: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return nil }
        let ns = self as NSString
        guard let match = regex.firstMatch(in: self, range: NSRange(location: 0, length: ns.length)) else { return nil }
        return ns.substring(with: match.range)
    }
}
