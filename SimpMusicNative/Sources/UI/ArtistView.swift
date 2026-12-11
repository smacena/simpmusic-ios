import SwiftUI

/// ArtistScreen.kt (portrait): a square header (the photo cut square) under a black wash and a
/// scrim that melts into the photo's muted colour, a blurred copy fading in at the bottom; the
/// name and "subscribers · views" over it; glass back button and share pill; Radio · Shuffle ·
/// Follow; then Liked songs by the artist, Popular (with More → the full list), the carousels
/// (singles, albums, videos, featured on, related), the description card; a blurred title bar
/// fades in once the header is gone; long press on a song selects.
struct ArtistView: View {
    @EnvironmentObject private var player: PlayerEngine
    @ObservedObject private var library = Library.shared
    @ObservedObject private var downloads = Downloads.shared
    @ObservedObject private var releases = Releases.shared
    @StateObject private var tint = ArtworkColor()
    @Environment(\.dismiss) private var dismiss
    let browseId: String
    let fallbackName: String
    @State private var page: InnerTube.ArtistPage?
    @State private var failed = false
    @State private var headerVisible = true
    @State private var menuTrack: Track?
    @State private var selection: Set<String>?
    @State private var showSelectionActions = false
    @State private var addingSelection = false
    @State private var expanded = false
    @State private var toast: String?

    private var name: String { page?.name.isEmpty == false ? page!.name : fallbackName }

    /// toSquareThumbnailUrl: "=w1440-h600-…" → "=w600-h600-…".
    static func square(_ url: URL?) -> URL? {
        guard let s = url?.absoluteString, let eq = s.lastIndex(of: "=") else { return url }
        let spec = String(s[s.index(after: eq)...])
        func value(_ key: String) -> Int? {
            guard let r = spec.range(of: "(?:^|-)\(key)(\\d+)", options: .regularExpression) else { return nil }
            return Int(spec[r].filter(\.isNumber))
        }
        guard let w = value("w"), let h = value("h"), w != h else { return url }
        let m = min(w, h)
        let fixed = spec.replacingOccurrences(of: "(^|-)w\\d+", with: "$1w\(m)", options: .regularExpression)
            .replacingOccurrences(of: "(^|-)h\\d+", with: "$1h\(m)", options: .regularExpression)
        return URL(string: String(s[...eq]) + fixed)
    }

    /// LibraryDynamicPlaylistType.ArtistLiked: favourites credited to this artist.
    private var likedByArtist: [Track] {
        let n = name.lowercased()
        guard !n.isEmpty else { return [] }
        return library.favorites.filter { $0.artist.lowercased().components(separatedBy: CharacterSet(charactersIn: ",&")).map { $0.trimmingCharacters(in: .whitespaces) }.contains(n) || $0.artist.lowercased() == n }
    }

