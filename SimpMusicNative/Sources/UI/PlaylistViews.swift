import PhotosUI
import SwiftUI

/// LocalPlaylistScreen.kt: artwork-tinted header (280 pt cover, title, "Sua playlist",
/// "Criado em"), search / ⋯ / shuffle / Play / download, "N faixas  duração", the YouTube
/// "Sugestão" shelf (synced playlists), "Ordenar por" with manual reordering, long-press
/// multi-select, and the playlist sheet (title, cover, queue, sync, update, delete, share).
struct LocalPlaylistView: View {
    @EnvironmentObject private var player: PlayerEngine
    @ObservedObject private var library = Library.shared
    @ObservedObject private var downloads = Downloads.shared
    @Environment(\.dismiss) private var dismiss
    let id: UUID

    enum SortOrder: String, CaseIterable {
        case olderFirst, newerFirst, title, custom
        var label: String {
            switch self {
            case .olderFirst: "Mais Antigas Primeiro"
            case .newerFirst: "Mais Recentes Primeiro"
            case .title: "Título"
            case .custom: "Manual"
            }
        }
    }

    @AppStorage("localPlaylist.filter") private var sortRaw = SortOrder.olderFirst.rawValue
    @StateObject private var tint = ArtworkColor()
    @State private var searching = false
    @State private var query = ""
    @State private var changingOrder = false
    @State private var selection: Set<String>? = nil
    @State private var showSheet = false
    @State private var showSort = false
    @State private var showSelectionActions = false
    @State private var addSelectionToPlaylist = false
    @State private var editingTitle = false
    @State private var newTitle = ""
    @State private var titleError = false
    @State private var pickingCover = false
    @State private var coverItem: PhotosPickerItem?
    @State private var confirmSync = false
    @State private var confirmUnsync = false
    @State private var busy: String?
    @State private var toast: String?
    @State private var suggestions: (reload: String, tracks: [Track])?

    private var playlist: Library.LocalPlaylist? { library.playlists.first { $0.id == id } }
    private var sort: SortOrder { SortOrder(rawValue: sortRaw) ?? .olderFirst }

    /// LocalPlaylistViewModel's filter: added date (old/new), title, or the saved manual order.
    static func sorted(_ p: Library.LocalPlaylist, by sort: SortOrder) -> [Track] {
        let added = p.addedAt ?? [:]
        let indexed = Array(p.tracks.enumerated())
        func date(_ e: (offset: Int, element: Track)) -> Date { added[e.element.id] ?? Date(timeIntervalSince1970: TimeInterval(e.offset)) }
        switch sort {
        case .custom: return p.tracks
        case .olderFirst: return indexed.sorted { (date($0), $0.offset) < (date($1), $1.offset) }.map(\.element)
        case .newerFirst: return indexed.sorted { (date($0), $0.offset) > (date($1), $1.offset) }.map(\.element)
        case .title: return p.tracks.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        }
    }

    /// "%1$s faixas  %2$s": total length as h/min like the album screen.
    static func lengthText(_ tracks: [Track]) -> String {
        let seconds = tracks.compactMap(\.durationText).reduce(0) { sum, text in
            sum + text.split(separator: ":").reduce(0) { $0 * 60 + (Int($1) ?? 0) }
        }
        let h = seconds / 3600, m = (seconds % 3600) / 60, s = seconds % 60
        let length = h > 0 ? "\(h) h \(m) min" : (m > 0 ? "\(m) min \(s) s" : "\(s) s")
        return "\(tracks.count) faixas  \(length)"
    }

