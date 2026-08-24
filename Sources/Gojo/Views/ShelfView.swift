import SwiftUI

/// 首页：编码空间轮播。
struct ShelfView: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .headline) private var carouselTitleLineHeight: CGFloat = 24
    @ScaledMetric(relativeTo: .caption) private var authorLineHeight: CGFloat = 16

    /// 根目录条整行的占用高度（顶部让位红绿灯/wordmark + 条体 + 下间距）。
    private let rootBarClearance: CGFloat = 84
    private let authorBottomPadding: CGFloat = 12
    private let minimumFocusedCardHeight: CGFloat = 180
    private let paginationHeight: CGFloat = 26

    private var authorClearance: CGFloat {
        authorLineHeight + authorBottomPadding
    }

    private var minimumAccessibleHeight: CGFloat {
        rootBarClearance
            + carouselTitleLineHeight
            + minimumFocusedCardHeight
            + paginationHeight
            + authorClearance
    }

    var body: some View {
        VStack(spacing: 0) {
            CodingSpaceRootBar()
                .padding(.horizontal, 16)
                .padding(.top, 44)
                .padding(.bottom, 8)
            carousel
        }
        .frame(minHeight: dynamicTypeSize.isAccessibilitySize ? minimumAccessibleHeight : nil)
        .background(DomainBackground())
        .overlay(alignment: .topLeading) {
            BrandWordmark(height: 26)
                .padding(.leading, 84)
                .padding(.top, 14)
        }
        .overlay(alignment: .bottomTrailing) {
            AuthorCredit()
                .padding(.trailing, 16)
                .padding(.bottom, authorBottomPadding)
        }
        .overlay(alignment: .topTrailing) {
            HStack(spacing: 10) {
                Button {
                    state.chooseAndImportExternalProject()
                } label: {
                    // SF Symbols 1.0 时代的符号（macOS 11 起必有）：新符号在
                    // 部分系统上渲染空白；带文字胶囊，图标缺席也不失可发现性。
                    HStack(spacing: 5) {
                        Image(systemName: "square.and.arrow.down")
                            .font(.system(size: 12, weight: .medium))
                        Text("导入项目")
                            .font(.system(size: 12, weight: .medium))
                    }
                    .foregroundStyle(Color.textSecondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.lightBlue.opacity(0.12), in: Capsule())
                }
                .buttonStyle(.plain)
                .help("把空间外的项目文件夹移动到根目录并生成新编码空间，可一并迁移助手记忆")
                Button {
                    state.startWorkspaceScan()
                } label: {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Color.textSecondary)
                        .frame(width: 30, height: 30)
                        .background(Color.lightBlue.opacity(0.12), in: Circle())
                        .accessibilityLabel("搜索已存在项目")
                }
                .buttonStyle(.plain)
                .help("搜索编码空间根目录下的已存在项目，登记为独立编码空间")
            }
            .padding(.trailing, 16)
            .padding(.top, 12)
        }
    }

    private var carousel: some View {
        CodingSpaceCarousel()
            .padding(.bottom, authorClearance)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
