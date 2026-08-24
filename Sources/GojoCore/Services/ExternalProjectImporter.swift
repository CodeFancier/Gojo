import Foundation

/// 外部项目导入编排：把空间外的项目文件夹整体搬进编码空间根目录，文件夹
/// 本身成为新编码空间（与「搜索已存在项目」登记的空间同一形态）。逐项
/// 「移动 + 写清单 + 登记」原子提交（登记失败把目录挪回原处），搬完即转载
/// 该项目的 agent 记忆——挂在旧路径下的 Claude/Codex 记忆搬到新路径主键下
/// （与重命名/换根同一套迁移管线）。单项失败不阻断其余；记忆转载
/// best-effort，失败逐项报告、可幂等重试。
public final class ExternalProjectImporter: @unchecked Sendable {
    private let store: ConfigStore
    private let migration: AgentMemoryMigrationService
    private let fm = FileManager.default

    public init(configStore: ConfigStore,
                home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.store = configStore
        self.migration = AgentMemoryMigrationService(home: home)
    }

    // MARK: dry-run

    /// 批量预检（快速阶段）：逐项校验来源安全、算根目录下的唯一目标名（与
    /// 磁盘已有项及同批已计划名重名时追加 _2/_3）、检测 .git。**不统计记忆**
    /// （Codex 归属判断要全量扫描会话文件，不能挡项目列表出现，由
    /// fillMemoryCounts 后台补齐）。不落任何盘。任一项来源不安全即整体抛错
    /// ——选择面板阶段就该发现并拦下。onItemStart 每项开始回调（序号从 1 计）。
    public func planImports(of sources: [URL],
                            underRoot root: URL,
                            onItemStart: (@Sendable (Int, Int, String) -> Void)? = nil)
        throws -> [ExternalProjectImportPlan] {
        let rootStd = root.standardizedFileURL
        GojoLog.info("导入检测开始：\(sources.count) 个项目，根目录 \(rootStd.path)")
        // 新流程入口：丢弃上一流程的 Codex 会话扫描缓存（常驻 importer，
        // 不清则两次导入之间新增的会话会被漏统计、漏转载）。
        migration.invalidateCaches()
        try validateNoNestedSources(sources)
        var usedNames: Set<String> = []
        var plans: [ExternalProjectImportPlan] = []
        for (index, source) in sources.enumerated() {
            let src = source.standardizedFileURL
            onItemStart?(index + 1, sources.count, src.lastPathComponent)
            let itemStart = Date()
            GojoLog.info("检测 [\(index + 1)/\(sources.count)] \(src.path)")
            try validateSource(src, underRoot: rootStd)
            let name = WorkspaceManager.uniqueCodingSpaceFolderName(
                base: src.lastPathComponent, in: rootStd, usedNames: usedNames)
            usedNames.insert(name)
            let destination = rootStd.appendingPathComponent(name, isDirectory: true)
            let isGit = fm.fileExists(atPath: src.appendingPathComponent(".git").path)
            plans.append(ExternalProjectImportPlan(
                source: src, destination: destination, folderName: name,
                isGitRepository: isGit,
                claude: .empty, codex: .empty, memoryCounted: false))
            GojoLog.info("检测 [\(index + 1)/\(sources.count)] \(name) 完成：git=\(isGit)，耗时 \(Int(Date().timeIntervalSince(itemStart) * 1000))ms")
        }
        GojoLog.info("导入检测完成：\(plans.count) 项（记忆统计后台补齐）")
        return plans
    }

    /// 预检第二阶段：逐项补齐关联记忆计数（Claude 目录查询 + Codex 会话
    /// 全量扫描，结果进程内缓存，执行阶段复用）。逐项回调（序号从 1 计）
    /// 供 UI 报统计进度。
    public func fillMemoryCounts(_ plans: [ExternalProjectImportPlan],
                                 onItemStart: (@Sendable (Int, Int, String) -> Void)? = nil)
        -> [ExternalProjectImportPlan] {
        guard !plans.isEmpty else { return plans }
        GojoLog.info("记忆统计开始：\(plans.count) 项")
        var filled: [ExternalProjectImportPlan] = []
        for (index, plan) in plans.enumerated() {
            onItemStart?(index + 1, plans.count, plan.folderName)
            let moves = AgentMemoryMigrationService.affectedMoves(
                oldSpace: plan.source, newSpace: plan.destination)
            let memoryPlans = GojoLog.duration(
                "统计 [\(index + 1)/\(plans.count)] \(plan.folderName)（\(moves.count) 个受影响路径）") {
                migration.plan(moves)
            }
            filled.append(ExternalProjectImportPlan(
                source: plan.source, destination: plan.destination,
                folderName: plan.folderName, isGitRepository: plan.isGitRepository,
                claude: memoryPlans[.claude] ?? .empty,
                codex: memoryPlans[.codex] ?? .empty,
                memoryCounted: true))
            GojoLog.info("统计 [\(index + 1)/\(plans.count)] \(plan.folderName)：Claude \(memoryPlans[.claude]?.sessions ?? 0) 会话，Codex \(memoryPlans[.codex]?.sessions ?? 0) 会话")
        }
        GojoLog.info("记忆统计完成：\(filled.count) 项")
        return filled
    }

