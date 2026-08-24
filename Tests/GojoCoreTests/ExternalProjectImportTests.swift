import XCTest
@testable import GojoCore

/// 外部项目导入（移动 + 记忆转载 / 软链）的测试。
/// 记忆侧用可注入的临时 home，不碰真实的 ~/.claude 与 ~/.codex。
final class ExternalProjectImportTests: XCTestCase {
    private let fm = FileManager.default

    private var sandbox: URL!
    private var space: URL!
    private var external: URL!
    private var home: URL!
    private var store: ConfigStore!
    private var manager: WorkspaceManager!
    /// 记忆相关用例直接用编排器（注入临时 home）；门面只做登记与扫描验证。
    private var importer: ExternalProjectImporter!

    /// 登记：公共空间 public/ 与编码空间 space-a；外部项目在 sandbox/external 下。
    private func setUpFixture() throws {
        let s = try TestSupport.makeTempDir()
        sandbox = s
        space = s.appendingPathComponent("spaces/space-a", isDirectory: true)
        external = s.appendingPathComponent("external", isDirectory: true)
        home = try TestSupport.makeTempDir()
        store = ConfigStore(baseDirectory: try TestSupport.makeTempDir())
        manager = WorkspaceManager(configStore: store)
        importer = ExternalProjectImporter(configStore: store, home: home)

        try fm.createDirectory(at: space, withIntermediateDirectories: true)
        try fm.createDirectory(at: external, withIntermediateDirectories: true)
        var index = store.loadIndex()
        index.publicSpacePath = s.appendingPathComponent("public").path
        index.codingSpacePaths = [space.path]
        try store.saveIndex(index)
    }

    /// 外部 Git 项目（git init + 一次提交，够 .git 门槛）。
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

    // MARK: dry-run 校验

    func testPlanRejectsUnsafeSources() throws {
        try setUpFixture()
        let publicRepo = sandbox.appendingPathComponent("public/lib", isDirectory: true)
        try fm.createDirectory(at: publicRepo, withIntermediateDirectories: true)
        let otherSpaceMember = space.appendingPathComponent("member", isDirectory: true)
        try fm.createDirectory(at: otherSpaceMember, withIntermediateDirectories: true)

        XCTAssertThrowsError(try importer.planImport(of: publicRepo, into: space)) {
            XCTAssertEqual($0 as? WorkspaceError, .unsafeImportSource(publicRepo.path))
        }
        XCTAssertThrowsError(try importer.planImport(of: otherSpaceMember, into: space)) {
            XCTAssertEqual($0 as? WorkspaceError, .unsafeImportSource(otherSpaceMember.path))
        }
        XCTAssertThrowsError(try importer.planImport(of: space, into: space)) {
            XCTAssertEqual($0 as? WorkspaceError, .unsafeImportSource(space.path))
        }
        let missing = sandbox.appendingPathComponent("nope")
        XCTAssertThrowsError(try importer.planImport(of: missing, into: space)) {
            XCTAssertEqual($0 as? WorkspaceError, .importSourceMissing(missing.path))
        }
    }

    func testPlanComputesDestinationAndCountsMemory() throws {
        try setUpFixture()
        let app = try makeExternalGitProject(named: "app")
        try makeClaudeMemory(home, projectPath: app.path)
        try makeCodexSession(home, id: "s1", cwd: app.path)

        let plan = try importer.planImport(of: app, into: space)

        XCTAssertTrue(plan.isGitRepository)
        XCTAssertEqual(plan.destination.lastPathComponent, "app")
        XCTAssertEqual(plan.destination.deletingLastPathComponent().path,
                       space.standardizedFileURL.path)
        XCTAssertEqual(plan.claude.memoryDocs, 1)
        XCTAssertEqual(plan.codex.sessions, 1)
    }

    func testPlanReportsCollision() throws {
        try setUpFixture()
        _ = try makeExternalGitProject(named: "app")
        try fm.createDirectory(at: space.appendingPathComponent("app", isDirectory: true),
                               withIntermediateDirectories: true)

        XCTAssertThrowsError(
            try importer.planImport(of: external.appendingPathComponent("app"), into: space)) {
            XCTAssertEqual($0 as? WorkspaceError, .memberNameCollision("app"))
        }
    }

    // MARK: 移动导入

