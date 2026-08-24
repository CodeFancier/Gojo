import Foundation
import GojoCore

/// 检测（dry-run）阶段：快速校验后项目列表即出现，记忆计数后台补齐。
enum ExternalImportPlanStage {
    /// 已提交后台队列，尚未开始（队列里可能还有其他任务在跑）。
    case queued
    /// 正在校验第 index 项（1 起，共 total 项，当前 name）。
    case checking(index: Int, total: Int, name: String)
    /// 项目列表已出现，正在补第 index 项的记忆计数。
    case counting(index: Int, total: Int, name: String)
}

/// 首页「导入项目」弹出的会话：持多选的外部项目文件夹与根目录、dry-run
/// 导入计划与执行结果。每个文件夹将整体搬进根目录成为新编码空间。
struct ExternalProjectImportSession: Identifiable {
    let id = UUID()
    /// 要导入的外部项目文件夹（NSOpenPanel 多选）。
    let sources: [URL]
    /// 编码空间根目录：所有项目的落点，文件夹本身即新编码空间。
    let root: URL
    /// 确认时是否把挂在旧路径下的 agent 记忆一并转载到新路径（全局开关）。
    var migrateMemory: Bool = true
    /// 后台 dry-run 的导入计划（逐项）；nil = 计算中（或校验失败见 errorMessage）。
    var plan: [ExternalProjectImportPlan]?
    /// 检测阶段：queued → checking（列表出现）→ counting（补记忆计数）。
    var planStage: ExternalImportPlanStage = .queued
    /// 执行结果；存在失败项时留在 sheet 供重试。
    var outcome: ExternalProjectImportOutcome?
    /// dry-run 或导入本身的失败信息（留在 sheet 内展示，不关窗）。
    var errorMessage: String?
    /// 失败原因 = 来源在公共空间内：可解除公共空间设置后重跑（见 Sheet 按钮）。
    var publicSpaceBlocked: Bool = false
    var executing: Bool = false
    /// 执行进度；nil = 尚未开始。
    var progress: ExternalImportProgress?
}
