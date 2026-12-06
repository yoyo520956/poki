import CryptoKit
import Foundation
import ImageIO
import PokiCore
import UniformTypeIdentifiers
import UIKit

/// PokiCore, linked: the on-phone MCP server behind the relay. This maps its events onto the shell's,
/// and answers its host questions (signing key, connector hashes, JPEG encoding, the runner's state).
final class LiveCore: CoreSession {
    private let host: AppCoreHost
    private let core: PokiCore
    let events: AsyncStream<ShellEvent>
    private let continuation: AsyncStream<ShellEvent>.Continuation
    private var pump: Task<Void, Never>?

    init(host: AppCoreHost, transport: HTTPTransport, storage: PokiStorage = .live) {
        self.host = host
        var config = CoreConfig()
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "unknown"
        config.relayAppVersion = "\(version) (\(build))"
        // Signing tools may rename the app; its own id is Poki too.
        if let own = Bundle.main.bundleIdentifier { config.ownApps.append(own) }
        // Read at each step, from the saved choice the Approvals page shows: Never Ask lets optional
        // steps go; payments, deletions and guarded apps still wait.
        config.approvalMode = { ApprovalClassifier.mode(in: storage) }
        // Agents › Computers: a computer the owner turned off, or has not answered yet, is refused.
        config.computerAccess = { ComputerAccess.decision($0.id) }
        // Read at each run, from Settings › Models › Fast Decisions: nil until a model is picked, and
        // a routine then stops where the screen differs, as it always did.
        config.decider = { QuickFixes.decider }
        // Apps by name, from the apps Poki knows and the phone's own app list; the two speed-ups read
        // their Testing Options switch.
        config.resolveApp = { KnownApps.launchID($0) }
        config.resolveInstalledApp = { KnownApps.installedLaunchID($0, isInstalled: Self.isInstalledOnPhone) }
        config.appNames = { SpeedOptions.appNames }
        config.quickRead = { SpeedOptions.quickRead }
        config.screenHistory = HistoryStore.agentSource
        core = PokiCore(config: config, host: host, transport: transport)
        (events, continuation) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(64))
        let continuation = self.continuation
        pump = Task { [core] in
            for await event in core.events {
                if case .toolStarted(let activity) = event, let intent = activity.intent {
                    continuation.yield(.stepIntent(session: activity.session, intent: intent))
                }
                continuation.yield(Self.map(event))
            }
        }
        core.onSession { signal in continuation.yield(.session(signal)) }
    }

    /// 0.3.1's Ask Before Sensitive Steps switch, which `ApprovalChoice.resolve` still reads.
    static let askKey = "approvals.ask"

    private static func isInstalledOnPhone(_ id: String) -> Bool {
        if KnownApps.isInstalledOnPhone(id) { return true }
        if Thread.isMainThread {
            return MainActor.assumeIsolated { AppIconStore.installedOnPhone(id) == true }
        }
        return DispatchQueue.main.sync {
            MainActor.assumeIsolated { AppIconStore.installedOnPhone(id) == true }
        }
    }

    deinit { pump?.cancel() }

    func start(relay: RelayAddress) { core.start(relay: relay) }
    /// A computer's connection over USB or Wi-Fi (LocalListener): PokiCore proves both sides and
    /// answers its requests as it answers the relay's (issue #609).
    func serveLocal(_ connection: WebSocketConnection, transport: LocalTransport, computers: LocalComputers) async {
        await core.serveLocal(connection, transport: transport, host: computers)
    }
    func stop() { core.stop(); continuation.yield(.relay(.off)) }
    func resolveApproval(id: String, approved: Bool) { core.resolveApproval(id: id, approved: approved) }
    /// The person finished a handed-off screen (Done on the Live Activity): PokiCore lets inputs through again.
    func handoffDone(id: String) { core.handoffDone(id: id) }
    func clearTap(on text: String, inApp bundleID: String?, named name: String?, waiting seconds: Double) async -> TapClearance {
        await core.clearTap(on: text, inApp: bundleID, named: name, waiting: seconds)
    }
    func ownerShot() async -> Data? { await core.ownerShot() }
    func clearConnectorStep(connector: String, summary: String, always: Bool, waiting seconds: Double) async -> TapClearance {
        await core.clearConnectorStep(connector: connector, summary: summary, always: always, waiting: seconds)
    }
    func accessChanged() { core.accessChanged() }
    /// The app's own MCP tools (ask_poki), after look, do and status.
    func setHostTools(_ tools: [HostTool]) { core.setHostTools(tools) }
    func saveTaskMemories(_ writes: [TaskMemoryWrite], conversation: String, task: String) -> [Int] {
        core.saveTaskMemories(writes, conversation: conversation, task: task)
    }
    func tool(_ name: String, arguments: String) async -> ToolResult { await core.tool(name, arguments: arguments) }
    /// `look`, `do` or `status` for the chat's model loop inside the app.
    /// `conversation`: the chat a `skills` call comes from, kept with a note as where it was heard.
    func callTool(_ name: String, arguments: String, localSession: String? = nil, expectedApps: Set<String>? = nil, conversation: String? = nil, localTask: String? = nil, offeredMemoryIDs: Set<String> = [], onActionSucceeded: PokiCore.ActionSucceeded? = nil) async -> PokiCore.ToolAnswer {
        await core.callTool(name, arguments: arguments, localSession: localSession, expectedApps: expectedApps, conversation: conversation, localTask: localTask, offeredMemoryIDs: offeredMemoryIDs, onActionSucceeded: onActionSucceeded)
    }
    func settle(timeout: Double) async -> Bool { await core.settle(timeout: timeout) }
    func itemPictures(_ requests: [String: ItemPictureRequest], localTask: String) async -> [ItemPictures] {
        await core.itemPictures(requests, localTask: localTask)
    }
    func bindCompanionTarget() async -> Bool { await core.bindCompanionTarget() }
    func prepareWorkspace(session: String) async -> Bool { await core.prepareWorkspace(session: session) }
    func discardWorkspace(session: String) async { await core.discardWorkspace(session: session) }
    func clearWorkspacePaneForSetup(session: String) async -> Bool {
        await core.clearWorkspacePaneForSetup(session: session)
    }
    func workspaceLauncherStep(session: String, request: JSON) async throws -> JSON {
        try await core.workspaceLauncherStep(session: session, request: request)
    }
    /// Ends the task: the phone goes back to the app it began in (or, `switching: false`, stays). The
    /// line says what happened.
    func finishTask(switching: Bool = true, localSession: String? = nil, ifNoLocalWorkspace: Bool = false, localTask: String? = nil) async -> String? {
        await core.finishTask(switching: switching, localSession: localSession, ifNoLocalWorkspace: ifNoLocalWorkspace, localTask: localTask)
    }
    func bringBackTargetApp(why: String, shouldRun: (@Sendable () async -> Bool)? = nil) async -> String? {
        await core.bringBackTargetApp(why: why, shouldRun: shouldRun)
    }
    func clearTaskScreenshots(localTask: String) {
        core.clearTaskScreenshots(localTask: localTask)
    }
    func finishTask(session: String) async -> String? { await core.finishTask(session: session) }

    private static func map(_ event: CoreEvent) -> ShellEvent {
        switch event {
        case .relay(.connecting): return .relay(.connecting)
        case .relay(.ready): return .relay(.ready)
        case .relay(.offline(let why)): return .relay(.offline(why))
        case .toolStarted(let activity): return .toolStarted(name: activity.name, summary: activity.summary, session: activity.session)
        case .toolFinished(let activity, let outcome, let facts):
            let delivery: String
            switch outcome { case .done(let text): delivery = text; case .failed(let text): delivery = "failed: \(text)" }
            return .toolFinished(summary: activity.summary, delivery: delivery, app: facts.app, thumbnail: facts.thumbnail, error: facts.error, session: activity.session)
        case .approvalRequested(let approval):
            return .approvalRequested(PendingApproval(id: approval.id, app: approval.app, summary: approval.summary, reason: approval.reason, expires: approval.expires, stopsWhenOff: approval.stopsWhenOff,
                                                      session: approval.session, intent: approval.intent, sourceSession: approval.sourceSession))
        case .approvalEnded(let id, let approved): return .approvalEnded(id: id, approved: approved)
        case .handoffRequested(let id, let kind, let text, let app): return .handoffRequested(id: id, kind: kind, text: text, app: app)
        case .handoffEnded(let id, let how): return .handoffEnded(id: id, how: how)
        case .sessionNote(let session, let text): return .sessionNote(session: session, text: text)
        }
    }
}

