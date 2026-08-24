import Foundation

/// 换根计划/执行中的一个编码空间条目：旧根下登记、磁盘存在的空间。
public struct RootSwitchSpace: Sendable, Equatable, Identifiable {
    public let name: String
    public let oldURL: URL
    public let newURL: URL

    public var id: String { oldURL.path }

    public init(name: String, oldURL: URL, newURL: URL) {
        self.name = name
        self.oldURL = oldURL
        self.newURL = newURL
    }
}

/// 换根执行进度：先逐空间搬运文件夹，再逐单位转载记忆。
public enum RootSwitchProgress: Sendable, Equatable {
    case moving(completed: Int, total: Int)
    case migrating(AgentMigrationProgress)
}

/// 换根 dry-run 计划：待转移空间清单 + 冲突/失联说明 + 记忆计数概览。
public struct CodingSpaceRootSwitchPlan: Sendable, Equatable {
    public let oldRoot: URL
    public let newRoot: URL
    /// 旧根下已登记且磁盘存在、可搬运的空间。
    public let spaces: [RootSwitchSpace]
    /// 新根下已存在同名文件夹的空间（执行时计入失败清单、留在原处，可重试）。
    public let conflicts: [RootSwitchSpace]
    /// 旧根下已登记但磁盘不存在的空间名（登记将跟随根切换，无文件夹可搬）。
    public let missing: [String]
    public let claude: AgentMigrationPlan
    public let codex: AgentMigrationPlan

    public init(oldRoot: URL, newRoot: URL, spaces: [RootSwitchSpace],
                conflicts: [RootSwitchSpace], missing: [String],
                claude: AgentMigrationPlan, codex: AgentMigrationPlan) {
        self.oldRoot = oldRoot
        self.newRoot = newRoot
        self.spaces = spaces
        self.conflicts = conflicts
        self.missing = missing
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

/// 单个空间的搬运结果；error 为 nil 即成功。
public struct RootSwitchMoveResult: Sendable, Equatable, Identifiable {
    public let space: RootSwitchSpace
    public let error: String?

    public var id: String { space.id }
    public var failed: Bool { error != nil }

    public init(space: RootSwitchSpace, error: String?) {
        self.space = space
        self.error = error
    }
}

/// 换根执行结果；moveFailures / migrationFailures 非空时可整体幂等重试。
public struct CodingSpaceRootSwitchOutcome: Sendable, Equatable {
    public let oldRoot: URL
    public let newRoot: URL
    /// 搬运成功的空间（记忆转载的受影响路径对按此展开）。
    public let moved: [RootSwitchSpace]
    public let moveFailures: [RootSwitchMoveResult]
    public let migrationResults: [AgentMigrationItemResult]

    public init(oldRoot: URL, newRoot: URL, moved: [RootSwitchSpace],
                moveFailures: [RootSwitchMoveResult],
                migrationResults: [AgentMigrationItemResult] = []) {
        self.oldRoot = oldRoot
        self.newRoot = newRoot
        self.moved = moved
        self.moveFailures = moveFailures
        self.migrationResults = migrationResults
    }

    public var migrationFailures: [AgentMigrationItemResult] {
        migrationResults.filter(\.failed)
    }

    public var isComplete: Bool { moveFailures.isEmpty && migrationFailures.isEmpty }
}