    private var visible: [Track] {
        guard let playlist else { return [] }
        let list = Self.sorted(playlist, by: sort)
        let q = query.trimmingCharacters(in: .whitespaces)
        guard searching, !q.isEmpty else { return list }
        return list.filter { $0.title.localizedCaseInsensitiveContains(q) || $0.artist.localizedCaseInsensitiveContains(q) }
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            List {
                if let playlist {
                    header(playlist).listRowInsets(EdgeInsets()).listRowBackground(Color.clear).listRowSeparator(.hidden)
                    ForEach(visible) { track in
                        row(track, in: playlist)
                            .listRowBackground(Theme.background)
                            .listRowSeparator(.hidden)
                            .moveDisabled(!(changingOrder && sort == .custom && !searching))
                    }
                    .onMove { library.move(from: $0, to: $1, in: id) }
                    Color.clear.frame(height: 160).listRowBackground(Color.clear).listRowSeparator(.hidden)
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .environment(\.editMode, .constant(changingOrder && sort == .custom ? .active : .inactive))
            if let toast {
                Text(toast).font(Theme.bodySmall).foregroundStyle(.white).padding(.horizontal, 16).padding(.vertical, 10)
                    .background(Theme.surfaceHigh, in: Capsule()).padding(.bottom, 120)
                    .transition(.opacity)
            }
        }
        .toolbar { toolbar }
        .navigationBarBackButtonHidden(selection != nil)
        .task(id: playlist?.youtubePlaylistId) { await loadSuggestions() }
        .onAppear { tint.update(playlist.flatMap { library.coverURL($0) } ?? playlist?.tracks.first?.artworkLarge) }
        .onChange(of: playlist?.coverFile) { _, _ in tint.update(playlist.flatMap { library.coverURL($0) }) }
        .sheet(isPresented: $showSheet) { playlistSheet.presentationDetents([.medium, .large]) }
        .sheet(isPresented: $showSort) { sortSheet.presentationDetents([.height(320)]) }
        .sheet(isPresented: $showSelectionActions) { selectionSheet.presentationDetents([.medium]) }
        .sheet(isPresented: $addSelectionToPlaylist) {
            if let ids = selection, let playlist { AddToPlaylistSheet(tracks: playlist.tracks.filter { ids.contains($0.id) }) }
        }
        .photosPicker(isPresented: $pickingCover, selection: $coverItem, matching: .images)
        .onChange(of: coverItem) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data),
                   let jpeg = Self.squareCover(image) {
                    library.setCover(id, image: jpeg)
                }
                coverItem = nil
            }
        }
        .alert("Editar título", isPresented: $editingTitle) {
            TextField("Título", text: $newTitle)
            Button("Salvar") {
                if newTitle.trimmingCharacters(in: .whitespaces).isEmpty { titleError = true } else { library.renamePlaylist(id, to: newTitle) }
            }
            Button("Cancelar", role: .cancel) {}
        }
        .alert("O nome da playlist não pode estar vazio", isPresented: $titleError) { Button("OK") { editingTitle = true } }
        .alert("Aviso", isPresented: $confirmSync) {
            Button("Sim") { Task { await runSync() } }
            Button("Cancelar", role: .cancel) {}
        } message: { Text("O SimpMusic irá criar uma playlist do YouTube automaticamente. Você tem certeza?") }
        .alert("Aviso", isPresented: $confirmUnsync) {
            Button("Sim") { library.unsync(id); suggestions = nil; show("Dessincronizado") }
            Button("Cancelar", role: .cancel) {}
        } message: { Text("Dessincronizar esta playlist? Ela não será removida do YouTube Music") }
        .overlay {
            if let busy {
                ZStack {
                    Color.black.opacity(0.5).ignoresSafeArea()
                    VStack(spacing: 12) { ProgressView().tint(.white); Text(busy).font(Theme.bodyMedium).foregroundStyle(.white) }
                        .padding(24).background(Theme.surface, in: RoundedRectangle(cornerRadius: 16))
                }
            }
        }
    }

    // MARK: Header

    private func header(_ p: Library.LocalPlaylist) -> some View {
        let tracks = Self.sorted(p, by: .custom)
        let downloaded = !tracks.isEmpty && tracks.allSatisfy { t in library.downloaded.contains { $0.id == t.id } }
        let downloading = tracks.contains { downloads.inProgress.contains($0.id) }
        let playingThis = player.queueTitle == p.name && player.isPlaying
        return ZStack(alignment: .top) {
            LinearGradient(colors: [tint.color, Theme.background], startPoint: .top, endPoint: .bottom).frame(height: 420)
            VStack(spacing: 0) {
                if searching {
                    HStack {
                        Image(icon: "magnifyingglass").foregroundStyle(Theme.body)
                        TextField("Pesquisar", text: $query).font(Theme.bodyMedium).foregroundStyle(.white).autocorrectionDisabled()
                        Button { searching = false; query = "" } label: { Image(icon: "xmark").foregroundStyle(.white) }
                    }
                    .padding(12).background(Theme.surfaceHigh, in: Capsule()).padding(.horizontal, 16).padding(.top, 8)
                }
                PlaylistCover(tracks: p.tracks, custom: library.coverURL(p), title: p.name)
                    .frame(width: 280, height: 280).padding(.top, 16)
                VStack(alignment: .leading, spacing: 0) {
                    Text(p.name).font(Theme.poppins(24, .bold)).foregroundStyle(.white).lineLimit(2)
                    Text("Sua playlist").font(Theme.poppins(16, .medium)).foregroundStyle(.white).padding(.top, 4)
                    Text("Criado em: " + (p.createdAt ?? Date()).formatted(.dateTime.day().month(.abbreviated).year().hour().minute()))
                        .font(Theme.bodyMedium).foregroundStyle(Theme.body).padding(.top, 6)
                    HStack(spacing: 8) {
                        circle("magnifyingglass") { searching = true }
                        circle("ellipsis") { showSheet = true }
                        Spacer()
                        circle("shuffle") { if !tracks.isEmpty { player.play(tracks.shuffled(), title: p.name) } }
                        Button {
                            if playingThis { player.togglePlayPause() } else if !tracks.isEmpty { player.play(Self.sorted(p, by: sort), title: p.name) }
                        } label: {
                            HStack(spacing: 4) {
                                Image(icon: playingThis ? "pause.fill" : "play.fill").font(.system(size: 20))
                                Text(playingThis ? "Pause" : "Play").font(Theme.poppins(14, .medium))
                            }
                            .foregroundStyle(.black).padding(.horizontal, 20).frame(height: 48).background(Color.white, in: Capsule())
                        }
                        Group {
                            if downloading {
                                ProgressView().tint(.white).frame(width: 48, height: 48)
                            } else {
                                circle(downloaded ? "checkmark.circle.fill" : "arrow.down.circle") {
                                    if downloaded { show("Baixado") } else { show("Baixando"); downloads.downloadAll(tracks) }
                                }
                            }
                        }
                    }
                    .padding(.top, 20)
                    Text(Self.lengthText(tracks)).font(Theme.bodyMedium).foregroundStyle(.white).padding(.vertical, 12)
                    if p.youtubePlaylistId != nil, let suggestions, !suggestions.tracks.isEmpty { suggestionShelf(suggestions.tracks) }
                    HStack {
                        Button { showSort = true } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "arrow.up.arrow.down").font(.system(size: 16))
                                Text("Ordenar por: " + sort.label).font(Theme.bodySmall)
                            }.foregroundStyle(.white)
                        }
                        Spacer()
                        if sort == .custom {
                            Button(changingOrder ? "Concluído" : "Mudar ordem") { withAnimation { changingOrder.toggle() } }
                                .font(Theme.bodySmall).foregroundStyle(.white)
                        }
                    }
                    .padding(.bottom, 8)
                }
                .padding(.horizontal, 16).padding(.top, 16)
            }
        }
    }

    private func circle(_ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(icon: icon).font(.system(size: 20, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 48, height: 48).background(Theme.surfaceHigh.opacity(0.7), in: Circle())
        }
        .buttonStyle(.plain)
    }

    private func suggestionShelf(_ tracks: [Track]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Sugestão").font(Theme.poppins(18, .bold)).foregroundStyle(.white)
                Spacer()
                Button("Recarregar") { Task { await reloadSuggestions() } }.font(Theme.bodySmall).foregroundStyle(.white)
            }
            ScrollView {
                LazyVStack(spacing: 4) {
                    ForEach(tracks) { track in
                        HStack {
                            Button { player.play([track], title: track.title) } label: { TrackRowContent(track: track) }.buttonStyle(.plain)
                            Button {
                                library.add(track, to: id)
                                suggestions?.tracks.removeAll { $0.id == track.id }
                            } label: { Image(icon: "plus.circle").font(.system(size: 22)).foregroundStyle(.white) }
                                .buttonStyle(.plain)
                        }
                    }
                }
            }
            .frame(height: 200)
        }
        .padding(.bottom, 12)
    }

    // MARK: Rows

    private func row(_ track: Track, in p: Library.LocalPlaylist) -> some View {
        let selected = selection?.contains(track.id) == true
        return HStack(spacing: 8) {
            if selection != nil {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle").font(.system(size: 22))
                    .foregroundStyle(selected ? Theme.seed : Theme.body)
            }
            TrackRowContent(track: track, highlighted: player.current?.id == track.id)
            if selection == nil && !changingOrder {
                Menu {
                    TrackMenuItems(track: track)
                    Button(role: .destructive) { library.remove([track.id], from: id) } label: { Label("Remover da playlist", systemImage: "trash") }
                } label: { Image(icon: "ellipsis").foregroundStyle(.white).frame(width: 36, height: 44) }
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            if var s = selection {
                if s.contains(track.id) { s.remove(track.id) } else { s.insert(track.id) }
                selection = s.isEmpty ? nil : s
            } else if !changingOrder, let start = visible.firstIndex(of: track) {
                player.play(visible, startAt: start, title: p.name)
            }
        }
        .onLongPressGesture { if !changingOrder && selection == nil { selection = [track.id] } }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        if let ids = selection {
            ToolbarItem(placement: .topBarLeading) {
                Button { selection = nil } label: { Image(icon: "xmark") }
            }
            ToolbarItem(placement: .principal) { Text("\(ids.count) selecionadas").font(Theme.poppins(16, .medium)).foregroundStyle(.white) }
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    let all = Set(visible.map(\.id))
                    selection = ids == all ? nil : all
                } label: { Image(systemName: "checklist") }
                Button { showSelectionActions = true } label: { Image(icon: "ellipsis") }
            }
        }
    }

    // MARK: Sheets

    private var playlistSheet: some View {
        let synced = playlist?.youtubePlaylistId != nil
        return VStack(alignment: .leading, spacing: 0) {
            sheetButton("pencil", "Editar título") { newTitle = playlist?.name ?? ""; editingTitle = true }
            sheetButton("photo.badge.plus", "Editar miniatura") { pickingCover = true }
            sheetButton("list.bullet", "Adicionar à fila") {
                guard let tracks = playlist?.tracks, !tracks.isEmpty else { show("A playlist está vazia"); return }
                tracks.forEach(player.addToQueue)
                show("Adicionado à fila")
            }
            sheetButton(synced ? "arrow.triangle.2.circlepath.circle.fill" : "arrow.triangle.2.circlepath",
                        synced ? "Sincronizado com o YouTube Music" : "Sincronizar com o YouTube Music") {
                if synced { confirmUnsync = true } else if Account.authHeaders() == nil { show("Entre na conta do YouTube primeiro") } else { confirmSync = true }
            }
            if synced {
                sheetButton("arrow.clockwise", "Atualizar playlist do YouTube Music") { Task { await runPull() } }
            }
            sheetButton("trash", "Deletar playlist") { library.deletePlaylist(id); dismiss() }
            if let yt = playlist?.youtubePlaylistId, let url = URL(string: "https://music.youtube.com/playlist?list=\(yt.hasPrefix("VL") ? String(yt.dropFirst(2)) : yt)") {
                ShareLink(item: url) { sheetLabel("square.and.arrow.up", "Compartilhar") }
            } else {
                sheetButton("square.and.arrow.up", "Sincronize esta lista de reprodução com o YouTube Music primeiro") {}
                    .disabled(true).opacity(0.5)
            }
            Spacer()
        }
        .padding(.top, 24)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface)
    }

    private func sheetLabel(_ icon: String, _ text: String) -> some View {
        HStack(spacing: 16) {
            Image(icon: icon).font(.system(size: 20)).frame(width: 28)
            Text(text).font(Theme.poppins(15, .medium)).multilineTextAlignment(.leading)
            Spacer()
        }
        .foregroundStyle(.white).padding(.horizontal, 20).frame(minHeight: 52)
    }

    private func sheetButton(_ icon: String, _ text: String, action: @escaping () -> Void) -> some View {
        Button { showSheet = false; showSelectionActions = false; DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: action) } label: { sheetLabel(icon, text) }
            .buttonStyle(.plain)
    }

    private var sortSheet: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Ordenar por").font(Theme.poppins(18, .bold)).foregroundStyle(.white).padding(20)
            ForEach(SortOrder.allCases, id: \.self) { option in
                Button {
                    sortRaw = option.rawValue
                    if option != .custom { changingOrder = false }
                    showSort = false
                } label: {
                    HStack {
                        Text(option.label).font(Theme.poppins(15, .medium)).foregroundStyle(option == sort ? Theme.seed : .white)
                        Spacer()
                        if option == sort { Image(icon: "checkmark").foregroundStyle(Theme.seed) }
                    }
                    .padding(.horizontal, 20).frame(height: 48)
                }
                .buttonStyle(.plain)
            }
            Spacer()
        }
        .background(Theme.surface)
    }

    /// SelectedSongsBottomSheet with the playlist's extra "Remover da playlist" action.
    private var selectionSheet: some View {
        let chosen = Self.sorted(playlist ?? .init(name: "", tracks: []), by: sort).filter { selection?.contains($0.id) == true }
        return VStack(alignment: .leading, spacing: 0) {
            Text("\(chosen.count) selecionadas").font(Theme.poppins(18, .bold)).foregroundStyle(.white).padding(20)
            sheetButton("forward.end.fill", "Tocar a seguir") { chosen.reversed().forEach(player.playNext); selection = nil }
            sheetButton("list.bullet", "Adicionar à fila") { chosen.forEach(player.addToQueue); selection = nil }
            sheetButton("text.badge.plus", "Adicionar à playlist") { addSelectionToPlaylist = true }
            sheetButton("arrow.down.circle", "Baixar") { downloads.downloadAll(chosen); selection = nil }
            sheetButton("heart", "Adicionar aos favoritos") {
                chosen.filter { !library.isFavorite($0) }.forEach(library.toggleFavorite); selection = nil
            }
            sheetButton("trash", "Remover da playlist") { library.remove(Set(chosen.map(\.id)), from: id); selection = nil }
            Spacer()
        }
        .background(Theme.surface)
    }

    // MARK: Work

    private func show(_ text: String) {
        withAnimation { toast = text }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { withAnimation { if toast == text { toast = nil } } }
    }

    private func loadSuggestions() async {
        guard let yt = playlist?.youtubePlaylistId else { suggestions = nil; return }
        do { suggestions = try await InnerTube.shared.playlistSuggestions(yt) } catch { suggestions = nil; show("\(error)") }
    }

    private func reloadSuggestions() async {
        guard let reload = suggestions?.reload else { return }
        busy = "Carregando…"
        defer { busy = nil }
        if let fresh = try? await InnerTube.shared.reloadSuggestions(reload) { suggestions = fresh }
    }

    private func runSync() async {
        show("Sincronizando")
        busy = "Sincronizando"
        defer { busy = nil }
        do { try await library.syncToYouTube(id); show("Sincronizado com o YouTube Music") } catch { show("Erro") }
    }

    private func runPull() async {
        show("Sincronizando")
        busy = "Sincronizando"
        defer { busy = nil }
        do { try await library.pullFromYouTube(id); show("Atualizado") } catch { show("Erro") }
    }

    /// The crop sheet of the original keeps a square: centre-crop to 544 px JPEG.
    static func squareCover(_ image: UIImage) -> Data? {
        let side = min(image.size.width, image.size.height)
        let origin = CGPoint(x: (image.size.width - side) / 2, y: (image.size.height - side) / 2)
        let target = CGSize(width: 544, height: 544)
        let renderer = UIGraphicsImageRenderer(size: target)
        let out = renderer.image { _ in
            image.draw(in: CGRect(x: -origin.x * 544 / side, y: -origin.y * 544 / side,
                                  width: image.size.width * 544 / side, height: image.size.height * 544 / side))
        }
        return out.jpegData(compressionQuality: 0.9)
    }
}

