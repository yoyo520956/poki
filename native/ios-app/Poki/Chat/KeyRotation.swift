import Foundation

/// Which key a provider sends with when it has more than one.
///
/// The chat names a model by its provider, so what the model is never changes with the key that
/// happened to carry it: the owner picks one model, Poki picks the key.
enum KeyRotationMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case roundRobin
    case leastUsed
    case leastLimited

    var id: String { rawValue }

    var name: String {
        switch self {
        case .roundRobin: AppLocalization.text(LocalizedStringResource("Round robin"))
        case .leastUsed: AppLocalization.text(LocalizedStringResource("Least used"))
        case .leastLimited: AppLocalization.text(LocalizedStringResource("Least limited"))
        }
    }
}

/// One API key beside a provider's first.
///
/// The key itself stays in the keychain: only the slot's identity and order live in the app's
/// settings, so a backup restored onto another iPhone reads back empty and the owner fills it in.
struct KeySlot: Codable, Hashable, Identifiable, Sendable {
    var id = UUID()
    var label = ""
    var enabled = true
    var addedAt: Double = Date().timeIntervalSince1970

    /// The name the settings and the log show: the owner's, else "Key 2", "Key 3", …
    func displayName(_ position: Int) -> String {
        let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? AppLocalization.text(LocalizedStringResource("Key \(position + 1)")) : trimmed
    }
}

/// One key a provider can send with: its first (`nil` slot) or one of its slots. What the key is
/// stays in the keychain and never enters the app's settings; this says only which one went out.
struct KeyPick: Hashable, Sendable {
    var slot: UUID?
    var label: String
    var key: String

    var identity: String { slot?.uuidString ?? "primary" }
}

/// How a provider's keys take turns, and what happens when the service turns every key down.
struct ProviderRouting: Codable, Hashable, Sendable {
    var rotation: KeyRotationMode = .leastLimited
    /// Seconds a key waits after the service answered 429, 401 or 403 to it.
    var cooldown: Double = 60
    /// Requests a key may send a minute. With autoLimit, Poki learns the real number from the answers.
    var perKeyRPM: Double = 12
    /// Learn each key's ceiling: down on a turned-down answer, one up every ten quiet ones.
    var autoLimit = true
    /// Wait for a key to come back when every key is resting, instead of failing the request at once.
    var queueWhenCooling = true
    /// Seconds to wait at most before giving up; the fallback model, when there is one, takes over.
    /// Short by default: a turn that cannot go out should not leave the person watching a spinner
    /// while Poki drives their phone.
    var maxQueueSeconds: Double = 25
    /// The chat's model id (`custom:<provider id>:<model id>`) used when every key is resting.
    var fallbackModelID = ""

    /// What a key survives a minute once Poki has learned plenty: the ceiling autoLimit climbs to.
    static let hardLimitRPM: Double = 60
}

/// What Poki knows about one key right now: for the settings and the log.
struct KeyHealth: Hashable, Sendable {
    /// nil for the provider's first key.
    var slot: UUID?
    var label: String
    /// Requests sent in the last minute.
    var sentInWindow: Int
    /// The limit Poki believes this key survives a minute.
    var learnedRPM: Double
    /// Seconds left before the key is used again; 0 when it is ready.
    var restingFor: Double
    /// The service's last status for this key.
    var lastStatus: Int?

    var ready: Bool { restingFor <= 0 }
}

/// One place for the whole app: which key goes out next, how many requests each key has sent in the
/// last minute, which keys the service is resting, and what limit each key has learned.
///
/// Two chats, a connection test and a background refresh all wait for each other through it, so the
/// app's own bursts never push one key over its ceiling. It remembers the learned limits, so a start
/// does not begin by guessing again.
final class KeyPoolDirector: @unchecked Sendable {
    static let shared = KeyPoolDirector()

    private struct Entry {
        /// Send times of the last minute, oldest first.
        var sent: [Double] = []
        var restingUntil: Double = 0
        var learnedRPM: Double
        var lastStatus: Int?
        var quietRun = 0

        init(learnedRPM: Double) { self.learnedRPM = learnedRPM }
    }

    private let lock = NSLock()
    /// Keyed by `provider:slot`, plus one `provider:` entry for the provider's shared minute.
    private var entries: [String: Entry] = [:]
    private var turn: [UUID: Int] = [:]
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    // MARK: Identity

    /// The entry of a provider's first key (`nil` slot) or one of its slots.
    static func entryKey(_ provider: UUID, _ slot: UUID?) -> String {
        "\(provider.uuidString):\(slot?.uuidString ?? "primary")"
    }

    /// The entry of a provider's shared minute.
    private static func minuteKey(_ provider: UUID) -> String { "\(provider.uuidString):minute" }

    private static func learnedKey(_ entry: String) -> String { "keyRotation.learned.\(entry)" }

    private func entry(_ key: String, default learnedRPM: Double) -> Entry {
        if let existing = entries[key] { return existing }
        let learned = defaults.double(forKey: Self.learnedKey(key))
        return Entry(learnedRPM: learned > 0 ? learned : learnedRPM)
    }

    private func store(_ key: String, _ entry: Entry) { entries[key] = entry }

    // MARK: Reading

    /// Seconds left before a key is used again; 0 when it is ready.
    func restingSeconds(_ provider: UUID, _ slot: UUID?, routing: ProviderRouting,
                        now: Double = Date().timeIntervalSince1970) -> Double {
        lock.withLock { max(0, entry(Self.entryKey(provider, slot), default: routing.perKeyRPM).restingUntil - now) }
    }

