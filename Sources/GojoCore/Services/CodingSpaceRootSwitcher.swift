import Foundation

/// 编码空间根目录切换编排。切换 = 更换新建/扫描的默认落点；可选把旧根下
/// 已登记的空间文件夹整体搬到新根（名称不变、父目录变化），并把各空间挂在
/// 旧路径下的 agent 记忆一并转载到新路径——与重命名同一套迁移管线。
///
/// 顺序镜像 CodingSpaceRenamer：先 Gojo 自身状态，后外部记忆。空间逐个
/// 「移动 + 登记」原子提交，一个空间失败不阻断其余；根路径最后切换
/// （个别空间失败不拦用户主意图）；记忆转载 best-effort——失败逐项报告、
/// 可幂等重试，不回滚已完成的搬运。
public final class CodingSpaceRootSwitcher: @unchecked Sendable {
    private let store: ConfigStore
    private let migration: AgentMemoryMigrationService
    private let fm = FileManager.default

    public init(configStore: ConfigStore,
                home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.store = configStore
        self.migration = AgentMemoryMigrationService(home: home)
    }

    // MARK: dry-run

    /// 预检：分类旧根下的登记空间、统计要转载的记忆。不落任何盘。
    /// 不在旧根下的登记空间（外部路径登记）与本次切换无关，不进计划。
    public func planSwitch(from oldRoot: URL, to newRoot: URL) -> CodingSpaceRootSwitchPlan {
        let old = oldRoot.standardizedFileURL
        let new = newRoot.standardizedFileURL
        let prefix = old.path.hasSuffix("/") ? old.path : old.path + "/"

        var spaces: [RootSwitchSpace] = []
        var conflicts: [RootSwitchSpace] = []
        var missing: [String] = []
        for path in store.loadIndex().codingSpacePaths {
            let url = URL(fileURLWithPath: path).standardizedFileURL
            guard url.path.hasPrefix(prefix) else { continue }
            let name = url.lastPathComponent
            guard fm.fileExists(atPath: url.path) else {
                missing.append(name)
                continue
            }
            let space = RootSwitchSpace(
                name: name, oldURL: url,
                newURL: new.appendingPathComponent(name, isDirectory: true))
            if itemExists(at: space.newURL) {
                conflicts.append(space)
            } else {
                spaces.append(space)
            }
        }

        let plans = migration.plan(Self.moves(for: spaces))
        return CodingSpaceRootSwitchPlan(
            oldRoot: old, newRoot: new, spaces: spaces,
            conflicts: conflicts.sorted { $0.name < $1.name },
            missing: missing.sorted(),
            claude: plans[.claude] ?? .empty, codex: plans[.codex] ?? .empty)
    }

    // MARK: 执行

    /// 切换根目录。moveSpaces 时逐空间搬运并更新登记（冲突/失败逐项报告，
    /// 不阻断其余空间）；随后无论搬运结果如何都切换根路径（用户主意图）；
    /// 最后对搬运成功的空间 best-effort 转载记忆。
    @discardableResult
    public func switchRoot(from oldRoot: URL, to newRoot: URL,
                           moveSpaces: Bool, migrateMemory: Bool,
                           onProgress: (@Sendable (RootSwitchProgress) -> Void)? = nil)
        throws -> CodingSpaceRootSwitchOutcome {
        let plan = planSwitch(from: oldRoot, to: newRoot)
        var moved: [RootSwitchSpace] = []
        // 计划阶段已知的冲突空间直接计入失败清单——与确认窗「将留在原处」
        // 的提示同口径，重试时冲突解除即可补搬。
        var failures: [RootSwitchMoveResult] = plan.conflicts.map {
            RootSwitchMoveResult(space: $0, error: "目标已存在同名文件夹")
        }

        if moveSpaces {
            let (movedSpaces, moveFailures) = try moveEachSpace(
                plan.spaces, onProgress: onProgress)
            moved = movedSpaces
            failures.append(contentsOf: moveFailures)
            // 旧根下已登记但磁盘不存在的空间：无文件夹可搬，登记跟随根走，
            // 免得失联登记永远指向旧根。
            for name in plan.missing {
                try updateRegistration(
                    from: plan.oldRoot.appendingPathComponent(name, isDirectory: true),
                    to: plan.newRoot.appendingPathComponent(name, isDirectory: true))
            }
        }

        // 根路径切换放搬运之后：即便个别空间失败，默认落点也跟随用户选择。
        var index = store.loadIndex()
        index.codingSpaceRootPath = plan.newRoot.path
        try store.saveIndex(index)

        let results = migrateMemory && moveSpaces && !moved.isEmpty
            ? migration.migrate(Self.moves(for: moved),
                                onProgress: migratingCallback(onProgress))
            : []
        return CodingSpaceRootSwitchOutcome(
            oldRoot: plan.oldRoot, newRoot: plan.newRoot,
            moved: moved, moveFailures: failures, migrationResults: results)
    }

