# Gojo

<img src="./BrandAssets/exports/logo/color/gojo-logo-256.png" width="96" height="96" alt="Gojo 标志：银色 G 环绕蓝色球芯">

Gojo 是本地编码工作区管理器。你可以按任务把前端、后端等多个 Git 仓库放进同一个工作区，查看各自的分支，回到上次的 Claude Code 或 Codex 会话。

![使用示例仓库切换编码空间、查看成员仓库并返回展示柜的操作演示](./BrandAssets/previews/workspace-shelf.gif)

## Rust 跨平台桌面版

- **按任务组合仓库**。在底部「公共空间」登记本地 Git 仓库，或打开公共空间用 HTTPS 克隆远端仓库。在首页选中「新建编码空间」，选择父目录并命名，再用「加入公共项目」添加共享链接或独立克隆。
- **切换编码空间**。点击侧面的卡片、按左右方向键或在触控板上横向滑动，可将空间移到中央并预览成员仓库。点击中央卡片即可进入，键盘切换后也可以按回车进入。开启系统的「减少动态效果」后，卡片会直接切换。
- **管理 Git 与终端**。成员卡片显示当前分支与工作树状态，可切换本地分支、快进拉取更新、在该仓库打开终端。独立克隆默认从登记的本地仓库拉取。
- **找回项目上下文**。按仓库路径查找本机 Claude Code、Codex 会话和 Claude 项目记忆。安装相应 CLI 后，可在终端中继续会话。

已有 Swift 用户可在「导入 Swift 索引」中选择 `~/Library/Application Support/Gojo/index.json`，登记仍在本机的公共项目和编码空间。取消登记会保留目录与未提交的改动。

Windows、macOS 和 Linux 的开发包可在成功构建的 **Artifacts** 中下载。[桌面端构建](https://github.com/CodeFancier/Gojo/actions/workflows/desktop.yml)

发布新版本时，同一条 Release 会提供 Windows x64 的 `-setup.exe`、同时支持 Apple Silicon 和 Intel Mac 的 `Gojo Desktop` DMG，以及原 Swift 版的 `Gojo-<版本>.dmg`。Mac 上的 `Gojo Desktop.app` 和原版 `Gojo.app` 可以同时安装。使用工作区的 Git 功能前，请先安装 Git。

维护者可手动运行 Release 工作流试打安装包，在构建记录中下载。推送版本标签（如 `v1.2.3`）时，两端安装包和 Swift 版全部构建成功后才会发布。[安装包构建](https://github.com/CodeFancier/Gojo/actions/workflows/release.yml)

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
