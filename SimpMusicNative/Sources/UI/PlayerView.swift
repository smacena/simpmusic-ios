import AVKit
import SwiftUI

/// SimpMusic's "Classic" Now Playing: background tinted from the cover, "TOCANDO AGORA" over the
/// queue's name, the cover, the current lyric line, title with the heart, the scrubber with both
/// times, the transport row, and info / output / lyrics … add / queue at the bottom.
struct PlayerView: View {
    @EnvironmentObject private var player: PlayerEngine
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var artwork = ArtworkColor.shared
    @ObservedObject private var lyrics = LyricsStore.shared
    @ObservedObject private var library = Library.shared
    @ObservedObject private var downloads = Downloads.shared
    @State private var scrubbing: Double?
    @State private var showQueue = false
    @State private var showLyrics = false
    @State private var showInfo = false
    @State private var showSleep = false
    @State private var addTo: Track?
    /// Lyrics as subtitles over the video (on by default, as in every SimpMusic style).
    @State private var showSubtitle = true
    @State private var showFullscreen = false
    /// The comments sheet, with the SoundCloud style's draft (timestamp and emoji) when it opened one.
    @State private var comments: CommentsRequest?

    /// "classic" (SimpMusic), "expressive" (Material 3 Expressive tonal pills) or "apple" (Apple Music).
    @AppStorage("player.style") private var style = "classic"

