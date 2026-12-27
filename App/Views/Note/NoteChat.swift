import SwiftUI

@MainActor @Observable
final class NoteConversation {
    struct Exchange: Codable, Identifiable {
        var id = UUID()
        let question: String
        let reply: LLMAnswer
    }

    private(set) var exchanges = [Exchange]()
    private(set) var pendingQuestion: String?
    private(set) var error: String?
    private(set) var unreadable = false
    var draft = ""

    func load(in directory: URL) {
        let url = directory.appending(path: "chat.json")
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        do {
            exchanges = try JSONDecoder().decode([Exchange].self, from: Data(contentsOf: url))
        } catch {
            unreadable = true
            self.error = "问答记录读取失败。可重新打开笔记再试，或清空记录。"
        }
    }

    func clear(in directory: URL) {
        let url = directory.appending(path: "chat.json")
        do {
            if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
            exchanges = []
            error = nil
            unreadable = false
        } catch {
            self.error = "清空失败，原记录已保留。"
        }
    }

    func submit(_ value: String) {
        let question = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty, pendingQuestion == nil, !unreadable else { return }
        error = nil
        draft = ""
        pendingQuestion = question
    }

    func cancel() {
        draft = pendingQuestion ?? draft
        pendingQuestion = nil
    }

    func answer(provider: LLMProvider, title: String, markdown: String, transcript: Transcript?, in directory: URL) async {
        guard let question = pendingQuestion else { return }
        let history = exchanges.suffix(10).flatMap {
            [LLMChatTurn(role: "user", content: $0.question), LLMChatTurn(role: "assistant", content: $0.reply.answer)]
        }
        do {
            let reply = try await LLMClient(provider: provider).ask(
                question: question, title: title, markdown: markdown, transcript: transcript, history: history
            )
            guard !Task.isCancelled, pendingQuestion == question else { return }
            exchanges.append(Exchange(question: question, reply: reply))
            pendingQuestion = nil
            do {
                try JSONEncoder().encode(exchanges).write(to: directory.appending(path: "chat.json"), options: .atomic)
            } catch {
                self.error = "回答已生成，但无法保存到本机。"
            }
        } catch {
            guard !Task.isCancelled, pendingQuestion == question else { return }
            self.error = error.localizedDescription
            cancel()
        }
    }
}

struct NoteChatView: View {
    @Bindable var conversation: NoteConversation
    @FocusState private var editing: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    if conversation.exchanges.isEmpty && conversation.pendingQuestion == nil && !conversation.unreadable {
                        suggestions
                    }
                    ForEach(conversation.exchanges) { item in
                        VStack(alignment: .leading, spacing: 12) {
                            Text(item.question).font(.headline).textSelection(.enabled)
                            NoteMarkdown(source: item.reply.answer)
                            if !item.reply.sources.isEmpty {
                                DisclosureGroup("参考片段（\(item.reply.sources.count)）") {
                                    ForEach(Array(item.reply.sources.enumerated()), id: \.offset) { _, source in
                                        VStack(alignment: .leading, spacing: 3) {
                                            if let start = source.startTime {
                                                Text(NotePage.time(Int(start))).monospacedDigit().font(.caption)
                                            } else {
                                                Text(source.sectionTitle ?? "笔记").font(.caption)
                                            }
                                            Text(source.text).font(.callout).textSelection(.enabled)
                                        }
                                        .foregroundStyle(.secondary)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .padding(.vertical, 5)
                                    }
                                }
                            }
                            Divider()
                        }
                        .id(item.id)
                    }
                    if let pending = conversation.pendingQuestion {
                        VStack(alignment: .leading, spacing: 12) {
                            Text(pending).font(.headline)
                            HStack {
                                ProgressView()
                                Text("正在查阅笔记和原文").foregroundStyle(.secondary)
                            }
                        }
                        .id("pending")
                    }
                    if let error = conversation.error {
                        Label(error, systemImage: "exclamationmark.triangle")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                }
                .padding()
            }
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom) { composer }
            .onChange(of: conversation.pendingQuestion, initial: true) {
                withAnimation(reduceMotion ? nil : .default) {
                    if conversation.pendingQuestion != nil {
                        proxy.scrollTo("pending", anchor: .top)
                    } else if let last = conversation.exchanges.last {
                        proxy.scrollTo(last.id, anchor: .top)
                    }
                }
            }
        }
    }

    private var suggestions: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("想了解哪些细节？").font(.title2.bold())
            Text("提问时会将相关笔记和转写片段发送给所选模型。")
                .font(.callout).foregroundStyle(.secondary)
            ForEach(["这个视频的核心观点是什么？", "帮我总结关键步骤", "有哪些注意事项？"], id: \.self) { text in
                Button { conversation.submit(text) } label: {
                    Label(text, systemImage: "arrow.up.right")
                }
            }
        }
    }

    private var composer: some View {
        HStack(alignment: .bottom) {
            TextField("询问这篇笔记", text: $conversation.draft, axis: .vertical)
                .focused($editing)
                .lineLimit(1...5)
                .textFieldStyle(.roundedBorder)
                .disabled(conversation.pendingQuestion != nil || conversation.unreadable)
            if conversation.pendingQuestion != nil {
                Button("停止回答", systemImage: "stop.fill") { conversation.cancel() }
                    .labelStyle(.iconOnly).buttonStyle(.glass)
            } else {
                Button("发送", systemImage: "arrow.up") {
                    editing = false
                    conversation.submit(conversation.draft)
                }
                .labelStyle(.iconOnly).buttonStyle(.glassProminent)
                .disabled(conversation.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || conversation.unreadable)
            }
        }
        .padding()
        .background(.bar)
    }
}
