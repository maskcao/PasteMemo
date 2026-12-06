import SwiftUI

/// 「设置 → 截图」里的「工具栏功能」分区：决定每个功能是直接摆在截图工具条上，
/// 还是收进「更多」菜单。
///
/// 单独成文件（而不是塞在 SettingsView.swift 里）：这样它只依赖布局模型，
/// 本地类型检查能覆盖到——SettingsView.swift 依赖整个应用，单独检查不了。
struct ScreenshotToolbarSettingsSection: View {
    /// 收进截图「更多」菜单的功能项（逗号分隔的 id）
    @AppStorage(ScreenshotToolbarLayout.storageKey) private var itemsInMore = ScreenshotToolbarLayout.defaultStorageValue

    /// 功能项的摆放位置
    private enum Placement: String {
        case toolbar
        case more
    }

    /// 某项摆在工具条上还是收在「更多」里
    private func placementBinding(_ item: ScreenshotToolbarItem) -> Binding<Placement> {
        Binding(
            get: {
                ScreenshotToolbarLayout.itemsInMore(from: itemsInMore).contains(item)
                    ? .more : .toolbar
            },
            set: { placement in
                var items = ScreenshotToolbarLayout.itemsInMore(from: itemsInMore)
                if placement == .more {
                    items.insert(item)
                } else {
                    items.remove(item)
                }
                // 按固定顺序落盘，便于人肉核对 defaults
                itemsInMore = ScreenshotToolbarLayout.encode(items)
            }
        )
    }

    var body: some View {
        Section {
            ForEach(ScreenshotToolbarItem.allCases) { item in
                HStack {
                    Text(L10n.tr(item.titleKey))
                    Spacer(minLength: 12)
                    Picker("", selection: placementBinding(item)) {
                        Text(L10n.tr("settings.screenshot.toolbar.place")).tag(Placement.toolbar)
                        Text(L10n.tr("editor.more")).tag(Placement.more)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 180)
                }
            }
        } header: {
            Text(L10n.tr("settings.screenshot.toolbar"))
        } footer: {
            Text(L10n.tr("settings.screenshot.toolbar.hint"))
        }
    }
}
