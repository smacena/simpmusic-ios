import SwiftUI

/// AnalyticsCharts.kt: music ratio rings, fingerprint radar, listening clock, decades.

private let ratioColors: [Color] = [
    Color(red: 0x5A / 255, green: 0xB0 / 255, blue: 0xF0 / 255),
    Color(red: 0x5B / 255, green: 0xE0 / 255, blue: 0xB0 / 255),
    Color(red: 0xB9 / 255, green: 0x8B / 255, blue: 0xF0 / 255),
]

/// Concentric arcs (songs, albums, artists measure different things and add up to no whole).
struct MusicRatioChart: View {
    let stats: Analytics.PeriodStats
    let previous: Analytics.PeriodStats?
    var diameter: CGFloat = 168

    var body: some View {
        let rows: [(String, Int, Int?)] = [
            ("Músicas", stats.distinctTracks, previous?.distinctTracks),
            ("Álbuns", stats.distinctAlbums, previous?.distinctAlbums),
            ("Artistas", stats.distinctArtists, previous?.distinctArtists),
        ]
        let maxValue = max(1, rows.map(\.1).max() ?? 1)
        HStack(spacing: 20) {
            Canvas { ctx, size in
                let stroke = min(size.width, size.height) * 0.085
                let center = CGPoint(x: size.width / 2, y: size.height / 2)
                for (i, row) in rows.enumerated() {
                    let radius = min(size.width, size.height) / 2 - stroke / 2 - CGFloat(i) * stroke * 1.55
                    guard radius > 0 else { continue }
                    var track = Path()
                    track.addArc(center: center, radius: radius, startAngle: .zero, endAngle: .degrees(360), clockwise: false)
                    ctx.stroke(track, with: .color(Theme.body.opacity(0.10)), lineWidth: stroke)
                    let sweep = 360 * 0.92 * Double(row.1) / Double(maxValue)
                    guard sweep > 0 else { continue }
                    var arc = Path()
                    arc.addArc(center: center, radius: radius, startAngle: .degrees(-90), endAngle: .degrees(-90 + sweep), clockwise: false)
                    ctx.stroke(arc, with: .color(ratioColors[i]), style: StrokeStyle(lineWidth: stroke, lineCap: .round))
                }
            }
            .frame(width: diameter, height: diameter)
            VStack(alignment: .leading, spacing: 14) {
                ForEach(0..<rows.count, id: \.self) { i in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 7) {
                            Circle().fill(ratioColors[i]).frame(width: 9, height: 9)
                            Text(rows[i].0).font(Theme.poppins(11)).foregroundStyle(Theme.body).lineLimit(1)
                        }
                        Text("\(rows[i].1)").font(Theme.poppins(16, .bold)).foregroundStyle(.white).lineLimit(1)
                        Text(rows[i].2.map { "antes: \($0)" } ?? "sem período anterior")
                            .font(Theme.poppins(11)).foregroundStyle(Theme.body.opacity(0.7)).lineLimit(1)
                    }
                }
            }
        }
    }
}

/// Five-axis radar against the previous period.
struct FingerprintChart: View {
    let current: Analytics.Fingerprint
    let previous: Analytics.Fingerprint?
    var diameter: CGFloat = 200

    private static let labels = ["Constância", "Descoberta", "Diversidade", "Concentração", "Repetição"]

    var body: some View {
        let grid = Theme.body.opacity(0.18)
        let prevColor = Theme.body.opacity(0.55)
        HStack(spacing: 18) {
            Canvas { ctx, size in
                let center = CGPoint(x: size.width / 2, y: size.height / 2)
                let radius = min(size.width, size.height) / 2 * 0.78
                for fraction in [0.33, 0.66, 1.0] {
                    ctx.stroke(Self.polygon(center, radius, Array(repeating: fraction, count: 5)), with: .color(grid), lineWidth: 1)
                }
                for i in 0..<5 {
                    var line = Path()
                    line.move(to: center)
                    line.addLine(to: Self.point(center, radius, i, 5, 1))
                    ctx.stroke(line, with: .color(grid), lineWidth: 1)
                }
                if let previous {
                    ctx.stroke(Self.polygon(center, radius, previous.axes), with: .color(prevColor), lineWidth: 1.5)
                }
                let now = Self.polygon(center, radius, current.axes)
                ctx.fill(now, with: .color(Theme.seed.opacity(0.22)))
                ctx.stroke(now, with: .color(Theme.seed), lineWidth: 2)
            }
            .frame(width: diameter, height: diameter)
            VStack(alignment: .leading, spacing: 8) {
                ForEach(0..<5, id: \.self) { i in
                    HStack(spacing: 8) {
                        Text(Self.labels[i]).font(Theme.poppins(11)).foregroundStyle(Theme.body).lineLimit(1).frame(width: 96, alignment: .leading)
                        Text("\(Int(current.axes[i] * 100))%").font(Theme.poppins(11)).foregroundStyle(.white).lineLimit(1)
                    }
                }
                HStack(spacing: 12) {
                    legend(Theme.seed, "Este período")
                    if previous != nil { legend(prevColor, "Período anterior") }
                }
                .padding(.top, 4)
            }
        }
    }

