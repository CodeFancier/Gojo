# Gojo

<img src="./BrandAssets/exports/logo/color/gojo-logo-256.png" width="96" height="96" alt="Gojo 标志">

Gojo 是一个按任务组织 Git 仓库的本地工作区管理器。比如做登录联调时，你可以把前端和后端仓库加入同一个「编码空间」。下次打开这个空间，就能看到两个仓库各自的分支和未提交改动，也能接着上次的 Claude Code 或 Codex 会话继续工作。

![在 Gojo 工作台切换编码空间，查看空间中的成员仓库](./BrandAssets/previews/workspace-shelf.gif)

## 下载安装

| 版本 | 平台 | 下载方式 |
| --- | --- | --- |
| Gojo Desktop（Rust 跨平台版） | Windows、macOS、Linux | 打开一次成功的构建，在 **Artifacts** 中选择对应平台的开发包。[桌面端构建](https://github.com/CodeFancier/Gojo/actions/workflows/desktop.yml) |
| Gojo（Swift 原生版） | macOS 13 及以上 | 下载 `Gojo-<版本>.dmg`，打开后将 Gojo 拖入「应用程序」。[正式版下载](https://github.com/CodeFancier/Gojo/releases) |

使用仓库管理功能前，请先安装 Git。Mac 上可以同时安装两个版本。Swift 原生版支持在 Finder 中定位仓库、选择偏好的终端、转换成员模式和迁移编码空间。

## 用 Gojo Desktop 创建第一个编码空间

1. **登记仓库。** 打开工作台底部的「公共空间」，点「登记本地仓库」，把前端和后端仓库分别加进来。仓库还在远端时，可选「克隆远端仓库」并填入 HTTPS 地址。
2. **创建空间。** 回到工作台，打开「新建编码空间」，选择存放位置，给空间起个名字，例如「登录联调」。
3. **加入项目。** 在新空间里点「加入公共项目」，选择仓库和加入方式。对另一个仓库重复此步。

| 加入方式 | 适用场景 |
| --- | --- |
| 目录链接 | 想接着源仓库里尚未提交的改动工作。空间和源仓库共用同一工作目录，在任一处切换分支或编辑文件，另一处也会看到变化。 |
| Git 克隆 | 想为这次任务单独切换分支、修改代码。Gojo 从登记的本地仓库创建独立副本，默认也从该仓库拉取更新。 |

## 回到任务时

- **找到空间。** 在工作台点击两侧卡片、用左右方向键或在触控板上横滑，即可预览空间里的仓库。点击居中的卡片或按回车进入。Gojo 会遵循系统的「减少动态效果」设置。
- **检查代码。** 每张成员卡片都显示当前分支和工作树状态。你可以切换本地分支，点「同步」快进拉取更新，或点「打开终端」进入仓库目录。
- **继续对话。** 点成员卡片上的「会话与记忆」，可查看该仓库在本机的 Claude Code、Codex 会话，以及 Claude 项目记忆。安装对应的 CLI 后，点「继续会话」即可在终端接着聊。

任务结束后，可在编码空间内点「取消登记」。Gojo 会从工作台移除该空间，磁盘上的目录、文件和未提交改动都会保留。

**从 Swift 原生版迁移。** 在 Gojo Desktop 的工作台点「导入 Swift 索引」，选择 `~/Library/Application Support/Gojo/index.json`，即可导入本机仍可访问的公共项目和编码空间。

## 从源码运行 Gojo Desktop

准备好 Git、稳定版 Rust、Node.js 22.12+ 及对应平台的 [Tauri 系统依赖](https://v2.tauri.app/start/prerequisites/) 后，在仓库根目录执行以下命令。

```sh
cd desktop
npm ci
npm run tauri dev
```

维护者可手动运行 Release 工作流试打安装包，从构建记录下载产物。推送版本标签（如 `v1.2.3`）时，工作流会等三个安装包全部构建成功后再一并发布，包括 Windows x64 安装程序（`-setup.exe`）、兼容 Apple Silicon 和 Intel Mac 的 Gojo Desktop DMG，以及 Swift 原生版 DMG。[发布工作流](https://github.com/CodeFancier/Gojo/actions/workflows/release.yml)

## 名称与许可

Gojo 的名字和「领域空间」的灵感来自《咒术回战》中的五条悟，是对这个角色的非官方致敬。项目采用 [Apache-2.0 许可证](./LICENSE)。
