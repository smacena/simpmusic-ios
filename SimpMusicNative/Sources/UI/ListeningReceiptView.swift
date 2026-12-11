import SwiftUI

/// ListeningReceipt.kt: the period's top ten songs printed as a till receipt on scanned paper, in
/// Space Mono, with a barcode seeded from the titles; shared as an image (ShareReceiptSheet).
struct ListeningReceipt {
    struct Line { let plays: Int; let item: String; let durationSeconds: Int }

    let period: String
    let orderNumber: Int
    let name: String?
    let printedOn: Date
    let lines: [Line]
    let seed: Int32

    var itemCount: Int { lines.reduce(0) { $0 + $1.plays } }
    var totalSeconds: Int { lines.reduce(0) { $0 + $1.plays * max(0, $1.durationSeconds) } }
    var authCode: String { String(format: "%06u", UInt32(bitPattern: seed) % 1_000_000) }

    private static let featuring = try! NSRegularExpression(pattern: #"\s*[(\[](feat\.?|ft\.?|featuring)\s[^)\]]*[)\]]"#, options: .caseInsensitive)

    /// "Title - Artist", the title without its "(feat. …)".
    static func item(_ t: Track) -> String {
        let range = NSRange(t.title.startIndex..., in: t.title)
        var title = featuring.stringByReplacingMatches(in: t.title, range: range, withTemplate: "").trimmingCharacters(in: .whitespaces)
        if title.isEmpty { title = t.title }
        return [title, t.artist].filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.joined(separator: " - ")
    }

    static func seconds(_ t: Track) -> Int {
        guard let text = t.durationText else { return 0 }
        return text.split(separator: ":").reduce(0) { $0 * 60 + (Int($1) ?? 0) }
    }

    static func fnv1a(_ text: String) -> Int32 {
        var hash = Int32(bitPattern: 0x811C_9DC5)
        for unit in text.utf16 { hash = (hash ^ Int32(unit)) &* 0x0100_0193 }
        return hash
    }

    static func clock(_ s: Int) -> String { s <= 0 ? "--:--" : String(format: "%d:%02d", s / 60, s % 60) }
    static func total(_ s: Int) -> String { String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) }

    /// barcodeBars: xorshift over the seed, bars of 1–4 units.
    static func bars(seed: Int32, width: Int) -> [(Int, Int)] {
        var state = seed
        func next() -> Float {
            state ^= state << 13
            state ^= Int32(bitPattern: UInt32(bitPattern: state) >> 17)
            state ^= state << 5
            return Float(UInt32(bitPattern: state) % 1000) / 1000
        }
        var out: [(Int, Int)] = []
        var x = 0
        while x < width {
            let w = 1 + Int(next() * 3.2)
            if next() > 0.42 { out.append((x, w)) }
            x += w + 1
        }
        return out
    }
}

private let ink = Color(red: 0x1C / 255, green: 0x1C / 255, blue: 0x1C / 255)
private let paperBase = Color(red: 0xE4 / 255, green: 0xE4 / 255, blue: 0xE4 / 255)

struct ListeningReceiptPaper: View {
    let receipt: ListeningReceipt

    private var mono: Font { .custom("SpaceMono-Regular", size: 16) }

    private var dateLine: String {
        let c = Calendar.current.dateComponents([.weekday, .month, .day, .year], from: receipt.printedOn)
        return "\(Analytics.weekdayFull[c.weekday! - 1]), \(c.day!) de \(Analytics.monthFull[c.month! - 1]) de \(c.year!)"
    }

    var body: some View {
        let order = String(format: "%04d", receipt.orderNumber)
        VStack(alignment: .leading, spacing: 0) {
            Text("SIMPMUSIC").font(Theme.poppins(38, .bold)).foregroundStyle(ink).frame(maxWidth: .infinity)
            Text(receipt.period.uppercased()).font(Theme.poppins(14)).foregroundStyle(ink).frame(maxWidth: .infinity).padding(.top, 11)
            Spacer().frame(height: 36)
            Text((receipt.name.map { "Pedido nº \(order) para \($0)" } ?? "Pedido nº \(order)").uppercased()).font(mono).foregroundStyle(ink)
            Text(dateLine.uppercased()).font(mono).foregroundStyle(ink)
            DashedRule()
            row("QTD", "ITEM", "VALOR")
            DashedRule()
            ForEach(Array(receipt.lines.enumerated()), id: \.offset) { _, line in
                row("\(line.plays)", line.item, ListeningReceipt.clock(line.durationSeconds))
            }
            DashedRule()
            sum("Quantidade de itens:", "\(receipt.itemCount)")
            sum("Total:", ListeningReceipt.total(receipt.totalSeconds))
            DashedRule()
            let year = Calendar.current.component(.year, from: receipt.printedOn)
            Text("CARTÃO Nº: **** **** **** \(year)").font(mono).foregroundStyle(ink).padding(.top, 14)
            Text("CÓD. AUTORIZAÇÃO: \(receipt.authCode)").font(mono).foregroundStyle(ink)
            if let name = receipt.name { Text("TITULAR: \(name.uppercased())").font(mono).foregroundStyle(ink) }
            Text("OBRIGADO POR OUVIR!").font(mono).foregroundStyle(ink).multilineTextAlignment(.center)
                .frame(maxWidth: .infinity).padding(.top, 26)
            Canvas { ctx, size in
                for (x, w) in ListeningReceipt.bars(seed: receipt.seed, width: 210) {
                    ctx.fill(Path(CGRect(x: CGFloat(x), y: 0, width: CGFloat(w), height: size.height)), with: .color(ink))
                }
            }
            .frame(width: 210, height: 42)
            .frame(maxWidth: .infinity)
            .padding(.top, 10).padding(.bottom, 4)
            Text("simpmusic.org").font(.custom("SpaceMono-Regular", size: 14)).foregroundStyle(ink).frame(maxWidth: .infinity)
        }
        .padding(EdgeInsets(top: 40, leading: 20, bottom: 16, trailing: 20))
        .frame(maxWidth: 400)
        .background(paper)
    }

