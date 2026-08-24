import XCTest
@testable import GojoCore

/// 外部项目批量导入（搬进根目录成新编码空间 + 记忆转载）的测试。
/// 记忆侧用可注入的临时 home，不碰真实的 ~/.claude 与 ~/.codex。
final class ExternalProjectImportTests: XCTestCase {
    private let fm = FileManager.default

    private var sandbox: URL!
    private var root: URL!
    private var external: URL!
    private var home: URL!
    private var store: ConfigStore!
    private var manager: WorkspaceManager!
    /// 记忆相关用例直接用编排器（注入临时 home）；门面只做登记与扫描验证。
    private var importer: ExternalProjectImporter!

    /// 登记：公共空间 public/、已有编码空间 spaces/space-a；根目录 root/；
    /// 外部项目在 sandbox/external 下。
    private func setUpFixture() throws {
        let s = try TestSupport.makeTempDir()
        sandbox = s
        root = s.appendingPathComponent("root", isDirectory: true)
        external = s.appendingPathComponent("external", isDirectory: true)
        home = try TestSupport.makeTempDir()
        store = ConfigStore(baseDirectory: try TestSupport.makeTempDir())
        manager = WorkspaceManager(configStore: store)
        importer = ExternalProjectImporter(configStore: store, home: home)

        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        try fm.createDirectory(at: external, withIntermediateDirectories: true)
        var index = store.loadIndex()
        index.publicSpacePath = s.appendingPathComponent("public").path
        index.codingSpacePaths = [s.appendingPathComponent("spaces/space-a").path]
        try store.saveIndex(index)
    }

    /// 外部 Git 项目（git init + 一次提交，够 .git 检测）。
    @discardableResult
    private func makeExternalGitProject(named name: String) throws -> URL {
        try TestSupport.makeLocalGitRepo(named: name, in: external)
    }

