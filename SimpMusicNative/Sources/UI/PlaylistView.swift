import SwiftUI

/// PlaylistScreen.kt (portrait): the cover fills the top half under a scrim that melts into the
/// artwork's muted colour; glass back button, heart (not on radios) + search + ⋯ pill; title,
/// author (opens the artist), "Playlist • year" / "Radio • year"; Shuffle · Play/Pause ·
/// Download (Play/Pause alone on radios); description with links; "N tracks" or "Unlimited";
/// the tracks with dividers, loaded page by page as the list nears its end (⋯ menu, long press
/// selects); search inside the playlist; a blurred title bar with search once the header is gone.
struct PlaylistView: View {
    @EnvironmentObject private var player: PlayerEngine
    @ObservedObject private var library = Library.shared
    @ObservedObject private var downloads = Downloads.shared
    @StateObject private var tint = ArtworkColor()
    @Environment(\.dismiss) private var dismiss
    let playlistId: String
    var fallback: InnerTube.Collection?

    private enum ListState { case idle, paginating, error, exhausted }

    @State private var page: InnerTube.PlaylistPage?
    @State private var tracks: [Track] = []
    @State private var continuation: String?
    @State private var listState: ListState = .idle
    @State private var failed = false
    @State private var expanded = false
    @State private var headerVisible = true
    @State private var searching = false
    @State private var query = ""
    @State private var title = ""
    @State private var menuTrack: Track?
    @State private var showSheet = false
    @State private var editingTitle = false
    @State private var newTitle = ""
    @State private var selection: Set<String>?
    @State private var showSelectionActions = false
    @State private var addingSelection = false
    @State private var toast: String?
    @FocusState private var searchFocused: Bool

    private var id: String { playlistId.hasPrefix("VL") ? String(playlistId.dropFirst(2)) : playlistId }
    private var queueName: String { "Playlist \"\(title)\"" }

