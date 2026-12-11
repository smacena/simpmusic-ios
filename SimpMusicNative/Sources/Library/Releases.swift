import Foundation
import SwiftUI
import UserNotifications
import BackgroundTasks

/// Followed artists and the in-app notification list (NotifyWork + RssFeedNotifyWork + NotificationEntity):
/// every 12 h each followed artist's Albums and Singles grids are fetched; a release not seen before
/// and dated this year (or last year, in January) becomes a notification. The first check of an
/// artist only records what exists. The blog feed is read every 24 h; a post from the last 48 h that
/// was not pushed yet becomes a "New blog post" notification.
@MainActor
final class Releases: ObservableObject {
    static let shared = Releases()
    static let taskId = "org.simpmusic.personal.native.releases"

    struct FollowedArtist: Identifiable, Codable, Hashable {
        var id: String { channelId }
        let channelId: String
        let name: String
        let thumbnail: URL?
    }

    struct Release: Codable, Hashable {
        let browseId: String
        let title: String
        let thumbnail: URL?
    }

    struct Item: Identifiable, Codable, Hashable {
        var id = UUID()
        var isBlog = false
        let channelId: String
        let name: String
        var thumbnail: URL?
        var singles: [Release] = []
        var albums: [Release] = []
        var link: URL?
        var description: String?
        let time: Date
    }

    @Published private(set) var followed: [FollowedArtist] = []
    @Published private(set) var items: [Item] = []
    /// Everything ever seen per artist, albums and singles together (a union, never overwritten).
    private var known: [String: Set<String>] = [:]
    private var pushedBlog: Set<String> = []

    static var blogEnabled: Bool { UserDefaults.standard.object(forKey: "notify.blog") as? Bool ?? true }

