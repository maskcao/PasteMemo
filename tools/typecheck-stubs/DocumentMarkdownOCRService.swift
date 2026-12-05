// 类型检查桩：仅供 tools/local-typecheck.sh 使用。
// 真实实现是 Sources/Engine/DocumentMarkdownOCRService.swift，但它用的是 macOS 26 SDK 的
// Vision 新接口（RecognizeDocumentsRequest / DocumentObservation），本地 SDK（15.5）里没有，
// 整个文件类型检查不过。此桩只补齐被检文件（ImageOCRService）实际用到的两个入口，
// 不代表真实实现——真实定义以 Sources/Engine/DocumentMarkdownOCRService.swift 为准。
import Foundation

struct DocumentMarkdownOCRService {
    func recognizeMarkdown(imageData: Data, appLanguage: String) async throws -> String { "" }
    func recognizeMarkdown(fileURL: URL, appLanguage: String) async throws -> String { "" }
}
