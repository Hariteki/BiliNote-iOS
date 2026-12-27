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
                LazyVStack(alignment: .leading, spacing: 16) {
                    if conversation.exchanges.isEmpty && conversation.pendingQuestion == nil && !conversation.unreadable {
                        suggestions
                    }
                    ForEach(conversation.exchanges) { item in
                        VStack(alignment: .leading, spacing: 12) {
                            HStack {
                                Spacer(minLength: 40)
                                Text(item.question)
                                    .font(.system(size: 15, weight: .medium))
                                    .foregroundStyle(Aura.ink)
                                    .textSelection(.enabled)
                                    .padding(.horizontal, 14).padding(.vertical, 10)
                                    .background {
                                        RoundedRectangle(cornerRadius: AuraRadius.row, style: .continuous).fill(Aura.accentTint)
                                    }
                                    .overlay {
                                        RoundedRectangle(cornerRadius: AuraRadius.row, style: .continuous).strokeBorder(Aura.accentText.opacity(0.18), lineWidth: 1)
                                    }
                            }
                            VStack(alignment: .leading, spacing: 10) {
                                NoteMarkdown(source: item.reply.answer)
                                if !item.reply.sources.isEmpty {
                                    Divider().overlay(Aura.line)
                                    DisclosureGroup("参考片段（\(item.reply.sources.count)）") {
                                        VStack(alignment: .leading, spacing: 10) {
                                            ForEach(Array(item.reply.sources.enumerated()), id: \.offset) { _, source in
                                                VStack(alignment: .leading, spacing: 4) {
                                                    if let start = source.startTime {
                                                        Text(NotePage.time(Int(start)))
                                                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                                                            .monospacedDigit()
                                                            .foregroundStyle(Aura.accentText)
                                                            .padding(.horizontal, 7).padding(.vertical, 2)
                                                            .background(Capsule().fill(Aura.accentTint))
                                                    } else {
                                                        Text(source.sectionTitle ?? "笔记")
                                                            .font(.system(size: 12, weight: .medium))
                                                            .foregroundStyle(Aura.ink2)
                                                    }
                                                    Text(source.text)
                                                        .font(.system(size: 13))
                                                        .foregroundStyle(Aura.ink2)
                                                        .textSelection(.enabled)
                                                }
                                                .frame(maxWidth: .infinity, alignment: .leading)
                                            }
                                        }
                                        .padding(.top, 8)
                                    }
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(Aura.ink2)
                                }
                            }
                            .padding(AuraSpace.inset)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background {
                                RoundedRectangle(cornerRadius: AuraRadius.row, style: .continuous).fill(Aura.surface)
                            }
                            .overlay {
                                RoundedRectangle(cornerRadius: AuraRadius.row, style: .continuous).strokeBorder(Aura.line, lineWidth: 1)
                            }
                        }
                        .id(item.id)
                    }
                    if let pending = conversation.pendingQuestion {
                        HStack {
                            Spacer(minLength: 40)
                            Text(pending)
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(Aura.ink)
                                .padding(.horizontal, 14).padding(.vertical, 10)
                                .background(RoundedRectangle(cornerRadius: AuraRadius.row, style: .continuous).fill(Aura.accentTint))
                        }
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 8) {
                                ProgressView().controlSize(.small)
                                Text("正在查阅笔记和原文").font(.system(size: 14)).foregroundStyle(Aura.ink2)
                            }
                        }
                        .padding(AuraSpace.inset)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .auraSoft(radius: AuraRadius.row)
                        .id("pending")
                    }
                    if let error = conversation.error {
                        Label(error, systemImage: "exclamationmark.triangle")
                            .font(.system(size: 13))
                            .foregroundStyle(Aura.dangerText)
                            .padding(AuraSpace.block)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: AuraRadius.small, style: .continuous).fill(Aura.danger.opacity(0.08)))
                    }
                }
                .padding(.horizontal, AuraSpace.page)
                .padding(.top, 4)
                .padding(.bottom, 16)
            }
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom) { composer }
            .onChange(of: conversation.pendingQuestion, initial: true) {
                withAnimation(reduceMotion || AuraStaticUI.enabled ? nil : .default) {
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
        VStack(alignment: .leading, spacing: 12) {
            ZStack {
                Circle()
                    .fill(RadialGradient(colors: [Aura.accentText.opacity(0.18), Aura.accentText.opacity(0.02)],
                                         center: .center, startRadius: 4, endRadius: 42))
                    .frame(width: 80, height: 80)
                Image(systemName: "bubble.left.and.bubble.right")
                    .font(.system(size: 28, weight: .medium))
                    .foregroundStyle(Aura.accentText.opacity(0.85))
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 12)
            Text("想了解哪些细节？")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(Aura.ink)
            Text("提问时会将相关笔记和转写片段发送给所选模型。")
                .font(.system(size: 13))
                .foregroundStyle(Aura.ink3)
            ForEach(["这个视频的核心观点是什么？", "帮我总结关键步骤", "有哪些注意事项？"], id: \.self) { text in
                Button { conversation.submit(text) } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Aura.accentText)
                        Text(text).font(.system(size: 15, weight: .medium)).foregroundStyle(Aura.ink)
                        Spacer()
                    }
                    .padding(.horizontal, 14)
                    .frame(minHeight: 48)
                    .auraSoft(radius: AuraRadius.control)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var composer: some View {
        HStack(alignment: .bottom, spacing: 10) {
            TextField("询问这篇笔记", text: $conversation.draft, axis: .vertical)
                .focused($editing)
                .lineLimit(1...5)
                .font(.system(size: 15))
                .foregroundStyle(Aura.ink)
                .textFieldStyle(.plain)
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .auraInset(radius: 22)
                .disabled(conversation.pendingQuestion != nil || conversation.unreadable)
            if conversation.pendingQuestion != nil {
                Button("停止回答", systemImage: "stop.fill") { conversation.cancel() }
                    .labelStyle(.iconOnly)
                    .buttonStyle(AuraSoftButtonStyle())
                    .accessibilityLabel("停止回答")
            } else {
                Button("发送", systemImage: "arrow.up") {
                    editing = false
                    conversation.submit(conversation.draft)
                }
                .labelStyle(.iconOnly)
                .buttonStyle(AuraChatSendStyle(enabled: !conversation.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !conversation.unreadable))
                .disabled(conversation.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || conversation.unreadable)
            }
        }
        .padding(.horizontal, AuraSpace.page)
        .padding(.vertical, 10)
        .background {
            AuraBackground().opacity(0.94).overlay(alignment: .top) { Rectangle().fill(Aura.line).frame(height: 1) }
        }
    }
}

private struct AuraChatSendStyle: ButtonStyle {
    let enabled: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: 44, height: 44)
            .background {
                Circle().fill(Aura.accentFill).opacity(enabled ? 1 : 0.36)
            }
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .contentShape(Rectangle())
    }
}
