import Foundation
import GojoCore

/// 首页「导入项目」弹出的会话：持来源与目标空间、dry-run 导入计划与执行结果。
/// 目标空间窗内可切换，切换后清空旧计划重算。
struct ExternalProjectImportSession: Identifiable {
    let id = UUID()
    /// 要导入的外部项目文件夹。
    let source: URL
    /// 目标编码空间。
    var targetSpace: URL
    /// 确认时是否把文件夹搬进空间（Git 项目）；false = 以软链导入。
    var moveFolder: Bool = true
    /// 确认时是否把挂在旧路径下的 agent 记忆一并转载到新路径（仅移动模式）。
    var migrateMemory: Bool = true
    /// 后台 dry-run 的导入计划；nil = 计算中（或校验失败见 errorMessage）。
    var plan: ExternalProjectImportPlan?
    /// 执行结果；migrationFailures 非空时留在 sheet 供重试。
    var outcome: ExternalProjectImportOutcome?
    /// 导入本身的失败信息（留在 sheet 内展示，不关窗）。
    var errorMessage: String?
    var executing: Bool = false
    /// 记忆转载进度；nil = 尚在移动阶段（显示不定进度）。
    var migrationProgress: AgentMigrationProgress?
}
