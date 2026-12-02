import Foundation

/// The tree and the picture are one moment. After an input (a tap or a drag), the tree the last read
/// gave can be standing still while the screen has moved on: the frames it measured belong to the
/// picture of that read, not to what is on the screen now, and a tap aimed from them can land where
/// the control used to be. This decides when that has happened, and takes one light read of the tree
/// (the source only, no picture) to bring the frames back to the moment the input ended.
///
/// The check is cheap when nothing is wrong: a screenshot only when the tree is already older than
/// the picture, and a tree read only when the picture has moved.
struct FreshReadGuarantee {
    /// A tree this much older than the picture beside it is stale (`Runner.pictureLagLimit` decides
    /// the same thing inside a read).
    static let treeLagLimit = 0.6
    /// The time one re-read gets, and the time that has to be left over for the read after it.
    static let reReadBudget = 1.2
    static let timeLeft = 1.5

    /// Why the tree may no longer describe the screen.
    enum Reason: String, Sendable {
        /// The tree and the picture are of the same moment.
        case fresh
        /// The tree is older than the picture beside it.
        case lagging
        /// The tree stands, but the picture has moved since it was taken.
        case moved
        /// There is nothing to compare (no tree yet, or no picture).
        case unread
    }

    /// Whether the tree read at `treeAt` still describes the screen in the picture at `pictureAt`,
    /// judged first by time and then by the picture's fingerprint.
    static func reason(treeAt: Double?, pictureAt: Double?, tree: PictureSketch?, picture: PictureSketch?) -> Reason {
        guard let treeAt, let pictureAt else { return .unread }
        if pictureAt - treeAt > Self.treeLagLimit { return .lagging }
        guard let tree, let picture else { return .unread }
        if picture.differs(from: tree) { return .moved }
        return .fresh
    }

    /// One light read of the tree after an input, when the one from the last read no longer describes
    /// the screen. Returns the clause the action's answer carries, or "" when the tree stood.
    @discardableResult static func note(after action: String, computer: Computer, until: Double) async -> String {
        guard until - now() > Self.timeLeft else { return "" }
        let at = now()
        guard let treeAt = computer.lastTreeAt, let picture = computer.lastPicture, at - treeAt > Self.treeLagLimit else { return "" }
        let lag = at - treeAt
        // The tree is old: is the screen still the one it measured? One screenshot says so (a hash,
        // where the picture cannot be decoded).
        let shot = try? await computer.runner.screenshot(timeout: min(1.0, max(0.2, until - now() - Self.reReadBudget - 0.3)))
        let taken = PictureSketch(png: shot ?? Data())
        guard picture.differs(from: taken) else {
            return "" // The screen has not moved, so the frames still hold.
        }
        let budget = min(Self.reReadBudget, max(0.2, until - now() - 0.4))
        guard let again = try? await computer.runner.tree(timeout: budget, format: computer.config.treeFormat) else {
            return "the tree after the \(action) could not be read again (\(Int((lag * 1000).rounded())) ms behind the picture), so its frames are from before the \(action)"
        }
        // The frames the next tap is aimed from are the screen's now. The element numbers of the
        // read before stand: the read after this input numbers the elements again, and a listing
        // made here would only be wrong for the elements that came and went in between.
        computer.lastAll = again.elements
        computer.lastTreeAt = now()
        return "fresh read: the tree stood \(Int((lag * 1000).rounded())) ms behind the picture, so it was read again after the \(action) (\(again.elements.count) elements, the frames are the screen's now)"
    }
}