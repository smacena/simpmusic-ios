import Foundation

/// AnalyticsViewModel + AnalyticsRepositoryImpl.getPeriodStats, over this device's play history.
enum Analytics {
    /// AnalyticsUiState.DayRange.
    enum DayRange: String, CaseIterable, Identifiable {
        case last7 = "LAST_7_DAYS", last30 = "LAST_30_DAYS", last90 = "LAST_90_DAYS", thisYear = "THIS_YEAR"
        var id: String { rawValue }
        var length: Int { switch self { case .last7: 7; case .last30: 30; case .last90: 90; case .thisYear: 365 } }
        var label: String {
            switch self {
            case .last7: "Últimos 7 dias"
            case .last30: "Últimos 30 dias"
            case .last90: "Últimos 90 dias"
            case .thisYear: "Esse ano"
            }
        }
    }

    /// ChartType: one row of the "Intervalo de datas" bars.
    enum Bucket: Hashable {
        case day(Date)
        case week(Date, Date)
        case month(Int, Int) // month 1…12, year
    }

    struct DecadePlays: Hashable { let decade: Int; let plays: Int }

    /// ListeningFingerprint: five 0…1 readings, clockwise from the top.
    struct Fingerprint: Hashable {
        var consistency: Double = 0, discovery: Double = 0, diversity: Double = 0, concentration: Double = 0, replay: Double = 0
        var axes: [Double] { [consistency, discovery, diversity, concentration, replay] }
    }

    /// AnalyticsPeriodStats.
    struct PeriodStats {
        var plays = 0
        var listenedSeconds = 0.0
        var distinctTracks = 0
        var distinctAlbums = 0
        var distinctArtists = 0
        var newArtists = 0
        var activeDays = 0
        var busiestDay: Date?
        var busiestDayPlays = 0
        var playsByHour = [Int](repeating: 0, count: 24)
        var decades: [DecadePlays] = []
        var datedPlays = 0
        var fingerprint = Fingerprint()
        var playsPerActiveDay: Int { activeDays > 0 ? plays / activeDays : 0 }
        var isEmpty: Bool { plays == 0 }
    }

    struct TopTrack: Identifiable { var id: String { track.id }; let track: Track; let playCount: Int; let seconds: Double }
    struct TopArtist: Identifiable { let id: String; let name: String; let channelId: String?; let playCount: Int }
    struct TopAlbum: Identifiable { var id: String { browseId }; let browseId: String; let title: String; let artist: String; let thumbnail: URL?; let playCount: Int }

    static let calendar = Calendar.current

    /// rangeFor: inclusive by day; a year steps by calendar years and the current one stops today.
    static func range(_ dayRange: DayRange, offset: Int, today: Date = Date()) -> (start: Date, end: Date) {
        let day = calendar.startOfDay(for: today)
        let startDay: Date, endDay: Date
        if dayRange == .thisYear {
            let year = calendar.component(.year, from: day) - offset
            startDay = calendar.date(from: DateComponents(year: year, month: 1, day: 1))!
            endDay = offset == 0 ? day : calendar.date(from: DateComponents(year: year, month: 12, day: 31))!
        } else {
            endDay = calendar.date(byAdding: .day, value: -offset * dayRange.length, to: day)!
            startDay = calendar.date(byAdding: .day, value: -(dayRange.length - 1), to: endDay)!
        }
        return (startDay, endOfDay(endDay))
    }

    static func endOfDay(_ day: Date) -> Date {
        calendar.date(byAdding: DateComponents(day: 1, second: -1), to: calendar.startOfDay(for: day))!
    }

    static func events(_ plays: [Library.PlayEvent], from start: Date, to end: Date) -> [Library.PlayEvent] {
        plays.filter { $0.date >= start && $0.date <= end }
    }

    /// The artist a play counts for: the channel when known (event_artist), else the byline name.
    static func artistKey(_ e: Library.PlayEvent, _ meta: [String: InnerTube.SongMeta]) -> String {
        meta[e.track.id]?.artistId ?? e.track.artist
    }