    var body: some View {
        Group {
            switch style {
            case "expressive": expressiveLayout
            case "apple": AppleMusicPlayer(onDismiss: { dismiss() }, menu: AnyView(moreMenuItems), onInfo: { showInfo = true }, onFullscreen: { showFullscreen = true },
                                            onComments: { openComments() })
                .onAppear { artwork.update(player.current?.artworkLarge) }
            case "soundcloud": SoundCloudPlayer(onDismiss: { dismiss() }, menu: AnyView(moreMenuItems), onInfo: { showInfo = true },
                                                onLyrics: { showLyrics = true }, onQueue: { showQueue = true }, onAdd: { addTo = player.current },
                                                onFullscreen: { showFullscreen = true },
                                                onComments: { openComments() }, onWriteComment: { openComments(draft: $0) })
                .onAppear { artwork.update(player.current?.artworkLarge) }
            default: standardLayout
            }
        }
        .foregroundStyle(.white)
        .gesture(DragGesture(minimumDistance: 30).onEnded { if $0.translation.height > 80 { dismiss() } })
        .onAppear { refresh() }
        .onChange(of: player.current?.id) { _, _ in refresh() }
        // Leaving the fullscreen video lands where the player was opened from, as navigateUp() there.
        .fullScreenCover(isPresented: $showFullscreen, onDismiss: { dismiss() }) {
            FullscreenVideoView().environmentObject(player)
        }
        .onAppear {
            if ProcessInfo.processInfo.arguments.contains("-ui-fullscreen") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) { showFullscreen = true }
            }
        }
        .sheet(item: $comments) { request in
            CommentsSheet(videoId: player.current?.id ?? request.videoId, initialDraft: request.draft) { seconds in
                // The rule the Info card's description follows: only a time inside the track seeks.
                if seconds > 0, seconds < player.duration { player.seek(to: seconds) }
            }
        }
        .onAppear {
            if ProcessInfo.processInfo.arguments.contains("-ui-lyrics") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) { showLyrics = true }
            }
            if ProcessInfo.processInfo.arguments.contains("-ui-comments") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) { openComments() }
            }
        }
        .modifier(PlayerSheets(showQueue: $showQueue, showLyrics: $showLyrics, addTo: $addTo, showInfo: $showInfo, showSleep: $showSleep, sleepActive: player.sleepDeadline != nil || player.sleepAtEndOfTrack, player: player))
    }

    /// SimpMusic's Material 3 Expressive Now Playing (NowPlayingContentM3Expressive.kt): tonal
    /// scheme from the cover, round 44pt top buttons, 28pt-corner artwork card, inline lyric line,
    /// title row with the like toggle, wavy seek bar, pill transport and the connected group.
    private var expressiveLayout: some View {
        let scheme = TonalScheme(seed: artwork.color)
        return ZStack {
            scheme.background.ignoresSafeArea()
            VStack(spacing: 0) {
                HStack {
                    Button { dismiss() } label: {
                        Image(icon: "chevron.down").font(.system(size: 18, weight: .semibold)).foregroundStyle(scheme.onSurface)
                            .frame(width: 44, height: 44).background(scheme.surfaceContainerHigh, in: Circle())
                    }
                    VStack(spacing: 0) {
                        Text("TOCANDO AGORA").font(Theme.poppins(14))
                        Text(player.queueTitle).font(Theme.poppins(12, .medium)).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                    Menu { moreMenuItems } label: {
                        Image(icon: "ellipsis").font(.system(size: 18, weight: .semibold)).foregroundStyle(scheme.onSurface)
                            .frame(width: 44, height: 44).background(scheme.surfaceContainerHigh, in: RoundedRectangle(cornerRadius: 14))
                    }
                }
                .padding(.top, 8)
                Spacer(minLength: 12)
                Group {
                    if player.videoMode { cover } else {
                        // Color.clear fixes the square; the cover only fills it (never widens the layout).
                        Color.clear
                            .aspectRatio(1, contentMode: .fit)
                            .overlay {
                                AsyncImage(url: player.current?.artworkLarge) { $0.resizable().scaledToFill() } placeholder: { scheme.surfaceContainerHigh }
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
                    }
                }
                Spacer(minLength: 8)
                lyricLine.multilineTextAlignment(.center).frame(minHeight: 44)
                Spacer(minLength: 8)
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(player.current?.title ?? "").font(Theme.poppins(20, .bold)).lineLimit(1)
                        Text(player.current?.artist ?? "").font(Theme.poppins(15)).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
                            .onTapGesture { if let a = player.current?.artist { ArtistRouter.shared.open(name: a) } }
                    }
                    Spacer()
                    if let track = player.current {
                        let liked = library.isFavorite(track)
                        Button { library.toggleFavorite(track) } label: {
                            Image(icon: liked ? "heart.fill" : "heart").font(.system(size: 20, weight: .semibold))
                                .foregroundStyle(liked ? scheme.onPrimaryContainer : scheme.onSurfaceVariant)
                                .frame(width: 48, height: 48)
                                .background(liked ? scheme.primaryContainer : scheme.surfaceContainerHigh, in: Circle())
                                .symbolEffect(.bounce, value: liked)
                        }
                    }
                }
                WavySeekBar(
                    fraction: player.duration > 0 ? player.position / player.duration : 0,
                    isPlaying: player.isPlaying,
                    active: scheme.primary,
                    track: scheme.secondaryContainer,
                    onSeek: { player.seek(to: $0 * player.duration) }
                )
                .padding(.top, 15)
                HStack {
                    Text(Self.format(player.position))
                    Spacer()
                    Text(player.duration > 0 ? Self.format(player.duration) : "--:--")
                }
                .font(Theme.poppins(14)).foregroundStyle(.white.opacity(0.7))
                .offset(y: -8)
                ExpressiveTransportRow(scheme: scheme, isPlaying: player.isPlaying, loading: player.isLoading,
                                       onPrev: { player.previous() }, onPlay: { player.togglePlayPause() }, onNext: { player.next() })
                    .padding(.top, 8)
                ConnectedGroup(scheme: scheme, slots: [
                    .init(icon: "info.circle", action: { showInfo = true }),
                    .init(icon: "headphones", custom: AnyView(ZStack {
                        Image(icon: "headphones").font(.system(size: 19, weight: .medium)).foregroundStyle(scheme.onSurfaceVariant)
                        RoutePicker().opacity(0.02)
                    }), action: nil),
                    .init(icon: "shuffle", active: player.shuffleOn, action: { player.toggleShuffle() }),
                    .init(icon: player.repeatMode == 2 ? "repeat.1" : "repeat", active: player.repeatMode != 0, action: { player.cycleRepeat() }),
                    .init(icon: "text.badge.plus", action: { addTo = player.current }),
                    .init(icon: "list.bullet", action: { showQueue = true }),
                    .init(icon: "quote.bubble", action: { showLyrics = true }),
                    .init(icon: "bubble.left", action: { openComments() }),
                ])
                .padding(.top, 16).padding(.bottom, 10)
            }
            .padding(.horizontal, 20)
        }
        .animation(.easeInOut(duration: 0.8), value: artwork.color)
    }

    /// Nothing is playing: drop the request rather than open it on whatever plays next.
    private func openComments(draft: String = "") {
        guard let id = player.current?.id else { return }
        comments = CommentsRequest(videoId: id, draft: draft)
    }

    private var standardLayout: some View {
        ZStack {
            background.ignoresSafeArea()
            VStack(spacing: 0) {
                topBar
                Spacer(minLength: 12)
                cover
                Spacer(minLength: 12)
                if style != "apple" { lyricLine }
                titleRow.padding(.top, 14)
                scrubber.padding(.top, 18)
                Group {
                    switch style {
                    case "expressive": expressiveTransport
                    case "apple": appleTransport
                    default: transport
                    }
                }
                .padding(.top, 14)
                (style == "apple" ? AnyView(appleBottomRow) : AnyView(bottomRow)).padding(.top, 18).padding(.bottom, 10)
            }
            .padding(.horizontal, 20)
        }
    }

    private func refresh() {
        artwork.update(player.current?.artworkLarge)
        lyrics.load(for: player.current, duration: player.duration)
    }

    private var topBar: some View {
        HStack {
            Button { dismiss() } label: { Image(icon: "chevron.down").font(.system(size: 22, weight: .semibold)).frame(width: 44, height: 44) }
            Spacer()
            VStack(spacing: 2) {
                Text("TOCANDO AGORA").font(Theme.poppins(13, .medium)).foregroundStyle(.white.opacity(0.85))
                Text(player.queueTitle).font(Theme.poppins(17, .bold)).lineLimit(1)
            }
            Spacer()
            Menu { moreMenuItems } label: { Image(icon: "ellipsis").font(.system(size: 20, weight: .bold)).frame(width: 44, height: 44) }
        }
    }

    @ViewBuilder
    private var moreMenuItems: some View { PlayerMoreMenu(showSleep: $showSleep) }

    @ViewBuilder
    private var cover: some View {
        if player.videoMode {
            ZStack {
                VideoWithSubtitle(showSubtitle: showSubtitle, scaledDown: true)
                InlineVideoControls(showSubtitle: $showSubtitle, onFullscreen: { showFullscreen = true })
            }
            .aspectRatio(16 / 9, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 8))
        } else {
            artworkImage
        }
    }

    private var artworkImage: some View {
        AsyncImage(url: player.current?.artworkLarge) { image in image.resizable().scaledToFit() } placeholder: {
            RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.08)).aspectRatio(1, contentMode: .fit)
        }
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .shadow(color: .black.opacity(0.45), radius: 24, y: 12)
        .frame(maxHeight: 360)
    }

    @ViewBuilder
    private var lyricLine: some View {
        let index = lyrics.currentIndex(at: player.position)
        Text(index.map { lyrics.lines![$0].text } ?? " ")
            .font(Theme.poppins(17, .medium))
            .lineLimit(2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .animation(.easeInOut(duration: 0.25), value: index)
            .onTapGesture { showLyrics = true }
    }

    private var titleRow: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text(player.current?.title ?? "").font(Theme.titleLarge).lineLimit(1)
                Text(player.current?.artist ?? "").font(Theme.poppins(17)).foregroundStyle(.white.opacity(0.65)).lineLimit(1)
            }
            Spacer()
            if let track = player.current {
                Button { library.toggleFavorite(track) } label: {
                    Image(icon: library.isFavorite(track) ? "heart.fill" : "heart").font(.system(size: 26))
                        .foregroundStyle(library.isFavorite(track) ? Color(red: 1, green: 0.25, blue: 0.5) : .white)
                }
            }
        }
    }

    private var scrubber: some View {
        VStack(spacing: 6) {
            Slider(
                value: Binding(get: { scrubbing ?? player.position }, set: { scrubbing = $0 }),
                in: 0 ... max(player.duration, player.position, 1),
                onEditingChanged: { editing in if !editing, let t = scrubbing { player.seek(to: t); scrubbing = nil } }
            )
            .tint(.white)
            HStack {
                Text(Self.format(scrubbing ?? player.position))
                Spacer()
                Text(player.duration > 0 ? Self.format(player.duration) : "--:--")
            }
            .font(Theme.poppins(14))
            .foregroundStyle(.white.opacity(0.7))
        }
    }

    @ViewBuilder
    private var background: some View {
        switch style {
        case "apple":
            // Color.clear sizes the layer to the screen; the cover only fills it (never widens it).
            Color.clear
                .overlay {
                    AsyncImage(url: player.current?.artworkLarge) { $0.resizable().scaledToFill() } placeholder: { artwork.color }
                        .blur(radius: 60).scaleEffect(1.4)
                }
                .overlay(Color.black.opacity(0.35))
                .clipped()
        case "expressive":
            ZStack {
                artwork.color
                LinearGradient(colors: [.clear, Theme.background.opacity(0.85)], startPoint: .center, endPoint: .bottom)
            }
        default:
            LinearGradient(colors: [artwork.color, artwork.color.opacity(0.55), Theme.background], startPoint: .top, endPoint: .bottom)
        }
    }

    /// Material 3 Expressive: shuffle / prev / big play / next / repeat as connected tonal pills.
    private var expressiveTransport: some View {
        HStack(spacing: 8) {
            pill(width: 56, tint: player.shuffleOn) { player.toggleShuffle() } label: { Image(icon: "shuffle") }
            pill(width: 64) { player.previous() } label: { Image(icon: "backward.fill") }
            Button { player.togglePlayPause() } label: {
                ZStack {
                    RoundedRectangle(cornerRadius: player.isPlaying ? 28 : 40).fill(Color.white)
                    if player.isLoading { ProgressView().tint(.black) } else {
                        Image(icon: player.isPlaying ? "pause.fill" : "play.fill").font(.system(size: 30)).foregroundStyle(artwork.color)
                    }
                }
                .frame(maxWidth: .infinity).frame(height: 80)
                .animation(.spring(response: 0.35, dampingFraction: 0.6), value: player.isPlaying)
            }
            pill(width: 64) { player.next() } label: { Image(icon: "forward.fill") }
            pill(width: 56, tint: player.repeatMode != 0) { player.cycleRepeat() } label: {
                Image(icon: player.repeatMode == 2 ? "repeat.1" : "repeat")
            }
        }
        .font(.system(size: 22, weight: .semibold))
    }

    private func pill<L: View>(width: CGFloat, tint: Bool = false, action: @escaping () -> Void, @ViewBuilder label: () -> L) -> some View {
        Button(action: action) {
            label()
                .foregroundStyle(tint ? artwork.color : .white)
                .frame(width: width, height: 80)
                .background(tint ? Color.white : Color.white.opacity(0.16), in: RoundedRectangle(cornerRadius: 22))
        }
    }

    /// Apple Music: plain glyphs, no circle, generous spacing.
    private var appleTransport: some View {
        HStack {
            Spacer()
            Button { player.previous() } label: { Image(icon: "backward.fill").font(.system(size: 36)) }
            Spacer()
            Button { player.togglePlayPause() } label: {
                Group {
                    if player.isLoading { ProgressView().tint(.white) } else {
                        Image(icon: player.isPlaying ? "pause.fill" : "play.fill").font(.system(size: 48))
                    }
                }
                .frame(width: 70, height: 70)
            }
            Spacer()
            Button { player.next() } label: { Image(icon: "forward.fill").font(.system(size: 36)) }
            Spacer()
        }
    }

    private var appleBottomRow: some View {
        HStack {
            Button { showLyrics = true } label: { Image(icon: "quote.bubble") }
            Spacer()
            RoutePicker().frame(width: 30, height: 30)
            Spacer()
            Button { player.toggleVideo() } label: {
                Image(icon: player.videoMode ? "music.note" : "play.rectangle").foregroundStyle(player.videoMode ? Theme.seed : .white)
            }
            Spacer()
            Button { showQueue = true } label: { Image(icon: "list.bullet") }
        }
        .font(.system(size: 22, weight: .regular))
        .padding(.horizontal, 30)
    }

    private var transport: some View {
        HStack {
            Button { player.toggleShuffle() } label: { Image(icon: "shuffle").foregroundStyle(player.shuffleOn ? Theme.seed : .white) }
            Spacer()
            Button { player.previous() } label: { Image(icon: "backward.end.fill").font(.system(size: 30)) }
            Spacer()
            Button { player.togglePlayPause() } label: {
                ZStack {
                    Circle().fill(Color.white).frame(width: 76, height: 76)
                    if player.isLoading { ProgressView().tint(.black) } else {
                        Image(icon: player.isPlaying ? "pause.fill" : "play.fill").font(.system(size: 32)).foregroundStyle(.black)
                    }
                }
            }
            Spacer()
            Button { player.next() } label: { Image(icon: "forward.end.fill").font(.system(size: 30)) }
            Spacer()
            Button { player.cycleRepeat() } label: {
                Image(icon: player.repeatMode == 2 ? "repeat.1" : "repeat").foregroundStyle(player.repeatMode == 0 ? .white : Theme.seed)
            }
        }
        .font(.system(size: 24, weight: .semibold))
    }

    private var bottomRow: some View {
        HStack(spacing: 22) {
            Button { showInfo = true } label: { Image(icon: "info.circle.fill") }
            RoutePicker().frame(width: 30, height: 30)
            Button { showLyrics = true } label: { Image(icon: "text.bubble.fill") }
            Button { player.toggleVideo() } label: {
                if player.videoLoading { ProgressView().tint(.white) } else {
                    Image(icon: player.videoMode ? "music.note" : "play.rectangle.fill").foregroundStyle(player.videoMode ? Theme.seed : .white)
                }
            }
            .frame(width: 34, height: 34)
            .contentShape(Rectangle())
            Spacer()
            if let track = player.current {
                Button { addTo = track } label: { Image(icon: "text.badge.plus") }
            }
            Button { showQueue = true } label: { Image(icon: "list.bullet") }
        }
        .font(.system(size: 22, weight: .semibold))
    }

    static func format(_ seconds: Double) -> String {
        let s = Int(max(0, seconds.isFinite ? seconds : 0))
        return String(format: "%02d:%02d", s / 60, s % 60)
    }
}

