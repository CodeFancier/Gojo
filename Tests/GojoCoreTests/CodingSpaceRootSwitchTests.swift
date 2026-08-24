import XCTest
@testable import GojoCore

/// 编码空间根目录切换（换根搬运 + 记忆转载）的测试。
/// 记忆侧用可注入的临时 home，不碰真实的 ~/.claude 与 ~/.codex。
final class CodingSpaceRootSwitchTests: XCTestCase {
    private let fm = FileManager.default

    private var sandbox: URL!
    private var oldRoot: URL!
    private var newRoot: URL!
    private var home: URL!
    private var store: ConfigStore!
    private var switcher: CodingSpaceRootSwitcher!

    /// 建登记：alpha / beta 在旧根下，outside 在旧根外，ghost 已失联（磁盘不存在）。
    /// Linux corelibs 的 XCTest 无 `setUp() throws` 可覆写，沿用逐用例调 fixture 的仓库模式。
    private func setUpFixture() throws {
        let s = try TestSupport.makeTempDir()
        sandbox = s
        oldRoot = s.appendingPathComponent("old-root", isDirectory: true)
        newRoot = s.appendingPathComponent("new-root", isDirectory: true)
        home = try TestSupport.makeTempDir()
        store = ConfigStore(baseDirectory: try TestSupport.makeTempDir())
        switcher = CodingSpaceRootSwitcher(configStore: store, home: home)

        try fm.createDirectory(
            at: oldRoot.appendingPathComponent("alpha", isDirectory: true),
            withIntermediateDirectories: true)
        try fm.createDirectory(
            at: oldRoot.appendingPathComponent("beta", isDirectory: true),
            withIntermediateDirectories: true)
        try fm.createDirectory(
            at: s.appendingPathComponent("outside-space", isDirectory: true),
            withIntermediateDirectories: true)
        try fm.createDirectory(at: newRoot, withIntermediateDirectories: true)

        var index = store.loadIndex()
        index.codingSpaceRootPath = oldRoot.path
        index.codingSpacePaths = [
            oldRoot.appendingPathComponent("alpha").path,
            oldRoot.appendingPathComponent("beta").path,
            s.appendingPathComponent("outside-space").path,
            oldRoot.appendingPathComponent("ghost").path,
        ]
        try store.saveIndex(index)
    }

    private func registeredPaths() -> Set<String> {
        Set(store.loadIndex().codingSpacePaths)
    }

    private func claudeDir(_ home: URL, for path: String) -> URL {
        home.appendingPathComponent(".claude/projects", isDirectory: true)
            .appendingPathComponent(AgentMemoryReader.claudeProjectDirName(for: path),
                                    isDirectory: true)
    }

    private func makeClaudeMemory(_ home: URL, projectPath: String,
                                  docs: [String: String] = ["a.md": "# a"]) throws {
        let memory = claudeDir(home, for: projectPath)
            .appendingPathComponent("memory", isDirectory: true)
        try fm.createDirectory(at: memory, withIntermediateDirectories: true)
        for (name, content) in docs {
            try content.write(to: memory.appendingPathComponent(name),
                              atomically: true, encoding: .utf8)
        }
    }

