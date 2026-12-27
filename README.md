# PicGlide

<img src="Resources/AppIcon.png" width="88" alt="PicGlide 图标">

PicGlide 是一款轻量的 macOS 看图与截图工具。用方向键浏览文件夹里的图片，按 `⌥1` 截图、`⌥2` 截长图，也可以直接在图片或空白画布上标注。

[下载最新版](https://github.com/wsfwsfwsf2017-gif/PicGlide/releases/latest) · [历史版本](https://github.com/wsfwsfwsf2017-gif/PicGlide/releases) · [更新记录](CHANGELOG.md) · [Agent 文档](docs/agent.md)

![PicGlide 界面](docs/screenshot.png)

## 主要功能

| 功能 | 用法 |
| --- | --- |
| 浏览图片 | 拖动平移，滚轮或触控板缩放。按文件名自然排序，文件夹增删图片后自动刷新。点击标题可复制完整文件名。 |
| 截图 | 双击高亮的窗口或控件直接复制，也可拖出选区，就地标注后复制或保存。 |
| 滚动截图 | 手动滚动或选择「自动向下」。点击「结束并复制」获取长图，旁边的箭头可打开预览，按宽度滚动查看或切换到全图。 |
| 编辑与绘画 | 裁剪、画框、画笔、填色、文字和圆形马赛克，支持撤销与重做。可新建 1920×1080、2560×1440 或自定义尺寸的画布。 |
| 保存与导出 | 按原格式保存，或另存为 PNG、JPEG、WebP。遇到文件冲突时保留当前编辑，方便换名另存。 |

支持 JPG、PNG、WebP、HEIC/HEIF、BMP、TIFF 和 GIF。多帧图片仅读取首帧，编辑后需另存为静态图片。WebP 的宽和高均不能超过 16,383 像素，超长截图建议保存为 PNG。

## 下载与安装

需要 **macOS 14 或更新版本、Apple Silicon（M 系列芯片）**。

从 [Releases](https://github.com/wsfwsfwsf2017-gif/PicGlide/releases/latest) 下载 DMG，打开后将 PicGlide 拖入「应用程序」。也可下载 ZIP，解压后将应用移到同一位置。更新时请先从菜单栏退出 PicGlide，再替换原应用。每个版本均提供 `SHA256SUMS.txt`。

当前安装包未使用 Developer ID 签名和 Apple 公证。首次打开若被系统拦截，确认下载来源后，可在“系统设置 → 隐私与安全性”中选择“仍要打开”。[Apple 说明](https://support.apple.com/en-gb/102445)

首次从「应用程序」启动后，PicGlide 默认注册为登录项，可在菜单栏关闭「开机启动」。关闭主窗口后仍可使用全局快捷键，从菜单栏退出即可结束后台运行。

首次截图时，请在「系统设置 → 隐私与安全性」中允许屏幕录制。识别控件和自动滚动还需允许「辅助功能」。仅授予屏幕录制权限时，仍可框选、截取窗口或手动滚动。

## 常用操作

| 操作 | 快捷键／手势 |
| --- | --- |
| 截图／滚动截图（全局） | `⌥1` ／ `⌥2` |
| 放弃滚动截图并保留剪贴板 | `Esc` |
| 新建画布 | `⌘N` |
| 打开图片 | `⌘O`、拖入窗口或 Finder 打开方式 |
| 上一张／下一张 | `←` `↑` ／ `→` `↓` |
| 平移／缩放 | 左键拖动／滚轮或触控板捏合 |
| 适应窗口／原始尺寸 | `⌘0` ／ `⌘1` |
| 展开／收起编辑工具 | `⌘E` |
| 编辑时临时平移 | 按住空格拖动 |
| 裁剪／取消裁剪 | `↵` ／ `Esc` |
| 撤销／重做 | `⌘Z` ／ `⇧⌘Z` |
| 保存／另存为 | `⌘S` ／ `⇧⌘S` |
| 完成画布文字输入 | 点击空白处或 `⌘↵`（`↵` 换行，`Esc` 取消） |
| 全屏 | `⌃⌘F` |

**滚动截图**遇到末屏未对齐时，稍微向上滚动，等提示消失后继续。只需要已拼接的部分时，点击「复制已截内容」。

**添加文字**时，选择文字工具后点击图片上的插入位置。点击空白处确认，再点一次可继续添加。拖动文字可调整位置，双击可修改内容。重新打开已保存的图片后，文字已合并到画面中。

**编辑与保存**相互独立。收起工具会保留修改，裁剪选区需先确认或取消。「另存为…」成功后会切换到新文件。「舍弃修改…」恢复到最近一次保存的状态，无法撤销。覆盖保存会改写原文件，重新编码可能损失画质及部分元数据。

## Agent 调用

本地命令行支持查询图片信息、裁剪、马赛克、画框和铅笔操作，默认不打开窗口。编辑结果只写入新文件。使用 `capabilities` 查询参数范围和输出格式限制。

```sh
picglide_bin='/Applications/PicGlide.app/Contents/MacOS/PicGlide'
"$picglide_bin" --cli capabilities
"$picglide_bin" --cli inspect '/path/to/image.png'
```

将占位路径替换为实际图片路径。请求格式、坐标约定和错误码见 [Agent 使用说明](docs/agent.md)。

## 本地构建

使用 Swift 6 和 Xcode Command Line Tools，首次构建由 SwiftPM 获取依赖。

```sh
./scripts/build-app.sh
```

本机长期使用截图功能时，在登录钥匙串中保留同一把代码签名私钥，将对应证书的 40 位 SHA-1 指纹单独一行写入 `~/Library/Application Support/PicGlide/signing-identity`。从临时签名切换后需要重新授权一次，此后本机构建沿用该身份。可用 `security find-identity -v -p codesigning` 查看可用指纹。公开安装包使用独立的打包流程。

构建产物位于 `build/PicGlide.app`。运行测试使用 `./scripts/test.sh`，制作 DMG 和 ZIP 使用 `./scripts/package-release.sh`。

## 许可证

PicGlide 使用 [MIT 许可证](LICENSE)。WebP 编码依赖 [libwebp-Xcode / libwebp](https://github.com/SDWebImage/libwebp-Xcode)，使用 BSD-3-Clause 许可证。相关版权声明随 App 分发。
