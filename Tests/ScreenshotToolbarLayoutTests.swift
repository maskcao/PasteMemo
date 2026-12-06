import AppKit
import Foundation
import Testing
@testable import PasteMemo

/// 截图工具条的摆放：哪些功能摆在工具条上、哪些收进「更多」菜单。
/// 回归点：默认布局必须和改造前的工具条一模一样（同样的按钮、同样的顺序、同样的分隔线）。
@Suite("Screenshot toolbar layout", .serialized)
@MainActor
struct ScreenshotToolbarLayoutTests {

    /// 默认布局下工具条上的按钮 tag（20 模式 / 15 问AI / 1 形状 / 3 箭头 / 6 文字 / 4 画笔 /
    /// 7 序号 / 11 更多 / 9 提取文字 / 14 翻译 / 13 二维码 / 12 长截图 /
    /// 301 撤销 / 306 重做 / 303 保存 / 10 钉图 / 302 复制 / 304 关闭 / 305 完成）
    private static let defaultToolbarTags: Set<Int> = [
        20, 15, 1, 3, 6, 4, 7, 11, 9, 14, 13, 12, 301, 306, 303, 10, 302, 304, 305,
    ]
    /// 默认收在「更多」里的两项
    private static let defaultMoreItems: Set<ScreenshotToolbarItem> = [.mosaic, .highlighter]

    // MARK: - 存取

    @Test("默认：马赛克、荧光笔在「更多」里，其余都在工具条上")
    func defaultLayout() {
        let layout = ScreenshotToolbarLayout.current
        #expect(layout.itemsInMore == Self.defaultMoreItems)
        #expect(layout.isInMore(.mosaic))
        #expect(layout.isInMore(.highlighter))
        #expect(layout.isOnToolbar(.arrow))
        #expect(layout.isOnToolbar(.shape))
        #expect(layout.isOnToolbar(.askAI))
    }

    @Test("存盘的值能原样读回；认不出的 id 直接丢掉")
    func storageRoundTrip() {
        let defaults = UserDefaults(suiteName: "pm.test.toolbar.\(UUID().uuidString)")!
        let items: Set<ScreenshotToolbarItem> = [.arrow, .text, .qr]
        defaults.set(ScreenshotToolbarLayout.encode(items), forKey: ScreenshotToolbarLayout.storageKey)
        #expect(ScreenshotToolbarLayout.itemsInMore(from: ScreenshotToolbarLayout.encode(items)) == items)
        #expect(ScreenshotToolbarLayout.itemsInMore(from: "arrow,nonsense,,text") == [.arrow, .text])
        #expect(ScreenshotToolbarLayout.itemsInMore(from: "") == [])
    }

    @Test("落盘按固定顺序，方便人肉核对 defaults")
    func encodeIsStable() {
        let encoded = ScreenshotToolbarLayout.encode([.text, .arrow, .mosaic])
        #expect(encoded == "arrow,text,mosaic")
        #expect(ScreenshotToolbarLayout.encode([]) == "")
    }

    // MARK: - 工具条

    @Test("默认布局下工具条和改造前一致：按钮集合相同、分隔线也是 4 条")
    func defaultToolbarMatchesLegacy() throws {
        guard let surface = try makeSurface(layout: ScreenshotToolbarLayout()) else { return }
        let buttons = Self.toolbarButtons(in: surface)
        #expect(Set(buttons.map(\.tag)) == Self.defaultToolbarTags)
        // 分隔线数量 = 排列的子视图数 - 按钮数
        #expect(Self.dividerCount(in: surface) == 4)
    }

    @Test("收进「更多」的工具，工具条上就没有它了")
    func movedItemsLeaveToolbar() throws {
        let moved: Set<ScreenshotToolbarItem> = [.arrow, .text, .ocr]
        guard let surface = try makeSurface(layout: ScreenshotToolbarLayout(itemsInMore: moved)) else { return }
        let tags = Set(Self.toolbarButtons(in: surface).map(\.tag))
        #expect(!tags.contains(3))    // 箭头
        #expect(!tags.contains(6))    // 文字
        #expect(!tags.contains(9))    // 提取文字
        #expect(tags.contains(4))      // 画笔还在
        #expect(tags.contains(14))     // 翻译还在
    }

    @Test("整段搬走时分隔线跟着少一条，不留空档")
    func dividersFollowEmptySegments() throws {
        // 问AI 单独一段，搬走后它和标注工具之间的分隔线也要消失
        guard let surface = try makeSurface(layout: ScreenshotToolbarLayout(itemsInMore: [.askAI])) else { return }
        #expect(Self.dividerCount(in: surface) == 3)
        #expect(!Self.toolbarButtons(in: surface).map(\.tag).contains(15))
    }

