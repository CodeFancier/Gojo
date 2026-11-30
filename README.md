# Gojo

Gojo 是本地编码工作区管理器。你可以按任务把前端、后端等多个 Git 仓库放进同一个工作区，查看各自的分支，回到上次的 Claude Code 或 Codex 会话。

## Rust 跨平台桌面版

- **按任务组合仓库**。在「公共项目」登记本地 Git 仓库，或用 HTTPS 克隆远端仓库。创建编码空间后，以目录链接共享同一份代码，或用独立克隆并行开发。
- **管理 Git 与终端**。成员卡片显示当前分支与工作树状态，可切换本地分支、快进拉取更新、在该仓库打开终端。独立克隆默认从登记的本地仓库拉取。
- **找回项目上下文**。按仓库路径查找本机 Claude Code、Codex 会话和 Claude 项目记忆。安装相应 CLI 后，可在终端中继续会话。

已有 Swift 用户可在「导入 Swift 索引」中选择 `~/Library/Application Support/Gojo/index.json`，登记仍在本机的公共项目和编码空间。取消登记会保留目录与未提交的改动。

Windows、macOS 和 Linux 的开发包可在成功构建的 **Artifacts** 中下载。[桌面端构建](https://github.com/CodeFancier/Gojo/actions/workflows/desktop.yml)

安装 Git、稳定版 Rust、Node.js 22.12+ 和系统依赖后，可从源码启动。[Tauri 系统依赖](https://v2.tauri.app/start/prerequisites/)

```sh
cd desktop
npm ci
npm run tauri dev
```

## macOS 原生版

Swift 版支持 macOS 13 及以上版本，包括 Finder、偏好终端、成员模式转换和空间迁移。下载 DMG，将 Gojo 拖入「应用程序」即可安装。[下载 macOS 原生版](https://github.com/CodeFancier/Gojo/releases)

Gojo 的名字和「领域空间」灵感来自《咒术回战》的五条悟，是对角色的非官方致敬。

[Apache-2.0 许可证](./LICENSE)
