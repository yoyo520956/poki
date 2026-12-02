import SwiftUI

/// The keys a custom provider can send with besides its first, and how they take turns.
///
/// The first key is the one on the provider's own page. Each key beside it goes only to this
/// provider's addresses, stays in the iPhone's keychain, and is named in Poki's log without ever
/// being written there. A key that is not saved yet is left out of the turn-taking until it is.
struct KeyPoolSection: View {
    @Binding var draft: CustomProvider

    @State private var newKey = ""
    @State private var adding = false
    @State private var testing: UUID?
    @State private var results: [UUID: ConnectionCheck.Result] = [:]
    @State private var failed = false

    /// How long a turned-down key waits before Poki tries it again, in seconds.
    static let restChoices: [Double] = [15, 30, 60, 120, 300]

    var body: some View {
        Section {
            ForEach(draft.keySlots) { slot in slotRow(slot) }
                .onDelete { offsets in
                    let gone = offsets.map { draft.keySlots[$0] }
                    draft.keySlots.remove(atOffsets: offsets)
                    for slot in gone { CustomProviders.removeKey(slot: slot.id, for: draft.id) }
                }
            if adding {
                HStack {
                    SecureField(AppLocalization.text(LocalizedStringResource("Paste the next key")), text: $newKey)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button("Add") { add() }
                        .disabled(newKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            } else {
                Button(AppLocalization.text(LocalizedStringResource("Add Another API Key")), systemImage: "plus") { adding = true }
            }
        } header: {
            Group { Text(AppLocalization.text(LocalizedStringResource("Other API Keys"))) }.settingsHeader()
        } footer: {
            Group {
                if failed {
                    Text(AppLocalization.text(LocalizedStringResource("The keychain did not take the key. Try again."))).foregroundStyle(Color(.systemRed))
                } else if draft.keySlots.isEmpty {
                    Text(AppLocalization.text(LocalizedStringResource("With more than one key, Poki sends each request with the one that has room: a key the service turns down waits its turn, and the next key carries the same request.")))
                } else {
                    Text(AppLocalization.text(LocalizedStringResource("These keys are tried one by one. What the service turns down waits, and the next key takes the request.")))
                }
            }
            .settingsFooter()
        }
    }

    /// One key beside the first: its name, what Poki knows about it, and a test of its own.
    @ViewBuilder private func slotRow(_ slot: KeySlot) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(slot.displayName(position(of: slot)))
                Spacer()
                if testing == slot.id {
                    ProgressView()
                } else {
                    Button { test(slot) } label: { Image(systemName: "bolt") }
                        .buttonStyle(.borderless)
                        .disabled(!canTest(slot))
                }
            }
            Text(status(of: slot)).font(.caption).foregroundStyle(Color(.secondaryLabel))
            if let result = results[slot.id] {
                Text(verbatim: result.words).font(.caption)
                    .foregroundStyle(result.passed ? Color(.systemGreen) : Color(.systemOrange))
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func position(of slot: KeySlot) -> Int {
        draft.keySlots.firstIndex { $0.id == slot.id }.map { $0 + 1 } ?? 1
    }

    /// What Poki knows about the key right now: what it sent, what it has learned, whether it rests.
    private func status(of slot: KeySlot) -> String {
        let picks = CustomProviders.keyPicks(draft)
        guard let pick = picks.first(where: { $0.slot == slot.id }) else {
            return AppLocalization.text(LocalizedStringResource("No key saved yet"))
        }
        let health = KeyPoolDirector.shared.health(provider: draft.id, picks: picks, routing: draft.routing)
            .first { $0.slot == pick.slot }
        guard let health else { return AppLocalization.text(LocalizedStringResource("Ready")) }
        if health.restingFor > 0 {
            return AppLocalization.text(LocalizedStringResource("The service turned this key down. It rests \(Int(health.restingFor.rounded()))s more. Learned \(Int(health.learnedRPM.rounded())) a minute."))
        }
        return AppLocalization.text(LocalizedStringResource("Sent \(health.sentInWindow) this minute. Learned \(Int(health.learnedRPM.rounded())) a minute."))
    }

    /// A key can be tested on its own once the provider has an address and a model to ask with.
    private func canTest(_ slot: KeySlot) -> Bool {
        testing == nil && draft.primary != nil
            && !draft.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && CustomProviders.key(draft.id, slot: slot.id) != nil
    }

    private func test(_ slot: KeySlot) {
        let draft = self.draft
        guard let endpoint = draft.primary else { return }
        testing = slot.id
        Task {
            let run = await CustomProviders.testConnection(to: endpoint, key: CustomProviders.key(draft.id, slot: slot.id) ?? "", draft: draft)
            results[slot.id] = run.result
            testing = nil
        }
    }

    /// The key goes into the keychain at once, so a test of it works before the provider is saved.
    private func add() {
        var slot = KeySlot()
        let typed = newKey.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            try CustomProviders.saveKey(typed, slot: slot.id, for: draft.id)
            draft.keySlots.append(slot)
            newKey = ""
            adding = false
            failed = false
        } catch {
            failed = true
        }
    }
}

/// How a provider's keys take turns, and what happens when the service turns every one of them down.
struct RoutingSection: View {
    @Binding var draft: CustomProvider

