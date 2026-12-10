import AppKit
import Carbon

private let HOTKEY_SIGNATURE: OSType = 0x434D454D // "CMEM"
private let DEFAULT_KEY_CODE = 0x09 // V
private let DEFAULT_MODIFIERS = cmdKey | shiftKey
private let HOTKEY_ID_QUICK_PANEL: UInt32 = 1
private let HOTKEY_ID_MANAGER: UInt32 = 2
private let HOTKEY_ID_RELAY: UInt32 = 3
private let HOTKEY_ID_SCREENSHOT: UInt32 = 4
/// 置顶连续快粘：⌘1–9 的 hotkey ID 从此基址连续分配（10…18）
private let HOTKEY_ID_QUICK_PASTE_DIGIT_BASE: UInt32 = 10
private let MANAGER_HOTKEY_GLOBAL_ENABLED_KEY = "managerHotkeyGlobalEnabled"

/// ⌘1–9 的物理键码，与 QuickPanelView.digitKeyMap 一一对应（用 kVK_ANSI_* 而非裸数字）
private let QUICK_PASTE_DIGIT_KEYCODES: [Int] = [
    kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5,
    kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9,
]

/// Carbon hotkey callback. Deliberately a file-scope `nonisolated` function,
/// not a closure literal inside the @MainActor class: Swift infers MainActor
/// isolation for such closures and injects a dynamic executor check into the
/// C-function thunk. On macOS 26/27 betas that check can dereference a stale
/// executor record when Carbon re-enters the main thread mid-drain →
/// EXC_BAD_ACCESS in swift_task_isMainExecutorImpl (v1.7.13 crash report,
/// 2026-08-12). A nonisolated function gets no injected check; the hop to
/// the main actor stays explicit via Task { @MainActor }.
private nonisolated func hotkeyEventHandler(
    _ nextHandler: EventHandlerCallRef?,
    _ event: EventRef?,
    _ userData: UnsafeMutableRawPointer?
) -> OSStatus {
    var hotKeyID = EventHotKeyID()
    GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID)
    Task { @MainActor in
        switch hotKeyID.id {
        case HOTKEY_ID_QUICK_PANEL:
            HotkeyManager.shared.togglePanelHotkey()
        case HOTKEY_ID_MANAGER:
            AppAction.shared.openMainWindow?()
        case HOTKEY_ID_RELAY:
            RelayManager.shared.activate()
        case HOTKEY_ID_SCREENSHOT:
            ScreenshotCapture.shared.trigger()
        case HOTKEY_ID_QUICK_PASTE_DIGIT_BASE...(HOTKEY_ID_QUICK_PASTE_DIGIT_BASE + 8):
            // 置顶连续快粘：把 1–9 交给 QuickPanelView 粘贴对应项（不关面板）
            let index = Int(hotKeyID.id - HOTKEY_ID_QUICK_PASTE_DIGIT_BASE) + 1
            NotificationCenter.default.post(
                name: .quickPanelPasteDigit, object: nil, userInfo: ["index": index]
            )
        default:
            break
        }
    }
    return noErr
}

@MainActor
final class HotkeyManager: ObservableObject {
    static let shared = HotkeyManager()

    @Published var isQuickPanelVisible = false
    /// 热键注册失败的原因（键 → 原因）。没有失败就没有这一项。
    /// 设置界面读它提示「这个快捷键没注册上」——以前返回值被丢掉，
    /// 注册失败在界面上完全看不出来，用户只能理解为「有时候不生效」。
    @Published private(set) var registrationFailures: [HotkeyTarget: HotkeyRegistrationFailure] = [:]
    private var hotKeyRef: EventHotKeyRef?
    private var managerHotKeyRef: EventHotKeyRef?
    private var relayHotKeyRef: EventHotKeyRef?
    private var screenshotHotKeyRef: EventHotKeyRef?
    /// 置顶期间临时注册的 ⌘1–9 全局热键；取消置顶/关闭面板时注销
    private var quickPasteDigitRefs: [EventHotKeyRef?] = []
    private var eventHandler: EventHandlerRef?
    /// App 重新激活时重试注册（热键被别人占住后，对方退出就能补上）
    private var retryObserver: Any?
    /// Carbon 注册失败时的兜底监听（自己认键）
    private var fallbackLocalMonitor: Any?
    private var fallbackGlobalMonitor: Any?
    /// 面板热键的开关去抖：两条到达路径 + 连按，都只认第一次
    private var toggleDebouncer = HotkeyToggleDebouncer()

