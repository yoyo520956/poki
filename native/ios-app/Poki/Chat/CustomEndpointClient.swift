import Foundation
import PiSwiftAI

/// pi's HTTP client for a custom OpenAI-compatible address, with two additions.
///
/// It repairs a stream some gateways (a vLLM backend behind one, issue #344) send when asked for
/// `text/event-stream`: each event comes as `data:data: {…}`, which pi's parser reads as `data: {…}`,
/// not JSON, so every chunk was dropped and the answer ended with "Stream ended without finish_reason".
/// A repeated `data:` prefix is folded into one; every other line passes through unchanged.
///
/// It moves a request to a provider's next address when one can't be reached: no connection, or a
/// gateway error (502, 503, 504) before any of the answer. The addresses are tried in the provider's
/// order, each once per request; the model's words are never sent twice, since a request that got an
/// answer is not repeated.
///
/// It also keeps what the address answered to the last request, for Poki's log when the request
/// fails: the address without its query, the HTTP status and content type, and for an error the
/// start of the server's words, with the key replaced. A stream's contents (the model's words) are
/// never kept, only how many events it had and whether it ended.
final class CustomEndpointClient: ProviderHTTPClient, @unchecked Sendable {
    enum TransportIssue: Equatable, Sendable {
        case insecureHTTP, tls, reachability

        init?(_ code: URLError.Code) {
            switch code {
            case .appTransportSecurityRequiresSecureConnection:
                self = .insecureHTTP
            case .secureConnectionFailed, .serverCertificateHasBadDate, .serverCertificateUntrusted,
                 .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid, .clientCertificateRejected,
                 .clientCertificateRequired:
                self = .tls
            case .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed, .notConnectedToInternet,
                 .networkConnectionLost, .cannotLoadFromNetwork:
                self = .reachability
            default:
                return nil
            }
        }

        var words: String {
            switch self {
            case .insecureHTTP:
                AppLocalization.text("iOS blocked plain HTTP to this address. Use the server’s HTTPS address.")
            case .tls:
                AppLocalization.text("Poki couldn’t establish a secure connection. Use the hostname on the server’s certificate and check that iOS trusts it.")
            case .reachability:
                AppLocalization.text("Check the server address and port. If you use Tailscale, make sure it’s connected on this iPhone.")
            }
        }
    }

    struct Seen: Equatable, Sendable {
        var url: String
        var status: Int?
        var contentType: String?
        var failure: String?
        var transportIssue: TransportIssue?
        var errorBody = ""
        var events = 0
        var repaired = 0
        var sawDone = false
        /// Addresses tried before this one for the same request, as the log shows them.
        var movedFrom: [String] = []
        /// The keys tried, in order, as the settings name them ("Key 1", "Key 2", …).
        var keyLabels: [String] = []
        /// Keys the service turned down during this request.
        var rested = 0
        /// Seconds spent waiting for a key to come back or for the minute's room.
        var waited = 0.0
        /// True when the service turned down every key and none came back in time: the cue for the
        /// fallback model, when the provider has one.
        var rateLimited = false

        /// One line for Poki's log, without the key.
        func summary(key: String?) -> String { summary(keys: key.map { [$0] } ?? []) }

        /// One line for Poki's log, without any of the provider's keys.
        func summary(keys: [String] = []) -> String {
            var parts = ["custom address \(url)"]
            if !keyLabels.isEmpty { parts.append("keys " + keyLabels.joined(separator: ", ")) }
            if !movedFrom.isEmpty { parts.append("after \(movedFrom.joined(separator: ", ")) could not be reached") }
            if rested > 0 { parts.append("\(rested) key(s) turned down by the service") }
            if waited > 0.5 { parts.append("waited \(String(format: "%.1f", waited))s for a key") }
            if let failure { parts.append("no answer (\(failure))") }
            if let status {
                parts.append("HTTP \(status)" + (contentType.map { " (\($0))" } ?? ""))
                if (200..<300).contains(status) {
                    parts.append("\(events) stream events, \(repaired) with a doubled data: prefix repaired, " + (sawDone ? "[DONE] seen" : "no [DONE]"))
                } else if !errorBody.isEmpty {
                    parts.append(CustomEndpointClient.redacted(errorBody, keys: keys))
                }
            }
            return parts.joined(separator: ", ")
        }
    }

