import ActivityKit
import SwiftUI
import WidgetKit

@main
struct BiliNoteWidgetBundle: WidgetBundle {
    var body: some Widget {
        ProgressWidget()
        ActivityWidget()
    }
}

// MARK: - 主屏幕最近进度

private struct ProgressEntry: TimelineEntry {
    let date: Date
    let snapshot: ProgressSnapshot?

    static let freshness: TimeInterval = 15 * 60

    var isStale: Bool {
        guard let snapshot, snapshot.isActive else { return false }
        return date.timeIntervalSince(snapshot.date) >= Self.freshness
    }
}

private struct ProgressProvider: TimelineProvider {
    func placeholder(in context: Context) -> ProgressEntry {
        let now = Date()
        return ProgressEntry(date: now, snapshot: ProgressSnapshot(
            stage: "转写中", percent: 42, isActive: true, date: now
        ))
    }

    func getSnapshot(in context: Context, completion: @escaping (ProgressEntry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : ProgressEntry(date: Date(), snapshot: .read()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<ProgressEntry>) -> Void) {
        let now = Date()
        let snapshot = ProgressSnapshot.read()
        var entries = [ProgressEntry(date: now, snapshot: snapshot)]
        var refresh = now.addingTimeInterval(3600)
        if let snapshot, snapshot.isActive {
            let expiry = snapshot.date.addingTimeInterval(ProgressEntry.freshness)
            // 即使系统延迟刷新，预排的条目也能明确标出这是较早的进度。
            if expiry > now { entries.append(ProgressEntry(date: expiry, snapshot: snapshot)) }
            refresh = now.addingTimeInterval(ProgressEntry.freshness)
        }
        completion(Timeline(entries: entries, policy: .after(refresh)))
    }
}

private struct ProgressWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: ProgressSnapshot.kind, provider: ProgressProvider()) { entry in
            ProgressWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("最近进度")
        .description("查看 BiliNote 上次记录的任务阶段和进度。")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

private struct ProgressWidgetView: View {
    let entry: ProgressEntry
    @Environment(\.widgetFamily) private var family
    @Environment(\.dynamicTypeSize) private var textSize

    private var compact: Bool { family == .systemSmall && textSize.isAccessibilitySize }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !compact {
                Label(family == .systemMedium ? "BiliNote · 最近进度" : "最近进度", systemImage: "note.text")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .widgetAccentable()
                Spacer(minLength: 0)
            }
            if let snapshot = entry.snapshot {
                let fraction = Double(min(100, max(0, snapshot.percent))) / 100
                let row = compact ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
                                  : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 4))
                row {
                    Text(snapshot.stage)
                        .lineLimit(compact ? 1 : 2)
                        .accessibilityLabel(snapshot.stage)
                    if !compact { Spacer(minLength: 0) }
                    Text(fraction, format: .percent.precision(.fractionLength(0)))
                        .monospacedDigit()
                        .fixedSize()
                }
                .font(family == .systemMedium ? .title2.bold() : (compact ? .subheadline.bold() : .headline))
                .minimumScaleFactor(0.8)
                ProgressView(value: fraction)
                    .accessibilityLabel("上次记录的进度")
                Spacer(minLength: 0)
                HStack(spacing: 4) {
                    if !compact || entry.isStale { Text(entry.isStale ? "上次记录" : "更新于") }
                    if Calendar.current.isDate(snapshot.date, inSameDayAs: entry.date) {
                        Text(snapshot.date, style: .time)
                    } else {
                        Text(snapshot.date, format: .dateTime.month().day())
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .accessibilityElement(children: .combine)
            } else {
                Text("暂无任务记录").font(.headline)
                if !compact {
                    Text("在 BiliNote 中开始生成笔记。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}

// MARK: - 实时活动展示

/// 后台任务的实时活动由系统管理，扩展只声明展示，不另行发起活动。
struct NoteActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var stage: String
        var fraction: Double

        var progress: Double { fraction.isFinite ? min(max(fraction, 0), 1) : 0 }
    }
}

private struct ActivityProgress: View {
    let state: NoteActivityAttributes.ContentState

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Label("BiliNote", systemImage: "note.text").font(.headline)
                Spacer()
                Text(state.progress, format: .percent.precision(.fractionLength(0)))
                    .font(.headline.monospacedDigit())
            }
            Text(state.stage).font(.subheadline).lineLimit(2)
            ProgressView(value: state.progress).accessibilityLabel("笔记生成进度")
        }
        .padding()
    }
}

struct ActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: NoteActivityAttributes.self) { context in
            ActivityProgress(state: context.state)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label("BiliNote", systemImage: "note.text")
                        .font(.headline)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(context.state.progress, format: .percent.precision(.fractionLength(0)))
                        .font(.headline.monospacedDigit())
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(context.state.stage).font(.subheadline).lineLimit(2)
                        ProgressView(value: context.state.progress).accessibilityLabel("笔记生成进度")
                    }
                    .padding(.horizontal, 4)
                }
            } compactLeading: {
                Image(systemName: "note.text").accessibilityLabel("BiliNote")
            } compactTrailing: {
                Text(context.state.progress, format: .percent.precision(.fractionLength(0)))
                    .font(.caption2.monospacedDigit())
                    .accessibilityLabel(context.state.stage)
                    .accessibilityValue(Text(context.state.progress, format: .percent))
            } minimal: {
                Gauge(value: context.state.progress) {
                    Text(context.state.stage)
                }
                .gaugeStyle(.accessoryCircularCapacity)
            }
        }
    }
}
