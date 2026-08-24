import Foundation

/// 外部项目导入编排。两种形态：
/// - **移动**（仅 Git 项目）：文件夹整体搬进编码空间，扫描端以 standalone
///   成员发现；项目 cwd 变化，挂在旧路径下的 agent 记忆一并转载（与重命名/
///   换根同一套迁移管线）。
/// - **软链**（任意项目）：只在空间内建链接指向原位（linkExternalProject），
///   不动物理位置——getcwd 解析成真实路径，记忆天然保持关联，无需转载。
///
/// Gojo 自身无状态要更新（外部项目不入清单、登记不动），只有磁盘移动与
/// 外部记忆两个动作；记忆转载 best-effort，失败逐项报告、可幂等重试。
public final class ExternalProjectImporter: @unchecked Sendable {
    private let store: ConfigStore
    private let symlink: SymlinkService
    private let migration: AgentMemoryMigrationService
    private let fm = FileManager.default

    public init(configStore: ConfigStore,
                symlink: SymlinkService = SymlinkService(),
                home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.store = configStore
        self.symlink = symlink
        self.migration = AgentMemoryMigrationService(home: home)
    }

    // MARK: dry-run

    /// 预检：校验来源安全、算目标位置与形态、统计要转载的记忆。不落任何盘。
    public func planImport(of source: URL, into space: URL) throws -> ExternalProjectImportPlan {
        let src = source.standardizedFileURL
        let destination = space.standardizedFileURL
            .appendingPathComponent(src.lastPathComponent, isDirectory: true)
        try validateSource(src, into: space.standardizedFileURL)
        if itemExists(at: destination) {
            throw WorkspaceError.memberNameCollision(src.lastPathComponent)
        }
        let isGit = fm.fileExists(atPath: src.appendingPathComponent(".git").path)
        let plans = migration.plan(AgentMemoryMigrationService.affectedMoves(
            oldSpace: src, newSpace: destination))
        return ExternalProjectImportPlan(
            source: src, destination: destination,
            folderName: src.lastPathComponent,
            isGitRepository: isGit,
            claude: plans[.claude] ?? .empty, codex: plans[.codex] ?? .empty)
    }

    // MARK: 执行

    public func importProject(_ plan: ExternalProjectImportPlan,
                              moveFolder: Bool, migrateMemory: Bool,
                              onProgress: (@Sendable (AgentMigrationProgress) -> Void)? = nil)
        throws -> ExternalProjectImportOutcome {
        // 防御性复查：计划与执行之间磁盘可能变化。
        try validateSource(plan.source, into: plan.destination.deletingLastPathComponent())
        if itemExists(at: plan.destination) {
            throw WorkspaceError.memberNameCollision(plan.folderName)
        }

        if moveFolder {
            guard plan.isGitRepository else {
                throw WorkspaceError.importMoveRequiresGit(plan.folderName)
            }
            guard fm.fileExists(atPath: plan.source.path) else {
                throw WorkspaceError.importSourceMissing(plan.source.path)
            }
            try fm.moveItem(at: plan.source, to: plan.destination)
            let results = migrateMemory
                ? migration.migrate(
                    AgentMemoryMigrationService.affectedMoves(
                        oldSpace: plan.source, newSpace: plan.destination),
                    onProgress: onProgress)
                : []
            return ExternalProjectImportOutcome(
                source: plan.source, destination: plan.destination,
                linked: false, migrationResults: results)
        }

        // 软链：记忆挂在真实路径下不受影响，无需转载。
        try symlink.createSymlink(at: plan.destination, pointingTo: plan.source)
        return ExternalProjectImportOutcome(
            source: plan.source, destination: plan.destination, linked: true)
    }

    /// 记忆转载失败后的幂等重试（移动/软链已完成）。
    public func retry(_ outcome: ExternalProjectImportOutcome,
                      onProgress: (@Sendable (AgentMigrationProgress) -> Void)? = nil)
        -> ExternalProjectImportOutcome {
        let results = migration.migrate(
            AgentMemoryMigrationService.affectedMoves(
                oldSpace: outcome.source, newSpace: outcome.destination),
            onProgress: onProgress)
        return ExternalProjectImportOutcome(
            source: outcome.source, destination: outcome.destination,
            linked: outcome.linked, migrationResults: results)
    }

    // MARK: 私有

    /// 来源安全校验：须为现存目录，且不得是家/根目录、目标空间自身或其内、
    /// 公共空间内（仓库被软链引用，搬走断链）、任何已登记编码空间内（防搬走
    /// 别的空间的成员/清单）。
    private func validateSource(_ source: URL, into space: URL) throws {
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: source.path, isDirectory: &isDir), isDir.boolValue else {
            throw WorkspaceError.importSourceMissing(source.path)
        }
        let home = fm.homeDirectoryForCurrentUser.standardizedFileURL
        let root = URL(fileURLWithPath: "/").standardizedFileURL
        if source == home || source == root || source == space
                || source.path.hasPrefix(space.path + "/") {
            throw WorkspaceError.unsafeImportSource(source.path)
        }

        if let publicPath = store.loadIndex().publicSpacePath {
            let publicSpace = URL(fileURLWithPath: publicPath).standardizedFileURL
            if source == publicSpace || source.path.hasPrefix(publicSpace.path + "/") {
                throw WorkspaceError.unsafeImportSource(source.path)
            }
        }
        for path in store.loadIndex().codingSpacePaths {
            let registered = URL(fileURLWithPath: path).standardizedFileURL
            if source == registered || source.path.hasPrefix(registered.path + "/") {
                throw WorkspaceError.unsafeImportSource(source.path)
            }
        }
    }

    private func itemExists(at url: URL) -> Bool {
        (try? fm.attributesOfItem(atPath: url.path)) != nil
    }
}
