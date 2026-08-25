import AppKit
import Foundation
@preconcurrency import GojoCore

@MainActor
final class AppState: ObservableObject {
    @Published var publicProjects: [PublicProject] = []
    @Published var publicSpaceEntries: [PublicSpaceEntry] = []
    @Published var codingSpaces: [URL] = []
    @Published var membersByPath: [String: [ScannedMember]] = [:]
    @Published var pendingMembersByPath: [String: [PendingCodingSpaceMember]] = [:]
    @Published var route: Route = .shelf
    @Published var busyMembers: Set<String> = []
    @Published var errorMessage: String?
    @Published var codingSpaceDeletionSession: CodingSpaceDeletionSession?
    @Published var workspaceScanSession: WorkspaceScanSession?
    @Published var codingSpaceNamingSession: CodingSpaceNamingSession?
    @Published var codingSpaceRenameSession: CodingSpaceRenameSession?
    @Published var codingSpaceRootSwitchSession: CodingSpaceRootSwitchSession?
    @Published var externalProjectImportSession: ExternalProjectImportSession?

    let manager: WorkspaceManager
    let store: ConfigStore
    private let launcher = ExternalAppLauncher()
    private let memoryReader = AgentMemoryReader()
    /// 所有耗时操作走同一条串行队列：WorkspaceManager 的写入是「读清单→改→整文件写回」，
    /// 两个并发操作落在同一编码空间会互相覆盖，导致成员从清单消失。串行化根治。
    private let asyncQueue = DispatchQueue(label: "io.gojo.workspace.serial")

    init() {
        self.store = ConfigStore()
        self.manager = WorkspaceManager(configStore: store)
        reload()
    }

    func reload() {
        let index = store.loadIndex()
        codingSpaces = index.codingSpacePaths.map { URL(fileURLWithPath: $0) }
        publicProjects = (try? manager.publicProjects()) ?? []
        publicSpaceEntries = (try? manager.publicSpaceEntries()) ?? []
        var m: [String: [ScannedMember]] = [:]
        for space in codingSpaces {
            m[space.path] = (try? manager.scanMembers(in: space)) ?? []
        }
        membersByPath = m
        // reload 重建后成员的本地改动标记被清零，补齐当前领域（启动时在
        // 展示柜，不触发，避免全量空间的 git 子进程拖慢启动）。
        if case .codingSpace(let space) = route {
            refreshMemberStatus(in: space)
        }
    }

    /// 正在补状态的空间（防重入：reload 与进入领域可能接连触发）。
    private var memberStatusRefreshing = Set<String>()

    /// 后台补齐某空间成员的「有本地改动」（未提交或未推送）。软链接成员
    /// 不提供 git 操作，不查。走 asyncQueue 与写操作串行，避免并发 git。
    func refreshMemberStatus(in space: URL) {
        let key = space.path
        guard !memberStatusRefreshing.contains(key) else { return }
        memberStatusRefreshing.insert(key)
        let snapshot = membersByPath[key] ?? []
        let manager = self.manager
        asyncQueue.async { [weak self] in
            var fresh: [String: Bool] = [:]
            for member in snapshot {
                switch member.form {
                case .standalone, .publicGit:
                    fresh[member.folderName] =
                        (try? manager.memberHasLocalChanges(folderName: member.folderName,
                                                            in: space)) ?? false
                case .publicSymlink, .externalSymlink:
                    break
                }
            }
            DispatchQueue.main.async {
                guard let self else { return }
                self.memberStatusRefreshing.remove(key)
                // 只更新仍存在的成员，不整体覆盖，避免抹掉并发加入的新成员。
                guard var current = self.membersByPath[key] else { return }
                for i in current.indices {
                    if let flag = fresh[current[i].folderName] {
                        current[i].hasLocalChanges = flag
                    }
                }
                self.membersByPath[key] = current
            }
        }
    }

    /// 瞬时操作：同步执行后立即 reload。
    func run(_ action: () throws -> Void) {
        do { try action(); reload() }
        catch { errorMessage = error.localizedDescription }
    }

    // MARK: 异步执行

    func busyKey(space: URL, folder: String) -> String { "\(space.path)\u{1}\(folder)" }
    func isBusy(space: URL, folder: String) -> Bool {
        busyMembers.contains(busyKey(space: space, folder: folder))
    }

