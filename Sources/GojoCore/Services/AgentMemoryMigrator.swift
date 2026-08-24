import Foundation

/// 记忆转载进度。单位 = 一个 Claude 项目目录或一个 Codex 会话文件。
public struct AgentMigrationProgress: Sendable, Equatable {
    public let completed: Int
    public let total: Int

    public init(completed: Int, total: Int) {
        self.completed = completed; self.total = total
    }

    /// 0…1；total 为 0 时返回 1（无单位即视为完成）。
    public var fraction: Double {
        total > 0 ? Double(completed) / Double(total) : 1
    }
}

/// 记忆转载器：把 agent 挂在旧 cwd 下的记忆/会话迁到新 cwd。
/// 每个 agent 一个实现，适配其存储模式——Claude 按编码路径建目录（搬运目录），
/// Codex 把 cwd 写死在会话 jsonl 里（重写内容）。
public protocol AgentMemoryMigrator: Sendable {
    var kind: AgentKind { get }
    /// dry-run 计数，供重命名前 UI 提示。
    func plan(_ moves: [(old: URL, new: URL)]) -> AgentMigrationPlan
    /// 进度单位数（进度条分母）：Claude = 待迁移目录数，Codex = 命中会话文件数。
    func unitCount(_ moves: [(old: URL, new: URL)]) -> Int
    /// 幂等执行：旧内容不存在或已迁过 = 跳过；失败逐项报告，不中断其余项。
    /// 每处理完一个单位回调一次（含失败，进度不卡死）。
    func migrate(_ moves: [(old: URL, new: URL)],
                 onUnitComplete: (@Sendable () -> Void)?) -> [AgentMigrationItemResult]
    /// 丢弃流程内缓存（如 Codex 的会话扫描结果）。新流程入口调用，
    /// 保证统计/迁移基于当下磁盘状态而非上一流程的快照。
    func invalidateCaches()
}

public extension AgentMemoryMigrator {
    /// 无进度回调的便捷重载。
    func migrate(_ moves: [(old: URL, new: URL)]) -> [AgentMigrationItemResult] {
        migrate(moves, onUnitComplete: nil)
    }

    /// 无状态迁移器（如 Claude，每次现查磁盘）无需失效。
    func invalidateCaches() {}
}

// MARK: - Claude（目录搬运）