    private let dir: URL = {
        let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("library", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()

    private init() {
        followed = load("followed") ?? []
        items = load("notifications") ?? []
        known = load("known_releases") ?? [:]
        pushedBlog = load("pushed_blog") ?? []
    }

    func isFollowed(_ channelId: String) -> Bool { followed.contains { $0.channelId == channelId } }

    func toggleFollow(channelId: String, name: String, thumbnail: URL?) {
        if let i = followed.firstIndex(where: { $0.channelId == channelId }) {
            followed.remove(at: i)
            // Unfollowing drops that artist's notifications and what was recorded for it.
            known[channelId] = nil
            items.removeAll { !$0.isBlog && $0.channelId == channelId }
            save(known, "known_releases")
            save(items, "notifications")
        } else {
            followed.insert(FollowedArtist(channelId: channelId, name: name, thumbnail: thumbnail), at: 0)
            UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
            Task { await checkArtist(followed[0]) }
        }
        save(followed, "followed")
    }

    // MARK: Checking

    /// On every return to the app and from the background refresh task: artists every 12 h, blog every 24 h.
    func runIfDue() async {
        let d = UserDefaults.standard
        let now = Date().timeIntervalSince1970
        if now - d.double(forKey: "releases.lastCheck") >= 12 * 3600 {
            d.set(now, forKey: "releases.lastCheck")
            for artist in followed { await checkArtist(artist) }
        }
        if Self.blogEnabled, now - d.double(forKey: "blog.lastCheck") >= 24 * 3600 {
            d.set(now, forKey: "blog.lastCheck")
            await checkBlog()
        }
    }

    private static let albumParams = "ggMIegYIARoCAQI="
    private static let singleParams = "ggMIegYIAhoCAQI="

    static func isNewRelease(_ id: String, year: Int?, known: Set<String>, today: Date = Date()) -> Bool {
        guard !known.contains(id), let year else { return false }
        let cal = Calendar(identifier: .gregorian)
        let y = cal.component(.year, from: today), m = cal.component(.month, from: today)
        return year == y || (m == 1 && year == y - 1)
    }

    private static func year(_ subtitle: String) -> Int? {
        guard let r = subtitle.range(of: #"\b(19|20)\d{2}\b"#, options: [.regularExpression, .backwards]) else { return nil }
        return Int(subtitle[r])
    }

    private func checkArtist(_ artist: FollowedArtist) async {
        let browseId = "MPAD" + artist.channelId
        guard let albums = try? await InnerTube.shared.discography(browseId: browseId, params: Self.albumParams).items,
              let singles = try? await InnerTube.shared.discography(browseId: browseId, params: Self.singleParams).items else { return }
        let seen = known[artist.channelId] ?? []
        func release(_ c: InnerTube.Collection) -> Release { Release(browseId: c.browseId, title: c.title, thumbnail: c.thumbnail) }
        if !seen.isEmpty {
            let newAlbums = albums.filter { Self.isNewRelease($0.browseId, year: Self.year($0.subtitle), known: seen) }.map(release)
            let newSingles = singles.filter { Self.isNewRelease($0.browseId, year: Self.year($0.subtitle), known: seen) }.map(release)
            if !newAlbums.isEmpty || !newSingles.isEmpty {
                items.insert(Item(channelId: artist.channelId, name: artist.name, thumbnail: artist.thumbnail, singles: newSingles, albums: newAlbums, time: Date()), at: 0)
                save(items, "notifications")
                post(title: "Novo lançamento de \(artist.name)", body: (newSingles + newAlbums).map(\.title).joined(separator: ", "), id: artist.channelId)
            }
        }
        known[artist.channelId] = seen.union(albums.map(\.browseId)).union(singles.map(\.browseId))
        save(known, "known_releases")
    }

    private static let feedURL = URL(string: "https://www.simpmusic.org/rss.xml")!

    private func checkBlog() async {
        guard let (data, _) = try? await Net.session.data(from: Self.feedURL) else { return }
        let parser = RSSParser(data: data)
        let now = Date()
        for post in parser.items.sorted(by: { ($0.date ?? .distantPast) < ($1.date ?? .distantPast) }) {
            guard let date = post.date, now.timeIntervalSince(date) <= 48 * 3600, let link = post.link else { continue }
            let slug = link.lastPathComponent
            guard pushedBlog.insert(slug).inserted else { continue }
            items.insert(Item(isBlog: true, channelId: "", name: post.title, link: link, description: post.description, time: date), at: 0)
            self.post(title: post.title, body: post.description ?? "", id: "blog-" + slug)
        }
        save(items, "notifications")
        save(pushedBlog, "pushed_blog")
    }

    private func post(title: String, body: String, id: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id + "-\(Date().timeIntervalSince1970)", content: content, trigger: nil))
    }

    func clear() {
        items.removeAll()
        save(items, "notifications")
    }

    // MARK: Background refresh

    nonisolated static func registerBackgroundTask() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: taskId, using: nil) { task in
            scheduleBackgroundTask()
            let work = Task { @MainActor in
                await Releases.shared.runIfDue()
                task.setTaskCompleted(success: true)
            }
            task.expirationHandler = { work.cancel() }
        }
    }

    nonisolated static func scheduleBackgroundTask() {
        let request = BGAppRefreshTaskRequest(identifier: taskId)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 12 * 3600)
        try? BGTaskScheduler.shared.submit(request)
    }

    // MARK: Files

    private func load<T: Decodable>(_ name: String) -> T? {
        guard let data = try? Data(contentsOf: dir.appendingPathComponent("\(name).json")) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    private func save<T: Encodable>(_ value: T, _ name: String) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        try? data.write(to: dir.appendingPathComponent("\(name).json"), options: .atomic)
    }
}

/// The blog's RSS 2.0 feed: title, link, description and pubDate of each item.
private final class RSSParser: NSObject, XMLParserDelegate {
    struct Post { var title = ""; var link: URL?; var description: String?; var date: Date? }
    private(set) var items: [Post] = []
    private var current: Post?
    private var text = ""

    init(data: Data) {
        super.init()
        let p = XMLParser(data: data)
        p.delegate = self
        p.parse()
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
        if name == "item" { current = Post() }
        text = ""
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }
    func parser(_ parser: XMLParser, foundCDATA block: Data) { text += String(decoding: block, as: UTF8.self) }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch name {
        case "title": current?.title = value
        case "link": current?.link = URL(string: value)
        case "description": current?.description = value
        case "pubDate":
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = "EEE, dd MMM yyyy HH:mm:ss Z"
            current?.date = f.date(from: value)
        case "item": if let c = current { items.append(c) }; current = nil
        default: break
        }
    }
}

