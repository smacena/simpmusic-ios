import SwiftUI

/// Opens a YouTube Music page from a card: an artist channel, a podcast show (MPSP…), or an
/// album/playlist — the same routing the original does by page type.
struct CollectionDestination: View {
    let collection: InnerTube.Collection

    var body: some View {
        if collection.browseId.hasPrefix("UC") {
            ArtistView(browseId: collection.browseId, fallbackName: collection.title)
        } else if collection.browseId.hasPrefix("MPSP") {
            PodcastView(browseId: collection.browseId)
        } else if collection.browseId.hasPrefix("MPRE") {
            AlbumView(browseId: collection.browseId, fallback: collection)
        } else {
            PlaylistView(playlistId: collection.browseId, fallback: collection)
        }
    }
}

/// PodcastsScreen.kt: artwork-tinted 260 pt gradient under a black scrim, 250 pt cover, title,
/// author avatar + name (opens the artist), "Podcasts", Play · Heart … Shuffle · Share, a
/// three-line description that expands, "N tracks", then every episode (PodcastEpisodeFullWidthItem)
/// with its ⋯ menu; a title bar fades in once the header scrolls away.
struct PodcastView: View {
    @EnvironmentObject private var player: PlayerEngine
    @ObservedObject private var library = Library.shared
    @StateObject private var tint = ArtworkColor()
    @Environment(\.dismiss) private var dismiss
    let browseId: String

    @State private var page: InnerTube.PodcastPage?
    @State private var failed = false
    @State private var expanded = false
    @State private var headerVisible = true
    @State private var menuTrack: Track?

    var body: some View {
        Group {
            if let page {
                content(page)
            } else if failed {
                VStack(spacing: 12) {
                    Text("Não foi possível abrir o podcast.").font(Theme.bodyMedium).foregroundStyle(Theme.body)
                    Button("Tentar de novo") { failed = false; Task { await load() } }.foregroundStyle(.white)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ProgressView().tint(.white).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Color.black)
        .navigationBarBackButtonHidden(true)
        .toolbar(.hidden, for: .navigationBar)
        .task { if page == nil { await load() } }
        .sheet(item: $menuTrack) { track in
            List { TrackMenuItems(track: track) }
                .presentationDetents([.medium])
        }
    }

    private func load() async {
        do {
            let p = try await InnerTube.shared.podcastPage(browseId)
            page = p
            tint.update(p.thumbnail)
        } catch {
            AppLog.w("Podcast", "Error: \(error)")
            failed = true
        }
    }

    private func saved(_ p: InnerTube.PodcastPage) -> Library.SavedPodcast {
        Library.SavedPodcast(browseId: p.browseId, title: p.title, author: p.authorName, thumbnail: p.thumbnail)
    }

    private func content(_ p: InnerTube.PodcastPage) -> some View {
        ZStack(alignment: .top) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    header(p)
                        .onAppear { withAnimation { headerVisible = true } }
                        .onDisappear { withAnimation { headerVisible = false } }
                    ForEach(Array(p.episodes.enumerated()), id: \.offset) { index, episode in
                        PodcastEpisodeRow(episode: episode, highlighted: player.current?.id == episode.id) {
                            menuTrack = p.track(episode)
                        }
                        .onTapGesture { player.play(p.tracks, startAt: index, title: p.title) }
                    }
                    Color.clear.frame(height: 160)
                }
            }
            if !headerVisible {
                HStack(spacing: 8) {
                    Button { dismiss() } label: {
                        Image(systemName: "chevron.left").font(.system(size: 20, weight: .semibold)).foregroundStyle(.white).frame(width: 32, height: 32)
                    }
                    Text(p.title).font(Theme.titleMedium).foregroundStyle(.white).lineLimit(1)
                    Spacer()
                }
                .padding(.horizontal, 5)
                .padding(.vertical, 10)
                .background(LinearGradient(colors: [tint.color, .black], startPoint: .leading, endPoint: .trailing).ignoresSafeArea(edges: .top))
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
    }

    private func header(_ p: InnerTube.PodcastPage) -> some View {
        ZStack(alignment: .top) {
            ZStack(alignment: .bottom) {
                RoundedRectangle(cornerRadius: 8)
                    .fill(LinearGradient(colors: [tint.color, .black], startPoint: UnitPoint(x: 0.3, y: 0), endPoint: UnitPoint(x: 0.7, y: 1)))
                    .frame(height: 260)
                LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 180)
            }
            .ignoresSafeArea(edges: .top)
            VStack(alignment: .leading, spacing: 0) {
                Button { dismiss() } label: {
                    Image(systemName: "chevron.left").font(.system(size: 20, weight: .semibold)).foregroundStyle(.white).frame(width: 40, height: 40)
                }
                .padding(12)
                AsyncImage(url: p.thumbnail) { $0.resizable().scaledToFit() } placeholder: { Theme.surfaceHigh.aspectRatio(1, contentMode: .fit) }
                    .frame(height: 250)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .frame(maxWidth: .infinity)
                VStack(alignment: .leading, spacing: 0) {
                    Text(p.title).font(Theme.poppins(25, .bold)).foregroundStyle(.white).lineLimit(2).padding(.top, 25)
                    HStack(spacing: 8) {
                        AsyncImage(url: p.authorThumbnail) { $0.resizable().scaledToFill() } placeholder: { Theme.surfaceHigh }
                            .frame(width: 25, height: 25).clipShape(Circle())
                        Button {
                            if let id = p.authorId, !id.isEmpty { ArtistRouter.shared.target = .init(id: id, name: p.authorName) }
                        } label: {
                            Text(p.authorName).font(Theme.labelSmall).foregroundStyle(.white)
                        }
                    }
                    .padding(.top, 8)
                    Text("Podcasts").font(Theme.bodyMedium).foregroundStyle(Theme.body).padding(.vertical, 8)
                    HStack(spacing: 5) {
                        Button { player.play(p.tracks, title: p.title) } label: {
                            Image(systemName: "play.circle.fill").resizable().frame(width: 36, height: 36).foregroundStyle(.white)
                        }
                        Button { library.toggleFavoritePodcast(saved(p)) } label: {
                            Image(icon: library.isFavoritePodcast(p.browseId) ? "heart.fill" : "heart")
                                .font(.system(size: 26)).foregroundStyle(.white).frame(width: 36, height: 36)
                        }
                        Spacer()
                        Button {
                            guard !p.episodes.isEmpty else { return }
                            var list = p.tracks
                            let first = list.remove(at: Int.random(in: 0 ..< list.count))
                            player.play([first] + list.shuffled(), title: p.title)
                        } label: {
                            Image(icon: "shuffle").font(.system(size: 26)).foregroundStyle(.white).frame(width: 36, height: 36)
                        }
                        ShareLink(item: URL(string: "https://music.youtube.com/playlist?list=\(p.browseId)")!) {
                            Image(icon: "square.and.arrow.up").font(.system(size: 24)).foregroundStyle(.white).frame(width: 36, height: 36)
                        }
                    }
                    descriptionView(p.description ?? "Sem descrição").padding(.top, 8)
                    Text("\(p.episodes.count) faixas").font(Theme.bodyMedium).foregroundStyle(.white).padding(.vertical, 8)
                }
                .padding(.horizontal, 32)
            }
        }
    }

