import SwiftUI
import UniformTypeIdentifiers

struct NotePage: View {
    let directory: URL
    let info: VideoInfo
    let markdown: String
    let transcript: Transcript?
    let noAudio: Bool
    /// 生成时的模型只用于落款。问答使用当前设置中的服务。
    let provider: LLMProvider
    var created: Date? = nil
    var styleID: String? = nil
    var onDelete: (() -> Void)? = nil

    @Environment(AppSettings.self) private var settings
    @State private var panel = "笔记"
    @State private var conversation = NoteConversation()
    @State private var document = NoteDocument(markdown: "", directory: .temporaryDirectory)
    @State private var preview: NoteScreenshot?
    @State private var copying = false
    @State private var copied = false
    @State private var confirmClear = false
    @State private var confirmDelete = false
    @State private var showOutline = false
    /// 目录点选后待执行的跳转目标（等 sheet 收起再滚动，避免滚动与转场打架）
    @State private var outlineTarget: Int?
    @State private var jumpRequest: NoteJumpRequest?
    @State private var jumps = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let segments: [AuraSegmentItem] = [
        .init(id: "笔记", title: "笔记", symbol: "doc.richtext"),
        .init(id: "原文", title: "原文", symbol: "captions.bubble"),
        .init(id: "问答", title: "问答", symbol: "bubble.left.and.bubble.right"),
    ]

