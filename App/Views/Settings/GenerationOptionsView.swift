import SwiftUI

/// 设置页、首次配置与单次任务共用相同的选项。由调用者决定写回默认值还是当前任务。
struct GenerationOptionsView: View {
    @Binding var options: NoteOptions

    private let styles = [
        ("minimal", "精简"), ("detailed", "详细"), ("tutorial", "教程"),
        ("academic", "学术"), ("xiaohongshu", "小红书"), ("life_journal", "生活向"),
        ("task_oriented", "任务导向"), ("business", "商业风格"), ("meeting_minutes", "会议纪要")
    ]
    private let formats = [
        ("toc", "目录"), ("link", "原片跳转"), ("screenshot", "原片截图"), ("summary", "AI 总结")
    ]

    var body: some View {
        Section("笔记风格") {
            Picker("风格", selection: $options.prompt.style) {
                ForEach(styles, id: \.0) { id, title in Text(title).tag(id) }
            }
            TextField("补充要求（选填）", text: $options.prompt.extras, axis: .vertical)
                .lineLimit(2...6)
        }

        Section {
            ForEach(formats, id: \.0) { id, title in
                Toggle(title, isOn: Binding(
                    get: { options.prompt.formats.contains(id) },
                    set: { selected in
                        options.prompt.formats.removeAll { $0 == id }
                        if selected { options.prompt.formats.append(id) }
                    }
                ))
            }
        } header: {
            Text("笔记内容")
        } footer: {
            Text("开启原片截图会下载视频，并将抽取的画面发给笔记模型。没有字幕或语音时，也会尝试用画面生成笔记。")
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
    }
}
