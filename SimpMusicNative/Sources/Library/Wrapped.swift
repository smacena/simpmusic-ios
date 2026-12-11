import Foundation

/// WrappedUiState / WrappedViewModel: everything the reel shows, resolved once from the local
/// listening history before the first card is drawn, so two cards can never disagree.
enum WrappedState {
    case notEnoughData(year: Int, activeDays: Int, requiredDays: Int)
    case ready(WrappedYear)

    var ready: WrappedYear? { if case .ready(let y) = self { return y } else { return nil } }

    /// composeYear: below REQUIRED_ACTIVE_DAYS the year says nothing true.
    static func compose(plays: [Library.PlayEvent], meta: [String: InnerTube.SongMeta], year: Int = Calendar.current.component(.year, from: Date())) -> WrappedState {
        let (start, end) = WrappedYear.range(year)
        let stats = Analytics.periodStats(all: plays, start: start, end: end, meta: meta)
        if stats.activeDays < WrappedYear.requiredActiveDays {
            return .notEnoughData(year: year, activeDays: stats.activeDays, requiredDays: WrappedYear.requiredActiveDays)
        }
        let (pStart, pEnd) = WrappedYear.range(year - 1)
        let previous = Analytics.periodStats(all: plays, start: pStart, end: pEnd, meta: meta)
        let samples = Analytics.events(plays, from: start, to: end)
        let coverage = stats.plays > 0 ? Double(stats.datedPlays) / Double(stats.plays) : 0
        let showDecades = coverage >= WrappedYear.decadeCoverageFloor

        let tracks = Analytics.topTracks(samples).prefix(5).enumerated().map { i, t in
            WrappedYear.TrackRow(rank: i + 1, track: t.track, playCount: t.playCount, seconds: t.seconds)
        }
        let prevTop = artistsWithTime(Analytics.events(plays, from: pStart, to: pEnd), meta: meta).first?.key
        let artists = artistsWithTime(samples, meta: meta).prefix(5).enumerated().map { i, a in
            WrappedYear.ArtistRow(rank: i + 1, key: a.key, name: a.name, channelId: a.channelId, thumbnail: nil,
                                  playCount: a.plays, seconds: a.seconds, wasTopArtistLastYear: i == 0 && prevTop == a.key)
        }
        let albums = Analytics.topAlbums(samples, meta: meta).prefix(5).enumerated().map { i, a in
            WrappedYear.AlbumRow(rank: i + 1, title: a.title, artist: a.artist, thumbnail: a.thumbnail, playCount: a.playCount)
        }
        var biggest: WrappedYear.BiggestDay?
        if let day = stats.busiestDay {
            let top = Analytics.topTracks(Analytics.events(plays, from: day, to: Analytics.endOfDay(day))).first
            biggest = .init(date: day, plays: stats.busiestDayPlays, typicalPlays: stats.playsPerActiveDay,
                            topTrack: top?.track, topTrackPlays: top?.playCount ?? 0)
        }
        let hours = stats.playsByHour
        let total = hours.reduce(0, +)
        let band = WrappedYear.Band.allCases.max { a, b in a.plays(hours) < b.plays(hours) || (a.plays(hours) == b.plays(hours) && a.rawValue < b.rawValue) } ?? .night
        let peak = hours.indices.max { hours[$0] < hours[$1] || (hours[$0] == hours[$1] && $0 > $1) } ?? 0
        let clock = WrappedYear.Clock(playsByHour: hours, peakHour: peak, band: band,
                                      bandShare: total > 0 ? Double(band.plays(hours)) / Double(total) : 0)
        let axes = stats.fingerprint.axes
        let archetype = WrappedYear.Archetype(rawValue: axes.indices.max { axes[$0] < axes[$1] || (axes[$0] == axes[$1] && $0 > $1) } ?? 0) ?? .regular
        let decades: [WrappedYear.DecadeShare] = showDecades && stats.datedPlays > 0
            ? stats.decades.map { .init(decade: $0.decade, plays: $0.plays, share: Double($0.plays) / Double(stats.datedPlays)) }.sorted { $0.share > $1.share }
            : []
        let dayCount = Calendar.current.range(of: .day, in: .year, for: start)?.count ?? 365
        return .ready(WrappedYear(year: year, daysInYear: dayCount, stats: stats, previousStats: previous.isEmpty ? nil : previous,
                                  topTracks: Array(tracks), topArtists: Array(artists), topAlbums: Array(albums), biggestDay: biggest,
                                  clock: clock, archetype: archetype, decades: decades, showDecades: showDecades, decadeCoverage: coverage))
    }

    /// queryTopArtistsWithTimeInRange: plays and listening time per artist, by plays then time.
    private struct ArtistTime { let key: String; let name: String; let channelId: String?; let plays: Int; let seconds: Double }

    private static func artistsWithTime(_ samples: [Library.PlayEvent], meta: [String: InnerTube.SongMeta]) -> [ArtistTime] {
        Dictionary(grouping: samples) { Analytics.artistKey($0, meta) }
            .map { key, list -> ArtistTime in
                let m = meta[list[0].track.id]
                return ArtistTime(key: key, name: m?.artistName ?? list[0].track.artist, channelId: m?.artistId,
                                  plays: list.count, seconds: list.reduce(0) { $0 + $1.seconds })
            }
            .sorted { ($0.plays, $0.seconds) > ($1.plays, $1.seconds) }
    }
}