    /// 耗时操作：入串行队列，开始前标 busy，完成/失败后清 busy 并 reload。
    func runAsync(space: URL, folder: String, onFinish: @escaping () -> Void = {},
                  _ work: @escaping () throws -> Void) {
        let key = busyKey(space: space, folder: folder)
        guard !busyMembers.contains(key) else { return }
        busyMembers.insert(key)
        asyncQueue.async { [weak self] in
            let failureMessage: String?
            do {
                try work()
                failureMessage = nil
            } catch {
                failureMessage = error.localizedDescription
            }
            DispatchQueue.main.async {
                guard let self else { return }
                self.busyMembers.remove(key)
                if let failureMessage {
                    self.errorMessage = failureMessage
                }
                onFinish()
                self.reload()
            }
        }
    }

    func members(in space: URL) -> [ScannedMember] {
        membersByPath[space.path] ?? []
    }

    func pendingMembers(in space: URL) -> [PendingCodingSpaceMember] {
        pendingMembersByPath[space.path] ?? []
    }

    var publicSpaceFolder: URL? { try? manager.publicSpaceURL() }

    // MARK: 编码空间根目录
    var codingSpaceRoot: URL? { manager.codingSpaceRootURL() }
    /// 首次设置直接落盘；已设根且换了目录时走切换确认窗（可一并转移空间与记忆）。
    func chooseAndSetCodingSpaceRoot() {
        guard let url = pickFolder(message: "选择编码空间根目录") else { return }
        guard let oldRoot = codingSpaceRoot?.standardizedFileURL else {
            run { try manager.setCodingSpaceRoot(url) }
            return
        }
        let newRoot = url.standardizedFileURL
        guard oldRoot.path != newRoot.path else { return }
        startCodingSpaceRootSwitch(from: oldRoot, to: newRoot)
    }
    func clearCodingSpaceRoot() {
        run { try manager.clearCodingSpaceRoot() }
    }
    func openCodingSpaceRootInFinder() {
        guard let root = codingSpaceRoot else { return }
        run { try launcher.launch(.finder, path: root) }
    }

    // MARK: 编码空间根目录切换

    /// 打开切换确认窗并后台 dry-run 转移计划（待转移空间清单 + 记忆计数）。
    func startCodingSpaceRootSwitch(from oldRoot: URL, to newRoot: URL) {
        let session = CodingSpaceRootSwitchSession(oldRoot: oldRoot, newRoot: newRoot)
        codingSpaceRootSwitchSession = session
        let sessionID = session.id
        let manager = self.manager
        asyncQueue.async { [weak self] in
            let plan = manager.planCodingSpaceRootSwitch(from: oldRoot, to: newRoot)
            DispatchQueue.main.async {
                guard let self, self.codingSpaceRootSwitchSession?.id == sessionID else { return }
                self.codingSpaceRootSwitchSession?.plan = plan
            }
        }
    }

    func setRootSwitchMoveSpaces(_ on: Bool) {
        codingSpaceRootSwitchSession?.moveSpaces = on
    }

    func setRootSwitchMigration(_ on: Bool) {
        codingSpaceRootSwitchSession?.migrateMemory = on
    }

    func dismissCodingSpaceRootSwitch() {
        guard codingSpaceRootSwitchSession?.executing != true else { return }
        codingSpaceRootSwitchSession = nil
    }

