import SwiftUI

/// Full-screen synced lyrics over the cover's colour: the sung line bright and large, the rest
/// dimmed, kept centred as the song moves; tapping a line seeks to it.
struct LyricsView: View {
    @EnvironmentObject private var player: PlayerEngine
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var lyrics = LyricsStore.shared
    @ObservedObject private var artwork = ArtworkColor.shared
    /// Inside another screen (the Apple Music player's Lyrics tab): no background, no header.
    var embedded = false
    @State private var showVote = false

    var body: some View {
        Group {
            if embedded {
                content.foregroundStyle(.white).onAppear { lyrics.load(for: player.current, duration: player.duration) }
                    // The Apple Music tab's floating vote button.
                    .overlay(alignment: .bottomTrailing) {
                        if lyrics.canVote {
                            Button { showVote = true } label: {
                                Image("ms.ThumbsUpDown").font(.system(size: 18)).frame(width: 40, height: 40)
                                    .background(.white.opacity(0.12), in: Circle())
                            }
                            .accessibilityLabel("Avalie as letras")
                            .padding(16)
                        }
                    }
            } else {
                fullScreen
            }
        }
        .sheet(isPresented: $showVote) { VoteLyricsSheet() }
        .overlay(alignment: .bottom) {
            if let message = lyrics.toast {
                Text(message).font(Theme.bodySmall).foregroundStyle(.white)
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(.black.opacity(0.85), in: Capsule())
                    .padding(.bottom, 40)
                    .task(id: message) { try? await Task.sleep(for: .seconds(2)); lyrics.toast = nil }
            }
        }
    }

    private var fullScreen: some View {
        ZStack {
            LinearGradient(colors: [artwork.color, Theme.background], startPoint: .top, endPoint: .bottom).ignoresSafeArea()
            VStack(spacing: 0) {
                HStack {
                    Button { dismiss() } label: { Image(icon: "chevron.down").font(.system(size: 22, weight: .semibold)).frame(width: 44, height: 44) }
                    VStack(alignment: .leading, spacing: 0) {
                        Text(player.current?.title ?? "").font(Theme.poppins(16, .bold)).lineLimit(1)
                        Text(player.current?.artist ?? "").font(Theme.poppins(13)).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
                    }
                    Spacer()
                    if let source = lyrics.source {
                        Text(source.rawValue).font(Theme.poppins(11, .medium)).padding(.horizontal, 8).padding(.vertical, 4)
                            .background(.white.opacity(0.12), in: Capsule())
                    }
                    if lyrics.translationIsAI {
                        // AIBadge: the translation came from the AI.
                        Text("IA").font(Theme.labelSmall).foregroundStyle(.black).lineLimit(1).minimumScaleFactor(0.5)
                            .padding(.horizontal, 3).frame(height: 18)
                            .background(Color(white: 0.83), in: RoundedRectangle(cornerRadius: 2))
                            .padding(3)
                    }
                    // Only when the lyrics or the translation come from SimpMusic Lyrics.
                    if lyrics.canVote {
                        Button { showVote = true } label: {
                            Image("ms.ThumbsUpDown").font(.system(size: 16)).frame(width: 36, height: 40)
                        }
                        .accessibilityLabel("Avalie as letras")
                    }
                    ShareLyricsButton()
                }
                .padding(.horizontal, 12)
                content
            }
        }
        .foregroundStyle(.white)
        .onAppear { lyrics.load(for: player.current, duration: player.duration) }
    }

    private var appleStyle: Bool { UserDefaults.standard.string(forKey: "lyrics.style") == "apple" }

    /// The sung line lights up word by word when the source has word timing (rich sync).
    private func lineText(_ line: LyricLine, isCurrent: Bool) -> Text {
        guard isCurrent, let words = line.words, !words.isEmpty else { return Text(line.text.isEmpty ? "♪" : line.text) }
        let heard = player.position - Double(LyricsStore.offsetMs) / 1000
        return words.enumerated().reduce(Text("")) { acc, item in
            let sung = item.element.time <= heard
            let piece = Text(item.element.text + (item.offset < words.count - 1 ? " " : ""))
                .foregroundColor(sung ? .white : .white.opacity(0.4))
            return acc + piece
        }
    }