/// The relay key PokiCore signs with: the app's Ed25519 key from the keychain.
struct DeviceKey: RelayKey {
    let key: Curve25519.Signing.PrivateKey
    var publicKey: Data { key.publicKey.rawRepresentation }
    func sign(_ message: Data) throws -> Data { try key.signature(for: message) }
}

/// PokiCore's host. PokiCore holds it weakly, so AppModel keeps it. Thread-safe: PokiCore calls it from
/// its own tasks.
final class AppCoreHost: CoreHost, @unchecked Sendable {
    private let lock = NSLock()
    private var key: Curve25519.Signing.PrivateKey?
    private var hashes: [String] = []
    private var runner: RunnerState = .starting("not started")
    private var restart: (@Sendable () -> Void)?
    private var paused = false
    private var wake: (@Sendable () -> Void)?
    private var warm: (@Sendable () -> Void)?
    private var retry: (@Sendable () -> Void)?
    private var autoUnlock: (@Sendable (Double) async -> Bool)?

    func update(key: Curve25519.Signing.PrivateKey?, hashes: [String]) { lock.withLock { self.key = key; self.hashes = hashes } }
    func update(runner: RunnerState) { lock.withLock { self.runner = runner } }
    /// Status queries must not wake or retry automation.
    var currentRunner: RunnerState { lock.withLock { runner } }
    func onRestart(_ action: @escaping @Sendable () -> Void) { lock.withLock { restart = action } }
    func onWake(_ action: @escaping @Sendable () -> Void) { lock.withLock { wake = action } }
    func onWarmUp(_ action: @escaping @Sendable () -> Void) { lock.withLock { warm = action } }
    func onAutoUnlock(_ action: @escaping @Sendable (Double) async -> Bool) { lock.withLock { autoUnlock = action } }
    func unlockForLocalTask(timeout: Double) async -> Bool {
        let unlock = lock.withLock { autoUnlock }
        return await unlock?(timeout) ?? false
    }
    /// A tool call found automation failed or not open yet: the app may try again (the in-process session, ESP-152).
    func onRetry(_ action: @escaping @Sendable () -> Void) { lock.withLock { retry = action } }
    /// A connection prepares dependencies without requesting phone automation.
    func warmUp() {
        lock.withLock { warm }?()
    }
    /// The runner was stopped while idle (or by the owner): the next tool call starts it again.
    func setPaused(_ value: Bool) { lock.withLock { paused = value } }

