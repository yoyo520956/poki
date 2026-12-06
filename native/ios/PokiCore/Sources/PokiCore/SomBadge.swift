import Foundation

/// One numbered badge drawn on the screenshot that comes with a `look` answer: the element's number
/// as the answer's listing numbers it, marked at the element's frame. The picture and the listing are
/// one read, so "tap 7" is the box marked 7 on the picture — the model no longer has to read a frame
/// in the text and find that box by eye on the picture, which is where taps used to drift.
public struct SomBadge: Sendable {
    /// The number the listing gives the element: the badge's text.
    public var number: Int
    /// The element's frame in screen points, the listing's own coordinates.
    public var frame: Rect
    /// The element's role, so the badge can be tinted by what it is.
    public var type: String

    public init(number: Int, frame: Rect, type: String) {
        self.number = number
        self.frame = frame
        self.type = type
    }
}

extension SomBadge {
    /// The kinds a badge is tinted by. A field is where text goes (the keyboard's reason to be), a
    /// control is a switch or a picker, and everything else is a plain target.
    public enum Kind: String, Sendable {
        case field, control, target
    }

    /// What this badge is tinted as, from the element's type in the tree.
    public var kind: Kind {
        switch type {
        case "TextField", "SecureTextField", "SearchField", "TextView", "DatePicker", "Picker", "PickerWheel", "Keyboard", "Key":
            return .field
        case "Switch", "Toggle", "CheckBox", "RadioButton", "SegmentedControl", "Slider", "Stepper", "IncrementArrow", "DecrementArrow":
            return .control
        default:
            return .target
        }
    }

    /// The badges of a listing, in the listing's order: one per listed element that has real area
    /// on the screen. Elements with no area (off-screen, zero frames) get none — a badge the model
    /// cannot see the frame of would only mislead.
    public static func badges(of listed: [(ref: Int, element: Element)], on screen: ScreenSize) -> [SomBadge] {
        guard screen.width > 0, screen.height > 0 else { return [] }
        var out: [SomBadge] = []
        out.reserveCapacity(listed.count)
        for pair in listed {
            let f = pair.element.frame
            guard f.width >= 4, f.height >= 4 else { continue }
            // The part of the frame that is on the screen, if any: a badge for an element that is
            // half scrolled off sits at the corner that is still visible.
            let visible = Rect(x: max(f.x, 0), y: max(f.y, 0),
                               width: min(f.maxX, screen.width) - max(f.x, 0),
                               height: min(f.maxY, screen.height) - max(f.y, 0))
            guard visible.width >= 4, visible.height >= 4 else { continue }
            out.append(SomBadge(number: pair.ref, frame: f, type: pair.element.type))
        }
        return out
    }
}