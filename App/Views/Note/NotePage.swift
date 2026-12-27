import SwiftUI
import UniformTypeIdentifiers

struct NotePage: View {
    let directory: URL
    let info: VideoInfo
    let markdown: String
    let transcript: Transcript?
    let noAudio: Bool
    let provider: LLMProvider

    private enum Panel: String, CaseIterable {
        case note = "笔记", outline = "大纲", transcript = "原文", chat = "问答"
    }

    @State private var panel: Panel = .note
    @State private var conversation = NoteConversation()
    @State private var document = NoteDocument(markdown: "", directory: .temporaryDirectory)
    @State private var preview: NoteScreenshot?
    @State private var copying = false
    @State private var copied = false
    @State private var confirmClear = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicType

    var body: some View {
        VStack(spacing: 0) {
            Picker("查看内容", selection: $panel) {
                ForEach(Panel.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)
            .padding(.vertical, 8)
            switch panel {
            case .note: note
            case .outline: outline
            case .transcript: transcriptList
            case .chat: NoteChatView(conversation: conversation)
            }
        }
        .navigationTitle(panel == .note ? "视频笔记" : info.title)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: markdown) {
            document = NoteDocument(markdown: markdown, directory: directory)
        }
        .task(id: directory) { conversation.load(in: directory) }
        .task(id: conversation.pendingQuestion) {
            await conversation.answer(provider: provider, title: info.title,
                                      markdown: markdown, transcript: transcript, in: directory)
        }
        .toolbar {
            if panel == .chat {
                if !conversation.exchanges.isEmpty || conversation.unreadable {
                    Button("清空问答", systemImage: "trash") { confirmClear = true }
                        .disabled(conversation.pendingQuestion != nil)
                }
            } else if !markdown.isEmpty {
                Button(copied ? "已复制" : "复制笔记", systemImage: copied ? "checkmark" : "doc.on.doc") {
                    copying = true
                }
                .disabled(copying)
                .contentTransition(.symbolEffect(.replace, options: .nonRepeating))
                ShareLink(item: NoteExport(markdown: markdown, directory: directory, title: info.title),
                          preview: SharePreview(info.title, image: Image(systemName: "doc.richtext"))) {
                    Label("分享 Markdown", systemImage: "square.and.arrow.up")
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
                withAnimation(reduceMotion ? nil : .default) { copied = true }
                try await Task.sleep(for: .seconds(1.5))
            } catch { return }
        }
        .sensoryFeedback(.success, trigger: copied) { _, newValue in newValue }
        .alert("清空这篇笔记的问答记录？", isPresented: $confirmClear) {
            Button("清空", role: .destructive) { conversation.clear(in: directory) }
            Button("取消", role: .cancel) {}
        }
        .fullScreenCover(item: $preview) { item in
            NoteGallery(items: document.screenshots, selected: item.id)
        }
    }

    private var note: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                if let source = URL(string: info.webpageUrl), source.scheme == "https" {
                    Link(destination: source) {
                        Label {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(info.title).font(.headline).foregroundStyle(.primary)
                                Text([info.owner, Self.time(info.duration)].filter { !$0.isEmpty }.joined(separator: " · "))
                                    .font(.subheadline).foregroundStyle(.secondary)
                            }
                        } icon: { Image(systemName: "play.circle.fill").font(.title2) }
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("打开原视频")
                }
                if noAudio {
                    Label("该视频没有声音，已根据画面生成笔记", systemImage: "speaker.slash")
                        .font(.callout).foregroundStyle(.secondary)
                }
                ForEach(Array(document.parts.enumerated()), id: \.offset) { _, part in
                    switch part {
                    case .markdown(let source): NoteMarkdown(source: source)
                    case .formula(let latex): NoteFormula(latex: latex)
                    case .screenshot(let item):
                        Button { preview = item } label: { NotePhoto(item: item) }
                            .buttonStyle(.plain)
                            .accessibilityLabel(item.label)
                            .accessibilityHint("全屏浏览原片截图")
                    }
                }
                if document.parts.isEmpty { ContentUnavailableView("暂无笔记内容", systemImage: "doc.text") }
            }
            .padding()
        }
    }

    @ViewBuilder private var outline: some View {
        if document.topics.isEmpty {
            ContentUnavailableView("暂无大纲", systemImage: "list.bullet.indent",
                                   description: Text("这篇笔记中没有可折叠的标题或列表。"))
        } else {
            List(document.topics, children: \.children) { topic in
                Text((try? AttributedString(markdown: topic.title)) ?? AttributedString(topic.title))
                    .font(topic.children == nil ? .body : .headline)
                    .textSelection(.enabled)
            }
            .listStyle(.plain)
        }
    }

    @ViewBuilder private var transcriptList: some View {
        if let transcript, !transcript.segments.isEmpty {
            List {
                Section("共 \(transcript.segments.count) 条片段") {
                    ForEach(Array(transcript.segments.enumerated()), id: \.offset) { _, segment in
                        let seconds = segment.start.isFinite ? Int(max(0, min(segment.start, Double(Int32.max)))) : 0
                        let layout = dynamicType.isAccessibilitySize
                            ? AnyLayout(VStackLayout(alignment: .leading))
                            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 14))
                        layout {
                            if var parts = URLComponents(string: info.webpageUrl), parts.scheme == "https",
                               let url = videoLink(&parts, at: seconds) {
                                Link(Self.time(seconds), destination: url)
                                    .monospacedDigit().buttonStyle(.borderless)
                                    .accessibilityLabel("从 \(Self.time(seconds)) 播放原视频")
                            }
                            Text(segment.text).textSelection(.enabled)
                        }
                    }
                }
            }
            .listStyle(.plain)
        } else if let text = transcript?.fullText, !text.isEmpty {
            ScrollView { Text(text).textSelection(.enabled).padding() }
        } else {
            ContentUnavailableView(noAudio ? "该视频没有声音" : "暂无转写内容",
                                   systemImage: noAudio ? "speaker.slash" : "captions.bubble",
                                   description: noAudio ? Text("笔记已根据画面识别生成。") : nil)
        }
    }

    private func videoLink(_ parts: inout URLComponents, at seconds: Int) -> URL? {
        var items = parts.queryItems?.filter { $0.name != "t" } ?? []
        items.append(URLQueryItem(name: "t", value: String(seconds)))
        parts.queryItems = items
        return parts.url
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
