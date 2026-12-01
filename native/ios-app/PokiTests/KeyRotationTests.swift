import XCTest
import PiSwiftAI
@testable import Poki

/// The keys of a custom provider taking turns: the order, the rests, what Poki learns about a key's
/// real ceiling, and a request moving from a key the service turned down to the next one.
@MainActor
final class KeyRotationTests: XCTestCase {
    private let defaultsKeys = ["custom.providers", "chat.provider", "chat.model.custom", "chat.customProvider",
                               "models.enabled.custom", "models.introduced.custom"]
    private var savedDefaults: [String: Any] = [:]

    override func setUp() {
        savedDefaults = [:]
        let keys = UserDefaults.standard.dictionaryRepresentation().keys
            .filter { defaultsKeys.contains($0) || $0.hasPrefix("models.listed.custom.")
                || $0.hasPrefix("models.listedAt.custom.") || $0.hasPrefix("keyRotation.") }
        for key in keys {
            savedDefaults[key] = UserDefaults.standard.object(forKey: key) ?? NSNull()
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    override func tearDown() {
        for (key, value) in savedDefaults {
            if value is NSNull { UserDefaults.standard.removeObject(forKey: key) }
            else { UserDefaults.standard.set(value, forKey: key) }
        }
    }

    // MARK: A provider with keys

    /// A saved provider with its first key and, beside it, `slots` more keys. Returns the saved
    /// provider and what Poki reads of its keys.
    private func provider(_ slots: Int, rotation: KeyRotationMode = .leastLimited,
                          fallback: String = "") throws -> (provider: CustomProvider, picks: [KeyPick]) {
        var saved = CustomProvider(name: "Agnes Free",
                                   endpoints: [CustomEndpoint(url: "https://gw.test/v1", api: .chatCompletions, found: .chatCompletions)],
                                   model: "agnes-3.0-flash", reasoning: false)
        try ModelKeys.saveCustom(saved, typedKey: "key-a", keepKey: false)
        var picks = [KeyPick(slot: nil, label: "Key 1", key: "key-a")]
        for index in 1...slots {
            var slot = KeySlot()
            try CustomProviders.saveKey("key-\(index + 1)", slot: slot.id, for: saved.id)
            saved.keySlots.append(slot)
            picks.append(KeyPick(slot: slot.id, label: slot.displayName(index + 1), key: "key-\(index + 1)"))
        }
        saved.routing.rotation = rotation
        saved.routing.fallbackModelID = fallback
        CustomProviders.upsert(saved)
        return (saved, picks)
    }

    private func cleanup(_ provider: CustomProvider) {
        for slot in provider.keySlots { CustomProviders.removeKey(slot: slot.id, for: provider.id) }
        CustomProviders.remove(provider.id)
    }

    /// A director that remembers nothing between tests.
    private func director() -> KeyPoolDirector {
        KeyPoolDirector(defaults: UserDefaults(suiteName: "rotation-\(UUID().uuidString)")!)
    }

    private func picks(_ count: Int) -> [KeyPick] {
        (0..<count).map { index in
            index == 0
                ? KeyPick(slot: nil, label: "Key 1", key: "key-a")
                : KeyPick(slot: UUID(), label: "Key \(index + 1)", key: "key-\(index + 1)")
        }
    }

    // MARK: Taking turns

    func testRoundRobinMovesOneKeyAlongPerRequest() {
        let director = self.director()
        let provider = UUID()
        let first = director.order(provider: provider, picks: picks(2), mode: .roundRobin, routing: ProviderRouting()).map(\.label)
        let second = director.order(provider: provider, picks: picks(2), mode: .roundRobin, routing: ProviderRouting()).map(\.label)
        let third = director.order(provider: provider, picks: picks(2), mode: .roundRobin, routing: ProviderRouting()).map(\.label)
        XCTAssertEqual(first, ["Key 1", "Key 2"])
        XCTAssertEqual(second, ["Key 2", "Key 1"])
        XCTAssertEqual(third, ["Key 1", "Key 2"])
    }

    func testLeastUsedTakesTheKeyThatHasBeenQuietest() {
        let director = self.director()
        let provider = UUID()
        director.noteSent(provider: provider, slot: nil)
        director.noteSent(provider: provider, slot: nil)
        director.noteSent(provider: provider, slot: UUID())
        let order = director.order(provider: provider, picks: picks(2), mode: .leastUsed, routing: ProviderRouting()).map(\.label)
        XCTAssertEqual(order.first, "Key 2")
    }

    // MARK: What the service answers

    func testATurnedDownKeyGoesLastAndComesBackAfterItsRest() {
        let director = self.director()
        let provider = UUID()
        let routing = ProviderRouting()
        director.noteAnswer(provider: provider, slot: nil, status: 429, routing: routing)
        XCTAssertGreaterThan(director.restingSeconds(provider, nil, routing: routing), 0)
        let order = director.order(provider: provider, picks: picks(2), mode: .leastLimited, routing: routing).map(\.label)
        XCTAssertEqual(order.first, "Key 2", "A key the service turned down waits behind the ready ones")
        director.noteAnswer(provider: provider, slot: nil, status: 200, routing: routing)
        XCTAssertEqual(director.restingSeconds(provider, nil, routing: routing), 0)
    }

    func testTheLearnedLimitDropsWhenAKeyIsTurnedDownAndRisesAfterQuietOnes() {
        let suite = UserDefaults(suiteName: "rotation-\(UUID().uuidString)")!
        let director = KeyPoolDirector(defaults: suite)
        let provider = UUID()
        let routing = ProviderRouting()
        director.noteAnswer(provider: provider, slot: nil, status: 429, routing: routing)
        XCTAssertEqual(director.health(provider: provider, picks: picks(1), routing: routing).first?.learnedRPM, 8)
        for _ in 0..<10 { director.noteAnswer(provider: provider, slot: nil, status: 200, routing: routing) }
        XCTAssertEqual(director.health(provider: provider, picks: picks(1), routing: routing).first?.learnedRPM, 9)
        // What was learned survives a start, so a new day does not begin by guessing.
        let again = KeyPoolDirector(defaults: suite)
        XCTAssertEqual(again.health(provider: provider, picks: picks(1), routing: routing).first?.learnedRPM, 9)
    }

    func testTheMinuteHasRoomForWhatTheOwnerSetAndThenWaits() {
        let director = self.director()
        let provider = UUID()
        XCTAssertNil(director.reserve(provider: provider, perMinute: 2))
        XCTAssertNil(director.reserve(provider: provider, perMinute: 2))
        let wait = director.reserve(provider: provider, perMinute: 2)
        XCTAssertNotNil(wait, "The third request of two a minute waits for room")
        XCTAssertGreaterThan(try XCTUnwrap(wait), 0)
        XCTAssertNil(director.reserve(provider: provider, perMinute: 2, now: Date().timeIntervalSince1970 + 61))
    }

    // MARK: Saved settings

    func testAProviderSavedBeforeKeysTookTurnsReadsAsItWas() throws {
        let legacy: [String: Any] = ["id": UUID().uuidString, "name": "Old Gateway",
                                    "endpoints": [["url": "https://old.test/v1", "api": "automatic"]],
                                    "model": "old-model", "liveVoice": false]
        let provider = try JSONDecoder().decode(CustomProvider.self, from: JSONSerialization.data(withJSONObject: legacy))
        XCTAssertEqual(provider.name, "Old Gateway")
        XCTAssertEqual(provider.model, "old-model")
        XCTAssertEqual(provider.endpoints.first?.url, "https://old.test/v1")
        XCTAssertEqual(provider.keySlots, [])
        XCTAssertEqual(provider.routing, ProviderRouting())
        XCTAssertEqual(provider.routing.rotation, .leastLimited)
        XCTAssertEqual(provider.routing.perKeyRPM, 12)
        XCTAssertEqual(provider.routing.cooldown, 60)
        XCTAssertEqual(provider.routing.maxQueueSeconds, 25)
        XCTAssertEqual(provider.routing.fallbackModelID, "")
        XCTAssertTrue(provider.routing.queueWhenCooling)
    }

    func testSlotsAndRoutingSurviveBeingSavedAndReadBack() throws {
        var saved = CustomProvider(name: "Agnes", endpoints: [], model: "m")
        saved.keySlots = [KeySlot(label: "Agnes free 2"), KeySlot(label: "", enabled: false)]
        saved.routing.rotation = .roundRobin
        saved.routing.cooldown = 30
        saved.routing.perKeyRPM = 20
        saved.routing.queueWhenCooling = false
        saved.routing.fallbackModelID = "custom:00000000-0000-0000-0000-000000000000:m"
        let back = try JSONDecoder().decode([CustomProvider].self, from: try JSONEncoder().encode([saved]))
        XCTAssertEqual(back.count, 1)
        XCTAssertEqual(back.first?.keySlots, saved.keySlots)
        XCTAssertEqual(back.first?.routing, saved.routing)
    }

    // MARK: What goes out

    /// One answer in chat completions' stream, the way a service sends one.
    static func chatCompletion(_ words: String) -> String {
        let chunk: [String: Any] = ["id": "chatcmpl-test", "object": "chat.completion.chunk", "created": 0,
                                    "model": "agnes-3.0-flash",
                                    "choices": [["index": 0, "delta": ["role": "assistant", "content": words],
                                                 "finish_reason": "stop"]]]
        let json = String(decoding: try! JSONSerialization.data(withJSONObject: chunk), as: UTF8.self)
        return "data: \(json)\n\ndata: [DONE]\n\n"
    }

    func testAKeyTheServiceTurnsDownHandsTheRequestToTheNextKey() async throws {
        let (provider, _) = try self.provider(2, rotation: .roundRobin)
        defer { cleanup(provider) }
        let transport = TurnDownFirstClient()
        let model = try XCTUnwrap(ModelProvider.custom.piModel(CustomProviders.choiceID(provider.id, provider.model)))
        let endpoint = CustomEndpointClient(inner: transport, primary: model.baseUrl,
                                            backups: CustomEndpointClient.backupAddresses(for: model),
                                            pool: provider, director: director())
        var options = SimpleStreamOptions()
        options.apiKey = "key-a"
        options.httpClient = endpoint
        let reply = await PiSwiftAI.streamSimple(
            model: model, context: PiSwiftAI.Context(messages: [.user(UserMessage(content: .text("Ping")))]),
            options: options
        ).result()
        XCTAssertNotEqual(reply.stopReason, .error)
        XCTAssertEqual(transport.authorizationsSeen, ["Bearer key-a", "Bearer key-b"],
                       "The same request went out on the first key, then on the next one")
        XCTAssertEqual(endpoint.seen?.keyLabels, ["Key 1", "Key 2"])
        XCTAssertEqual(endpoint.seen?.rested, 1)
        XCTAssertEqual(endpoint.seen?.status, 200)
        XCTAssertNotEqual(endpoint.seen?.rateLimited, true)
    }

    func testWhenEveryKeyIsTurnedDownTheServiceOwnAnswerComesBack() async throws {
        let (provider, _) = try self.provider(1)
        defer { cleanup(provider) }
        let transport = AlwaysTurnedDownClient()
        let model = try XCTUnwrap(ModelProvider.custom.piModel(CustomProviders.choiceID(provider.id, provider.model)))
        let endpoint = CustomEndpointClient(inner: transport, primary: model.baseUrl, backups: [],
                                            pool: provider, director: director())
        var options = SimpleStreamOptions()
        options.apiKey = "key-a"
        options.httpClient = endpoint
        let reply = await PiSwiftAI.streamSimple(
            model: model, context: PiSwiftAI.Context(messages: [.user(UserMessage(content: .text("Ping")))]),
            options: options
        ).result()
        XCTAssertEqual(reply.stopReason, .error, "With every key turned down the service's own answer goes back")
        XCTAssertEqual(transport.authorizationsSeen, ["Bearer key-a", "Bearer key-2"])
        XCTAssertEqual(endpoint.seen?.rested, 2)
        XCTAssertEqual(endpoint.seen?.rateLimited, true)
        XCTAssertEqual(endpoint.seen?.status, 429)
    }

    func testOneKeyKeepsWhatItDid() async throws {
        let (provider, _) = try self.provider(0)
        defer { cleanup(provider) }
        let transport = TurnDownFirstClient()
        let model = try XCTUnwrap(ModelProvider.custom.piModel(CustomProviders.choiceID(provider.id, provider.model)))
        let endpoint = CustomEndpointClient(inner: transport, primary: model.baseUrl, backups: [],
                                            pool: provider, director: director())
        var options = SimpleStreamOptions()
        options.apiKey = "key-a"
        options.httpClient = endpoint
        let reply = await PiSwiftAI.streamSimple(
            model: model, context: PiSwiftAI.Context(messages: [.user(UserMessage(content: .text("Ping")))]),
            options: options
        ).result()
        XCTAssertEqual(reply.stopReason, .error)
        XCTAssertEqual(transport.authorizationsSeen, ["Bearer key-a"])
        XCTAssertEqual(endpoint.seen?.rested, 0)
        XCTAssertNotEqual(endpoint.seen?.rateLimited, true)
    }

    // MARK: The fallback model

    func testTheFallbackModelIsAnotherSavedServiceModel() throws {
        let (spare, _) = try self.provider(0)
        var saved = spare
        saved.id = UUID()
        saved.name = "Agnes Spare"
        try ModelKeys.saveCustom(saved, typedKey: "key-z", keepKey: false)
        saved.routing.fallbackModelID = CustomProviders.choiceID(spare.id, spare.model)
        CustomProviders.upsert(saved)
        defer { cleanup(saved); cleanup(spare) }
        let model = ModelProvider.custom.piModel(CustomProviders.choiceID(saved.id, saved.model))
        let fallback = PiLoop.customFallbackModel(for: model)
        XCTAssertEqual(fallback?.baseUrl, spare.primary?.normalized)
        XCTAssertEqual(fallback?.provider, spare.piProvider)
        XCTAssertEqual(fallback?.id, spare.model)
    }

    func testWithoutAnotherServiceThereIsNoFallbackModel() throws {
        let (provider, _) = try self.provider(0)
        defer { cleanup(provider) }
        let model = ModelProvider.custom.piModel(CustomProviders.choiceID(provider.id, provider.model))
        XCTAssertNil(PiLoop.customFallbackModel(for: model))
    }
}

/// Turns the service's first request down and answers the second, so the keys can be told apart.
private final class TurnDownFirstClient: ProviderHTTPClient, @unchecked Sendable {
    private let lock = NSLock()
    private var authorizations: [String] = []

    var authorizationsSeen: [String] { lock.withLock { authorizations } }

    func send(_ request: URLRequest) async throws -> ProviderHTTPResponse {
        try await send(request, timeoutPolicy: .request)
    }

    func send(_ request: URLRequest, timeoutPolicy: ProviderHTTPTimeoutPolicy) async throws -> ProviderHTTPResponse {
        let authorization = request.value(forHTTPHeaderField: "Authorization") ?? ""
        lock.lock()
        authorizations.append(authorization)
        let attempt = authorizations.count
        lock.unlock()
        if attempt == 1 {
            return ProviderHTTPResponse(statusCode: 429, headers: ["content-type": "application/json"],
                                        body: Data(#"{"error":{"message":"rate limited","type":"AgnesAI_error"}}"#.utf8))
        }
        return ProviderHTTPResponse(statusCode: 200, headers: ["content-type": "text/event-stream"],
                                    body: Data(KeyRotationTests.chatCompletion("Second key answered.").utf8))
    }
}

/// Turns every request down, the way a service with nothing left says so.
private final class AlwaysTurnedDownClient: ProviderHTTPClient, @unchecked Sendable {
    private let lock = NSLock()
    private var authorizations: [String] = []

    var authorizationsSeen: [String] { lock.withLock { authorizations } }

    func send(_ request: URLRequest) async throws -> ProviderHTTPResponse {
        try await send(request, timeoutPolicy: .request)
    }

    func send(_ request: URLRequest, timeoutPolicy: ProviderHTTPTimeoutPolicy) async throws -> ProviderHTTPResponse {
        lock.lock()
        authorizations.append(request.value(forHTTPHeaderField: "Authorization") ?? "")
        lock.unlock()
        return ProviderHTTPResponse(statusCode: 429, headers: ["content-type": "application/json"],
                                    body: Data(#"{"error":{"message":"rate limited","type":"AgnesAI_error"}}"#.utf8))
    }
}