    private let inner: any ProviderHTTPClient
    private let lock = NSLock()
    private var last: Seen?
    /// The address requests are made for, and the ones to move them to, in order.
    private let primary: String?
    let backups: [String]
    /// The conversation that owns requests made by this HTTP client. Never take this from global chat state.
    private let conversationSessionID: String?
    /// The provider behind these requests: its keys and how they take turns. Nil for a request that
    /// is not one of the owner's saved providers (a connection test's probe).
    private let pool: CustomProvider?
    /// Where the keys' turns, rests and learned limits live; one for the whole app.
    private let director: KeyPoolDirector

    init(inner: any ProviderHTTPClient = DefaultProviderHTTPClient(), primary: String? = nil,
         backups: [String] = [], conversationSessionID: String? = nil,
         pool: CustomProvider? = nil, director: KeyPoolDirector = .shared) {
        self.inner = inner
        self.primary = primary.map(ModelCatalog.normalizedAddress)
        self.backups = backups.map(ModelCatalog.normalizedAddress).filter { !$0.isEmpty }
        self.conversationSessionID = conversationSessionID
        self.pool = pool
        self.director = director
    }

    /// The client for one custom provider's model and one saved conversation.
    convenience init(for model: Model, sessionID: String? = nil) {
        self.init(primary: model.baseUrl, backups: Self.backupAddresses(for: model),
                  conversationSessionID: sessionID,
                  pool: CustomProviders.provider(piProvider: model.provider))
    }

    /// A backup URL is a *new* recipient. Do not forward the primary's OpenCode session
    /// headers into an unrelated gateway. Even for an OpenCode-hosted backup, use the
    /// request owner's ID, not a header captured from a different request or chat.
    static func routedFallback(_ request: URLRequest, to url: URL, conversationSessionID: String?) -> URLRequest {
        var moved = request
        moved.url = url
        for name in (moved.allHTTPHeaderFields ?? [:]).keys
            where name.caseInsensitiveCompare("x-opencode-session") == .orderedSame ||
                  name.caseInsensitiveCompare("x-opencode-client") == .orderedSame {
            moved.setValue(nil, forHTTPHeaderField: name)
        }
        let host = url.host?.lowercased() ?? ""
        let trustedOpenCode = url.scheme?.lowercased() == "https"
            && (host == "opencode.ai" || host.hasSuffix(".opencode.ai"))
        if trustedOpenCode, let sessionID = conversationSessionID, !sessionID.isEmpty {
            moved.setValue(sessionID, forHTTPHeaderField: "x-opencode-session")
            moved.setValue("Poki", forHTTPHeaderField: "x-opencode-client")
        }
        return moved
    }

    static func backupAddresses(for model: Model) -> [String] {
        CustomProviders.provider(piProvider: model.provider)?.backups.map(\.normalized) ?? []
    }

    /// Resolve the original API against the backup's own base address, using pi's path rules.
    static func moved(_ url: URL?, from base: String, to other: String) -> URL? {
        guard let url else { return nil }
        let responses = url.path.hasSuffix("/responses")
        guard url == requestURL(base, responses: responses) else { return nil }
        return requestURL(other, responses: responses)
    }

    private static func requestURL(_ address: String, responses: Bool) -> URL? {
        let base = ModelCatalog.normalizedAddress(address)
        guard let url = URL(string: base), url.host != nil else { return nil }
        let route = responses ? "/responses" : "/chat/completions"
        if base.hasSuffix(route) { return url }
        let prefix = responses && url.path.isEmpty ? "/v1" : ""
        return URL(string: base + prefix + route)
    }

    /// A failure another address may not have: no connection, or a gateway with nothing behind it.
    static func movable(_ error: Error) -> Bool {
        guard let code = (error as? URLError)?.code else { return false }
        return [.cannotFindHost, .cannotConnectToHost, .dnsLookupFailed, .networkConnectionLost, .timedOut,
                .secureConnectionFailed, .notConnectedToInternet].contains(code)
    }

    /// One long answer should not be cut off by a sixty-second default: a phone in the background
    /// gets a short window, and a free address is often slow. The request's own timeout wins if it
    /// is already longer.
    private static func widenedTimeout(_ request: URLRequest) -> URLRequest {
        var updated = request
        if updated.timeoutInterval < 150 { updated.timeoutInterval = 150 }
        return updated
    }

