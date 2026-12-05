import AppKit
import Foundation
import Testing
@testable import PasteMemo

/// 形状下拉与形状记忆。
/// 回归：下拉里列着圆角矩形/三角形/五边形……，toolbarAction 却只接了矩形和椭圆的 tag，
/// 选其余 7 种形状没有任何反应；主工具条的形状按钮也收不起它们；选了也不会被记住。
@Suite("Screenshot shape menu", .serialized)
@MainActor
struct ScreenshotShapeTests {

    /// 形状下拉里的 9 项（菜单里从上到下的顺序）
    private static let menuTags = [601, 603, 602, 604, 605, 606, 607, 608, 609]
    /// 每种形状在主工具条的形状按钮上该显示的图标（文件名去掉 ScreenshotToolbar 前缀和 .png 后缀）
    private static let menuAssets: [(tag: Int, asset: String)] = [
        (601, "ShapeRectangle"), (603, "ShapeRoundedRectangle"), (602, "ShapeEllipse"), (604, "ShapeTriangle"),
        (605, "ShapePentagon"), (606, "ShapeHexagon"), (607, "ShapeStar"), (608, "ShapeSpeechBubble"), (609, "ShapeCallout"),
    ]
    private static let toolbarAction = NSSelectorFromString("toolbarAction:")

    // MARK: - 映射

    @Test("下拉菜单的 tag 601-609 覆盖全部形状，互不重复")
    func menuCoversEveryShape() {
        let mapped = Self.menuTags.compactMap { PopupShapeButton.shape(forMenuTag: $0) }
        #expect(mapped.count == ScreenshotAnnotation.Kind.shapeKinds.count)
        #expect(Set(mapped) == Set(ScreenshotAnnotation.Kind.shapeKinds))
        #expect(PopupShapeButton.shape(forMenuTag: 600) == nil)
        #expect(PopupShapeButton.shape(forMenuTag: 610) == nil)
    }

    @Test("存档编号原样来回；老取值 0 矩形 / 1 椭圆不变，越界回落矩形")
    func settingsIndexRoundTrip() {
        let rectangle = ScreenshotAnnotation.Kind.shape(settingsIndex: 0)
        let ellipse = ScreenshotAnnotation.Kind.shape(settingsIndex: 1)
        #expect(rectangle == ScreenshotAnnotation.Kind.rectangle)
        #expect(ellipse == ScreenshotAnnotation.Kind.ellipse)

        for kind in ScreenshotAnnotation.Kind.shapeKinds {
            guard let index = kind.shapeSettingsIndex else {
                Issue.record("\(kind) 没有存档编号")
                continue
            }
            #expect(ScreenshotAnnotation.Kind.shape(settingsIndex: index) == kind)
        }
        let below = ScreenshotAnnotation.Kind.shape(settingsIndex: -1)
        let above = ScreenshotAnnotation.Kind.shape(settingsIndex: 99)
        #expect(below == ScreenshotAnnotation.Kind.rectangle)
        #expect(above == ScreenshotAnnotation.Kind.rectangle)
    }

    @Test("只有形状类工具算形状")
    func isShapeOnlyForShapes() {
        #expect(ScreenshotAnnotation.Kind.rectangle.isShape)
        #expect(ScreenshotAnnotation.Kind.star.isShape)
        #expect(!ScreenshotAnnotation.Kind.arrow.isShape)
        #expect(!ScreenshotAnnotation.Kind.stepBadge.isShape)
        #expect(ScreenshotAnnotation.Kind.arrow.shapeSettingsIndex == nil)
        #expect(ScreenshotAnnotation.Kind.text.shapeSettingsIndex == nil)
    }

    @Test("每一种形状选过之后都能被记住")
    func remembersEveryShape() {
        let defaults = UserDefaults(suiteName: "pm.test.shape.\(UUID().uuidString)")!
        for kind in ScreenshotAnnotation.Kind.shapeKinds {
            guard let index = kind.shapeSettingsIndex else {
                Issue.record("\(kind) 没有存档编号")
                continue
            }
            var settings = ScreenshotAnnotationSettings()
            settings.shapeKind = index
            settings.save(to: defaults)
            let loaded = ScreenshotAnnotationSettings.load(from: defaults).shapeKind
            #expect(loaded == index, "存 \(index) 读回 \(loaded)")
        }
    }

    // MARK: - 端到端：真实的 toolbarAction

    @Test("下拉里每一项选中后，工具切到该形状、下拉标题跟随、并记住它", arguments: menuTags)
    func selectingFromDropdownSwitchesTool(tag: Int) throws {
        guard let surface = try makeSurface() else { return }
        guard let kind = PopupShapeButton.shape(forMenuTag: tag) else {
            Issue.record("tag \(tag) 不在形状表里")
            return
        }
        selectShape(tag, on: surface)

        let popup = Self.allSubviews(of: surface).compactMap { $0 as? PopupShapeButton }.first
        #expect(popup?.currentKind == kind)
        #expect(popup?.titleText == PopupShapeButton.shapeTitle(kind))
        #expect(surface.appliedAnnotationSettings.shapeKind == kind.shapeSettingsIndex)
        // 任一形状工具开着，主工具条的形状按钮都应高亮
        #expect(Self.shapeButtons(in: surface).allSatisfy { $0.selectedState })
    }

