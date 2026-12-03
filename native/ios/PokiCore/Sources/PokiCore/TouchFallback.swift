import Foundation

/// The one retry a tap gets when the picture says it landed somewhere else. A tap aimed at a
/// numbered element is judged from the screenshots around it (`TapVerifier`); when it was `shifted`,
/// the element is looked up again by what it is called and tapped where it is drawn now, instead of
/// at the point the earlier read measured. Nothing is retried when the picture cannot be judged, and
/// nothing is retried when a whole page came in (that tap worked).
///
/// Only for a tap that named an element: a tap at [x, y] is the model's own point, and what it needs
/// is the verdict, not a second tap.
struct TouchFallback {
    /// Two screenshots, one tree read and one tap: the rest of the call still has to read the
    /// screen, so this only runs when there is this much time left.
    static let budgetFloor = 3.0

    /// Judges a tap that was just sent at `point` aimed at `frame`, and retries it once when the
    /// picture shows it missed and the tap named an element. Returns the clause the action's answer
    /// carries, or "" when there is nothing to say.
    static func check(spec: JSON?, at point: (x: Double, y: Double), within frame: Rect?,
                      computer: Computer, until: Double) async -> String {
        guard let ref = spec?.int ?? spec?["ref"]?.int, let element = computer.refs[ref], !element.fromPicture else { return "" }
        guard let size = computer.size, let before = computer.lastPNG else { return "" }
        guard until - now() > Self.budgetFloor else { return "" }
        let budget = min(1.2, until - now() - 1.2)
        guard budget > 0.25, let after = try? await computer.runner.screenshot(timeout: budget) else { return "" }
        let verdict = TapVerifier.verify(before: before, after: after, at: point, frame: frame, screen: size)
        switch verdict.outcome {
        case .landed, .unverified: return ""
        case .missed, .shifted: break
        }
        // A page coming in is the tap working: a retry would only do it twice. The same for a change
        // nowhere near the element — that was something else, and this call's time is not spent on it.
        guard verdict.share < 0.5, let window = verdict.window, near(window, frame) else { return verdict.note }
        let retry = await retry(element, of: verdict, at: point, computer: computer, size: size, until: until)
        return "\(verdict.note); \(retry)"
    }

    /// One more tap, at the point the element is at now. The in-process path does the lookup and the
    /// tap in one request; WebDriverAgent has no such route, so the lookup is done here and its
    /// point tapped.
    private static func retry(_ element: Element, of verdict: TapVerifier.Result, at point: (x: Double, y: Double),
                              computer: Computer, size: ScreenSize, until: Double) async -> String {
        let label = element.label ?? "", identifier = element.identifier ?? ""
        let sent = min(3, max(0.5, until - now()))
        if !label.isEmpty || !identifier.isEmpty {
            do {
                _ = try await computer.runner.input("/poki/element-hit", ["label": .string(label), "identifier": .string(identifier)], timeout: sent)
                return "the element was found again on the screen now and tapped there (the first tap was \(Int(verdict.offset.rounded())) points off)"
            } catch let e as RunnerError where e.code == "unknown command" || e.code == "unknown method" {
                // No element route on this runner: the lookup happens here instead.
            } catch {
                return "the second tap was not sent (\(error))"
            }
        }
        let budget = min(1.2, max(0.2, until - now() - 0.8))
        let elements = (try? await computer.runner.tree(timeout: budget, format: computer.config.treeFormat))?.elements ?? []
        let found = ElementHit.hit(elements: elements, label: label, identifier: identifier, screen: size)
        let target = found?.point ?? verdict.preferred ?? point
        let aim = found.map { "the element was found again at [\(Int($0.point.x)), \(Int($0.point.y))] and tapped there" }
            ?? "the element could not be found again, so [\(Int(target.x)), \(Int(target.y))] was tapped"
        do {
            _ = try await computer.runner.input("/wda/tap", ["x": .number(target.x), "y": .number(target.y)], timeout: sent)
            return "\(aim) (the first tap was \(Int(verdict.offset.rounded())) points off)"
        } catch {
            return "the second tap was not sent (\(error))"
        }
    }

    /// Whether the change is plausibly this tap's own: inside the element, or within two element
    /// widths of it. A change far away happened for another reason.
    private static func near(_ window: Rect, _ frame: Rect?) -> Bool {
        guard let frame, !frame.isEmpty else { return true }
        let slack = max(60, frame.width, frame.height)
        let around = Rect(x: frame.x - slack, y: frame.y - slack, width: frame.width + slack * 2, height: frame.height + slack * 2)
        return window.intersects(around)
    }
}