    /// A line as drawn: the sheet's own lines plus a "• • •" line in every long silence of a
    /// rich-synced sheet (buildDisplayLines), so the dots are a line like any other.
    struct DisplayLine: Identifiable {
        let id: Int
        let line: LyricLine
        let isInterlude: Bool
        let words: [TimedWord]?
    }

    static let interludeMinGap = 3.0
    static let interludeDots = 3

    static func displayLines(_ lines: [LyricLine]) -> [DisplayLine] {
        var out: [DisplayLine] = []
        func timed(_ line: LyricLine, next: Double?) -> [TimedWord]? {
            guard let words = line.words, !words.isEmpty else { return nil }
            return words.enumerated().map { i, w in
                let end = i + 1 < words.count ? words[i + 1].time : max(w.time + 0.5, next ?? w.time + 1)
                return TimedWord(text: w.text, start: w.time, end: end)
            }
        }
        let rich = lines.count >= 2 && lines.contains { $0.words?.isEmpty == false }
        for (i, line) in lines.enumerated() {
            let next = i + 1 < lines.count ? lines[i + 1].time : nil
            let words = timed(line, next: next)
            out.append(DisplayLine(id: out.count, line: line, isInterlude: false, words: words))
            guard rich, let next, let last = line.words?.last?.time else { continue }
            let dotsStart = last + interludeMinGap
            guard next > dotsStart else { continue }
            let step = (next - dotsStart) / Double(interludeDots)
            let dots = (0 ..< interludeDots).map { d in
                TimedWord(text: "\u{2022}", start: dotsStart + step * Double(d), end: d + 1 < interludeDots ? dotsStart + step * Double(d + 1) : next)
            }
            out.append(DisplayLine(id: out.count, line: LyricLine(id: -out.count - 1, time: dotsStart, text: "\u{2022}\u{2022}\u{2022}"),
                                   isInterlude: true, words: dots))
        }
        return out
    }

    @State private var anchor: (position: Double, date: Date) = (0, .now)

    /// Puts the sung line's top one text row plus one gap below the top of the list (exposedRowPx),
    /// for a one-row line.
    private func anchorPoint(_ height: CGFloat) -> UnitPoint {
        let exposed = AppleLyrics.lineHeight + AppleLyrics.gap
        let item = AppleLyrics.lineHeight + AppleLyrics.gap * 2
        return UnitPoint(x: 0, y: max(0, min(1, exposed / max(1, height - item))))
    }
    @State private var pressedLine: Int?
    @State private var dragging = false

    /// The playhead between the player's quarter-second updates.
    private func clock(_ date: Date) -> Double {
        let base = player.isPlaying ? anchor.position + min(date.timeIntervalSince(anchor.date), 1) : player.position
        return base - Double(LyricsStore.offsetMs) / 1000
    }

    @ViewBuilder
    private var content: some View {
        if let lines = lyrics.lines, !lines.isEmpty {
            let display = Self.displayLines(lines)
            let synced = lyrics.isSynced && Set(lines.map(\.time)).count > 1
            let heard = player.position - Double(LyricsStore.offsetMs) / 1000
            let current = synced && heard > 0 ? (display.lastIndex { $0.line.time <= heard } ?? -1) : -1
            if appleStyle {
                appleList(display, current: current, synced: synced)
            } else {
                classicList(display, current: current)
            }
        } else if lyrics.lines == nil {
            Spacer(); ProgressView().tint(.white); Spacer()
        } else {
            Spacer(); Text("Letra não encontrada").font(Theme.bodyMedium).foregroundStyle(.white.opacity(0.7)); Spacer()
        }
    }

