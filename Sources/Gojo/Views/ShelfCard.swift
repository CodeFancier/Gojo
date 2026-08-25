import SwiftUI
import GojoCore

/// 展示柜卡片。焦点态放大发光 + 成员缩略墙；侧卡态缩小去饱和只留名字。
struct ShelfCard: View {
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

    var body: some View {
        let size = focused ? focusedSize : sideSize

        Group {
            switch item {
            case .newSpace: newCard
            default:        spaceCard
            }
        }
        .frame(width: size.width, height: size.height)
        // 焦点卡背后的领域环：以卡 frame 为中心，可溢出绘制；相邻卡绘制在
        // 其上层，自然遮住环伸过去的边缘。
        .background {
            if focused, case .coding = item {
                DomainRings(cardHeight: size.height,
                            breathe: breathe,
                            reduceMotion: reduceMotion)
                    .transition(.opacity)
            }
        }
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

    /// 焦点卡：眉标 + 圆润大标题 + 等宽计数 + 成员胶囊墙；
    /// 侧卡去图标只留名字（去饱和态下名字即身份）。
    private var spaceCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            if focused {
                eyebrow
            }
            Text(title)
                .font(focused ? .domainHeroTitle : .domainSideTitle)
                .foregroundStyle(Color.textPrimary)
                .lineLimit(focused ? 2 : 1)
                .padding(.top, focused ? 4 : 0)
            if focused {
                metaRow
                    .padding(.top, 6)
                if !dynamicTypeSize.isAccessibilitySize {
                    thumbnailWall
                        .padding(.top, 12)
                }
                Spacer(minLength: 0)
            }
        }
        .padding(focused ? 16 : 13)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(cardBackground)
        .overlay(cardBorder)
        .shadow(color: focused ? Color.coreBlue.opacity(0.45) : .clear,
                radius: focused ? 22 : 0, y: 8)
    }

    /// 眉标：卡片身份小标签，字距拉开的弱化文字，取代旧的行内图标。
    private var eyebrow: some View {
        Text("编码空间")
            .font(.caption.weight(.medium))
            .tracking(1.8)
            .foregroundStyle(Color.textTertiary)
    }

    /// 计数行：等宽数字提亮一档，与说明文字拉开层级。
    private var metaRow: some View {
        HStack(spacing: 4) {
            Text("\(members.count)")
                .font(.system(.subheadline, design: .monospaced).weight(.semibold))
                .foregroundStyle(Color.textSecondary)
            Text("个项目")
                .font(.subheadline)
                .foregroundStyle(Color.textTertiary)
        }
    }

    /// 成员缩略墙：图标 + 文件夹名小胶囊，超出收 +N。
    private var thumbnailWall: some View {
        let maxShown = 4
        let shown = members.prefix(maxShown)
        let extra = members.count - shown.count
        return FlowRow(spacing: 5) {
            ForEach(Array(shown), id: \.folderName) { m in
                HStack(spacing: 4) {
                    SourceBadgeIcon(kind: SourceIconKind(m.form), size: 14,
                                    badgeBackground: Color.chrome)
                    Text(m.folderName)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(Color.textSecondary)
                        .lineLimit(1)
                }
                .padding(.horizontal, 6).padding(.vertical, 3)
                .background(Color.surface, in: Capsule())
            }
            if extra > 0 {
                Text("+\(extra)")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(Color.textTertiary)
                    .padding(.horizontal, 7).padding(.vertical, 3)
                    .background(Color.surface, in: Capsule())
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

/// 焦点卡背后的「领域环」：两圈以卡为中心的低透明度同心细环，从 logo 的
/// 聚合环推导，是首页的签名元素。透明度随卡的呼吸状态缓动明灭，
/// reduceMotion 时固定低值不闪。整体可独立删除回退，无其他耦合。
private struct DomainRings: View {
    let cardHeight: CGFloat
    let breathe: Bool
    let reduceMotion: Bool

    var body: some View {
        ZStack {
            ring(diameter: cardHeight + 30,
                 opacity: glowing ? 0.28 : 0.20)
            ring(diameter: cardHeight + 58,
                 opacity: glowing ? 0.12 : 0.08)
        }
        .animation(reduceMotion ? nil : Motion.breathe, value: breathe)
    }

    /// 呼吸上半程环更亮；reduceMotion 或非呼吸态回落到静态低值。
    private var glowing: Bool { breathe && !reduceMotion }

    private func ring(diameter: CGFloat, opacity: Double) -> some View {
        Circle()
            .strokeBorder(Color.lightBlue, lineWidth: 1)
            .opacity(opacity)
            .frame(width: diameter, height: diameter)
    }
}

/// 简易流式换行布局，用于成员缩略墙。
struct FlowRow: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0
        for sub in subviews {
            let sz = sub.sizeThatFits(.unspecified)
            if x + sz.width > maxWidth, x > 0 {
                x = 0; y += rowHeight + spacing; rowHeight = 0
            }
            x += sz.width + spacing
            rowHeight = max(rowHeight, sz.height)
        }
        return CGSize(width: maxWidth == .infinity ? x : maxWidth, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for sub in subviews {
            let sz = sub.sizeThatFits(.unspecified)
            if x + sz.width > bounds.maxX, x > bounds.minX {
                x = bounds.minX; y += rowHeight + spacing; rowHeight = 0
            }
            sub.place(at: CGPoint(x: x, y: y), anchor: .topLeading, proposal: .unspecified)
            x += sz.width + spacing
            rowHeight = max(rowHeight, sz.height)
        }
    }
}
