# 离线构建依赖

版本与主工程的 Package.resolved 一致。各包的授权文件见相应目录的 LICENSE 或 COPYING。

- [NetworkImage 6.0.1](https://github.com/gonzalezreal/NetworkImage) · 2849f5323265386e200484b0d0f896e73c3411b9
- [swift-cmark 0.9.0](https://github.com/swiftlang/swift-cmark) · 08ddb528923cc1a6527e02b7a1aee9e516ca749a
- [swift-markdown-ui 2.4.1](https://github.com/gonzalezreal/swift-markdown-ui) · 5f613358148239d0292c0cef674a3c2314737f9e
- [SwiftMath 1.8.1](https://github.com/mgriebling/SwiftMath) · 404bdc709e43d0940e27969db0d98adc6ff39c4b

保留主工程所需源码和资源。MarkdownUI 的 Package.swift 使用本地相对路径引用 NetworkImage 和 swift-cmark，移除了上游快照测试目标和仅供该目标使用的依赖。应用代码、应用测试和原版联网工程保持不变。

语音引擎、VAD、SenseVoice 测试模型、词表和样音的来源及校验信息见 ../scripts/fetch-test-resources.sh。