    /// 确认切换：逐空间搬运（可选）→ 根路径切换 → 记忆转载（可选）；
    /// 全部成功直接关窗，有失败项留在窗内供重试。当前在被移动空间内时路由跟随新路径。
    func confirmCodingSpaceRootSwitch() {
        guard let session = codingSpaceRootSwitchSession,
              !session.executing, session.outcome == nil, session.plan != nil else { return }
        let moveSpaces = session.moveSpaces
        let migrateMemory = session.migrateMemory
        let oldRoot = session.oldRoot
        let newRoot = session.newRoot
        let sessionID = session.id
        codingSpaceRootSwitchSession?.executing = true
        let manager = self.manager
        let onProgress: @Sendable (RootSwitchProgress) -> Void = { [weak self] progress in
            DispatchQueue.main.async {
                guard let self, self.codingSpaceRootSwitchSession?.id == sessionID else { return }
                self.codingSpaceRootSwitchSession?.progress = progress
            }
        }
        asyncQueue.async { [weak self] in
            do {
                let outcome = try manager.switchCodingSpaceRoot(
                    from: oldRoot, to: newRoot,
                    moveSpaces: moveSpaces, migrateMemory: migrateMemory,
                    onProgress: onProgress)
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.followRoute(afterMoving: outcome.moved)
                    if outcome.isComplete {
                        self.codingSpaceRootSwitchSession = nil
                    } else if self.codingSpaceRootSwitchSession?.id == sessionID {
                        self.codingSpaceRootSwitchSession?.executing = false
                        self.codingSpaceRootSwitchSession?.outcome = outcome
                    }
                    self.reload()
                }
            } catch {
                DispatchQueue.main.async {
                    guard let self, self.codingSpaceRootSwitchSession?.id == sessionID else { return }
                    self.codingSpaceRootSwitchSession?.executing = false
                    self.codingSpaceRootSwitchSession?.errorMessage = error.localizedDescription
                    // 根路径切换抛错前可能已有空间搬完，刷新列表反映实际状态。
                    self.reload()
                }
            }
        }
    }

    /// 失败后的幂等重试（根路径已切换，只补空间搬运与记忆转载）。
    func retryCodingSpaceRootSwitch() {
        guard let session = codingSpaceRootSwitchSession,
              let outcome = session.outcome, !session.executing else { return }
        let sessionID = session.id
        codingSpaceRootSwitchSession?.executing = true
        let manager = self.manager
        let onProgress: @Sendable (RootSwitchProgress) -> Void = { [weak self] progress in
            DispatchQueue.main.async {
                guard let self, self.codingSpaceRootSwitchSession?.id == sessionID else { return }
                self.codingSpaceRootSwitchSession?.progress = progress
            }
        }
        asyncQueue.async { [weak self] in
            do {
                let newOutcome = try manager.retryCodingSpaceRootSwitch(
                    outcome, onProgress: onProgress)
                DispatchQueue.main.async {
                    guard let self, self.codingSpaceRootSwitchSession?.id == sessionID else { return }
                    self.followRoute(afterMoving: newOutcome.moved)
                    if newOutcome.isComplete {
                        self.codingSpaceRootSwitchSession = nil
                    } else {
                        self.codingSpaceRootSwitchSession?.executing = false
                        self.codingSpaceRootSwitchSession?.outcome = newOutcome
                    }
                    self.reload()
                }
            } catch {
                DispatchQueue.main.async {
                    guard let self, self.codingSpaceRootSwitchSession?.id == sessionID else { return }
                    self.codingSpaceRootSwitchSession?.executing = false
                    self.codingSpaceRootSwitchSession?.errorMessage = error.localizedDescription
                }
            }
        }
    }

    /// 当前路由在被移动的空间内时，跟随到新路径。
    private func followRoute(afterMoving moved: [RootSwitchSpace]) {
        guard case .codingSpace(let current) = route else { return }
        let currentPath = current.standardizedFileURL.path
        if let space = moved.first(where: { $0.oldURL.path == currentPath }) {
            route = .codingSpace(space.newURL)
        }
    }

    // MARK: 公共空间
    func chooseAndSetPublicSpace() {
        guard let url = pickFolder(message: "选择公共空间文件夹") else { return }
        run { try manager.setPublicSpace(url) }
    }
    func openPublicSpaceInFinder() {
        guard let space = publicSpaceFolder else { return }
        run { try launcher.launch(.finder, path: space) }
    }
    func addPublicProject(name: String, url: String) {
        run { try manager.addPublicProject(name: name, url: url) }
    }
    func clonePublicProject(_ id: UUID) {
        guard let space = publicSpaceFolder,
              let proj = publicProjects.first(where: { $0.id == id }) else { return }
        let manager = self.manager
        runAsync(space: space, folder: proj.name) {
            try manager.clonePublicProject(id: id)
        }
    }
    func removePublicProject(_ id: UUID) {
        guard let space = publicSpaceFolder,
              let project = publicProjects.first(where: { $0.id == id }) else { return }
        let manager = self.manager
        runAsync(space: space, folder: project.name) {
            try manager.removePublicProject(id: id)
        }
    }
    func promoteNestedPublicProject(_ project: NestedPublicProject) {
        promotePublicProject(relativePath: project.id)
    }
    func promotePublicProject(relativePath: String) {
        run { try manager.promotePublicProject(relativePath: relativePath) }
    }

    // MARK: 编码空间
    /// 新建编码空间：已设根目录 → 只弹命名 sheet，确认后在根目录下建同名文件夹；
    /// 未设根目录 → 保持 NSOpenPanel 选目录流程。
    func createCodingSpace() {
        if manager.codingSpaceRootURL() != nil {
            codingSpaceNamingSession = CodingSpaceNamingSession()
        } else {
            guard let url = pickFolder(message: "选择/新建编码空间文件夹") else { return }
            run { try manager.createCodingSpace(name: url.lastPathComponent, at: url) }
        }
    }
    /// 命名 sheet 确认：在根目录下创建空间（重名自动 _2/_3）。
    func confirmCodingSpaceCreation() {
        guard let session = codingSpaceNamingSession else { return }
        let name = WorkspaceManager.sanitizedFolderName(session.name)
        guard !name.isEmpty else { return }
        codingSpaceNamingSession = nil
        let manager = self.manager
        run {
            guard let root = manager.codingSpaceRootURL() else { return }
            _ = try manager.createCodingSpace(named: name, underRoot: root)
        }
    }
    func dismissCodingSpaceNaming() { codingSpaceNamingSession = nil }
    func setCodingSpaceName(_ name: String) { codingSpaceNamingSession?.name = name }

    // MARK: 外部项目导入

    /// 首页「导入项目」：未设根目录先选根目录，再多选项目文件夹 → 窗内
    /// dry-run → 确认。每个文件夹将整体搬进根目录成为新编码空间。
    func chooseAndImportExternalProject() {
        let root: URL
        if let existing = manager.codingSpaceRootURL() {
            root = existing
        } else {
            guard let picked = pickFolder(message: "选择编码空间根目录（项目将导入其下）") else { return }
            root = picked
            do { try manager.setCodingSpaceRoot(picked) }
            catch { errorMessage = error.localizedDescription; return }
            reload()
        }
        guard let urls = pickFolders(message: "选择要导入的项目文件夹（可多选）"),
              !urls.isEmpty else { return }
        externalProjectImportSession = ExternalProjectImportSession(sources: urls, root: root)
        runImportPlan()
    }

    /// 后台 dry-run：两阶段——快速校验（来源/目标名/Git）出项目列表，
    /// 随后逐项补记忆计数（Codex 归属要全量扫描会话文件，不挡列表出现）。
    private func runImportPlan() {
        guard let session = externalProjectImportSession else { return }
        let sessionID = session.id
        let sources = session.sources
        let root = session.root
        let manager = self.manager
        // 重跑（如解除公共空间后）：清上一轮的失败标记。
        externalProjectImportSession?.errorMessage = nil
        externalProjectImportSession?.publicSpaceBlocked = false
        asyncQueue.async { [weak self] in
            GojoLog.info("检测任务出队开始（此前可能排在其他后台任务后）")
            let onChecking: @Sendable (Int, Int, String) -> Void = { index, total, name in
                DispatchQueue.main.async {
                    guard let self, self.externalProjectImportSession?.id == sessionID else { return }
                    self.externalProjectImportSession?.planStage = .checking(index: index, total: total, name: name)
                }
            }
            let onCounting: @Sendable (Int, Int, String) -> Void = { index, total, name in
                DispatchQueue.main.async {
                    guard let self, self.externalProjectImportSession?.id == sessionID else { return }
                    self.externalProjectImportSession?.planStage = .counting(index: index, total: total, name: name)
                }
            }
            do {
                let quick = try manager.planExternalProjectImports(
                    of: sources, underRoot: root, onItemStart: onChecking)
                DispatchQueue.main.async {
                    guard let self, self.externalProjectImportSession?.id == sessionID else { return }
                    self.externalProjectImportSession?.plan = quick
                }
                // 第二阶段失败只影响计数展示，不阻断导入。
                let full = manager.fillExternalImportMemoryCounts(quick, onItemStart: onCounting)
                DispatchQueue.main.async {
                    guard let self, self.externalProjectImportSession?.id == sessionID else { return }
                    self.externalProjectImportSession?.plan = full
                }
            } catch {
                GojoLog.info("检测失败：\(error)")
                // 公共空间拦截可由用户解除后重跑，窗内提供按钮。
                var publicSpaceBlocked = false
                if case WorkspaceError.importSourceInsidePublicSpace = error {
                    publicSpaceBlocked = true
                }
                DispatchQueue.main.async {
                    guard let self, self.externalProjectImportSession?.id == sessionID else { return }
                    self.externalProjectImportSession?.errorMessage = error.localizedDescription
                    self.externalProjectImportSession?.publicSpaceBlocked = publicSpaceBlocked
                }
            }
        }
    }

    func setImportMigration(_ on: Bool) { externalProjectImportSession?.migrateMemory = on }

    /// 导入被「来源在公共空间内」拦下时，用户确认弃用公共空间：解除设置
    /// 后用同一批来源重跑检测。磁盘与各空间软链不动；若软链目标仓库恰好
    /// 被搬走，引用自然断开——用户已在此按钮上确认接受。
    func removePublicSpaceAndContinueImport() {
        guard let session = externalProjectImportSession,
              session.publicSpaceBlocked, !session.executing else { return }
        do {
            try manager.clearPublicSpace()
        } catch {
            externalProjectImportSession?.errorMessage = error.localizedDescription
            return
        }
        reload()
        runImportPlan()
    }

    func dismissExternalProjectImport() {
        guard externalProjectImportSession?.executing != true else { return }
        externalProjectImportSession = nil
    }

    /// 确认导入：逐项搬进根目录建成新编码空间（可选转载记忆）。
    /// 全部成功直接关窗，失败项留在窗内供重试。
    func confirmExternalProjectImport() {
        guard let session = externalProjectImportSession,
              !session.executing, session.outcome == nil,
              let plans = session.plan else { return }
        let migrateMemory = session.migrateMemory
        let sessionID = session.id
        externalProjectImportSession?.executing = true
        let manager = self.manager
        let onProgress: @Sendable (ExternalImportProgress) -> Void = { [weak self] progress in
            DispatchQueue.main.async {
                guard let self, self.externalProjectImportSession?.id == sessionID else { return }
                self.externalProjectImportSession?.progress = progress
            }
        }
        asyncQueue.async { [weak self] in
            let outcome = manager.importExternalProjects(
                plans, migrateMemory: migrateMemory, onProgress: onProgress)
            DispatchQueue.main.async {
                guard let self else { return }
                if outcome.isComplete, self.externalProjectImportSession?.id == sessionID {
                    self.externalProjectImportSession = nil
                } else if self.externalProjectImportSession?.id == sessionID {
                    self.externalProjectImportSession?.executing = false
                    self.externalProjectImportSession?.outcome = outcome
                }
                self.reload()
            }
        }
    }

    /// 失败项的幂等重试（导入已尽力完成）。
    func retryExternalProjectImport() {
        guard let session = externalProjectImportSession,
              let outcome = session.outcome, !session.executing else { return }
        let sessionID = session.id
        externalProjectImportSession?.executing = true
        let manager = self.manager
        let onProgress: @Sendable (ExternalImportProgress) -> Void = { [weak self] progress in
            DispatchQueue.main.async {
                guard let self, self.externalProjectImportSession?.id == sessionID else { return }
                self.externalProjectImportSession?.progress = progress
            }
        }
        asyncQueue.async { [weak self] in
            let newOutcome = manager.retryExternalProjectImport(outcome, onProgress: onProgress)
            DispatchQueue.main.async {
                guard let self, self.externalProjectImportSession?.id == sessionID else { return }
                self.externalProjectImportSession?.executing = false
                if newOutcome.isComplete {
                    self.externalProjectImportSession = nil
                } else {
                    self.externalProjectImportSession?.outcome = newOutcome
                }
                // 补搬建成的空间要即时出现在首页列表。
                self.reload()
            }
        }
    }

    // MARK: 编码空间重命名

    /// 打开重命名 sheet 并后台 dry-run 转载计划（计数只依赖旧路径侧，
    /// 打开后改名无需重算）。
    func startCodingSpaceRename(_ space: URL) {
        let session = CodingSpaceRenameSession(
            space: space,
            currentName: space.lastPathComponent,
            name: space.lastPathComponent)
        codingSpaceRenameSession = session
        let sessionID = session.id
        let manager = self.manager
        asyncQueue.async { [weak self] in
            let plan = try? manager.planCodingSpaceRename(at: space, to: session.name)
            DispatchQueue.main.async {
                guard let self, self.codingSpaceRenameSession?.id == sessionID else { return }
                self.codingSpaceRenameSession?.plan = plan
            }
        }
    }

    func setCodingSpaceRenameName(_ name: String) {
        codingSpaceRenameSession?.name = name
    }

    func setCodingSpaceRenameMigration(_ on: Bool) {
        codingSpaceRenameSession?.migrateMemory = on
    }

    func dismissCodingSpaceRename() {
        guard codingSpaceRenameSession?.migrating != true else { return }
        codingSpaceRenameSession = nil
    }

    /// 确认重命名：改目录 + 更新登记；迁移全部成功直接关窗，有失败项留在
    /// 窗内供重试。当前在该空间内时路由跟随新路径。
    func confirmCodingSpaceRename() {
        guard let session = codingSpaceRenameSession,
              !session.migrating, session.outcome == nil else { return }
        let name = WorkspaceManager.sanitizedFolderName(session.name)
        guard !name.isEmpty, name != session.currentName else { return }
        let migrate = session.migrateMemory
        let space = session.space
        let sessionID = session.id
        codingSpaceRenameSession?.migrating = true
        let manager = self.manager
        let onProgress: @Sendable (AgentMigrationProgress) -> Void = { [weak self] progress in
            DispatchQueue.main.async {
                guard let self, self.codingSpaceRenameSession?.id == sessionID else { return }
                self.codingSpaceRenameSession?.migrationProgress = progress
            }
        }
        asyncQueue.async { [weak self] in
            do {
                let outcome = try manager.renameCodingSpace(
                    at: space, to: name, migrateMemory: migrate, onProgress: onProgress)
                DispatchQueue.main.async {
                    guard let self else { return }
                    if case .codingSpace(let u) = self.route,
                       u.standardizedFileURL.path == outcome.oldURL.path {
                        self.route = .codingSpace(outcome.newURL)
                    }
                    if outcome.migrationFailures.isEmpty {
                        self.codingSpaceRenameSession = nil
                    } else if self.codingSpaceRenameSession?.id == sessionID {
                        self.codingSpaceRenameSession?.migrating = false
                        self.codingSpaceRenameSession?.outcome = outcome
                    }
                    self.reload()
                }
            } catch {
                DispatchQueue.main.async {
                    guard let self, self.codingSpaceRenameSession?.id == sessionID else { return }
                    self.codingSpaceRenameSession?.migrating = false
                    self.codingSpaceRenameSession?.errorMessage = error.localizedDescription
                }
            }
        }
    }

    /// 转载失败后的幂等重试（重命名已完成）。
    func retryCodingSpaceMemoryMigration() {
        guard let session = codingSpaceRenameSession,
              let outcome = session.outcome, !session.migrating else { return }
        let sessionID = session.id
        codingSpaceRenameSession?.migrating = true
        let manager = self.manager
        let onProgress: @Sendable (AgentMigrationProgress) -> Void = { [weak self] progress in
            DispatchQueue.main.async {
                guard let self, self.codingSpaceRenameSession?.id == sessionID else { return }
                self.codingSpaceRenameSession?.migrationProgress = progress
            }
        }
        asyncQueue.async { [weak self] in
            let results = manager.retryCodingSpaceMemoryMigration(
                from: outcome.oldURL, to: outcome.newURL, onProgress: onProgress)
            DispatchQueue.main.async {
                guard let self, self.codingSpaceRenameSession?.id == sessionID else { return }
                self.codingSpaceRenameSession?.migrating = false
                self.codingSpaceRenameSession?.outcome = CodingSpaceRenameOutcome(
                    oldURL: outcome.oldURL, newURL: outcome.newURL,
                    migrationResults: results)
            }
        }
    }
    func removeCodingSpace(_ space: URL, mode: CodingSpaceRemovalMode) {
        let manager = self.manager
        runAsync(space: space, folder: "__coding_space__") {
            try manager.removeCodingSpace(at: space, mode: mode)
        }
    }
    func prepareCodingSpaceDeletion(_ space: URL) {
        do {
            let items = try manager.codingSpaceRemovalItems(at: space)
            guard !items.isEmpty else {
                // 文件夹已被外部删除时无需展示一个无法执行的空任务列表，直接清理登记。
                try manager.removeCodingSpace(at: space, mode: .unregisterOnly)
                reload()
                return
            }
            codingSpaceDeletionSession = CodingSpaceDeletionSession(
                space: space, tasks: items.map { CodingSpaceDeletionTask(item: $0) })
        } catch {
            errorMessage = error.localizedDescription
        }
    }
    func dismissCodingSpaceDeletion() {
        guard codingSpaceDeletionSession?.phase != .deleting else { return }
        codingSpaceDeletionSession = nil
    }
    func unregisterPreparedCodingSpace() {
        guard let session = codingSpaceDeletionSession else { return }
        codingSpaceDeletionSession = nil
        removeCodingSpace(session.space, mode: .unregisterOnly)
    }
    func trashPreparedCodingSpace() {
        guard var session = codingSpaceDeletionSession, session.phase == .review else { return }
        session.phase = .deleting
        codingSpaceDeletionSession = session
        let sessionID = session.id
        let space = session.space
        let tasks = session.tasks
        let manager = self.manager

        asyncQueue.async { [weak self] in
            var rootMoved = false
            for task in tasks {
                DispatchQueue.main.async {
                    self?.updateDeletionTask(task.id, in: sessionID, status: .running)
                }
                do {
                    try manager.moveCodingSpaceRemovalItemToTrash(task.item, in: space)
                    if task.item.isRoot { rootMoved = true }
                    DispatchQueue.main.async {
                        self?.updateDeletionTask(task.id, in: sessionID, status: .completed)
                    }
                } catch {
                    let message = error.localizedDescription
                    DispatchQueue.main.async {
                        self?.updateDeletionTask(task.id, in: sessionID, status: .failed(message))
                    }
                }
            }

            if rootMoved {
                try? manager.removeCodingSpace(at: space, mode: .unregisterOnly)
            }
            DispatchQueue.main.async {
                guard let self else { return }
                if self.codingSpaceDeletionSession?.id == sessionID {
                    self.codingSpaceDeletionSession?.phase = .finished
                }
                self.reload()
            }
        }
    }

    private func updateDeletionTask(_ taskID: String, in sessionID: UUID,
                                    status: CodingSpaceDeletionTaskStatus) {
        guard codingSpaceDeletionSession?.id == sessionID,
              let index = codingSpaceDeletionSession?.tasks.firstIndex(where: { $0.id == taskID })
        else { return }
        codingSpaceDeletionSession?.tasks[index].status = status
    }
    func addPublicToSpace(_ space: URL, projectId: UUID, mode: MemberMode) {
        guard let project = publicProjects.first(where: { $0.id == projectId }) else { return }
        let folder = project.name
        guard !isBusy(space: space, folder: folder) else { return }

        var pendingMembers = pendingMembers(in: space)
        pendingMembers.removeAll { $0.folderName == folder }
        pendingMembers.append(PendingCodingSpaceMember(
            projectID: projectId,
            folderName: folder,
            mode: mode
        ))
        pendingMembersByPath[space.path] = pendingMembers

        let manager = self.manager
        runAsync(space: space, folder: folder, onFinish: { [weak self] in
            self?.removePendingMember(folder: folder, from: space)
        }) {
            try manager.addPublicProjectToSpace(projectId: projectId, mode: mode, in: space)
        }
    }

    private func removePendingMember(folder: String, from space: URL) {
        guard var pendingMembers = pendingMembersByPath[space.path] else { return }
        pendingMembers.removeAll { $0.folderName == folder }
        if pendingMembers.isEmpty {
            pendingMembersByPath.removeValue(forKey: space.path)
        } else {
            pendingMembersByPath[space.path] = pendingMembers
        }
    }
    func removeMember(_ folderName: String, from space: URL) {
        let manager = self.manager
        runAsync(space: space, folder: folderName) {
            try manager.removeMember(folderName: folderName, in: space)
        }
    }
    func memberHasLocalChanges(_ space: URL, folderName: String) -> Bool {
        (try? manager.memberHasLocalChanges(folderName: folderName, in: space)) ?? false
    }
    func switchToGit(_ space: URL, folderName: String) {
        let manager = self.manager
        runAsync(space: space, folder: folderName) {
            try manager.switchToGit(folderName: folderName, in: space)
        }
    }
    func switchToSymlink(_ space: URL, folderName: String) {
        let manager = self.manager
        runAsync(space: space, folder: folderName) {
            try manager.switchToSymlink(folderName: folderName, in: space)
        }
    }
    func branches(_ space: URL, folderName: String) -> [String] {
        (try? manager.listBranches(folderName: folderName, in: space)) ?? []
    }
    func setBranch(_ space: URL, folderName: String, branch: String) {
        run { try manager.setBranch(branch, folderName: folderName, in: space) }
    }
    func syncMember(_ space: URL, folderName: String) {
        let manager = self.manager
        runAsync(space: space, folder: folderName) {
            try manager.syncMember(folderName: folderName, in: space)
        }
    }

    // MARK: 终端 / 访达
    var terminalPreference: TerminalApp {
        get { store.loadIndex().terminalPreference }
        set { var i = store.loadIndex(); i.terminalPreference = newValue; try? store.saveIndex(i) }
    }
    var selectedFolderURL: URL? {
        switch route {
        case .publicSpace: return publicSpaceFolder
        case .codingSpace(let u): return u
        case .shelf, .shelfDropping: return nil
        }
    }
    func openInTerminal() {
        guard let url = selectedFolderURL else {
            // 首页等路线没有选中目录，明确提示而不是静默无反应
            // （偏好此时已被菜单处理程序写入，用户会以为点了没效果）。
            errorMessage = "当前页面没有可打开的文件夹，请先进入一个空间"
            return
        }
        run { try launcher.launch(.terminal(terminalPreference), path: url) }
    }
    func openInFinder() {
        guard let url = selectedFolderURL else { return }
        run { try launcher.launch(.finder, path: url) }
    }

    // MARK: 指定空间快捷打开（首页焦点卡）

    func openInTerminal(space: URL) {
        run { try launcher.launch(.terminal(terminalPreference), path: space) }
    }

    func openInFinder(space: URL) {
        run { try launcher.launch(.finder, path: space) }
    }

    // MARK: 助手记忆 / 历史会话
    /// 后台读取某目录（成员或编码空间根）下 Claude/Codex 的记忆与会话快照，读完回主线程。
    func loadAgentMemory(projectURL: URL, kind: AgentKind,
                         completion: @escaping (AgentMemorySnapshot) -> Void) {
        let reader = memoryReader
        asyncQueue.async {
            let snap = reader.snapshot(for: kind, projectPath: projectURL)
            DispatchQueue.main.async { completion(snap) }
        }
    }

    /// 后台读取空间级记忆总览（空间根 + 各成员的两 agent 计数），读完回主线程。
    func loadSpaceMemorySummary(_ space: URL,
                                completion: @escaping (SpaceMemorySummary?) -> Void) {
        let reader = memoryReader
        asyncQueue.async {
            let summary = reader.spaceMemorySummary(in: space)
            DispatchQueue.main.async { completion(summary) }
        }
    }

    /// 在偏好终端里 resume 指定会话（cd 到该目录后执行 claude/codex resume）。
    func resumeSession(projectURL: URL, kind: AgentKind, sessionId: String) {
        let term = terminalPreference
        do { try launcher.resume(kind, sessionId: sessionId, cwd: projectURL, terminal: term) }
        catch { errorMessage = error.localizedDescription }
    }

    // MARK: 搜索根目录下的已存在项目

    /// 列出编码空间根目录下的已存在文件夹，等待用户勾选登记。
    func startWorkspaceScan() {
        guard let root = manager.codingSpaceRootURL() else {
            errorMessage = "请先在首页顶部设置编码空间根目录，再搜索已存在项目"
            return
        }
        let session = WorkspaceScanSession()
        workspaceScanSession = session
        let sessionID = session.id
        let manager = self.manager
        asyncQueue.async { [weak self] in
            let folders = (try? manager.existingProjectFolders(underRoot: root)) ?? []
            let results = folders.map {
                WorkspaceScanResult(project: $0, isSelected: true, status: .idle)
            }
            DispatchQueue.main.async {
                guard let self, self.workspaceScanSession?.id == sessionID else { return }
                self.workspaceScanSession?.results = results
                self.workspaceScanSession?.phase = .review
            }
        }
    }

    func dismissWorkspaceScan() {
        guard workspaceScanSession?.phase != .importing else { return }
        workspaceScanSession = nil
    }

    func toggleScanResult(_ id: String) {
        guard let i = workspaceScanSession?.results.firstIndex(where: { $0.id == id }) else { return }
        workspaceScanSession?.results[i].isSelected.toggle()
    }

    /// 全选/取消全选。传 visibleIDs 时只作用于当前搜索可见项（隐藏项勾选态保持不变）。
    func selectAllScanResults(_ select: Bool, visibleIDs: Set<String>? = nil) {
        guard var session = workspaceScanSession else { return }
        for i in session.results.indices {
            if let visibleIDs, !visibleIDs.contains(session.results[i].id) { continue }
            session.results[i].isSelected = select
        }
        workspaceScanSession = session
    }

    /// 把勾选的文件夹逐个原位登记为独立编码空间（名称=文件夹名，只写入
    /// .gojo 清单，不移动、不复制原文件）。
    func importScannedWorkspaces() {
        guard let session = workspaceScanSession else { return }
        let targets = session.selectedForImport
        guard !targets.isEmpty else { return }
        let sessionID = session.id
        workspaceScanSession?.phase = .importing
        let manager = self.manager

        asyncQueue.async { [weak self] in
            for result in targets {
                DispatchQueue.main.async {
                    self?.updateScanResult(result.id, in: sessionID, status: .registering)
                }
                do {
                    guard FileManager.default.fileExists(atPath: result.project.url.path) else {
                        throw WorkspaceError.codingSpaceFolderMissing(result.project.name)
                    }
                    try manager.createCodingSpace(name: result.project.name, at: result.project.url)
                    DispatchQueue.main.async {
                        self?.updateScanResult(result.id, in: sessionID, status: .registered)
                    }
                } catch {
                    let msg = error.localizedDescription
                    DispatchQueue.main.async {
                        self?.updateScanResult(result.id, in: sessionID, status: .failed(msg))
                    }
                }
            }
            DispatchQueue.main.async {
                guard let self else { return }
                if self.workspaceScanSession?.id == sessionID {
                    self.workspaceScanSession?.phase = .finished
                }
                self.reload()
            }
        }
    }

    private func updateScanResult(_ id: String, in sessionID: UUID,
                                  status: WorkspaceScanResultStatus) {
        guard workspaceScanSession?.id == sessionID,
              let i = workspaceScanSession?.results.firstIndex(where: { $0.id == id })
        else { return }
        workspaceScanSession?.results[i].status = status
    }

    // MARK: 工具
    func pickFolder(message: String) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.message = message
        return panel.runModal() == .OK ? panel.url : nil
    }

    /// 多选文件夹面板（外部项目导入用）。
    func pickFolders(message: String) -> [URL]? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.message = message
        return panel.runModal() == .OK ? panel.urls : nil
    }
}
