import SwiftUI

/// AnalyticsScreen.kt (portrait): the period's #1 song fills the top under a scrim that melts into
/// its artwork colour; glass back button, receipt button and day-range pill; ← period →; songs
/// played with the change against the previous period; receipt and Wrapped entry cards; quick
/// facts; recently played; top artists / albums mosaics and top tracks (each with "Mais"); music
/// ratio rings; listening fingerprint radar; listening clock; music by decade; date-range bars.
struct StatsView: View {
    @EnvironmentObject private var player: PlayerEngine
    @ObservedObject private var library = Library.shared
    @ObservedObject private var downloads = Downloads.shared
    @StateObject private var tint = ArtworkColor()
    @Environment(\.dismiss) private var dismiss
    @AppStorage("analytics.dayRange") private var rangeRaw = Analytics.DayRange.last7.rawValue
    @State private var offset = 0
    @State private var showReceipt = false
    @State private var showWrapped = false
    @State private var menuTrack: Track?
    @State private var selection: Set<String>?
    @State private var showSelectionActions = false
    @State private var addingSelection = false
    @State private var more: TopKind?
    /// False when shown as the Estatísticas tab (nothing to go back to).
    var showsBack = true

    enum TopKind: String, Identifiable { case tracks, artists, albums; var id: String { rawValue } }

    private static let inset: CGFloat = 24
    private static let sectionGap: CGFloat = 32

    private var dayRange: Analytics.DayRange { Analytics.DayRange(rawValue: rangeRaw) ?? .last7 }

    /// Everything the screen shows for the visible period, computed once per render.
    private struct Model {
        let start: Date, end: Date
        let stats: Analytics.PeriodStats
        let previous: Analytics.PeriodStats?
        let topTracks: [Analytics.TopTrack]
        let topArtists: [Analytics.TopArtist]
        let topAlbums: [Analytics.TopAlbum]
        let recent: [Library.PlayEvent]
        let chart: [(Analytics.Bucket, Int)]
    }

    private var model: Model {
        let (start, end) = Analytics.range(dayRange, offset: offset)
        let (ps, pe) = Analytics.range(dayRange, offset: offset + 1)
        let meta = library.songMeta
        let samples = Analytics.events(library.plays, from: start, to: end)
        let previous = Analytics.periodStats(all: library.plays, start: ps, end: pe, meta: meta)
        return Model(
            start: start, end: end,
            stats: Analytics.periodStats(all: library.plays, start: start, end: end, meta: meta),
            previous: previous.isEmpty ? nil : previous,
            topTracks: Analytics.topTracks(samples),
            topArtists: Analytics.topArtists(samples, meta: meta),
            topAlbums: Analytics.topAlbums(samples, meta: meta),
            recent: Array(library.plays.suffix(5).reversed()),
            chart: Analytics.buckets(dayRange, endDate: end).map { ($0, Analytics.count($0, in: library.plays)) }
        )
    }

    /// The page background: the #1 artwork's colour (rememberPaletteColor).
    private var pageBackground: Color {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(tint.color).getRed(&r, green: &g, blue: &b, alpha: &a)
        return Color(red: r * 0.55, green: g * 0.55, blue: b * 0.55)
    }

    /// Same gate as the Analytics screen: the entry appears only when the reel can open (Ready).
    private var wrappedYear: WrappedYear? { WrappedState.compose(plays: library.plays, meta: library.songMeta).ready }
    private var wrappedReady: Bool { wrappedYear != nil }

