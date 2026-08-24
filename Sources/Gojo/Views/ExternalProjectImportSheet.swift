import SwiftUI
import GojoCore

/// 导入项目窗：把空间外的项目文件夹搬进编码空间（Git 项目，可一并转载
/// 记忆），或以软链导入（任意项目，不动磁盘）。转载失败项留在窗内，可幂等重试。
struct ExternalProjectImportSheet: View {
    @EnvironmentObject private var state: AppState

    private var session: ExternalProjectImportSession? {
        state.externalProjectImportSession
    }

    private var canConfirm: Bool {
        guard let session, session.outcome == nil, !session.executing else { return false }
        return session.plan != nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("导入项目").font(.title2.bold())
            if let session {
                targetRow(session)
                if let plan = session.plan {
                    HStack(spacing: 8) {
                        Text(plan.source.homeAbbreviatedPath)
                            .lineLimit(1).truncationMode(.middle)
                        Image(systemName: "arrow.right")
                            .font(.system(size: 11, weight: .semibold))
                        Text(plan.destination.homeAbbreviatedPath)
                            .lineLimit(1).truncationMode(.middle)
                    }
                    .font(.callout)
                    .foregroundStyle(Color.textSecondary)
                } else {
                    Text(session.source.homeAbbreviatedPath)
                        .font(.callout)
                        .foregroundStyle(Color.textSecondary)
                        .lineLimit(1).truncationMode(.middle)
                }
            }

            modeSection
            memorySection
            progressSection

            if let error = session?.errorMessage {
                Text(error).font(.callout).foregroundStyle(Color.warmAmber)
            }
            outcomeSection

            HStack {
                Spacer()
                Button(session?.outcome == nil ? "取消" : "关闭") {
                    state.dismissExternalProjectImport()
                }
                .keyboardShortcut(.cancelAction)
                .disabled(session?.executing == true)
                if session?.outcome == nil {
                    Button("导入") { state.confirmExternalProjectImport() }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                        .disabled(!canConfirm)
                }
            }
        }
        .padding(20)
        .frame(width: 460)
    }

    // MARK: 目标空间

    /// 目标编码空间行：窗内可切换（执行中/完成后锁定），切换后重算计划。
    private func targetRow(_ session: ExternalProjectImportSession) -> some View {
        HStack(spacing: 8) {
            Text("导入到")
                .font(.callout)
                .foregroundStyle(Color.textTertiary)
            Menu {
                ForEach(state.codingSpaces, id: \.self) { space in
                    Button {
                        state.setImportTarget(space)
                    } label: {
                        if space == session.targetSpace {
                            Label(space.lastPathComponent, systemImage: "checkmark")
                        } else {
                            Text(space.lastPathComponent)
                        }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "folder")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color.lightBlue)
                    Text(session.targetSpace.lastPathComponent)
                        .font(.callout)
                        .foregroundStyle(Color.textSecondary)
                        .lineLimit(1).truncationMode(.middle)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(Color.textTertiary)
                }
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .disabled(session.executing || session.outcome != nil)
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.surface))
    }

    // MARK: 导入形态

    @ViewBuilder private var modeSection: some View {
        if let plan = session?.plan {
            VStack(alignment: .leading, spacing: 8) {
                if plan.isGitRepository {
                    Toggle(isOn: Binding(
                        get: { session?.moveFolder ?? true },
                        set: { state.setImportMoveFolder($0) })) {
                        Text("把文件夹移动到编码空间内（推荐）").font(.callout)
                    }
                    .disabled(session?.executing == true || session?.outcome != nil)
                    if session?.moveFolder == true {
                        Text("移动后项目归空间管理，旧路径下的助手记忆可一并转载")
                            .font(.caption)
                            .foregroundStyle(Color.textTertiary)
                    } else {
                        Text("以软链导入：文件夹留在原位，空间内建立链接")
                            .font(.caption)
                            .foregroundStyle(Color.textTertiary)
                    }
                } else {
                    Label("非 Git 项目以软链导入（文件夹留在原位）",
                          systemImage: "link")
                        .font(.callout)
                        .foregroundStyle(Color.textSecondary)
                    Text("Gojo 按成员文件夹内的 .git 识别移动进来的项目，非 Git 项目搬入后不会显示为成员")
                        .font(.caption)
                        .foregroundStyle(Color.textTertiary)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.surface))
        } else if session?.errorMessage == nil, session?.outcome == nil {
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("正在检测项目与关联记忆…")
                    .font(.caption)
                    .foregroundStyle(Color.textTertiary)
            }
        }
    }

    // MARK: 记忆转载提示（仅移动模式）

    @ViewBuilder private func memoryContent(_ plan: ExternalProjectImportPlan) -> some View {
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
                    set: { state.setImportMigration($0) })) {
                    Text("一并转载到新路径（推荐）").font(.callout)
                }
                .disabled(session?.executing == true || session?.outcome != nil)
                Text("不转载则记忆保留在原处，不再关联导入后的项目")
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

    @ViewBuilder private var memorySection: some View {
        if let plan = session?.plan,
           session?.moveFolder == true, plan.isGitRepository {
            VStack(alignment: .leading, spacing: 8) {
                Text("检测到旧路径下关联的助手记忆：")
                    .font(.callout.weight(.medium))
                memoryContent(plan)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.surface))
        }
    }

    /// 「挂在真实路径、不受影响」的说明行。
    private func unaffectedNote(_ plan: ExternalProjectImportPlan) -> some View {
        let s = plan.unaffectedSummary
        var parts: [String] = []
        if s.docs > 0 { parts.append("\(s.docs) 篇记忆") }
        if s.sessions > 0 { parts.append("\(s.sessions) 个会话") }
        return Label("另有 \(parts.joined(separator: " · ")) 挂在成员真实路径（公共库）下，不受导入影响，无需转载",
                     systemImage: "link")
            .foregroundStyle(Color.textSecondary)
    }

    // MARK: 执行进度

    /// 移动阶段显示不定进度；记忆转载阶段显示确定进度条。
    @ViewBuilder private var progressSection: some View {
        if let session, session.executing {
            if let p = session.migrationProgress {
                VStack(alignment: .leading, spacing: 6) {
                    Text("正在继承记忆（\(p.completed)/\(p.total)）")
                        .font(.callout.weight(.medium))
                    ProgressView(value: p.fraction)
                }
                .padding(.vertical, 2)
            } else {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text(session.outcome == nil ? "正在导入…" : "正在重试转载…")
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
                if outcome.migrationFailures.isEmpty {
                    Label(outcome.linked ? "已以软链导入" : "已导入并转载记忆",
                          systemImage: "checkmark.circle.fill")
                        .font(.callout)
                        .foregroundStyle(Color.lightBlue)
                } else {
                    Text("导入完成，\(outcome.migrationFailures.count) 项记忆转载失败：")
                        .font(.callout.weight(.medium))
                    ForEach(Array(outcome.migrationFailures.prefix(6))) { item in
                        Text("\(item.kind == .claude ? "Claude" : "Codex") · \(item.description) — \(item.error ?? "")")
                            .font(.caption)
                            .foregroundStyle(Color.warmAmber)
                            .lineLimit(2)
                    }
                    Button("重试转载") { state.retryExternalProjectImport() }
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
