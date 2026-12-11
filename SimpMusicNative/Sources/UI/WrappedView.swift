import SwiftUI

// SimpMusic Wrapped (ui/screen/home/wrapped): a year-in-review story reel, ten cards drawn from the
// local listening history, auto-advancing (6 s, 30 s on the share card), tap left/right, hold to
// pause, swipe; save/share the current card as an image. Colours are a dark scheme seeded by the
// top track's artwork (WrappedTheme), type is the app's typo() scale.

// MARK: - Theme

/// rememberDynamicColorScheme(seed, isDark = true, Vibrant): the roles the reel reads.
struct WrappedScheme {
    let background, primary, onPrimary, onSurface, onSurfaceVariant, outlineVariant: Color
    let containerLow, container, containerHigh, containerHighest, secondaryContainer, onSecondaryContainer: Color

    init(seed: Color) {
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(seed).getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        let sat = min(max(s, 0.3), 0.85)
        func tone(_ sat: CGFloat, _ bri: CGFloat) -> Color { Color(UIColor(hue: h, saturation: sat, brightness: bri, alpha: 1)) }
        background = tone(sat * 0.45, 0.075)
        containerLow = tone(sat * 0.35, 0.11)
        container = tone(sat * 0.35, 0.13)
        containerHigh = tone(sat * 0.32, 0.17)
        containerHighest = tone(sat * 0.30, 0.22)
        primary = tone(max(0.38, sat * 0.6), 0.93)
        onPrimary = tone(min(1, sat * 1.1), 0.24)
        onSurface = tone(0.06, 0.92)
        onSurfaceVariant = tone(0.12, 0.80)
        outlineVariant = tone(0.18, 0.30)
        secondaryContainer = tone(sat * 0.35, 0.30)
        onSecondaryContainer = tone(0.10, 0.90)
    }
}

/// typo(): title colour white, body colour #A8A8A8.
private enum WT {
    static let title = Color.white
    static let body = Theme.body
    static func titleLarge(_ size: CGFloat = 25) -> Font { Theme.poppins(size, .bold) }
    static let titleMedium = Theme.poppins(18, .bold)
    static let titleSmall = Theme.poppins(13, .bold)
    static let bodyMedium = Theme.poppins(13)
    static let bodySmall = Theme.poppins(11)
    static let labelMedium = Theme.poppins(16, .bold)
    static let padding: CGFloat = 20
}

/// Artwork is downloaded once into memory so the share image (ImageRenderer cannot wait for
/// AsyncImage) carries the covers.
@MainActor
final class WrappedImages: ObservableObject {
    static let shared = WrappedImages()
    @Published private(set) var images: [URL: UIImage] = [:]
    private var loading = Set<URL>()

    func load(_ urls: [URL]) {
        for url in urls where images[url] == nil && loading.insert(url).inserted {
            Task {
                if let (data, _) = try? await Net.session.data(from: url), let image = UIImage(data: data) { images[url] = image }
                loading.remove(url)
            }
        }
    }
}

/// WrappedArtwork: crop-filled cover under a faint 3 dp scanline.
private struct WrappedArtwork: View {
    let url: URL?
    let scheme: WrappedScheme
    @ObservedObject private var store = WrappedImages.shared

    var body: some View {
        Color.clear
            .overlay {
                if let url, let image = store.images[url] {
                    Image(uiImage: image).resizable().scaledToFill()
                }
            }
            .clipped()
            .overlay(Scanlines(color: scheme.onSurface.opacity(0.028)))
    }
}

private struct Scanlines: View {
    let color: Color
    var body: some View {
        Canvas { ctx, size in
            var y: CGFloat = 0
            while y < size.height {
                ctx.fill(Path(CGRect(x: 0, y: y, width: size.width, height: 1)), with: .color(color))
                y += 3
            }
        }
        .allowsHitTesting(false)
    }
}

/// WrappedEyebrow: uppercase, bold, 0.22 em tracking.
private struct Eyebrow: View {
    let text: String
    var body: some View {
        Text(text.uppercased()).font(Theme.poppins(11, .bold)).tracking(11 * 0.22).foregroundStyle(WT.body)
    }
}

/// Column with Compose-style weights: fixed children take their height, weighted ones share the rest.
private struct WeightKey: LayoutValueKey { static let defaultValue: CGFloat? = nil }
private extension View {
    func weight(_ w: CGFloat) -> some View { layoutValue(key: WeightKey.self, value: w) }
}

private struct WeightedColumn: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let width = bounds.width
        var heights: [CGFloat?] = []
        var fixed: CGFloat = 0, weights: CGFloat = 0
        for sub in subviews {
            if let w = sub[WeightKey.self] { weights += w; heights.append(nil) } else {
                let h = sub.sizeThatFits(ProposedViewSize(width: width, height: nil)).height
                heights.append(h); fixed += h
            }
        }
        let free = max(0, bounds.height - fixed)
        var y = bounds.minY
        for (i, sub) in subviews.enumerated() {
            let h = heights[i] ?? free * (sub[WeightKey.self] ?? 0) / max(weights, .ulpOfOne)
            sub.place(at: CGPoint(x: bounds.minX, y: y), proposal: ProposedViewSize(width: width, height: h))
            y += h
        }
    }
}

private func gap(_ h: CGFloat) -> some View { Color.clear.frame(height: h) }

private func plays(_ n: Int) -> String { "\(WrappedFormat.count(n)) reproduções" }

private let archetypeNames = ["ASSÍDUO", "EXPLORADOR", "ONÍVORO", "DEVOTO", "MERGULHADOR"]

// MARK: - Screen

