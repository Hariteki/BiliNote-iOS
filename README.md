# BiliNote for iPhone

**把 B 站视频变成一篇 Markdown 笔记。**

粘贴视频链接、BV 号或 av 号，或者从收藏夹挑几个视频，应用会读取字幕（没有字幕就先把语音转成文字），再交给你配置的 AI 模型，整理成一份结构清晰的笔记——带目录、公式、表格、原片截图和字幕原文，还能基于笔记继续提问。

BiliNote（显示名「哔哩笔记」）是非官方哔哩哔哩客户端，使用自备的 AI 模型密钥，支持 iOS 26 及以上。

## 界面预览

| 生成 | 笔记 | 笔记详情 |
| :---: | :---: | :---: |
| <img src="docs/screenshots/generate.jpg" width="240" alt="生成"> | <img src="docs/screenshots/notes.jpg" width="240" alt="笔记"> | <img src="docs/screenshots/note.jpg" width="240" alt="笔记详情"> |
| **多选管理** | **收藏夹批量生成** | **设置** |
| <img src="docs/screenshots/selection.jpg" width="240" alt="多选管理"> | <img src="docs/screenshots/favorites.jpg" width="240" alt="收藏夹"> | <img src="docs/screenshots/settings.jpg" width="240" alt="设置"> |

<sub>截图来自 iPhone 模拟器，页面内容为示例数据。</sub>

## 主要功能

- **视频转笔记**：支持视频链接、BV 号、av 号、分 P 视频与分享短链。
- **多种转写方式**：有字幕优先用字幕；没有字幕可选必剪、Groq、OpenAI 兼容服务，或下载本地模型离线转写。
- **自选 AI 模型**：支持兼容 OpenAI Chat Completions 的服务。使用纯文本模型时，在“AI 模型”中开启“仅使用文本”，即可通过字幕或语音转写生成笔记。原片截图和无声视频的画面分析需要支持图片输入的模型。
- **舒服的阅读体验**：目录跳转、公式、表格、代码块、原片截图，支持跨段选择复制与导出 Markdown。
- **收藏夹批量生成**：扫码登录 B 站后勾选收藏视频，一次排队生成多篇笔记。
- **后台继续处理**：支持系统后台任务、灵动岛进度和桌面小组件，切到后台也能继续处理队列。
- **隐私优先**：API Key 与 B 站登录凭据只保存在系统钥匙串，本地转写全程在设备上完成。

## 数据与隐私

- 生成笔记与问答时，所需的视频信息、字幕、画面会发送给你自己配置的模型服务。
- 本地转写只在设备上处理语音，不会上传音频。
- 密钥与登录凭据保存在系统钥匙串中；删除任务会一并删除对应的笔记、原文和媒体。

## 从源码运行

需要 macOS 上的 Xcode（含 iOS 27 SDK）与 XcodeGen。首次克隆后，在仓库根目录执行：

```sh
./scripts/fetch-test-resources.sh   # 下载语音引擎与测试模型（约 300 MB）
xcodegen generate
open BiliNote.xcodeproj
```

选择 **BiliNote** 方案和 iPhone 模拟器，按 ⌘R 运行、⌘U 运行测试。依赖已内置，也可以直接打开 `BiliNote-Offline.xcodeproj`。

真机调试时，请在主应用与小组件的 Signing & Capabilities 中选择自己的开发团队，并按需修改 Bundle ID 与 App Group。

当前版本 1.0.2（构建 3），小范围内测，暂未上架 App Store。更多内容见：

- [开发方案与验收记录](docs/iOS开发方案.md)
- [自动化测试结果](验收/测试结果.md) · [界面预览](验收/界面预览.html)
- [异常状态专项测试](docs/异常状态专项实机测试记录.md) · [后台任务专项测试](docs/后台留存与后台任务专项实机测试记录.md)
- [第三方组件与许可](OfflinePackages/README.md) · [LICENSE](LICENSE)