    // MARK: - Quick Panel Shortcut

    var isCleared: Bool {
        UserDefaults.standard.integer(forKey: "hotkeyKeyCode") == -1
    }

    var currentKeyCode: Int {
        let stored = UserDefaults.standard.integer(forKey: "hotkeyKeyCode")
        if stored == -1 { return -1 }
        guard UserDefaults.standard.object(forKey: "hotkeyKeyCode") != nil else { return DEFAULT_KEY_CODE }
        return stored
    }

    var currentModifiers: Int {
        let stored = UserDefaults.standard.integer(forKey: "hotkeyModifiers")
        if stored == -1 { return 0 }
        guard UserDefaults.standard.object(forKey: "hotkeyModifiers") != nil else { return DEFAULT_MODIFIERS }
        return stored
    }

    var displayString: String {
        guard !isCleared else { return "" }
        return shortcutDisplayString(keyCode: currentKeyCode, modifiers: currentModifiers)
    }

    func clearShortcut() {
        UserDefaults.standard.set(-1, forKey: "hotkeyKeyCode")
        UserDefaults.standard.set(-1, forKey: "hotkeyModifiers")
        unregisterHotKey()
        refreshFallbackMonitor()
        objectWillChange.send()
    }

    // MARK: - Manager Shortcut

    var isManagerCleared: Bool {
        UserDefaults.standard.object(forKey: "managerHotkeyKeyCode") == nil
            || UserDefaults.standard.integer(forKey: "managerHotkeyKeyCode") == -1
    }

    var managerKeyCode: Int {
        let stored = UserDefaults.standard.integer(forKey: "managerHotkeyKeyCode")
        if stored == -1 { return -1 }
        guard UserDefaults.standard.object(forKey: "managerHotkeyKeyCode") != nil else { return -1 }
        return stored
    }

    var managerModifiers: Int {
        let stored = UserDefaults.standard.integer(forKey: "managerHotkeyModifiers")
        if stored == -1 { return 0 }
        guard UserDefaults.standard.object(forKey: "managerHotkeyModifiers") != nil else { return 0 }
        return stored
    }

    var isManagerHotkeyGlobalEnabled: Bool {
        guard UserDefaults.standard.object(forKey: MANAGER_HOTKEY_GLOBAL_ENABLED_KEY) != nil else { return true }
        return UserDefaults.standard.bool(forKey: MANAGER_HOTKEY_GLOBAL_ENABLED_KEY)
    }

    func updateManagerShortcut(keyCode: Int, modifiers: Int) {
        UserDefaults.standard.set(keyCode, forKey: "managerHotkeyKeyCode")
        UserDefaults.standard.set(modifiers, forKey: "managerHotkeyModifiers")
        unregisterManagerHotKey()
        registerManagerHotKey()
        objectWillChange.send()
    }