    var body: some View {
        let m = model
        GeometryReader { geo in
            ZStack(alignment: .top) {
                pageBackground.ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: Self.sectionGap) {
                        VStack(alignment: .leading, spacing: 0) {
                            header(m, height: geo.size.height / 2.5)
                            if m.topTracks.first != nil {
                                VStack(alignment: .leading, spacing: 20) {
                                    periodNavigator(m)
                                    headline(m)
                                }
                                .padding(.top, 8)
                            }
                        }
                        let receiptReady = !m.topTracks.isEmpty
                        if receiptReady || wrappedReady {
                            VStack(spacing: 12) {
                                if receiptReady {
                                    EntryCard(title: "Seu recibo de escuta", subtitle: "\(receiptPeriod(m)), impresso e pronto para compartilhar.",
                                              icon: "square.and.arrow.up", action: { showReceipt = true }) {
                                        // scaleEffect does not change layout: the paper keeps its full size,
                                        // so it hangs from the slot's top edge as an overlay before scaling.
                                        Color(red: 0x14 / 255, green: 0x14 / 255, blue: 0x14 / 255)
                                            .overlay(alignment: .top) {
                                                ListeningReceiptPaper(receipt: receipt(m))
                                                    .frame(width: 400)
                                                    .fixedSize(horizontal: false, vertical: true)
                                                    .scaleEffect(0.17, anchor: .top)
                                                    .offset(y: 8)
                                            }
                                            .clipped()
                                    }
                                }
                                if let wy = wrappedYear { wrappedCard(wy) }
                            }
                            .padding(.horizontal, Self.inset)
                        }
                        quickFacts(m)
                        recentlyPlayed(m)
                        topArtists(m)
                        topAlbums(m)
                        topTracks(m)
                        if !m.stats.isEmpty {
                            section("Proporção de músicas") { MusicRatioChart(stats: m.stats, previous: m.previous) }
                            section("Impressão digital de escuta") { FingerprintChart(current: m.stats.fingerprint, previous: m.previous?.fingerprint) }
                            section("Relógio de escuta") { ListeningClockChart(playsByHour: m.stats.playsByHour) }
                        }
                        if !m.stats.decades.isEmpty {
                            section("Música por década") { DecadeChart(stats: m.stats) }
                        }
                        dateRange(m)
                        Color.clear.frame(height: 160)
                    }
                }
                .ignoresSafeArea(edges: .top)
                topButtons(m)
                if let ids = selection { selectionBar(m, ids) }
            }
        }
        .navigationBarBackButtonHidden(true)
        .toolbar(.hidden, for: .navigationBar)
        .preferredColorScheme(.dark)
        .onAppear { library.backfillMeta(); tint.update(m.topTracks.first?.track.artworkLarge) }
        .onChange(of: m.topTracks.first?.track.id) { _ in tint.update(model.topTracks.first?.track.artworkLarge) }
        .fullScreenCover(isPresented: $showWrapped) { WrappedView() }
        .sheet(isPresented: $showReceipt) { ReceiptShareSheet(receipt: receipt(m)) }
        .sheet(item: $menuTrack) { track in List { TrackMenuItems(track: track) }.presentationDetents([.medium]) }
        .sheet(isPresented: $showSelectionActions) { selectionSheet(m).presentationDetents([.medium]) }
        .sheet(isPresented: $addingSelection) { AddToPlaylistSheet(tracks: selectedTracks(m)) }
        .navigationDestination(item: $more) { kind in TopListView(kind: kind, dayRange: dayRange, start: m.start, end: m.end) }
    }

    // MARK: Header

    @ViewBuilder
    private func header(_ m: Model, height: CGFloat) -> some View {
        if let top = m.topTracks.first {
            ZStack(alignment: .bottomLeading) {
                AsyncImage(url: top.track.artworkLarge) { $0.resizable().scaledToFill() } placeholder: { Color.clear }
                    .frame(maxWidth: .infinity).frame(height: height).clipped()
                LinearGradient(stops: [.init(color: pageBackground.opacity(0), location: 0.5), .init(color: pageBackground, location: 1)],
                               startPoint: .top, endPoint: .bottom)
                VStack(alignment: .leading, spacing: 8) {
                    Text("Top música").font(Theme.poppins(25, .bold)).foregroundStyle(.white).lineLimit(1)
                    HStack(alignment: .center) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(top.track.title).font(Theme.poppins(16, .bold)).foregroundStyle(.white).lineLimit(1)
                            Text(top.track.artist).font(Theme.poppins(13)).foregroundStyle(Theme.body).lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Spacer().frame(width: 12)
                        VStack(alignment: .trailing, spacing: 8) {
                            Text("Tempo ouvido").font(Theme.poppins(13)).foregroundStyle(.white).lineLimit(1)
                            Text(Analytics.listeningTime(top.seconds)).font(Theme.poppins(18)).foregroundStyle(Theme.seed).lineLimit(1)
                        }
                    }
                }
                .padding(Self.inset)
            }
            .frame(height: height)
        } else {
            // EmptyPeriodHeader.
            Text(offset == 0 ? "Toque algumas músicas para ver as estatísticas" : "Nada ouvido neste período. Use as setas para ver outro.")
                .font(Theme.poppins(18)).foregroundStyle(.white).multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, Self.inset).padding(.top, 80 + 50).padding(.bottom, 32)
            periodNavigator(m)
        }
    }

    private func topButtons(_ m: Model) -> some View {
        HStack(spacing: 8) {
            if showsBack { Button { dismiss() } label: {
                Image(icon: "chevron.left").font(.system(size: 18, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: 48, height: 48).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24))
                    .overlay(RoundedRectangle(cornerRadius: 24).stroke(.white.opacity(0.25), lineWidth: 1))
            } }
            Spacer()
            if !m.topTracks.isEmpty {
                Button { showReceipt = true } label: {
                    Image(systemName: "list.bullet.rectangle.portrait").font(.system(size: 18)).foregroundStyle(.white)
                        .frame(width: 48, height: 48).background(.ultraThinMaterial, in: Circle())
                        .overlay(Circle().stroke(.white.opacity(0.25), lineWidth: 1))
                }
                .accessibilityLabel("Recibo de escuta")
            }
            Menu {
                ForEach(Analytics.DayRange.allCases) { r in
                    Button(r.label) { rangeRaw = r.rawValue; offset = 0 }
                }
            } label: {
                HStack(spacing: 6) {
                    Text(dayRange.label).font(Theme.poppins(14, .semibold)).foregroundStyle(.white).lineLimit(1)
                    Image(icon: "chevron.down").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
                }
                .padding(.horizontal, 18).frame(height: 48)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24))
                .overlay(RoundedRectangle(cornerRadius: 24).stroke(.white.opacity(0.25), lineWidth: 1))
            }
        }
        .padding(.leading, 12).padding(.trailing, 16).padding(.top, 16)
    }

    private func periodNavigator(_ m: Model) -> some View {
        HStack {
            stepArrow("chevron.left", enabled: true) { offset += 1 }
            Spacer()
            Text(Analytics.periodSpan(m.start, m.end)).font(Theme.poppins(13)).foregroundStyle(.white).lineLimit(1)
            Spacer()
            stepArrow("chevron.right", enabled: offset > 0) { offset = max(0, offset - 1) }
        }
        .padding(.horizontal, Self.inset)
    }

    private func stepArrow(_ icon: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(icon: icon).font(.system(size: 13, weight: .semibold))
                .foregroundStyle(enabled ? Color.white : Theme.body.opacity(0.35))
                .frame(width: 36, height: 36)
                .background(Theme.body.opacity(enabled ? 0.12 : 0.05), in: Circle())
        }
        .disabled(!enabled)
    }

    @ViewBuilder
    private func headline(_ m: Model) -> some View {
        let delta = Analytics.percentDelta(Double(m.stats.plays), m.previous.map { Double($0.plays) })
        HStack(alignment: .bottom, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(m.stats.plays)").font(Theme.poppins(25, .bold)).foregroundStyle(.white)
                Text("Músicas tocadas").font(Theme.poppins(13)).foregroundStyle(Theme.body)
            }
            if let delta {
                VStack(alignment: .leading, spacing: 2) {
                    Text(Self.signed(delta)).font(Theme.poppins(14, .semibold)).foregroundStyle(Theme.seed)
                    Text("vs. período anterior").font(Theme.poppins(11)).foregroundStyle(Theme.body)
                }
                .padding(.bottom, 4)
            }
        }
        .padding(.horizontal, Self.inset)
    }

    static func signed(_ delta: Int) -> String { delta >= 0 ? "+\(delta)%" : "\(delta)%" }

    /// WrappedEntryCard: cover is the top track, else album, else artist.
    private func wrappedCard(_ w: WrappedYear) -> some View {
        let cover = w.topTracks.first?.track.artworkLarge ?? w.topAlbums.first?.thumbnail ?? w.topArtists.first?.thumbnail
        return EntryCard(title: "Seu Wrapped \(String(w.year)) está pronto",
                         subtitle: "\(WrappedFormat.count(Int(w.stats.listenedSeconds) / 60)) minutos, \(WrappedFormat.count(w.stats.distinctArtists)) artistas e um favorito bem óbvio.",
                         icon: "play.fill", action: { showWrapped = true }) {
            AsyncImage(url: cover) { $0.resizable().scaledToFill() } placeholder: { Theme.surfaceHigh }
        }
    }

    // MARK: Sections

    private func sectionHeader(_ title: String, more: TopKind? = nil) -> some View {
        HStack {
            Text(title).font(Theme.poppins(16, .bold)).foregroundStyle(.white)
            Spacer()
            if let more {
                Button { self.more = more } label: {
                    Text("Mais").font(Theme.poppins(13, .medium)).foregroundStyle(.white)
                        .padding(.horizontal, 14).padding(.vertical, 6)
                        .overlay(Capsule().stroke(.white.opacity(0.4), lineWidth: 1))
                }
            }
        }
        .padding(.horizontal, Self.inset)
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            sectionHeader(title)
            content().padding(.horizontal, Self.inset)
        }
    }

    @ViewBuilder
    private func quickFacts(_ m: Model) -> some View {
        let s = m.stats, p = m.previous
        if !s.isEmpty {
            let facts: [(String, String, Int?)] = [
                ("Tempo total de escuta", Analytics.listeningTime(s.listenedSeconds), Analytics.percentDelta(s.listenedSeconds, p?.listenedSeconds)),
                ("Média por dia", "\(s.playsPerActiveDay) reproduções", Analytics.percentDelta(Double(s.playsPerActiveDay), p.map { Double($0.playsPerActiveDay) })),
                ("Dia mais ativo", s.busiestDay.map { "\(s.busiestDayPlays) reproduções · \(Analytics.chartDayShort($0))" } ?? "—",
                 Analytics.percentDelta(Double(s.busiestDayPlays), p.map { Double($0.busiestDayPlays) })),
                ("Artistas", "\(s.distinctArtists)", Analytics.percentDelta(Double(s.distinctArtists), p.map { Double($0.distinctArtists) })),
            ]
            VStack(alignment: .leading, spacing: 16) {
                sectionHeader("Resumo rápido")
                VStack(spacing: 22) {
                    ForEach(0..<2, id: \.self) { row in
                        HStack(alignment: .top, spacing: 16) {
                            ForEach(0..<2, id: \.self) { col in
                                let f = facts[row * 2 + col]
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(f.0).font(Theme.poppins(11)).foregroundStyle(Theme.body).lineLimit(2)
                                    HStack(alignment: .bottom, spacing: 8) {
                                        Text(f.1).font(Theme.poppins(16, .bold)).foregroundStyle(.white).lineLimit(2)
                                        if let d = f.2 { Text(Self.signed(d)).font(Theme.poppins(11)).foregroundStyle(Theme.seed).lineLimit(1) }
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                }
                .padding(.horizontal, Self.inset)
            }
        }
    }

    @ViewBuilder
    private func recentlyPlayed(_ m: Model) -> some View {
        if !m.recent.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                sectionHeader("Você ouviu recentemente")
                let tracks = m.recent.map(\.track)
                ForEach(Array(m.recent.enumerated()), id: \.offset) { i, e in
                    songRow(e.track, all: tracks, index: i, title: "Você ouviu recentemente") {
                        Text(Analytics.playedAt(e.date)).font(Theme.poppins(11)).foregroundStyle(Theme.body)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func topArtists(_ m: Model) -> some View {
        let artists = Array(m.topArtists.prefix(5))
        if !artists.isEmpty {
            VStack(alignment: .leading, spacing: 16) {
                sectionHeader("Seus top artistas", more: .artists)
                FiveImages(items: artists.map { a in
                    MosaicItem(id: a.id, image: a.channelId.flatMap { library.artistThumbs[$0] }, title: a.name,
                               subtitle: "\(a.playCount) reproduções", third: nil,
                               destination: AnyView(ArtistView(browseId: a.channelId ?? "", fallbackName: a.name)),
                               enabled: a.channelId != nil)
                })
                .padding(.horizontal, Self.inset)
                .onAppear { artists.compactMap(\.channelId).forEach(library.ensureArtistThumb) }
            }
        }
    }

    @ViewBuilder
    private func topAlbums(_ m: Model) -> some View {
        let albums = Array(m.topAlbums.prefix(5))
        if !albums.isEmpty {
            VStack(alignment: .leading, spacing: 16) {
                sectionHeader("Seus top álbuns", more: .albums)
                FiveImages(items: albums.map { a in
                    MosaicItem(id: a.id, image: a.thumbnail, title: a.title, subtitle: a.artist, third: "\(a.playCount) reproduções",
                               destination: AnyView(AlbumView(browseId: a.browseId)), enabled: true)
                })
                .padding(.horizontal, Self.inset)
            }
        }
    }

    @ViewBuilder
    private func topTracks(_ m: Model) -> some View {
        let tracks = Array(m.topTracks.prefix(5))
        if !tracks.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                sectionHeader("Suas top faixas", more: .tracks)
                ForEach(Array(tracks.enumerated()), id: \.element.id) { i, t in
                    songRow(t.track, all: tracks.map(\.track), index: i, title: "Suas top faixas") {
                        VStack(alignment: .trailing, spacing: 4) {
                            Text("\(t.playCount) reproduções").font(Theme.poppins(11)).foregroundStyle(.white).lineLimit(1)
                            Text(Analytics.listeningTime(t.seconds)).font(Theme.poppins(11)).foregroundStyle(Theme.body).lineLimit(1)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func dateRange(_ m: Model) -> some View {
        if !m.chart.isEmpty {
            let maxPlays = max(1, m.chart.map(\.1).max() ?? 1)
            VStack(alignment: .leading, spacing: 16) {
                Text("Intervalo de datas").font(Theme.poppins(16, .bold)).foregroundStyle(.white)
                VStack(spacing: 8) {
                    ForEach(Array(m.chart.enumerated()), id: \.offset) { _, entry in
                        HStack(spacing: 12) {
                            Text(Analytics.bucketLabel(entry.0)).font(Theme.poppins(11)).foregroundStyle(Theme.body).lineLimit(1).frame(width: 108, alignment: .leading)
                            GeometryReader { g in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(Theme.body.opacity(0.12))
                                    Capsule().fill(Theme.seed).frame(width: g.size.width * min(1, max(0.001, CGFloat(entry.1) / CGFloat(maxPlays))))
                                    Text("\(entry.1) reproduções").font(Theme.poppins(11)).foregroundStyle(Theme.surface).lineLimit(1).padding(.horizontal, 10)
                                }
                            }
                            .frame(height: 24)
                        }
                    }
                }
            }
            .padding(.horizontal, Self.inset)
        }
    }

    // MARK: Song rows and selection

    private func songRow<Right: View>(_ track: Track, all: [Track], index: Int, title: String, @ViewBuilder right: () -> Right) -> some View {
        let selected = selection?.contains(track.id) == true
        return HStack(spacing: 8) {
            if selection != nil {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle").font(.system(size: 22))
                    .foregroundStyle(selected ? Theme.seed : Theme.body)
            }
            TrackRowContent(track: track, highlighted: player.current?.id == track.id)
            right()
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
                player.play(all, startAt: index, title: title)
            }
        }
        .onLongPressGesture { if selection == nil { withAnimation { selection = [track.id] } } }
    }

    private func selectableTracks(_ m: Model) -> [Track] {
        var seen = Set<String>()
        return (m.recent.map(\.track) + m.topTracks.prefix(5).map(\.track)).filter { seen.insert($0.id).inserted }
    }

    private func selectedTracks(_ m: Model) -> [Track] { selectableTracks(m).filter { selection?.contains($0.id) == true } }

    private func selectionBar(_ m: Model, _ ids: Set<String>) -> some View {
        HStack(spacing: 12) {
            Button { withAnimation { selection = nil } } label: { Image(icon: "xmark").foregroundStyle(.white).frame(width: 32, height: 32) }
            Text("\(ids.count) selecionadas").font(Theme.poppins(16, .medium)).foregroundStyle(.white)
            Spacer()
            Button {
                let all = Set(selectableTracks(m).map(\.id))
                withAnimation { selection = ids == all ? nil : all }
            } label: { Image(systemName: "checklist").foregroundStyle(.white).frame(width: 32, height: 32) }
            Button { showSelectionActions = true } label: { Image(icon: "ellipsis").foregroundStyle(.white).frame(width: 32, height: 32) }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(Color.black.ignoresSafeArea(edges: .top))
    }

    private func selectionSheet(_ m: Model) -> some View {
        let chosen = selectedTracks(m)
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

    // MARK: Receipt

    private func receiptPeriod(_ m: Model) -> String { offset == 0 ? dayRange.label : Analytics.periodSpan(m.start, m.end) }

    private func receipt(_ m: Model) -> ListeningReceipt {
        let top = Array(m.topTracks.prefix(10))
        return ListeningReceipt(
            period: receiptPeriod(m),
            orderNumber: m.stats.plays > 0 ? m.stats.plays : top.reduce(0) { $0 + $1.playCount },
            name: nil,
            printedOn: Date(),
            lines: top.map { ListeningReceipt.Line(plays: $0.playCount, item: ListeningReceipt.item($0.track), durationSeconds: ListeningReceipt.seconds($0.track)) },
            seed: ListeningReceipt.fnv1a(top.map(\.track.title).joined(separator: "|"))
        )
    }
}

// MARK: - Entry card (WrappedEntryCard.kt's EntryCard)

struct EntryCard<Picture: View>: View {
    let title: String
    let subtitle: String
    let icon: String
    let action: () -> Void
    @ViewBuilder let picture: () -> Picture

    var body: some View {
        Button(action: action) {
            HStack(spacing: 0) {
                picture().frame(width: 68, height: 68).clipShape(RoundedRectangle(cornerRadius: 4))
                Spacer().frame(width: 14)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(Theme.poppins(13, .semibold)).foregroundStyle(.white).lineLimit(1)
                    Text(subtitle).font(Theme.poppins(11)).foregroundStyle(Theme.body).lineLimit(2).multilineTextAlignment(.leading)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Spacer().frame(width: 12)
                Image(systemName: icon).font(.system(size: 18, weight: .semibold)).foregroundStyle(.black)
                    .frame(width: 44, height: 44).background(Theme.seed, in: Circle())
            }
            .padding(14)
            .background(Theme.surfaceHigh, in: RoundedRectangle(cornerRadius: 12))
            .shadow(color: .black.opacity(0.3), radius: 2, y: 1)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Five images mosaic (FiveImagesComponent, portrait)

struct MosaicItem: Identifiable {
    let id: String
    let image: URL?
    let title: String
    let subtitle: String
    let third: String?
    let destination: AnyView
    let enabled: Bool
}

struct FiveImages: View {
    let items: [MosaicItem]

    var body: some View {
        VStack(spacing: 0) {
            if let first = items.first { tile(first).aspectRatio(2, contentMode: .fit) }
            let rest = Array(items.dropFirst())
            ForEach(Array(stride(from: 0, to: rest.count, by: 2)), id: \.self) { i in
                if i + 1 < rest.count {
                    HStack(spacing: 0) {
                        tile(rest[i]).aspectRatio(1, contentMode: .fit)
                        tile(rest[i + 1]).aspectRatio(1, contentMode: .fit)
                    }
                } else {
                    tile(rest[i]).aspectRatio(2, contentMode: .fit)
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 4))
    }

    private func tile(_ item: MosaicItem) -> some View {
        NavigationLink { item.destination } label: {
            Color.clear
                .overlay(AsyncImage(url: item.image) { $0.resizable().scaledToFill() } placeholder: { Theme.surfaceHigh })
                .overlay(LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom))
                .overlay(alignment: .bottomLeading) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.title).font(Theme.poppins(14, .semibold)).foregroundStyle(.white).lineLimit(1)
                        Text(item.subtitle).font(Theme.poppins(11)).foregroundStyle(.white).lineLimit(1)
                        if let third = item.third { Text(third).font(Theme.poppins(11)).foregroundStyle(Theme.body).lineLimit(1) }
                    }
                    .padding(12)
                }
                .clipped()
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!item.enabled)
    }
}

// MARK: - "Mais": the full top list (LibraryDynamicPlaylistScreen, TopTracks/TopArtists/TopAlbums)

struct TopListView: View {
    @EnvironmentObject private var player: PlayerEngine
    @ObservedObject private var library = Library.shared
    @Environment(\.dismiss) private var dismiss
    let kind: StatsView.TopKind
    let dayRange: Analytics.DayRange
    let start: Date
    let end: Date
    @State private var query = ""
    @State private var searching = false
    @State private var menuTrack: Track?

    private var title: String {
        switch kind { case .tracks: "Suas top faixas"; case .artists: "Seus top artistas"; case .albums: "Seus top álbuns" }
    }

    private func matches(_ text: String, _ artist: String) -> Bool {
        query.isEmpty || !searching || text.localizedCaseInsensitiveContains(query) || artist.localizedCaseInsensitiveContains(query)
    }

    var body: some View {
        let samples = Analytics.events(library.plays, from: start, to: end)
        List {
            switch kind {
            case .tracks:
                let all = Analytics.topTracks(samples)
                ForEach(Array(all.enumerated()).filter { matches($0.element.track.title, $0.element.track.artist) }, id: \.element.id) { i, t in
                    HStack(spacing: 8) {
                        TrackRowContent(track: t.track, highlighted: player.current?.id == t.track.id)
                        Button { menuTrack = t.track } label: { Image(systemName: "ellipsis").foregroundStyle(.white).frame(width: 36, height: 36) }
                            .buttonStyle(.plain)
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { player.play(all.map(\.track), startAt: i, title: title) }
                    .listRowBackground(Theme.background)
                }
            case .artists:
                ForEach(Analytics.topArtists(samples, meta: library.songMeta).filter { matches($0.name, "") }) { a in
                    NavigationLink { ArtistView(browseId: a.channelId ?? "", fallbackName: a.name) } label: {
                        HStack(spacing: 12) {
                            AsyncImage(url: a.channelId.flatMap { library.artistThumbs[$0] }) { $0.resizable().scaledToFill() } placeholder: { Theme.surfaceHigh }
                                .frame(width: 50, height: 50).clipShape(Circle())
                            Text(a.name).font(Theme.poppins(16, .medium)).foregroundStyle(.white).lineLimit(1)
                            Spacer()
                            Text("\(a.playCount) reproduções").font(Theme.poppins(11)).foregroundStyle(Theme.body).padding(.horizontal, 8)
                        }
                    }
                    .disabled(a.channelId == nil)
                    .onAppear { if let id = a.channelId { library.ensureArtistThumb(id) } }
                    .listRowBackground(Theme.background)
                }
            case .albums:
                ForEach(Analytics.topAlbums(samples, meta: library.songMeta).filter { matches($0.title, $0.artist) }) { a in
                    NavigationLink { AlbumView(browseId: a.browseId) } label: {
                        HStack(spacing: 12) {
                            AsyncImage(url: a.thumbnail) { $0.resizable().scaledToFill() } placeholder: { Theme.surfaceHigh }
                                .frame(width: 50, height: 50).clipShape(RoundedRectangle(cornerRadius: 4))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(a.title).font(Theme.poppins(16, .medium)).foregroundStyle(.white).lineLimit(1)
                                Text(a.artist).font(Theme.poppins(13)).foregroundStyle(Theme.body).lineLimit(1)
                            }
                            Spacer()
                            Text("\(a.playCount) reproduções").font(Theme.poppins(11)).foregroundStyle(Theme.body).padding(.horizontal, 8)
                        }
                    }
                    .listRowBackground(Theme.background)
                }
            }
            Color.clear.frame(height: 140).listRowBackground(Theme.background)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(Theme.background)
        .searchable(text: $query, isPresented: $searching)
        .toolbar {
            ToolbarItem(placement: .principal) {
                VStack(spacing: 0) {
                    Text(title).font(Theme.poppins(18, .medium)).foregroundStyle(.white).lineLimit(1)
                    Text("\(dayRange.label) (\(Analytics.numericSpan(start, end)))").font(Theme.poppins(11)).foregroundStyle(Theme.body).lineLimit(1)
                }
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $menuTrack) { track in List { TrackMenuItems(track: track) }.presentationDetents([.medium]) }
    }
}