    @discardableResult
    private func makeCodexSession(_ home: URL, id: String, cwd: String) throws -> URL {
        let dir = home.appendingPathComponent(".codex/sessions/2026/08/24", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("rollout-\(id).jsonl")
        try """
        {"type":"session_meta","payload":{"id":"\(id)","cwd":"\(cwd)"}}
        {"type":"turn_context","payload":{"cwd":"\(cwd)","model":"gpt"}}
        """.write(to: file, atomically: true, encoding: .utf8)
        return file
    }

    // MARK: dry-run

    func testPlanClassifiesSpacesConflictsAndMissing() throws {
        try setUpFixture()
        // 新根下预建 beta，制造同名冲突。
        try? fm.createDirectory(at: newRoot.appendingPathComponent("beta", isDirectory: true),
                                withIntermediateDirectories: true)

        let plan = switcher.planSwitch(from: oldRoot, to: newRoot)

        XCTAssertEqual(plan.spaces.map(\.name), ["alpha"])
        XCTAssertEqual(plan.conflicts.map(\.name), ["beta"])
        XCTAssertEqual(plan.missing, ["ghost"])
        // 旧根外的登记空间与本次切换无关。
        XCTAssertFalse(plan.spaces.contains { $0.oldURL.path.contains("outside-space") })
    }

    func testPlanCountsAgentMemoryAcrossSpaces() throws {
        try setUpFixture()
        try makeClaudeMemory(home, projectPath: oldRoot.appendingPathComponent("alpha").path)
        try makeCodexSession(home, id: "s1", cwd: oldRoot.appendingPathComponent("beta").path)

        let plan = switcher.planSwitch(from: oldRoot, to: newRoot)

        XCTAssertEqual(plan.claude.memoryDocs, 1)
        XCTAssertEqual(plan.codex.sessions, 1)
        XCTAssertTrue(plan.hasAgentMemory)
    }

    // MARK: 执行

    func testSwitchMovesSpacesAndUpdatesRegistration() throws {
        try setUpFixture()
        let outcome = try switcher.switchRoot(from: oldRoot, to: newRoot,
                                              moveSpaces: true, migrateMemory: false)

        XCTAssertTrue(outcome.isComplete)
        XCTAssertEqual(outcome.moved.map(\.name), ["alpha", "beta"])
        // 文件夹搬到新根，旧根下不再存在。
        XCTAssertTrue(fm.fileExists(
            atPath: newRoot.appendingPathComponent("alpha").path))
        XCTAssertFalse(fm.fileExists(atPath: oldRoot.appendingPathComponent("alpha").path))
        // 登记跟随：两空间指新根，失联登记 ghost 也指新根，外部空间不动。
        let paths = registeredPaths()
        XCTAssertTrue(paths.contains(newRoot.appendingPathComponent("alpha").path))
        XCTAssertTrue(paths.contains(newRoot.appendingPathComponent("beta").path))
        XCTAssertTrue(paths.contains(newRoot.appendingPathComponent("ghost").path))
        XCTAssertTrue(paths.contains(sandbox.appendingPathComponent("outside-space").path))
        // 根目录切换。
        XCTAssertEqual(store.loadIndex().codingSpaceRootPath, newRoot.path)
    }

    func testSwitchWithConflictLeavesConflictingSpaceBehind() throws {
        try setUpFixture()
        try fm.createDirectory(at: newRoot.appendingPathComponent("beta", isDirectory: true),
                               withIntermediateDirectories: true)

        let outcome = try switcher.switchRoot(from: oldRoot, to: newRoot,
                                              moveSpaces: true, migrateMemory: false)

        XCTAssertEqual(outcome.moved.map(\.name), ["alpha"])
        XCTAssertEqual(outcome.moveFailures.map { $0.space.name }, ["beta"])
        // 冲突空间留在原处、登记不变。
        XCTAssertTrue(fm.fileExists(atPath: oldRoot.appendingPathComponent("beta").path))
        XCTAssertTrue(registeredPaths().contains(oldRoot.appendingPathComponent("beta").path))
        // 根目录仍切换（个别空间失败不拦用户主意图）。
        XCTAssertEqual(store.loadIndex().codingSpaceRootPath, newRoot.path)
    }

    func testSwitchWithoutMovingOnlyChangesRoot() throws {
        try setUpFixture()
        let outcome = try switcher.switchRoot(from: oldRoot, to: newRoot,
                                              moveSpaces: false, migrateMemory: true)

        XCTAssertTrue(outcome.isComplete)
        XCTAssertTrue(outcome.moved.isEmpty)
        // 磁盘与登记全都不动（含失联登记），只有默认落点变化。
        XCTAssertTrue(fm.fileExists(atPath: oldRoot.appendingPathComponent("alpha").path))
        XCTAssertTrue(registeredPaths().contains(oldRoot.appendingPathComponent("alpha").path))
        XCTAssertTrue(registeredPaths().contains(oldRoot.appendingPathComponent("ghost").path))
        XCTAssertEqual(store.loadIndex().codingSpaceRootPath, newRoot.path)
    }

    func testSwitchMigratesClaudeAndCodexMemory() throws {
        try setUpFixture()
        let alphaOld = oldRoot.appendingPathComponent("alpha")
        let alphaNew = newRoot.appendingPathComponent("alpha")
        try makeClaudeMemory(home, projectPath: alphaOld.path)
        let session = try makeCodexSession(home, id: "s1", cwd: alphaOld.path)

        let outcome = try switcher.switchRoot(from: oldRoot, to: newRoot,
                                              moveSpaces: true, migrateMemory: true)

        XCTAssertTrue(outcome.migrationFailures.isEmpty)
        // Claude：旧编码目录搬到新路径名下。
        XCTAssertTrue(fm.fileExists(
            atPath: claudeDir(home, for: alphaNew.path)
                .appendingPathComponent("memory/a.md").path))
        XCTAssertFalse(fm.fileExists(atPath: claudeDir(home, for: alphaOld.path).path))
        // Codex：会话文件里的 cwd 重写为新路径。
        let text = try String(contentsOf: session, encoding: .utf8)
        XCTAssertTrue(text.contains(alphaNew.path))
        XCTAssertFalse(text.contains("\"cwd\":\"\(alphaOld.path)\""))
    }

    func testSwitchMigrateDisabledKeepsMemoryInPlace() throws {
        try setUpFixture()
        let alphaOld = oldRoot.appendingPathComponent("alpha")
        try makeClaudeMemory(home, projectPath: alphaOld.path)

        _ = try switcher.switchRoot(from: oldRoot, to: newRoot,
                                    moveSpaces: true, migrateMemory: false)

        XCTAssertTrue(fm.fileExists(
            atPath: claudeDir(home, for: alphaOld.path)
                .appendingPathComponent("memory/a.md").path))
        XCTAssertFalse(fm.fileExists(atPath: claudeDir(home, for: newRoot
            .appendingPathComponent("alpha").path).path))
    }

    // MARK: 重试

    func testRetryCompletesAfterConflictResolved() throws {
        try setUpFixture()
        try fm.createDirectory(at: newRoot.appendingPathComponent("beta", isDirectory: true),
                               withIntermediateDirectories: true)
        let outcome = try switcher.switchRoot(from: oldRoot, to: newRoot,
                                              moveSpaces: true, migrateMemory: false)
        XCTAssertFalse(outcome.isComplete)

        // 用户解决冲突（移走占位文件夹）后重试：beta 补搬，结果完整。
        try fm.removeItem(at: newRoot.appendingPathComponent("beta"))
        let retried = try switcher.retry(outcome)

        XCTAssertTrue(retried.isComplete)
        XCTAssertTrue(fm.fileExists(atPath: newRoot.appendingPathComponent("beta").path))
        XCTAssertTrue(registeredPaths().contains(newRoot.appendingPathComponent("beta").path))
        // 再次重试幂等：一切已就位，无新增失败。
        let again = try switcher.retry(retried)
        XCTAssertTrue(again.isComplete)
    }

    func testProgressReportsMovingThenMigrating() throws {
        try setUpFixture()
        let events = ProgressCollector()
        try switcher.switchRoot(from: oldRoot, to: newRoot,
                                moveSpaces: true, migrateMemory: false) {
            events.append($0)
        }

        let all = events.values
        XCTAssertEqual(all.first, .moving(completed: 0, total: 2))
        XCTAssertTrue(all.contains(.moving(completed: 2, total: 2)))
    }

    /// @Sendable 回调里的线程安全收集器。
    private final class ProgressCollector: @unchecked Sendable {
        private let lock = NSLock()
        private var items: [RootSwitchProgress] = []
        func append(_ item: RootSwitchProgress) {
            lock.lock(); defer { lock.unlock() }
            items.append(item)
        }
        var values: [RootSwitchProgress] {
            lock.lock(); defer { lock.unlock() }
            return items
        }
    }
}
