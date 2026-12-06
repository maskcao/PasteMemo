import Foundation

/// 截图工具条上的功能项。
///
/// 用户可以在「设置 → 截图」里决定每一项是直接摆在工具条上，还是收进「更多」菜单：
/// 工具条放不下时把次要功能折进「更多」，常用的留在外面。
enum ScreenshotToolbarItem: String, CaseIterable, Codable, Identifiable {
    case askAI
    case shape
    case arrow
    case text
    case pen
    case stepBadge
    case mosaic
    case highlighter
    case ocr
    case translate
    case qr
    case longCapture

    var id: String { rawValue }

    /// 工具条按钮的 tag——与 `toolbarAction(_:)` 里的分支一一对应，改动要同步。
    var toolbarTag: Int {
        switch self {
        case .askAI: return 15
        case .shape: return 1
        case .arrow: return 3
        case .text: return 6
        case .pen: return 4
        case .stepBadge: return 7
        case .mosaic: return 5
        case .highlighter: return 8
        case .ocr: return 9
        case .translate: return 14
        case .qr: return 13
        case .longCapture: return 12
        }
    }

    /// 显示名（设置页列表 / 菜单项标题）
    var titleKey: String {
        switch self {
        case .askAI: return "editor.tool.askAI"
        case .shape: return "editor.tool.shape"
        case .arrow: return "editor.tool.arrow"
        case .text: return "editor.tool.text"
        case .pen: return "editor.tool.pen"
        case .stepBadge: return "editor.tool.stepBadge"
        case .mosaic: return "editor.tool.mosaic"
        case .highlighter: return "editor.tool.highlighter"
        case .ocr: return "editor.tool.ocr"
        case .translate: return "editor.tool.translate"
        case .qr: return "editor.tool.qr"
        case .longCapture: return "capture.long.start"
        }
    }

    /// 分组：决定它在工具条上的位置（以及和哪些按钮之间有分隔线）
    enum Group {
        /// 问 AI——单独一段
        case ai
        /// 标注工具
        case tool
        /// 识别/翻译一类的一次性动作
        case action
    }

    var group: Group {
        switch self {
        case .askAI: return .ai
        case .shape, .arrow, .text, .pen, .stepBadge, .mosaic, .highlighter: return .tool
        case .ocr, .translate, .qr, .longCapture: return .action
        }
    }

    /// 对应的标注类型（「更多」菜单里标出当前选中的工具）；形状走子菜单、动作类没有选中态
    var annotationKind: ScreenshotAnnotation.Kind? {
        switch self {
        case .arrow: return .arrow
        case .text: return .text
        case .pen: return .pen
        case .stepBadge: return .stepBadge
        case .mosaic: return .mosaic
        case .highlighter: return .highlighter
        case .shape, .askAI, .ocr, .translate, .qr, .longCapture: return nil
        }
    }
}

/// 截图工具条的摆放：哪些功能直接摆在工具条上，哪些收进「更多」菜单。
///
/// 存的是「在更多里的那一批」而不是「在工具条上的那一批」：以后新增功能项时，
/// 用户没配置过的默认摆在工具条上，不会莫名其妙被折进「更多」。
struct ScreenshotToolbarLayout: Equatable {
    /// 收进「更多」菜单的功能项
    var itemsInMore: Set<ScreenshotToolbarItem>

    init(itemsInMore: Set<ScreenshotToolbarItem> = ScreenshotToolbarLayout.defaultItemsInMore) {
        self.itemsInMore = itemsInMore
    }

    /// 默认收进「更多」的：马赛克、荧光笔（其余都摆在工具条上）
    static let defaultItemsInMore: Set<ScreenshotToolbarItem> = [.mosaic, .highlighter]

    /// UserDefaults 键
    static let storageKey = "screenshotToolbarItemsInMore"

    /// 默认值（存盘时按固定顺序落，便于人肉核对）
    static var defaultStorageValue: String {
        encode(defaultItemsInMore)
    }

    /// 解析存盘的值：逗号分隔的 rawValue；认不出的 id 直接丢掉
    static func itemsInMore(from raw: String) -> Set<ScreenshotToolbarItem> {
        Set(raw.split(separator: ",").compactMap { ScreenshotToolbarItem(rawValue: String($0)) })
    }

    /// 落盘：按固定顺序拼成逗号分隔的字符串
    static func encode(_ items: Set<ScreenshotToolbarItem>) -> String {
        ScreenshotToolbarItem.allCases
            .filter { items.contains($0) }
            .map(\.rawValue)
            .joined(separator: ",")
    }

    /// 当前生效的布局
    static var current: ScreenshotToolbarLayout {
        let raw = UserDefaults.standard.string(forKey: storageKey) ?? defaultStorageValue
        return ScreenshotToolbarLayout(itemsInMore: itemsInMore(from: raw))
    }

    func isInMore(_ item: ScreenshotToolbarItem) -> Bool {
        itemsInMore.contains(item)
    }

    func isOnToolbar(_ item: ScreenshotToolbarItem) -> Bool {
        !itemsInMore.contains(item)
    }

    /// 按分组给出摆在外面的项（保持固定顺序）
    func toolbarItems(in group: ScreenshotToolbarItem.Group) -> [ScreenshotToolbarItem] {
        ScreenshotToolbarItem.allCases.filter { $0.group == group && isOnToolbar($0) }
    }

    /// 收在「更多」里的项（保持固定顺序）
    var moreItems: [ScreenshotToolbarItem] {
        ScreenshotToolbarItem.allCases.filter { isInMore($0) }
    }
}