    func signingKey() throws -> RelayKey {
        guard let key = lock.withLock({ self.key }) else { throw NSError(domain: "Poki", code: 1, userInfo: [NSLocalizedDescriptionKey: "no relay key in the keychain"]) }
        return DeviceKey(key: key)
    }
    func accessHashes() -> [String] { lock.withLock { hashes } }
    private var consent: (@Sendable (String, String, String) async -> Bool)?
    /// The owner's OK for a client outside the relay's known list (AppModel.askToConnect).
    func onConsent(_ action: @escaping @Sendable (String, String, String) async -> Bool) { lock.withLock { consent = action } }
    func approveConnection(client: String, callback: String, connector: String) async -> Bool {
        guard let ask = lock.withLock({ consent }) else { return false }
        return await ask(client, callback, connector)
    }
    /// PokiCore asks as each device tool begins. A paused runner is started here, so the call answers
    /// "starting" and the next one finds it running. A failed session is opened again for this call,
    /// which waits for it: the call that heard the failure has already ended without asking.
    func runnerState() -> RunnerState {
        let (state, then) = lock.withLock { () -> (RunnerState, (@Sendable () -> Void)?) in
            guard paused else {
                // Failed, or still starting: the app is asked to (re)open its session. Opening is
                // idempotent and the app ignores the ask while an open is under way, so a call that
                // waits on "starting" can never wait on an open nobody started. After the ask the app
                // sets the state again, so a failure it does not retry (a missed passcode) still
                // reaches the call.
                if case .failed = runner, retry != nil {
                    runner = .starting("opening a new automation session after the last one failed; it takes a few seconds")
                    return (runner, retry)
                }
                if case .starting = runner { return (runner, retry) }
                return (runner, nil)
            }
            paused = false
            runner = .starting("starting again after being idle; it takes a few seconds")
            return (runner, self.wake)
        }
        then?()
        return state
    }
    func restartRunner() {
        let (wasPaused, wake, restart) = lock.withLock { () -> (Bool, (@Sendable () -> Void)?, (@Sendable () -> Void)?) in
            let was = paused; paused = false
            return (was, self.wake, self.restart)
        }
        if wasPaused { wake?() } else { restart?() }
    }

    func jpeg(fromPNG png: Data, width: Int, quality: Double) throws -> Data {
        try encode(png, width: width, quality: quality, badges: nil, screen: nil)
    }

    func jpeg(fromPNG png: Data, width: Int, quality: Double, badges: [PokiCore.SomBadge], screen: PokiCore.ScreenSize) throws -> Data {
        try encode(png, width: width, quality: quality, badges: badges, screen: screen)
    }

