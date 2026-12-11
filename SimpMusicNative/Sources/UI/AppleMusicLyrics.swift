import SwiftUI

/// The Apple Music lyrics style (AppleMusicLyricsLines.kt + the rich-sync word renderer in
/// LyricsView.kt), every number lifted from there, which took them from AMLL.
enum AppleLyrics {
    static let fontSize: CGFloat = 28
    static let lineHeight: CGFloat = 34
    static let gap: CGFloat = 20
    static let subFontSize: CGFloat = 14
    static let subLineHeight: CGFloat = 21
    static let mainToSubGap: CGFloat = 12
    static let paddingX: CGFloat = 20
    static let cornerRadius: CGFloat = 8
    static let pressedBackground = Color.white.opacity(0.067)
    static let wrappedLineSpacing: CGFloat = 2
    static let pendingWord = Color(red: 0x8E / 255, green: 0x8E / 255, blue: 0x8E / 255)
    static let translated = Color.white.opacity(0.78)
    static let romanized = Color.white.opacity(0.62)
    static let inactiveLine = Color(red: 0x9B / 255, green: 0x9B / 255, blue: 0x9B / 255)

    static let blurPerLineEm: CGFloat = 0.095
    static let blurMaxEm: CGFloat = 0.45
    static let activeAlpha: Double = 1
    static let alphaFalloffPerLine: Double = 0.25
    static let minLineAlpha: Double = 0.25
    static let preRollAlpha: Double = 0.6

    static var font: Font { Theme.poppins(fontSize, .bold) }
    static var subFont: Font { Theme.poppins(subFontSize) }
}

/// Depth of field for one line (Modifier.appleMusicLyricFocus): signed distance from the sung line
/// drives blur and dimming; lines already sung count one further, so the page behind the singer
/// recedes faster than the page ahead. Both animate over 400 ms.
struct AppleLyricFocus: ViewModifier {
    let distanceFromCurrent: Int
    let blurEnabled: Bool
    let hasActiveLine: Bool
    let allLinesCurrent: Bool

    func body(content: Content) -> some View {
        let distance = distanceFromCurrent < 0 ? abs(distanceFromCurrent) + 1 : distanceFromCurrent
        let blur: CGFloat = (!blurEnabled || allLinesCurrent || !hasActiveLine || distanceFromCurrent == 0)
            ? 0 : AppleLyrics.fontSize * min(CGFloat(distance) * AppleLyrics.blurPerLineEm, AppleLyrics.blurMaxEm)
        let alpha: Double = allLinesCurrent ? AppleLyrics.activeAlpha
            : !hasActiveLine ? AppleLyrics.preRollAlpha
            : distanceFromCurrent == 0 ? AppleLyrics.activeAlpha
            : max(AppleLyrics.minLineAlpha, 1 - Double(distance) * AppleLyrics.alphaFalloffPerLine)
        // Alpha before blur: fading a blurred layer washes the blur out into a flat smear.
        return content
            .opacity(alpha)
            .blur(radius: blur, opaque: false)
            .animation(.easeInOut(duration: 0.4), value: blur)
            .animation(.easeInOut(duration: 0.4), value: alpha)
    }
}

/// One line, Apple Music style: one size for every line, white when sung and grey otherwise, with
/// the romanization and the translation beneath at the sub-line scale.
struct AppleLyricsLineItem<Main: View>: View {
    let isCurrent: Bool
    let romanized: String?
    let translated: String?
    @ViewBuilder let main: () -> Main

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            main()
            if let romanized {
                Text(romanized).font(AppleLyrics.subFont)
                    .lineSpacing(AppleLyrics.subLineHeight - AppleLyrics.subFontSize * 1.2)
                    .foregroundStyle(isCurrent ? AppleLyrics.romanized : AppleLyrics.inactiveLine)
                    .padding(.top, AppleLyrics.mainToSubGap)
            }
            if let translated {
                Text(translated).font(AppleLyrics.subFont)
                    .lineSpacing(AppleLyrics.subLineHeight - AppleLyrics.subFontSize * 1.2)
                    .foregroundStyle(isCurrent ? AppleLyrics.translated : AppleLyrics.inactiveLine)
                    .padding(.top, AppleLyrics.mainToSubGap)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, AppleLyrics.gap)
    }
}

/// A timed word of a rich-synced line: when it starts and when the next one does.
struct TimedWord: Hashable {
    let text: String
    let start: Double
    let end: Double
}

/// The sung rich-synced line: each word wipes in character by character, a glow follows the
/// playhead across the characters (rising quickly ahead of it and trailing off behind), each sung
/// character lifts slightly, and held notes swell and bloom by AMLL's emphasis curve.
struct AppleRichLine: View {
    let words: [TimedWord]
    let isCurrent: Bool
    /// The playhead, read every frame.
    let clock: (Date) -> Double
    let playing: Bool

    var body: some View {
        if isCurrent {
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !playing)) { context in
                let heard = clock(context.date)
                WordFlow(spacing: AppleLyrics.fontSize * 0.26, lineSpacing: AppleLyrics.wrappedLineSpacing + 6) {
                    ForEach(Array(words.enumerated()), id: \.offset) { index, word in
                        AppleRichWord(word: word, heard: heard, isLast: index == words.count - 1)
                    }
                }
            }
        } else {
            WordFlow(spacing: AppleLyrics.fontSize * 0.26, lineSpacing: AppleLyrics.wrappedLineSpacing + 6) {
                ForEach(Array(words.enumerated()), id: \.offset) { _, word in
                    Text(word.text).font(AppleLyrics.font).foregroundStyle(AppleLyrics.pendingWord)
                }
            }
        }
    }
}

private struct AppleRichWord: View {
    let word: TimedWord
    let heard: Double
    let isLast: Bool