    // MARK: 执行

    /// 批量导入：逐项「移动 + 写清单 + 登记」原子提交，搬完即转载该项目的
    /// 记忆（migrateMemory 时）——单项失败不阻断其余，迁移结果天然归属单项。
    public func importProjects(_ plans: [ExternalProjectImportPlan],
                               migrateMemory: Bool,
                               onProgress: (@Sendable (ExternalImportProgress) -> Void)? = nil)
        -> ExternalProjectImportOutcome {
        var items: [ExternalProjectImportItemOutcome] = []
        let total = plans.count
        GojoLog.info("导入执行开始：\(total) 项，转载记忆=\(migrateMemory)")
        // 流程（planImports 起）缓存的扫描结果到此复用完毕，交还新鲜度。
        defer { migration.invalidateCaches() }
        for (index, plan) in plans.enumerated() {
            onProgress?(.moving(name: plan.folderName, completed: index, total: total))
            // 计划与执行之间磁盘可能变化，防御性复查目标冲突。
            if itemExists(at: plan.destination) {
                GojoLog.info("导入 [\(index + 1)/\(total)] \(plan.folderName) 失败：目标已存在")
                items.append(ExternalProjectImportItemOutcome(
                    plan: plan, importError: "目标已存在同名文件夹"))
                continue
            }
            do {
                try GojoLog.duration("导入 [\(index + 1)/\(total)] \(plan.folderName) 搬运") {
                    try importOne(plan)
                }
                let results = migrateMemory
                    ? GojoLog.duration("导入 [\(index + 1)] \(plan.folderName) 记忆转载") {
                        migration.migrate(Self.moves(for: [plan]),
                                          onProgress: migratingCallback(plan, onProgress))
                    }
                    : []
                GojoLog.info("导入 [\(index + 1)/\(total)] \(plan.folderName) 完成：\(results.filter(\.failed).count) 项迁移失败")
                items.append(ExternalProjectImportItemOutcome(
                    plan: plan, migrationResults: results))
            } catch {
                GojoLog.info("导入 [\(index + 1)/\(total)] \(plan.folderName) 失败：\(error)")
                items.append(ExternalProjectImportItemOutcome(
                    plan: plan, importError: error.localizedDescription))
            }
        }
        onProgress?(.moving(name: "", completed: total, total: total))
        return ExternalProjectImportOutcome(items: items, migrateMemory: migrateMemory)
    }

    /// 幂等重试：对导入失败的项目再搬一次（旧处已不在则视为无需处理），
    /// 已建成空间的记忆也再转一次（迁移器自身幂等），仍逐项推进。
    public func retry(_ outcome: ExternalProjectImportOutcome,
                      onProgress: (@Sendable (ExternalImportProgress) -> Void)? = nil)
        -> ExternalProjectImportOutcome {
        var items: [ExternalProjectImportItemOutcome] = []
        let migrateMemory = outcome.migrateMemory
        let pending = outcome.importFailures.map(\.plan)
        let succeeded = outcome.items.filter { $0.importError == nil }.map(\.plan)
        let total = pending.count
        // 重试是独立流程入口（距初次导入可能已久），扫描缓存作废重扫。
        migration.invalidateCaches()
        for (index, plan) in pending.enumerated() {
            onProgress?(.moving(name: plan.folderName, completed: index, total: total))
            // 幂等：旧处已不在 = 上次实际已成功（或被外部移动），不再碰。
            guard fm.fileExists(atPath: plan.source.path) else { continue }
            if itemExists(at: plan.destination) {
                items.append(ExternalProjectImportItemOutcome(
                    plan: plan, importError: "目标已存在同名文件夹"))
                continue
            }
            do {
                try importOne(plan)
                items.append(ExternalProjectImportItemOutcome(plan: plan))
            } catch {
                items.append(ExternalProjectImportItemOutcome(
                    plan: plan, importError: error.localizedDescription))
            }
        }
        onProgress?(.moving(name: "", completed: total, total: total))

        // 已建成空间（含本次补搬成功的）按原批顺序记忆重转，结果覆盖归位。
        // 沿用确认时的转载开关——用户没勾转载就不能趁重试替用户转。
        guard migrateMemory else {
            return ExternalProjectImportOutcome(items: items, migrateMemory: false)
        }
        var doneByID = Dictionary(uniqueKeysWithValues: succeeded.map { ($0.id, $0) })
        for item in items where item.importError == nil { doneByID[item.plan.id] = item.plan }
        for original in outcome.items {
            guard let plan = doneByID[original.plan.id] else { continue }
            let results = migration.migrate(Self.moves(for: [plan]),
                                            onProgress: migratingCallback(plan, onProgress))
            if let i = items.firstIndex(where: { $0.plan.id == plan.id }) {
                items[i] = ExternalProjectImportItemOutcome(
                    plan: plan, migrationResults: results)
            } else {
                items.append(ExternalProjectImportItemOutcome(
                    plan: plan, migrationResults: results))
            }
        }
        return ExternalProjectImportOutcome(items: items, migrateMemory: true)
    }

