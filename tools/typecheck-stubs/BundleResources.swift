// 类型检查桩：仅供 tools/local-typecheck.sh 使用。
// SPM 构建时会为资源包生成 Bundle.pasteMemoResources 访问器，本地直接调 swiftc 没有。
// 必须用桩补齐、不能靠过滤报错：一个文件报错后编译器会跳过同批次里其后的所有文件，
// 过滤掉这个"已知误报"再判 OK，实际只检查了排在最前面的那个文件。
import Foundation

extension Bundle {
    static var pasteMemoResources: Bundle { Bundle.main }
}