/// Claude 的用户级记忆在 `~/.claude/projects/<编码路径>/`，路径变了目录名就变。
/// 迁移 = 把旧编码目录搬到新编码目录名下；目标已存在时逐文件合并，
/// `memory/*.md` 冲突绝不覆盖——旧的改名 `.migrated.md` 保双份
/// （Gojo 不理解记忆内容语义，只做无损搬运）。
/// - Note: `@unchecked`：FileManager 单例本身线程安全但未标 Sendable，
///   与 `AgentMemoryReader` 同一处理。
public struct ClaudeMemoryMigrator: @unchecked Sendable, AgentMemoryMigrator {
    public let kind: AgentKind = .claude
    private let home: URL
    private let fm = FileManager.default

    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.home = home
    }

    private func projectDir(for path: String) -> URL {
        home.appendingPathComponent(".claude/projects", isDirectory: true)
            .appendingPathComponent(AgentMemoryReader.claudeProjectDirName(for: path),
                                    isDirectory: true)
    }

    public func plan(_ moves: [(old: URL, new: URL)]) -> AgentMigrationPlan {
        var docs = 0, sessions = 0
        var safeDocs = 0, safeSessions = 0
        for (old, new) in moves where old.path != new.path {
            let dir = projectDir(for: old.path)
            if fm.fileExists(atPath: dir.path) {
                let c = counts(in: dir)
                docs += c.docs; sessions += c.sessions
            }
            // 软链成员：agent 以 getcwd() 物理路径建目录，真实路径的记忆
            // 不随空间改名变化——计入 unaffected 供 UI 说明，不参与迁移。
            let resolved = old.resolvingSymlinksInPath().path
            if resolved != old.path {
                let realDir = projectDir(for: resolved)
                if fm.fileExists(atPath: realDir.path) {
                    let c = counts(in: realDir)
                    safeDocs += c.docs; safeSessions += c.sessions
                }
            }
        }
        return AgentMigrationPlan(memoryDocs: docs, sessions: sessions,
                                  unaffectedDocs: safeDocs,
                                  unaffectedSessions: safeSessions)
    }

    /// 记忆文档在 memory/ 子目录；会话 jsonl 在顶层。
    private func counts(in dir: URL) -> (docs: Int, sessions: Int) {
        let items = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        let sessions = items.filter { $0.pathExtension.lowercased() == "jsonl" }.count
        let memoryDir = dir.appendingPathComponent("memory", isDirectory: true)
        let mdFiles = (try? fm.contentsOfDirectory(at: memoryDir, includingPropertiesForKeys: nil)) ?? []
        return (mdFiles.filter { $0.pathExtension.lowercased() == "md" }.count, sessions)
    }

    public func unitCount(_ moves: [(old: URL, new: URL)]) -> Int {
        moves.reduce(0) { count, move in
            move.old.path == move.new.path ? count
                : count + (fm.fileExists(atPath: projectDir(for: move.old.path).path) ? 1 : 0)
        }
    }

    public func migrate(_ moves: [(old: URL, new: URL)],
                        onUnitComplete: (@Sendable () -> Void)?) -> [AgentMigrationItemResult] {
        var results: [AgentMigrationItemResult] = []
        for (old, new) in moves where old.path != new.path {
            let oldDir = projectDir(for: old.path)
            let newDir = projectDir(for: new.path)
            guard fm.fileExists(atPath: oldDir.path) else { continue }
            do {
                if fm.fileExists(atPath: newDir.path) {
                    try mergeContents(of: oldDir, into: newDir, results: &results)
                } else {
                    try fm.moveItem(at: oldDir, to: newDir)
                }
            } catch {
                results.append(AgentMigrationItemResult(
                    kind: .claude, description: oldDir.lastPathComponent,
                    error: error.localizedDescription))
            }
            onUnitComplete?()
        }
        return results
    }

    /// 目标目录已存在（用户曾在同路径用过 Claude）：逐项合并，子目录递归。
    private func mergeContents(of oldDir: URL, into newDir: URL,
                               results: inout [AgentMigrationItemResult]) throws {
        let items = try fm.contentsOfDirectory(at: oldDir, includingPropertiesForKeys: nil)
        for item in items {
            let dest = newDir.appendingPathComponent(item.lastPathComponent)
            var destIsDir: ObjCBool = false
            let destExists = fm.fileExists(atPath: dest.path, isDirectory: &destIsDir)
            let itemIsDir = (try? item.resourceValues(
                forKeys: [.isDirectoryKey]))?.isDirectory == true
            if !destExists {
                try fm.moveItem(at: item, to: dest)
            } else if destIsDir.boolValue && itemIsDir {
                // 子目录（如 memory/）撞名：递归合并内容。
                try mergeContents(of: item, into: dest, results: &results)
            } else if item.pathExtension.lowercased() == "md" {
                // 记忆文档冲突：旧的改名保双份，绝不覆盖目标版本。
                let renamed = uniqueMigratedSibling(of: dest)
                try fm.moveItem(at: item, to: renamed)
            } else {
                // 会话 jsonl 是 UUID 文件名，撞名几乎不可能；真撞了保留目标版本
                // （目标已含该会话，无损），静默跳过不进失败清单——重试也无解。
            }
        }
        // 旧目录搬空后清掉，避免 ~/.claude/projects 下残留失联目录迷惑用户。
        let left = (try? fm.contentsOfDirectory(at: oldDir, includingPropertiesForKeys: nil)) ?? []
        if left.isEmpty { try? fm.removeItem(at: oldDir) }
    }

    /// foo.md → foo.migrated.md；已存在则 foo.migrated-2.md 依次顺延。
    private func uniqueMigratedSibling(of dest: URL) -> URL {
        let name = dest.lastPathComponent as NSString
        let base = name.deletingPathExtension
        let ext = name.pathExtension
        func join(_ tag: String) -> String {
            ext.isEmpty ? "\(base).\(tag)" : "\(base).\(tag).\(ext)"
        }
        var candidate = newDirSibling(dest, join("migrated"))
        var i = 2
        while fm.fileExists(atPath: candidate.path) {
            candidate = newDirSibling(dest, join("migrated-\(i)"))
            i += 1
        }
        return candidate
    }

    private func newDirSibling(_ dest: URL, _ fileName: String) -> URL {
        dest.deletingLastPathComponent().appendingPathComponent(fileName)
    }
}

