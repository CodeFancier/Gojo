# Gojo 拉丝银标识

[查看使用预览](gojo-silver-preview.png)

银色圆弧 G 环绕蓝色球芯。深色圆角底板保留原有的三道同心环和上方弧线。金属高光来自左上方，下沿的窄倒角与投影表现厚度。

## 正式文件

| 用途 | 文件 |
| --- | --- |
| 保留完整拉丝、倒角和投影的透明原图，1254 × 1254 px | [定稿 PNG](sources/logo/gojo-brushed-silver.png) |
| 放大、印刷或编辑轮廓与配色 | [矢量图标](sources/logo/gojo-logo.svg) · [小尺寸矢量图标](sources/logo/gojo-logo-small.svg) |
| 深色工具栏 | [横版 PNG](exports/wordmark/gojo-wordmark.png) · [横版 SVG](sources/wordmark/gojo-wordmark.svg) |
| 浅色背景、单色印刷 | [单色横版](sources/wordmark/gojo-wordmark-mono.svg) · [黑色符号](sources/logo/gojo-symbol-black.svg) · [白色反版](sources/logo/gojo-symbol-white.svg) |
| 竖排组合与独立文字 | [竖版 PNG](exports/wordmark/gojo-stacked.png) · [竖版 SVG](sources/wordmark/gojo-stacked.svg) · [独立字标](sources/wordmark/gojo-lettering.svg) |
| 桌面应用、网站 | [macOS ICNS](platform/macos/Gojo.icns) · [Windows ICO](../desktop/src-tauri/icons/icon.ico) · [Linux PNG](../desktop/src-tauri/icons/icon.png) · [网页图标与清单](exports/web/) |

## 颜色与留白

- 银面从高光 `#F4F3F1` 过渡至金属灰 `#9296A0`。球芯使用蓝色 `#087DF5`，底板为墨蓝 `#101B2D`。
- 保留图标四周的透明边距。组合标识中，图标与文字至少间隔一个球芯直径。横版字标使用原版几何字形，字形已转为路径。
- 工具栏优先使用横版，标签页等狭小位置使用独立图标。屏幕图标的最小交付尺寸为 16 px。
- 彩色应用图标和组合 PNG 直接取用已确认的拉丝银原图。SVG 使用可编辑的路径和渐变重建光影，细密拉丝以 PNG 为准。

## 导出与打包

在 macOS 项目根目录运行 `Scripts/make-icon.sh`，会从定稿 PNG 生成 16–1024 px 的彩色图标、Mac iconset、两处 ICNS、Windows ICO、Linux PNG 和网页图标。脚本使用系统的 sips、iconutil 及 Python 3。

原生应用从 `Sources/Gojo/Resources/` 读取字标和图标。跨平台桌面版的工具栏读取 `exports/wordmark/gojo-wordmark.png`，打包使用 Tauri 配置中的平台图标。
