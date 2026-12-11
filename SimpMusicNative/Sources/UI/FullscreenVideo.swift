import AVFoundation
import SwiftUI
import UIKit

// SimpMusic's fullscreen music video (FullscreenPlayer.kt) and what every player style puts over
// its video (MediaPlayerViewWithSubtitle + the over-video controls of Classic/M3/Apple Music).

/// Portrait everywhere; landscape while the fullscreen video is up, as FullScreenRotationImmersive.
final class AppOrientation: NSObject, UIApplicationDelegate {
    static var mask: UIInterfaceOrientationMask = .portrait

    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        Self.mask
    }

    static func set(_ mask: UIInterfaceOrientationMask) {
        Self.mask = mask
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return }
        for window in scene.windows {
            var controller = window.rootViewController
            while let c = controller {
                c.setNeedsUpdateOfSupportedInterfaceOrientations()
                controller = c.presentedViewController
            }
        }
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { _ in }
    }
}

/// The synced lyric line under the video as a subtitle, the translation in yellow below it
/// (80% wide, 40pt from the bottom; 0.8× and 10pt inside the player card).
struct VideoSubtitle: View {
    @EnvironmentObject private var player: PlayerEngine
    @ObservedObject private var lyrics = LyricsStore.shared
    let show: Bool
    var scaledDown = false

    var body: some View {
        let index = lyrics.currentIndex(at: player.position)
        let line = index.flatMap { lyrics.lines?.indices.contains($0) == true ? lyrics.lines![$0] : nil }
        let text = line?.text.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        GeometryReader { geo in
            if show, let line, !text.isEmpty {
                let scale: CGFloat = scaledDown ? 0.8 : 1
                VStack(spacing: 0) {
                    Text(text).font(Theme.poppins(16 * scale)).foregroundStyle(.white)
                    if let translated = lyrics.translated(line)?.trimmingCharacters(in: .whitespacesAndNewlines), !translated.isEmpty {
                        Text(translated).font(Theme.poppins(14 * scale)).foregroundStyle(.yellow)
                    }
                }
                .multilineTextAlignment(.center)
                .shadow(color: .black, radius: 1.5, x: 1, y: 1)
                .frame(width: geo.size.width * 0.8)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                .padding(.bottom, scaledDown ? 10 : 40)
            }
        }
        .allowsHitTesting(false)
    }
}

/// The video with its subtitle, as MediaPlayerViewWithSubtitle; the cover while the video loads.
struct VideoWithSubtitle: View {
    @EnvironmentObject private var player: PlayerEngine
    let showSubtitle: Bool
    var scaledDown = false

    var body: some View {
        ZStack {
            Color.black
            if player.videoMode {
                VideoView(player: player.videoPlayer)
            }
            if !player.videoMode || !player.videoReady {
                AsyncImage(url: player.current?.artworkLarge) { $0.resizable().scaledToFit() } placeholder: { Color.clear }
            }
            if player.videoMode, !player.videoReady {
                ProgressView().tint(.white).padding(10).background(.black.opacity(0.4), in: Circle())
            }
            VideoSubtitle(show: showSubtitle, scaledDown: scaledDown)
        }
        .clipped()
    }
}

/// What a tap on the video in the player brings up for 3 s: fullscreen at the top right, −5 s and
/// +5 s across the middle, the subtitle switch at the bottom right (only with lyrics).
struct InlineVideoControls: View {
    enum Look { case scrim, dim }
    @EnvironmentObject private var player: PlayerEngine
    @ObservedObject private var lyrics = LyricsStore.shared
    var look: Look = .scrim
    @Binding var showSubtitle: Bool
    let onFullscreen: () -> Void
    @State private var shown = ProcessInfo.processInfo.arguments.contains("-ui-overlay")
    @State private var hideTask: Task<Void, Never>?

