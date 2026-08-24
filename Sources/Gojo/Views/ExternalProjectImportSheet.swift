import SwiftUI
import GojoCore

/// 导入项目窗：把空间外的项目文件夹（多选）逐个搬进编码空间根目录，文件夹
/// 本身成为新编码空间；挂在旧路径下的助手记忆可一并转载。单项失败不阻断
/// 其余，失败项留在窗内，可幂等重试。
struct ExternalProjectImportSheet: View {
    @EnvironmentObject private var state: AppState
    @State private var confirmingPublicSpaceRemoval = false

    private var session: ExternalProjectImportSession? {
        state.externalProjectImportSession
    }

    private var canConfirm: Bool {
        guard let session, session.outcome == nil, !session.executing else { return false }
        return session.plan != nil
    }

    /// 任一项目检测到旧路径记忆时才显示全局转载开关。
    private var anyMemory: Bool {
        session?.plan?.contains(where: \.hasAgentMemory) == true
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("导入项目").font(.title2.bold())
            if let session {
                rootRow(session)
                if let plans = session.plan {
                    projectList(plans)
                    countingRow
                    memorySection
                } else if let error = session.errorMessage {
                    // 检测失败：报错代替转圈，让窗看起来是「失败了」而非「卡住了」。
                    VStack(alignment: .leading, spacing: 10) {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .font(.callout)
                            .foregroundStyle(Color.warmAmber)
                        if session.publicSpaceBlocked {
                            Button("移除公共空间…") {
                                confirmingPublicSpaceRemoval = true
                            }
                            .controlSize(.small)
                            Text("将解除公共空间设置（磁盘文件不动），随后继续导入；仍被编码空间软链引用的仓库搬走后，引用会断开")
                                .font(.caption)
                                .foregroundStyle(Color.textTertiary)
                                .alert("移除公共空间设置？", isPresented: $confirmingPublicSpaceRemoval) {
                                    Button("移除并继续导入", role: .destructive) {
                                        state.removePublicSpaceAndContinueImport()
                                    }
                                    Button("取消", role: .cancel) {}
                                } message: {
                                    Text("仅解除公共空间的设置记录，不删除任何文件——公共仓库、清单、编码空间软链全部保留，之后可随时在公共空间页重新指定同一文件夹恢复。")
                                }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Color.surface))
                } else {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        switch session.planStage {
                        case .queued:
                            Text("正在排队等待检测…")
                        case .checking(let index, let total, let name):
                            Text("正在检测 \(name)（\(index)/\(total)）…")
                        case .counting:
                            Text("正在统计关联记忆…")
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(Color.textTertiary)
                }
            }

            progressSection

            if let error = session?.errorMessage, session?.plan != nil {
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

    // MARK: 根目录

    /// 落点行：所有项目统一导入根目录下（文件夹本身即新编码空间），不可切换。
    private func rootRow(_ session: ExternalProjectImportSession) -> some View {
        HStack(spacing: 8) {
            Text("导入到根目录")
                .font(.callout)
                .foregroundStyle(Color.textTertiary)
            Image(systemName: "folder")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Color.lightBlue)
            Text(session.root.homeAbbreviatedPath)
                .font(.callout)
                .foregroundStyle(Color.textSecondary)
                .lineLimit(1).truncationMode(.middle)
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.surface))
    }

    // MARK: 项目列表

    /// 逐项展示 源 → 目标（重名避让后的实际空间名）、Git 徽标与记忆计数。
    private func projectList(_ plans: [ExternalProjectImportPlan]) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(plans) { plan in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text(plan.source.lastPathComponent)
                                .font(.callout.weight(.medium))
                                .foregroundStyle(Color.textPrimary)
                            if plan.folderName != plan.source.lastPathComponent {
                                Text("→ \(plan.folderName)")
                                    .font(.callout)
                                    .foregroundStyle(Color.warmAmber)
                            }
                            if plan.isGitRepository {
                                Text("Git")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(Color.lightBlue)
                                    .padding(.horizontal, 5).padding(.vertical, 1)
                                    .background(Capsule().fill(Color.lightBlue.opacity(0.12)))
                            }
                            Spacer()
                            Text(plan.destination.homeAbbreviatedPath)
                                .font(.caption)
                                .foregroundStyle(Color.textTertiary)
                                .lineLimit(1).truncationMode(.head)
                        }
                        memoryLine(plan)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Color.surface))
                }
            }
        }
        .frame(maxHeight: 220)
    }

    @ViewBuilder private func memoryLine(_ plan: ExternalProjectImportPlan) -> some View {
        if !plan.memoryCounted {
            // 两阶段 dry-run：列表先出，记忆计数后台统计中。
            HStack(spacing: 6) {
                ProgressView().controlSize(.mini)
                Text("正在统计关联记忆…")
            }
            .font(.caption)
            .foregroundStyle(Color.textTertiary)
        } else if plan.hasAgentMemory {
            HStack(spacing: 10) {
                if !plan.claude.isEmpty {
                    Label("Claude \(plan.claude.memoryDocs) 记忆 · \(plan.claude.sessions) 会话",
                          systemImage: "brain.head.profile")
                        .foregroundStyle(Color.warmAmber)
                }
                if !plan.codex.isEmpty {
                    Label("Codex \(plan.codex.sessions) 会话",
                          systemImage: "chevron.left.forwardslash.chevron.right")
                        .foregroundStyle(Color.lightBlue)
                }
                Spacer()
            }
            .font(.caption)
        } else {
            Text("未检测到旧路径下的记忆")
                .font(.caption)
                .foregroundStyle(Color.textTertiary)
        }
    }

    /// 列表出现后的统计进度行（全部统计完隐藏）。
    @ViewBuilder private var countingRow: some View {
        if let session, case .counting(let index, let total, let name) = session.planStage {
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("正在统计 \(name) 的关联记忆（\(index)/\(total)）…")
            }
            .font(.caption)
            .foregroundStyle(Color.textTertiary)
        }
    }

    // MARK: 记忆转载（全局开关）

    @ViewBuilder private var memorySection: some View {
        if anyMemory {
            VStack(alignment: .leading, spacing: 5) {
                Toggle(isOn: Binding(
                    get: { session?.migrateMemory ?? true },
                    set: { state.setImportMigration($0) })) {
                    Text("一并把记忆转载到新路径（推荐）").font(.callout)
                }
                .disabled(session?.executing == true || session?.outcome != nil)
                Text("不转载则记忆保留在原处，不再关联导入后的项目")
                    .font(.caption)
                    .foregroundStyle(Color.textTertiary)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.surface))
        }
    }

    // MARK: 执行进度

    /// 搬运阶段显示当前项目与序号；记忆转载阶段显示确定进度条。
    @ViewBuilder private var progressSection: some View {
        if let session, session.executing, let progress = session.progress {
            switch progress {
            case .moving(let name, let completed, let total):
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("正在导入\(name.isEmpty ? "" : " \(name)")（\(min(completed + 1, total))/\(total)）…")
                        .font(.caption)
                        .foregroundStyle(Color.textTertiary)
                }
            case .migrating(let name, let p):
                VStack(alignment: .leading, spacing: 6) {
                    Text("\(name) · 正在继承记忆（\(p.completed)/\(p.total)）")
                        .font(.callout.weight(.medium))
                    ProgressView(value: p.fraction)
                }
                .padding(.vertical, 2)
            }
        }
    }

    // MARK: 执行结果

    @ViewBuilder private var outcomeSection: some View {
        if let outcome = session?.outcome {
            VStack(alignment: .leading, spacing: 6) {
                if outcome.isComplete {
                    Label("已全部导入并转载记忆", systemImage: "checkmark.circle.fill")
                        .font(.callout)
                        .foregroundStyle(Color.lightBlue)
                } else {
                    if !outcome.importFailures.isEmpty {
                        Text("\(outcome.importFailures.count) 个项目导入失败：")
                            .font(.callout.weight(.medium))
                        ForEach(outcome.importFailures) { item in
                            Text("\(item.plan.source.lastPathComponent) — \(item.importError ?? "")")
                                .font(.caption)
                                .foregroundStyle(Color.warmAmber)
                                .lineLimit(2)
                        }
                    }
                    let migrationFailures = outcome.items.flatMap(\.migrationFailures)
                    if !migrationFailures.isEmpty {
                        Text("\(migrationFailures.count) 项记忆转载失败：")
                            .font(.callout.weight(.medium))
                        ForEach(Array(migrationFailures.prefix(6))) { item in
                            Text("\(item.kind == .claude ? "Claude" : "Codex") · \(item.description) — \(item.error ?? "")")
                                .font(.caption)
                                .foregroundStyle(Color.warmAmber)
                                .lineLimit(2)
                        }
                    }
                    Button("重试") { state.retryExternalProjectImport() }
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
