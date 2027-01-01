import SwiftUI

/// 设置页、首次配置与单次任务共用相同的选项。由调用者决定写回默认值还是当前任务。
struct GenerationOptionsView: View {
    @Binding var options: NoteOptions

    private let formats = [
        ("toc", "目录"), ("link", "原片跳转"), ("screenshot", "原片截图"), ("summary", "AI 总结")
    ]

    var body: some View {
        Section("笔记风格") {
            AuraStylePreviewStrip(style: $options.prompt.style)
                .listRowInsets(EdgeInsets(top: 4, leading: 12, bottom: 4, trailing: 12))
            TextField("补充要求（选填）", text: $options.prompt.extras, axis: .vertical)
                .lineLimit(2...6)
        }

        Section {
            ForEach(formats, id: \.0) { id, title in
                Toggle(title, isOn: Binding(
                    get: { options.effectivePrompt.formats.contains(id) },
                    set: { selected in
                        options.prompt.formats.removeAll { $0 == id }
                        if selected { options.prompt.formats.append(id) }
                    }
                ))
                .disabled(id == "screenshot" && options.provider.textOnly == true)
            }
        } header: {
            Text("笔记内容")
        } footer: {
            if options.provider.textOnly == true {
                Text("当前模型仅使用文本，原片截图与画面分析已停用。")
            } else {
                Text("开启原片截图会下载视频，并将抽取的画面发给笔记模型。没有字幕或语音时，也会尝试用画面生成笔记。")
            }
        }

        Section {
            Stepper("采样间隔 \(options.interval) 秒", value: $options.interval, in: 1...30)
            Stepper("拼图列数 \(options.cols)", value: $options.cols, in: 1...10)
            Stepper("拼图行数 \(options.rows)", value: $options.rows, in: 1...10)
        } header: {
            Text("画面采样")
        } footer: {
            Text("每张拼图最多包含 \(options.cols * options.rows) 帧。长视频会自动加大采样间隔。")
        }
        .disabled(options.provider.textOnly == true)
    }
}
