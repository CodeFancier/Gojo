import SwiftUI
import GojoCore

/// 展示柜卡片。焦点态是「预览型 hero」：眉标 + 大标题 + 成员预览行 +
/// 终端/访达快捷行——不进领域也能看内容、直接开工；侧卡只留名字。
struct ShelfCard: View {
    @EnvironmentObject var state: AppState
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    let item: ShelfItem
    let focused: Bool
    let focusedSize: CGSize
    let sideSize: CGSize
    /// 编码空间成员（仅 .coding 用）
    var members: [ScannedMember] = []
    var reduceMotion: Bool = false

    @State private var breathe = false

    private var title: String {
        switch item {
        case .coding(let url): return url.lastPathComponent
        case .newSpace: return "新建编码空间"
        }
    }

    /// 焦点卡对应的空间（预览与快捷操作用；新建卡为 nil）。
    private var spaceURL: URL? {
        guard case .coding(let url) = item else { return nil }
        return url
    }

    var body: some View {
        let size = focused ? focusedSize : sideSize

        Group {
            switch item {
            case .newSpace: newCard
            default:        spaceCard
            }
        }
        .frame(width: size.width, height: size.height)
        .opacity(focused ? 1 : 0.42)
        .saturation(focused ? 1 : 0.5)
        .offset(y: (focused && breathe && !reduceMotion) ? -4 : 0)
        .animation(reduceMotion ? nil : Motion.domain, value: size)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(Motion.breathe) { breathe = true }
        }
    }

    // MARK: 编码空间卡

    private var spaceCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            if focused {
                eyebrow
                Text(title)
                    .font(.domainHeroTitle)
                    .foregroundStyle(Color.textPrimary)
                    .lineLimit(2)
                    .padding(.top, 4)
                if dynamicTypeSize.isAccessibilitySize {
                    // 辅助功能字号：预览行与操作行放不下，退化为计数。
                    Text("\(members.count) 个项目")
                        .font(.subheadline)
                        .foregroundStyle(Color.textTertiary)
                        .padding(.top, 8)
                } else {
                    previewSection
                        .padding(.top, 12)
                    Spacer(minLength: 10)
                    quickActions
                }
            } else {
                Text(title)
                    .font(.domainSideTitle)
                    .foregroundStyle(Color.textPrimary)
                    .lineLimit(1)
            }
        }
        .padding(focused ? 16 : 13)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(cardBackground)
        .overlay(cardBorder)
        .shadow(color: focused ? Color.coreBlue.opacity(0.45) : .clear,
                radius: focused ? 22 : 0, y: 8)
    }

    /// 眉标：卡片身份小标签，字距拉开的弱化文字。
    private var eyebrow: some View {
        Text("编码空间")
            .font(.caption.weight(.medium))
            .tracking(1.8)
            .foregroundStyle(Color.textTertiary)
    }

    // MARK: 成员预览

    /// 发丝线 + 成员预览行。行数随卡高自适应：扣除眉标/标题/操作行的固定
    /// 开销（约 150pt），每行约 22pt，最少 2 行、最多 6 行。
    private var previewSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            Rectangle().fill(Color.hairline).frame(height: 1)
            VStack(alignment: .leading, spacing: 1) {
                ForEach(visibleMembers, id: \.folderName) { m in
                    memberRow(m)
                }
                if hiddenCount > 0 {
                    Text("+\(hiddenCount) 个更多项目")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(Color.textMuted)
                        .frame(height: 18, alignment: .leading)
                }
                if members.isEmpty {
                    Text("空领域——进入后从公共项目栏拖入项目")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.textMuted)
                        .padding(.top, 6)
                }
            }
            .padding(.top, 8)
        }
    }

    private var maxPreviewRows: Int {
        let rows = Int((focusedSize.height - 150) / 22)
        return min(6, max(2, rows))
    }

    private var visibleMembers: [ScannedMember] {
        Array(members.prefix(maxPreviewRows))
    }

    private var hiddenCount: Int {
        members.count - visibleMembers.count
    }

    private func memberRow(_ m: ScannedMember) -> some View {
        HStack(spacing: 6) {
            SourceBadgeIcon(kind: SourceIconKind(m.form), size: 13,
                            badgeBackground: Color.chrome)
            Text(m.folderName)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Color.textSecondary)
                .lineLimit(1)
                .layoutPriority(1)
            Spacer(minLength: 8)
            if let b = m.branch {
                Text(b)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(Color.textMuted)
                    .lineLimit(1)
            }
        }
        .frame(height: 21)
    }

    // MARK: 快捷操作

    /// 底部快捷行：不进领域直接开终端/访达，打开该空间根目录。
    @ViewBuilder private var quickActions: some View {
        if let url = spaceURL {
            HStack(spacing: 4) {
                QuickChip(symbol: "terminal", label: "终端") {
                    state.openInTerminal(space: url)
                }
                QuickChip(symbol: "folder", label: "访达") {
                    state.openInFinder(space: url)
                }
                Spacer(minLength: 0)
            }
        }
    }

    // MARK: 新建卡

    private var newCard: some View {
        VStack(spacing: 8) {
            Image(systemName: "plus")
                .font(.system(size: focused ? 30 : 22, weight: .semibold))
                .foregroundStyle(Color.lightBlue)
            Text("新建编码空间")
                .font(.caption.weight(.medium))
                .foregroundStyle(Color.textTertiary)
                .multilineTextAlignment(.center)
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous)
            .fill(Color.surface))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
            .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
            .foregroundStyle(Color.lightBlue.opacity(focused ? 0.6 : 0.3)))
    }

    // MARK: 装饰

    private var cardBackground: some View {
        RoundedRectangle(cornerRadius: 16, style: .continuous)
            .fill(focused
                  ? LinearGradient(colors: [Color.coreBlue.opacity(0.16), Color.surface],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                  : LinearGradient(colors: [Color.surface, Color.surface],
                                   startPoint: .top, endPoint: .bottom))
    }

    private var cardBorder: some View {
        RoundedRectangle(cornerRadius: 16, style: .continuous)
            .strokeBorder(focused ? Color.lightBlue.opacity(0.45) : Color.cardStroke,
                          lineWidth: 1)
    }
}

/// 焦点卡底部快捷胶囊。不用 Button：整卡在轮播里是一个 Button，嵌套 Button
/// 的事件仲裁不稳定；tap 手势 + isButton 特性即可（TerminalPickerButton 同款经验）。
private struct QuickChip: View {
    let symbol: String
    let label: String
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .medium))
            Text(label)
                .font(.system(size: 10.5, weight: .medium))
        }
        .foregroundStyle(hovering ? Color.textPrimary : Color.textSecondary)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(hovering ? Color.surface : Color.surface.opacity(0.5), in: Capsule())
        .contentShape(Capsule())
        .onTapGesture(perform: action)
        .onHover { hovering = $0 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityAddTraits(.isButton)
    }
}