    private func legend(_ color: Color, _ label: String) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(label).font(Theme.poppins(11)).foregroundStyle(Theme.body).lineLimit(1)
        }
    }

    static func point(_ c: CGPoint, _ r: CGFloat, _ i: Int, _ n: Int, _ f: Double) -> CGPoint {
        let angle = Double(i) / Double(n) * 2 * .pi - .pi / 2
        return CGPoint(x: c.x + cos(angle) * r * f, y: c.y + sin(angle) * r * f)
    }

    static func polygon(_ c: CGPoint, _ r: CGFloat, _ values: [Double]) -> Path {
        var p = Path()
        for (i, v) in values.enumerated() {
            let pt = point(c, r, i, values.count, min(max(v, 0), 1))
            if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
        }
        p.closeSubpath()
        return p
    }
}

/// 24 filled wedges over a full dark ring; the busiest hour beside it.
struct ListeningClockChart: View {
    let playsByHour: [Int]
    var diameter: CGFloat = 190

    var body: some View {
        let hours = playsByHour.count == 24 ? playsByHour : Array(repeating: 0, count: 24)
        let peak = hours.indices.max { hours[$0] < hours[$1] } ?? 0
        let maxValue = max(1, hours.max() ?? 1)
        HStack(spacing: 20) {
            Canvas { ctx, size in
                let center = CGPoint(x: size.width / 2, y: size.height / 2)
                let outer = min(size.width, size.height) / 2
                let inner = outer * 0.46
                let gap = 2.2
                for (hour, count) in hours.enumerated() {
                    let start = Double(hour) * 15 + gap / 2 - 90
                    let sweep = 15 - gap
                    ctx.fill(Self.wedge(center, inner, outer, start, sweep), with: .color(Theme.body.opacity(0.10)))
                    if count > 0 {
                        let valueOuter = inner + (outer - inner) * CGFloat(count) / CGFloat(maxValue)
                        let color = Double(count) > Double(maxValue) * 0.55 ? Theme.seed : Theme.seed.opacity(0.45)
                        ctx.fill(Self.wedge(center, inner, valueOuter, start, sweep), with: .color(color))
                    }
                }
            }
            .frame(width: diameter, height: diameter)
            VStack(alignment: .leading, spacing: 3) {
                Text("Hora mais movimentada").font(Theme.poppins(11)).foregroundStyle(Theme.body).lineLimit(1)
                Text("\(Self.hourLabel(peak)) – \(Self.hourLabel((peak + 1) % 24))").font(Theme.poppins(16, .bold)).foregroundStyle(.white).lineLimit(1)
                Text("Reproduções nessa hora").font(Theme.poppins(11)).foregroundStyle(Theme.body).lineLimit(1).padding(.top, 8)
                Text("\(hours[peak])").font(Theme.poppins(16, .bold)).foregroundStyle(.white).lineLimit(1)
            }
        }
    }

    static func hourLabel(_ h: Int) -> String { String(format: "%02d:00", h) }

    static func wedge(_ c: CGPoint, _ inner: CGFloat, _ outer: CGFloat, _ startDeg: Double, _ sweepDeg: Double) -> Path {
        var p = Path()
        let steps = 6
        for i in 0...steps {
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

/// Plays by the release decade of their album, with the share of plays that could be dated.
struct DecadeChart: View {
    let stats: Analytics.PeriodStats

    var body: some View {
        let maxValue = max(1, stats.decades.map(\.plays).max() ?? 1)
        let coverage = stats.plays <= 0 ? 0 : stats.datedPlays * 100 / stats.plays
        VStack(alignment: .leading, spacing: 7) {
            ForEach(stats.decades, id: \.decade) { row in
                HStack(spacing: 0) {
                    Text(row.decade < 1960 ? "Antes de 1960" : "\(row.decade)s")
                        .font(Theme.poppins(11)).foregroundStyle(Theme.body).lineLimit(1).frame(width: 88, alignment: .leading)
                    GeometryReader { g in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Theme.body.opacity(0.12))
                            Capsule().fill(row.plays == maxValue ? Theme.seed : Theme.seed.opacity(0.45))
                                .frame(width: g.size.width * min(1, max(0.02, CGFloat(row.plays) / CGFloat(maxValue))))
                        }
                    }
                    .frame(height: 16)
                    Text("\(row.plays)").font(Theme.poppins(11)).foregroundStyle(Theme.body).lineLimit(1)
                        .frame(width: 40, alignment: .leading).padding(.leading, 10)
                }
            }
            Text("Baseado nos \(coverage)% das reproduções com informação de álbum — músicas tocadas em rádio ou como vídeos avulsos não têm ano de lançamento.")
                .font(Theme.poppins(11)).foregroundStyle(Theme.body.opacity(0.7)).padding(.top, 4)
        }
    }
}
