import AppKit
import SwiftUI

/// The text of a found page laid out word by word, so that the spider knows where every word is.
struct ReaderPassage {
    struct Word {
        let text: String
        let rect: CGRect
        let wanted: Bool  // from the query
    }

    static let size: CGFloat = 13.5
    private(set) var words: [Word] = []
    private(set) var height: CGFloat = 0

    init() {}

    init(_ text: String, width: CGFloat, limit: CGFloat, stems: [String]) {
        let flat = text.split(whereSeparator: \.isWhitespace).map { $0.count > 34 ? "\($0.prefix(32))…" : String($0) }.joined(separator: " ")
        guard !flat.isEmpty, width > 60 else { return }
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 5
        let store = NSTextStorage(string: flat, attributes: [.font: NSFont.systemFont(ofSize: Self.size), .paragraphStyle: style])
        let pieces = flat.components(separatedBy: " ")
        let wanted = pieces.map { piece in
            let bare = piece.lowercased().replacingOccurrences(of: "ё", with: "е").trimmingCharacters(in: .punctuationCharacters)
            return stems.contains { bare.hasPrefix($0) }
        }
        var start = 0
        for (piece, isWanted) in zip(pieces, wanted) {  // bold words are wider, the layout has to know them
            let length = (piece as NSString).length
            if isWanted { store.addAttribute(.font, value: NSFont.systemFont(ofSize: Self.size, weight: .semibold), range: NSRange(location: start, length: length)) }
            start += length + 1
        }
        let manager = NSLayoutManager(), room = NSTextContainer(size: CGSize(width: width, height: limit))
        room.lineFragmentPadding = 0
        manager.addTextContainer(room)
        store.addLayoutManager(manager)
        let shown = manager.characterRange(forGlyphRange: manager.glyphRange(for: room), actualGlyphRange: nil)
        let line = ceil(NSFont.systemFont(ofSize: Self.size).boundingRectForFont.height * 0.92)

        var place = 0
        for (piece, isWanted) in zip(pieces, wanted) {
            let range = NSRange(location: place, length: (piece as NSString).length)
            place += range.length + 1
            guard range.length > 0, NSMaxRange(range) <= NSMaxRange(shown) else { continue }
            var box = manager.boundingRect(forGlyphRange: manager.glyphRange(forCharacterRange: range, actualCharacterRange: nil), in: room)
            box.size.height = min(box.height, line)
            words.append(Word(text: piece, rect: box, wanted: isWanted))
        }
        if NSMaxRange(shown) < (flat as NSString).length, let last = words.popLast() {
            words.append(Word(text: "…", rect: last.rect, wanted: false))
        }
        height = words.map(\.rect.maxY).max() ?? 0
    }
}

/// The small spider of the reader: it goes along the lines from the first word to the last, and the words rise under its feet.
@MainActor
final class ReaderSpider: ObservableObject {
    /// Until the last word is reached
    @Published private(set) var isReading = false
    private(set) var passage = ReaderPassage()
    private var pace: CGFloat = 135
    private var rest: CGFloat = 0
    private var rig = PredSpiderRig(pos: CGPoint(x: 60, y: -40), heading: .pi / 2, scale: 0.66)
    private var stops: [CGPoint] = []
    private var stop = 0
    private var lastTick: TimeInterval = 0
    private var sec: Double = 0
    private var done: CGFloat = 0  // the line the spider has reached

    func read(_ passage: ReaderPassage) {
        self.passage = passage
        rig.setFootholds(passage.words.map { Foothold(rect: $0.rect, wanted: $0.wanted) })
        stop = 0
        done = 0
        // Every second line, there and back: the legs reach the lines between
        let lines = Dictionary(grouping: passage.words) { Int($0.rect.midY) }.sorted { $0.key < $1.key }.map(\.value)
        stops = stride(from: 0, to: lines.count, by: 2).enumerated().flatMap { n, i -> [CGPoint] in
            let left = lines[i].map(\.rect.minX).min() ?? 0, right = lines[i].map(\.rect.maxX).max() ?? 0, y = lines[i][0].rect.midY + 6
            let ends = [CGPoint(x: left + min(34, (right - left) / 3), y: y), CGPoint(x: right - min(34, (right - left) / 3), y: y)]
            return n % 2 == 0 ? ends : ends.reversed()
        }
        let way = zip(stops, stops.dropFirst()).reduce(0) { $0 + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y) }
        pace = max(130, min(290, way / 11))  // a long text is not slower to read than anyone would wait
        rest = 0
        isReading = !stops.isEmpty
    }

    func step(now: TimeInterval) {
        let dt = CGFloat(min(0.04, max(0.001, now - lastTick)))
        defer { lastTick = now }
        guard lastTick > 0, !stops.isEmpty else { return }
        sec += Double(dt)
        rig.probe = 0.6
        let goal = stops[min(stop, stops.count - 1)]
        let left = rig.moveTo(goal.x, goal.y, maxSpeed: rig.pos.y < 0 ? 320 : pace, dt: dt, sec: sec)
        done = max(done, min(rig.pos.y + 4, passage.height + 8))
        guard left < 9 else { return }
        if stop < stops.count - 1 {
            stop += 1
        } else {
            done = passage.height + 20
            rest += dt
            if rest > 0.9, isReading { DispatchQueue.main.async { self.isReading = false } }
        }
    }

    /// The text itself, and over it the marked lines and the spider while the search runs.
    func draw(_ context: inout GraphicsContext, style: SpiderStyle) {
        let amber = Color(red: 1.0, green: 0.78, blue: 0.16)
        for (k, word) in passage.words.enumerated() {
            if word.rect.midY < done - 8 {
                context.fill(Path(word.rect.insetBy(dx: -2.2, dy: -1)), with: .color(amber.opacity(0.10)))
            }
            if let up = rig.risen[k]?.height, up > 0.15 { continue }  // it is drawn risen below
            context.draw(label(word), at: CGPoint(x: word.rect.minX, y: word.rect.midY), anchor: .leading)
        }
        guard !passage.words.isEmpty else { return }
        rig.drawWords(context: &context, style: style, onLight: false) { k, layer, box in
            guard passage.words.indices.contains(k) else { return }
            let word = passage.words[k]
            let grown = box.height / (word.rect.height + 4)
            layer.draw(label(word, size: ReaderPassage.size * grown), at: CGPoint(x: box.midX, y: box.midY), anchor: .center)
        }
        rig.draw(context: &context, sec: sec, surface: .dark, style: style)
    }

    private func label(_ word: ReaderPassage.Word, size: CGFloat = ReaderPassage.size) -> Text {
        Text(word.text)
            .font(.system(size: size, weight: word.wanted ? .semibold : .regular))
            .foregroundStyle(.white.opacity(word.wanted ? 1 : 0.86))
    }
}
