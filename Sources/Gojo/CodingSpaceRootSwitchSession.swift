import Foundation
import GojoCore

/// 首页根目录条「更改根目录…」弹出的会话：持新旧根、dry-run 转移计划与执行结果。
struct CodingSpaceRootSwitchSession: Identifiable {
    let id = UUID()
    let oldRoot: URL
    let newRoot: URL
    /// 确认时是否把旧根下的空间文件夹搬到新根（不搬则仅切换默认落点）。
    var moveSpaces: Bool = true
    /// 确认时是否把各空间挂在旧路径下的 agent 记忆一并转载到新路径。
    var migrateMemory: Bool = true
    /// 后台 dry-run 的转移计划；nil = 计算中。
    var plan: CodingSpaceRootSwitchPlan?
    /// 执行结果；失败项非空时留在 sheet 供重试。
    var outcome: CodingSpaceRootSwitchOutcome?
    /// 切换本身的失败信息（留在 sheet 内展示，不关窗）。
    var errorMessage: String?
    var executing: Bool = false
    /// 执行进度；nil = 尚未开始执行。
    var progress: RootSwitchProgress?
}