    static func periodStats(all: [Library.PlayEvent], start: Date, end: Date, meta: [String: InnerTube.SongMeta]) -> PeriodStats {
        let samples = events(all, from: start, to: end)
        guard !samples.isEmpty else { return PeriodStats() }
        var s = PeriodStats()
        var perDay: [Date: Int] = [:]
        for e in samples {
            s.playsByHour[calendar.component(.hour, from: e.date)] += 1
            perDay[calendar.startOfDay(for: e.date), default: 0] += 1
            s.listenedSeconds += e.seconds
        }
        s.plays = samples.count
        s.activeDays = perDay.count
        if let busiest = perDay.max(by: { $0.value < $1.value || ($0.value == $1.value && $0.key > $1.key) }) {
            s.busiestDay = busiest.key
            s.busiestDayPlays = busiest.value
        }
        s.distinctTracks = Set(samples.map(\.track.id)).count
        s.distinctAlbums = Set(samples.compactMap { meta[$0.track.id]?.albumId }).count
        var artistPlays: [String: Int] = [:]
        for e in samples { artistPlays[artistKey(e, meta), default: 0] += 1 }
        s.distinctArtists = artistPlays.count
        // MIN(timestamp) over the artist's whole history, not over the range.
        var firstSeen: [String: Date] = [:]
        for e in all {
            let k = artistKey(e, meta)
            if let d = firstSeen[k], d <= e.date { continue }
            firstSeen[k] = e.date
        }
        s.newArtists = firstSeen.values.filter { $0 >= start && $0 <= end }.count
        var decades: [Int: Int] = [:]
        for e in samples {
            guard let year = meta[e.track.id]?.year, year > 1900 else { continue }
            decades[year / 10 * 10, default: 0] += 1
            s.datedPlays += 1
        }
        s.decades = decades.map { DecadePlays(decade: $0.key, plays: $0.value) }.sorted { $0.decade < $1.decade }
        s.fingerprint = fingerprint(
            dailyCounts: Array(perDay.values),
            artistPlays: artistPlays.values.sorted(by: >),
            newArtists: s.newArtists, distinctArtists: s.distinctArtists,
            distinctTracks: s.distinctTracks, plays: s.plays
        )
        return s
    }

    /// fingerprintOf: every axis guards its own denominator.
    static func fingerprint(dailyCounts: [Int], artistPlays: [Int], newArtists: Int, distinctArtists: Int, distinctTracks: Int, plays: Int) -> Fingerprint {
        var f = Fingerprint()
        if dailyCounts.count >= 2 {
            let mean = Double(dailyCounts.reduce(0, +)) / Double(dailyCounts.count)
            if mean > 0 {
                let variance = dailyCounts.reduce(0.0) { $0 + (Double($1) - mean) * (Double($1) - mean) } / Double(dailyCounts.count)
                f.consistency = min(max(1 - variance.squareRoot() / mean, 0), 1)
            }
        }
        let total = artistPlays.reduce(0, +)
        if total > 0, artistPlays.count >= 2 {
            let entropy = artistPlays.reduce(0.0) { acc, count in
                let p = Double(count) / Double(total)
                return p > 0 ? acc - p * log(p) : acc
            }
            f.diversity = min(max(entropy / log(Double(artistPlays.count)), 0), 1)
        }
        if total > 0 { f.concentration = min(max(Double(artistPlays.prefix(5).reduce(0, +)) / Double(total), 0), 1) }
        f.discovery = distinctArtists <= 0 ? 0 : min(max(Double(newArtists) / Double(distinctArtists), 0), 1)
        f.replay = plays <= 0 ? 0 : min(max(1 - Double(distinctTracks) / Double(plays), 0), 1)
        return f
    }

    /// queryTopPlayedSongsInRange: by plays, then listening time.
    static func topTracks(_ samples: [Library.PlayEvent]) -> [TopTrack] {
        Dictionary(grouping: samples, by: \.track.id).values
            .map { TopTrack(track: $0.last!.track, playCount: $0.count, seconds: $0.reduce(0) { $0 + $1.seconds }) }
            .sorted { ($0.playCount, $0.seconds) > ($1.playCount, $1.seconds) }
    }

    static func topArtists(_ samples: [Library.PlayEvent], meta: [String: InnerTube.SongMeta]) -> [TopArtist] {
        Dictionary(grouping: samples) { artistKey($0, meta) }
            .map { key, list in
                let m = meta[list[0].track.id]
                return TopArtist(id: key, name: m?.artistName ?? list[0].track.artist, channelId: m?.artistId, playCount: list.count)
            }
            .sorted { $0.playCount > $1.playCount }
    }

    static func topAlbums(_ samples: [Library.PlayEvent], meta: [String: InnerTube.SongMeta]) -> [TopAlbum] {
        Dictionary(grouping: samples.filter { meta[$0.track.id]?.albumId != nil }) { meta[$0.track.id]!.albumId! }
            .map { id, list in
                let m = meta[list[0].track.id]
                return TopAlbum(browseId: id, title: m?.albumTitle ?? "", artist: m?.artistName ?? list[0].track.artist,
                                thumbnail: list[0].track.artworkLarge, playCount: list.count)
            }
            .sorted { $0.playCount > $1.playCount }
    }

