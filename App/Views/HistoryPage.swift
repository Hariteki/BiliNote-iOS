import SwiftUI

struct HistoryPage: View {
    @Environment(NoteLibrary.self) private var library
    @State private var search = ""
    @State private var filter: Filter = .all
    @State private var editing = false
    @State private var selected = Set<UUID>()
    @State private var deletion = Set<UUID>()

    private enum Filter: String, CaseIterable {
        case all = "全部", notes = "已完成", failures = "失败", other = "进行中和待处理"
        func matches(_ stage: NoteStage) -> Bool {
            switch self {
            case .all: true
            case .notes: stage == .success
            case .failures: stage == .failed
            case .other: stage != .success && stage != .failed
            }
        }
    }

    private var results: [NoteJob] {
        library.jobs.reversed().filter { job in
            filter.matches(job.stage) && (search.isEmpty ||
                [job.title, job.input, job.info?.owner ?? "", job.info?.bvid ?? ""]
                    .contains { $0.localizedStandardContains(search) })
        }
    }

    var body: some View {
        let matches = results
        let ids = Set(matches.map(\.id))
        NavigationStack {
            List(selection: $selected) {
                if !matches.isEmpty {
                    Section("\(filter.rawValue) · \(matches.count)") {
                        ForEach(matches) { job in
                            Group {
                                if job.stage == .success && !editing {
                                    NavigationLink { SavedNote(job: job) } label: { row(job) }
                                } else { row(job) }
                            }
                            .tag(job.id)
                            .swipeActions {
                                Button("删除", systemImage: "trash", role: .destructive) { deletion = [job.id] }
                            }
                            .contextMenu {
                                if let source = job.info?.webpageUrl, let url = URL(string: source) {
                                    Link("打开原片", destination: url)
                                }
                                Button("删除", systemImage: "trash", role: .destructive) { deletion = [job.id] }
                            }
                        }
                    }
                }
            }
            .overlay {
                if matches.isEmpty {
                    if !search.isEmpty { ContentUnavailableView.search(text: search) }
                    else {
                        ContentUnavailableView(filter == .all ? "还没有记录" : "没有符合条件的记录",
                                               systemImage: "clock",
                                               description: Text("已添加的任务和生成的笔记会显示在这里。"))
                    }
                }
            }
            .navigationTitle("历史")
            .searchable(text: $search, prompt: "搜索标题、UP 主或视频编号")
            .environment(\.editMode, .constant(editing ? .active : .inactive))
            .onChange(of: ids) { selected.formIntersection(ids) }
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if editing {
                        Button("删除所选", systemImage: "trash", role: .destructive) { deletion = selected }
                            .disabled(selected.isEmpty)
                    }
                    Menu {
                        Picker("筛选", selection: $filter) {
                            ForEach(Filter.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }
                        if editing {
                            Button("全选当前列表") { selected = ids }
                            Button("反选") { selected = ids.subtracting(selected) }
                            Button("清空选择") { selected = [] }
                        }
                    } label: { Label("筛选和选择", systemImage: "line.3.horizontal.decrease.circle") }
                    Button(editing ? "完成" : "选择") { editing.toggle(); selected = [] }
                        .disabled(matches.isEmpty && !editing)
                }
            }
            .alert("删除 \(deletion.count) 条记录？", isPresented: Binding(
                get: { !deletion.isEmpty }, set: { if !$0 { deletion = [] } }), presenting: deletion) { pending in
                Button("删除", role: .destructive) { library.remove(pending); editing = false; selected = [] }
                Button("取消", role: .cancel) {}
            } message: { _ in
                Text("相关笔记、问答和下载内容也会删除。此操作无法撤销。")
            }
        }
    }

    private func row(_ job: NoteJob) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            JobSummary(job: job)
            Text(job.created.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(.secondary)
        }
    }
}

private struct SavedNote: View {
    let job: NoteJob
    @Environment(AppSettings.self) private var settings
    @State private var text: String?
    @State private var speech: NotePipeline.Speech?
    @State private var problem: String?

    var body: some View {
        Group {
            if let text, let info = job.info {
                NotePage(directory: job.directory, info: info, markdown: text,
                         transcript: speech?.transcript, noAudio: speech?.noAudio ?? false,
                         provider: settings.options.provider)
            } else if let problem {
                ContentUnavailableView("笔记读取失败", systemImage: "doc.badge.ellipsis", description: Text(problem))
            } else { ProgressView("正在打开笔记") }
        }
        .task(id: job.id) {
            do {
                guard job.info != nil else { throw BiliError.decode("缺少原片信息") }
                let dir = job.directory
                let result = try await Task.detached {
                    let markdown = try String(contentsOf: dir.appending(path: "note.md"), encoding: .utf8)
                    let data = try? Data(contentsOf: dir.appending(path: "speech.json"))
                    return (markdown, data.flatMap { try? JSONDecoder().decode(NotePipeline.Speech.self, from: $0) })
                }.value
                (text, speech) = result
            } catch { problem = error.localizedDescription }
        }
    }
}