/// AirPlay / Bluetooth output picker (the headphones button in SimpMusic).
struct RoutePicker: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.tintColor = .white
        view.activeTintColor = UIColor(Theme.seed)
        view.prioritizesVideoDevices = false
        return view
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}

struct SongInfoView: View {
    @EnvironmentObject private var player: PlayerEngine

    var body: some View {
        List {
            if let t = player.current {
                LabeledContent("Título", value: t.title)
                LabeledContent("Artista", value: t.artist)
                LabeledContent("Duração", value: PlayerView.format(player.duration))
                LabeledContent("ID", value: t.id)
                LabeledContent("Offline", value: Downloads.localFile(for: t.id) != nil ? "Sim" : "Não")
            }
        }
        .font(Theme.bodyMedium)
    }
}

struct QueueView: View {
    @EnvironmentObject private var player: PlayerEngine

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                List {
                    ForEach(Array(player.queue.enumerated()), id: \.offset) { offset, track in
                        Button { player.jump(to: offset) } label: { TrackRow(track: track, highlighted: offset == player.index) }
                            .buttonStyle(.plain)
                            .listRowBackground(Theme.background)
                            .id(offset)
                            .deleteDisabled(offset == player.index)
                    }
                    .onMove { player.moveQueue(from: $0, to: $1) }
                    .onDelete { player.removeFromQueue(at: $0) }
                }
                .environment(\.editMode, .constant(.active))
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .background(Theme.background)
                .onAppear { proxy.scrollTo(player.index, anchor: .center) }
            }
            .navigationTitle("Fila")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}