    func updateManagerHotkeyGlobalEnabled(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: MANAGER_HOTKEY_GLOBAL_ENABLED_KEY)
        unregisterManagerHotKey()
        registerManagerHotKey()
        objectWillChange.send()
    }

    func clearManagerShortcut() {
        UserDefaults.standard.set(-1, forKey: "managerHotkeyKeyCode")
        UserDefaults.standard.set(-1, forKey: "managerHotkeyModifiers")
        unregisterManagerHotKey()
        objectWillChange.send()
    }

    // MARK: - Relay Shortcut

    var isRelayCleared: Bool {
        UserDefaults.standard.object(forKey: "relayHotkeyKeyCode") == nil
            || UserDefaults.standard.integer(forKey: "relayHotkeyKeyCode") == -1
    }

    var relayKeyCode: Int {
        let stored = UserDefaults.standard.integer(forKey: "relayHotkeyKeyCode")
        if stored == -1 { return -1 }
        guard UserDefaults.standard.object(forKey: "relayHotkeyKeyCode") != nil else { return -1 }
        return stored
    }

    var relayModifiers: Int {
        let stored = UserDefaults.standard.integer(forKey: "relayHotkeyModifiers")
        if stored == -1 { return 0 }
        guard UserDefaults.standard.object(forKey: "relayHotkeyModifiers") != nil else { return 0 }
        return stored
    }

    func updateRelayShortcut(keyCode: Int, modifiers: Int) {
        UserDefaults.standard.set(keyCode, forKey: "relayHotkeyKeyCode")
        UserDefaults.standard.set(modifiers, forKey: "relayHotkeyModifiers")
        unregisterRelayHotKey()
        registerRelayHotKey()
        objectWillChange.send()
    }

    func clearRelayShortcut() {
        UserDefaults.standard.set(-1, forKey: "relayHotkeyKeyCode")
        UserDefaults.standard.set(-1, forKey: "relayHotkeyModifiers")
        unregisterRelayHotKey()
        objectWillChange.send()
    }

    // MARK: - Screenshot Shortcut

    var isScreenshotCleared: Bool {
        UserDefaults.standard.object(forKey: "screenshotHotkeyKeyCode") == nil
            || UserDefaults.standard.integer(forKey: "screenshotHotkeyKeyCode") == -1
    }

    var screenshotKeyCode: Int {
        let stored = UserDefaults.standard.integer(forKey: "screenshotHotkeyKeyCode")
        if stored == -1 { return -1 }
        guard UserDefaults.standard.object(forKey: "screenshotHotkeyKeyCode") != nil else { return -1 }
        return stored
    }

    var screenshotModifiers: Int {
        let stored = UserDefaults.standard.integer(forKey: "screenshotHotkeyModifiers")
        if stored == -1 { return 0 }
        guard UserDefaults.standard.object(forKey: "screenshotHotkeyModifiers") != nil else { return 0 }
        return stored
    }

    func updateScreenshotShortcut(keyCode: Int, modifiers: Int) {
        UserDefaults.standard.set(keyCode, forKey: "screenshotHotkeyKeyCode")
        UserDefaults.standard.set(modifiers, forKey: "screenshotHotkeyModifiers")
        unregisterScreenshotHotKey()
        registerScreenshotHotKey()
        objectWillChange.send()
    }

    func clearScreenshotShortcut() {
        UserDefaults.standard.set(-1, forKey: "screenshotHotkeyKeyCode")
        UserDefaults.standard.set(-1, forKey: "screenshotHotkeyModifiers")
        unregisterScreenshotHotKey()
        objectWillChange.send()
    }

    // MARK: - Registration

    private init() {}

    func register() {
        // Already fully registered
        guard hotKeyRef == nil || eventHandler == nil else { return }
        // Clean up partial state
        unregisterHotKey()
        unregisterManagerHotKey()
        unregisterRelayHotKey()
        // 截图热键也要先注销：同一进程内重复注册同一组合会返回 eventHotKeyExistsErr，
        // 漏掉这一步会让旧引用泄漏（句柄被覆盖成 nil，之后再也注销不掉）。
        unregisterScreenshotHotKey()
        if let handler = eventHandler { RemoveEventHandler(handler); eventHandler = nil }

        var eventType = EventTypeSpec()
        eventType.eventClass = OSType(kEventClassKeyboard)
        eventType.eventKind = UInt32(kEventHotKeyPressed)

        InstallEventHandler(
            GetApplicationEventTarget(),
            hotkeyEventHandler,
            1,
            &eventType,
            nil,
            &eventHandler
        )

        registerHotKey()
        registerManagerHotKey()
        registerRelayHotKey()
        registerScreenshotHotKey()
        startDoubleTapDetector()
        installRetryObserver()
        refreshFallbackMonitor()
    }

    /// App 重新激活时重试注册。
    ///
    /// 热键注册失败最常见的原因是同一组合被别的应用（或本 App 的另一个实例）占住，
    /// 对方退出后组合就空出来了——这时补注册一次就能恢复，不必重启 App。
    private func installRetryObserver() {
        guard retryObserver == nil else { return }
        retryObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.retryFailedRegistrations()
            }
        }
    }

    /// 只重试注册失败的那几个：成功的先不动（同进程内重复注册会失败）
    ///
    /// 只重试「组合被占住」这一种：对方退出后组合就空出来了，重试能成。
    /// 非法 / 不允许这类错误重试多少次都一样，只会白刷日志。
    private func retryFailedRegistrations() {
        let failed = registrationFailures.filter { $0.value == .alreadyTaken }.map(\.key)
        guard !failed.isEmpty else { return }
        for target in failed {
            switch target {
            case .panel: unregisterHotKey(); registerHotKey()
            case .manager: unregisterManagerHotKey(); registerManagerHotKey()
            case .relay: unregisterRelayHotKey(); registerRelayHotKey()
            case .screenshot: unregisterScreenshotHotKey(); registerScreenshotHotKey()
            }
        }
        if registrationFailures.isEmpty {
            DiagnosticLog.log("HOTKEY retry: all hotkeys registered")
        }
        refreshFallbackMonitor()
    }

    func updateShortcut(keyCode: Int, modifiers: Int) {
        UserDefaults.standard.set(keyCode, forKey: "hotkeyKeyCode")
        UserDefaults.standard.set(modifiers, forKey: "hotkeyModifiers")
        unregister()
        register()
        objectWillChange.send()
    }

    func unregister() {
        unregisterHotKey()
        unregisterManagerHotKey()
        unregisterRelayHotKey()
        unregisterScreenshotHotKey()
        unregisterQuickPasteDigitHotkeys()
        if let handler = eventHandler {
            RemoveEventHandler(handler)
            eventHandler = nil
        }
        if let retryObserver {
            NotificationCenter.default.removeObserver(retryObserver)
            self.retryObserver = nil
        }
        removeFallbackMonitor()
        DoubleTapDetector.shared.stop()
    }

    private func registerHotKey() {
        guard !isCleared else { return }
        var hotKeyID = EventHotKeyID()
        hotKeyID.signature = HOTKEY_SIGNATURE
        hotKeyID.id = HOTKEY_ID_QUICK_PANEL

        let status = RegisterEventHotKey(
            UInt32(currentKeyCode),
            UInt32(currentModifiers),
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )
        record(status: status, for: .panel)
    }

    private func registerManagerHotKey() {
        guard isManagerHotkeyGlobalEnabled, !isManagerCleared else { return }
        var hotKeyID = EventHotKeyID()
        hotKeyID.signature = HOTKEY_SIGNATURE
        hotKeyID.id = HOTKEY_ID_MANAGER

        let status = RegisterEventHotKey(
            UInt32(managerKeyCode),
            UInt32(managerModifiers),
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &managerHotKeyRef
        )
        record(status: status, for: .manager)
    }

    private func unregisterManagerHotKey() {
        guard let ref = managerHotKeyRef else { return }
        UnregisterEventHotKey(ref)
        managerHotKeyRef = nil
    }

    private func registerRelayHotKey() {
        guard !isRelayCleared else { return }
        var hotKeyID = EventHotKeyID()
        hotKeyID.signature = HOTKEY_SIGNATURE
        hotKeyID.id = HOTKEY_ID_RELAY

        let status = RegisterEventHotKey(
            UInt32(relayKeyCode),
            UInt32(relayModifiers),
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &relayHotKeyRef
        )
        record(status: status, for: .relay)
    }

    private func unregisterRelayHotKey() {
        guard let ref = relayHotKeyRef else { return }
        UnregisterEventHotKey(ref)
        relayHotKeyRef = nil
    }

    private func registerScreenshotHotKey() {
        guard !isScreenshotCleared else { return }
        var hotKeyID = EventHotKeyID()
        hotKeyID.signature = HOTKEY_SIGNATURE
        hotKeyID.id = HOTKEY_ID_SCREENSHOT

        let status = RegisterEventHotKey(
            UInt32(screenshotKeyCode),
            UInt32(screenshotModifiers),
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &screenshotHotKeyRef
        )
        record(status: status, for: .screenshot)
    }

    /// 记下注册结果：失败要留痕（以前返回值直接丢掉，失败在界面上完全看不出来）
    private func record(status: OSStatus, for target: HotkeyTarget) {
        if let failure = HotkeyRegistrationFailure.failure(for: status) {
            registrationFailures[target] = failure
            DiagnosticLog.log("HOTKEY register failed: \(target.rawValue) status=\(status)")
        } else {
            registrationFailures[target] = nil
        }
    }

    private func unregisterScreenshotHotKey() {
        guard let ref = screenshotHotKeyRef else { return }
        UnregisterEventHotKey(ref)
        screenshotHotKeyRef = nil
    }

    /// 面板置顶时调用：全局注册 ⌘1–9，使用户点进目标 App 后仍能连续快捷粘贴。
    /// 复用启动时已安装的 `eventHandler` 分发；幂等。
    func registerQuickPasteDigitHotkeys() {
        guard quickPasteDigitRefs.isEmpty, eventHandler != nil else { return }
        for (offset, keyCode) in QUICK_PASTE_DIGIT_KEYCODES.enumerated() {
            var hotKeyID = EventHotKeyID()
            hotKeyID.signature = HOTKEY_SIGNATURE
            hotKeyID.id = HOTKEY_ID_QUICK_PASTE_DIGIT_BASE + UInt32(offset)
            var ref: EventHotKeyRef?
            RegisterEventHotKey(
                UInt32(keyCode),
                UInt32(cmdKey),
                hotKeyID,
                GetApplicationEventTarget(),
                0,
                &ref
            )
            quickPasteDigitRefs.append(ref)
        }
    }

    /// 取消置顶 / 关闭面板时调用：把 ⌘1–9 还给系统和目标 App。幂等。
    func unregisterQuickPasteDigitHotkeys() {
        for ref in quickPasteDigitRefs where ref != nil {
            UnregisterEventHotKey(ref!)
        }
        quickPasteDigitRefs.removeAll()
    }

    private func startDoubleTapDetector() {
        let detector = DoubleTapDetector.shared
        detector.onDoubleTap = { [weak self] in
            self?.toggleQuickPanel()
        }
        detector.start()
    }

    private func unregisterHotKey() {
        guard let ref = hotKeyRef else { return }
        UnregisterEventHotKey(ref)
        hotKeyRef = nil
    }

    private func removeFallbackMonitor() {
        if let fallbackLocalMonitor { NSEvent.removeMonitor(fallbackLocalMonitor) }
        if let fallbackGlobalMonitor { NSEvent.removeMonitor(fallbackGlobalMonitor) }
        fallbackLocalMonitor = nil
        fallbackGlobalMonitor = nil
    }

    /// Carbon 热键注册失败时的兜底：改用 NSEvent 监听自己认键。
    ///
    /// Carbon 注册失败（多半是同一组合被别的应用、或本 App 的另一个实例占住了）时，
    /// 快捷键在系统里根本不存在 → 设置界面显示着「已设置」却永远按不出来。
    /// 这里用 local（本 App 在前台时）+ global（别的 App 在前台时）监听补上：
    /// 全局监听需要辅助功能权限（剪贴板监听本来就要），缺权限时只剩前台可用。
    private func refreshFallbackMonitor() {
        removeFallbackMonitor()
        guard registrationFailures[.panel] != nil, !isCleared else { return }
        let keyCode = currentKeyCode
        let modifiers = currentModifiers
        fallbackLocalMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self,
                  HotkeyCombo.matches(event: event, keyCode: keyCode, modifiers: modifiers) else { return event }
            self.togglePanelHotkey()
            return nil
        }
        fallbackGlobalMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self,
                  HotkeyCombo.matches(event: event, keyCode: keyCode, modifiers: modifiers) else { return }
            self.togglePanelHotkey()
        }
        DiagnosticLog.log("HOTKEY fallback monitor installed: panel hotkey carbon registration failed")
    }

    /// 面板热键的触发入口（Carbon 热键事件与兜底监听都走这里）。
    ///
    /// 去抖的原因有两条：① Carbon 那条路径要 `Task { @MainActor }` 跳一下才执行，
    /// 连按两下会「开 → 关」，用户看到的就是「按了没反应」；
    /// ② 兜底监听和 Carbon 可能对同一次物理按键各报一次。
    /// 两条路径汇到这里，按时间窗只认第一次。
    func togglePanelHotkey() {
        guard toggleDebouncer.shouldFire() else { return }
        toggleQuickPanel()
    }

    func toggleQuickPanel() {
        if QuickPanelWindowController.shared.isVisible {
            hideQuickPanel()
        } else {
            showQuickPanel()
        }
    }

    func showQuickPanel() {
        isQuickPanelVisible = true
        QuickPanelWindowController.shared.show(
            clipboardManager: ClipboardManager.shared,
            modelContainer: PasteMemoApp.sharedModelContainer
        )
    }

    func hideQuickPanel() {
        isQuickPanelVisible = false
        // 用户主动关闭（Esc / 关闭按钮 / 切到主窗口等都走这里），置顶也要关；贴边条滑回边缘
        QuickPanelWindowController.shared.dismiss(force: true, animated: true)
    }
}

// MARK: - HotkeyControllable

extension HotkeyManager: HotkeyControllable {
    func disableHotkey() {
        unregister()
    }

    func enableHotkey() {
        register()
    }
}