struct WrappedView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var library = Library.shared
    @StateObject private var tint = ArtworkColor()
    @State private var state: WrappedState?
    @State private var thumbnails: [String: URL] = [:]
    var startCard = 0
    var paused = false

    var body: some View {
        let scheme = WrappedScheme(seed: state?.ready?.topTracks.first == nil ? Theme.seed : tint.color)
        ZStack {
            scheme.background.ignoresSafeArea()
            switch state {
            case nil:
                ProgressView().tint(.white)
            case .notEnoughData(_, let days, let required):
                WrappedNotEnoughData(activeDays: days, requiredDays: required, scheme: scheme) { dismiss() }
            case .ready(let year):
                WrappedReel(wrapped: withThumbnails(year), scheme: scheme, startCard: startCard, paused: paused) { dismiss() }
            }
        }
        .preferredColorScheme(.dark)
        .animation(.easeInOut(duration: 0.8), value: tint.color)
        .onAppear { library.backfillMeta(); recompute() }
        .onChange(of: library.plays.count) { _ in recompute() }
        .onChange(of: library.songMeta.count) { _ in recompute() }
    }

    private func withThumbnails(_ year: WrappedYear) -> WrappedYear {
        var y = year
        for i in y.topArtists.indices { y.topArtists[i].thumbnail = thumbnails[y.topArtists[i].key] }
        return y
    }

    private func recompute() {
        let s = WrappedState.compose(plays: library.plays, meta: library.songMeta)
        state = s
        guard let year = s.ready else { return }
        tint.update(year.topTracks.first?.track.artworkLarge)
        WrappedImages.shared.load(year.mosaicArtwork + year.topTracks.compactMap(\.track.artworkLarge) + [year.biggestDay?.topTrack?.artworkLarge].compactMap { $0 })
        // resolveArtist: the artist's picture comes from its YouTube page.
        for artist in year.topArtists where thumbnails[artist.key] == nil {
            guard let id = artist.channelId else { continue }
            Task {
                guard let page = try? await InnerTube.shared.artist(id), let url = page.thumbnail else { return }
                thumbnails[artist.key] = url
                WrappedImages.shared.load([url])
            }
        }
    }
}

// MARK: - Reel

private struct WrappedReel: View {
    let wrapped: WrappedYear
    let scheme: WrappedScheme
    let startCard: Int
    let paused: Bool
    let onClose: () -> Void

    @State private var page = 0
    @State private var progress: Double = 0
    @State private var pressed = false
    @State private var busy = false
    @State private var slotSize: CGSize = .zero
    @State private var shareItem: ShareImage?
    @State private var toast: String?
    @State private var started = false
    private let timer = Timer.publish(every: 1.0 / 30, on: .main, in: .common).autoconnect()

    private var cards: [WrappedYear.Card] { wrapped.cards }
    private var isShareCard: Bool { cards.indices.contains(page) && cards[page] == .share }

    var body: some View {
        ZStack(alignment: .top) {
            VStack(spacing: 0) {
                Color.clear.frame(height: 72)
                TabView(selection: $page) {
                    ForEach(Array(cards.enumerated()), id: \.element) { index, card in
                        GeometryReader { geo in
                            slot(card).frame(width: geo.size.width, height: geo.size.height)
                                .onAppear { slotSize = geo.size }
                        }
                        .tag(index)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .simultaneousGesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { _ in pressed = true }
                        .onEnded { value in
                            pressed = false
                            guard abs(value.translation.width) < 10, abs(value.translation.height) < 10 else { return }
                            // The share card's own buttons sit in the bottom strip.
                            if isShareCard && value.location.y > slotSize.height - 74 { return }
                            go(value.location.x > slotSize.width / 2 ? page + 1 : page - 1)
                        }
                )
            }
            LinearGradient(stops: [.init(color: scheme.background.opacity(0.62), location: 0),
                                   .init(color: scheme.background.opacity(0.28), location: 0.52),
                                   .init(color: scheme.background.opacity(0), location: 1)],
                           startPoint: .top, endPoint: .bottom)
                .frame(height: 118).allowsHitTesting(false)
            header
            if !isShareCard { footer.frame(maxHeight: .infinity, alignment: .bottom) }
            if let toast {
                Text(toast).font(Theme.bodyMedium).foregroundStyle(.black)
                    .padding(.horizontal, 16).padding(.vertical, 10).background(Color.white, in: Capsule())
                    .frame(maxHeight: .infinity, alignment: .bottom).padding(.bottom, 110)
            }
        }
        .onAppear {
            guard !started else { return }
            started = true
            page = min(max(startCard, 0), cards.count - 1)
        }
        .onChange(of: page) { _ in progress = 0 }
        .onReceive(timer) { _ in
            guard !paused, !pressed, !busy, shareItem == nil else { return }
            progress += (1.0 / 30) / (isShareCard ? 30 : 6)
            if progress >= 1 { go(page + 1) }
        }
        .sheet(item: $shareItem, onDismiss: { busy = false }) { item in
            WrappedActivitySheet(items: [item.image]).presentationDetents([.medium, .large])
        }
    }

    private func go(_ target: Int) {
        if target < 0 { return }
        if target >= cards.count { onClose(); return }
        withAnimation(.easeInOut(duration: 0.3)) { page = target }
        progress = 0
    }

    @ViewBuilder
    private func slot(_ card: WrappedYear.Card) -> some View {
        let content = cardView(card)
        if card == .share {
            content
        } else {
            content.frame(maxWidth: .infinity, maxHeight: .infinity).background(scheme.background).padding(.bottom, 74)
        }
    }

    @ViewBuilder
    private func cardView(_ card: WrappedYear.Card) -> some View {
        switch card {
        case .opening: OpeningCard(w: wrapped, s: scheme)
        case .minutes: MinutesCard(w: wrapped, s: scheme)
        case .topTracks: TopTracksCard(w: wrapped, s: scheme)
        case .topArtists: TopArtistsCard(w: wrapped, s: scheme)
        case .topAlbums: TopAlbumsCard(w: wrapped, s: scheme)
        case .clock: ClockCard(w: wrapped, s: scheme)
        case .biggestDay: BiggestDayCard(w: wrapped, s: scheme)
        case .type: TypeCard(w: wrapped, s: scheme)
        case .decades: DecadesCard(w: wrapped, s: scheme)
        case .share: ShareCard(w: wrapped, s: scheme, onSave: save, onShare: share)
        }
    }

    // MARK: Capture (rememberWrappedShare)

    /// The footer captures the card content; the share card captures only its poster.
    private func capture() -> UIImage? {
        guard cards.indices.contains(page) else { return nil }
        let card = cards[page]
        let view: AnyView
        if card == .share {
            let size = ShareCard.posterSize(in: CGSize(width: slotSize.width, height: slotSize.height - 14 - 16 - 74))
            view = AnyView(SharePoster(w: wrapped, s: scheme).frame(width: size.width, height: size.height))
        } else {
            view = AnyView(cardView(card).frame(width: slotSize.width, height: max(1, slotSize.height - 74)).background(scheme.background))
        }
        let renderer = ImageRenderer(content: view.environment(\.colorScheme, .dark))
        renderer.scale = 3
        return renderer.uiImage
    }

    private func share() {
        busy = true
        guard let image = capture() else { show("Não foi possível compartilhar a imagem"); busy = false; return }
        shareItem = ShareImage(image: image)
    }

    private func save() {
        busy = true
        guard let image = capture() else { show("Não foi possível salvar a imagem"); busy = false; return }
        PhotoSaver.save(image) { ok in
            show(ok ? "Salvo nas suas fotos" : "Não foi possível salvar a imagem")
            busy = false
        }
    }

    private func show(_ text: String) {
        withAnimation { toast = text }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { withAnimation { if toast == text { toast = nil } } }
    }

    // MARK: Header / footer

    private var header: some View {
        VStack(spacing: 0) {
            gap(12)
            HStack(spacing: 3) {
                ForEach(cards.indices, id: \.self) { i in
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(scheme.onSurface.opacity(0.24))
                            Capsule().fill(scheme.onSurface)
                                .frame(width: geo.size.width * (i < page ? 1 : i == page ? min(max(progress, 0), 1) : 0))
                        }
                    }
                    .frame(height: 3)
                }
            }
            .padding(.horizontal, 14)
            gap(9)
            HStack {
                Eyebrow(text: "Wrapped \(wrapped.year)")
                Spacer()
                Button(action: onClose) {
                    Image(icon: "xmark").font(.system(size: 20, weight: .semibold)).foregroundStyle(scheme.onSurface)
                        .frame(width: 48, height: 48)
                        .background(.ultraThinMaterial, in: Circle())
                        .overlay(Circle().stroke(.white.opacity(0.3), lineWidth: 1))
                }
            }
            .padding(.horizontal, 20)
            .frame(height: 48)
        }
        .frame(height: 72)
    }

    private var footer: some View {
        HStack {
            Text(page == 0 ? "Toque para começar" : "Toque para continuar").font(WT.bodySmall).foregroundStyle(WT.body)
            Spacer()
            Button(action: share) {
                HStack(spacing: 8) {
                    Image(icon: "square.and.arrow.up").font(.system(size: 15))
                    Text("Compartilhar").font(WT.titleSmall)
                }
                .foregroundStyle(scheme.onSurface)
                .padding(.horizontal, 18).frame(height: 40)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().stroke(.white.opacity(0.25), lineWidth: 1))
            }
        }
        .padding(.horizontal, 24).padding(.bottom, 34)
        .frame(height: 74)
    }
}