/// The player's sheets, shared by every Now Playing style.
struct PlayerSheets: ViewModifier {
    @Binding var showQueue: Bool
    @Binding var showLyrics: Bool
    @Binding var addTo: Track?
    @Binding var showInfo: Bool
    @Binding var showSleep: Bool
    let sleepActive: Bool
    let player: PlayerEngine

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $showQueue) { QueueView().preferredColorScheme(.dark) }
            .fullScreenCover(isPresented: $showLyrics) { LyricsView() }
            .sheet(item: $addTo) { AddToPlaylistSheet(track: $0).presentationDetents([.medium, .large]).preferredColorScheme(.dark) }
            .sheet(isPresented: $showInfo) { SongInfoView().presentationDetents([.medium]).preferredColorScheme(.dark) }
            .confirmationDialog("Temporizador de sono", isPresented: $showSleep, titleVisibility: .visible) {
                ForEach([5, 15, 30, 45, 60], id: \.self) { m in Button("\(m) minutos") { player.setSleepTimer(minutes: m) } }
                Button("Fim da música") { player.setSleepTimerEndOfTrack() }
                if sleepActive { Button("Desligar", role: .destructive) { player.cancelSleepTimer() } }
            }
    }
}

/// The ⋯ menu of every player style and of the fullscreen video (NowPlayingBottomSheet's items).
struct PlayerMoreMenu: View {
    @EnvironmentObject private var player: PlayerEngine
    @ObservedObject private var library = Library.shared
    @ObservedObject private var downloads = Downloads.shared
    @Binding var showSleep: Bool