    /// getScrobblesLineChart: 7 days, 4 weeks, 3 months, or the months of the year so far.
    static func buckets(_ dayRange: DayRange, endDate: Date) -> [Bucket] {
        let end = calendar.startOfDay(for: endDate)
        switch dayRange {
        case .last7:
            return (0..<7).map { .day(calendar.date(byAdding: .day, value: -$0, to: end)!) }
        case .last30:
            return (0..<4).map { w in
                .week(calendar.date(byAdding: .day, value: -(w * 7 + 6), to: end)!, calendar.date(byAdding: .day, value: -(w * 7), to: end)!)
            }
        case .last90:
            return (0..<3).map { m in
                let d = calendar.date(byAdding: .month, value: -m, to: end)!
                return .month(calendar.component(.month, from: d), calendar.component(.year, from: d))
            }
        case .thisYear:
            let year = calendar.component(.year, from: end)
            return (1...calendar.component(.month, from: end)).map { .month($0, year) }
        }
    }

    static func count(_ bucket: Bucket, in plays: [Library.PlayEvent]) -> Int {
        let start: Date, end: Date
        switch bucket {
        case .day(let d): start = d; end = calendar.date(byAdding: .day, value: 1, to: d)!
        case .week(let a, let b): start = a; end = calendar.date(byAdding: .day, value: 1, to: b)!
        case .month(let m, let y):
            start = calendar.date(from: DateComponents(year: y, month: m, day: 1))!
            end = calendar.date(byAdding: .month, value: 1, to: start)!
        }
        return plays.filter { $0.date >= start && $0.date < end }.count
    }

    /// percentDelta: nil when there is nothing to compare against.
    static func percentDelta(_ now: Double, _ before: Double?) -> Int? {
        guard let before, before > 0 else { return nil }
        return Int((now - before) * 100 / before)
    }

    // MARK: Formatting (AnalyticsFormat.kt)

    static let monthShort = ["jan", "fev", "mar", "abr", "mai", "jun", "jul", "ago", "set", "out", "nov", "dez"]
    static let monthFull = ["janeiro", "fevereiro", "março", "abril", "maio", "junho", "julho", "agosto", "setembro", "outubro", "novembro", "dezembro"]
    static let weekdayFull = ["domingo", "segunda-feira", "terça-feira", "quarta-feira", "quinta-feira", "sexta-feira", "sábado"]

    static func listeningTime(_ totalSeconds: Double) -> String {
        let safe = max(0, Int(totalSeconds))
        let hours = safe / 3600, minutes = (safe % 3600) / 60
        if hours > 0 { return "\(hours) h \(minutes) min" }
        if minutes > 0 { return "\(minutes) min" }
        return "\(safe) s"
    }

    private static func parts(_ d: Date) -> (day: Int, month: Int, year: Int) {
        let c = calendar.dateComponents([.day, .month, .year], from: d)
        return (c.day!, c.month!, c.year!)
    }

    static func chartDay(_ d: Date) -> String { let p = parts(d); return "\(p.day) \(monthShort[p.month - 1]) \(p.year)" }
    static func chartDayShort(_ d: Date) -> String { let p = parts(d); return "\(p.day) \(monthShort[p.month - 1])" }
    static func chartMonth(_ m: Int, _ y: Int) -> String { "\(monthShort[m - 1]) \(y)" }

    static func chartWeek(_ a: Date, _ b: Date) -> String {
        let s = parts(a), e = parts(b)
        return s.month == e.month ? "\(s.day) – \(e.day) \(monthShort[e.month - 1])" : "\(s.day) \(monthShort[s.month - 1]) – \(e.day) \(monthShort[e.month - 1])"
    }

    static func bucketLabel(_ b: Bucket) -> String {
        switch b {
        case .day(let d): chartDay(d)
        case .week(let a, let z): chartWeek(a, z)
        case .month(let m, let y): chartMonth(m, y)
        }
    }

    static func periodSpan(_ a: Date, _ b: Date) -> String {
        let s = parts(a), e = parts(b)
        if s.month == 1, s.day == 1, e.month == 12, e.day == 31 { return "\(s.year)" }
        if s.month == e.month, s.year == e.year { return "\(s.day) – \(e.day) \(monthShort[e.month - 1]) \(e.year)" }
        if s.year == e.year { return "\(s.day) \(monthShort[s.month - 1]) – \(e.day) \(monthShort[e.month - 1]) \(e.year)" }
        return "\(s.day) \(monthShort[s.month - 1]) \(s.year) – \(e.day) \(monthShort[e.month - 1]) \(e.year)"
    }

    static func numericSpan(_ a: Date, _ b: Date) -> String {
        let s = parts(a), e = parts(b)
        let from = s.year == e.year ? "\(s.day)/\(s.month)" : "\(s.day)/\(s.month)/\(s.year)"
        return "\(from)-\(e.day)/\(e.month)/\(e.year)"
    }

    static func playedAt(_ d: Date) -> String {
        let c = calendar.dateComponents([.hour, .minute, .day, .month], from: d)
        return String(format: "%02d:%02d · %d %@", c.hour!, c.minute!, c.day!, monthShort[c.month! - 1])
    }
}