/// TrackRow's look without its context menu (the playlist uses long press for selection).
struct TrackRowContent: View {
    let track: Track
    var highlighted = false

    var body: some View {
        HStack(spacing: 12) {
            AsyncImage(url: track.thumbnail) { $0.resizable().scaledToFill() } placeholder: { Color.gray.opacity(0.3) }
                .frame(width: 48, height: 48)
                .clipShape(RoundedRectangle(cornerRadius: 6))
            VStack(alignment: .leading, spacing: 2) {
                Text(track.title).font(Theme.poppins(16, .medium)).lineLimit(1).foregroundStyle(highlighted ? Theme.seed : .white)
                Text(track.artist).font(Theme.bodyMedium).foregroundStyle(Theme.body).lineLimit(1)
            }
            Spacer()
            if let d = track.durationText { Text(d).font(Theme.bodySmall).foregroundStyle(Theme.body) }
        }
        .contentShape(Rectangle())
    }
}

/// A 2×2 mosaic of the first covers, like SimpMusic's local playlist art; a picked cover wins.
struct PlaylistCover: View {
    let tracks: [Track]
    var custom: URL? = nil
    var title: String? = nil

    var body: some View {
        let urls = Array(tracks.prefix(4).compactMap(\.thumbnail))
        GeometryReader { geo in
            if let custom, let image = UIImage(contentsOfFile: custom.path) {
                Image(uiImage: image).resizable().scaledToFill().frame(width: geo.size.width, height: geo.size.height).clipped()
            } else if urls.count >= 4 {
                let half = geo.size.width / 2
                VStack(spacing: 0) {
                    HStack(spacing: 0) { cell(urls[0], half); cell(urls[1], half) }
                    HStack(spacing: 0) { cell(urls[2], half); cell(urls[3], half) }
                }
            } else if let first = urls.first {
                cell(first, geo.size.width)
            } else {
                ZStack {
                    LinearGradient(colors: [Theme.seed.opacity(0.7), Theme.surfaceHigh], startPoint: .topLeading, endPoint: .bottomTrailing)
                    if let title, geo.size.width > 100 {
                        Text(title).font(Theme.poppins(14, .medium)).foregroundStyle(.white).multilineTextAlignment(.center).padding(12)
                    } else {
                        Image(icon: "music.note.list").font(.system(size: geo.size.width / 3)).foregroundStyle(.white.opacity(0.8))
                    }
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    private func cell(_ url: URL, _ size: CGFloat) -> some View {
        AsyncImage(url: url) { $0.resizable().scaledToFill() } placeholder: { Theme.surfaceHigh }
            .frame(width: size, height: size).clipped()
    }
}

/// "Adicionar à playlist" sheet opened from the player.
struct AddToPlaylistSheet: View {
    @ObservedObject private var library = Library.shared
    @Environment(\.dismiss) private var dismiss
    let tracks: [Track]
    init(track: Track) { tracks = [track] }
    init(tracks: [Track]) { self.tracks = tracks }
    @State private var creating = false
    @State private var name = ""

    var body: some View {
        NavigationStack {
            List {
                Button { creating = true } label: { Label("Nova playlist", systemImage: "plus.circle.fill").font(Theme.poppins(16, .medium)) }
                    .listRowBackground(Theme.surface)
                ForEach(library.playlists) { playlist in
                    Button {
                        tracks.forEach { library.add($0, to: playlist.id) }
                        dismiss()
                    } label: {
                        HStack(spacing: 12) {
                            PlaylistCover(tracks: playlist.tracks).frame(width: 44, height: 44)
                            VStack(alignment: .leading) {
                                Text(playlist.name).font(Theme.poppins(16, .medium)).foregroundStyle(.white)
                                Text("\(playlist.tracks.count) faixas").font(Theme.bodySmall).foregroundStyle(Theme.body)
                            }
                            Spacer()
                            if tracks.allSatisfy({ t in playlist.tracks.contains { $0.id == t.id } }) { Image(icon: "checkmark").foregroundStyle(Theme.seed) }
                        }
                    }
                    .listRowBackground(Theme.surface)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .navigationTitle("Adicionar à playlist")
            .navigationBarTitleDisplayMode(.inline)
            .alert("Nova playlist", isPresented: $creating) {
                TextField("Nome", text: $name)
                Button("Criar") {
                    let playlist = library.createPlaylist(name)
                    tracks.forEach { library.add($0, to: playlist.id) }
                    dismiss()
                }
                Button("Cancelar", role: .cancel) {}
            }
        }
    }
}