    /// The scanned paper, tiled down the full height over a flat grey.
    private var paper: some View {
        GeometryReader { g in
            ZStack(alignment: .top) {
                paperBase
                if let scan = UIImage(named: "receipt_paper.jpg") {
                    let tile = g.size.width * scan.size.height / max(1, scan.size.width)
                    VStack(spacing: 0) {
                        ForEach(0..<max(1, Int((g.size.height / max(1, tile)).rounded(.up))), id: \.self) { _ in
                            Image(uiImage: scan).resizable().frame(width: g.size.width, height: tile)
                        }
                    }
                }
            }
            .frame(width: g.size.width, height: g.size.height, alignment: .top)
            .clipped()
        }
    }

    private func row(_ qty: String, _ item: String, _ amount: String) -> some View {
        HStack(alignment: .top, spacing: 0) {
            Text(qty.uppercased()).font(mono).foregroundStyle(ink).lineLimit(1).frame(width: 40, alignment: .leading)
            Text(item.uppercased()).font(mono).foregroundStyle(ink).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
            Text(amount).font(mono).foregroundStyle(ink).lineLimit(1).fixedSize().frame(width: 54, alignment: .trailing)
        }
        .padding(.top, 2).padding(.bottom, 4)
    }

    private func sum(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label.uppercased()).font(mono).foregroundStyle(ink)
            Spacer()
            Text(value).font(mono).foregroundStyle(ink)
        }
        .padding(.vertical, 3)
    }
}

private struct DashedRule: View {
    var body: some View {
        Line().stroke(ink, style: StrokeStyle(lineWidth: 1.5, dash: [4.5, 3]))
            .frame(height: 1.5).padding(.vertical, 6)
    }

    private struct Line: Shape {
        func path(in rect: CGRect) -> Path {
            var p = Path()
            p.move(to: CGPoint(x: 0, y: rect.midY))
            p.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
            return p
        }
    }
}

/// ShareImageSheet: the receipt with Save image / Share.
struct ReceiptShareSheet: View {
    let receipt: ListeningReceipt
    @State private var image: UIImage?
    @State private var toast: String?

    var body: some View {
        VStack(spacing: 16) {
            Text("Compartilhe seu recibo").font(Theme.poppins(18, .bold)).foregroundStyle(.white).padding(.top, 20)
            ScrollView {
                ListeningReceiptPaper(receipt: receipt).shadow(radius: 16).padding(.horizontal, 24).padding(.vertical, 8)
            }
            HStack(spacing: 12) {
                Button {
                    guard let image else { return }
                    PhotoSaver.save(image) { ok in show(ok ? "Salvo nas suas fotos" : "Não foi possível salvar a imagem") }
                } label: {
                    Label("Salvar imagem", systemImage: "square.and.arrow.down").font(Theme.poppins(14, .medium))
                        .frame(maxWidth: .infinity).padding(.vertical, 12)
                        .overlay(Capsule().stroke(.white.opacity(0.4), lineWidth: 1))
                }
                .foregroundStyle(.white)
                if let image {
                    ShareLink(item: Image(uiImage: image), preview: SharePreview("Recibo de escuta", image: Image(uiImage: image))) {
                        Label("Compartilhar", systemImage: "square.and.arrow.up").font(Theme.poppins(14, .medium))
                            .frame(maxWidth: .infinity).padding(.vertical, 12)
                            .background(Theme.seed, in: Capsule())
                    }
                    .foregroundStyle(.black)
                }
            }
            .padding(.horizontal, 24).padding(.bottom, 16)
        }
        .background(Theme.surface)
        .presentationDetents([.large])
        .preferredColorScheme(.dark)
        .overlay(alignment: .bottom) {
            if let toast {
                Text(toast).font(Theme.bodyMedium).foregroundStyle(.black)
                    .padding(.horizontal, 16).padding(.vertical, 10).background(Color.white, in: Capsule())
                    .padding(.bottom, 90)
            }
        }
        .task {
            let renderer = ImageRenderer(content: ListeningReceiptPaper(receipt: receipt).frame(width: 400))
            renderer.scale = 3
            image = renderer.uiImage
        }
    }

    private func show(_ text: String) {
        withAnimation { toast = text }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { withAnimation { if toast == text { toast = nil } } }
    }
}

/// UIImageWriteToSavedPhotosAlbum with a completion block.
final class PhotoSaver: NSObject {
    private let done: (Bool) -> Void
    private static var pending: [PhotoSaver] = []

    private init(_ done: @escaping (Bool) -> Void) { self.done = done }

    static func save(_ image: UIImage, done: @escaping (Bool) -> Void) {
        let saver = PhotoSaver(done)
        pending.append(saver)
        UIImageWriteToSavedPhotosAlbum(image, saver, #selector(saved(_:error:context:)), nil)
    }

    @objc private func saved(_ image: UIImage, error: Error?, context: UnsafeRawPointer) {
        DispatchQueue.main.async {
            self.done(error == nil)
            PhotoSaver.pending.removeAll { $0 === self }
        }
    }
}
