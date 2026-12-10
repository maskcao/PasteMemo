import AppKit
import Testing
@testable import PasteMemo

/// 标注编辑器的 ⌘Z / ⌘⇧Z：两个组合必须分开。
///
/// SwiftUI 的 `.keyboardShortcut` 在同一视图里两个按钮共用基础键 "z" 时只注册一条
/// 等价键、还忽略 ⇧，实测两个组合会打到同一个按钮（重做按不出来），
/// 所以编辑器窗口改成自己接管按键，这里守住按键→动作的映射。
@Suite("Screenshot editor shortcuts")
struct ScreenshotEditorShortcutTests {

    private func keyEvent(
        characters: String,
        ignoring: String,
        keyCode: UInt16,
        flags: NSEvent.ModifierFlags
    ) -> NSEvent {
        NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: flags,
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: characters,
            charactersIgnoringModifiers: ignoring,
            isARepeat: false,
            keyCode: keyCode
        )!
    }

    @Test("⌘Z 是撤销，⌘⇧Z 是重做")
    func distinguishesUndoAndRedo() {
        let undo = keyEvent(characters: "z", ignoring: "z", keyCode: 6, flags: [.command])
        let redo = keyEvent(characters: "Z", ignoring: "z", keyCode: 6, flags: [.command, .shift])
        #expect(ScreenshotEditorShortcut.action(for: undo) == .undo)
        #expect(ScreenshotEditorShortcut.action(for: redo) == .redo)
    }

    @Test("不带 ⌘ 的按键不接管")
    func ignoresPlainKeys() {
        let plain = keyEvent(characters: "z", ignoring: "z", keyCode: 6, flags: [])
        let shiftOnly = keyEvent(characters: "Z", ignoring: "z", keyCode: 6, flags: [.shift])
        #expect(ScreenshotEditorShortcut.action(for: plain) == nil)
        #expect(ScreenshotEditorShortcut.action(for: shiftOnly) == nil)
    }

    @Test("⌘ 再带 ⌃ / ⌥ 也不接管")
    func ignoresOtherModifiers() {
        let control = keyEvent(characters: "z", ignoring: "z", keyCode: 6, flags: [.command, .control])
        let option = keyEvent(characters: "z", ignoring: "z", keyCode: 6, flags: [.command, .option])
        #expect(ScreenshotEditorShortcut.action(for: control) == nil)
        #expect(ScreenshotEditorShortcut.action(for: option) == nil)
    }

    @Test("别的字母不接管")
    func ignoresOtherKeys() {
        let save = keyEvent(characters: "s", ignoring: "s", keyCode: 1, flags: [.command])
        #expect(ScreenshotEditorShortcut.action(for: save) == nil)
    }
}
