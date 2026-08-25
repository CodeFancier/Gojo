import Foundation

/// 编码空间成员的运行态形态（扫描得到，不落盘）。
public enum MemberForm: Hashable {
    case standalone              // 含 .git、未绑定公共项目
    case publicGit(UUID)         // 含 .git、绑定公共项目（Git 模式）
    case publicSymlink(UUID)     // 符号链接指向公共项目
    case externalSymlink(String) // 未绑定、指向外部现存目录目标的符号链接（存目标绝对路径，不要求 .git）
}

public struct ScannedMember: Identifiable, Hashable {
    public var folderName: String
    /// git 仓库实时分支；读不到为 nil
    public var branch: String?
    public var form: MemberForm
    /// 有未提交或未推送改动（仅 git 形态成员；扫描时不查——每成员 2–3 条
    /// git 子进程会拖慢启动，由 UI 层进入领域后异步补齐，默认 false）。
    public var hasLocalChanges: Bool = false

    public var id: String { folderName }

    public init(folderName: String, form: MemberForm, branch: String?) {
        self.folderName = folderName
        self.form = form
        self.branch = branch
    }
}