private struct ShareImage: Identifiable { let id = UUID(); let image: UIImage }

private struct WrappedActivitySheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: items, applicationActivities: nil) }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

// MARK: - 01 Opening

private struct OpeningCard: View {
    let w: WrappedYear
    let s: WrappedScheme

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            s.background
            GeometryReader { geo in
                let urls = w.mosaicArtwork
                if !urls.isEmpty {
                    let tileW = geo.size.width / 4, tileH = tileW * 1.443
                    let rows = Int(ceil(geo.size.height / tileH))
                    VStack(spacing: 0) {
                        ForEach(0 ..< rows, id: \.self) { row in
                            HStack(spacing: 0) {
                                ForEach(0 ..< 4, id: \.self) { col in
                                    WrappedArtwork(url: urls[(row * 4 + col) % urls.count], scheme: s).frame(width: tileW, height: tileH)
                                }
                            }
                        }
                    }
                }
            }
            LinearGradient(stops: [.init(color: s.background.opacity(0.28), location: 0), .init(color: s.background.opacity(0.60), location: 0.42),
                                   .init(color: s.background.opacity(0.95), location: 0.80), .init(color: s.background, location: 1)],
                           startPoint: .top, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 0) {
                Eyebrow(text: "Seu ano na música")
                gap(10)
                Text(String(w.year)).font(WT.titleLarge(152)).tracking(-0.055 * 152).foregroundStyle(WT.title)
                    .lineLimit(1).minimumScaleFactor(64.0 / 152).frame(height: 152 * 0.8).offset(x: -10)
                gap(16)
                (Text("Você abriu o SimpMusic em ")
                    + Text("\(WrappedFormat.count(w.stats.activeDays)) de \(WrappedFormat.count(w.daysInYear)) dias").foregroundStyle(s.onSurface)
                    + Text(". \(WrappedFormat.count(w.stats.distinctTracks)) músicas passaram por aqui."))
                    .font(WT.bodyMedium).foregroundStyle(WT.body).lineSpacing(13 * 0.3)
                    .frame(maxWidth: 280, alignment: .leading)
            }
            .padding(.leading, WT.padding).padding(.bottom, 22)
        }
        .clipped()
    }
}

// MARK: - 02 Minutes

private struct MinutesCard: View {
    let w: WrappedYear
    let s: WrappedScheme

