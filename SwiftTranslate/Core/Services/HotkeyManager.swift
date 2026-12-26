import AppKit
import KeyboardShortcuts

extension KeyboardShortcuts.Name {
    static let openTranslator = Self("openTranslator", initial: .init(AppVariant.isPrototype ? .g : .t, modifiers: [.option, .shift]))
}

@MainActor
final class HotkeyManager {
    static let shared = HotkeyManager()
    private init() {}

    func setup(action: @escaping () -> Void) {
        KeyboardShortcuts.onKeyUp(for: .openTranslator) { action() }
    }
}