    private func encode(_ png: Data, width: Int, quality: Double, badges: [PokiCore.SomBadge]?, screen: PokiCore.ScreenSize?) throws -> Data {
        guard let source = CGImageSourceCreateWithData(png as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: Self.maxSide(source, width: width)] as CFDictionary) else {
            throw NSError(domain: "Poki", code: 2, userInfo: [NSLocalizedDescriptionKey: "the screenshot is not an image"])
        }
        // The badges of the same read: the listing's numbers drawn at the elements' frames, on the
        // picture only (never the screen). The badge number is what the model types, so it taps the
        // box it sees marked. A number for an element whose frame is off the picture is left out.
        let marked: CGImage
        if let badges, !badges.isEmpty, let screen, screen.width > 0, screen.height > 0,
           let drawn = Self.drawBadges(on: image, badges: badges, screen: screen) {
            marked = drawn
        } else {
            marked = image
        }
        let out = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { throw NSError(domain: "Poki", code: 3) }
        CGImageDestinationAddImage(destination, marked, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw NSError(domain: "Poki", code: 4) }
        return out as Data
    }

    /// One numbered badge per element, drawn on a copy of the screenshot with UIKit's renderer (so
    /// the picture stays upright). The badge sits at the element's top-left corner, its number
    /// readable at the small size the screenshot reaches the model at; a thin outline keeps the
    /// element's own extent visible for a target the badge would cover.
    private static func drawBadges(on image: CGImage, badges: [PokiCore.SomBadge], screen: PokiCore.ScreenSize) -> CGImage? {
        let w = Double(image.width), h = Double(image.height)
        guard w > 0, h > 0, w >= 200 else { return nil }
        let sx = w / screen.width, sy = h / screen.height
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: w, height: h), format: .default())
        let drawn = renderer.image { _ in
            image.draw(in: CGRect(x: 0, y: 0, width: w, height: h))
            let size = max(12.0, min(18.0, w / 32.0))
            let font = UIFont.boldSystemFont(ofSize: size * 0.66)
            for badge in badges {
                let px = badge.frame.x * sx, py = badge.frame.y * sy
                let rect = CGRect(x: px, y: py, width: badge.frame.width * sx, height: badge.frame.height * sy)
                // The element's extent, lightly.
                UIColor.black.withAlphaComponent(0.30).setStroke()
                let outline = UIBezierPath(rect: rect.insetBy(dx: 0.5, dy: 0.5))
                outline.lineWidth = 0.8
                outline.stroke()
                // The number badge, clamped so it stays on the picture.
                var bx = px - size * 0.5, by = py - size * 0.5
                bx = min(max(bx, 2), w - size - 2)
                by = min(max(by, 2), h - size - 2)
                let badgeRect = CGRect(x: bx, y: by, width: size, height: size)
                let color: UIColor = {
                    switch badge.kind {
                    case .field: return UIColor(red: 0.42, green: 0.72, blue: 1.0, alpha: 0.95)
                    case .control: return UIColor(red: 0.45, green: 0.85, blue: 0.55, alpha: 0.95)
                    case .target: return UIColor(white: 1.0, alpha: 0.95)
                    }
                }()
                color.setFill()
                UIColor.black.withAlphaComponent(0.85).setStroke()
                let badgePath = UIBezierPath(roundedRect: badgeRect, cornerRadius: size * 0.22)
                badgePath.fill()
                badgePath.lineWidth = 1.0
                badgePath.stroke()
                let text = "\(badge.number)" as NSString
                let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor.black]
                let tsize = text.size(withAttributes: attrs)
                text.draw(in: CGRect(x: badgeRect.midX - tsize.width / 2,
                                     y: badgeRect.midY - tsize.height / 2,
                                     width: tsize.width, height: tsize.height),
                          withAttributes: attrs)
            }
        }
        return drawn.cgImage
    }

    /// The thumbnail size limit is the longer side; a portrait screenshot `width` wide has a longer
    /// height, so the limit is the height that width gives.
    private static func maxSide(_ source: CGImageSource, width: Int) -> Int {
        guard let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Double, let h = props[kCGImagePropertyPixelHeight] as? Double, w > 0 else { return width }
        return Int((Double(width) * max(w, h) / w).rounded())
    }
}

extension RunnerStatus {
    /// The launcher's state as PokiCore's RunnerState.
    var coreState: RunnerState {
        switch state {
        case "running": return .running
        case "failed": return .failed(detail ?? "the runner stopped", fix: fix)
        default: return .starting(title)
        }
    }
}