    var body: some View {

            if let track = player.current {
                Button { downloads.download(track) } label: {
                    Label(Downloads.localFile(for: track.id) != nil ? "Baixada" : "Baixar", systemImage: "arrow.down.circle")
                }
                .disabled(Downloads.localFile(for: track.id) != nil)
                Button { library.toggleFavorite(track) } label: {
                    Label(library.isFavorite(track) ? "Remover dos favoritos" : "Favoritar", systemImage: "heart")
                }
                Button { player.startRadio(track) } label: { Label("Iniciar rádio", systemImage: "dot.radiowaves.left.and.right") }
                Button { ArtistRouter.shared.open(name: track.artist) } label: { Label("Ir ao artista", systemImage: "person.circle") }
            }
            Button { showSleep = true } label: { Label(sleepLabel, systemImage: "moon.zzz") }
            Menu {
                ForEach([0.75, 1.0, 1.25, 1.5, 2.0], id: \.self) { rate in
                    Button { player.setRate(Float(rate)) } label: {
                        if player.rate == Float(rate) { Label("\(rate, specifier: "%.2g")x", systemImage: "checkmark") } else { Text("\(rate, specifier: "%.2g")x") }
                    }
                }
            } label: { Label("Velocidade", systemImage: "speedometer") }
            Menu {
                ForEach([-4, -3, -2, -1, 0, 1, 2, 3, 4], id: \.self) { st in
                    Button { player.setPitch(st) } label: {
                        let name = st == 0 ? "Original" : (st > 0 ? "+\(st)" : "\(st)")
                        if player.pitchSemitones == st { Label(name, systemImage: "checkmark") } else { Text(name) }
                    }
                }
            } label: { Label("Tom", systemImage: "tuningfork") }
            if let track = player.current {
                ShareLink(item: URL(string: "https://music.youtube.com/watch?v=\(track.id)")!) { Label("Compartilhar", systemImage: "square.and.arrow.up") }
            }
    }

    private var sleepLabel: String {
        if player.sleepAtEndOfTrack { return "Temporizador: fim da música" }
        if let d = player.sleepDeadline { return "Temporizador: \(max(1, Int(d.timeIntervalSinceNow / 60))) min" }
        return "Temporizador de sono"
    }
}

struct CommentsRequest: Identifiable {
    let videoId: String
    let draft: String
    var id: String { videoId + "|" + draft }
}