    // AMLL's initEmphasizeAnimation constants.
    private static let ampRefMs = 2000.0, blurRefMs = 3000.0, minDurationMs = 1000.0
    private static let ampGain = 0.6, blurGain = 0.5, ampCap = 1.2, blurCap = 0.8
    private static let lastWordAmp = 1.6, lastWordBlur = 1.5
    private static let scaleEm = 0.1, riseEm = 0.025, glowRadiusEm = 0.3
    private static let flareReachChars = 3.5, flareFade = 2.5, flareAttack = 0.5, flareTailChars = 2.5
    private static let charRiseEm = 0.065, charRiseSeconds = 1.0
    private static let sungGlowAlpha = 0.95, sungGlowEm = 0.26

    var body: some View {
        let font = Double(AppleLyrics.fontSize)
        let duration = max(word.end - word.start, 0.001)
        let isPast = heard >= word.end
        let isActive = heard >= word.start && heard < word.end
        let progress = isPast ? 1 : isActive ? (heard - word.start) / duration : 0
        let emphasis = max(Self.minDurationMs, duration * 1000)
        let ampRaw = emphasis / Self.ampRefMs
        let amount = min(Self.ampCap, (ampRaw > 1 ? ampRaw.squareRoot() : ampRaw * ampRaw * ampRaw) * Self.ampGain * (isLast ? Self.lastWordAmp : 1))
        let blurRaw = emphasis / Self.blurRefMs
        let blurAmount = min(Self.blurCap, (blurRaw > 1 ? blurRaw.squareRoot() : blurRaw * blurRaw * blurRaw) * Self.blurGain * (isLast ? Self.lastWordBlur : 1))
        // The flare gate rises over 500 ms once the word starts and fades over 2.5 s after it ends.
        let gate = isActive ? min(1, (heard - word.start) / Self.flareAttack)
            : isPast ? max(0, min(1, duration / Self.flareAttack) - (heard - word.end) / Self.flareFade) : 0
        let eased = Self.empEasing(progress)
        let held = eased * blurAmount > 0.01
        let glowRadius = held ? min(Self.glowRadiusEm, blurAmount * Self.glowRadiusEm) * font : Self.sungGlowEm * font
        let chars = Array(word.text)
        let count = Double(max(chars.count, 1))
        HStack(spacing: 0) {
            ForEach(Array(chars.enumerated()), id: \.offset) { i, ch in
                let from = Double(i) / count, to = Double(i + 1) / count
                let charProgress = min(1, max(0, (progress - from) / (to - from)))
                let charPast = progress >= to
                let charActive = isActive && progress >= from && progress < to
                let delta = progress - (from + to) / 2
                let reach = max(Self.flareReachChars / count, 0.0001)
                let shape = delta > 0 ? exp(-delta / (Self.flareTailChars / count)) : min(1, max(0, 1 - abs(delta) / reach))
                let flare = gate <= 0 ? 0 : shape * gate
                let charStart = word.start + from * duration
                let riseT = charProgress > 0 ? min(1, max(0, (heard - charStart) / Self.charRiseSeconds)) : 0
                let rise = Self.fastOutSlowIn(riseT)
                let glowAlpha = held ? min(1, eased * blurAmount) : Self.sungGlowAlpha * flare
                Text(String(ch)).font(AppleLyrics.font)
                    .foregroundStyle(charPast ? Color.white : charActive ? Self.lerp(charProgress) : AppleLyrics.pendingWord)
                    .shadow(color: .white.opacity(glowAlpha), radius: glowRadius / 2)
                    .offset(y: -rise * Self.charRiseEm * font)
            }
        }
        .fixedSize()
        .scaleEffect(1 + eased * Self.scaleEm * amount)
        .offset(y: -eased * Self.riseEm * amount * font)
    }

    private static func lerp(_ t: Double) -> Color {
        let p = 0x8E / 255.0
        let v = p + (1 - p) * t
        return Color(red: v, green: v, blue: v)
    }

    private static let bezIn = CubicBezier(0.2, 0.4, 0.58, 1)
    private static let bezOut = CubicBezier(0.3, 0, 0.58, 1)
    private static let fosi = CubicBezier(0.4, 0, 0.2, 1)

    static func empEasing(_ x: Double) -> Double {
        x < 0.5 ? bezIn.y(at: min(1, max(0, x / 0.5))) : 1 - bezOut.y(at: min(1, max(0, (x - 0.5) / 0.5)))
    }

    static func fastOutSlowIn(_ x: Double) -> Double { fosi.y(at: x) }
}

/// Compose's CubicBezierEasing.
struct CubicBezier {
    let x1, y1, x2, y2: Double
    init(_ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double) { self.x1 = x1; self.y1 = y1; self.x2 = x2; self.y2 = y2 }

    private func curve(_ t: Double, _ a: Double, _ b: Double) -> Double {
        3 * a * (1 - t) * (1 - t) * t + 3 * b * (1 - t) * t * t + t * t * t
    }

    func y(at x: Double) -> Double {
        if x <= 0 { return 0 }
        if x >= 1 { return 1 }
        var lo = 0.0, hi = 1.0, t = x
        for _ in 0 ..< 24 {
            t = (lo + hi) / 2
            if curve(t, x1, x2) < x { lo = t } else { hi = t }
        }
        return curve(t, y1, y2)
    }
}

/// Lays words out left to right, wrapping like text.
struct WordFlow: Layout {
    var spacing: CGFloat
    var lineSpacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, maxX: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width { x = 0; y += rowHeight + lineSpacing; rowHeight = 0 }
            x += size.width + spacing
            maxX = max(maxX, x - spacing)
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: proposal.width ?? maxX, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX { x = bounds.minX; y += rowHeight + lineSpacing; rowHeight = 0 }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}
