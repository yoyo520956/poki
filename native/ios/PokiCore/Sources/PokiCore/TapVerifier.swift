import Foundation

/// Whether a tap landed where it was aimed, judged from the picture on either side of it: the
/// screenshots before and after the tap are compared as a coarse grid of grey levels
/// (`PictureSketch`), so "the screen changed where the finger went down" is a fact about the
/// picture, not about what the app says it did.
///
/// A tap is confirmed when the change reaches the point tapped (a 4-9 point neighbourhood either
/// side of it). When the change is somewhere else, the verdict is `shifted` and carries the window
/// that did change plus the point to aim at instead. Where the picture cannot be decoded (Linux,
/// or a runner that answers with only a hash) nothing is judged.
struct TapVerifier {
    enum Outcome: String, Sendable {
        /// The screen changed where the tap went down.
        case landed
        /// The screen changed, but not at the tap: the offset says how far off it was.
        case shifted
        /// Nothing on the screen changed at all after the tap.
        case missed
        /// No answer either way (no picture, or the picture could not be decoded).
        case unverified
    }

    struct Result: Sendable {
        var outcome: Outcome
        /// Points from the tap to the nearest part of the changed window (0 when the window holds it).
        var offset: Double
        /// The point to aim at instead: the changed window's nearest point, kept inside `frame`.
        var preferred: (x: Double, y: Double)?
        /// The share of the picture that changed (0 to 1).
        var share: Double
        /// What changed, in screen points; nil when nothing was judged.
        var window: Rect?
        /// What the answer says, in one clause.
        var note: String
    }

    /// Slack either side of the tap that still counts as the tap's own doing: a finger put down a
    /// few points off the control still hits it. 9 points wide, then 4 points wide when the finer
    /// check is what the grid can answer.
    static let wideRadius = 9.0
    static let nearRadius = 4.0
    /// Beyond this the change is called the tap's own with a note, rather than a miss.
    static let landedOffset = 12.0
    /// A change further away than this from the tap is not this tap's doing (something else moved).
    static let tooFaraway = 220.0

    /// Judges a tap at `point` from the picture before it and the picture after it.
    /// `frame` is the element the tap was aimed at (for keeping a suggested point inside it), and
    /// `screen` the screen the frames are in; without a screen size nothing is judged.
    static func verify(before: Data?, after: Data?, at point: (x: Double, y: Double),
                       frame: Rect? = nil, screen: ScreenSize? = nil) -> Result {
        let nothing = Result(outcome: .unverified, offset: 0, preferred: nil, share: 0, window: nil, note: "")
        guard let screen, let before, let after, !before.isEmpty, !after.isEmpty else { return nothing }
        let was = PictureSketch(png: before), now = PictureSketch(png: after)
        guard !was.cells.isEmpty, !now.cells.isEmpty, was.cells.count == now.cells.count else {
            var unreadable = nothing
            unreadable.note = "the screenshots could not be decoded here, so the tap was not checked"
            return unreadable
        }
        guard let change = now.change(from: was) else {
            var unreadable = nothing
            unreadable.note = "the two screenshots could not be compared here, so the tap was not checked"
            return unreadable
        }
        let window = Rect(x: change.x * screen.width, y: change.y * screen.height,
                          width: change.width * screen.width, height: change.height * screen.height)
        let bounds = Rect(x: 0, y: 0, width: screen.width, height: screen.height)
        let spot = clamp(point, in: bounds)
        // Nothing moved anywhere: the control does not answer with a visible change, or it did not
        // take the tap. The answer cannot tell those apart, so it says so.
        guard change.share > 0 else {
            return Result(outcome: .missed, offset: 0, preferred: nil, share: 0, window: nil,
                          note: "the screen did not change at all after the tap (a control that answers without a visible change, or the tap went nowhere)")
        }
        // Did the change reach the finger? The wide ring first, the narrow one as well when it
        // answers (a tiny change beside the tap is the control's own highlight).
        let reached: Bool
        if let wide = now.differs(from: was, inside: Self.ring(around: spot, radius: Self.wideRadius, in: bounds), on: screen) {
            reached = wide
        } else if let near = now.differs(from: was, inside: Self.ring(around: spot, radius: Self.nearRadius, in: bounds), on: screen) {
            reached = near
        } else {
            reached = window.intersects(Self.ring(around: spot, radius: Self.wideRadius, in: bounds))
        }
        let offset = Self.distance(from: spot, to: window)
        let share = Int((change.share * 100).rounded())
        if reached {
            if offset <= Self.landedOffset {
                return Result(outcome: .landed, offset: offset, preferred: spot, share: change.share, window: window,
                              note: "the screen changed where the tap went (\(share) % of it)")
            }
            let preferred = Self.preferred(in: window, from: spot, frame: frame)
            return Result(outcome: .shifted, offset: offset, preferred: preferred, share: change.share, window: window,
                          note: "the screen changed \(Int(offset.rounded())) points from the tap (at [\(Int(preferred?.x ?? spot.x)), \(Int(preferred?.y ?? spot.y))], \(share) % of the screen moved)")
        }
        let preferred = Self.preferred(in: window, from: spot, frame: frame)
        let away = Int(offset.rounded())
        if offset > Self.tooFaraway {
            return Result(outcome: .missed, offset: offset, preferred: nil, share: change.share, window: window,
                          note: "nothing changed at the tap; what moved was \(away) points away, so it was something else")
        }
        return Result(outcome: .shifted, offset: offset, preferred: preferred, share: change.share, window: window,
                      note: "nothing changed at the tap; what moved was \(away) points away (at [\(Int(preferred?.x ?? spot.x)), \(Int(preferred?.y ?? spot.y))])")
    }

    /// A point kept on the screen and inside `frame` when there is one, so a suggested retry stays
    /// on the element the tap was meant for.
    private static func preferred(in window: Rect, from spot: (x: Double, y: Double), frame: Rect?) -> (x: Double, y: Double) {
        var wanted = nearest(window, to: spot)
        if let frame, !frame.isEmpty {
            let held = frame.intersection(window)
            if !held.isEmpty, held.contains(wanted) == false { wanted = nearest(window, to: held.centre) }
            wanted = (x: min(max(wanted.x, frame.x), frame.maxX), y: min(max(wanted.y, frame.y), frame.maxY))
        }
        return wanted
    }

    /// The point of `rect` nearest to `p` (the point itself when it is inside).
    private static func nearest(_ rect: Rect, to p: (x: Double, y: Double)) -> (x: Double, y: Double) {
        guard !rect.contains(p) else { return p }
        return (x: min(max(p.x, rect.x), rect.maxX), y: min(max(p.y, rect.y), rect.maxY))
    }

    /// Points from `p` to the nearest part of `rect` (0 when inside).
    private static func distance(from p: (x: Double, y: Double), to rect: Rect) -> Double {
        let near = nearest(rect, to: p)
        return hypot(near.x - p.x, near.y - p.y)
    }

    private static func ring(around p: (x: Double, y: Double), radius: Double, in bounds: Rect) -> Rect {
        let box = Rect(x: p.x - radius, y: p.y - radius, width: radius * 2, height: radius * 2)
        return box.intersection(bounds)
    }

    private static func clamp(_ p: (x: Double, y: Double), in bounds: Rect) -> (x: Double, y: Double) {
        (x: min(max(p.x, bounds.x), bounds.maxX), y: min(max(p.y, bounds.y), bounds.maxY))
    }
}