    var body: some View {
        Group {
            if let page {
                content(page)
            } else if failed {
                VStack(spacing: 12) {
                    Text("Não foi possível carregar o artista.").font(Theme.bodyMedium).foregroundStyle(Theme.body)
                    Button("Tentar de novo") { failed = false; Task { await load() } }.foregroundStyle(.white)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ProgressView().tint(.white).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(background.ignoresSafeArea())
        .navigationBarBackButtonHidden(true)
        .toolbar(.hidden, for: .navigationBar)
        .task { if page == nil { await load() } }
        .sheet(item: $menuTrack) { track in
            List { TrackMenuItems(track: track) }.presentationDetents([.medium])
        }
        .sheet(isPresented: $showSelectionActions) { selectionSheet.presentationDetents([.medium]) }
        .sheet(isPresented: $addingSelection) {
            if let ids = selection { AddToPlaylistSheet(tracks: (page?.songs ?? []).filter { ids.contains($0.id) }) }
        }
        .overlay(alignment: .bottom) {
            if let toast {
                Text(toast).font(Theme.bodyMedium).foregroundStyle(.black)
                    .padding(.horizontal, 16).padding(.vertical, 10).background(Color.white, in: Capsule())
                    .padding(.bottom, 120).transition(.opacity)
            }
        }
    }

    private var background: Color {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(tint.color).getRed(&r, green: &g, blue: &b, alpha: &a)
        return Color(red: r * 0.55, green: g * 0.55, blue: b * 0.55)
    }

    private func load() async {
        do {
            let p = try await InnerTube.shared.artist(browseId)
            page = p
            tint.update(Self.square(p.thumbnail))
        } catch {
            AppLog.w("Artist", "Error: \(error)")
            failed = true
        }
    }

    private func show(_ text: String) {
        withAnimation { toast = text }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { withAnimation { if toast == text { toast = nil } } }
    }

    private func start(_ endpoint: InnerTube.WatchEndpoint?, title: String) {
        guard let endpoint else { show("Erro"); return }
        Task {
            do {
                let tracks = try await InnerTube.shared.watchQueue(endpoint)
                if tracks.isEmpty { show("Erro") } else { player.play(tracks, title: title) }
            } catch { show("Erro") }
        }
    }

    // MARK: Content

    private func content(_ p: InnerTube.ArtistPage) -> some View {
        ZStack(alignment: .top) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    header(p)
                        .onAppear { withAnimation { headerVisible = true } }
                        .onDisappear { withAnimation { headerVisible = false } }
                    actions(p).padding(.horizontal, 32).padding(.vertical, 8).offset(y: -36).padding(.bottom, -36)
                    sections(p)
                    Text("Fim da página").font(Theme.bodySmall).foregroundStyle(Theme.body)
                        .frame(maxWidth: .infinity).padding(.top, 24)
                    Color.clear.frame(height: 160)
                }
            }
            .ignoresSafeArea(edges: .top)
            if let ids = selection {
                selectionBar(p, ids).transition(.move(edge: .top).combined(with: .opacity))
            } else if !headerVisible {
                HStack(spacing: 8) {
                    Button { dismiss() } label: {
                        Image(systemName: "chevron.left").font(.system(size: 20, weight: .semibold)).foregroundStyle(.white).frame(width: 32, height: 32)
                    }
                    Text(name).font(Theme.titleMedium).foregroundStyle(.white).lineLimit(1)
                    Spacer()
                }
                .padding(.horizontal, 5).padding(.vertical, 10)
                .background(background.opacity(0.55).background(.ultraThinMaterial).ignoresSafeArea(edges: .top))
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
    }

    private func header(_ p: InnerTube.ArtistPage) -> some View {
        let width = UIScreen.main.bounds.width
        let url = Self.square(p.thumbnail)
        let meta = [p.subscribers, p.views].compactMap { $0?.isEmpty == false ? $0 : nil }.joined(separator: " · ")
        return ZStack(alignment: .bottom) {
            Color.black
            AsyncImage(url: url, transaction: Transaction(animation: .easeInOut(duration: 0.55))) { phase in
                if let image = phase.image { image.resizable().scaledToFill() } else { Color.black }
            }
            .frame(width: width, height: width).clipped()
            // The blurred copy that takes over at the bottom 200 pt (DstIn gradient mask).
            AsyncImage(url: url) { phase in
                if let image = phase.image { image.resizable().scaledToFill() } else { Color.clear }
            }
            .frame(width: width, height: width).clipped().blur(radius: 32)
            .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .clear, location: max(0, 1 - 200 / width)), .init(color: .black, location: 1)], startPoint: .top, endPoint: .bottom))
            Color.black.opacity(0.05)
            LinearGradient(colors: [.clear, background.opacity(0.6), background], startPoint: .top, endPoint: .bottom)
                .frame(height: width * 0.7)
            VStack(spacing: 4) {
                Text(name).font(Theme.poppins(22, .bold)).foregroundStyle(.white).lineLimit(2).multilineTextAlignment(.center)
                if !meta.isEmpty {
                    Text(meta).font(Theme.bodyMedium).foregroundStyle(Color.white.opacity(0xC4 / 255.0)).multilineTextAlignment(.center)
                }
            }
            .padding(.horizontal, 20).padding(.bottom, 16).offset(y: -36)
        }
        .frame(width: width, height: width)
        .overlay(alignment: .top) {
            HStack {
                Button { dismiss() } label: {
                    Image(systemName: "chevron.left").font(.system(size: 20, weight: .semibold)).foregroundStyle(.white)
                        .frame(width: 48, height: 48).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24))
                }
                Spacer()
                ShareLink(item: URL(string: "https://music.youtube.com/channel/\(browseId)")!) {
                    Image(systemName: "square.and.arrow.up").font(.system(size: 20)).foregroundStyle(.white).frame(width: 48, height: 48)
                }
                .frame(height: 48).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24))
            }
            .padding(.horizontal, 12)
            .padding(.top, (UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first?.safeAreaInsets.top ?? 47) + 4)
        }
    }

    /// Radio (outlined) · Shuffle (filled, bigger) · Follow (outlined, filled once followed).
    private func actions(_ p: InnerTube.ArtistPage) -> some View {
        let followed = releases.isFollowed(browseId)
        return HStack(spacing: 12) {
            Button { start(p.radio, title: "\(name) Rádio") } label: {
                Image(systemName: "dot.radiowaves.left.and.right").font(.system(size: 20)).foregroundStyle(.white)
                    .frame(width: 48, height: 48).overlay(Circle().stroke(Color.white, lineWidth: 1.5))
            }
            Button { start(p.shuffle, title: name) } label: {
                Image(icon: "shuffle").font(.system(size: 26)).foregroundStyle(background)
                    .frame(width: 64, height: 64).background(Color.white, in: Circle())
            }
            Button {
                guard browseId.hasPrefix("UC") else { return }
                releases.toggleFollow(channelId: browseId, name: name, thumbnail: p.thumbnail)
            } label: {
                Image(systemName: followed ? "checkmark" : "person.badge.plus").font(.system(size: 20))
                    .foregroundStyle(followed ? background : .white)
                    .frame(width: 48, height: 48).background(followed ? Color.white : Color.clear, in: Circle())
                    .overlay(Circle().stroke(Color.white, lineWidth: 1.5))
            }
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private func sections(_ p: InnerTube.ArtistPage) -> some View {
        let liked = likedByArtist
        if !liked.isEmpty {
            sectionTitle("Músicas curtidas", more: nil)
            NavigationLink { ArtistLikedView(artist: name, thumbnail: Self.square(p.thumbnail)) } label: {
                HStack(spacing: 12) {
                    AsyncImage(url: Self.square(p.thumbnail)) { $0.resizable().scaledToFill() } placeholder: { Theme.surfaceHigh }
                        .frame(width: 48, height: 48).clipShape(Circle())
                        .overlay(alignment: .bottomTrailing) {
                            Image(systemName: "heart.fill").font(.system(size: 11)).foregroundStyle(Color(red: 0xD1 / 255.0, green: 0, blue: 0))
                                .frame(width: 20, height: 20).background(Color.black, in: Circle())
                        }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(liked.count) \(liked.count == 1 ? "música" : "músicas")").font(Theme.poppins(14, .medium)).foregroundStyle(.white).lineLimit(1)
                        Text("De \(name)").font(Theme.bodySmall).foregroundStyle(Color.white.opacity(0xC4 / 255.0)).lineLimit(1)
                    }
                    Spacer()
                }
                .padding(.horizontal, 20).padding(.vertical, 8).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        if !p.songs.isEmpty {
            sectionTitle("Populares", more: p.songsPlaylistId.map { id -> () -> AnyView in { AnyView(PlaylistView(playlistId: id)) } })
            ForEach(Array(p.songs.enumerated()), id: \.offset) { _, track in songRow(p, track) }
        }
        ForEach(p.shelves) { shelf in
            sectionTitle(shelf.title, more: moreBuilder(shelf))
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 12) {
                    let songs = shelf.items.compactMap { if case let .song(t) = $0 { return t } else { return nil } }
                    ForEach(shelf.items) { item in
                        switch item {
                        case let .song(track):
                            Button { player.play(songs, startAt: songs.firstIndex(of: track) ?? 0, title: name + " " + shelf.title) } label: {
                                Tile(url: track.artworkLarge ?? track.thumbnail, title: track.title, subtitle: track.artist)
                            }
                            .buttonStyle(.plain)
                            .contextMenu { TrackMenuItems(track: track) }
                        case let .collection(c):
                            NavigationLink { CollectionDestination(collection: c) } label: { Tile(url: c.thumbnail, title: c.title, subtitle: c.subtitle) }
                                .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.horizontal, 20)
            }
        }
        sectionTitle("Descrição", more: nil).padding(.top, 20)
        descriptionCard(p.description.flatMap { $0.isEmpty ? nil : $0 } ?? "Sem descrição")
    }

    private func moreBuilder(_ shelf: InnerTube.Shelf) -> (() -> AnyView)? {
        guard let more = shelf.more else { return nil }
        return { AnyView(MoreDestination(more: more, title: shelf.title)) }
    }

    private func sectionTitle(_ title: String, more: (() -> AnyView)?) -> some View {
        HStack {
            Text(title).font(Theme.poppins(12, .medium)).foregroundStyle(.white)
            Spacer()
            if let more {
                NavigationLink { more() } label: { Text("Mais").font(Theme.bodySmall).foregroundStyle(.white).padding(.vertical, 12) }
            }
        }
        .frame(minHeight: 44)
        .padding(.horizontal, 20)
    }

    private func songRow(_ p: InnerTube.ArtistPage, _ track: Track) -> some View {
        let selected = selection?.contains(track.id) == true
        return HStack(spacing: 8) {
            if selection != nil {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle").font(.system(size: 22))
                    .foregroundStyle(selected ? Theme.seed : Theme.body)
            }
            TrackRowContent(track: track, highlighted: player.current?.id == track.id)
            if selection == nil {
                Button { menuTrack = track } label: {
                    Image(systemName: "ellipsis").font(.system(size: 18)).foregroundStyle(.white).frame(width: 36, height: 36)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 6)
        .contentShape(Rectangle())
        .onTapGesture {
            if var s = selection {
                if selected { s.remove(track.id) } else { s.insert(track.id) }
                selection = s.isEmpty ? nil : s
            } else {
                // SONG_CLICK with an RDAMVM radio queue: the song, then its radio.
                player.play([track], title: "\"\(name)\" Populares")
            }
        }
        .onLongPressGesture { if selection == nil { withAnimation { selection = [track.id] } } }
    }

    private func selectionBar(_ p: InnerTube.ArtistPage, _ ids: Set<String>) -> some View {
        HStack(spacing: 12) {
            Button { withAnimation { selection = nil } } label: { Image(icon: "xmark").foregroundStyle(.white).frame(width: 32, height: 32) }
            Text("\(ids.count) selecionadas").font(Theme.poppins(16, .medium)).foregroundStyle(.white)
            Spacer()
            Button {
                let all = Set(p.songs.map(\.id))
                withAnimation { selection = ids == all ? nil : all }
            } label: { Image(systemName: "checklist").foregroundStyle(.white).frame(width: 32, height: 32) }
            Button { showSelectionActions = true } label: { Image(icon: "ellipsis").foregroundStyle(.white).frame(width: 32, height: 32) }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(background.opacity(0.55).background(.ultraThinMaterial).ignoresSafeArea(edges: .top))
    }

    private var selectionSheet: some View {
        let chosen = (page?.songs ?? []).filter { selection?.contains($0.id) == true }
        return VStack(alignment: .leading, spacing: 0) {
            sheetButton("forward.end.fill", "Tocar a seguir") { chosen.reversed().forEach(player.playNext); done() }
            sheetButton("list.bullet", "Adicionar à fila") { chosen.forEach(player.addToQueue); done() }
            sheetButton("text.badge.plus", "Adicionar à playlist") { showSelectionActions = false; addingSelection = true }
            sheetButton("arrow.down.circle", "Baixar") { downloads.downloadAll(chosen); done() }
            sheetButton("heart", "Adicionar aos favoritos") { chosen.filter { !library.isFavorite($0) }.forEach(library.toggleFavorite); done() }
        }
        .padding(.horizontal, 24).padding(.top, 20)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Theme.surface)
    }

    private func done() { showSelectionActions = false; withAnimation { selection = nil } }

    private func sheetButton(_ icon: String, _ text: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(text, systemImage: icon).font(Theme.poppins(16, .medium)).foregroundStyle(.white)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 14)
        }
    }

    /// The description card: the page colour at half brightness, five lines until tapped.
    private func descriptionCard(_ text: String) -> some View {
        var attributed = AttributedString(text)
        if let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) {
            for match in detector.matches(in: text, range: NSRange(location: 0, length: (text as NSString).length)) {
                guard let url = match.url, let range = Range(match.range, in: text),
                      let lower = AttributedString.Index(range.lowerBound, within: attributed),
                      let upper = AttributedString.Index(range.upperBound, within: attributed) else { continue }
                attributed[lower ..< upper].link = url
                attributed[lower ..< upper].foregroundColor = Theme.seed
            }
        }
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(tint.color).getRed(&r, green: &g, blue: &b, alpha: &a)
        return VStack(alignment: .leading, spacing: 4) {
            Text(attributed).font(Theme.bodyMedium).foregroundStyle(Theme.body).lineLimit(expanded ? nil : 5)
            Text(expanded ? "Menos" : "Mais").font(Theme.poppins(14, .bold)).foregroundStyle(.white)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(red: r * 0.5, green: g * 0.5, blue: b * 0.5), in: RoundedRectangle(cornerRadius: 8))
        .padding(.horizontal, 20)
        .onTapGesture { withAnimation { expanded.toggle() } }
    }
}

/// LibraryDynamicPlaylistScreen for ArtistLiked: the liked songs credited to one artist, with play,
/// shuffle and download.
struct ArtistLikedView: View {
    @EnvironmentObject private var player: PlayerEngine
    @ObservedObject private var library = Library.shared
    let artist: String
    let thumbnail: URL?

    private var tracks: [Track] {
        let n = artist.lowercased()
        return library.favorites.filter { $0.artist.lowercased().components(separatedBy: CharacterSet(charactersIn: ",&")).map { $0.trimmingCharacters(in: .whitespaces) }.contains(n) || $0.artist.lowercased() == n }
    }

    var body: some View {
        List {
            HStack(spacing: 12) {
                Button { player.play(tracks.shuffled(), title: "Músicas curtidas de \(artist)") } label: {
                    Image(icon: "shuffle").font(.system(size: 22)).foregroundStyle(.white).frame(width: 48, height: 48).background(Color.white.opacity(0.12), in: Circle())
                }
                .buttonStyle(.plain)
                Button { player.play(tracks, title: "Músicas curtidas de \(artist)") } label: {
                    Label("Play", systemImage: "play.fill").font(Theme.poppins(14, .medium)).foregroundStyle(.black)
                        .padding(.horizontal, 20).frame(height: 48).background(Color.white, in: Capsule())
                }
                .buttonStyle(.plain)
                Button { Downloads.shared.downloadAll(tracks) } label: {
                    Image(icon: "arrow.down.circle").font(.system(size: 22)).foregroundStyle(.white).frame(width: 48, height: 48).background(Color.white.opacity(0.12), in: Circle())
                }
                .buttonStyle(.plain)
            }
            .frame(maxWidth: .infinity)
            .listRowBackground(Theme.background)
            ForEach(Array(tracks.enumerated()), id: \.element.id) { index, track in
                Button { player.play(tracks, startAt: index, title: "Músicas curtidas de \(artist)") } label: {
                    TrackRow(track: track, highlighted: player.current?.id == track.id)
                }
                .buttonStyle(.plain)
                .listRowBackground(Theme.background)
            }
        }
        .listStyle(.plain).scrollContentBackground(.hidden).background(Theme.background)
        .navigationTitle("Músicas curtidas")
    }
}

/// MoreAlbumsScreen.kt: every album, or every single/EP, of an artist in an adaptive grid
/// (as many 170-wide columns as fit), the artist's name as the title.
struct MoreAlbumsView: View {
    let browseId: String
    let params: String
    @State private var title = ""
    @State private var items: [InnerTube.Collection]?
    @State private var failed = false

    var body: some View {
        Group {
            if let items {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 10)], spacing: 10) {
                        ForEach(items, id: \.browseId) { c in
                            NavigationLink { CollectionDestination(collection: c) } label: { Tile(url: c.thumbnail, title: c.title, subtitle: c.subtitle) }
                                .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 10).padding(.top, 10)
                    Color.clear.frame(height: 160)
                }
            } else if failed {
                Text("Erro").foregroundStyle(Theme.body)
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            guard items == nil else { return }
            do {
                let page = try await InnerTube.shared.discography(browseId: browseId, params: params)
                if page.items.isEmpty { failed = true } else { title = page.title; items = page.items }
            } catch {
                AppLog.e("MoreAlbums", "discography \(browseId) failed", error)
                failed = true
            }
        }
    }
}