    // MARK: - 「更多」菜单

    @Test("「更多」菜单里有被收进去的项，默认只有马赛克和荧光笔")
    func moreMenuHoldsMovedItems() throws {
        guard let surface = try makeSurface(layout: ScreenshotToolbarLayout()) else { return }
        let menu = surface.makeMoreMenu()
        let tags = menu.items.map(\.tag)
        #expect(tags.contains(ScreenshotToolbarItem.mosaic.toolbarTag))
        #expect(tags.contains(ScreenshotToolbarItem.highlighter.toolbarTag))
        #expect(!tags.contains(ScreenshotToolbarItem.arrow.toolbarTag))
    }

    @Test("搬进「更多」的每一项都在菜单里，且不再出现在工具条上")
    func movedItemsAppearInMoreMenu() throws {
        let moved: Set<ScreenshotToolbarItem> = [.arrow, .stepBadge, .translate, .qr]
        guard let surface = try makeSurface(layout: ScreenshotToolbarLayout(itemsInMore: moved)) else { return }
        let menu = surface.makeMoreMenu()
        let tags = Set(menu.items.map(\.tag))
        for item in moved {
            #expect(tags.contains(item.toolbarTag), "\(item) 该出现在「更多」菜单里")
        }
        let toolbarTags = Set(Self.toolbarButtons(in: surface).map(\.tag))
        for item in moved {
            #expect(!toolbarTags.contains(item.toolbarTag), "\(item) 不该还留在工具条上")
        }
    }

    @Test("形状收进「更多」时给的是形状子菜单（9 种形状，当前形状打勾）")
    func shapeBecomesSubmenu() throws {
        guard let surface = try makeSurface(layout: ScreenshotToolbarLayout(itemsInMore: [.shape])) else { return }
        let menu = surface.makeMoreMenu()
        guard let shapeItem = menu.items.first(where: { $0.submenu != nil && $0.submenu?.items.first?.tag == 601 }) else {
            Issue.record("「更多」菜单里没有形状子菜单")
            return
        }
        let submenu = try #require(shapeItem.submenu)
        #expect(submenu.items.count == PopupShapeButton.menuShapes.count)
        #expect(submenu.items.contains { $0.state == .on })   // 当前形状打勾
    }

    @Test("选区比例和延时截图始终在「更多」里（和功能项摆放无关）")
    func constraintAndDelayAlwaysPresent() throws {
        let everything: Set<ScreenshotToolbarItem> = Set(ScreenshotToolbarItem.allCases)
        guard let surface = try makeSurface(layout: ScreenshotToolbarLayout(itemsInMore: everything)) else { return }
        let menu = surface.makeMoreMenu()
        #expect(menu.items.contains { $0.submenu?.items.first?.tag == 620 })
        #expect(menu.items.contains { $0.submenu?.items.first?.tag == 630 })
    }

    // MARK: - 辅助

    /// 造一块选区面（不在窗口里，够驱动工具条与菜单）。无头环境没有屏幕就造不出来。
    private func makeSurface(layout: ScreenshotToolbarLayout) throws -> ScreenshotSelectionSurfaceView? {
        _ = NSApplication.shared
        guard let screen = NSScreen.screens.first ?? NSScreen.main else { return nil }
        return ScreenshotSelectionSurfaceView(
            frame: NSRect(x: 0, y: 0, width: 800, height: 600),
            image: NSImage(size: NSSize(width: 800, height: 600)),
            pixelScale: 2, screen: screen,
            owner: ScreenshotSelectionController(), windows: [],
            layout: layout
        )
    }

    private static func allSubviews(of view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + allSubviews(of: $0) }
    }

    /// 工具条上的按钮——只看工具条里面。「问AI」面板里也有按钮（tag 701-703），
    /// 遍历整棵视图树会把它们也算进来。
    private static func toolbarButtons(in surface: NSView) -> [ToolbarButton] {
        guard let toolbar = allSubviews(of: surface).compactMap({ $0 as? SelectionToolbar }).first else {
            return []
        }
        return allSubviews(of: toolbar).compactMap { $0 as? ToolbarButton }
    }

    /// 工具条里的分隔线条数（分隔线不是 ToolbarButton）
    private static func dividerCount(in surface: NSView) -> Int {
        guard let toolbar = allSubviews(of: surface).compactMap({ $0 as? SelectionToolbar }).first,
              let stack = toolbar.subviews.compactMap({ $0 as? NSStackView }).first
        else { return -1 }
        return stack.arrangedSubviews.count - toolbarButtons(in: surface).count
    }
}
