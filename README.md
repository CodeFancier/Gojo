# Gojo

Gojo 是本地编码工作区管理器。你可以按任务把前端、后端等多个 Git 仓库放进同一个工作区，查看各自的分支，回到上次的 Claude Code 或 Codex 会话。

## macOS 版

- **按任务组合仓库**。在「公共空间」登记常用仓库，再把需要的项目拖进「编码空间」。要独立开发分支，选 Git 克隆；要在多个空间共用同一份本地代码，选软链接。
- **管理分支与改动**。在仓库卡片上切换分支、拉取更新，或直接打开终端和 Finder。从克隆切回软链接前，Gojo 会检查未提交和未推送的改动。
- **继续 AI 编码会话**。按仓库查找 Claude Code 和 Codex 的本地历史会话，在终端中继续对话，也可以查看 Claude Code 保存的项目记忆。

支持 macOS 13 及以上版本。下载 DMG 后，将 Gojo 拖入「应用程序」即可安装。开发者可在仓库根目录运行 `swift run` 启动，或运行 `swift test` 测试。[下载 macOS 版](https://github.com/CodeFancier/Gojo/releases)

## 跨平台开发版

面向 Windows、macOS 和 Linux 的 Rust + Tauri 2 版本目前支持单仓库工作区：输入本地 Git 仓库路径，创建工作区，在仓库目录打开终端。移除工作区时会保留源仓库及未提交的改动。开发版单独保存工作区记录。

准备好 Git、Rust、Node.js 22.12+ 和系统依赖后，从仓库根目录启动。[Tauri 系统依赖](https://v2.tauri.app/start/prerequisites/)

```sh
cd desktop
npm ci
npm run tauri dev
```

Gojo 的名字和「领域空间」灵感来自《咒术回战》的五条悟，是对角色的非官方致敬。

[Apache-2.0 许可证](./LICENSE)