    var body: some View {
        ZStack {
            if shown {
                ZStack {
                    background
                    Button(action: onFullscreen) {
                        Image("ms.Fullscreen").font(.system(size: 24)).foregroundStyle(.white).frame(width: 48, height: 48)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    HStack {
                        Spacer()
                        seekButton("ms.Replay5") { player.seek(to: max(0, player.position - 5)) }
                        Spacer()
                        seekButton("ms.Forward5") { player.seek(to: min(player.duration, player.position + 5)) }
                        Spacer()
                    }
                    if lyrics.lines != nil {
                        Button { showSubtitle.toggle(); scheduleHide() } label: {
                            Image(showSubtitle ? "ms.SubtitlesOff" : "ms.Subtitles").font(.system(size: 24)).foregroundStyle(.white).frame(width: 48, height: 48)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    }
                }
                .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .onTapGesture { shown.toggle(); scheduleHide() }
        .animation(.easeInOut(duration: 0.3), value: shown)
        .onDisappear { hideTask?.cancel() }
    }

    @ViewBuilder
    private var background: some View {
        switch look {
        // blackMoreOverlay (#242424 at 56%) fading to clear between 3% and 80% of the height.
        case .scrim:
            LinearGradient(stops: [
                .init(color: Color(white: 0.14).opacity(0.56), location: 0.03),
                .init(color: Color(white: 0.14).opacity(0.28), location: 0.33),
                .init(color: Color(white: 0.14).opacity(0), location: 0.8),
            ], startPoint: .top, endPoint: .bottom)
        case .dim: Color.black.opacity(0.28)
        }
    }

    private func seekButton(_ icon: String, action: @escaping () -> Void) -> some View {
        Button { action(); scheduleHide() } label: {
            Image(icon).font(.system(size: 36)).foregroundStyle(.white).opacity(0.8).frame(width: 48, height: 48)
        }
    }

    private func scheduleHide() {
        hideTask?.cancel()
        guard shown, !ProcessInfo.processInfo.arguments.contains("-ui-overlay") else { return }
        hideTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled { shown = false }
        }
    }
}

/// FullscreenPlayer.kt: the video over the whole screen in landscape, subtitles on by default.
/// A tap shows the controls for 3 s (back, the title scrolling, ⋯; ⏮ ⏪5 ▶ 5⏩ ⏭ in the middle;
/// buffer + seek bar, time, subtitles and leave-fullscreen at the bottom); a double tap on either
/// half steps 5 s back or forward with "5 segundos" next to the arrows.
struct FullscreenVideoView: View {
    @EnvironmentObject private var player: PlayerEngine
    @Environment(\.dismiss) private var dismiss
    @State private var showOverlay = ProcessInfo.processInfo.arguments.contains("-ui-overlay")
    @State private var showSubtitle = true
    @State private var scrub: Double?
    @State private var backwardText = false
    @State private var forwardText = false
    @State private var showSleep = false
    @State private var hideTask: Task<Void, Never>?

    var body: some View {
        ZStack {
            VideoWithSubtitle(showSubtitle: showSubtitle).ignoresSafeArea()
            HStack(spacing: 0) {
                half(forward: false)
                half(forward: true)
            }
            .ignoresSafeArea()
            if showOverlay {
                overlay.transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.3), value: showOverlay)
        .background(Color.black.ignoresSafeArea())
        .foregroundStyle(.white)
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .preferredColorScheme(.dark)
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            AppOrientation.set(.landscape)
        }
        .onDisappear {
            hideTask?.cancel()
            UIApplication.shared.isIdleTimerDisabled = false
            AppOrientation.set(.portrait)
        }
        .onChange(of: showOverlay) { _, _ in scheduleHide() }
        .onChange(of: scrub == nil) { _, _ in scheduleHide() }
        .confirmationDialog("Temporizador de sono", isPresented: $showSleep, titleVisibility: .visible) {
            ForEach([5, 15, 30, 45, 60], id: \.self) { m in Button("\(m) minutos") { player.setSleepTimer(minutes: m) } }
            Button("Fim da música") { player.setSleepTimerEndOfTrack() }
            if player.sleepDeadline != nil || player.sleepAtEndOfTrack { Button("Desligar", role: .destructive) { player.cancelSleepTimer() } }
        }
    }

    // MARK: Tap halves

    private func half(forward: Bool) -> some View {
        let shown = forward ? forwardText : backwardText
        return ZStack {
            Color.clear
            if shown {
                HStack(spacing: 4) {
                    if !forward { Image("ms.KeyboardDoubleArrowLeft").font(.system(size: 24)) }
                    Text("5 segundos").font(Theme.poppins(14))
                    if forward { Image("ms.KeyboardDoubleArrowRight").font(.system(size: 24)) }
                }
                .foregroundStyle(.white)
                .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) {
            if forward {
                player.seek(to: min(player.duration, player.position + 5))
                withAnimation { forwardText = true }
                Task { @MainActor in try? await Task.sleep(for: .seconds(2)); withAnimation { forwardText = false } }
            } else {
                player.seek(to: max(0, player.position - 5))
                withAnimation { backwardText = true }
                Task { @MainActor in try? await Task.sleep(for: .seconds(2)); withAnimation { backwardText = false } }
            }
        }
        .onTapGesture { showOverlay.toggle() }
    }

    // MARK: Overlay

    private var overlay: some View {
        ZStack {
            // overlay (#242424 at 20%) over the picture, a 64pt black scrim at the foot.
            // Taps fall through to the two halves under it, as in the original: one hides the
            // controls, two step 5 s.
            Color(white: 0.14).opacity(0.2).ignoresSafeArea()
                .allowsHitTesting(false)
            VStack(spacing: 0) {
                Spacer()
                LinearGradient(colors: [.black.opacity(0), .black.opacity(0.6)], startPoint: .top, endPoint: .bottom).frame(height: 64)
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
            VStack(spacing: 0) {
                topBar
                Spacer()
                bottomControls
            }
            transport
        }
    }

    private var topBar: some View {
        HStack(spacing: 8) {
            Button { dismiss() } label: {
                Image("ms.ArrowBackIosNew").font(.system(size: 22)).frame(width: 32, height: 32)
            }
            .padding(.horizontal, 5)
            MarqueeText(text: player.current?.title ?? "", font: Theme.poppins(16, .medium))
            Menu { PlayerMoreMenu(showSleep: $showSleep) } label: {
                Image(icon: "ellipsis").font(.system(size: 22)).frame(width: 48, height: 48)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 64)
        .background(
            LinearGradient(colors: [.black, .black.opacity(0)], startPoint: .top, endPoint: .bottom)
                .padding(.horizontal, -60).ignoresSafeArea(edges: .top)
        )
    }

    private var transport: some View {
        GeometryReader { geo in
            HStack(spacing: 0) {
                circle("ms.SkipPrevious", 48, 36, enabled: player.index > 0) { player.previous() }
                Spacer(minLength: 0)
                circle("ms.Replay5", 48, 36) { player.seek(to: max(0, player.position - 5)) }
                Spacer(minLength: 0)
                circle(player.isPlaying ? "ms.Pause" : "ms.PlayArrow", 64, 48) { player.togglePlayPause() }
                Spacer(minLength: 0)
                circle("ms.Forward5", 48, 36) { player.seek(to: min(player.duration, player.position + 5)) }
                Spacer(minLength: 0)
                circle("ms.SkipNext", 48, 36, enabled: !player.queue.isEmpty) { player.next() }
            }
            .frame(width: max(geo.size.width * 0.3, 280))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func circle(_ icon: String, _ size: CGFloat, _ iconSize: CGFloat, enabled: Bool = true, action: @escaping () -> Void) -> some View {
        Button { action(); scheduleHide() } label: {
            Image(icon).font(.system(size: iconSize)).foregroundStyle(enabled ? Color.white : Color(white: 0.27))
                .frame(width: size, height: size).contentShape(Circle())
        }
        .disabled(!enabled)
    }

    private var bottomControls: some View {
        let fraction = scrub ?? (player.duration > 0 ? player.position / player.duration : 0)
        return VStack(spacing: 0) {
            SeekBar(fraction: fraction, buffered: player.bufferedFraction, loading: player.isLoading,
                    onScrub: { scrub = $0 },
                    onEnd: { player.seek(to: $0 * player.duration); scrub = nil })
                .padding(.vertical, 5)
            HStack(alignment: .top) {
                HStack(spacing: 4) {
                    Text(Self.format(fraction * player.duration)).font(Theme.poppins(11, .medium))
                    Text(" / " + (player.duration > 0 ? Self.format(player.duration) : "--:--")).font(Theme.poppins(12))
                }
                Spacer()
                HStack(spacing: 8) {
                    Button { showSubtitle.toggle(); scheduleHide() } label: {
                        Image(showSubtitle ? "ms.SubtitlesOff" : "ms.Subtitles").font(.system(size: 24)).frame(width: 32, height: 32)
                    }
                    Button { dismiss() } label: {
                        Image("ms.FullscreenExit").font(.system(size: 24)).frame(width: 32, height: 32)
                    }
                }
            }
            .frame(height: 48, alignment: .top)
        }
        .padding(.horizontal, 40)
    }

    private func scheduleHide() {
        hideTask?.cancel()
        guard showOverlay, scrub == nil, !ProcessInfo.processInfo.arguments.contains("-ui-overlay") else { return }
        hideTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled { showOverlay = false }
        }
    }

    static func format(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "00:00" }
        let s = Int(seconds)
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%02d:%02d", s / 60, s % 60)
    }
}

/// The fullscreen seek bar: a 4pt grey buffer bar (indeterminate while loading) under a 5pt white
/// track with an 8pt white thumb.
private struct SeekBar: View {
    let fraction: Double
    let buffered: Double
    let loading: Bool
    let onScrub: (Double) -> Void
    let onEnd: (Double) -> Void
    @State private var phase = false

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let f = min(max(fraction, 0), 1)
            ZStack(alignment: .leading) {
                Capsule().fill(Color(white: 0.27)).frame(height: 4).padding(.horizontal, 3)
                if loading {
                    Capsule().fill(Color.gray).frame(width: w * 0.3, height: 4)
                        .offset(x: phase ? w * 0.7 : 0)
                        .animation(.easeInOut(duration: 1).repeatForever(autoreverses: true), value: phase)
                        .onAppear { phase = true }
                } else {
                    Capsule().fill(Color.gray).frame(width: max(0, (w - 6) * min(max(buffered, 0), 1)), height: 4).padding(.leading, 3)
                }
                Capsule().fill(Color.white).frame(width: max(0, w * f), height: 5)
                Circle().fill(Color.white).frame(width: 8, height: 8).offset(x: max(0, w * f - 4))
            }
            .frame(height: 24)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { onScrub(min(max($0.location.x / w, 0), 1)) }
                .onEnded { onEnd(min(max($0.location.x / w, 0), 1)) })
        }
        .frame(height: 24)
    }
}

/// A one-line title that scrolls on its own when it does not fit (basicMarquee).
struct MarqueeText: View {
    let text: String
    let font: Font
    @State private var textWidth: CGFloat = 0
    @State private var animate = false

    var body: some View {
        GeometryReader { geo in
            let overflow = textWidth > geo.size.width
            Text(text).font(font).lineLimit(1).fixedSize()
                .background(GeometryReader { t in Color.clear.onAppear { textWidth = t.size.width }.onChange(of: text) { _, _ in textWidth = t.size.width } })
                .offset(x: overflow && animate ? -(textWidth - geo.size.width) : 0)
                .animation(overflow ? .linear(duration: Double(max(textWidth - geo.size.width, 1)) / 30).delay(1.2).repeatForever(autoreverses: true) : .default, value: animate)
                .frame(maxHeight: .infinity, alignment: .center)
                .onAppear { animate = true }
        }
        .clipped()
        .frame(height: 32)
    }
}
