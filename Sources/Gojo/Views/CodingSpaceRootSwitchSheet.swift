import SwiftUI
import GojoCore

/// 切换编码空间根目录窗：列出旧根下待转移的空间与关联记忆，确认后逐空间
/// 搬运到新根（可选）并转载记忆（可选）。失败项留在窗内，可幂等重试。
struct CodingSpaceRootSwitchSheet: View {
    @EnvironmentObject private var state: AppState

    private var session: CodingSpaceRootSwitchSession? {
        state.codingSpaceRootSwitchSession
    }

    private var canConfirm: Bool {
        guard let session, session.outcome == nil, !session.executing else { return false }
        return session.plan != nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("切换编码空间根目录").font(.title2.bold())
            if let session {
                HStack(spacing: 8) {
                    Text(session.oldRoot.homeAbbreviatedPath)
                        .lineLimit(1).truncationMode(.middle)
                    Image(systemName: "arrow.right")
                        .font(.system(size: 11, weight: .semibold))
                    Text(session.newRoot.homeAbbreviatedPath)
                        .lineLimit(1).truncationMode(.middle)
                }
                .font(.callout)
                .foregroundStyle(Color.textSecondary)
            }

            planSection
            progressSection

            if let error = session?.errorMessage {
                Text(error).font(.callout).foregroundStyle(Color.warmAmber)
            }
            outcomeSection

            HStack {
                Spacer()
                Button(session?.outcome == nil ? "取消" : "关闭") {
                    state.dismissCodingSpaceRootSwitch()
                }
                .keyboardShortcut(.cancelAction)
                .disabled(session?.executing == true)
                if session?.outcome == nil {
                    Button("切换") { state.confirmCodingSpaceRootSwitch() }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                        .disabled(!canConfirm)
                }
            }
        }
        .padding(20)
        .frame(width: 460)
    }

    // MARK: 转移计划

    @ViewBuilder private var planSection: some View {
        if let plan = session?.plan {
            VStack(alignment: .leading, spacing: 8) {
                if plan.spaces.isEmpty {
                    Text("旧根目录下没有已登记的编码空间，仅切换根目录设置")
                        .font(.callout)
                        .foregroundStyle(Color.textSecondary)
                } else {
                    Text("将把 \(plan.spaces.count) 个编码空间转移到新根目录：")
                        .font(.callout.weight(.medium))
                    Text(spaceNames(plan.spaces.map(\.name)))
                        .font(.callout)
                        .foregroundStyle(Color.textSecondary)
                        .lineLimit(2)
                }
                if !plan.conflicts.isEmpty {
                    Label("新根目录下已存在同名文件夹，这些空间将留在原处：\(plan.conflicts.map(\.name).joined(separator: "、"))",
                          systemImage: "exclamationmark.triangle")
                        .foregroundStyle(Color.warmAmber)
                }
                if !plan.missing.isEmpty {
                    Label("另有 \(plan.missing.count) 个登记空间的文件夹已不存在，登记将一并指向新根",
                          systemImage: "questionmark.folder")
                        .foregroundStyle(Color.textSecondary)
                }
                if !plan.spaces.isEmpty {
                    Toggle(isOn: Binding(
                        get: { session?.moveSpaces ?? true },
                        set: { state.setRootSwitchMoveSpaces($0) })) {
                        Text("转移空间文件夹到新根目录（推荐）").font(.callout)
                    }
                    .disabled(session?.executing == true || session?.outcome != nil)
                    if session?.moveSpaces == true {
                        memorySection(plan)
                    } else {
                        Text("不搬运则空间留在原处，记忆保持关联原路径")
                            .font(.caption)
                            .foregroundStyle(Color.textTertiary)
                    }
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.surface))
        } else if session?.outcome == nil {
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("正在检测待转移空间与关联记忆…")
                    .font(.caption)
                    .foregroundStyle(Color.textTertiary)
            }
        }
    }

    /// 记忆转载提示（形态与重命名窗一致）。
    @ViewBuilder private func memorySection(_ plan: CodingSpaceRootSwitchPlan) -> some View {
        if plan.hasAgentMemory {
            VStack(alignment: .leading, spacing: 5) {
                if !plan.claude.isEmpty {
                    Label("Claude：\(plan.claude.memoryDocs) 篇记忆 · \(plan.claude.sessions) 个会话",
                          systemImage: "brain.head.profile")
                        .foregroundStyle(Color.warmAmber)
                }
                if !plan.codex.isEmpty {
                    Label("Codex：\(plan.codex.sessions) 个会话",
                          systemImage: "chevron.left.forwardslash.chevron.right")
                        .foregroundStyle(Color.lightBlue)
                }
                if plan.hasUnaffectedMemory {
                    unaffectedNote(plan)
                }
                Toggle(isOn: Binding(
                    get: { session?.migrateMemory ?? true },
                    set: { state.setRootSwitchMigration($0) })) {
                    Text("一并转载助手记忆（推荐）").font(.callout)
                }
                .disabled(session?.executing == true || session?.outcome != nil)
                Text("不转载则记忆保留在原处，不再关联转移后的空间")
                    .font(.caption)
                    .foregroundStyle(Color.textTertiary)
            }
            .font(.callout)
        } else if plan.hasUnaffectedMemory {
            unaffectedNote(plan)
        } else {
            Text("未检测到旧路径下的 Claude / Codex 记忆")
                .font(.caption)
                .foregroundStyle(Color.textTertiary)
        }
    }

    /// 「挂在真实路径、不受影响」的说明行。
    private func unaffectedNote(_ plan: CodingSpaceRootSwitchPlan) -> some View {
        let s = plan.unaffectedSummary
        var parts: [String] = []
        if s.docs > 0 { parts.append("\(s.docs) 篇记忆") }
        if s.sessions > 0 { parts.append("\(s.sessions) 个会话") }
        return Label("另有 \(parts.joined(separator: " · ")) 挂在成员真实路径（公共库）下，不受转移影响，无需转载",
                     systemImage: "link")
            .foregroundStyle(Color.textSecondary)
    }

    /// 空间名罗列：全部显示，超长交给 lineLimit 截断。
    private func spaceNames(_ names: [String]) -> String {
        names.joined(separator: "、")
    }

    // MARK: 执行进度

    @ViewBuilder private var progressSection: some View {
        if let session, session.executing {
            if let progress = session.progress {
                switch progress {
                case .moving(let completed, let total):
                    VStack(alignment: .leading, spacing: 6) {
                        Text("正在转移空间（\(completed)/\(total)）")
                            .font(.callout.weight(.medium))
                        ProgressView(value: total > 0 ? Double(completed) / Double(total) : 1)
                    }
                    .padding(.vertical, 2)
                case .migrating(let p):
                    VStack(alignment: .leading, spacing: 6) {
                        Text("正在继承记忆（\(p.completed)/\(p.total)）")
                            .font(.callout.weight(.medium))
                        ProgressView(value: p.fraction)
                    }
                    .padding(.vertical, 2)
                }
            } else {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("正在切换…")
                        .font(.caption)
                        .foregroundStyle(Color.textTertiary)
                }
            }
        }
    }

    // MARK: 执行结果

    @ViewBuilder private var outcomeSection: some View {
        if let outcome = session?.outcome {
            VStack(alignment: .leading, spacing: 6) {
                if outcome.moved.isEmpty && outcome.moveFailures.isEmpty {
                    Label("根目录已切换", systemImage: "checkmark.circle.fill")
                        .font(.callout)
                        .foregroundStyle(Color.lightBlue)
                } else {
                    Label("已转移 \(outcome.moved.count) 个空间，根目录已切换",
                          systemImage: "checkmark.circle.fill")
                        .font(.callout)
                        .foregroundStyle(Color.lightBlue)
                }
                if !outcome.moveFailures.isEmpty {
                    Text("\(outcome.moveFailures.count) 个空间转移失败：")
                        .font(.callout.weight(.medium))
                    ForEach(Array(outcome.moveFailures.prefix(6))) { failure in
                        Text("\(failure.space.name) — \(failure.error ?? "")")
                            .font(.caption)
                            .foregroundStyle(Color.warmAmber)
                            .lineLimit(2)
                    }
                }
                if !outcome.migrationFailures.isEmpty {
                    Text("\(outcome.migrationFailures.count) 项记忆转载失败：")
                        .font(.callout.weight(.medium))
                    ForEach(Array(outcome.migrationFailures.prefix(6))) { item in
                        Text("\(item.kind == .claude ? "Claude" : "Codex") · \(item.description) — \(item.error ?? "")")
                            .font(.caption)
                            .foregroundStyle(Color.warmAmber)
                            .lineLimit(2)
                    }
                }
                if !outcome.isComplete {
                    Button("重试") { state.retryCodingSpaceRootSwitch() }
                        .controlSize(.small)
                        .disabled(session?.executing == true)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.surface))
        }
    }
}