    func testImportMovesGitProjectAndMigratesMemory() throws {
        try setUpFixture()
        let app = try makeExternalGitProject(named: "app")
        try makeClaudeMemory(home, projectPath: app.path)
        let session = try makeCodexSession(home, id: "s1", cwd: app.path)
        let plan = try importer.planImport(of: app, into: space)
        let dest = plan.destination

        let outcome = try importer.importProject(
            plan, moveFolder: true, migrateMemory: true)

        XCTAssertFalse(outcome.linked)
        XCTAssertTrue(outcome.isComplete)
        // 文件夹搬进空间，扫描发现为 standalone 成员。
        XCTAssertTrue(fm.fileExists(atPath: dest.appendingPathComponent(".git").path))
        XCTAssertFalse(fm.fileExists(atPath: app.path))
        XCTAssertTrue(try manager.scanMembers(in: space).contains { $0.folderName == "app" })
        // 记忆跟随新路径。
        XCTAssertTrue(fm.fileExists(
            atPath: claudeDir(home, for: dest.path)
                .appendingPathComponent("memory/a.md").path))
        XCTAssertFalse(fm.fileExists(atPath: claudeDir(home, for: app.path).path))
        let text = try String(contentsOf: session, encoding: .utf8)
        XCTAssertTrue(text.contains(dest.path))
        XCTAssertFalse(text.contains("\"cwd\":\"\(app.path)\""))
    }

    func testImportMoveDisabledKeepsMemoryInPlace() throws {
        try setUpFixture()
        let app = try makeExternalGitProject(named: "app")
        try makeClaudeMemory(home, projectPath: app.path)
        let plan = try importer.planImport(of: app, into: space)

        _ = try importer.importProject(plan, moveFolder: true, migrateMemory: false)

        // 文件夹照搬，记忆留在原路径主键下。
        XCTAssertTrue(fm.fileExists(atPath: plan.destination.path))
        XCTAssertTrue(fm.fileExists(
            atPath: claudeDir(home, for: app.path)
                .appendingPathComponent("memory/a.md").path))
    }

    func testImportGitProjectAsSymlinkKeepsFolderAndMemory() throws {
        try setUpFixture()
        let app = try makeExternalGitProject(named: "app")
        try makeClaudeMemory(home, projectPath: app.path)
        let plan = try importer.planImport(of: app, into: space)

        let outcome = try importer.importProject(
            plan, moveFolder: false, migrateMemory: true)

        XCTAssertTrue(outcome.linked)
        XCTAssertTrue(outcome.isComplete)
        // 文件夹留在原位，软链指向它，扫描发现为外部软链成员。
        XCTAssertTrue(fm.fileExists(atPath: app.appendingPathComponent(".git").path))
        XCTAssertEqual(plan.destination.resolvingSymlinksInPath().path, app.path)
        XCTAssertTrue(try manager.scanMembers(in: space).contains {
            $0.folderName == "app" && $0.form == .externalSymlink(app.path)
        })
        // 软链不动物理路径，记忆保持原位。
        XCTAssertTrue(fm.fileExists(
            atPath: claudeDir(home, for: app.path)
                .appendingPathComponent("memory/a.md").path))
    }

    func testImportNonGitProjectMustLink() throws {
        try setUpFixture()
        let plain = try makeExternalPlainProject(named: "notes")
        let plan = try importer.planImport(of: plain, into: space)
        XCTAssertFalse(plan.isGitRepository)

        // 移动模式拒绝：非 Git 目录搬进来不会被识别为成员。
        XCTAssertThrowsError(
            try importer.importProject(plan, moveFolder: true, migrateMemory: false)) {
            XCTAssertEqual($0 as? WorkspaceError, .importMoveRequiresGit("notes"))
        }
        // 软链模式可行。
        let outcome = try importer.importProject(plan, moveFolder: false, migrateMemory: false)
        XCTAssertTrue(outcome.linked)
        XCTAssertTrue(fm.fileExists(atPath: plain.appendingPathComponent("notes.md").path))
    }

    // MARK: 重试

    func testRetryMigrationIsIdempotent() throws {
        try setUpFixture()
        let app = try makeExternalGitProject(named: "app")
        try makeClaudeMemory(home, projectPath: app.path)
        let plan = try importer.planImport(of: app, into: space)
        let outcome = try importer.importProject(plan, moveFolder: true, migrateMemory: true)
        XCTAssertTrue(outcome.isComplete)

        // 迁移器幂等：旧目录已搬空，重试不再动任何东西、无新增失败。
        let retried = importer.retry(outcome)
        XCTAssertTrue(retried.isComplete)
        XCTAssertTrue(fm.fileExists(
            atPath: claudeDir(home, for: plan.destination.path)
                .appendingPathComponent("memory/a.md").path))
    }
}