    var body: some View {
        let seconds = Int(w.stats.listenedSeconds)
        WeightedColumn {
            Color.clear.weight(1.10)
            Eyebrow(text: "Quanto do ano você passou ouvindo").padding(.horizontal, WT.padding)
            gap(24)
            VStack(alignment: .leading, spacing: 0) {
                Text(WrappedFormat.count(seconds / 60)).font(WT.titleLarge(106)).tracking(-0.045 * 106).foregroundStyle(WT.title)
                    .lineLimit(1).minimumScaleFactor(44.0 / 106).frame(height: 106 * 0.92)
                gap(12)
                Text("MINUTOS").font(WT.labelMedium).tracking(16 * 0.34).foregroundStyle(s.primary).padding(.leading, 4)
            }
            .padding(.leading, 16).padding(.top, 8).padding(.bottom, 68)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                ZStack {
                    WrappedArtwork(url: w.topTracks.first?.track.artworkLarge, scheme: s)
                    LinearGradient(stops: [.init(color: s.background.opacity(0.40), location: 0), .init(color: s.background.opacity(0.62), location: 0.46),
                                           .init(color: s.background.opacity(0.78), location: 1)], startPoint: .top, endPoint: .bottom)
                }
            }
            Color.clear.weight(0.32)
            Text("\(WrappedFormat.count(seconds / 86_400)) dias inteiros. O que você pulou antes do primeiro quinto não conta — este é o tempo em que você realmente ficou.")
                .font(WT.bodyMedium).foregroundStyle(WT.body).lineSpacing(13 * 0.35)
                .padding(.leading, WT.padding).padding(.trailing, 24)
            Color.clear.weight(1.00)
        }
    }
}

// MARK: - 03 Top tracks

private struct TopTracksCard: View {
    let w: WrappedYear
    let s: WrappedScheme

    private func subtitle(_ t: WrappedYear.TrackRow) -> String {
        t.track.artist.isEmpty ? plays(t.playCount) : "\(t.track.artist) · \(plays(t.playCount))"
    }

    var body: some View {
        if let leader = w.topTracks.first {
            let runners = Array(w.topTracks.dropFirst())
            ZStack(alignment: .top) {
                s.background
                GeometryReader { geo in
                    ZStack {
                        WrappedArtwork(url: leader.track.artworkLarge, scheme: s)
                        LinearGradient(stops: [.init(color: s.background.opacity(0.37), location: 0), .init(color: s.background.opacity(0.30), location: 0.079),
                                               .init(color: s.background.opacity(0.10), location: 0.268), .init(color: s.background.opacity(0.86), location: 0.835),
                                               .init(color: s.background, location: 1)], startPoint: .top, endPoint: .bottom)
                    }
                    .frame(height: geo.size.height * 0.57)
                }
                WeightedColumn {
                    gap(14)
                    Eyebrow(text: "As cinco que você não conseguiu largar").padding(.horizontal, WT.padding)
                    Color.clear.weight(1.85)
                    VStack(alignment: .leading, spacing: 0) {
                        HStack(alignment: .bottom, spacing: 12) {
                            Text("\(leader.rank)").font(WT.titleLarge(62)).foregroundStyle(s.primary)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(leader.track.title).font(WT.titleLarge()).foregroundStyle(WT.title).lineLimit(2)
                                Text(subtitle(leader)).font(WT.bodyMedium).foregroundStyle(WT.body).lineLimit(1)
                            }
                            .padding(.bottom, 10)
                        }
                        if !runners.isEmpty {
                            gap(22)
                            Rectangle().fill(s.outlineVariant).frame(height: 1)
                            gap(18)
                            VStack(alignment: .leading, spacing: 13) {
                                ForEach(runners) { t in
                                    HStack(spacing: 12) {
                                        Text("\(t.rank)").font(Theme.poppins(11, .bold)).foregroundStyle(WT.body).frame(width: 14, alignment: .leading)
                                        WrappedArtwork(url: t.track.artworkLarge, scheme: s).frame(width: 30, height: 30)
                                        VStack(alignment: .leading, spacing: 0) {
                                            Text(t.track.title).font(WT.titleSmall).foregroundStyle(WT.title).lineLimit(1)
                                            Text(subtitle(t)).font(WT.bodySmall).foregroundStyle(WT.body).lineLimit(1)
                                        }
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    }
                                }
                            }
                        }
                    }
                    .padding(.horizontal, WT.padding)
                    Color.clear.weight(1.00)
                }
            }
            .clipped()
        }
    }
}

// MARK: - 04 Top artists

private struct TopArtistsCard: View {
    let w: WrappedYear
    let s: WrappedScheme

    var body: some View {
        if let leader = w.topArtists.first {
            ZStack(alignment: .top) {
                s.background
                GeometryReader { geo in
                    ZStack {
                        WrappedArtwork(url: leader.thumbnail, scheme: s)
                        LinearGradient(stops: [.init(color: s.background.opacity(0.40), location: 0), .init(color: s.background.opacity(0.32), location: 0.082),
                                               .init(color: s.background.opacity(0.10), location: 0.243), .init(color: s.background.opacity(0.88), location: 0.816),
                                               .init(color: s.background, location: 1)], startPoint: .top, endPoint: .bottom)
                    }
                    .frame(height: geo.size.height * 0.70)
                }
                WeightedColumn {
                    gap(14)
                    Eyebrow(text: "Seu número um, com folga").padding(.horizontal, WT.padding)
                    Color.clear.weight(3.50)
                    Text(leader.name).font(WT.titleLarge(47)).tracking(-0.025 * 47).foregroundStyle(WT.title)
                        .lineLimit(1).minimumScaleFactor(22.0 / 47)
                        .padding(.leading, 16).padding(.trailing, WT.padding)
                    gap(12)
                    meta(leader).padding(.horizontal, WT.padding)
                    Color.clear.weight(0.85)
                    VStack(alignment: .leading, spacing: 14) {
                        ForEach(w.topArtists.dropFirst()) { a in
                            HStack(spacing: 11) {
                                Text("\(a.rank)").font(Theme.poppins(11, .bold)).foregroundStyle(WT.body).frame(width: 12, alignment: .leading)
                                WrappedArtwork(url: a.thumbnail, scheme: s).frame(width: 26, height: 26).clipShape(Circle())
                                Text(a.name).font(WT.titleSmall).foregroundStyle(WT.title).lineLimit(1)
                            }
                        }
                    }
                    .padding(.horizontal, WT.padding)
                    Color.clear.weight(1.00)
                }
            }
            .clipped()
        }
    }

