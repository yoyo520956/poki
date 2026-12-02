import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

/// The element a name still finds on the screen now, and where a tap reaches it. Used by
/// `TouchFallback` to re-aim a tap that landed somewhere else: the name the model gave (a label or
/// an identifier) is looked up again in a fresh source, so the point that is tapped is the one the
/// app draws now rather than the one the earlier read measured.
///
/// The app side can use this too, through `hit(label:identifier:in:screen:)`, which takes WebDriverAgent's
/// own XML source: PokiCore reads the same format in-process and on WebDriverAgent, so one lookup
/// serves both paths.
public struct ElementHit {
    public struct Hit: Sendable {
        /// The element found: its label, identifier and where it is now.
        public var text: String
        public var identifier: String?
        public var frame: Rect
        /// The point a tap reaches it at (its centre, or the free point of it nearest the centre).
        public var point: (x: Double, y: Double)
        /// What the tree put over it, when something did: the tap may still miss.
        public var over: String?
        public init(text: String, identifier: String?, frame: Rect, point: (x: Double, y: Double), over: String?) {
            self.text = text
            self.identifier = identifier
            self.frame = frame
            self.point = point
            self.over = over
        }
    }

    /// The element a label or identifier names in this source, and where to tap it.
    /// An exact match on the identifier wins, then an exact match on the label, then the label the
    /// element's text carries (`text` is "label = value"), then a contains match on the label — the
    /// tree often names a button by more than it shows. nil when nothing matches.
    public static func hit(label: String?, identifier: String?, in source: String, screen: ScreenSize) -> Hit? {
        let wanted = (label ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let name = (identifier ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !wanted.isEmpty || !name.isEmpty else { return nil }
        guard let flat = flattenXML(Data(source.utf8)) else { return nil }
        return hit(elements: flat.elements, label: wanted, identifier: name, screen: screen)
    }

    /// The same lookup over elements already read (PokiCore's own tree path).
    static func hit(elements: [Element], label: String, identifier: String, screen: ScreenSize) -> Hit? {
        func point(of e: Element) -> Hit? {
            guard let touch = Layout(all: elements, screen: screen).touchPoint(e) else { return nil }
            return Hit(text: e.text, identifier: e.identifier, frame: e.frame, point: touch.point, over: touch.over)
        }
        if !identifier.isEmpty {
            if let exact = elements.first(where: { $0.identifier == identifier }), let hit = point(of: exact) { return hit }
            if let contains = elements.first(where: { ($0.identifier ?? "").contains(identifier) }), let hit = point(of: contains) { return hit }
        }
        if !label.isEmpty {
            if let exact = elements.first(where: { $0.label == label }), let hit = point(of: exact) { return hit }
            if let carried = elements.first(where: { $0.text == label }), let hit = point(of: carried) { return hit }
            if let holds = elements.first(where: { $0.label?.contains(label) == true || $0.text.contains(label) }), let hit = point(of: holds) { return hit }
        }
        return nil
    }
}