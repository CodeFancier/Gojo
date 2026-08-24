import Foundation

/// 轻量日志：带时间戳输出到 stdout（终端或 Xcode 控制台可见），
/// 供导入/迁移等长流程打点定位耗时与卡点。跨平台（macOS/Linux）。
public enum GojoLog {
    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SSS"
        return f
    }()

    public static func info(_ message: String) {
        print("[Gojo \(formatter.string(from: Date()))] \(message)")
    }

    /// 打点一段同步工作的耗时（毫秒）。
    public static func duration<T>(_ label: String, _ work: () throws -> T) rethrows -> T {
        let start = Date()
        let result = try work()
        info("\(label) 耗时 \(Int(Date().timeIntervalSince(start) * 1000))ms")
        return result
    }
}