    private func meta(_ a: WrappedYear.ArtistRow) -> some View {
        var text = Text("\(plays(a.playCount)) · \(Analytics.listeningTime(a.seconds))")
        if a.wasTopArtistLastYear { text = text + Text(" · ") + Text("melhor artista dois anos seguidos").foregroundStyle(s.primary) }
        return text.font(WT.bodyMedium).foregroundStyle(WT.body).lineSpacing(13 * 0.2)
    }
}

// MARK: - 05 Top albums

private struct TopAlbumsCard: View {
    let w: WrappedYear
    let s: WrappedScheme

    var body: some View {
        if let leader = w.topAlbums.first {
            let rows = stride(from: 1, to: w.topAlbums.count, by: 2).map { Array(w.topAlbums[$0 ..< min($0 + 2, w.topAlbums.count)]) }
            ZStack(alignment: .topLeading) {
                s.background
                WeightedColumn {
                    Color.clear.weight(46)
                    WeightedColumn {
                        banner(leader).weight(250)
                        ForEach(rows.indices, id: \.self) { i in
                            HStack(spacing: 0) {
                                ForEach(rows[i]) { album in WrappedArtwork(url: album.thumbnail, scheme: s).frame(maxWidth: .infinity, maxHeight: .infinity) }
                            }
                            .weight(195)
                        }
                    }
                    .weight(250 + 195 * CGFloat(rows.count))
                    Color.clear.weight(12)
                }
                LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: s.background, location: 0.62), .init(color: s.background, location: 1)],
                               startPoint: .top, endPoint: .bottom)
                    .frame(height: 130).frame(maxHeight: .infinity, alignment: .bottom)
                Eyebrow(text: "Os discos aos quais você sempre voltou").padding(.horizontal, WT.padding).padding(.top, 14)
            }
            .clipped()
        }
    }

    private func banner(_ a: WrappedYear.AlbumRow) -> some View {
        ZStack(alignment: .bottomLeading) {
            WrappedArtwork(url: a.thumbnail, scheme: s)
            LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .clear, location: 0.26),
                                   .init(color: s.background.opacity(0.58), location: 0.58), .init(color: s.background.opacity(0.94), location: 1)],
                           startPoint: .top, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 3) {
                Text(a.title).font(WT.titleMedium).foregroundStyle(WT.title).lineLimit(2)
                Text(a.artist.isEmpty ? plays(a.playCount) : "\(a.artist) · \(plays(a.playCount))").font(WT.bodyMedium).foregroundStyle(WT.body).lineLimit(1)
            }
            .padding(.horizontal, WT.padding).padding(.bottom, 31)
        }
    }
}

// MARK: - 06 Clock

private struct ClockCard: View {
    let w: WrappedYear
    let s: WrappedScheme

    private var bandLabel: String {
        switch w.clock.band {
        case .night: "da turma da madrugada"
        case .morning: "da turma da manhã"
        case .afternoon: "da turma da tarde"
        case .evening: "da turma da noite"
        }
    }

    var body: some View {
        let use24 = WrappedFormat.use24Hour
        let band = w.clock.band
        WeightedColumn {
            gap(14)
            Eyebrow(text: "Quando a música realmente aconteceu").padding(.horizontal, WT.padding)
            GeometryReader { geo in
                let d = min(geo.size.width * 1.08, geo.size.height)
                ring(use24).frame(width: d, height: d).position(x: geo.size.width / 2, y: geo.size.height / 2)
            }
            .weight(1)
            VStack(alignment: .leading, spacing: 12) {
                Text("Você é\n\(bandLabel)").font(WT.titleLarge()).tracking(-0.015 * 25).foregroundStyle(WT.title)
                Text("\(WrappedFormat.percent(w.clock.bandShare)) de tudo o que você tocou ficou entre \(WrappedFormat.hourLabel(band.startHour, use24)) e \(WrappedFormat.hourLabel(band.endHour % 24, use24)).")
                    .font(WT.bodyMedium).foregroundStyle(WT.body).lineSpacing(13 * 0.3)
            }
            .padding(.horizontal, WT.padding)
            gap(22)
        }
    }

    private func ring(_ use24: Bool) -> some View {
        let hours = w.clock.playsByHour.count == 24 ? w.clock.playsByHour : Array(repeating: 0, count: 24)
        let maxCount = max(hours.max() ?? 1, 1)
        let meridiem = WrappedFormat.hourMeridiem(w.clock.peakHour, use24)
        return ZStack {
            Canvas { ctx, size in
                let c = CGPoint(x: size.width / 2, y: size.height / 2)
                let outer = min(size.width, size.height) / 2, inner = outer * 0.41
                for (hour, count) in hours.enumerated() {
                    let start = Double(hour) * 15 + 1.1 - 90, sweep = 15 - 2.2
                    ctx.fill(wedge(c, inner, outer, start, sweep), with: .color(s.onSurfaceVariant.opacity(0.10)))
                    if count > 0 {
                        let r = inner + (outer - inner) * CGFloat(count) / CGFloat(maxCount)
                        ctx.fill(wedge(c, inner, r, start, sweep),
                                 with: .color(Double(count) > Double(maxCount) * 0.55 ? s.primary : s.primary.opacity(0.45)))
                    }
                }
            }
            VStack(spacing: 4) {
                (Text(WrappedFormat.hourNumber(w.clock.peakHour, use24))
                    + (meridiem.isEmpty ? Text("") : Text(" \(meridiem)").font(WT.titleLarge(21))))
                    .font(WT.titleLarge(52)).foregroundStyle(WT.title)
                Text("HORA DE PICO").font(WT.bodySmall).tracking(11 * 0.16).foregroundStyle(WT.body)
            }
        }
    }

