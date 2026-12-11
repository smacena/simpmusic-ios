import SwiftUI

/// AlbumScreen.kt: the cover fills the top half of the screen under a scrim that melts into the
/// artwork's muted colour; glass back button, heart + ⋯ pill; title, artist (opens the artist),
/// "Album • year" over the art; Shuffle · Play/Pause · Download; description with links;
/// "N tracks  length"; the tracks with dividers (⋯ menu, long press selects); "Other version"
/// carousel; a blurred title bar fades in once the header scrolls away.
struct AlbumView: View {
    @EnvironmentObject private var player: PlayerEngine
    @ObservedObject private var library = Library.shared
    @ObservedObject private var downloads = Downloads.shared
    @StateObject private var tint = ArtworkColor()
    @Environment(\.dismiss) private var dismiss
    let browseId: String
    var fallback: InnerTube.Collection?

    @State private var page: InnerTube.AlbumPage?
    @State private var failed = false
    @State private var expanded = false
    @State private var headerVisible = true
    @State private var menuTrack: Track?
    @State private var showSheet = false
    @State private var selection: Set<String>?
    @State private var showSelectionActions = false
    @State private var addingSelection = false
    @State private var toast: String?

    var body: some View {
        Group {
            if let page {
                content(page)
            } else if failed {
                VStack(spacing: 12) {
                    Text("Não foi possível abrir o álbum.").font(Theme.bodyMedium).foregroundStyle(Theme.body)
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
        .sheet(isPresented: $showSheet) { albumSheet.presentationDetents([.height(200)]) }
        .sheet(isPresented: $showSelectionActions) { selectionSheet.presentationDetents([.medium]) }
        .sheet(isPresented: $addingSelection) {
            if let ids = selection, let page { AddToPlaylistSheet(tracks: page.tracks.filter { ids.contains($0.id) }) }
        }
        .overlay(alignment: .bottom) {
            if let toast {
                Text(toast).font(Theme.bodyMedium).foregroundStyle(.black)
                    .padding(.horizontal, 16).padding(.vertical, 10).background(Color.white, in: Capsule())
                    .padding(.bottom, 120).transition(.opacity)
            }
        }
    }

    /// mutedPaletteBg: the artwork's colour over black.
    private var background: Color {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(tint.color).getRed(&r, green: &g, blue: &b, alpha: &a)
        return Color(red: r * 0.55, green: g * 0.55, blue: b * 0.55)
    }

    private func load() async {
        do {
            let p = try await InnerTube.shared.albumPage(browseId)
            page = p
            tint.update(p.thumbnail ?? fallback?.thumbnail)
        } catch {
            AppLog.w("Album", "Error: \(error)")
            failed = true
        }
    }

    private func title(_ p: InnerTube.AlbumPage) -> String { p.title.isEmpty ? (fallback?.title ?? "") : p.title }

    private func show(_ text: String) {
        withAnimation { toast = text }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { withAnimation { if toast == text { toast = nil } } }
    }

    // MARK: Content

    private func content(_ p: InnerTube.AlbumPage) -> some View {
        ZStack(alignment: .top) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    header(p)
                        .onAppear { withAnimation { headerVisible = true } }
                        .onDisappear { withAnimation { headerVisible = false } }
                    actions(p).frame(maxWidth: .infinity).padding(.horizontal, 32).padding(.vertical, 8)
                    VStack(alignment: .leading, spacing: 0) {
                        descriptionView(p.description.flatMap { $0.isEmpty ? nil : $0 } ?? "Sem descrição").padding(.vertical, 8)
                        Text(LocalPlaylistView.lengthText(p.tracks)).font(Theme.bodyMedium).foregroundStyle(.white).padding(.vertical, 8)
                    }
                    .padding(.horizontal, 32)
                    ForEach(Array(p.tracks.enumerated()), id: \.offset) { index, track in
                        row(p, index: index, track: track)
                        if index < p.tracks.count - 1 {
                            Rectangle().fill(Color.white.opacity(0.12)).frame(height: 0.5).padding(.leading, 72).padding(.trailing, 16)
                        }
                    }
                    if !p.otherVersions.isEmpty {
                        Text("Outra versão").font(Theme.poppins(12, .medium)).foregroundStyle(.white)
                            .padding(.horizontal, 24).padding(.vertical, 8).padding(.top, 10)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(alignment: .top, spacing: 12) {
                                ForEach(p.otherVersions, id: \.browseId) { other in
                                    NavigationLink { AlbumView(browseId: other.browseId, fallback: other) } label: {
                                        VStack(alignment: .leading, spacing: 6) {
                                            AsyncImage(url: other.thumbnail) { $0.resizable().scaledToFill() } placeholder: { Theme.surfaceHigh }
                                                .frame(width: 180, height: 180).clipShape(RoundedRectangle(cornerRadius: 8))
                                            Text(other.title).font(Theme.titleMedium).foregroundStyle(.white).lineLimit(1)
                                            Text(other.subtitle).font(Theme.bodyMedium).foregroundStyle(Theme.body).lineLimit(1)
                                        }
                                        .frame(width: 180)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal, 12)
                        }
                    }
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
                    Text(title(p)).font(Theme.titleMedium).foregroundStyle(.white).lineLimit(1)
                    Spacer()
                }
                .padding(.horizontal, 5).padding(.vertical, 10)
                .background(background.opacity(0.55).background(.ultraThinMaterial).ignoresSafeArea(edges: .top))
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
    }

    // MARK: Header (portrait: half the screen height)

    private func header(_ p: InnerTube.AlbumPage) -> some View {
        let height = UIScreen.main.bounds.height / 2
        let liked = library.isLikedAlbum(browseId)
        return ZStack(alignment: .bottom) {
            Color.black
            AsyncImage(url: p.thumbnail ?? fallback?.thumbnail, transaction: Transaction(animation: .easeInOut(duration: 0.55))) { phase in
                if let image = phase.image { image.resizable().scaledToFill() } else { Color.black }
            }
            .frame(width: UIScreen.main.bounds.width, height: height).clipped()
            LinearGradient(colors: [.clear, background.opacity(0.6), background], startPoint: .top, endPoint: .bottom)
                .frame(height: UIScreen.main.bounds.height * 0.35)
            VStack(spacing: 0) {
                Text(title(p)).font(Theme.poppins(22, .bold)).foregroundStyle(.white).lineLimit(2).multilineTextAlignment(.center)
                Button {
                    if let id = p.artistId, !id.isEmpty { ArtistRouter.shared.target = .init(id: id, name: p.artistName) } else { ArtistRouter.shared.open(name: p.artistName) }
                } label: {
                    Text(p.artistName).font(Theme.poppins(14, .medium)).foregroundStyle(.white).lineLimit(1)
                }
                .padding(.top, 4)
                Text([p.year, "Álbum"].filter { !$0.isEmpty }.joined(separator: " • "))
                    .font(Theme.bodyMedium).foregroundStyle(Color.white.opacity(0xC4 / 255.0)).padding(.top, 2)
            }
            .padding(.horizontal, 20).padding(.bottom, 16)
        }
        .frame(height: height)
        .overlay(alignment: .top) {
            HStack {
                Button { dismiss() } label: {
                    Image(systemName: "chevron.left").font(.system(size: 20, weight: .semibold)).foregroundStyle(.white)
                        .frame(width: 48, height: 48).background(.ultraThinMaterial, in: Circle())
                }
                Spacer()
                HStack(spacing: 0) {
                    Button {
                        library.toggleLikedAlbum(.init(browseId: browseId, title: title(p), artist: p.artistName, thumbnail: p.thumbnail))
                    } label: {
                        Image(icon: liked ? "heart.fill" : "heart").font(.system(size: 24))
                            .foregroundStyle(liked ? Color.red : .white).frame(width: 48, height: 48)
                    }
                    Button { showSheet = true } label: {
                        Image(systemName: "ellipsis").rotationEffect(.degrees(90)).font(.system(size: 20, weight: .semibold)).foregroundStyle(.white).frame(width: 48, height: 48)
                    }
                }
                .frame(height: 48).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24))
            }
            .padding(.horizontal, 12)
            .padding(.top, (UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first?.safeAreaInsets.top ?? 47) + 12)
        }
    }

    private func actions(_ p: InnerTube.AlbumPage) -> some View {
        let downloaded = !p.tracks.isEmpty && p.tracks.allSatisfy { t in library.downloaded.contains { $0.id == t.id } }
        let downloading = p.tracks.contains { downloads.inProgress.contains($0.id) }
        let playingThis = player.queueTitle == title(p) && player.isPlaying
        return HStack(spacing: 12) {
            Button { if !p.tracks.isEmpty { player.play(p.tracks.shuffled(), title: title(p)) } } label: {
                Image(icon: "shuffle").font(.system(size: 22)).foregroundStyle(.white)
                    .frame(width: 48, height: 48).background(Color.white.opacity(0.12), in: Circle())
            }
            Button {
                if playingThis { player.togglePlayPause() } else if !p.tracks.isEmpty { player.play(p.tracks, title: title(p)) }
            } label: {
                HStack(spacing: 4) {
                    Image(icon: playingThis ? "pause.fill" : "play.fill").font(.system(size: 22))
                    Text(playingThis ? "Pause" : "Play").font(Theme.poppins(14, .medium))
                }
                .foregroundStyle(.black).padding(.horizontal, 20).frame(minWidth: 110).frame(height: 48).background(Color.white, in: Capsule())
            }
            Group {
                if downloading {
                    Button { show("Baixando") } label: { ProgressView().tint(.white).frame(width: 28, height: 28) }
                } else if downloaded {
                    Button { show("Baixado") } label: {
                        Image(systemName: "checkmark.circle.fill").font(.system(size: 22)).foregroundStyle(Color(red: 0, green: 0xA0 / 255.0, blue: 0xCB / 255.0))
                    }
                } else {
                    Button { downloads.downloadAll(p.tracks) } label: {
                        Image(icon: "arrow.down.circle").font(.system(size: 22)).foregroundStyle(.white)
                    }
                }
            }
            .frame(width: 48, height: 48).background(Color.white.opacity(0.12), in: Circle())
        }
    }

    private func row(_ p: InnerTube.AlbumPage, index: Int, track: Track) -> some View {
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
                player.play(p.tracks, startAt: index, title: title(p))
            }
        }
        .onLongPressGesture { if selection == nil { withAnimation { selection = [track.id] } } }
    }

    private func selectionBar(_ p: InnerTube.AlbumPage, _ ids: Set<String>) -> some View {
        HStack(spacing: 12) {
            Button { withAnimation { selection = nil } } label: { Image(icon: "xmark").foregroundStyle(.white).frame(width: 32, height: 32) }
            Text("\(ids.count) selecionadas").font(Theme.poppins(16, .medium)).foregroundStyle(.white)
            Spacer()
            Button {
                let all = Set(p.tracks.map(\.id))
                withAnimation { selection = ids == all ? nil : all }
            } label: { Image(systemName: "checklist").foregroundStyle(.white).frame(width: 32, height: 32) }
            Button { showSelectionActions = true } label: { Image(icon: "ellipsis").foregroundStyle(.white).frame(width: 32, height: 32) }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(background.opacity(0.55).background(.ultraThinMaterial).ignoresSafeArea(edges: .top))
    }

    // MARK: Sheets

    /// PlaylistBottomSheet for an album: add to queue, share.
    private var albumSheet: some View {
        let shareId = page?.audioPlaylistId.flatMap { $0.isEmpty ? nil : $0 } ?? browseId
        return VStack(alignment: .leading, spacing: 0) {
            sheetButton("list.bullet", "Adicionar à fila") {
                page?.tracks.forEach(player.addToQueue); showSheet = false; show("Adicionado à fila")
            }
            ShareLink(item: URL(string: "https://music.youtube.com/playlist?list=\(shareId.replacingOccurrences(of: "VL", with: ""))")!) {
                Label("Compartilhar", systemImage: "square.and.arrow.up").font(Theme.poppins(16, .medium)).foregroundStyle(.white)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 14)
            }
        }
        .padding(.horizontal, 24).padding(.top, 20)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Theme.surface)
    }

    private var selectionSheet: some View {
        let chosen = (page?.tracks ?? []).filter { selection?.contains($0.id) == true }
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

    /// DescriptionView: links open in the browser; tap toggles the full text.
    private func descriptionView(_ text: String) -> some View {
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
        return VStack(alignment: .leading, spacing: 4) {
            Text(attributed).font(Theme.bodyMedium).foregroundStyle(Theme.body).lineLimit(expanded ? nil : 3)
            Text(expanded ? "Menos" : "Mais").font(Theme.poppins(14, .bold)).foregroundStyle(.white)
        }
        .onTapGesture { withAnimation { expanded.toggle() } }
    }
}