    /// 幂等重试：对搬运失败的空间再搬一次（旧处已不在则视为无需处理），
    /// 并对全部已搬运空间的记忆再转一次（迁移器自身幂等）。
    @discardableResult
    public func retry(_ outcome: CodingSpaceRootSwitchOutcome,
                      onProgress: (@Sendable (RootSwitchProgress) -> Void)? = nil)
        throws -> CodingSpaceRootSwitchOutcome {
        var moved = outcome.moved
        var failures: [RootSwitchMoveResult] = []
        let pending = outcome.moveFailures.map(\.space)
        let total = pending.count
        for (index, space) in pending.enumerated() {
            onProgress?(.moving(completed: index, total: total))
            // 幂等：旧处已不在 = 上次实际已成功（或被外部移动），不再碰。
            guard fm.fileExists(atPath: space.oldURL.path) else { continue }
            if itemExists(at: space.newURL) {
                failures.append(RootSwitchMoveResult(space: space, error: "目标已存在同名文件夹"))
                continue
            }
            do {
                try fm.moveItem(at: space.oldURL, to: space.newURL)
                try updateRegistration(from: space.oldURL, to: space.newURL)
                moved.append(space)
            } catch {
                failures.append(RootSwitchMoveResult(space: space, error: error.localizedDescription))
            }
        }
        onProgress?(.moving(completed: total, total: total))

        let results = migration.migrate(Self.moves(for: moved),
                                        onProgress: migratingCallback(onProgress))
        return CodingSpaceRootSwitchOutcome(
            oldRoot: outcome.oldRoot, newRoot: outcome.newRoot,
            moved: moved, moveFailures: failures, migrationResults: results)
    }

    // MARK: 私有

    /// 把换根进度回调适配成记忆迁移进度回调（.migrating 包装）。
    private func migratingCallback(_ onProgress: (@Sendable (RootSwitchProgress) -> Void)?)
        -> (@Sendable (AgentMigrationProgress) -> Void)? {
        guard let onProgress else { return nil }
        return { progress in onProgress(.migrating(progress)) }
    }

    /// 逐空间「移动 + 登记」原子提交：登记写失败时把目录挪回去保持一致。
    /// 返回（成功清单, 失败清单）；一个空间失败不阻断其余。
    private func moveEachSpace(_ spaces: [RootSwitchSpace],
                            onProgress: (@Sendable (RootSwitchProgress) -> Void)?)
        throws -> (moved: [RootSwitchSpace], failures: [RootSwitchMoveResult]) {
        var moved: [RootSwitchSpace] = []
        var failures: [RootSwitchMoveResult] = []
        for (index, space) in spaces.enumerated() {
            onProgress?(.moving(completed: index, total: spaces.count))
            // 计划与执行之间磁盘可能变化，防御性复查目标冲突。
            if itemExists(at: space.newURL) {
                failures.append(RootSwitchMoveResult(space: space, error: "目标已存在同名文件夹"))
                continue
            }
            do {
                try fm.moveItem(at: space.oldURL, to: space.newURL)
                try updateRegistration(from: space.oldURL, to: space.newURL)
                moved.append(space)
            } catch {
                failures.append(RootSwitchMoveResult(space: space, error: error.localizedDescription))
            }
        }
        onProgress?(.moving(completed: spaces.count, total: spaces.count))
        return (moved, failures)
    }

    /// 把登记中的旧路径替换为新路径。写 index 失败时回滚目录移动后抛出。
    private func updateRegistration(from old: URL, to new: URL) throws {
        let oldPath = old.standardizedFileURL.path
        let newPath = new.standardizedFileURL.path
        var index = store.loadIndex()
        let contains = index.codingSpacePaths.contains {
            URL(fileURLWithPath: $0).standardizedFileURL.path == oldPath
        }
        guard contains else { return }
        index.codingSpacePaths = index.codingSpacePaths.map {
            URL(fileURLWithPath: $0).standardizedFileURL.path == oldPath ? newPath : $0
        }
        do {
            try store.saveIndex(index)
        } catch {
            try? fm.moveItem(at: new, to: old)
            throw error
        }
    }

    /// 搬运成功的空间的记忆受影响路径对（空间根 + 直接子项）。
    private static func moves(for spaces: [RootSwitchSpace]) -> [(old: URL, new: URL)] {
        spaces.flatMap {
            AgentMemoryMigrationService.affectedMoves(oldSpace: $0.oldURL, newSpace: $0.newURL)
        }
    }

    private func itemExists(at url: URL) -> Bool {
        (try? fm.attributesOfItem(atPath: url.path)) != nil
    }
}
