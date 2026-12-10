import AppKit
import Testing
@testable import PasteMemo

/// 形状几何：退化矩形不能算出 NaN 坐标。
///
/// 回归：选中三角形/五边形/六边形/星形/气泡后按下鼠标，App 直接闪退。
/// 崩溃报告（~/Library/Logs/DiagnosticReports/PasteMemo-*.ips）里是
/// `-[NSBezierPath(NSBezierPathDevicePrimitives) _deviceMoveToPoint:]` 抛
/// `NSGenericException: NaN point value`。
///
/// 原因：按下鼠标时草稿标注的起点等于终点 → 矩形 0×0 → CGRect.insetBy 把宽高
/// inset 成负数后返回 null rect（原点 Inf）→ 顶点算成 NaN。
@Suite("Shape geometry")
struct ShapeGeometryTests {

    /// 旧算法：先 insetBy 再除以 (radius*2) 换算——保留在测试里当基准
    private func legacyPoints(w: CGFloat, h: CGFloat, stroke: CGFloat, sides: Int) -> [CGPoint] {
        let inset = CGRect(x: 0, y: 0, width: w, height: h).insetBy(dx: stroke / 2, dy: stroke / 2)
        let radius = min(inset.width, inset.height) / 2
        let scaleX = inset.width / (radius * 2)
        let scaleY = inset.height / (radius * 2)
        return (0..<sides).map { i in
            let angle = -Double.pi / 2 + Double(i) * (2 * .pi / Double(sides))
            return CGPoint(
                x: inset.midX + cos(angle) * radius * scaleX,
                y: inset.midY + sin(angle) * radius * scaleY
            )
        }
    }

    @Test("退化矩形不产生任何顶点（也就不会有 NaN）")
    func degenerateRectsProduceNoPoints() {
        // 负宽高不会真的存在：CGRect 初始化时就标准化了（-10×20 存成 10×20）
        #expect(CGRect(x: 0, y: 0, width: -10, height: 20).width == 10)
        let degenerate: [(CGFloat, CGFloat)] = [(0, 0), (0, 50), (50, 0)]
        for (w, h) in degenerate {
            let polygon = ShapeGeometry.polygonPoints(in: CGRect(x: 0, y: 0, width: w, height: h), sides: 3)
            let star = ShapeGeometry.starPoints(in: CGRect(x: 0, y: 0, width: w, height: h))
            #expect(polygon.isEmpty, "\(w)×\(h) 的多边形顶点不该存在")
            #expect(star.isEmpty, "\(w)×\(h) 的星形顶点不该存在")
        }
    }

    @Test("正常矩形的顶点全部有限")
    func normalRectsProduceFinitePoints() {
        for sides in 3...6 {
            let points = ShapeGeometry.polygonPoints(
                in: CGRect(x: 10, y: 20, width: 100, height: 60), sides: sides
            )
            #expect(points.count == sides)
            #expect(points.allSatisfy { $0.x.isFinite && $0.y.isFinite })
        }
        let star = ShapeGeometry.starPoints(in: CGRect(x: 0, y: 0, width: 80, height: 80))
        #expect(star.count == 10)
        #expect(star.allSatisfy { $0.x.isFinite && $0.y.isFinite })
    }

    @Test("内缩后非正就返回 nil（而不是 null rect 的 Inf 原点）")
    func insetRejectsDegenerate() {
        #expect(ShapeGeometry.inset(CGRect(x: 0, y: 0, width: 0, height: 0), by: 1.5) == nil)
        #expect(ShapeGeometry.inset(CGRect(x: 0, y: 0, width: 2, height: 40), by: 1.5) == nil)
        #expect(ShapeGeometry.inset(CGRect(x: 0, y: 0, width: 40, height: 2), by: 1.5) == nil)
        // 正常矩形：和 CGRect.insetBy 一致
        let rect = CGRect(x: 10, y: 20, width: 100, height: 60)
        let expected = rect.insetBy(dx: 1.5, dy: 1.5)
        let actual = ShapeGeometry.inset(rect, by: 1.5)
        #expect(actual == expected)
    }

    @Test("顶点位置与旧算法一致（形状外观不能变）")
    func matchesLegacyGeometry() {
        for (w, h, sides, stroke) in [(CGFloat(100), CGFloat(60), 3, CGFloat(3)),
                                       (80, 80, 5, 3), (200, 120, 6, 3), (37, 91, 3, 2.4)] {
            let inset = ShapeGeometry.inset(CGRect(x: 0, y: 0, width: w, height: h), by: stroke / 2)!
            let legacy = legacyPoints(w: w, h: h, stroke: stroke, sides: sides)
            let current = ShapeGeometry.polygonPoints(in: inset, sides: sides)
            #expect(current.count == legacy.count)
            for (old, new) in zip(legacy, current) {
                #expect(abs(old.x - new.x) < 1e-9)
                #expect(abs(old.y - new.y) < 1e-9)
            }
        }
    }
}
