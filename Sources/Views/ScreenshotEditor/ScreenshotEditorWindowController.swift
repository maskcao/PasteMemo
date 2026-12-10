import AppKit
import SwiftUI

/// 截图标注编辑器宿主窗口（非模态，可复用单例）。
/// 保存路径：把结果 PNG 写进 NSPasteboard 且不带 self-write 标记，
/// ClipboardManager.checkClipboard 会照常捕获 → 生成新条目，原条目不动。
@MainActor
final class ScreenshotEditorWindowController: NSObject, NSWindowDelegate {
    static let shared = ScreenshotEditorWindowController()

    private var window: NSWindow?
    private var hostingView: NSHostingView<AnyView>?
    private var currentImage: NSImage?
    /// 每次展示的唯一标识：.id 变化会强制 SwiftUI 重建视图树，
    /// 让 ScreenshotEditorView 的 @State（viewModel/图片）重新用新图初始化——
    /// 否则单例窗口复用旧 state，窗口关闭过一次后再打开就是空图（0×0）
    private var sessionID = UUID()
    /// 会话前最前台应用：编辑器 show() 会激活本应用，「复制到剪贴板」收尾时
    /// 把焦点还回去（RDP 客户端失活期间单击被吞、滚轮变缩放）
    private var restoredApp: NSRunningApplication?
    /// 当前会话的标注模型：控制器自己持有，⌘Z / ⌘⇧Z 直接调它
    /// （不靠视图回调绑定——视图的 onAppear 时机不该决定快捷键能不能用）
    private var viewModel: ScreenshotEditorViewModel?
    /// 本地按键监听句柄：接管 ⌘Z / ⌘⇧Z
    private var shortcutMonitor: Any?

    static func present(item: ClipItem) {
        guard let data = item.imageData, let image = NSImage(data: data) else { return }
        shared.show(image: image)
    }

    static func present(imageData: Data) {
        guard let image = NSImage(data: imageData) else { return }
        shared.show(image: image)
    }

    private func show(image: NSImage) {
        restoredApp = NSWorkspace.shared.frontmostApplication
        currentImage = image
        let window = ensureWindow()
        sessionID = UUID()
        let model = ScreenshotEditorViewModel(image: image)
        viewModel = model
        hostingView?.rootView = AnyView(ScreenshotEditorView(
            image: image,
            viewModel: model,
            onSave: { [weak self] pngData in self?.saveToClipboard(pngData: pngData) },
            onClose: { [weak self] in self?.window?.close() }
        ).id(sessionID))
        window.title = L10n.tr("action.annotate")
        fitWindow(to: image.size)
        installShortcutMonitor()

        if !UserDefaults.standard.bool(forKey: "hideDockIcon") {
            NSApp.setActivationPolicy(.regular)
        }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    private func ensureWindow() -> NSWindow {
        if let window { return window }
        let hosting = NSHostingView(rootView: AnyView(ScreenshotEditorView(
            image: NSImage(),
            onSave: { _ in },
            onClose: {}
        ).id(UUID())))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.contentView = hosting
        window.isReleasedWhenClosed = false
        // 单行工具条比部分小图宽：窗口别缩到工具条以下
        window.contentMinSize = NSSize(width: 780, height: 240)
        window.delegate = self
        self.window = window
        self.hostingView = hosting
        return window
    }

    private func fitWindow(to imageSize: NSSize) {
        // 工具条悬浮在图片区域底部：给底部留 ~60pt 余量，图片基本不被遮挡
        let bottomSlack: CGFloat = 60
        let maxArea = NSSize(width: 1080, height: 660)
        let scale = min(1, maxArea.width / imageSize.width, maxArea.height / imageSize.height)
        let area = NSSize(width: imageSize.width * scale, height: imageSize.height * scale)
        window?.setContentSize(NSSize(width: area.width, height: area.height + bottomSlack))
        window?.center()
    }

    private func saveToClipboard(pngData: Data) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setData(pngData, forType: .png)
        ToastCenter.shared.show(ToastDescriptor(message: L10n.tr("action.copied"), icon: .success))
        if let app = restoredApp {
            AppFocusRestorer.restore(app)
        }
        restoredApp = nil
        window?.close()
    }

    // MARK: - 撤销 / 重做快捷键

    /// 本地监听：只在这个编辑器窗口是键窗口时接管 ⌘Z / ⌘⇧Z。
    ///
    /// 不用 SwiftUI 的 `.keyboardShortcut`：同一个视图里两个按钮共用基础键 "z"
    /// （⌘Z 撤销 / ⌘⇧Z 重做）时，SwiftUI 只注册一条等价键且忽略 ⇧，
    /// 两个组合会打到同一个按钮——重做按不出来，撤销还可能被重做抢走。
    /// 这里自己按事件接管按键（见 ScreenshotEditorShortcuts）。
    ///
    /// 本地监听早于 App 主菜单的系统级「撤销 / 重做」拿到按键，所以主菜单里
    /// 同样绑着 ⌘Z 的项不会把这两个组合抢走。
    private func installShortcutMonitor() {
        guard shortcutMonitor == nil else { return }
        shortcutMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            return self.handleShortcut(event)
        }
    }

    private func handleShortcut(_ event: NSEvent) -> NSEvent? {
        // 编辑器不在前台（切到主窗口 / 别的 App）时放行，别抢别人的 ⌘Z
        guard window?.isKeyWindow == true else { return event }
        // 正在标注文字时，撤销 / 重做归输入框自己
        if let responder = event.window?.firstResponder, Self.isEditableText(responder) {
            return event
        }
        switch ScreenshotEditorShortcut.action(for: event) {
        case .undo:
            viewModel?.undo()
            return nil
        case .redo:
            viewModel?.redo()
            return nil
        case nil:
            return event
        }
    }

    /// 输入框正在编辑时，⌘Z / ⌘⇧Z 归输入框（自己的撤销栈）
    private static func isEditableText(_ responder: Any) -> Bool {
        if let textView = responder as? NSTextView { return textView.isEditable }
        if let textField = responder as? NSTextField { return textField.isEditable }
        return false
    }

    private func removeShortcutMonitor() {
        if let shortcutMonitor { NSEvent.removeMonitor(shortcutMonitor) }
        shortcutMonitor = nil
        viewModel = nil
    }

    // MARK: - NSWindowDelegate

    func windowWillClose(_ notification: Notification) {
        removeShortcutMonitor()
        hostingView?.rootView = AnyView(ScreenshotEditorView(
            image: NSImage(),
            onSave: { _ in },
            onClose: {}
        ).id(UUID()))
        currentImage = nil
    }
}