// MARK: - Codex（内容重写）

/// Codex 的会话在 `~/.codex/sessions/**/*.jsonl`，cwd 写死在每行的
/// `payload.cwd`（session_meta / turn_context 等）。迁移 = 逐行 JSON 解析并
/// 替换旧 cwd 为新 cwd；未修改行保留原始字节，有替换才原子写回（幂等）。
///
/// 引用类型 + 扫描缓存：判归属必须全量读会话首行（重度用户数千文件，
/// 每文件开句柄读 64KB），而一次导入流程要按项目反复统计（批量 dry-run
/// 逐项 plan、migrate 前算进度分母）——缓存把 N 次全量扫描并为一次。
/// 会话是静态历史数据，流程（秒级）内新增会话不入缓存，可接受。
/// - Note: `@unchecked`：缓存仅在调用方的串行队列上访问（与
///   `AgentMemoryReader` 对 FileManager 的处理同理）。
public final class CodexMemoryMigrator: @unchecked Sendable, AgentMemoryMigrator {
    public let kind: AgentKind = .codex
    private let home: URL
    private let fm = FileManager.default
    /// 超大文件放弃重写并报告（极端会话；防一次性读入撑爆内存）。
    private let maxRewriteBytes = 128 * 1024 * 1024
    /// 全量扫描缓存：文件 → 首行 cwd。nil = 尚未扫描。
    private var scanCache: [(file: URL, cwd: String?)]?

    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.home = home
    }

    private var sessionsRoot: URL {
        home.appendingPathComponent(".codex/sessions", isDirectory: true)
    }

    /// 全量扫描一遍（文件枚举 + 首行 cwd 解析），之后走缓存。
    /// invalidateCaches 由流程入口调用（见协议注释）。
    public func invalidateCaches() {
        scanCache = nil
    }

    private func scannedSessions() -> [(file: URL, cwd: String?)] {
        if let scanCache { return scanCache }
        let start = Date()
        GojoLog.info("Codex 会话全量扫描开始：\(sessionsRoot.path)")
        let scan = sessionFiles().map { ($0, firstSessionCWD(of: $0)) }
        scanCache = scan
        GojoLog.info("Codex 会话扫描完成：\(scan.count) 个文件，耗时 \(Int(Date().timeIntervalSince(start) * 1000))ms（本次流程内复用缓存）")
        return scan
    }

    public func plan(_ moves: [(old: URL, new: URL)]) -> AgentMigrationPlan {
        let map = Self.pathMap(moves)
        let resolved = Self.resolvedPathSet(moves)
        guard !map.isEmpty || !resolved.isEmpty else { return .empty }
        var sessions = 0
        var unaffected = 0
        for (_, cwd) in scannedSessions() {
            guard let cwd else { continue }
            if map[cwd] != nil {
                sessions += 1
            } else if resolved.contains(cwd) {
                // cwd 是软链成员的物理路径：不随空间改名变化，无需转载。
                unaffected += 1
            }
        }
        return AgentMigrationPlan(sessions: sessions, unaffectedSessions: unaffected)
    }

    public func unitCount(_ moves: [(old: URL, new: URL)]) -> Int {
        plan(moves).sessions
    }

    public func migrate(_ moves: [(old: URL, new: URL)],
                        onUnitComplete: (@Sendable () -> Void)?) -> [AgentMigrationItemResult] {
        let map = Self.pathMap(moves)
        guard !map.isEmpty else { return [] }
        var results: [AgentMigrationItemResult] = []
        for (file, cwd) in scannedSessions() {
            guard let cwd, let newCWD = map[cwd] else { continue }
            do {
                _ = try rewriteSessionFile(file, from: cwd, to: newCWD)
            } catch {
                results.append(AgentMigrationItemResult(
                    kind: .codex, description: file.lastPathComponent,
                    error: error.localizedDescription))
            }
            onUnitComplete?()
        }
        return results
    }

    private func sessionFiles() -> [URL] {
        let en = fm.enumerator(at: sessionsRoot, includingPropertiesForKeys: nil,
                               errorHandler: { _, _ in true })   // 坏链接/无权限的子树跳过不中断
        guard let en else { return [] }
        return (en.compactMap { $0 as? URL })
            .filter { $0.pathExtension.lowercased() == "jsonl" }
    }

    static func pathMap(_ moves: [(old: URL, new: URL)]) -> [String: String] {
        var map: [String: String] = [:]
        for (old, new) in moves where old.path != new.path { map[old.path] = new.path }
        return map
    }

    /// 软链成员的物理路径集合（与原始路径相同的变体不算），仅用于 plan 说明，
    /// 绝不进入 migrate 的改写表——真实路径的会话属于公共库项目本身。
    static func resolvedPathSet(_ moves: [(old: URL, new: URL)]) -> Set<String> {
        var set = Set<String>()
        for (old, new) in moves where old.path != new.path {
            let resolved = old.resolvingSymlinksInPath().path
            if resolved != old.path { set.insert(resolved) }
        }
        return set
    }

    /// 只读首行 session_meta 的 cwd（判归属足够；Codex 恒首行）。
    private func firstSessionCWD(of file: URL) -> String? {
        CodexSessionFile.firstSessionCWD(of: file)
    }

    /// 返回替换行数；0 = 无需改动（已迁过），不写回。
    private func rewriteSessionFile(_ file: URL, from oldCWD: String,
                                    to newCWD: String) throws -> Int {
        let size = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard size <= maxRewriteBytes else {
            throw CocoaError(.fileReadTooLarge, userInfo: [
                NSLocalizedDescriptionKey: "会话文件超过 \(maxRewriteBytes / 1024 / 1024)MB，跳过重写"])
        }
        let original = try String(contentsOf: file, encoding: .utf8)
        let hadTrailingNewline = original.hasSuffix("\n")
        var out = String()
        out.reserveCapacity(original.utf8.count)
        var replaced = 0
        for line in original.split(separator: "\n", omittingEmptySubsequences: false) {
            if let rewritten = Self.rewriteLine(String(line), from: oldCWD, to: newCWD) {
                out += rewritten
                replaced += 1
            } else {
                out += line
            }
            out += "\n"
        }
        if !hadTrailingNewline, out.hasSuffix("\n") { out.removeLast() }
        guard replaced > 0 else { return 0 }
        try out.write(to: file, atomically: true, encoding: .utf8)
        return replaced
    }

    /// 替换单行 `payload.cwd`；非匹配行返回 nil（保留原字节）。
    private static func rewriteLine(_ line: String, from oldCWD: String,
                                    to newCWD: String) -> String? {
        guard let obj = jsonObject(line) else { return nil }
        guard var payload = obj["payload"] as? [String: Any],
              payload["cwd"] as? String == oldCWD else { return nil }
        payload["cwd"] = newCWD
        var new = obj
        new["payload"] = payload
        guard let data = try? JSONSerialization.data(
            withJSONObject: new, options: [.sortedKeys, .withoutEscapingSlashes]),
              let text = String(data: data, encoding: .utf8) else { return nil }
        return text
    }

    private static func jsonObject(_ line: String) -> [String: Any]? {
        CodexSessionFile.jsonObject(line)
    }
}

