import AppKit
import Carbon
import Testing
@testable import PasteMemo

/// 全局热键的注册结果与组合判定。
///
/// 用户把剪贴板面板热键设成 ⇧Z 后反馈「有时候不生效」：以前 Carbon 的注册
/// 返回值被丢掉，注册失败在界面上完全看不出来。这里的行为必须钉死——
/// 失败要能被分类、能被看见，组合的危险性要能提前判断。
@Suite("Hotkey registration")
struct HotkeyRegistrationTests {

    @Test("注册成功没有失败原因")
    func successHasNoFailure() {
        #expect(HotkeyRegistrationFailure.failure(for: noErr) == nil)
    }

    @Test("组合被占用 / 不允许 / 非法分别归类")
    func classifiesFailures() {
        #expect(HotkeyRegistrationFailure.failure(for: -9878) == .alreadyTaken)
        #expect(HotkeyRegistrationFailure.failure(for: -9879) == .notPermitted)
        #expect(HotkeyRegistrationFailure.failure(for: -9880) == .invalid)
        #expect(HotkeyRegistrationFailure.failure(for: -1) == .other(-1))
    }

    @Test("只有字母 + 修饰键（没有 ⌘）算裸字母组合")
    func detectsBareLetterCombo() {
        // ⇧Z：用户当前的配置
        #expect(HotkeyCombo.isBareLetterCombo(keyCode: 6, modifiers: shiftKey))
        #expect(HotkeyCombo.isBareLetterCombo(keyCode: 0, modifiers: controlKey))
        // 带 ⌘ 就不算
        #expect(!HotkeyCombo.isBareLetterCombo(keyCode: 6, modifiers: cmdKey | shiftKey))
        // 非字母键不算（数字 / 功能键不会占用字符输入）
        #expect(!HotkeyCombo.isBareLetterCombo(keyCode: 18, modifiers: shiftKey))
        #expect(!HotkeyCombo.isBareLetterCombo(keyCode: 96, modifiers: shiftKey))
        // 没有修饰键也不算（那不是快捷键）
        #expect(!HotkeyCombo.isBareLetterCombo(keyCode: 6, modifiers: 0))
    }

    @Test("事件匹配要求键码相同、修饰键完全相等")
    func matchesEvent() {
        let z = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [.shift],
            timestamp: 0, windowNumber: 0, context: nil,
            characters: "Z", charactersIgnoringModifiers: "z", isARepeat: false, keyCode: 6)!
        #expect(HotkeyCombo.matches(event: z, keyCode: 6, modifiers: shiftKey))
        // 多按了 ⌘ 就不算同一个组合
        #expect(!HotkeyCombo.matches(event: z, keyCode: 6, modifiers: cmdKey | shiftKey))
        // 键码不同
        #expect(!HotkeyCombo.matches(event: z, keyCode: 0, modifiers: shiftKey))
    }

    @Test("去抖：窗口内的第二次触发被吃掉")
    func debouncerSuppressesRapidSecond() {
        var d = HotkeyToggleDebouncer(interval: 0.25)
        let t0 = Date()
        let first = d.shouldFire(at: t0)
        let tooSoon = d.shouldFire(at: t0.addingTimeInterval(0.05))
        let later = d.shouldFire(at: t0.addingTimeInterval(0.4))
        #expect(first)
        #expect(!tooSoon)
        #expect(later)
    }
}
