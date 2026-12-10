import AppKit
import Carbon

/// 全局热键注册失败的原因。
///
/// 之前 `RegisterEventHotKey` 的返回值被直接丢掉：注册失败时界面照样显示「已设置」，
/// 快捷键在系统里却根本不存在——用户只能理解为「有时候不生效」。这里把状态码分类，
/// 好让设置界面能说清楚问题，也让 App 具备「对方退出后补注册」的能力。
enum HotkeyRegistrationFailure: Equatable {
    /// eventHotKeyExistsErr(-9878)：同一组合已被别的应用（或本 App 的另一个实例）占用
    case alreadyTaken
    /// eventHotKeyNotPermittedErr(-9879)
    case notPermitted
    /// eventHotKeyInvalidErr(-9880)：组合非法
    case invalid
    /// 其它状态码
    case other(OSStatus)

    /// Carbon 状态码 → 失败原因；`noErr`（注册成功）返回 nil
    static func failure(for status: OSStatus) -> HotkeyRegistrationFailure? {
        switch status {
        case noErr: return nil
        case -9878: return .alreadyTaken
        case -9879: return .notPermitted
        case -9880: return .invalid
        default: return .other(status)
        }
    }
}

/// 四个全局热键各自的身份：注册失败要能说清是哪一个
enum HotkeyTarget: String, CaseIterable {
    case panel
    case manager
    case relay
    case screenshot
}

/// 快捷键组合本身的性质（设置界面据此提示用户）
enum HotkeyCombo {
    /// 字母键的物理键码（ANSI 布局：0…16 与 32…47 中的字母位）
    private static let letterKeyCodes: Set<Int> = [
        0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16,
        32, 33, 34, 35, 37, 38, 40, 45, 46, 47,
    ]

    /// 是不是字母键
    static func isLetterKey(_ keyCode: Int) -> Bool {
        letterKeyCodes.contains(keyCode)
    }

    /// 「裸字母 + 修饰键」：带 ⇧/⌥/⌃ 但没有 ⌘。
    ///
    /// 这类组合有两个代价：① 它会占用该字母的输入（在任何 App 里都打不出大写 Z），
    /// ② 系统对这类热键的派发也不如带 ⌘ 的组合稳（窗口服务器要先匹配热键、
    /// 再决定吞不吞这个字符）。设置界面要明确提示，别让用户以为是自己按错了。
    static func isBareLetterCombo(keyCode: Int, modifiers: Int) -> Bool {
        guard isLetterKey(keyCode) else { return false }
        guard modifiers & cmdKey == 0 else { return false }
        return modifiers & (shiftKey | optionKey | controlKey) != 0
    }

    /// 事件是否匹配这个组合（Carbon 风格：键码相同 + 修饰键掩码完全相等）。
    ///
    /// 兜底监听用：Carbon 热键注册失败时，靠它自己认键。
    static func matches(event: NSEvent, keyCode: Int, modifiers: Int) -> Bool {
        guard keyCode >= 0, Int(event.keyCode) == keyCode else { return false }
        var pressed = 0
        if event.modifierFlags.contains(.command) { pressed |= cmdKey }
        if event.modifierFlags.contains(.shift) { pressed |= shiftKey }
        if event.modifierFlags.contains(.option) { pressed |= optionKey }
        if event.modifierFlags.contains(.control) { pressed |= controlKey }
        return pressed == modifiers
    }
}

/// 面板热键的「开关」去抖。
///
/// 热键有两套到达路径（Carbon 热键事件 + 兜底的 NSEvent 监听），同一次物理按键
/// 可能两条都报；而且 Carbon 那条还要 `Task { @MainActor }` 跳一下才执行，
/// 连按两下会变成「开 → 关」，用户看到的就是「按了没反应」。
/// 这里按时间窗去重：窗口内只认第一次。
struct HotkeyToggleDebouncer {
    /// 两次触发之间最小间隔（秒）
    var interval: TimeInterval = 0.25
    private var lastFire: Date?

    /// 该不该执行这次触发
    mutating func shouldFire(at now: Date = Date()) -> Bool {
        if let lastFire, now.timeIntervalSince(lastFire) < interval { return false }
        self.lastFire = now
        return true
    }
}