    /// How long Poki waits at most for a key to come back.
    static let queueChoices: [Double] = [10, 15, 25, 40, 60]

    var body: some View {
        Section {
            Picker(AppLocalization.text(LocalizedStringResource("With more than one key")), selection: $draft.routing.rotation) {
                ForEach(KeyRotationMode.allCases) { mode in Text(verbatim: mode.name).tag(mode) }
            }
            Stepper("每分钟每 key 限：\(Int(draft.routing.perKeyRPM))",
                    value: $draft.routing.perKeyRPM, in: 1.0...60.0)
            Toggle(AppLocalization.text(LocalizedStringResource("Learn each key's limit")), isOn: $draft.routing.autoLimit)
            Picker(AppLocalization.text(LocalizedStringResource("A turned-down key rests")), selection: $draft.routing.cooldown) {
                ForEach(KeyPoolSection.restChoices, id: \.self) { seconds in
                    Text(verbatim: "\(Int(seconds)) s").tag(seconds)
                }
            }
            Toggle(AppLocalization.text(LocalizedStringResource("Wait for a key when they all rest")), isOn: $draft.routing.queueWhenCooling)
            if draft.routing.queueWhenCooling {
                Picker(AppLocalization.text(LocalizedStringResource("Wait at most")), selection: $draft.routing.maxQueueSeconds) {
                    ForEach(Self.queueChoices, id: \.self) { seconds in
                        Text(verbatim: "\(Int(seconds)) s").tag(seconds)
                    }
                }
            }
        } header: {
            Group { Text(AppLocalization.text(LocalizedStringResource("When This Service Is Busy"))) }.settingsHeader()
        } footer: {
            Group {
                if draft.routing.autoLimit {
                    Text(AppLocalization.text(LocalizedStringResource("Poki learns what each key really survives a minute: lower on a turned-down answer, one higher every ten quiet ones. The number above is where it starts.")))
                } else {
                    Text(AppLocalization.text(LocalizedStringResource("The number above is the ceiling Poki paces this service's keys to, together, in any minute.")))
                }
            }
            .settingsFooter()
        }
    }
}

/// The model that answers when every key of this service is resting, and the whole wait has passed.
struct FallbackModelSection: View {
    @Binding var draft: CustomProvider

    /// The chat's models this provider can hand a turn to: the other saved services' models.
    private var choices: [ChatModelChoice] {
        ModelCatalog.all(.custom).filter { CustomProviders.parse($0.id)?.provider != draft.id }
    }

    var body: some View {
        Section {
            if choices.isEmpty {
                Text(AppLocalization.text(LocalizedStringResource("Add another custom service with a key, and its models can stand in for this one.")))
                    .font(.callout)
                    .foregroundStyle(Color(.secondaryLabel))
            } else {
                Picker(AppLocalization.text(LocalizedStringResource("When every key is resting")), selection: $draft.routing.fallbackModelID) {
                    Text(AppLocalization.text(LocalizedStringResource("Keep trying the same service"))).tag("")
                    ForEach(choices) { choice in Text(verbatim: choice.name).tag(choice.id) }
                }
            }
        } header: {
            Group { Text(AppLocalization.text(LocalizedStringResource("If Every Key Is Resting"))) }.settingsHeader()
        } footer: {
            Group {
                if !draft.routing.fallbackModelID.isEmpty {
                    Text("A turn that no key of this service could carry goes to the model chosen here, once, and tells no one: the answer simply arrives. The next turn is back on this service's keys.")
                } else {
                    Text(AppLocalization.text(LocalizedStringResource("With no other service chosen, a turn that every key is resting waits as long as the owner set, then shows what the service said.")))
                }
            }
            .settingsFooter()
        }
    }
}