    /// DescriptionView(limitLine = 3): links open in the browser; tap toggles the full text.
    private func descriptionView(_ text: String) -> some View {
        var attributed = AttributedString(text)
        if let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) {
            let ns = text as NSString
            for match in detector.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                guard let url = match.url, let range = Range(match.range, in: text),
                      let lower = AttributedString.Index(range.lowerBound, within: attributed),
                      let upper = AttributedString.Index(range.upperBound, within: attributed) else { continue }
                attributed[lower ..< upper].link = url
                attributed[lower ..< upper].foregroundColor = Theme.seed
            }
        }
        return VStack(alignment: .leading, spacing: 4) {
            Text(attributed).font(Theme.bodyMedium).foregroundStyle(Theme.body).lineLimit(expanded ? nil : 3)
            Text(expanded ? "Menos" : "Mais").font(Theme.poppins(14, .bold)).foregroundStyle(.white)
        }
        .onTapGesture { withAnimation { expanded.toggle() } }
    }
}

/// PodcastEpisodeFullWidthItem: 50 pt artwork, title, "date • duration", one line of the
/// episode description, and the ⋯ button.
struct PodcastEpisodeRow: View {
    let episode: InnerTube.PodcastEpisode
    var highlighted = false
    let onMore: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            AsyncImage(url: episode.thumbnail) { $0.resizable().scaledToFill() } placeholder: { Theme.surfaceHigh }
                .frame(width: 50, height: 50).clipped()
                .padding(.leading, 10)
            VStack(alignment: .leading, spacing: 1) {
                Text(episode.title).font(Theme.poppins(14, .medium)).foregroundStyle(highlighted ? Theme.seed : .white).lineLimit(1)
                Text(episode.createdDay + (episode.duration.isEmpty ? "" : " • \(episode.duration)"))
                    .font(Theme.bodyMedium).foregroundStyle(Theme.body).lineLimit(1)
                if !episode.description.isEmpty {
                    Text(episode.description).font(Theme.bodyMedium).foregroundStyle(Theme.body).lineLimit(1)
                }
            }
            .padding(.leading, 20).padding(.trailing, 10)
            Spacer(minLength: 0)
            Button(action: onMore) {
                Image(icon: "ellipsis").font(.system(size: 20)).foregroundStyle(.white).frame(width: 40, height: 40)
            }
            .buttonStyle(.plain)
        }
        .padding(.vertical, 10).padding(.horizontal, 15)
        .contentShape(Rectangle())
    }
}

/// Library → "Podcasts favoritos" (LibraryChipType.FAVORITE_PODCAST).
struct FavoritePodcastsView: View {
    @ObservedObject private var library = Library.shared

    var body: some View {
        List {
            if library.podcasts.isEmpty {
                Text("Nenhum podcast favorito ainda. Toque no coração de um podcast para guardá-lo aqui.")
                    .font(Theme.bodyMedium).foregroundStyle(Theme.body).listRowBackground(Theme.background)
            }
            ForEach(library.podcasts) { podcast in
                NavigationLink { PodcastView(browseId: podcast.browseId) } label: {
                    HStack(spacing: 12) {
                        AsyncImage(url: podcast.thumbnail) { $0.resizable().scaledToFill() } placeholder: { Theme.surfaceHigh }
                            .frame(width: 56, height: 56).clipShape(RoundedRectangle(cornerRadius: 6))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(podcast.title).font(Theme.poppins(16, .medium)).foregroundStyle(.white).lineLimit(1)
                            Text(podcast.author).font(Theme.bodyMedium).foregroundStyle(Theme.body).lineLimit(1)
                        }
                    }
                }
                .listRowBackground(Theme.background)
                .swipeActions { Button("Remover", role: .destructive) { library.toggleFavoritePodcast(podcast) } }
            }
        }
        .listStyle(.plain).scrollContentBackground(.hidden).background(Theme.background)
        .navigationTitle("Podcasts favoritos")
    }
}