    /// 外部非 Git 项目（普通目录 + 文件）。
    @discardableResult
    private func makeExternalPlainProject(named name: String) throws -> URL {
        let dir = external.appendingPathComponent(name, isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        try "note".write(to: dir.appendingPathComponent("notes.md"),
                         atomically: true, encoding: .utf8)
        return dir
    }

    private func claudeDir(_ home: URL, for path: String) -> URL {
        home.appendingPathComponent(".claude/projects", isDirectory: true)
            .appendingPathComponent(AgentMemoryReader.claudeProjectDirName(for: path),
                                    isDirectory: true)
    }

    private func makeClaudeMemory(_ home: URL, projectPath: String) throws {
        let memory = claudeDir(home, for: projectPath)
            .appendingPathComponent("memory", isDirectory: true)
        try fm.createDirectory(at: memory, withIntermediateDirectories: true)
        try "# a".write(to: memory.appendingPathComponent("a.md"),
                        atomically: true, encoding: .utf8)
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

    /// 单项目计划便捷入口。
    private func planOne(_ source: URL) throws -> ExternalProjectImportPlan {
        try importer.planImports(of: [source], underRoot: root).first!
    }

    // MARK: dry-run 校验

    func testPlanRejectsUnsafeSources() throws {
        try setUpFixture()
        let rootURL: URL = root
        let publicRepo = sandbox.appendingPathComponent("public/lib", isDirectory: true)
        try fm.createDirectory(at: publicRepo, withIntermediateDirectories: true)
        let otherSpace = URL(fileURLWithPath: store.loadIndex().codingSpacePaths[0])
        let otherSpaceMember = otherSpace.appendingPathComponent("member", isDirectory: true)
        try fm.createDirectory(at: otherSpaceMember, withIntermediateDirectories: true)
        let insideRoot = rootURL.appendingPathComponent("already-here", isDirectory: true)
        try fm.createDirectory(at: insideRoot, withIntermediateDirectories: true)

        // 逐项断言：每种不安全来源对应各自的拒绝理由（文案见 errorDescription）。
        let cases: [(source: URL, error: WorkspaceError)] = [
            (publicRepo, .importSourceInsidePublicSpace(publicRepo.standardizedFileURL.path)),
            (otherSpace, .importSourceInsideCodingSpace(otherSpace.standardizedFileURL.path)),
            (otherSpaceMember, .importSourceInsideCodingSpace(otherSpaceMember.standardizedFileURL.path)),
            (rootURL, .importSourceInsideRoot(rootURL.standardizedFileURL.path)),
            (insideRoot, .importSourceInsideRoot(insideRoot.standardizedFileURL.path)),
        ]
        for bad in cases {
            XCTAssertThrowsError(try importer.planImports(of: [bad.source], underRoot: rootURL)) {
                XCTAssertEqual($0 as? WorkspaceError, bad.error)
            }
        }
        let missing = sandbox.appendingPathComponent("nope")
        XCTAssertThrowsError(try importer.planImports(of: [missing], underRoot: rootURL)) {
            XCTAssertEqual($0 as? WorkspaceError, .importSourceMissing(missing.path))
        }
    }

    func testPlanComputesDestinationAndCountsMemory() throws {
        try setUpFixture()
        let app = try makeExternalGitProject(named: "app")
        try makeClaudeMemory(home, projectPath: app.path)
        try makeCodexSession(home, id: "s1", cwd: app.path)

        // 快速阶段：位置与形态就绪，记忆计数留空（后台补齐）。
        let quick = try planOne(app)
        XCTAssertTrue(quick.isGitRepository)
        XCTAssertEqual(quick.folderName, "app")
        XCTAssertEqual(quick.destination.path,
                       root.standardizedFileURL.appendingPathComponent("app").path)
        XCTAssertFalse(quick.memoryCounted)
        XCTAssertFalse(quick.hasAgentMemory)

        // 第二阶段补齐计数。
        let filled = importer.fillMemoryCounts([quick]).first!
        XCTAssertTrue(filled.memoryCounted)
        XCTAssertEqual(filled.claude.memoryDocs, 1)
        XCTAssertEqual(filled.codex.sessions, 1)
        XCTAssertEqual(filled.source, quick.source)
        XCTAssertEqual(filled.destination, quick.destination)
    }

    /// 重名避让：根目录已有同名文件夹、或同批出现同名，目标名追加 _2/_3。
    func testPlanDeduplicatesTargetNames() throws {
        try setUpFixture()
        let a = try makeExternalPlainProject(named: "app")
        let b = try makeExternalPlainProject(named: "app")
        try fm.createDirectory(at: root.appendingPathComponent("app", isDirectory: true),
                               withIntermediateDirectories: true)

        let plans = try importer.planImports(of: [a, b], underRoot: root)

        XCTAssertEqual(plans.map(\.folderName), ["app_2", "app_3"])
        XCTAssertEqual(plans.map(\.destination.lastPathComponent), ["app_2", "app_3"])
    }

    // MARK: 执行

    func testImportMovesProjectIntoRootAsCodingSpace() throws {
        try setUpFixture()
        let app = try makeExternalGitProject(named: "app")
        try makeClaudeMemory(home, projectPath: app.path)
        let session = try makeCodexSession(home, id: "s1", cwd: app.path)
        let plan = try planOne(app)
        let dest = plan.destination

        let outcome = importer.importProjects([plan], migrateMemory: true)

        XCTAssertTrue(outcome.isComplete)
        // 文件夹整体搬进根目录，本身成为新编码空间：登记 + 清单齐备。
        XCTAssertFalse(fm.fileExists(atPath: app.path))
        XCTAssertTrue(fm.fileExists(atPath: dest.appendingPathComponent(".git").path))
        XCTAssertTrue(store.loadIndex().codingSpacePaths.contains(dest.path))
        let manifest = try store.loadWorkspace(at: dest)
        XCTAssertEqual(manifest?.name, "app")
        // 记忆跟随新路径。
        XCTAssertTrue(fm.fileExists(
            atPath: claudeDir(home, for: dest.path)
                .appendingPathComponent("memory/a.md").path))
        XCTAssertFalse(fm.fileExists(atPath: claudeDir(home, for: app.path).path))
        let text = try String(contentsOf: session, encoding: .utf8)
        XCTAssertTrue(text.contains(dest.path))
        XCTAssertFalse(text.contains("\"cwd\":\"\(app.path)\""))
    }

    /// 非 Git 项目同样搬进根目录成空间（登记门槛与「搜索已存在项目」一致）。
    func testImportNonGitProjectAlsoBecomesSpace() throws {
        try setUpFixture()
        let plain = try makeExternalPlainProject(named: "notes")
        let plan = try planOne(plain)
        XCTAssertFalse(plan.isGitRepository)

        let outcome = importer.importProjects([plan], migrateMemory: true)

        XCTAssertTrue(outcome.isComplete)
        XCTAssertTrue(fm.fileExists(
            atPath: plan.destination.appendingPathComponent("notes.md").path))
        XCTAssertTrue(store.loadIndex().codingSpacePaths.contains(plan.destination.path))
    }

    func testImportMigrationDisabledKeepsMemoryInPlace() throws {
        try setUpFixture()
        let app = try makeExternalGitProject(named: "app")
        try makeClaudeMemory(home, projectPath: app.path)
        let plan = try planOne(app)

        _ = importer.importProjects([plan], migrateMemory: false)

        // 空间照建，记忆留在原路径主键下。
        XCTAssertTrue(fm.fileExists(atPath: plan.destination.path))
        XCTAssertTrue(fm.fileExists(
            atPath: claudeDir(home, for: app.path)
                .appendingPathComponent("memory/a.md").path))
    }

    /// 单项失败不阻断其余：B 目标被占，A 仍建成空间。
    func testImportSingleFailureDoesNotBlockRest() throws {
        try setUpFixture()
        let a = try makeExternalPlainProject(named: "alpha")
        let b = try makeExternalPlainProject(named: "beta")
        let plans = try importer.planImports(of: [a, b], underRoot: root)
        // 计划后人为制造 B 的目标冲突（磁盘在计划与执行间变化）。
        try fm.createDirectory(at: plans[1].destination, withIntermediateDirectories: true)

        let outcome = importer.importProjects(plans, migrateMemory: false)

        XCTAssertFalse(outcome.isComplete)
        XCTAssertEqual(outcome.importFailures.count, 1)
        XCTAssertEqual(outcome.importFailures.first?.plan.folderName, "beta")
        XCTAssertTrue(fm.fileExists(atPath: plans[0].destination.path))
        XCTAssertTrue(store.loadIndex().codingSpacePaths.contains(plans[0].destination.path))
        XCTAssertFalse(store.loadIndex().codingSpacePaths.contains(plans[1].destination.path))
    }

    // MARK: 重试

    func testRetryCompletesFailedImportAndIsIdempotent() throws {
        try setUpFixture()
        let app = try makeExternalGitProject(named: "app")
        try makeClaudeMemory(home, projectPath: app.path)
        let plan = try planOne(app)
        try fm.createDirectory(at: plan.destination, withIntermediateDirectories: true)
        let outcome = importer.importProjects([plan], migrateMemory: true)
        XCTAssertFalse(outcome.isComplete)
        XCTAssertEqual(outcome.importFailures.count, 1)

        // 冲突解除后重试：补搬 + 记忆转载。
        try fm.removeItem(at: plan.destination)
        let retried = importer.retry(outcome)

        XCTAssertTrue(retried.isComplete)
        XCTAssertTrue(fm.fileExists(atPath: plan.destination.appendingPathComponent(".git").path))
        XCTAssertTrue(store.loadIndex().codingSpacePaths.contains(plan.destination.path))
        XCTAssertTrue(fm.fileExists(
            atPath: claudeDir(home, for: plan.destination.path)
                .appendingPathComponent("memory/a.md").path))

        // 迁移器幂等：旧目录已搬空，再重试不再动任何东西、无新增失败。
        let again = importer.retry(retried)
        XCTAssertTrue(again.isComplete)
    }

    /// 确认时没勾记忆转载，重试补搬成功后也绝不能替用户转。
    func testRetryHonorsMigrationSwitchOff() throws {
        try setUpFixture()
        let app = try makeExternalGitProject(named: "app")
        try makeClaudeMemory(home, projectPath: app.path)
        let plan = try planOne(app)
        // 目标被占 → 失败；解除后重试。
        try fm.createDirectory(at: plan.destination, withIntermediateDirectories: true)
        let outcome = importer.importProjects([plan], migrateMemory: false)
        XCTAssertFalse(outcome.isComplete)

        try fm.removeItem(at: plan.destination)
        let retried = importer.retry(outcome)

        XCTAssertTrue(retried.isComplete)
        // 开关关着：空间建好，但记忆留在原路径主键下。
        XCTAssertTrue(fm.fileExists(atPath: claudeDir(home, for: app.path)
            .appendingPathComponent("memory/a.md").path))
        XCTAssertFalse(fm.fileExists(atPath: claudeDir(home, for: plan.destination.path).path))
    }

    /// 选了包含根目录的文件夹（如根目录的父目录）：搬进自己的子树，拦下。
    func testPlanRejectsSourceContainingRoot() throws {
        try setUpFixture()
        XCTAssertThrowsError(try importer.planImports(of: [sandbox], underRoot: root)) {
            XCTAssertEqual($0 as? WorkspaceError,
                           .importSourceContainsRoot(sandbox.standardizedFileURL.path))
        }
    }

    /// 来源在公共空间被拦后，解除公共空间设置（用户在窗内确认）即可照常
    /// 导入；设置解除不动磁盘。
    func testClearPublicSpaceUnblocksImport() throws {
        try setUpFixture()
        let repo = try makeExternalGitProject(named: "pub")
        let publicRepo = sandbox.appendingPathComponent("public/lib", isDirectory: true)
        try fm.createDirectory(at: publicRepo.deletingLastPathComponent(),
                               withIntermediateDirectories: true)
        try fm.moveItem(at: repo, to: publicRepo)

        XCTAssertThrowsError(try importer.planImports(of: [publicRepo], underRoot: root)) {
            XCTAssertEqual($0 as? WorkspaceError,
                           .importSourceInsidePublicSpace(publicRepo.standardizedFileURL.path))
        }

        try manager.clearPublicSpace()

        let plans = try importer.planImports(of: [publicRepo], underRoot: root)
        XCTAssertEqual(plans.first?.folderName, "lib")
        XCTAssertTrue(fm.fileExists(atPath: publicRepo.path),
                      "解除设置只动登记，磁盘不动")
        XCTAssertNil(store.loadIndex().publicSpacePath)
    }

    /// 同批选了 Foo 又选 Foo/sub：外层搬走后内层跟着消失，计划阶段拦下。
    func testPlanRejectsNestedBatchSelection() throws {
        try setUpFixture()
        let outer = try makeExternalPlainProject(named: "work")
        let inner = outer.appendingPathComponent("sub", isDirectory: true)
        try fm.createDirectory(at: inner, withIntermediateDirectories: true)

        XCTAssertThrowsError(try importer.planImports(of: [outer, inner], underRoot: root)) {
            XCTAssertEqual($0 as? WorkspaceError,
                           .importSourceNested(outer.standardizedFileURL.path))
        }
    }

    /// 显示处统一取 localizedDescription；锁定该通路输出中文文案而非英文
    /// case 名（`"\(error)"` 插值不走 errorDescription——既往事故）。
    func testErrorDescriptionsReachLocalizedDescription() {
        let cases: [(error: WorkspaceError, keyword: String)] = [
            (.importSourceInsideRoot("/tmp/x"), "搜索已存在项目"),
            (.importSourceTooBroad("/tmp/x"), "家目录"),
            (.importSourceNested("/tmp/x"), "嵌套"),
            (.codingSpaceNotFound("/tmp/x"), "编码空间不存在"),
        ]
        for (error, keyword) in cases {
            XCTAssertTrue(error.localizedDescription.contains(keyword),
                          "「\(error.localizedDescription)」应含「\(keyword)」")
        }
    }
}