    // MARK: 私有

    /// 单项「移动 + 写清单 + 登记」原子提交：登记侧写失败时把目录挪回原处。
    private func importOne(_ plan: ExternalProjectImportPlan) throws {
        guard fm.fileExists(atPath: plan.source.path) else {
            throw WorkspaceError.importSourceMissing(plan.source.path)
        }
        try fm.moveItem(at: plan.source, to: plan.destination)
        do {
            try store.saveWorkspace(WorkspaceManifest(name: plan.folderName),
                                    at: plan.destination)
            var index = store.loadIndex()
            if !index.codingSpacePaths.contains(plan.destination.path) {
                index.codingSpacePaths.append(plan.destination.path)
            }
            try store.saveIndex(index)
        } catch {
            try? fm.moveItem(at: plan.destination, to: plan.source)
            throw error
        }
    }

    /// 同批来源不得互相嵌套（选了 Foo 又选 Foo/sub）：外层搬走后内层跟着
    /// 消失，必然失败。命中时报外层路径。选择面板阶段就该拦下。
    private func validateNoNestedSources(_ sources: [URL]) throws {
        let paths = sources.map { $0.standardizedFileURL.path }
        for outer in paths {
            for inner in paths where inner != outer {
                if inner.hasPrefix(outer + "/") {
                    throw WorkspaceError.importSourceNested(outer)
                }
            }
        }
    }

    /// 来源安全校验：须为现存目录，且不得是家/根目录、根目录自身或其内
    /// （那属于「搜索已存在项目」的领域）、公共空间内（仓库被软链引用，
    /// 搬走断链）、任何已登记编码空间内或其自身（防搬走别的空间的成员/清单）。
    private func validateSource(_ source: URL, underRoot root: URL) throws {
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: source.path, isDirectory: &isDir), isDir.boolValue else {
            throw WorkspaceError.importSourceMissing(source.path)
        }
        let home = fm.homeDirectoryForCurrentUser.standardizedFileURL
        let rootFS = URL(fileURLWithPath: "/").standardizedFileURL
        // URL 的 == 在各平台对同路径实例行为不一致（Linux corelibs 上存在
        // 同 path 不等的实例），统一按标准化 path 字符串比较——与
        // CodingSpaceRootSwitcher.updateRegistration 同一模式。
        if source.path == home.path || source.path == rootFS.path {
            throw WorkspaceError.importSourceTooBroad(source.path)
        }
        if source.path == root.path || source.path.hasPrefix(root.path + "/") {
            throw WorkspaceError.importSourceInsideRoot(source.path)
        }
        // 反向包含：根目录在来源里（如选了根目录的父目录）——把目录搬进
        // 自己的子树，文件系统层面就不成立，提前拦下。
        if root.path.hasPrefix(source.path + "/") {
            throw WorkspaceError.importSourceContainsRoot(source.path)
        }

        if let publicPath = store.loadIndex().publicSpacePath {
            let publicSpace = URL(fileURLWithPath: publicPath).standardizedFileURL
            if source.path == publicSpace.path || source.path.hasPrefix(publicSpace.path + "/") {
                throw WorkspaceError.importSourceInsidePublicSpace(source.path)
            }
        }
        for path in store.loadIndex().codingSpacePaths {
            let registered = URL(fileURLWithPath: path).standardizedFileURL
            if source.path == registered.path || source.path.hasPrefix(registered.path + "/") {
                throw WorkspaceError.importSourceInsideCodingSpace(source.path)
            }
        }
    }

    /// 把导入进度回调适配成记忆迁移进度回调（.migrating 包装，带项目名）。
    private func migratingCallback(_ plan: ExternalProjectImportPlan,
                                   _ onProgress: (@Sendable (ExternalImportProgress) -> Void)?)
        -> (@Sendable (AgentMigrationProgress) -> Void)? {
        guard let onProgress else { return nil }
        return { progress in onProgress(.migrating(name: plan.folderName, progress: progress)) }
    }

    /// 建成空间的记忆受影响路径对（空间根 + 直接子项）。
    private static func moves(for plans: [ExternalProjectImportPlan]) -> [(old: URL, new: URL)] {
        plans.flatMap {
            AgentMemoryMigrationService.affectedMoves(oldSpace: $0.source, newSpace: $0.destination)
        }
    }

    private func itemExists(at url: URL) -> Bool {
        (try? fm.attributesOfItem(atPath: url.path)) != nil
    }
}