    private func classicList(_ display: [DisplayLine], current: Int) -> some View {
        ScrollViewReader { proxy in
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 22) {
                    Color.clear.frame(height: 120)
                    ForEach(display) { item in
                        let line = item.line
                        VStack(alignment: .leading, spacing: 4) {
                            lineText(line, isCurrent: item.id == current)
                                .font(Theme.poppins(item.id == current ? 28 : 24, .bold))
                            if !item.isInterlude, let reading = Romanizer.reading(for: line.text) {
                                Text(reading).font(Theme.poppins(item.id == current ? 18 : 16, .medium)).opacity(0.75)
                            }
                            if !item.isInterlude, let translated = lyrics.translated(line) {
                                Text(translated).font(Theme.poppins(item.id == current ? 18 : 16)).foregroundStyle(Theme.seed).opacity(0.9)
                            }
                        }
                        .foregroundStyle(.white.opacity(item.id == current ? 1 : (lyrics.isSynced ? 0.35 : 0.85)))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .id(item.id)
                        .onTapGesture { if line.time >= 0 { player.seek(to: line.time) } }
                        .animation(.easeInOut(duration: 0.3), value: current)
                    }
                    Color.clear.frame(height: 300)
                }
                .padding(.horizontal, 24)
            }
            .onChange(of: current) { _, value in withAnimation(.easeInOut(duration: 0.4)) { proxy.scrollTo(value, anchor: .center) } }
            .onAppear { if current >= 0 { proxy.scrollTo(current, anchor: .center) } }
        }
    }

    /// The Apple Music style: one size for every line, depth of field around the sung line (blur
    /// off while the user drags the list), word-by-word glow on rich sync, the sung line anchored
    /// one row below the top with a spring, and a 72% tail so the last line can reach that spot.
    private func appleList(_ display: [DisplayLine], current: Int, synced: Bool) -> some View {
        GeometryReader { geo in
            ScrollViewReader { proxy in
                ScrollView(showsIndicators: false) {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        Color.clear.frame(height: AppleLyrics.lineHeight + AppleLyrics.gap).id(-1)
                        ForEach(display) { item in
                            let isCurrent = !synced || item.id == current
                            AppleLyricsLineItem(isCurrent: isCurrent,
                                                romanized: item.isInterlude ? nil : Romanizer.reading(for: item.line.text),
                                                translated: item.isInterlude ? nil : lyrics.translated(item.line)) {
                                if let words = item.words {
                                    AppleRichLine(words: words, isCurrent: item.id == current, clock: clock, playing: player.isPlaying)
                                } else {
                                    Text(item.line.text.isEmpty ? "\u{266A}" : item.line.text).font(AppleLyrics.font)
                                        .lineSpacing(AppleLyrics.lineHeight - AppleLyrics.fontSize * 1.2 + AppleLyrics.wrappedLineSpacing)
                                        .foregroundStyle(isCurrent ? Color.white : AppleLyrics.inactiveLine)
                                }
                            }
                            .padding(.horizontal, AppleLyrics.paddingX)
                            .background(pressedLine == item.id ? AppleLyrics.pressedBackground : .clear,
                                        in: RoundedRectangle(cornerRadius: AppleLyrics.cornerRadius))
                            .modifier(AppleLyricFocus(distanceFromCurrent: current < 0 ? 0 : item.id - current,
                                                      blurEnabled: !dragging && synced, hasActiveLine: current >= 0,
                                                      allLinesCurrent: !synced))
                            .id(item.id)
                            .contentShape(Rectangle())
                            .onTapGesture { if synced, item.line.time >= 0 { player.seek(to: item.line.time) } }
                            .onLongPressGesture(minimumDuration: 30, maximumDistance: 10, pressing: { pressedLine = $0 ? item.id : nil }, perform: {})
                        }
                        Color.clear.frame(height: geo.size.height * 0.72)
                    }
                    .padding(.horizontal, 4)
                }
                .simultaneousGesture(DragGesture(minimumDistance: 8)
                    .onChanged { _ in dragging = true }
                    .onEnded { _ in dragging = false })
                .onChange(of: current) { _, value in
                    guard value >= 0 else { return }
                    // The previous line's one row stays on screen above the sung one.
                    withAnimation(.spring(response: 0.6, dampingFraction: 0.85)) { proxy.scrollTo(value, anchor: anchorPoint(geo.size.height)) }
                }
                .onAppear { if current >= 0 { proxy.scrollTo(current, anchor: anchorPoint(geo.size.height)) } }
            }
        }
        .onAppear { anchor = (player.position, .now) }
        .onChange(of: player.position) { _, value in anchor = (value, .now) }
    }
}

/// Shares the current lyric line as a picture: cover, line, title and artist over the cover's colour.
struct ShareLyricsButton: View {
    @EnvironmentObject private var player: PlayerEngine
    @ObservedObject private var lyrics = LyricsStore.shared
    @ObservedObject private var artwork = ArtworkColor.shared
    @State private var image: Image?
    @State private var showShare = false