// MARK: - Codex 会话文件最小读取

/// 判定会话归属只需首行 session_meta 的 cwd（Codex 恒首行）。
/// 转载器与总览读取共用。
enum CodexSessionFile {
    static func firstSessionCWD(of file: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        let data = handle.readData(ofLength: 64 * 1024)
        guard let nl = data.firstIndex(of: 0x0A) else { return nil }
        let line = String(decoding: data[data.startIndex..<nl], as: UTF8.self)
        guard let obj = jsonObject(line),
              obj["type"] as? String == "session_meta",
              let payload = obj["payload"] as? [String: Any] else { return nil }
        return payload["cwd"] as? String
    }

    static func jsonObject(_ line: String) -> [String: Any]? {
        guard let data = line.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }
        return obj
    }
}

// MARK: - 门面

/// 聚合各 agent 转载器的门面，并负责计算受影响的路径对。
public struct AgentMemoryMigrationService: @unchecked Sendable {
    private let migrators: [any AgentMemoryMigrator]

    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.migrators = [ClaudeMemoryMigrator(home: home), CodexMemoryMigrator(home: home)]
    }

    public func plan(_ moves: [(old: URL, new: URL)]) -> [AgentKind: AgentMigrationPlan] {
        var out: [AgentKind: AgentMigrationPlan] = [:]
        for migrator in migrators { out[migrator.kind] = migrator.plan(moves) }
        return out
    }

    public func invalidateCaches() {
        for migrator in migrators { migrator.invalidateCaches() }
    }

    /// 聚合执行：分母 = 各 agent 单位数之和，每完成一个单位回调一次递增后的进度。
    public func migrate(_ moves: [(old: URL, new: URL)],
                        onProgress: (@Sendable (AgentMigrationProgress) -> Void)? = nil)
        -> [AgentMigrationItemResult] {
        let total = migrators.reduce(0) { $0 + $1.unitCount(moves) }
        onProgress?(AgentMigrationProgress(completed: 0, total: total))
        guard let onProgress else { return migrators.flatMap { $0.migrate(moves) } }
        // @Sendable 闭包不能捕获可变局部量，用锁保护的计数器。
        let counter = ProgressCounter()
        var results: [AgentMigrationItemResult] = []
        for migrator in migrators {
            let partial = migrator.migrate(moves, onUnitComplete: {
                onProgress(AgentMigrationProgress(completed: counter.increment(), total: total))
            })
            results.append(contentsOf: partial)
        }
        return results
    }

    /// 迁移全程在调用方线程同步执行；计数器仅防极小窗口内的并发读。
    private final class ProgressCounter: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0
        func increment() -> Int {
            lock.lock(); defer { lock.unlock() }
            value += 1
            return value
        }
    }

    /// 受影响路径对 = 空间根本身 + 每个直接子项（.gojo 除外），全用原始路径：
    /// 软链成员的解析目标（公共库真实路径）不变无需迁移，挂在软链路径下的
    /// 记忆由原始路径变体覆盖。子项列表取仍存在的那一侧（重命名后重试时旧侧已消失）。
    public static func affectedMoves(oldSpace: URL, newSpace: URL) -> [(old: URL, new: URL)] {
        let fm = FileManager.default
        let base = fm.fileExists(atPath: oldSpace.path) ? oldSpace : newSpace
        let children = ((try? fm.contentsOfDirectory(
            at: base, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? [])
            .map { $0.lastPathComponent }
            .filter { $0 != ".gojo" }
        return [(oldSpace, newSpace)]
            + children.map { (oldSpace.appendingPathComponent($0),
                              newSpace.appendingPathComponent($0)) }
    }
}