    /// A free gateway can drop a stream without closing it: TCP stays open, nothing more arrives,
    /// and no error ever fires, so the screen just keeps waiting. The request timeout covers one
    /// quiet read of the headers; these watch the answer itself.
    /// - `streamQuietSeconds`: no new bytes for this long mid-answer = the gateway went quiet.
    /// - `streamTotalSeconds`: one answer never takes longer than this, however slow the trickle.
    /// Generous on purpose: a thinking model on a free tier is slow, but it still moves.
    private static let streamQuietSeconds: Double = 45
    private static let streamTotalSeconds: Double = 600

    /// A wall-clock guard around one network call. The client underneath is a framework's own
    /// session, whose resource timeout nobody here controls; this makes sure a hung one still
    /// answers - with a timeout error - instead of waiting forever.
    private static func withDeadline<T>(
        seconds: Double,
        operation: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        guard seconds > 0 else { return try await operation() }
        let nanos = UInt64((seconds * 1_000_000_000).rounded())
        return try await withThrowingTaskGroup(of: DeadlineBox<T>.self) { group -> T in
            group.addTask { await Self.boxed(operation) }
            group.addTask {
                try? await Task.sleep(nanoseconds: nanos)
                return DeadlineBox(result: .failure(URLError(.timedOut)))
            }
            let first = try await group.next() ?? DeadlineBox(result: .failure(URLError(.cannotConnectToHost)))
            group.cancelAll()
            return try first.result.get()
        }
    }

    private static func boxed<T>(_ operation: @escaping @Sendable () async throws -> T) async -> DeadlineBox<T> {
        do { return DeadlineBox(result: .success(try await operation())) }
        catch { return DeadlineBox(result: .failure(error)) }
    }

    /// Carries a call's result out of the task group; the framework's response type is not known
    /// to be `Sendable`, so the box opts out rather than the whole helper losing its type.
    private struct DeadlineBox<T>: @unchecked Sendable {
        let result: Result<T, Error>
    }

    /// What the next read of a stream gave: a chunk of bytes, the end, or nothing for too long.
    private enum BodyStep: Sendable {
        case chunk(Data)
        case end
        case quiet
    }

    /// What the address answered to the last request, or nil before the first.
    var seen: Seen? { lock.withLock { last } }

    /// Only official OpenAI HTTPS endpoints are confirmed to accept OpenAI's prompt-cache body
    /// field and session-routing headers.
    static func acceptsSessionCache(url: URL?) -> Bool {
        guard let url,
              url.scheme?.lowercased() == "https",
              url.host?.lowercased() == "api.openai.com",
              url.port == nil || url.port == 443 else {
            return false
        }
        return true
    }