    var body: some View {
        VStack(spacing: 0) {
            AuraSegmented(items: segments, selection: $panel)
                .padding(.horizontal, AuraSpace.page)
                .padding(.top, 8)
                .padding(.bottom, 10)
            switch panel {
            case "原文": transcriptList
            case "问答": NoteChatView(conversation: conversation)
            default: note
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .auraPageBackground()
        .navigationTitle("视频笔记")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .task(id: markdown) {
            document = NoteDocument(markdown: markdown, directory: directory)
        }
        .task(id: directory) { conversation.load(in: directory) }
        .task(id: conversation.pendingQuestion) {
            await conversation.answer(provider: settings.options.provider, title: info.title,
                                      markdown: markdown, transcript: transcript, in: directory)
        }
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if panel == "问答" {
                    if !conversation.exchanges.isEmpty || conversation.unreadable {
                        Button("清空问答", systemImage: "trash") { confirmClear = true }
                            .disabled(conversation.pendingQuestion != nil)
                    }
                } else if !markdown.isEmpty {
                    // 目录只挂在「笔记」面板：按钮临时调出，点选章节跳转后自动收起
                    if panel == "笔记" {
                        Button("目录", systemImage: "list.bullet.indent") { showOutline = true }
                    }
                    ShareLink(item: NoteExport(markdown: markdown, directory: directory, title: info.title),
                              preview: SharePreview(info.title, image: Image(systemName: "doc.richtext"))) {
                        Label("分享 Markdown", systemImage: "square.and.arrow.up")
                    }
                    Menu {
                        Button(copied ? "已复制" : "复制 Markdown", systemImage: copied ? "checkmark" : "doc.on.doc") {
                            copying = true
                        }
                        .disabled(copying)
                        if onDelete != nil {
                            Divider()
                            Button("删除笔记", systemImage: "trash", role: .destructive) { confirmDelete = true }
                        }
                    } label: {
                        Label("更多", systemImage: "ellipsis.circle")
                    }
                }
            }
        }
        .task(id: copying) {
            guard copying else { return }
            defer { copying = false; copied = false }
            do {
                let value = try await NoteDocument.portable(markdown: markdown, directory: directory)
                try Task.checkCancellation()
                UIPasteboard.general.string = value
                withAnimation(reduceMotion || AuraStaticUI.enabled ? nil : .default) { copied = true }
                try await Task.sleep(for: .seconds(1.5))
            } catch { return }
        }
        .sensoryFeedback(.success, trigger: copied) { _, newValue in newValue }
        .sensoryFeedback(.selection, trigger: jumps)
        .alert("清空这篇笔记的问答记录？", isPresented: $confirmClear) {
            Button("清空", role: .destructive) { conversation.clear(in: directory) }
            Button("取消", role: .cancel) {}
        }
        .alert("删除这篇笔记？", isPresented: $confirmDelete) {
            Button("删除", role: .destructive) { onDelete?() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("相关笔记、问答和下载内容也会删除。此操作无法撤销。")
        }
        .sheet(isPresented: $showOutline, onDismiss: applyOutlineJump) { outlineSheet }
        .fullScreenCover(item: $preview) { item in
            NoteGallery(items: document.screenshots, selected: item.id)
        }
    }

    /// 目录收起后再滚动：等 sheet 收起的转场结束，避免滚动与转场动画互相遮挡。
    private func applyOutlineJump() {
        guard let target = outlineTarget else { return }
        outlineTarget = nil
        guard let index = document.outline.firstIndex(where: { $0.id == target }) else { return }
        let serial = (jumpRequest?.serial ?? 0) + 1
        jumpRequest = NoteJumpRequest(heading: index, serial: serial)
        jumps += 1
    }

    // MARK: 笔记面板（单 TextKit 文本流，原生跨段选择）

    private var note: some View {
        NoteReaderView(
            markdown: markdown,
            info: info,
            directory: directory,
            noAudio: noAudio,
            provider: provider,
            created: created,
            styleID: styleID,
            screenshots: document.screenshots,
            jumpRequest: jumpRequest,
            preview: $preview
        )
    }

    // MARK: 原文面板（时间轴节点）

    @ViewBuilder private var transcriptList: some View {
        if let transcript, !transcript.segments.isEmpty {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    Text("共 \(transcript.segments.count) 条片段")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Aura.ink2)
                    ForEach(Array(transcript.segments.enumerated()), id: \.offset) { _, segment in
                        let seconds = segment.start.isFinite ? Int(max(0, min(segment.start, Double(Int32.max)))) : 0
                        HStack(alignment: .top, spacing: 10) {
                            Circle()
                                .strokeBorder(Aura.accentText, lineWidth: 1.8)
                                .frame(width: 9, height: 9)
                                .padding(.top, 5)   // 与时间戳胶囊（高 18）光学居中
                            VStack(alignment: .leading, spacing: 4) {
                                if let url = videoLink(at: seconds) {
                                    Link(destination: url) {
                                        Text(Self.time(seconds))
                                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                                            .monospacedDigit()
                                            .foregroundStyle(Aura.accentText)
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 2)
                                            .background(Capsule().fill(Aura.accentTint))
                                    }
                                    .accessibilityLabel("从 \(Self.time(seconds)) 播放原视频")
                                }
                                Text(segment.text)
                                    .font(.system(size: 15))
                                    .foregroundStyle(Aura.ink)
                                    .textSelection(.enabled)
                            }
                        }
                    }
                }
                .padding(.horizontal, AuraSpace.page)
                .padding(.top, 2)
                .padding(.bottom, 28)
            }
        } else if let text = transcript?.fullText, !text.isEmpty {
            ScrollView {
                Text(text)
                    .font(.system(size: 15))
                    .foregroundStyle(Aura.ink)
                    .textSelection(.enabled)
                    .padding(AuraSpace.page)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            ContentUnavailableView(noAudio ? "该视频没有声音" : "暂无转写内容",
                                   systemImage: noAudio ? "speaker.slash" : "captions.bubble",
                                   description: noAudio ? Text("笔记已根据画面识别生成。") : nil)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func videoLink(at seconds: Int) -> URL? {
        guard var parts = URLComponents(string: info.webpageUrl), parts.scheme == "https" else { return nil }
        var items = parts.queryItems?.filter { $0.name != "t" } ?? []
        items.append(URLQueryItem(name: "t", value: String(seconds)))
        parts.queryItems = items
        return parts.url
    }

    // MARK: 目录（临时调出，只负责跳转到对应章节）

    private var outlineSheet: some View {
        NavigationStack {
            Group {
                if document.outline.isEmpty {
                    AuraEmptyArt(symbol: "list.bullet.indent", title: "暂无目录",
                                 caption: "笔记里出现标题后，这里就能快速跳转到对应章节。")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 8) {
                            Text("共 \(document.outline.count) 个章节 · 点按跳转到正文")
                                .font(.system(size: 13))
                                .foregroundStyle(Aura.ink2)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.leading, 2)
                            let depths = document.outlineDepths
                            ForEach(Array(document.outline.enumerated()), id: \.element.id) { index, heading in
                                outlineRow(heading, depth: depths[index])
                            }
                        }
                        .padding(.horizontal, AuraSpace.page)
                        .padding(.top, 8)
                        .padding(.bottom, 28)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .auraPageBackground()
            .navigationTitle("目录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("完成") { showOutline = false } }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationCornerRadius(AuraRadius.sheet)
        .presentationDragIndicator(.visible)
    }

    /// 目录行：缩进 + 字重/字号/颜色表示章节层级（不使用装饰线）；点按即跳转并收起面板。
    private func outlineRow(_ heading: NoteDocument.Heading, depth: Int) -> some View {
        Button {
            outlineTarget = heading.id
            showOutline = false
        } label: {
            HStack(spacing: 8) {
                Text((try? AttributedString(markdown: heading.title)) ?? AttributedString(heading.title))
                    .font(.system(size: depth == 0 ? 15 : 14,
                                  weight: depth == 0 ? .semibold : (depth == 1 ? .medium : .regular)))
                    .foregroundStyle(depth <= 1 ? Aura.ink : Aura.ink2)
                    .multilineTextAlignment(.leading)
                    .lineLimit(2)
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Aura.ink3)
                    .accessibilityHidden(true)
            }
            .padding(.vertical, 10)
            .padding(.leading, 14 + CGFloat(depth) * 14)
            .padding(.trailing, 12)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .auraSoft(radius: AuraRadius.control)
            .contentShape(RoundedRectangle(cornerRadius: AuraRadius.control, style: .continuous))
        }
        .buttonStyle(AuraOutlineRowStyle())
        .accessibilityLabel(heading.title)
        .accessibilityHint("跳转到该章节")
    }

    static func time(_ seconds: Int) -> String {
        String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }
}

private struct NoteExport: Transferable {
    let markdown: String
    let directory: URL
    let title: String

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: UTType(filenameExtension: "md") ?? .plainText) { item in
            let value = try await NoteDocument.portable(markdown: item.markdown, directory: item.directory)
            return Data(value.utf8)
        }
        .suggestedFileName { item in
            let clean = item.title.replacingOccurrences(of: #"[/:\n\r]"#, with: "-", options: .regularExpression)
            return "\(clean.isEmpty ? "笔记" : String(clean.prefix(60))).md"
        }
    }
}

/// 目录行按压反馈：轻微缩放 + 变淡（尊重「减弱动态」）。
private struct AuraOutlineRowStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.985 : 1)
            .opacity(configuration.isPressed ? 0.86 : 1)
            .animation(reduceMotion ? nil : AuraMotion.press, value: configuration.isPressed)
    }
}