    private func wedge(_ c: CGPoint, _ inner: CGFloat, _ outer: CGFloat, _ startDeg: Double, _ sweepDeg: Double) -> Path {
        var p = Path()
        let steps = 6
        for i in 0 ... steps {
            let a = (startDeg + sweepDeg * Double(i) / Double(steps)) * .pi / 180
            let pt = CGPoint(x: c.x + cos(a) * outer, y: c.y + sin(a) * outer)
            if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
        }
        for i in stride(from: steps, through: 0, by: -1) {
            let a = (startDeg + sweepDeg * Double(i) / Double(steps)) * .pi / 180
            p.addLine(to: CGPoint(x: c.x + cos(a) * inner, y: c.y + sin(a) * inner))
        }
        p.closeSubpath()
        return p
    }
}

// MARK: - 07 Biggest day

private struct BiggestDayCard: View {
    let w: WrappedYear
    let s: WrappedScheme

    var body: some View {
        if let day = w.biggestDay {
            let comps = Calendar.current.dateComponents([.day, .month], from: day.date)
            let fraction = day.plays <= 0 ? 0 : min(max(Double(day.typicalPlays) / Double(day.plays), 0.04), 1)
            WeightedColumn {
                gap(14)
                Eyebrow(text: "Um dia superou todos os outros").padding(.horizontal, WT.padding)
                Color.clear.weight(1.60)
                VStack(alignment: .leading, spacing: 0) {
                    Text("\(comps.day ?? 1)").frame(height: 88 * 0.86)
                    Text(Analytics.monthShort[(comps.month ?? 1) - 1]).frame(height: 88 * 0.86)
                }
                .font(WT.titleLarge(88)).tracking(-0.03 * 88).foregroundStyle(WT.title)
                .padding(.leading, WT.padding - 4)
                Color.clear.weight(0.70)
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(WrappedFormat.count(day.plays)).font(WT.titleLarge()).foregroundStyle(s.primary)
                    Text("reproduções — contra \(WrappedFormat.count(day.typicalPlays)) num dia comum").font(WT.bodyMedium).foregroundStyle(WT.body)
                }
                .padding(.horizontal, WT.padding)
                Color.clear.weight(0.60)
                HStack(alignment: .bottom, spacing: 3) {
                    Rectangle().fill(s.primary)
                    Rectangle().fill(s.containerHighest).frame(height: 116 * fraction)
                }
                .frame(height: 116)
                Color.clear.weight(1.00)
                if let track = day.topTrack {
                    (Text("Você tocou ") + Text(track.title).foregroundStyle(s.onSurface) + Text(" \(WrappedFormat.count(day.topTrackPlays)) vezes naquele dia."))
                        .font(WT.bodyMedium).foregroundStyle(WT.body).lineSpacing(13 * 0.4)
                        .padding(.horizontal, WT.padding)
                }
                gap(22)
            }
        }
    }
}

// MARK: - 08 Type

private struct TypeCard: View {
    let w: WrappedYear
    let s: WrappedScheme
    private static let labels = ["Constância", "Descoberta", "Diversidade", "Concentração", "Repetição"]

    private var description: String {
        let st = w.stats
        switch w.archetype {
        case .regular:
            return "\(WrappedFormat.percent(Double(st.activeDays) / Double(max(w.daysInYear, 1)))) do ano teve música. Você não maratona — você deixa tocando."
        case .explorer:
            return "\(WrappedFormat.percent(st.fingerprint.discovery)) dos artistas que você ouviu eram novos para você. Você seguiu em frente."
        case .omnivore:
            return "Suas reproduções se espalharam por \(WrappedFormat.count(st.distinctArtists)) artistas, nenhum deles no comando."
        case .devotee:
            return "\(WrappedFormat.percent(st.fingerprint.concentration)) do seu ano foi para cinco artistas. Você sabe exatamente do que gosta."
        case .deepDiver:
            return "Você repetiu em \(WrappedFormat.percent(st.fingerprint.replay)) das suas reproduções. Você encontra uma música e fica."
        }
    }

    var body: some View {
        let previous = w.previousStats?.fingerprint
        WeightedColumn {
            gap(14)
            Eyebrow(text: "Cinco leituras de como você ouve").padding(.horizontal, WT.padding)
            GeometryReader { geo in
                let d = min(geo.size.width, geo.size.height)
                radar(current: w.stats.fingerprint.axes, previous: previous?.axes, diameter: d)
                    .frame(width: d, height: d).position(x: geo.size.width / 2, y: geo.size.height / 2)
            }
            .weight(1)
            VStack(alignment: .leading, spacing: 12) {
                legend(hasPrevious: previous != nil)
                Text("O\n\(archetypeNames[w.archetype.rawValue])").font(WT.titleLarge(42)).tracking(-0.03 * 42).foregroundStyle(WT.title)
                Text(description).font(WT.bodyMedium).foregroundStyle(WT.body).lineSpacing(13 * 0.35)
            }
            .padding(.horizontal, WT.padding)
            gap(22)
        }
    }

    private static func angle(_ i: Int) -> Double { Double(i) / 5 * 2 * .pi - .pi / 2 }

    private static func polygon(_ c: CGPoint, _ radius: CGFloat, _ values: [Double]) -> Path {
        var p = Path()
        for (i, v) in values.enumerated() {
            let r = radius * CGFloat(min(max(v, 0), 1))
            let pt = CGPoint(x: c.x + cos(angle(i)) * r, y: c.y + sin(angle(i)) * r)
            if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
        }
        p.closeSubpath()
        return p
    }

