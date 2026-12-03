// 类型检查桩：仅供 tools/local-typecheck.sh 使用。
// 真实模型是 Sources/Models/ClipItem.swift，但本地开源工具链找不到 SwiftData 的
// @Model 宏插件（SwiftDataMacros），整个文件类型检查不过。此桩只补齐被检文件
// 实际用到的最小成员，不代表模型的完整定义——真实定义以 Sources/Models/ClipItem.swift 为准。
import Foundation

final class ClipItem {
    var imageData: Data?
}
