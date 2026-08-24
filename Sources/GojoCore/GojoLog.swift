import Foundation

/// 轻量日志：stdout（终端/Xcode 控制台）+ 文件（~/Library/Logs/Gojo/app.log）
/// 双写，供导入/迁移等长流程打点定位耗时与卡点。文件写失败静默降级。
/// 跨平台（macOS/Linux）。
public enum GojoLog {
    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SSS"
        return f
    }()

    /// DateFormatter 非线程安全且这里静态共享——调用方不保证同队列，串行化。
    private static let lock = NSLock()

    private static let fileURL: URL = FileManager.default
        .homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/Gojo/app.log")

    public static func info(_ message: String) {
        lock.lock()
        defer { lock.unlock() }
        let line = "[Gojo \(formatter.string(from: Date()))] \(message)"
        print(line)
        writeToFile(line)
    }

    private static func writeToFile(_ line: String) {
        let fm = FileManager.default
        let url = fileURL
        do {
            try fm.createDirectory(at: url.deletingLastPathComponent(),
                                   withIntermediateDirectories: true)
            let data = (line + "\n").data(using: .utf8)!
            if fm.fileExists(atPath: url.path) {
                let handle = try FileHandle(forWritingTo: url)
                defer { try? handle.close() }
                _ = try handle.seekToEnd()
                try handle.write(contentsOf: data)
            } else {
                try data.write(to: url, options: .atomic)
            }
        } catch {
            // 日志落盘失败不影响功能，仅 stdout。
        }
    }

    /// 打点一段同步工作的耗时（毫秒）。
    public static func duration<T>(_ label: String, _ work: () throws -> T) rethrows -> T {
        let start = Date()
        let result = try work()
        info("\(label) 耗时 \(Int(Date().timeIntervalSince(start) * 1000))ms")
        return result
    }
}
