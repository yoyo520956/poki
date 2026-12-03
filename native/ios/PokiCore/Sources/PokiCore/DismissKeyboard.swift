import Foundation

extension Computer {
    /// The keyboard down after a type, so the agent's next read sees the whole screen: the native
    /// dismiss first, then the keyboard's own key that closes it — and only that one.
    func dismissKeyboard(until: Double) async {
        do {
            _ = try await runner.call("POST", "/wda/hideKeyboard", JSON.null, timeout: 2, countsAsMiss: false)
            return
        } catch {
            // No native route (a remote runner, or the press did not go through): the keyboard's
            // return key, when it is the key that closes.
            guard let key = await keyboardReturnKey(timeout: min(1, max(0.3, until - now() - 0.2))) else { return }
            guard Self.dismissKeyLabels.contains(key.label?.lowercased().trimmingCharacters(in: .whitespaces) ?? "") else { return }
            _ = try? await tap(key.frame.centre, within: key.frame)
        }
    }

    /// The return-key labels that close the keyboard without acting on the field. A "go", a
    /// "search" or the bare return submits the field's text and must never be pressed here.
    private static let dismissKeyLabels: Set<String> = ["done", "完成", "完了", "완료", "close", "关闭", "닫기"]
}