struct WrappedYear {
    static let requiredActiveDays = 30
    static let decadeCoverageFloor = 0.5

    struct TrackRow: Identifiable { var id: Int { rank }; let rank: Int; let track: Track; let playCount: Int; let seconds: Double }
    struct ArtistRow: Identifiable {
        var id: Int { rank }
        let rank: Int; let key: String; let name: String; let channelId: String?
        var thumbnail: URL?
        let playCount: Int; let seconds: Double; let wasTopArtistLastYear: Bool
    }
    struct AlbumRow: Identifiable { var id: Int { rank }; let rank: Int; let title: String; let artist: String; let thumbnail: URL?; let playCount: Int }
    struct BiggestDay { let date: Date; let plays: Int; let typicalPlays: Int; let topTrack: Track?; let topTrackPlays: Int }
    enum Band: Int, CaseIterable {
        case night, morning, afternoon, evening
        var startHour: Int { rawValue * 6 }
        var endHour: Int { rawValue * 6 + 6 }
        func plays(_ hours: [Int]) -> Int { hours.count == 24 ? hours[startHour ..< endHour].reduce(0, +) : 0 }
    }
    struct Clock { let playsByHour: [Int]; let peakHour: Int; let band: Band; let bandShare: Double }
    /// One per fingerprint axis, argmax with ties broken by declaration order.
    enum Archetype: Int { case regular, explorer, omnivore, devotee, deepDiver }
    struct DecadeShare: Hashable { let decade: Int; let plays: Int; let share: Double }
    enum Card: String, CaseIterable { case opening, minutes, topTracks, topArtists, topAlbums, clock, biggestDay, type, decades, share }

    let year: Int
    let daysInYear: Int
    let stats: Analytics.PeriodStats
    let previousStats: Analytics.PeriodStats?
    var topTracks: [TrackRow]
    var topArtists: [ArtistRow]
    let topAlbums: [AlbumRow]
    let biggestDay: BiggestDay?
    let clock: Clock
    let archetype: Archetype
    let decades: [DecadeShare]
    let showDecades: Bool
    let decadeCoverage: Double

    /// The reel's cards in order, with the ones this year cannot fill already dropped.
    var cards: [Card] {
        Card.allCases.filter {
            switch $0 {
            case .decades: showDecades
            case .topAlbums: !topAlbums.isEmpty
            case .topTracks: !topTracks.isEmpty
            case .topArtists: !topArtists.isEmpty
            case .biggestDay: biggestDay != nil
            default: true
            }
        }
    }

    /// Covers for the mosaics: tracks, albums, artists, de-duplicated by image (distinctByArtwork).
    var mosaicArtwork: [URL] {
        let all = topTracks.compactMap(\.track.artworkLarge) + topAlbums.compactMap(\.thumbnail) + topArtists.compactMap(\.thumbnail)
        var seen = Set<String>()
        return all.filter { seen.insert(Self.artworkKey($0.absoluteString)).inserted }
    }

    static func artworkKey(_ url: String) -> String {
        if let r = url.range(of: #"/vi/([^/]+)/"#, options: .regularExpression) {
            return String(url[r]).replacingOccurrences(of: "/vi/", with: "").replacingOccurrences(of: "/", with: "")
        }
        return url.replacingOccurrences(of: #"=w\d+-h\d+[^/]*$"#, with: "", options: .regularExpression)
    }

    static func range(_ year: Int) -> (Date, Date) {
        let cal = Calendar.current
        let start = cal.date(from: DateComponents(year: year, month: 1, day: 1))!
        let last = cal.date(from: DateComponents(year: year, month: 12, day: 31))!
        return (start, Analytics.endOfDay(last))
    }
}

/// WrappedFormat.kt
enum WrappedFormat {
    /// groupDigits: Portuguese groups with '.', and only past four digits.
    static func count(_ value: Int) -> String {
        let digits = String(abs(value))
        guard digits.count > 4 else { return String(value) }
        var out = ""
        for (i, c) in digits.reversed().enumerated() {
            if i > 0 && i % 3 == 0 { out.append(".") }
            out.append(c)
        }
        return (value < 0 ? "-" : "") + String(out.reversed())
    }

    static func percent(_ fraction: Double) -> String { "\(Int((min(max(fraction, 0), 1) * 100).rounded()))%" }

    static let twelveHourRegions: Set<String> = ["AS", "AU", "BD", "CA", "CO", "EG", "GU", "HN", "IE", "IN", "JO", "KR", "MP", "MX", "MY", "NI", "NZ", "PH", "PK", "PR", "SA", "SG", "SV", "US", "VI"]

    static var use24Hour: Bool {
        if let region = Locale.current.region?.identifier.uppercased(), !region.isEmpty { return !twelveHourRegions.contains(region) }
        return Locale.current.language.languageCode?.identifier != "en"
    }

    static func hourNumber(_ hour: Int, _ use24: Bool) -> String { use24 ? "\(hour)" : hour % 12 == 0 ? "12" : "\(hour % 12)" }
    static func hourMeridiem(_ hour: Int, _ use24: Bool) -> String { use24 ? "" : hour < 12 ? "AM" : "PM" }
    static func hourLabel(_ hour: Int, _ use24: Bool) -> String {
        let m = hourMeridiem(hour, use24)
        return m.isEmpty ? hourNumber(hour, true) : "\(hourNumber(hour, false)) \(m)"
    }
}
