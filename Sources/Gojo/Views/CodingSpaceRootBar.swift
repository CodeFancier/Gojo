import SwiftUI
import GojoCore

/// 首页编码空间根目录条：通用根目录位置条的一层封装。
/// 已设根且「更改根目录…」选择不同目录时，由 AppState 弹出切换确认窗。
struct CodingSpaceRootBar: View {
    @EnvironmentObject private var state: AppState

    var body: some View {
        RootLocationBar(
            label: "根目录",
            url: state.codingSpaceRoot,
            chooseTitle: "设置编码空间根目录",
            menuChangeTitle: "更改根目录…",
            accessibilityName: "编码空间根目录",
            onChoose: { state.chooseAndSetCodingSpaceRoot() },
            onReveal: state.codingSpaceRoot == nil ? nil : { state.openCodingSpaceRootInFinder() },
            onClear: { state.clearCodingSpaceRoot() })
    }
}
