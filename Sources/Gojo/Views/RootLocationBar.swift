import SwiftUI

/// 根目录位置条：已设置时显示缩略路径 + 操作菜单（更改/访达/清除，按需提供）；
/// 未设置时显示设置入口。常驻显示，高度恒定避免布局跳动。
/// 首页「编码空间根目录」与公共空间页「公共空间文件夹」共用此样式。
struct RootLocationBar: View {
    /// 条内前缀标签，如「根目录」「公共空间」。
    let label: String
    let url: URL?
    /// 未设置时的按钮文案。
    let chooseTitle: String
    /// 菜单第一项文案。
    let menuChangeTitle: String
    /// 读屏名称（已设置时拼路径），如「编码空间根目录」「公共空间文件夹」。
    let accessibilityName: String
    let onChoose: () -> Void
    /// nil = 不显示「在访达中打开」。
    let onReveal: (() -> Void)?
    /// nil = 不显示「清除」区。
    let onClear: (() -> Void)?

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "externaldrive.fill")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Color.lightBlue)
            if let url {
                Text(label)
                    .font(.caption)
                    .foregroundStyle(Color.textTertiary)
                Menu {
                    Button(menuChangeTitle) { onChoose() }
                    if let onReveal {
                        Button("在访达中打开") { onReveal() }
                    }
                    if let onClear {
                        Divider()
                        Button("清除\(label)", role: .destructive) { onClear() }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(url.homeAbbreviatedPath)
                            .font(.callout)
                            .foregroundStyle(Color.textSecondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(Color.textTertiary)
                    }
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
            } else {
                Button(chooseTitle) { onChoose() }
                    .buttonStyle(.plain)
                    .font(.callout)
                    .foregroundStyle(Color.textTertiary)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(Color.surface, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.cardStroke))
        .frame(maxWidth: 560)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(url == nil ? chooseTitle : "\(accessibilityName)，\(url?.path ?? "")")
    }
}

extension URL {
    /// home 前缀缩略为 ~，长路径保持原样交给 truncationMode(.middle)。
    var homeAbbreviatedPath: String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let path = self.path
        if path == home { return "~" }
        if path.hasPrefix(home + "/") { return "~" + path.dropFirst(home.count) }
        return path
    }
}
