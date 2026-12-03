import Foundation

extension PokiCore {
    /// The owner's view of the screen the agent last tapped: the picture with the tap's ring
    /// already drawn (GET /screenshot/owner). Nil: no read came, or there is no tap to mark.
    public func ownerShot() async -> Data? {
        guard let json = try? await runner.raw("GET", "/screenshot/owner", timeout: 3, countsAsMiss: false),
              let image = json["value"]?["image"]?.string ?? json["value"]?.string else { return nil }
        return Data(base64Encoded: image)
    }
}