    private func radar(current: [Double], previous: [Double]?, diameter: CGFloat) -> some View {
        ZStack {
            Canvas { ctx, size in
                let c = CGPoint(x: size.width / 2, y: size.height / 2)
                let radius = min(size.width, size.height) / 2 * 0.64
                for (fraction, alpha) in [(0.348, 0.10), (0.674, 0.14), (1.0, 0.20)] {
                    ctx.stroke(Self.polygon(c, radius, Array(repeating: fraction, count: 5)), with: .color(s.onSurfaceVariant.opacity(alpha)), lineWidth: 1)
                }
                if let previous {
                    let path = Self.polygon(c, radius, previous)
                    ctx.fill(path, with: .color(s.onSurfaceVariant.opacity(0.05)))
                    ctx.stroke(path, with: .color(s.onSurfaceVariant.opacity(0.55)), style: StrokeStyle(lineWidth: 2, lineJoin: .round, dash: [6, 5]))
                }
                let now = Self.polygon(c, radius, current)
                ctx.fill(now, with: .color(s.primary.opacity(0.22)))
                ctx.stroke(now, with: .color(s.primary), style: StrokeStyle(lineWidth: 3, lineJoin: .round))
            }
            ForEach(0 ..< 5, id: \.self) { i in
                let ring = diameter / 2 * 0.64 * 1.22
                Text(Self.labels[i]).font(WT.bodySmall).tracking(11 * 0.10).foregroundStyle(WT.body)
                    .multilineTextAlignment(.center).lineLimit(2).frame(maxWidth: diameter * 0.40)
                    .offset(x: cos(Self.angle(i)) * ring, y: sin(Self.angle(i)) * ring)
            }
        }
    }

    private func legend(hasPrevious: Bool) -> some View {
        HStack(spacing: 14) {
            HStack(spacing: 5) {
                RoundedRectangle(cornerRadius: 2).fill(s.primary).frame(width: 14, height: 2.5)
                Text(String(w.year)).font(WT.bodySmall).foregroundStyle(WT.body)
            }
            if hasPrevious {
                HStack(spacing: 5) {
                    Path { p in p.move(to: CGPoint(x: 0, y: 1)); p.addLine(to: CGPoint(x: 14, y: 1)) }
                        .stroke(s.onSurfaceVariant.opacity(0.55), style: StrokeStyle(lineWidth: 2, dash: [4, 3]))
                        .frame(width: 14, height: 2)
                    Text(String(w.year - 1)).font(WT.bodySmall).foregroundStyle(WT.body)
                }
            } else {
                Text("sem período anterior").font(WT.bodySmall).foregroundStyle(WT.body)
            }
        }
    }
}

// MARK: - 09 Decades

private struct DecadesCard: View {
    let w: WrappedYear
    let s: WrappedScheme

    private func fill(_ rank: Int) -> Color {
        switch rank {
        case 0: s.primary
        case 1: s.containerHighest
        case 2: s.containerHigh
        case 3: s.container
        default: s.containerLow
        }
    }

    var body: some View {
        WeightedColumn {
            gap(14)
            Eyebrow(text: "Quão longe você chegou").padding(.horizontal, WT.padding)
            gap(30)
            WeightedColumn {
                ForEach(Array(w.decades.enumerated()), id: \.element) { rank, d in
                    HStack {
                        Text(d.decade < 1960 ? "Antes de 1960" : "\(d.decade)s")
                            .font(rank == 0 ? WT.titleLarge(40) : rank == 1 ? WT.titleMedium : WT.titleSmall)
                            .tracking(rank == 0 ? -0.02 * 40 : 0).lineLimit(1)
                        Spacer()
                        Text(WrappedFormat.percent(d.share)).font(rank == 0 ? WT.titleLarge() : WT.titleSmall).lineLimit(1)
                    }
                    .foregroundStyle(rank == 0 ? s.onPrimary : WT.title)
                    .padding(.horizontal, WT.padding)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(fill(rank))
                    .weight(min(max(d.share, 0), 1) + 1.0 / 12)
                }
            }
            .weight(1)
            gap(36)
            Text("Calculado a partir dos \(WrappedFormat.percent(w.decadeCoverage)) de reproduções cujo álbum tinha um ano. Rádio e vídeos avulsos não têm, então não entram aqui.")
                .font(WT.bodySmall).foregroundStyle(WT.body).lineSpacing(11 * 0.3)
                .padding(.horizontal, WT.padding)
            gap(22)
        }
    }
}

// MARK: - 10 Share

private struct ShareCard: View {
    let w: WrappedYear
    let s: WrappedScheme
    let onSave: () -> Void
    let onShare: () -> Void
    static let aspect: CGFloat = 268.0 / 477.0

    static func posterSize(in box: CGSize) -> CGSize {
        let h = min(box.height, box.width / aspect)
        return CGSize(width: max(1, h * aspect), height: max(1, h))
    }

    var body: some View {
        VStack(spacing: 0) {
            gap(14)
            Eyebrow(text: "O ano inteiro em uma imagem").frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, WT.padding)
            GeometryReader { geo in
                let size = Self.posterSize(in: geo.size)
                SharePoster(w: w, s: s).frame(width: size.width, height: size.height)
                    .position(x: geo.size.width / 2, y: geo.size.height / 2)
            }
            HStack(spacing: 10) {
                Button(action: onSave) { action("arrow.down.to.line", "Salvar") }
                    .foregroundStyle(s.onPrimary).background(s.primary, in: Capsule())
                Button(action: onShare) { action("square.and.arrow.up", "Compartilhar") }
                    .foregroundStyle(s.onSecondaryContainer).background(s.secondaryContainer, in: Capsule())
            }
            .frame(maxWidth: .infinity).frame(height: 74, alignment: .top)
        }
        .background(s.background)
    }

    private func action(_ icon: String, _ label: String) -> some View {
        HStack(spacing: 8) {
            Image(icon: icon).font(.system(size: 16, weight: .semibold))
            Text(label).font(WT.titleSmall).lineLimit(1)
        }
        .padding(.horizontal, 24).padding(.vertical, 12)
    }
}

private struct SharePoster: View {
    let w: WrappedYear
    let s: WrappedScheme

