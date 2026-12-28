import SwiftUI

/// 笔记风格（与 PromptKit.styles 的键一一对应；设置页、风格预览条共用）。
struct StyleOption: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
}

enum StyleCatalog {
    static let all: [StyleOption] = [
        .init(id: "minimal", name: "精简"),
        .init(id: "detailed", name: "详细"),
        .init(id: "tutorial", name: "教程"),
        .init(id: "academic", name: "学术"),
        .init(id: "xiaohongshu", name: "小红书"),
        .init(id: "life_journal", name: "生活向"),
        .init(id: "task_oriented", name: "任务导向"),
        .init(id: "business", name: "商业风格"),
        .init(id: "meeting_minutes", name: "会议纪要"),
    ]

    static func name(for id: String) -> String {
        all.first { $0.id == id }?.name ?? id
    }
}

enum TranscriberCatalog {
    static func name(_ id: String) -> String {
        switch id {
        case "bcut": "必剪"
        case "local": "本地转写"
        case "openai": "OpenAI"
        case "groq": "Groq"
        default: id
        }
    }
}

/// 语义色调：状态徽记 / 进度 / 标签统一从这里取色。
enum AuraTone: Equatable {
    case neutral
    case accent
    case success
    case warn
    case danger
}

// MARK: - 阶段视觉映射（11 个阶段四重编码：色 + 符号 + 形状 + 短标签）

extension NoteStage {
    var tone: AuraTone {
        switch self {
        case .pending, .queued, .paused: .neutral
        case .parsing, .downloading, .transcribing, .summarizing, .saving: .accent
        case .success: .success
        case .failed: .danger
        case .systemPaused: .warn
        }
    }

    var symbol: String {
        switch self {
        case .pending: "circle.dashed"
        case .queued: "clock"
        case .parsing: "link"
        case .downloading: "arrow.down.circle"
        case .transcribing: "waveform"
        case .summarizing: "sparkles"
        case .saving: "square.and.arrow.down"
        case .success: "checkmark.circle.fill"
        case .failed: "exclamationmark.triangle.fill"
        case .paused: "pause.circle.fill"
        case .systemPaused: "pause.circle"
        }
    }

    /// 卡片/徽记上使用的短标签（≤6 字）。
    var shortLabel: String {
        switch self {
        case .systemPaused: "系统已暂停"
        default: label
        }
    }
}

enum JobStepState: Equatable {
    case pending
    case done
    case skipped
    case active
    case paused
    case failed
}

struct JobStep: Identifiable, Sendable {
    let stage: NoteStage
    let symbol: String
    let title: String
    var id: String { stage.rawValue }
}

enum JobVisuals {
    /// 管线 5 步：解析 → 媒体 → 转写 → 生成 → 保存。
    static let steps: [JobStep] = [
        .init(stage: .parsing, symbol: "link", title: "解析"),
        .init(stage: .downloading, symbol: "arrow.down.circle", title: "媒体"),
        .init(stage: .transcribing, symbol: "waveform", title: "转写"),
        .init(stage: .summarizing, symbol: "sparkles", title: "生成"),
        .init(stage: .saving, symbol: "square.and.arrow.down", title: "保存"),
    ]

    private static let order: [NoteStage] = steps.map(\.stage)

    /// 每个步骤的显示状态。`job.doneStages` 记录本次任务实际经过的阶段：
    /// 已越过但从未经过的阶段（如字幕路径跳过转写、无截图跳过媒体）显示为「跳过」。
    /// 旧任务没有该字段时，已越过的步骤按「已完成」显示，不误标跳过。
    static func stepStates(for job: NoteJob) -> [JobStepState] {
        let seen = job.doneStages
        let seenSet = seen.map(Set.init)

        func prior(_ index: Int) -> JobStepState {
            guard let seenSet else { return .done }
            return seenSet.contains(order[index]) ? .done : .skipped
        }

        switch job.stage {
        case .success:
            return order.indices.map { prior($0) }
        case .failed:
            let last = seen?.last ?? .parsing
            let failedIndex = order.firstIndex(of: last) ?? 0
            return order.indices.map { index in
                if index < failedIndex { return prior(index) }
                return index == failedIndex ? .failed : .pending
            }
        case .pending, .queued, .paused, .systemPaused:
            guard let seen, let last = seen.last, let pointer = order.firstIndex(of: last) else {
                // 还没开始过：全部未到；已暂停但从未开跑（极少见）时首步显示暂停
                return order.indices.map { _ in .pending }
            }
            return order.indices.map { index in
                if index < pointer { return prior(index) }
                return index == pointer ? .paused : .pending
            }
        default:
            let current = order.firstIndex(of: job.stage) ?? 0
            return order.indices.map { index in
                if index < current { return prior(index) }
                return index == current ? .active : .pending
            }
        }
    }

    /// 当前步骤序号（1 起）；未开始为 nil。
    static func currentStep(for job: NoteJob) -> (index: Int, title: String)? {
        let states = stepStates(for: job)
        let index = states.firstIndex { [.active, .paused, .failed].contains($0) }
            ?? states.lastIndex { $0 == .done || $0 == .skipped }
        guard let index, states[index] != .pending else { return nil }
        return (index + 1, steps[index].title)
    }

    static func duration(_ seconds: Int) -> String {
        let value = max(0, seconds)
        let tail = String(format: "%02d:%02d", value / 60 % 60, value % 60)
        return value >= 3600 ? "\(value / 3600):" + tail : tail
    }

    static func percent(_ fraction: Double) -> String {
        let value = fraction.isFinite ? min(1, max(0, fraction)) : 0
        return "\(Int((value * 100).rounded()))%"
    }
}
