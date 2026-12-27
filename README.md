# PicGlide

<img src="Resources/AppIcon.png" width="88" alt="PicGlide 图标">

PicGlide 是一款轻量的 macOS 看图与截图工具，可以浏览和标注本地图片、截取窗口或控件，也可以把滚动页面拼成长图。

[下载最新版](https://github.com/wsfwsfwsf2017-gif/PicGlide/releases/latest) · [历史版本](https://github.com/wsfwsfwsf2017-gif/PicGlide/releases) · [更新记录](CHANGELOG.md) · [Agent 文档](docs/agent.md)

![PicGlide 界面](docs/screenshot.png)

## 功能

- **浏览**：拖动平移、滚轮缩放、触控板捏合，通过方向键或边缘按钮切换同目录图片。
- **截图**：按 `⌥1` 后双击高亮的窗口或控件即可复制，也可以拖出选区，画框、写字或涂马赛克后复制或保存。
- **滚动截图**：按 `⌥2` 选择区域，手动滚动或点「自动向下」。点「结束并复制」直接复制长图，点旁边的箭头可预览、保存或继续编辑。末屏未对齐时，稍微往上滚动重试，或选择「复制已截内容」。按 `Esc` 放弃并保留原剪贴板内容。
- **绘画**：新建 1920×1080、2560×1440 或自定义尺寸的白色画布，使用画笔、画框、油漆桶和文字绘制。
- **编辑**：圆形马赛克、可调整选区的裁剪、矩形标注、铅笔、涂色和文字，支持撤销与重做。
- **保存**：按原格式保存，或另存为 PNG、JPEG、WebP。WebP 的宽和高均不能超过 16,383 像素，超长截图建议用 PNG。
- **Agent 接口**：通过本地命令行检查图片、执行编辑并生成新文件，返回 JSON。
- **原生界面**：浅色与深色外观、全屏浏览，以及闲置时自动收起的浏览工具栏。

支持读取 JPG、PNG、WebP、HEIC/HEIF、BMP、TIFF 和 GIF 首帧。

GIF 等多帧图片编辑后需另存为静态图片。覆盖保存会改写原文件；重新编码可能损失画质及部分元数据。

## 下载与安装

需要 **macOS 14 或更新版本、Apple Silicon（M 系列芯片）**。

在 [Releases](https://github.com/wsfwsfwsf2017-gif/PicGlide/releases/latest) 下载对应版本的 `.dmg`，打开后将 PicGlide 拖入 Applications；也可下载 `.zip` 并解压安装。每个版本提供 SHA-256 校验文件。

当前安装包未使用 Developer ID 签名和 Apple 公证。首次打开若被系统拦截，确认下载来源后，可在“系统设置 → 隐私与安全性”中选择“仍要打开”。[Apple 说明](https://support.apple.com/en-gb/102445)

首次从「应用程序」启动后，PicGlide 默认注册为登录项，可在菜单栏关闭「开机启动」。关闭主窗口后仍可使用全局快捷键，从菜单栏退出即可结束后台运行。

首次截图时，请在「系统设置 → 隐私与安全性」中允许屏幕录制。识别控件和自动滚动还需允许「辅助功能」。仅授予屏幕录制权限时，仍可框选、截取窗口或手动滚动。

## 常用操作

| 操作 | 快捷键／手势 |
| --- | --- |
| 截图／滚动截图（全局） | `⌥1` ／ `⌥2` |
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

“编辑”仅展开或收起工具，不自动保存；“保存”写入当前文件，“另存为…”保存到新文件并继续操作。“舍弃修改…”经确认后恢复到最近一次保存，舍弃的修改无法撤销。

裁剪选区需确认或取消后再保存、切换工具或翻图。离开有未保存内容的图片时，会要求确认。

新建画布首次保存时选择位置和格式，默认 PNG。选中「文字」后，点击图片上的位置开始输入。点击空白处确认当前文字，再点击图片上的其他位置继续添加。已添加的文字支持拖动和双击编辑。同一张图打开期间可以继续调整文字，重新打开后读取保存时合成的图片。

编辑栏的颜色按钮直接打开渐变色板，可取色或输入 RGB（0–255）和透明度（0–100%）。粗细、字号及马赛克参数收在相邻的工具参数中。

## Agent 调用

无需配置后台服务或模型，默认不打开窗口。支持信息查询、裁剪、马赛克、画框和铅笔操作；编辑只创建新文件，不覆盖源图或已有目标。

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

PicGlide 使用 [MIT 许可证](LICENSE)。WebP 编码依赖 [libwebp-Xcode / libwebp](https://github.com/SDWebImage/libwebp-Xcode)，使用 BSD-3-Clause 许可证；相关版权声明随 App 分发。
