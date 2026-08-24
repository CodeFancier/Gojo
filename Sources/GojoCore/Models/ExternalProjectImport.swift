import Foundation

/// 外部项目导入 dry-run 计划：目标位置 + 形态检测 + 记忆计数概览。
public struct ExternalProjectImportPlan: Sendable, Equatable {
    public let source: URL
    public let destination: URL
    public let folderName: String
    /// 含 .git 才能以移动方式导入（扫描端普通目录按 .git 识别成员）；
    /// 非 Git 项目只能以软链导入，否则搬进来不会显示为成员。
    public let isGitRepository: Bool
    public let claude: AgentMigrationPlan
    public let codex: AgentMigrationPlan

    public init(source: URL, destination: URL, folderName: String,
                isGitRepository: Bool,
                claude: AgentMigrationPlan, codex: AgentMigrationPlan) {
        self.source = source
        self.destination = destination
        self.folderName = folderName
        self.isGitRepository = isGitRepository
        self.claude = claude
        self.codex = codex
    }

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

/// 导入执行结果；migrationFailures 非空时可幂等重试（移动/软链已完成）。
public struct ExternalProjectImportOutcome: Sendable, Equatable {
    public let source: URL
    public let destination: URL
    /// 软链模式：未移动文件夹，只在空间内建了链接。
    public let linked: Bool
    public let migrationResults: [AgentMigrationItemResult]

    public init(source: URL, destination: URL, linked: Bool,
                migrationResults: [AgentMigrationItemResult] = []) {
        self.source = source
        self.destination = destination
        self.linked = linked
        self.migrationResults = migrationResults
    }

    public var migrationFailures: [AgentMigrationItemResult] {
        migrationResults.filter(\.failed)
    }

    public var isComplete: Bool { migrationFailures.isEmpty }
}
