import AppKit

/// 标注编辑器窗口里的撤销 / 重做快捷键。
///
/// 为什么不用 SwiftUI 的 `.keyboardShortcut`：实测（NSHostingView + 手动创建的 NSWindow）
/// 同一个视图里两个按钮共用同一个基础键（"z"）时，SwiftUI 只注册一条等价键，
/// 而且 ⇧ 修饰会被忽略——⌘Z 和 ⌘⇧Z 会打到同一个按钮，重做根本按不出来，
/// 有时连撤销都会被重做抢走。所以编辑器窗口自己按事件接管按键。
enum ScreenshotEditorShortcut: Equatable {
    case undo
    case redo

    /// ⌘Z → 撤销，⌘⇧Z → 重做；其余按键返回 nil。
    ///
    /// 按「字符」而不是键位判断，跟着键盘布局走（Dvorak / AZERTY 也能用）。
    static func action(for event: NSEvent) -> ScreenshotEditorShortcut? {
        guard event.type == .keyDown else { return nil }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        // 只认 ⌘ 组合：⌃ / ⌥ 一律不接管，免得抢别的快捷键
        guard flags.contains(.command),
              !flags.contains(.control),
              !flags.contains(.option) else { return nil }
        guard event.charactersIgnoringModifiers?.lowercased() == "z" else { return nil }
        return flags.contains(.shift) ? .redo : .undo
    }
}