    @Test("主工具条的形状按钮：任一形状开着都能收起，再点恢复的是同一形状", arguments: menuTags)
    func shapeButtonTogglesEveryShape(tag: Int) throws {
        guard let surface = try makeSurface() else { return }
        guard let kind = PopupShapeButton.shape(forMenuTag: tag) else {
            Issue.record("tag \(tag) 不在形状表里")
            return
        }
        selectShape(tag, on: surface)
        guard let shapeButton = Self.shapeButtons(in: surface).first else {
            Issue.record("找不到主工具条的形状按钮")
            return
        }
        #expect(shapeButton.selectedState)
        surface.perform(Self.toolbarAction, with: shapeButton)
        #expect(!shapeButton.selectedState)
        surface.perform(Self.toolbarAction, with: shapeButton)
        #expect(shapeButton.selectedState)
        let popup = Self.allSubviews(of: surface).compactMap { $0 as? PopupShapeButton }.first
        #expect(popup?.currentKind == kind)
    }

    @Test("重复选当前形状不会把工具收起", arguments: menuTags)
    func reselectingKeepsTool(tag: Int) throws {
        guard let surface = try makeSurface() else { return }
        selectShape(tag, on: surface)
        selectShape(tag, on: surface)
        #expect(Self.shapeButtons(in: surface).allSatisfy { $0.selectedState })
    }

    // MARK: - 形状按钮的悬停文字与图标

    @Test("形状按钮的悬停文字固定是「形状」")
    func shapeButtonTooltip() throws {
        guard let surface = try makeSurface() else { return }
        let button = try #require(Self.shapeButtons(in: surface).first, "找不到主工具条的形状按钮")
        #expect(button.toolTip == L10n.tr("editor.tool.shape"))
    }

    @Test("形状按钮的图标跟着所选形状，收起工具后也不变", arguments: menuAssets)
    func shapeIconFollowsSelection(tag: Int, asset: String) throws {
        guard let surface = try makeSurface() else { return }
        guard let toolbar = Self.toolbar(in: surface) else { return }
        selectShape(tag, on: surface)
        #expect(toolbar.currentShapeAsset == asset)
        if let shapeButton = Self.shapeButtons(in: surface).first {
            surface.perform(Self.toolbarAction, with: shapeButton)   // 收起工具
            #expect(toolbar.currentShapeAsset == asset, "收起工具后图标不该变")
        }
    }

    @Test("刚创建时形状按钮显示的就是上次选的形状的图标")
    func shapeIconOnCreation() throws {
        guard let surface = try makeSurface() else { return }
        guard let toolbar = Self.toolbar(in: surface) else { return }
        let remembered = ScreenshotAnnotation.Kind.shape(
            settingsIndex: ScreenshotAnnotationSettings.load().shapeKind
        )
        #expect(toolbar.currentShapeAsset == SelectionToolbar.assetName(for: remembered))
    }

    @Test("每种形状的图标文件都在，且是 38x38 带透明的线稿图", arguments: menuAssets)
    func shapeIconFilesExist(tag: Int, asset: String) throws {
        // Tests/ → 仓库根 → Sources/Resources/ScreenshotToolbar（定位方式同 LocalizationFilesTests）
        let file = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Sources/Resources/ScreenshotToolbar/ScreenshotToolbar\(asset).png")
        let image = try #require(NSImage(contentsOf: file), "缺图标文件：\(asset)")
        let rep = try #require(image.tiffRepresentation.flatMap { NSBitmapImageRep(data: $0) })
        #expect(rep.pixelsWide == 38)
        #expect(rep.pixelsHigh == 38)
        #expect(rep.hasAlpha)
    }

    // MARK: - 辅助

    /// 造一块选区面（不在窗口里，够驱动 toolbarAction）。无头环境（CI runner）没有屏幕
    /// 就造不出来，端到端用例此时直接返回；映射类的用例不依赖屏幕，照常跑。
    private func makeSurface() throws -> ScreenshotSelectionSurfaceView? {
        _ = NSApplication.shared
        guard let screen = NSScreen.screens.first ?? NSScreen.main else { return nil }
        return ScreenshotSelectionSurfaceView(
            frame: NSRect(x: 0, y: 0, width: 800, height: 600),
            image: NSImage(size: NSSize(width: 800, height: 600)),
            pixelScale: 2, screen: screen,
            owner: ScreenshotSelectionController(), windows: []
        )
    }

    /// 像形状下拉那样把菜单项送给选区面
    private func selectShape(_ tag: Int, on surface: ScreenshotSelectionSurfaceView) {
        let item = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        item.tag = tag
        item.target = surface
        item.action = Self.toolbarAction
        surface.perform(Self.toolbarAction, with: item)
    }

    private static func allSubviews(of view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + allSubviews(of: $0) }
    }

    /// 主工具条上的形状按钮（tag 1）
    private static func shapeButtons(in surface: NSView) -> [ToolbarButton] {
        allSubviews(of: surface).compactMap { $0 as? ToolbarButton }.filter { $0.tag == 1 }
    }

    private static func toolbar(in surface: NSView) -> SelectionToolbar? {
        allSubviews(of: surface).compactMap { $0 as? SelectionToolbar }.first
    }
}
