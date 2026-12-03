import Foundation

/// Where the words are on the picture: the text a screenshot carries, as regions in screen points,
/// so a tap can be aimed at a word the element tree does not name. Read through `CoreHost.recognizeText`
/// (Vision on the phone, the same call the collapsed-element path already uses), on its own time
/// budget, and kept small: the regions list is what the answer carries, the tap candidates are the
/// short single lines that look like controls.
struct ScreenTextMap {
    /// One region of text: what it says and where it is on the screen, in points.
    struct Region: Sendable, Equatable {
        public var text: String
        public var box: Rect
        public init(text: String, box: Rect) { self.text = text; self.box = box }
        public var centre: (x: Double, y: Double) { (x: box.x + box.width / 2, y: box.y + box.height / 2) }
        public var words: Int { text.split(whereSeparator: { $0 == " " || $0 == "\n" }).count }
        public var lines: Int { text.split(whereSeparator: { $0 == "\n" || $0 == "\r" }).count }
    }

    /// The text on the picture, in reading order, with the regions a tap could mean first in the
    /// candidates list: one short line, big enough to be a control and not taking the whole screen.
    struct Map: Sendable {
        public var regions: [Region]
        public var candidates: [Region]
        /// How long the read took (ms), so the answer can say what it cost.
        public var ms: Int
    }

    /// The time one read of the picture gets. A slow recogniser must not hold the read's answer.
    static let budget: Double = 1.2

    /// Reads the text on `png` and maps it to `screen` points, within `budget` seconds.
    /// nil when there is no picture, no screen size, no time, or the read found nothing.
    static func read(png: Data?, screen: ScreenSize?, host: CoreHost, until: Double, budget: Double = Self.budget) async -> Map? {
        guard let png, !png.isEmpty, let screen, let left = Self.left(until: until, budget: budget) else { return nil }
        let began = now()
        guard let texts = (try? await withDeadline(left, "reading text from the picture", { await host.recognizeText(inPNG: png) })) ?? nil,
              !texts.isEmpty else { return nil }
        let regions = texts.compactMap { t -> Region? in
            let box = Rect(x: t.box.x * screen.width, y: t.box.y * screen.height,
                           width: t.box.width * screen.width, height: t.box.height * screen.height)
            guard !t.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !box.isEmpty else { return nil }
            return Region(text: t.text, box: box)
        }.sorted { ($0.box.y, $0.box.x) < ($1.box.y, $1.box.x) }
        guard !regions.isEmpty else { return nil }
        return Map(regions: regions, candidates: Self.candidates(in: regions, screen: screen), ms: Int(((now() - began) * 1000).rounded()))
    }

    /// The regions that look like something to tap: a single short line, of a size a control is, and
    /// not a block of text filling the screen. A guess from the picture alone — the tree, when it has
    /// one, says whether it is a button.
    static func candidates(in regions: [Region], screen: ScreenSize) -> [Region] {
        regions.filter { r in
            r.lines <= 1 && r.words <= 8 && r.text.count <= 40
                && r.box.width >= 24 && r.box.height >= 18 && r.box.width < 0.9 * screen.width
        }
    }

    /// The line the answer's header carries: "screen text: N regions (M ms)" with how many of them
    /// look tap-able, so the model knows the picture was read and how long that took.
    static func line(_ map: Map) -> String {
        let more = map.candidates.isEmpty ? "" : ", \(map.candidates.count) tap-able: \(map.candidates.prefix(4).map { "\"\($0.text.prefix(24))\"" }.joined(separator: ", "))"
        return "screen text: \(map.regions.count) regions (\(map.ms) ms)\(more)"
    }

    /// The time left for the read, never more than the budget and never all of the call's.
    private static func left(until: Double, budget: Double) -> Double? {
        let left = min(budget, until - now() - 0.4)
        return left > 0.2 ? left : nil
    }
}