    /// Strips OpenAI-only metadata for each non-official destination, including backups.
    /// Chat Completions gateways may reject `store` even when they accept the rest of the
    /// OpenAI format. Responses keeps its separate storage contract.
    static func scopedForDestination(_ request: URLRequest) -> URLRequest {
        guard !acceptsSessionCache(url: request.url) else { return request }
        var updated = request
        if let fields = updated.allHTTPHeaderFields {
            // PiSwift's Responses provider names the session `session-id` (v1.6.0), Chat Completions `session_id`.
            let dropped: Set<String> = ["session_id", "session-id", "x-client-request-id", "x-session-affinity"]
            for key in fields.keys where dropped.contains(key.lowercased()) {
                updated.setValue(nil, forHTTPHeaderField: key)
            }
        }
        if let body = updated.httpBody,
           var payload = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] {
            let removedCacheKey = payload.removeValue(forKey: "prompt_cache_key") != nil
            let removedStore = updated.url?.path.hasSuffix("/chat/completions") == true
                ? payload.removeValue(forKey: "store") != nil : false
            guard removedCacheKey || removedStore,
                  let encoded = try? JSONSerialization.data(withJSONObject: payload) else { return updated }
            updated.httpBody = encoded
            if let fields = updated.allHTTPHeaderFields {
                for key in fields.keys where key.lowercased() == "content-length" {
                    updated.setValue("\(encoded.count)", forHTTPHeaderField: key)
                }
            }
        }
        return updated
    }

    func send(_ request: URLRequest) async throws -> ProviderHTTPResponse {
        try await send(request, timeoutPolicy: .request)
    }

    /// One try of a request: the request as it goes to one address, and the key it carries (nil for
    /// the key pi already put in it).
    private struct Attempt {
        var request: URLRequest
        var pick: KeyPick?
    }

    /// Sends one of a provider's keys with this attempt: the header pi put in the request is
    /// replaced, so the same request body goes out on every key.
    private static func rewritten(_ request: URLRequest, key: String) -> URLRequest {
        var updated = request
        updated.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        return updated
    }

    func send(_ request: URLRequest, timeoutPolicy: ProviderHTTPTimeoutPolicy) async throws -> ProviderHTTPResponse {
        let request = Self.widenedTimeout(request)
        let pool = self.pool
        let picks = pool?.keyPicks ?? []
        let providerID = pool?.id
        let routing = pool?.routing ?? ProviderRouting()
        // More than one key: the keys take turns, an address the service turned down moves the
        // request to the next key, and the provider's whole minute is paced. One key keeps what it
        // did, with the same pacing and the same learned limit.
        let rotate = picks.count > 1 && providerID != nil
        let paced = providerID != nil && !picks.isEmpty
        let budget = routing.perKeyRPM * Double(max(picks.count, 1))
        var attempts: [Attempt] = []
        if rotate, let primary, let providerID {
            // Every address the request may go to, backup addresses after the first.
            var addresses = [Attempt(request: Self.scopedForDestination(request), pick: nil)]
            for backup in backups {
                guard let url = Self.moved(request.url, from: primary, to: backup) else { continue }
                let next = Self.routedFallback(request, to: url, conversationSessionID: conversationSessionID)
                addresses.append(Attempt(request: Self.scopedForDestination(next), pick: nil))
            }
            // The keys in the order the owner chose, resting ones last: round robin moves one along
            // per request, least used takes the quietest, least limited takes the widest awake.
            let ordered = director.order(provider: providerID, picks: picks, mode: routing.rotation, routing: routing)
            let ready = ordered.filter { director.restingSeconds(providerID, $0.slot, routing: routing) <= 0 }
            let resting = ordered.filter { director.restingSeconds(providerID, $0.slot, routing: routing) > 0 }
            for address in addresses {
                for pick in ready + resting {
                    attempts.append(Attempt(request: Self.rewritten(address.request, key: pick.key), pick: pick))
                }
            }
        } else {
            attempts.append(Attempt(request: Self.scopedForDestination(request), pick: nil))
            if let primary {
                for backup in backups {
                    guard let url = Self.moved(request.url, from: primary, to: backup) else { continue }
                    let next = Self.routedFallback(request, to: url, conversationSessionID: conversationSessionID)
                    attempts.append(Attempt(request: Self.scopedForDestination(next), pick: nil))
                }
            }
            // One key and no other address to move to: a timeout or a dropped connection gets the
            // very same request one more chance — a phone in the background, a weak signal and a
            // slow free address all recover on a second try, and the task does not die on one of them.
            attempts.append(Attempt(request: attempts[0].request, pick: nil))
        }
        let queueDeadline = Date().timeIntervalSince1970 + (paced ? routing.maxQueueSeconds : 0)
        var waitedBefore = 0.0
        let providerReady: () -> Bool = {
            guard let providerID else { return false }
            return picks.contains { self.director.restingSeconds(providerID, $0.slot, routing: routing) <= 0 }
        }
        if paced, let providerID, routing.queueWhenCooling {
            // Every key rests: wait for the first to come back instead of failing the request.
            let rests = picks.map { director.restingSeconds(providerID, $0.slot, routing: routing) }
            if let soonest = rests.min(), soonest > 0, rests.allSatisfy({ $0 > 0 }) {
                let pause = min(soonest, max(queueDeadline - Date().timeIntervalSince1970, 0))
                if pause > 0 {
                    waitedBefore += pause
                    try await Task.sleep(for: .seconds(pause))
                }
            }
        }
        var tried: [String] = []
        var keyLabels: [String] = []
        var response: ProviderHTTPResponse?
        var lastAnswer: ProviderHTTPResponse?
        var lastError: Error?
        var exhaustedByRateLimit = false
        var restedCount = 0
        var waited = waitedBefore
        for (index, attempt) in attempts.enumerated() {
            let isLast = index == attempts.count - 1
            // A key the service turned down a moment ago waits behind a key it did not.
            if let pick = attempt.pick, let providerID,
               director.restingSeconds(providerID, pick.slot, routing: routing) > 0, providerReady() { continue }
            if paced, let providerID, let wait = director.reserve(provider: providerID, perMinute: budget) {
                // Over this provider's minute: wait for room, and never past the wait the owner set.
                let pause = min(wait, max(queueDeadline - Date().timeIntervalSince1970, 0))
                if pause > 0 {
                    waited += pause
                    try await Task.sleep(for: .seconds(pause))
                }
            }
            if let pick = attempt.pick { keyLabels.append(pick.label) }
            if let providerID, let pick = attempt.pick {
                director.noteSent(provider: providerID, slot: pick.slot)
            }
            lock.withLock {
                last = Seen(url: Self.shown(attempt.request.url))
                last?.movedFrom = tried
                last?.keyLabels = keyLabels
                last?.waited = waited
            }
            do {
                let answer = try await Self.withDeadline(seconds: 180) {
                    try await self.inner.send(attempt.request, timeoutPolicy: timeoutPolicy)
                }
                if let providerID, let pick = attempt.pick {
                    director.noteAnswer(provider: providerID, slot: pick.slot, status: answer.statusCode, routing: routing)
                }
                if let pick = attempt.pick, [429, 401, 403].contains(answer.statusCode) {
                    // The service turned this key down: the same request goes to the next one, unless
                    // this was the last key, when its own answer goes back whole.
                    exhaustedByRateLimit = true
                    restedCount += 1
                    lastAnswer = answer
                    lock.withLock { last?.rested = restedCount }
                    if !isLast {
                        tried.append(Self.shown(attempt.request.url) + " (HTTP \(answer.statusCode) on \(pick.label))")
                        continue
                    }
                    response = answer
                    break
                }
                if !isLast, [502, 503, 504].contains(answer.statusCode) {
                    lastAnswer = answer
                    tried.append(Self.shown(attempt.request.url) + " (HTTP \(answer.statusCode))")
                    continue
                }
                response = answer
                break
            } catch {
                let failure = noteFailure(error)
                if isLast || !Self.movable(error) || Task.isCancelled { throw error }
                tried.append(Self.shown(attempt.request.url) + " (\(failure))")
            }
        }
        if let response {
            if exhaustedByRateLimit { lock.withLock { last?.rateLimited = true } }
            return wrapped(response, streams: (200..<300).contains(response.statusCode))
        }
        if let lastError { throw lastError }
        if let lastAnswer {
            // Every key was turned down, or every address failed: the service's own answer goes back
            // whole, so the chat shows what it said and a fallback model gets its cue.
            if exhaustedByRateLimit { lock.withLock { last?.rateLimited = true } }
            return wrapped(lastAnswer, streams: false)
        }
        throw URLError(.cannotConnectToHost)
    }

    /// Keeps the last request's log line and folds a doubled `data:` prefix in a stream, as before.
    private func wrapped(_ response: ProviderHTTPResponse, streams: Bool) -> ProviderHTTPResponse {
        let type = response.headers.first { $0.key.lowercased() == "content-type" }?.value
        lock.withLock {
            last?.status = response.statusCode
            last?.contentType = type
        }
        let body = response.body
        let repairedBody = AsyncThrowingStream<Data, Error> { continuation in
            let task = Task {
                var repair = SSERepair()
                do {
                    // The answer's bytes are watched as they come: a gateway that goes quiet
                    // mid-answer, or one that drips forever without ever finishing, ends here as a
                    // timeout the chat can show, instead of a spinner that never stops.
                    var iterator = body.makeAsyncIterator()
                    let quietNanos = UInt64((Self.streamQuietSeconds * 1_000_000_000).rounded())
                    let endBy = Date().timeIntervalSince1970 + Self.streamTotalSeconds
                    while true {
                        if Date().timeIntervalSince1970 > endBy { throw URLError(.timedOut) }
                        let step: BodyStep = try await withThrowingTaskGroup(of: BodyStep.self) { group -> BodyStep in
                            group.addTask {
                                if let chunk = try await iterator.next() { return .chunk(chunk) }
                                return .end
                            }
                            group.addTask {
                                try? await Task.sleep(nanoseconds: quietNanos)
                                return .quiet
                            }
                            let first = try await group.next() ?? .quiet
                            group.cancelAll()
                            return first
                        }
                        switch step {
                        case .chunk(let chunk):
                            guard streams else {
                                self.keepError(chunk)
                                continuation.yield(chunk)
                                continue
                            }
                            let fixed = repair.feed(chunk)
                            self.note(repair)
                            if !fixed.isEmpty { continuation.yield(fixed) }
                        case .end:
                            if streams {
                                let rest = repair.flush()
                                self.note(repair)
                                if !rest.isEmpty { continuation.yield(rest) }
                            }
                            continuation.finish()
                            return
                        case .quiet:
                            throw URLError(.timedOut)
                        }
                    }
                } catch {
                    _ = self.noteFailure(error)
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
        return ProviderHTTPResponse(statusCode: response.statusCode, headers: response.headers, body: repairedBody)
    }

    private func noteFailure(_ error: Error) -> String {
        let code = (error as? URLError)?.code
        let failure = code.map { "URLError \($0.rawValue)" } ?? String(describing: type(of: error))
        lock.withLock {
            last?.failure = failure
            last?.transportIssue = code.flatMap(TransportIssue.init)
        }
        return failure
    }

    private func note(_ repair: SSERepair) {
        lock.withLock {
            last?.events = repair.events
            last?.repaired = repair.repaired
            last?.sawDone = repair.sawDone
        }
    }

    private func keepError(_ chunk: Data) {
        lock.withLock {
            guard let current = last?.errorBody, current.utf8.count < 1024 else { return }
            last?.errorBody = current + String(decoding: chunk.prefix(1024 - current.utf8.count), as: UTF8.self)
        }
    }

    /// The address as the log shows it: scheme, host, port and path, without a query or a user.
    static func shown(_ url: URL?) -> String {
        guard let url, var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return "?" }
        parts.query = nil
        parts.fragment = nil
        parts.user = nil
        parts.password = nil
        return parts.string ?? "?"
    }

    /// At most 300 characters of the server's words on one line, with every key replaced.
    static func redacted(_ text: String, key: String?) -> String { redacted(text, keys: key.map { [$0] } ?? []) }

    /// At most 300 characters of the server's words on one line, with every one of the keys replaced.
    static func redacted(_ text: String, keys: [String]) -> String {
        var text = text
        for key in keys where key.count >= 6 { text = text.replacingOccurrences(of: key, with: "[redacted]") }
        text = text.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        return text.count > 300 ? String(text.prefix(299)) + "…" : text
    }
}

/// Folds a repeated `data:` prefix (`data:data: {…}`, `data: data: [DONE]`) into one, line by line,
/// across chunk boundaries. A line is passed on once its newline arrives; `flush()` gives the rest.
struct SSERepair {
    private var pending = Data()
    private(set) var events = 0
    private(set) var repaired = 0
    private(set) var sawDone = false

    mutating func feed(_ chunk: Data) -> Data {
        pending.append(chunk)
        guard let end = pending.lastIndex(of: 10) else { return Data() }
        let whole = Data(pending[pending.startIndex...end])
        pending = Data(pending[pending.index(after: end)...])
        return repair(whole)
    }

    mutating func flush() -> Data {
        defer { pending = Data() }
        return pending.isEmpty ? Data() : repair(pending)
    }

    private mutating func repair(_ data: Data) -> Data {
        let text = String(decoding: data, as: UTF8.self)
        // Split on the scalar, not the Character: Swift reads "\r\n" as one Character, so a Character
        // split would leave a CRLF stream as one line and fold only its first event.
        let lines = text.unicodeScalars.split(separator: "\n", omittingEmptySubsequences: false).map(Substring.init)
        var folded: [String] = []
        for line in lines { folded.append(fold(line)) }
        return Data(folded.joined(separator: "\n").utf8)
    }

    private mutating func fold(_ line: Substring) -> String {
        guard line.hasPrefix("data:") else { return String(line) }
        var rest = line.dropFirst(5)
        var doubled = false
        while rest.drop(while: { $0 == " " }).hasPrefix("data:") {
            rest = rest.drop(while: { $0 == " " }).dropFirst(5)
            doubled = true
        }
        let payload = rest.trimmingCharacters(in: .whitespacesAndNewlines)
        if !payload.isEmpty { events += 1 }
        if payload == "[DONE]" { sawDone = true }
        if doubled { repaired += 1 }
        return doubled ? "data:" + rest : String(line)
    }
}
