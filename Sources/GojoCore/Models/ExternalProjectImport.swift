import Foundation

/// 单个外部项目的导入 dry-run 计划：根目录下的目标位置 + 记忆计数概览。
/// 文件夹本身即新编码空间（与「搜索已存在项目」同一形态）；目标名与源名
/// 不同时带 _2/_3 后缀（重名避让）。
public struct ExternalProjectImportPlan: Sendable, Equatable, Identifiable {
    public let source: URL
    public let destination: URL
    /// 目标编码空间文件夹名（= 空间名，遵循「名称 = 文件夹名」约定）。
    public let folderName: String
    /// 仅用于展示徽标；导入不再筛 Git——空间登记与扫描门槛一致，非 Git 也可成空间。
    public let isGitRepository: Bool
    public let claude: AgentMigrationPlan
    public let codex: AgentMigrationPlan
    /// 记忆计数是否已统计。两阶段 dry-run：planImports 快速出框架（false，
    /// 计数为 .empty 占位），fillMemoryCounts 后台补齐（true）——Codex 归属
    /// 判断需全量扫描会话文件，不挡项目列表出现。
    public let memoryCounted: Bool

    public init(source: URL, destination: URL, folderName: String,
                isGitRepository: Bool,
                claude: AgentMigrationPlan, codex: AgentMigrationPlan,
                memoryCounted: Bool = true) {
        self.source = source
        self.destination = destination
        self.folderName = folderName
        self.isGitRepository = isGitRepository
        self.claude = claude
        self.codex = codex
        self.memoryCounted = memoryCounted
    }

    public var id: String { source.path }

    public var hasAgentMemory: Bool { !claude.isEmpty || !codex.isEmpty }

    /// 挂在真实路径下、不受影响的总量（docs, sessions）。
    public var unaffectedSummary: (docs: Int, sessions: Int) {
        (claude.unaffectedDocs + codex.unaffectedDocs,
         claude.unaffectedSessions + codex.unaffectedSessions)
    }

    public var hasUnaffectedMemory: Bool {
        claude.unaffectedTotal + codex.unaffectedTotal > 0
    }
}

/// 批量导入中单个项目的执行结果。
public struct ExternalProjectImportItemOutcome: Sendable, Equatable, Identifiable {
    public let plan: ExternalProjectImportPlan
    /// 导入（移动 + 登记）失败信息；nil = 编码空间已建好。
    public let importError: String?
    public let migrationResults: [AgentMigrationItemResult]

    public init(plan: ExternalProjectImportPlan, importError: String? = nil,
                migrationResults: [AgentMigrationItemResult] = []) {
        self.plan = plan
        self.importError = importError
        self.migrationResults = migrationResults
    }

    public var id: String { plan.id }

    public var migrationFailures: [AgentMigrationItemResult] {
        migrationResults.filter(\.failed)
    }

    /// 单项完整成功：空间建好且记忆转载无失败。
    public var isComplete: Bool { importError == nil && migrationFailures.isEmpty }
}

/// 批量导入执行结果；存在失败项时可幂等重试（补搬失败项目 + 重转全部记忆）。
public struct ExternalProjectImportOutcome: Sendable, Equatable {
    public let items: [ExternalProjectImportItemOutcome]
    /// 确认时的记忆转载选择——重试沿用同一选择，不能替用户开启或关闭。
    public let migrateMemory: Bool

    public init(items: [ExternalProjectImportItemOutcome], migrateMemory: Bool) {
        self.items = items
        self.migrateMemory = migrateMemory
    }

    public var isComplete: Bool { items.allSatisfy(\.isComplete) }

    public var importFailures: [ExternalProjectImportItemOutcome] {
        items.filter { $0.importError != nil }
    }
}

/// 批量导入进度：逐项目「搬运 → 转载记忆」推进，name 为当前项目名。
public enum ExternalImportProgress: Sendable, Equatable {
    case moving(name: String, completed: Int, total: Int)
    case migrating(name: String, progress: AgentMigrationProgress)
}