    /// What Poki knows about each key, in the order a request tries them.
    func health(provider id: UUID, picks: [KeyPick], routing: ProviderRouting,
                now: Double = Date().timeIntervalSince1970) -> [KeyHealth] {
        lock.withLock {
            picks.map { pick in
                let entry = self.entry(Self.entryKey(id, pick.slot), default: routing.perKeyRPM)
                return KeyHealth(slot: pick.slot, label: pick.label,
                                 sentInWindow: entry.sent.filter { now - $0 < 60 }.count,
                                 learnedRPM: entry.learnedRPM,
                                 restingFor: max(0, entry.restingUntil - now),
                                 lastStatus: entry.lastStatus)
            }
        }
    }

    /// The keys in the order this request should try them: resting keys last, then by the mode.
    /// Round robin moves one key along per request, so the keys take real turns.
    func order(provider id: UUID, picks: [KeyPick], mode: KeyRotationMode, routing: ProviderRouting,
               now: Double = Date().timeIntervalSince1970) -> [KeyPick] {
        lock.withLock {
            let ready = picks.filter { entry(Self.entryKey(id, $0.slot), default: routing.perKeyRPM).restingUntil <= now }
            let resting = picks.filter { entry(Self.entryKey(id, $0.slot), default: routing.perKeyRPM).restingUntil > now }
            switch mode {
            case .roundRobin:
                let all = ready + resting
                let count = max(all.count, 1)
                let start = turn[id, default: 0] % count
                turn[id] = (start + 1) % count
                return Array(all.dropFirst(start)) + Array(all.prefix(start))
            case .leastUsed:
                return (ready + resting).sorted { a, b in
                    let used = entry(Self.entryKey(id, a.slot), default: routing.perKeyRPM).sent.count
                    let other = entry(Self.entryKey(id, b.slot), default: routing.perKeyRPM).sent.count
                    if used != other { return used < other }
                    return a.label < b.label
                }
            case .leastLimited:
                return (ready + resting).sorted { a, b in
                    let first = self.entry(Self.entryKey(id, a.slot), default: routing.perKeyRPM)
                    let second = self.entry(Self.entryKey(id, b.slot), default: routing.perKeyRPM)
                    let firstRest = max(0, first.restingUntil - now)
                    let secondRest = max(0, second.restingUntil - now)
                    if firstRest != secondRest { return firstRest < secondRest }
                    if first.sent.count != second.sent.count { return first.sent.count < second.sent.count }
                    return a.label < b.label
                }
            }
        }
    }

    // MARK: Pacing

    /// A request that went out on a key, so the turn-taking knows which key has been busy.
    func noteSent(provider id: UUID, slot: UUID?, now: Double = Date().timeIntervalSince1970) {
        let key = Self.entryKey(id, slot)
        lock.withLock {
            var entry = self.entry(key, default: 12)
            entry.sent = entry.sent.filter { now - $0 < 60 } + [now]
            self.store(key, entry)
        }
    }

    /// Books a place in this provider's whole minute: nil when the request may go out now, or the
    /// seconds to wait for room. The keys share it, so several keys do not sum into one burst that
    /// pushes the service over the owner's ceiling.
    func reserve(provider id: UUID, perMinute: Double, now: Double = Date().timeIntervalSince1970) -> Double? {
        guard perMinute > 0 else { return nil }
        let key = Self.minuteKey(id)
        return lock.withLock {
            var entry = self.entry(key, default: perMinute)
            let kept = entry.sent.filter { now - $0 < 60 }
            guard Double(kept.count) < perMinute else {
                entry.sent = kept
                self.store(key, entry)
                return max(60 - (now - (kept.first ?? now)), 0)
            }
            entry.sent = kept + [now]
            self.store(key, entry)
            return nil
        }
    }

    // MARK: Answering

    /// What the service answered one key: a quiet request counts toward the limit Poki has learned, a
    /// turned-down one rests the key and lowers it.
    func noteAnswer(provider id: UUID, slot: UUID?, status: Int, routing: ProviderRouting,
                    now: Double = Date().timeIntervalSince1970) {
        let key = Self.entryKey(id, slot)
        lock.withLock {
            var entry = self.entry(key, default: routing.perKeyRPM)
            entry.lastStatus = status
            entry.sent = entry.sent.filter { now - $0 < 60 }
            if [429, 401, 403].contains(status) {
                entry.restingUntil = now + max(1, routing.cooldown)
                entry.quietRun = 0
                if routing.autoLimit {
                    entry.learnedRPM = max(1, (entry.learnedRPM * 0.7).rounded(.down))
                    persistLearned(key, entry.learnedRPM)
                }
            } else if (200..<300).contains(status) {
                entry.restingUntil = 0
                entry.quietRun += 1
                if routing.autoLimit, entry.quietRun >= 10, entry.learnedRPM < ProviderRouting.hardLimitRPM {
                    entry.quietRun = 0
                    entry.learnedRPM += 1
                    persistLearned(key, entry.learnedRPM)
                }
            }
            self.store(key, entry)
        }
    }

    private func persistLearned(_ key: String, _ rpm: Double) {
        defaults.set(rpm, forKey: Self.learnedKey(key))
    }

    // MARK: Testing

    /// Forgets everything about one provider: the pace, the rests and what was learned.
    func reset(provider id: UUID) {
        lock.withLock { entries = entries.filter { !$0.key.hasPrefix(id.uuidString + ":") } }
        lock.withLock { turn.removeValue(forKey: id) }
    }
}