    var body: some View {
        ZStack(alignment: .topLeading) {
            s.background
            GeometryReader { geo in
                let urls = w.mosaicArtwork
                if !urls.isEmpty {
                    let tile = geo.size.width / 3
                    let rows = max(1, min(Int(ceil(geo.size.height / tile)), Int(ceil(Double(urls.count) / 3))))
                    VStack(spacing: 0) {
                        ForEach(0 ..< rows, id: \.self) { row in
                            HStack(spacing: 0) {
                                ForEach(0 ..< 3, id: \.self) { col in
                                    let i = row * 3 + col
                                    if i < urls.count { WrappedArtwork(url: urls[i], scheme: s).frame(width: tile, height: tile) } else { Color.clear.frame(width: tile, height: tile) }
                                }
                            }
                        }
                    }
                }
            }
            LinearGradient(stops: [.init(color: s.background.opacity(0.58), location: 0), .init(color: s.background.opacity(0.88), location: 0.38),
                                   .init(color: s.background.opacity(0.96), location: 1)], startPoint: .top, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 2) {
                    label("Meu ano Musical".uppercased(), 0.22)
                    Text(String(w.year)).font(WT.titleLarge(34)).tracking(-0.03 * 34).foregroundStyle(WT.title)
                }
                HStack(alignment: .top, spacing: 16) {
                    ranked("Músicas mais ouvidas", w.topTracks.map(\.track.title)).frame(maxWidth: .infinity, alignment: .leading)
                    ranked("Artistas mais ouvidos", w.topArtists.map(\.name)).frame(width: 88, alignment: .leading)
                }
                Rectangle().fill(s.outlineVariant).frame(height: 1)
                HStack(spacing: 18) {
                    figure(WrappedFormat.count(Int(w.stats.listenedSeconds) / 60), "MINUTOS")
                    figure(WrappedFormat.count(w.stats.distinctArtists), "ARTISTAS")
                    figure(WrappedFormat.count(w.stats.activeDays), "DIAS")
                }
                if let album = w.topAlbums.first {
                    VStack(alignment: .leading, spacing: 5) {
                        label("Álbuns mais ouvidos", 0.16)
                        Text(album.title).font(WT.titleSmall).foregroundStyle(WT.title).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                HStack {
                    Text("O \(archetypeNames[w.archetype.rawValue])").font(WT.titleSmall).foregroundStyle(WT.title).lineLimit(1)
                    Spacer()
                    HStack(spacing: 6) {
                        Image(icon: "music.note").font(.system(size: 8, weight: .bold)).foregroundStyle(s.background)
                            .frame(width: 16, height: 16).background(s.onSurface, in: Circle())
                        Text("SimpMusic").font(WT.bodySmall).foregroundStyle(WT.body)
                    }
                }
            }
            .padding(.horizontal, 20).padding(.vertical, 22)
        }
        .clipped()
    }

    private func label(_ text: String, _ tracking: CGFloat) -> some View {
        Text(text).font(WT.bodySmall).tracking(11 * tracking).foregroundStyle(WT.body).lineLimit(1)
    }

    private func ranked(_ title: String, _ entries: [String]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            label(title, 0.16)
            gap(6)
            ForEach(Array(entries.prefix(5).enumerated()), id: \.offset) { i, entry in
                HStack(spacing: 0) {
                    Text("\(i + 1)").frame(width: 14, alignment: .leading)
                    Text(entry).lineLimit(1)
                }
                .font(WT.titleSmall).foregroundStyle(WT.title).frame(height: 20)
            }
        }
    }

    private func figure(_ value: String, _ name: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(value).font(WT.titleMedium).foregroundStyle(WT.title).lineLimit(1)
            label(name, 0.10)
        }
    }
}

// MARK: - Not enough data

private struct WrappedNotEnoughData: View {
    let activeDays: Int
    let requiredDays: Int
    let scheme: WrappedScheme
    let onBack: () -> Void

    var body: some View {
        let days = "\(WrappedFormat.count(activeDays)) dias"
        let fraction = requiredDays > 0 ? min(max(Double(activeDays) / Double(requiredDays), 0), 1) : 0
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Button(action: onBack) {
                    Image(icon: "chevron.left").font(.system(size: 20, weight: .semibold)).foregroundStyle(scheme.onSurface).frame(width: 48, height: 48)
                }
                Spacer().frame(width: 14)
                Text("Wrapped").font(WT.titleMedium).foregroundStyle(WT.title)
                Spacer()
            }
            .padding(.leading, 12).padding(.trailing, 20).padding(.top, 12)
            Spacer()
            VStack(alignment: .leading, spacing: 0) {
                Text("Ainda não há o suficiente do ano").font(WT.titleLarge()).foregroundStyle(WT.title)
                    .fixedSize(horizontal: false, vertical: true)
                gap(12)
                (Text("O Wrapped precisa de cerca de um mês de escuta antes de dizer algo verdadeiro. Até agora você tem ")
                    + Text(days).foregroundStyle(scheme.onSurface) + Text("."))
                    .font(WT.bodyMedium).foregroundStyle(WT.body)
                    .fixedSize(horizontal: false, vertical: true)
                gap(28)
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(scheme.onSurface.opacity(0.24))
                        Capsule().fill(scheme.primary).frame(width: geo.size.width * fraction)
                    }
                }
                .frame(height: 6)
                gap(9)
                Text("\(WrappedFormat.count(activeDays)) de \(WrappedFormat.count(requiredDays)) dias").font(WT.bodySmall).foregroundStyle(WT.body)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 32)
            Spacer()
            Button(action: onBack) {
                Text("Abrir Análise").font(WT.titleSmall).foregroundStyle(scheme.onSecondaryContainer)
                    .frame(maxWidth: .infinity).frame(height: 48).background(scheme.secondaryContainer, in: Capsule())
            }
            .padding(.horizontal, 32).padding(.bottom, 46)
        }
    }
}