/// Library → "Álbuns favoritos" (albums hearted on their page).
struct LikedAlbumsView: View {
    @ObservedObject private var library = Library.shared

    var body: some View {
        List {
            if library.albums.isEmpty {
                Text("Nenhum álbum favorito ainda. Toque no coração de um álbum para guardá-lo aqui.")
                    .font(Theme.bodyMedium).foregroundStyle(Theme.body).listRowBackground(Theme.background)
            }
            ForEach(library.albums) { album in
                NavigationLink {
                    AlbumView(browseId: album.browseId, fallback: .init(browseId: album.browseId, title: album.title, subtitle: album.artist, thumbnail: album.thumbnail))
                } label: {
                    HStack(spacing: 12) {
                        AsyncImage(url: album.thumbnail) { $0.resizable().scaledToFill() } placeholder: { Theme.surfaceHigh }
                            .frame(width: 56, height: 56).clipShape(RoundedRectangle(cornerRadius: 6))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(album.title).font(Theme.poppins(16, .medium)).foregroundStyle(.white).lineLimit(1)
                            Text(album.artist).font(Theme.bodyMedium).foregroundStyle(Theme.body).lineLimit(1)
                        }
                    }
                }
                .listRowBackground(Theme.background)
                .swipeActions { Button("Remover", role: .destructive) { library.toggleLikedAlbum(album) } }
            }
        }
        .listStyle(.plain).scrollContentBackground(.hidden).background(Theme.background)
        .navigationTitle("Álbuns favoritos")
    }
}