    private var filtered: [Track] {
        guard searching, !query.isEmpty else { return tracks }
        return tracks.filter { $0.title.localizedCaseInsensitiveContains(query) || $0.artist.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        Group {
            if let page {
                content(page)
            } else if failed {
                VStack(spacing: 12) {
                    Text("Não foi possível abrir a playlist.").font(Theme.bodyMedium).foregroundStyle(Theme.body)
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
        .sheet(isPresented: $showSheet) { playlistSheet.presentationDetents([.height(page?.editable == true && page?.isRadio == false ? 300 : 200)]) }
        .sheet(isPresented: $showSelectionActions) { selectionSheet.presentationDetents([.medium]) }
        .sheet(isPresented: $addingSelection) {
            if let ids = selection { AddToPlaylistSheet(tracks: tracks.filter { ids.contains($0.id) }) }
        }
        .alert("Editar título", isPresented: $editingTitle) {
            TextField("Título", text: $newTitle)
            Button("Cancelar", role: .cancel) {}
            Button("Salvar") { saveTitle() }
        }
        .overlay(alignment: .bottom) {
            if let toast {
                Text(toast).font(Theme.bodyMedium).foregroundStyle(.black)
                    .padding(.horizontal, 16).padding(.vertical, 10).background(Color.white, in: Capsule())
                    .padding(.bottom, 120).transition(.opacity)
            }
        }
        .onChange(of: searching) { _, on in
            if on { searchFocused = true; Task { await loadAll() } } else { query = "" }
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
            let p = try await InnerTube.shared.playlistPage(playlistId)
            page = p
            tracks = p.tracks
            continuation = p.continuation
            listState = p.continuation == nil ? .exhausted : .idle
            title = p.title.isEmpty ? (fallback?.title ?? "") : p.title
            tint.update(p.thumbnail ?? fallback?.thumbnail)
        } catch {
            AppLog.w("Playlist", "Error: \(error)")
            failed = true
        }
    }

    /// getContinuationTrack: the next page, once at a time.
    private func loadMore() async {
        guard let page, let token = continuation, listState == .idle else { return }
        listState = .paginating
        do {
            let more = try await InnerTube.shared.playlistMore(token, radio: page.isRadio)
            let have = Set(tracks.map(\.id))
            let fresh = more.tracks.filter { !have.contains($0.id) }
            tracks += fresh
            continuation = more.continuation
            listState = (more.continuation == nil || (fresh.isEmpty && !page.isRadio)) ? .exhausted : .idle
        } catch {
            AppLog.w("Playlist", "Continuation error: \(error)")
            listState = .error
        }
    }

    /// getFullTracks: follows the continuations to the end (radios are endless: what is loaded).
    private func loadAll() async -> [Track] {
        if page?.isRadio == true { return tracks }
        while listState == .idle || listState == .paginating {
            if listState == .paginating { try? await Task.sleep(nanoseconds: 100_000_000); continue }
            await loadMore()
        }
        return tracks
    }

    private func show(_ text: String) {
        withAnimation { toast = text }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { withAnimation { if toast == text { toast = nil } } }
    }

    private func saveTitle() {
        let name = newTitle.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { show("O nome da playlist não pode ficar vazio"); return }
        Task {
            do {
                try await InnerTube.shared.renamePlaylist(id, title: name)
                title = name
                if let local = library.playlists.first(where: { $0.youtubePlaylistId == id }) { library.renamePlaylist(local.id, to: name) }
            } catch {
                show("Erro")
            }
        }
    }

    // MARK: Content

    private func content(_ p: InnerTube.PlaylistPage) -> some View {
        ZStack(alignment: .top) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        Color.clear.frame(height: 0).id("top")
                        if !searching {
                            header(p)
                                .onAppear { withAnimation { headerVisible = true } }
                                .onDisappear { withAnimation { headerVisible = false } }
                            actions(p).frame(maxWidth: .infinity).padding(.horizontal, 32).padding(.vertical, 8)
                            VStack(alignment: .leading, spacing: 0) {
                                descriptionView(p.description.flatMap { $0.isEmpty ? nil : $0 } ?? "Sem descrição").padding(.top, 8)
                                Text(p.isRadio ? "Ilimitado" : "\(p.trackCount > 0 ? p.trackCount : tracks.count) faixas  ")
                                    .font(Theme.bodyMedium).foregroundStyle(.white).padding(.vertical, 8)
                            }
                            .padding(.horizontal, 32)
                        } else {
                            Color.clear.frame(height: 82)
                        }
                        let list = filtered
                        ForEach(Array(list.enumerated()), id: \.offset) { index, track in
                            row(index: index, track: track)
                                .onAppear { if !searching, index >= list.count - 6 { Task { await loadMore() } } }
                            if index < list.count - 1 {
                                Rectangle().fill(Color.white.opacity(0.12)).frame(height: 0.5).padding(.leading, 72).padding(.trailing, 16)
                            }
                        }
                        switch listState {
                        case .paginating:
                            ProgressView().tint(.white).frame(maxWidth: .infinity).frame(height: 80)
                        case .error:
                            Text("Erro").font(Theme.bodyMedium).foregroundStyle(.white).frame(maxWidth: .infinity).frame(height: 64)
                        default:
                            EmptyView()
                        }
                        Text("Fim da página").font(Theme.bodySmall).foregroundStyle(Theme.body)
                            .frame(maxWidth: .infinity).padding(.top, 24)
                        Color.clear.frame(height: 160)
                    }
                }
                .ignoresSafeArea(edges: .top)
                .onChange(of: searching) { _, on in if on { withAnimation { proxy.scrollTo("top", anchor: .top) } } }
            }
            if let ids = selection {
                selectionBar(ids).transition(.move(edge: .top).combined(with: .opacity))
            } else if searching {
                searchBar.transition(.move(edge: .top).combined(with: .opacity))
            } else if !headerVisible {
                HStack(spacing: 8) {
                    Button { dismiss() } label: {
                        Image(systemName: "chevron.left").font(.system(size: 20, weight: .semibold)).foregroundStyle(.white).frame(width: 32, height: 32)
                    }
                    Text(title).font(Theme.titleMedium).foregroundStyle(.white).lineLimit(1)
                    Spacer()
                    Button { withAnimation { searching.toggle() } } label: {
                        Image(icon: "magnifyingglass").font(.system(size: 20)).foregroundStyle(.white).frame(width: 40, height: 40)
                    }
                }
                .padding(.horizontal, 5).padding(.vertical, 6)
                .background(background.opacity(0.55).background(.ultraThinMaterial).ignoresSafeArea(edges: .top))
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
    }

    private var searchBar: some View {
        HStack(spacing: 0) {
            Button { dismiss() } label: {
                Image(systemName: "chevron.left").font(.system(size: 20, weight: .semibold)).foregroundStyle(.white).frame(width: 32, height: 32)
            }
            TextField("", text: $query, prompt: Text("Buscar").foregroundStyle(Theme.body))
                .font(Theme.bodySmall).foregroundStyle(.white).focused($searchFocused)
                .submitLabel(.search).onSubmit { withAnimation { searching = false } }
                .padding(.horizontal, 12).frame(height: 50)
            Button { withAnimation { searching = false } } label: {
                Image(icon: "xmark").font(.system(size: 20)).foregroundStyle(.white).frame(width: 40, height: 40)
            }
        }
        .padding(16)
        .background(background.opacity(0.55).background(.ultraThinMaterial).ignoresSafeArea(edges: .top))
    }

    // MARK: Header (portrait: half the screen height)

    private func header(_ p: InnerTube.PlaylistPage) -> some View {
        let height = UIScreen.main.bounds.height / 2
        let liked = library.isLikedPlaylist(id)
        return ZStack(alignment: .bottom) {
            Color.black
            AsyncImage(url: p.thumbnail ?? fallback?.thumbnail, transaction: Transaction(animation: .easeInOut(duration: 0.55))) { phase in
                if let image = phase.image { image.resizable().scaledToFill() } else { Color.black }
            }
            .frame(width: UIScreen.main.bounds.width, height: height).clipped()
            LinearGradient(colors: [.clear, background.opacity(0.6), background], startPoint: .top, endPoint: .bottom)
                .frame(height: UIScreen.main.bounds.height * 0.35)
            VStack(spacing: 0) {
                Text(title).font(Theme.poppins(22, .bold)).foregroundStyle(.white).lineLimit(2).multilineTextAlignment(.center)
                Button {
                    if let a = p.authorId, !a.isEmpty { ArtistRouter.shared.target = .init(id: a, name: p.authorName) }
                } label: {
                    Text(p.authorName).font(Theme.poppins(14, .medium)).foregroundStyle(.white).lineLimit(1)
                }
                .padding(.top, 4)
                Text("\(p.isRadio ? "Rádio" : "Playlist") • \(p.year)")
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
                    if !p.isRadio {
                        Button {
                            library.toggleLikedPlaylist(.init(browseId: id, title: title, artist: p.authorName, thumbnail: p.thumbnail))
                        } label: {
                            Image(icon: liked ? "heart.fill" : "heart").font(.system(size: 24))
                                .foregroundStyle(liked ? Color.red : .white).frame(width: 48, height: 48)
                        }
                    }
                    Button { withAnimation { searching.toggle() } } label: {
                        Image(icon: "magnifyingglass").font(.system(size: 20)).foregroundStyle(.white).frame(width: 48, height: 48)
                    }
                    Button { showSheet = true } label: {
                        Image(systemName: "ellipsis").rotationEffect(.degrees(90)).font(.system(size: 20, weight: .semibold)).foregroundStyle(.white).frame(width: 48, height: 48)
                    }
                }
                .frame(height: 48).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24))
            }
            .padding(.horizontal, 12)
            .padding(.top, (UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first?.safeAreaInsets.top ?? 47) + 4)
        }
    }

    private func actions(_ p: InnerTube.PlaylistPage) -> some View {
        let downloaded = !tracks.isEmpty && listState == .exhausted && tracks.allSatisfy { t in library.downloaded.contains { $0.id == t.id } }
        let downloading = tracks.contains { downloads.inProgress.contains($0.id) }
        let playingThis = player.queueTitle == queueName && player.isPlaying
        return HStack(spacing: 12) {
            if !p.isRadio {
                Button {
                    if tracks.isEmpty { show("Playlist está vazia") } else { player.play(tracks.shuffled(), title: queueName) }
                } label: {
                    Image(icon: "shuffle").font(.system(size: 22)).foregroundStyle(.white)
                        .frame(width: 48, height: 48).background(Color.white.opacity(0.12), in: Circle())
                }
            }
            Button {
                if playingThis { player.togglePlayPause() } else if tracks.isEmpty { show("Playlist está vazia") } else { player.play(tracks, title: queueName) }
            } label: {
                HStack(spacing: 4) {
                    Image(icon: playingThis ? "pause.fill" : "play.fill").font(.system(size: 22))
                    Text(playingThis ? "Pause" : "Play").font(Theme.poppins(14, .medium))
                }
                .foregroundStyle(.black).padding(.horizontal, 20).frame(minWidth: 110).frame(height: 48).background(Color.white, in: Capsule())
            }
            if !p.isRadio {
                Group {
                    if downloading {
                        Button { show("Baixando") } label: { ProgressView().tint(.white).frame(width: 28, height: 28) }
                    } else if downloaded {
                        Button { show("Baixado") } label: {
                            Image(systemName: "checkmark.circle.fill").font(.system(size: 22)).foregroundStyle(Color(red: 0, green: 0xA0 / 255.0, blue: 0xCB / 255.0))
                        }
                    } else {
                        Button {
                            show("Baixando")
                            Task { downloads.downloadAll(await loadAll()) }
                        } label: {
                            Image(icon: "arrow.down.circle").font(.system(size: 22)).foregroundStyle(.white)
                        }
                    }
                }
                .frame(width: 48, height: 48).background(Color.white.opacity(0.12), in: Circle())
            }
        }
    }

    private func row(index: Int, track: Track) -> some View {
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
                // ItemClick: the whole loaded list, starting at the tapped song.
                player.play(tracks, startAt: tracks.firstIndex(of: track) ?? index, title: queueName)
            }
        }
        .onLongPressGesture { if selection == nil { withAnimation { selection = [track.id] } } }
    }

    private func selectionBar(_ ids: Set<String>) -> some View {
        HStack(spacing: 12) {
            Button { withAnimation { selection = nil } } label: { Image(icon: "xmark").foregroundStyle(.white).frame(width: 32, height: 32) }
            Text("\(ids.count) selecionadas").font(Theme.poppins(16, .medium)).foregroundStyle(.white)
            Spacer()
            Button {
                let all = Set(filtered.map(\.id))
                withAnimation { selection = ids == all ? nil : all }
            } label: { Image(systemName: "checklist").foregroundStyle(.white).frame(width: 32, height: 32) }
            Button { showSelectionActions = true } label: { Image(icon: "ellipsis").foregroundStyle(.white).frame(width: 32, height: 32) }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(background.opacity(0.55).background(.ultraThinMaterial).ignoresSafeArea(edges: .top))
    }

    // MARK: Sheets

    /// PlaylistBottomSheet: add to queue (not radios), edit title and save to local playlist (own
    /// YouTube playlists), share.
    private var playlistSheet: some View {
        let isRadio = page?.isRadio == true
        let own = page?.editable == true && !isRadio
        let saved = library.isSavedLocally(youtubePlaylistId: id)
        return VStack(alignment: .leading, spacing: 0) {
            if !isRadio {
                sheetButton("list.bullet", "Adicionar à fila") {
                    showSheet = false
                    Task { (await loadAll()).forEach(player.addToQueue); show("Adicionado à fila") }
                }
            }
            if own {
                sheetButton("pencil", "Editar título") { showSheet = false; newTitle = title; editingTitle = true }
                sheetButton(saved ? "arrow.triangle.2.circlepath.circle" : "arrow.triangle.2.circlepath", saved ? "Salvo na playlist local" : "Salvar na playlist local") {
                    showSheet = false
                    show("Sincronizando")
                    Task {
                        let all = await loadAll()
                        await library.saveYouTubePlaylist(id: id, title: title, thumbnail: page?.thumbnail, tracks: all)
                        show("Sincronizado")
                    }
                }
                .disabled(saved).opacity(saved ? 0.5 : 1)
            }
            ShareLink(item: URL(string: "https://music.youtube.com/playlist?list=\(id)")!) {
                Label("Compartilhar", systemImage: "square.and.arrow.up").font(Theme.poppins(16, .medium)).foregroundStyle(.white)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 14)
            }
        }
        .padding(.horizontal, 24).padding(.top, 20)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Theme.surface)
    }

    private var selectionSheet: some View {
        let chosen = tracks.filter { selection?.contains($0.id) == true }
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

/// Library → "Playlists favoritas" (YouTube playlists hearted on their page).
struct LikedPlaylistsView: View {
    @ObservedObject private var library = Library.shared

    var body: some View {
        List {
            if library.likedPlaylists.isEmpty {
                Text("Nenhuma playlist favorita ainda. Toque no coração de uma playlist para guardá-la aqui.")
                    .font(Theme.bodyMedium).foregroundStyle(Theme.body).listRowBackground(Theme.background)
            }
            ForEach(library.likedPlaylists) { playlist in
                NavigationLink {
                    PlaylistView(playlistId: playlist.browseId, fallback: .init(browseId: playlist.browseId, title: playlist.title, subtitle: playlist.artist, thumbnail: playlist.thumbnail))
                } label: {
                    HStack(spacing: 12) {
                        AsyncImage(url: playlist.thumbnail) { $0.resizable().scaledToFill() } placeholder: { Theme.surfaceHigh }
                            .frame(width: 56, height: 56).clipShape(RoundedRectangle(cornerRadius: 6))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(playlist.title).font(Theme.poppins(16, .medium)).foregroundStyle(.white).lineLimit(1)
                            Text(playlist.artist).font(Theme.bodyMedium).foregroundStyle(Theme.body).lineLimit(1)
                        }
                    }
                }
                .listRowBackground(Theme.background)
                .swipeActions { Button("Remover", role: .destructive) { library.toggleLikedPlaylist(playlist) } }
            }
        }
        .listStyle(.plain).scrollContentBackground(.hidden).background(Theme.background)
        .navigationTitle("Playlists favoritas")
    }
}