    var body: some View {
        Button { render() } label: { Image(icon: "square.and.arrow.up").font(.system(size: 18, weight: .semibold)).frame(width: 40, height: 40) }
            .sheet(isPresented: $showShare) {
                if let image {
                    VStack(spacing: 20) {
                        image.resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 16)).padding()
                        ShareLink(item: image, preview: SharePreview("Letra", image: image)) { Label("Compartilhar", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity) }
                            .buttonStyle(.borderedProminent).padding(.horizontal)
                    }
                    .presentationDetents([.large]).preferredColorScheme(.dark)
                }
            }
    }

    @MainActor private func render() {
        guard let track = player.current else { return }
        let index = lyrics.currentIndex(at: player.position)
        let line = index.flatMap { lyrics.lines?[$0].text } ?? lyrics.lines?.first?.text ?? ""
        Task {
            var cover: UIImage?
            if let url = track.artworkLarge, let (data, _) = try? await Net.session.data(from: url) { cover = UIImage(data: data) }
            let card = VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 12) {
                    if let cover { Image(uiImage: cover).resizable().frame(width: 64, height: 64).clipShape(RoundedRectangle(cornerRadius: 8)) }
                    VStack(alignment: .leading) {
                        Text(track.title).font(Theme.poppins(18, .bold)).lineLimit(1)
                        Text(track.artist).font(Theme.poppins(14)).opacity(0.75).lineLimit(1)
                    }
                }
                Text(line).font(Theme.poppins(28, .bold)).fixedSize(horizontal: false, vertical: true)
                Text("SimpMusic").font(Theme.poppins(12, .medium)).opacity(0.6)
            }
            .foregroundStyle(.white)
            .padding(28)
            .frame(width: 360, alignment: .leading)
            .background(LinearGradient(colors: [artwork.color, artwork.color.opacity(0.6)], startPoint: .topLeading, endPoint: .bottomTrailing))
            let renderer = ImageRenderer(content: card)
            renderer.scale = 3
            if let ui = renderer.uiImage { image = Image(uiImage: ui); showShare = true }
        }
    }
}

/// VoteLyricsDialog: rate the lyrics and the translation SimpMusic Lyrics served, each with its id,
/// its vote count, and up/down (a spinner while sending, the chosen thumb after, the error if any).
struct VoteLyricsSheet: View {
    @ObservedObject private var lyrics = LyricsStore.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Vote pelas letras").font(Theme.labelSmall).foregroundStyle(.white)
            if let vote = lyrics.lyricsVote { row("Avalie as letras", vote, translation: false) }
            if let vote = lyrics.translationVote { row("Avaliar tradução", vote, translation: true) }
            HStack { Spacer(); Button("Cancelar") { dismiss() }.font(Theme.bodySmall).foregroundStyle(.white) }
        }
        .padding(24)
        .presentationDetents([.height(lyrics.lyricsVote != nil && lyrics.translationVote != nil ? 280 : 200)])
        .presentationBackground(Color(red: 0x24 / 255, green: 0x24 / 255, blue: 0x24 / 255))
        .preferredColorScheme(.dark)
    }

    private func row(_ label: String, _ vote: LyricsVote, translation: Bool) -> some View {
        HStack {
            VStack(alignment: .leading) {
                Text(label).font(Theme.bodySmall)
                Text("ID: \(vote.id)").font(Theme.bodySmall)
            }
            VStack(spacing: 8) {
                Text("Vote: \(vote.vote)").font(Theme.bodySmall)
                switch vote.state {
                case .loading: ProgressView().tint(.white).frame(width: 24, height: 24)
                case let .success(up): Image(up ? "ms.ThumbUp" : "ms.ThumbDown").font(.system(size: 24)).foregroundStyle(.cyan)
                case let .error(message): Text(message).font(Theme.bodySmall).foregroundStyle(.red)
                case .idle:
                    HStack(spacing: 4) {
                        Button { lyrics.vote(translation: translation, upvote: true) } label: {
                            Image("ms.ThumbUp").font(.system(size: 20)).frame(width: 36, height: 36)
                        }.accessibilityLabel("Aprovar")
                        Button { lyrics.vote(translation: translation, upvote: false) } label: {
                            Image("ms.ThumbDown").font(.system(size: 20)).frame(width: 36, height: 36)
                        }.accessibilityLabel("Desaprovar")
                    }
                }
            }
            .frame(maxWidth: .infinity)
        }
        .foregroundStyle(.white)
    }
}
