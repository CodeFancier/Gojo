# Gojo

<img src="./BrandAssets/previews/gojo-relief-wordmark.png" width="600" alt="Gojo 浅浮雕折角 G 图标与横版字标">

Gojo 是一个按任务组织 Git 仓库的本地工作区管理器。比如做登录联调时，你可以把前端和后端仓库加入同一个「编码空间」。下次打开这个空间，就能看到两个仓库各自的分支和未提交改动，也能接着上次的 Claude Code 或 Codex 会话继续工作。

## v0.2.1 更新

- **窗口与页面居中。** 启动时窗口在屏幕中央打开。工作台、公共空间、空间详情和表单都在窗口内居中，拖动窗口后切换页面会保留窗口位置。
- **后退固定在 Dock 最左侧。** 在空间详情中点「后退」回到打开它的页面，在表单中点「后退」可放弃填写。工作台是起点，后退按钮在这里置灰。

[下载 Gojo v0.2.1](https://github.com/CodeFancier/Gojo/releases/tag/v0.2.1)

## v0.2.0 更新

- **透明桌面窗口**贯穿工作台、公共空间和空间详情。新建、登记、导入等表单也直接浮在当前界面上。拖动中央卡片切换编码空间，按住页码或 Dock 空白处移动整个窗口。
- **空间工具栏**随当前仓库切换。选中仓库后，可从 Dock 打开终端、同步代码或继续 AI 会话。点最左侧的返回箭头，会回到刚才的空间卡片。
- **跨平台发行**提供 Windows x64 安装程序和兼容 Apple Silicon、Intel Mac 的通用 DMG。此前使用 Swift 版的用户可通过 Dock 的「导入 Swift 索引」迁移已有空间。

| 工作台 | 空间内部 |
| --- | --- |
| ![透明工作台上的项目卡片与底部 Dock](./BrandAssets/previews/gojo-dock.png) | ![选中成员仓库后显示的空间工具栏](./BrandAssets/previews/gojo-space-dock.png) |

[下载 Gojo v0.2.0](https://github.com/CodeFancier/Gojo/releases/tag/v0.2.0)

## 下载安装

Gojo Desktop 是目前维护的 Rust 跨平台版本。使用仓库管理功能前，请先安装 Git。

- **Windows 和 macOS** 可在发布页选择 Windows x64 安装程序（`-setup.exe`）或兼容 Apple Silicon 和 Intel Mac 的 Gojo Desktop 磁盘映像（`.dmg`）。[正式版下载](https://github.com/CodeFancier/Gojo/releases)
- **Linux** 可在成功构建的 **Artifacts** 中下载 Debian 开发包。同一页面也提供 Windows 和 macOS 开发包。[桌面端构建](https://github.com/CodeFancier/Gojo/actions/workflows/desktop.yml)

## 用 Gojo Desktop 创建第一个编码空间

1. **登记仓库。** 打开工作台底部的「公共空间」，点「登记本地仓库」，把前端和后端仓库分别加进来。仓库还在远端时，可选「克隆远端仓库」并填入 HTTPS 地址。
2. **创建空间。** 回到工作台，点底部 Dock 的「新建空间」，选择存放位置，给空间起个名字，例如「登录联调」。
3. **加入项目。** 在新空间的底部 Dock 点「加入公共项目」，选择仓库和加入方式。对另一个仓库重复此步。

| 加入方式 | 适用场景 |
| --- | --- |
| 目录链接 | 想接着源仓库里尚未提交的改动工作。空间和源仓库共用同一工作目录，在任一处切换分支或编辑文件，另一处也会看到变化。 |
| Git 克隆 | 想为这次任务单独切换分支、修改代码。Gojo 从登记的本地仓库创建独立副本，默认也从该仓库拉取更新。 |

## 回到任务时

- **找到空间。** 轻点或拖动前排卡片，就能翻到下一个编码空间。也可用左右方向键或触控板横滑来回切换，点「进入空间」或按回车打开。Gojo 会遵循系统的「减少动态效果」设置。
- **检查代码。** 每张成员卡片都显示当前分支和工作树状态。选中仓库后，用底部 Dock 切换本地分支、快进拉取更新或打开终端。
- **继续对话。** 选中仓库后，点 Dock 的「会话与记忆」，可查看该仓库在本机的 Claude Code、Codex 会话，以及 Claude 项目记忆。安装对应的 CLI 后，点「继续会话」即可在终端接着聊。

任务结束后，可在空间的 Dock 点「取消登记空间」。Gojo 会从工作台移除该空间，磁盘上的目录、文件和未提交改动都会保留。

**从 Swift 原生版迁移。** 在 Gojo Desktop 的工作台点「导入 Swift 索引」，选择 `~/Library/Application Support/Gojo/index.json`，即可导入本机仍可访问的公共项目和编码空间。

## 从源码运行 Gojo Desktop

准备好 Git、稳定版 Rust、Node.js 22.12+ 及对应平台的 [Tauri 系统依赖](https://v2.tauri.app/start/prerequisites/) 后，在仓库根目录执行以下命令。

```sh
cd desktop
npm ci
npm run tauri dev
```

维护者可手动运行 Release 工作流试打安装包，从构建记录下载产物。推送版本标签（如 `v1.2.3`）时，工作流会在 Windows x64 安装程序和 macOS 通用 DMG 均通过验证后一起发布。[发布工作流](https://github.com/CodeFancier/Gojo/actions/workflows/release.yml)

## 名称与许可

Gojo 的名字和「领域空间」的灵感来自《咒术回战》中的五条悟，是对这个角色的非官方致敬。项目采用 [Apache-2.0 许可证](./LICENSE)。工作台的卡片切换和放大 Dock 改编自 Bencho，使用 [MIT 许可证](./desktop/public/licences/bencho.txt)。