/// NotificationScreen.kt: "Notificação" bar, each release as artist avatar (opens the artist),
/// "Novo lançamento", the artist name, time ago at the top right, and a row of its singles then
/// albums (opening each); blog posts as an RSS badge, title and summary opening the post.
struct NotificationsView: View {
    @ObservedObject private var releases = Releases.shared
    @Environment(\.openURL) private var openURL

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                if releases.items.isEmpty {
                    Text("Nenhuma notificação").font(Theme.titleMedium).foregroundStyle(.white)
                        .frame(maxWidth: .infinity).padding(.top, 120)
                }
                ForEach(releases.items) { item in
                    if item.isBlog { blogRow(item) } else { releaseRow(item) }
                }
                Color.clear.frame(height: 160)
            }
            .padding(15)
        }
        .background(Theme.background)
        .navigationTitle("Notificação")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !releases.items.isEmpty {
                Button("Limpar") { releases.clear() }
            }
        }
    }

    private func timeAgo(_ date: Date) -> some View {
        Text(RelativeDateTimeFormatter().localizedString(for: date, relativeTo: Date()))
            .font(Theme.poppins(14, .medium)).foregroundStyle(Theme.body)
    }

    private func releaseRow(_ item: Releases.Item) -> some View {
        ZStack(alignment: .topTrailing) {
            VStack(alignment: .leading, spacing: 0) {
                Button { ArtistRouter.shared.target = .init(id: item.channelId, name: item.name) } label: {
                    HStack(spacing: 10) {
                        AsyncImage(url: item.thumbnail) { $0.resizable().scaledToFill() } placeholder: { Theme.surfaceHigh }
                            .frame(width: 50, height: 50).clipShape(Circle())
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Novo lançamento").font(Theme.poppins(14, .medium)).foregroundStyle(Theme.body)
                            Text(item.name).font(Theme.poppins(22, .bold)).foregroundStyle(.white).lineLimit(1)
                        }
                    }
                }
                .buttonStyle(.plain)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 10) {
                        ForEach(item.singles, id: \.browseId) { releaseCard($0, isAlbum: false) }
                        ForEach(item.albums, id: \.browseId) { releaseCard($0, isAlbum: true) }
                    }
                }
                .padding(.top, 15)
            }
            timeAgo(item.time).padding(.trailing, 15)
        }
        .padding(5)
    }

    private func releaseCard(_ r: Releases.Release, isAlbum: Bool) -> some View {
        NavigationLink {
            CollectionDestination(collection: InnerTube.Collection(browseId: r.browseId, title: r.title, subtitle: "", thumbnail: r.thumbnail))
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                AsyncImage(url: r.thumbnail) { $0.resizable().scaledToFill() } placeholder: { Theme.surfaceHigh }
                    .frame(width: 140, height: 140).clipShape(RoundedRectangle(cornerRadius: 8))
                Text(r.title).font(Theme.poppins(14, .medium)).foregroundStyle(.white).lineLimit(1)
                Text(isAlbum ? "Álbum" : "Singles").font(Theme.bodySmall).foregroundStyle(Theme.body)
            }
            .frame(width: 140)
        }
        .buttonStyle(.plain)
    }

    private func blogRow(_ item: Releases.Item) -> some View {
        ZStack(alignment: .topTrailing) {
            Button { if let link = item.link { openURL(link) } } label: {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "dot.radiowaves.up.forward").font(.system(size: 22)).foregroundStyle(.white)
                        .frame(width: 50, height: 50).background(Color.white.opacity(0.08), in: Circle())
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Nova postagem no blog").font(Theme.poppins(14, .medium)).foregroundStyle(Theme.body)
                        Text(item.name).font(Theme.titleMedium).foregroundStyle(.white)
                        if let d = item.description, !d.isEmpty {
                            Text(d).font(Theme.bodyMedium).foregroundStyle(Theme.body).lineLimit(3)
                        }
                    }
                    .padding(.trailing, 56)
                }
            }
            .buttonStyle(.plain)
            timeAgo(item.time).padding(.trailing, 15)
        }
        .padding(5)
    }
}

/// Library → "Artistas seguidos".
struct FollowedArtistsView: View {
    @ObservedObject private var releases = Releases.shared

    var body: some View {
        List {
            if releases.followed.isEmpty {
                Text("Siga artistas na página deles para receber os lançamentos.").font(Theme.bodyMedium).foregroundStyle(Theme.body)
                    .listRowBackground(Theme.background)
            }
            ForEach(releases.followed) { artist in
                NavigationLink { ArtistView(browseId: artist.channelId, fallbackName: artist.name) } label: {
                    HStack(spacing: 12) {
                        AsyncImage(url: artist.thumbnail) { $0.resizable().scaledToFill() } placeholder: { Theme.surfaceHigh }
                            .frame(width: 56, height: 56).clipShape(Circle())
                        Text(artist.name).font(Theme.poppins(16, .medium)).foregroundStyle(.white)
                    }
                }
                .listRowBackground(Theme.background)
                .swipeActions {
                    Button("Deixar de seguir", role: .destructive) { releases.toggleFollow(channelId: artist.channelId, name: artist.name, thumbnail: artist.thumbnail) }
                }
            }
        }
        .listStyle(.plain).scrollContentBackground(.hidden).background(Theme.background)
        .navigationTitle("Artistas seguidos")
    }
}
