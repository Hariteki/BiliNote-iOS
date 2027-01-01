import SwiftUI
import UIKit

// MARK: - 按钮样式

struct AuraPrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, minHeight: 50)
            .padding(.horizontal, 16)
            .background {
                RoundedRectangle(cornerRadius: AuraRadius.control, style: .continuous)
                    .fill(Aura.accentFill)
                    .opacity(enabled ? 1 : 0.38)
                    .overlay {
                        RoundedRectangle(cornerRadius: AuraRadius.control, style: .continuous)
                            .strokeBorder(LinearGradient(colors: [.white.opacity(0.35), .clear],
                                                         startPoint: .top, endPoint: .bottom), lineWidth: 1)
                    }
                    .shadow(color: enabled ? Aura.accentText.opacity(configuration.isPressed ? 0.06 : 0.11) : .clear,
                            radius: configuration.isPressed ? 6 : 10, x: 0, y: configuration.isPressed ? 4 : 8)
            }
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.98 : 1)
            .brightness(configuration.isPressed ? -0.05 : 0)
            .animation(reduceMotion ? nil : AuraMotion.press, value: configuration.isPressed)
    }
}

/// 紧凑强调按钮：渐变底白字、最小高 44，用于输入卡内「粘贴」等局部关键动作。
/// 与主 CTA 同色系但小一档（主 CTA 全宽 50 高），层级：主 CTA > 粘贴 > 次按钮。
struct AuraAccentButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .frame(minHeight: 44)
            .background {
                RoundedRectangle(cornerRadius: AuraRadius.control, style: .continuous)
                    .fill(Aura.accentFill)
                    .opacity(enabled ? 1 : 0.38)
                    .overlay {
                        RoundedRectangle(cornerRadius: AuraRadius.control, style: .continuous)
                            .strokeBorder(LinearGradient(colors: [.white.opacity(0.35), .clear],
                                                         startPoint: .top, endPoint: .bottom), lineWidth: 1)
                    }
                    .shadow(color: enabled ? Aura.accentText.opacity(configuration.isPressed ? 0.06 : 0.11) : .clear,
                            radius: configuration.isPressed ? 6 : 10, x: 0, y: configuration.isPressed ? 4 : 7)
            }
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1)
            .brightness(configuration.isPressed ? -0.05 : 0)
            .animation(reduceMotion ? nil : AuraMotion.press, value: configuration.isPressed)
    }
}

struct AuraSoftButtonStyle: ButtonStyle {
    var small = false
    /// 撑满父容器宽度（任务详情底部的并排按钮用）
    var expands = false
    /// 视觉高度：默认 44，与危险按钮 / 输入框 / 粘贴按钮一致；与 50 高主 CTA 并排的圆钮可传 50
    var height: CGFloat = 44
    var radius: CGFloat = AuraRadius.small
    @Environment(\.isEnabled) private var enabled
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: small ? 14 : 15, weight: .medium))
            .foregroundStyle(Aura.ink)
            .padding(.horizontal, small ? 12 : 14)
            // 背景直接铺满 44 高（不再靠外层透明热区凑数），图标按钮最小宽度同高 → 44×44
            .frame(minWidth: height, maxWidth: expands ? .infinity : nil, minHeight: height)
            .background {
                let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
                shape
                    .fill(Aura.surface)
                    .shadow(color: scheme == .dark ? .clear : Color(hex: "#566896").opacity(0.14), radius: 2, x: 0, y: 1)
                    .overlay {
                        shape
                            .strokeBorder(scheme == .dark ? Color.white.opacity(0.10) : Color.white.opacity(0.7), lineWidth: 1)
                    }
                    .opacity(configuration.isPressed ? 0.82 : 1)
            }
            .contentShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .opacity(enabled ? 1 : 0.4)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.98 : 1)
            .animation(reduceMotion ? nil : AuraMotion.press, value: configuration.isPressed)
    }
}

/// 紧凑胶囊按钮（选择入口 / 全选 / 反选 / 删除所选 / 完成 共用）：
/// 视觉高 32、胶囊底、13 Semibold；`tone` 区分主题浅底 / 主题渐变 / 危险浅底三种语义。
enum AuraPillTone {
    case tint
    case filled
    case danger
}

struct AuraPillButtonStyle: ButtonStyle {
    var tone: AuraPillTone = .tint
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(foreground)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, 10)
            .frame(minHeight: 32)
            .background { background(pressed: configuration.isPressed) }
            .contentShape(Capsule())
            .opacity(enabled ? 1 : 0.38)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.95 : 1)
            .animation(reduceMotion ? nil : AuraMotion.press, value: configuration.isPressed)
    }

    private var foreground: Color {
        switch tone {
        case .tint: Aura.accentText
        case .filled: .white
        case .danger: Aura.dangerText
        }
    }

    @ViewBuilder
    private func background(pressed: Bool) -> some View {
        switch tone {
        case .tint:
            Capsule().fill(Aura.accentTint)
                .overlay(Capsule().strokeBorder(Aura.accentText.opacity(0.18), lineWidth: 1))
                .opacity(pressed ? 0.8 : 1)
        case .filled:
            Capsule().fill(Aura.accentFill)
                .overlay(Capsule().strokeBorder(LinearGradient(colors: [.white.opacity(0.35), .clear],
                                                               startPoint: .top, endPoint: .bottom), lineWidth: 1))
                .shadow(color: Aura.accentText.opacity(pressed ? 0.06 : 0.11), radius: 4, x: 0, y: 2)
                .opacity(pressed ? 0.88 : 1)
        case .danger:
            Capsule().fill(Aura.danger.opacity(0.12))
                .overlay(Capsule().strokeBorder(Aura.danger.opacity(0.24), lineWidth: 1))
                .opacity(pressed ? 0.8 : 1)
        }
    }
}

struct AuraDangerButtonStyle: ButtonStyle {
    var expands = false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.colorScheme) private var scheme

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .medium))
            .foregroundStyle(Aura.dangerText)
            .padding(.horizontal, 12)
            .frame(minWidth: expands ? nil : 44, maxWidth: expands ? .infinity : nil, minHeight: 44)
            .background {
                RoundedRectangle(cornerRadius: AuraRadius.small, style: .continuous)
                    .fill(Aura.danger.opacity(scheme == .dark ? 0.16 : 0.10))
                    .overlay {
                        RoundedRectangle(cornerRadius: AuraRadius.small, style: .continuous)
                            .strokeBorder(Aura.danger.opacity(0.24), lineWidth: 1)
                    }
                    .opacity(configuration.isPressed ? 0.75 : 1)
            }
            .contentShape(Rectangle())
            .opacity(enabled ? 1 : 0.4)
    }
}

// MARK: - 状态徽记

struct AuraStatusChip: View {
    let text: String
    let tone: AuraTone
    var symbol: String? = nil

    var body: some View {
        HStack(spacing: 5) {
            if let symbol {
                Image(systemName: symbol).font(.system(size: 10, weight: .bold))
            } else {
                Circle().fill(Aura.toneFill(tone)).frame(width: 6, height: 6)
                    .overlay(Circle().strokeBorder(Aura.toneText(tone).opacity(0.55), lineWidth: 0.8))
            }
            Text(text).font(.system(size: 12, weight: .medium)).lineLimit(1)
        }
        .foregroundStyle(Aura.toneText(tone))
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Capsule().fill(Aura.toneFill(tone).opacity(0.11)))
        .overlay(Capsule().strokeBorder(Aura.toneText(tone).opacity(0.16), lineWidth: 1))
    }
}

/// 圆形阶段徽记：浅底 + 符号 + 1px 深色描边（保证浅色语义色也有 3:1 图形对比）。
struct AuraStatusBadge: View {
    let tone: AuraTone
    let symbol: String
    var size: CGFloat = 20

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.54, weight: .bold))
            .foregroundStyle(Aura.toneText(tone))
            .frame(width: size, height: size)
            .background(Circle().fill(Aura.toneFill(tone).opacity(0.13)))
            .overlay(Circle().strokeBorder(Aura.toneText(tone).opacity(0.40), lineWidth: 1))
    }
}

struct AuraOptionChip: View {
    let title: String
    let selected: Bool
    var symbol: String? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let symbol { Image(systemName: symbol).font(.system(size: 13, weight: .semibold)) }
                Text(title).font(.system(size: 14, weight: .medium))
            }
            .foregroundStyle(selected ? Aura.accentText : Aura.ink2)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background {
                RoundedRectangle(cornerRadius: AuraRadius.small, style: .continuous)
                    .fill(selected ? Aura.accentTint : Aura.surface)
            }
            .overlay {
                RoundedRectangle(cornerRadius: AuraRadius.small, style: .continuous)
                    .strokeBorder(selected ? Aura.accentText : Aura.line, lineWidth: selected ? 1.5 : 1)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }
}

// MARK: - 拟态分段

struct AuraSegmentItem: Identifiable, Hashable {
    let id: String
    let title: String
    var symbol: String? = nil
}

struct AuraSegmented: View {
    let items: [AuraSegmentItem]
    @Binding var selection: String
    @Namespace private var namespace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 2) {
            ForEach(items) { item in
                let on = item.id == selection
                Button {
                    withAnimation(reduceMotion || AuraStaticUI.enabled ? nil : AuraMotion.segment) { selection = item.id }
                } label: {
                    HStack(spacing: 5) {
                        if let symbol = item.symbol {
                            Image(systemName: symbol).font(.system(size: 13, weight: .semibold))
                        }
                        Text(item.title).font(.system(size: 14, weight: .semibold))
                    }
                    .foregroundStyle(on ? Aura.ink : Aura.ink2)
                    .frame(maxWidth: .infinity, minHeight: 36)
                    .background {
                        if on {
                            RoundedRectangle(cornerRadius: AuraRadius.small, style: .continuous)
                                .fill(Aura.surface)
                                .shadow(color: Aura.lineStrong.opacity(0.6), radius: 2, x: 0, y: 1)
                                .overlay {
                                    RoundedRectangle(cornerRadius: AuraRadius.small, style: .continuous)
                                        .strokeBorder(Color.white.opacity(0.7), lineWidth: 1)
                                }
                                .matchedGeometryEffect(id: "aura.segment", in: namespace)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("segment-\(item.title)")
                .accessibilityLabel(item.title)
                .accessibilityAddTraits(on ? [.isSelected] : [])
            }
        }
        .padding(4)
        .auraInset(radius: AuraRadius.control)
    }
}

// MARK: - 进度

struct AuraProgressRing: View {
    let fraction: Double
    var tone: AuraTone = .accent
    var size: CGFloat = 52
    var lineWidth: CGFloat = 4
    var centerSymbol: String? = nil
    var showsPercent = true

    var body: some View {
        let value = fraction.isFinite ? min(1, max(0, fraction)) : 0
        ZStack {
            Circle().stroke(Aura.lineStrong, lineWidth: lineWidth)
            if tone == .danger {
                Circle().stroke(Aura.danger.opacity(0.85), lineWidth: lineWidth)
            } else if tone == .success {
                Circle().stroke(Aura.success, lineWidth: lineWidth)
            } else {
                Circle()
                    .trim(from: 0, to: value <= 0 ? 0.02 : value)
                    .stroke(tone == .neutral ? AnyShapeStyle(Aura.ink3) : AnyShapeStyle(Aura.accentFill),
                            style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            if let centerSymbol {
                Image(systemName: centerSymbol)
                    .font(.system(size: size * 0.32, weight: .bold))
                    .foregroundStyle(Aura.toneText(tone))
            } else if showsPercent {
                Text(JobVisuals.percent(value))
                    .font(.system(size: size * 0.25, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(tone == .neutral ? Aura.ink2 : Aura.toneText(tone))
                    .minimumScaleFactor(0.7)
                    .lineLimit(1)
            }
        }
        .frame(width: size, height: size)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("任务进度")
        .accessibilityValue(JobVisuals.percent(value))
    }
}

// MARK: - 封面缩略图

/// 封面占位：固定 16:9；加载链 = 磁盘缓存 → 本地回退（如笔记首图）→ 占位。
struct AuraThumb: View {
    let url: String?
    /// nil 表示撑满宽度（16:9 头图）；固定值表示行内缩略图。
    var width: CGFloat? = 96
    var radius: CGFloat = 12
    var maxPixel: Int = 360
    var localFallback: URL? = nil
    var placeholderSymbol: String = "play.rectangle"
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let width {
                content.frame(width: width, height: width * 9 / 16)
            } else {
                content.aspectRatio(16 / 9, contentMode: .fit).frame(maxWidth: .infinity)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(Aura.line, lineWidth: 1)
        }
        .task(id: "\(url ?? "")|\(maxPixel)|\(localFallback?.path ?? "")") {
            await load()
        }
    }

    @ViewBuilder private var content: some View {
        if let image {
            Image(uiImage: image).resizable().scaledToFill()
        } else {
            ZStack {
                Aura.accentTint
                Image(systemName: placeholderSymbol)
                    .font(.system(size: width == nil ? 36 : 18, weight: .medium))
                    .foregroundStyle(Aura.accentText.opacity(0.55))
            }
        }
    }

    private func load() async {
        if let address = url, !address.isEmpty,
           let loaded = try? await NoteCache.shared.thumbnail(address, maxPixel: maxPixel) {
            image = loaded
            return
        }
        if let localFallback, let local = UIImage(contentsOfFile: localFallback.path) {
            image = local
            return
        }
        image = nil
    }
}

/// 封面右下角的时长胶囊（规范：高 22、圆角 8、白字 12 Medium tabular、内距 6/4）。
struct AuraDurationBadge: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 12, weight: .medium, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(.white)
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Aura.scrim.opacity(0.92)))
    }
}

// MARK: - 管线步骤可视化

struct AuraStepChain: View {
    let states: [JobStepState]
    var nodeSize: CGFloat = 18

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(JobVisuals.steps.enumerated()), id: \.offset) { index, step in
                node(step, state: states[safe: index] ?? .pending)
                if index < JobVisuals.steps.count - 1 {
                    Capsule()
                        .fill(connectorColor(after: states[safe: index] ?? .pending))
                        .frame(height: 2)
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, 3)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    @ViewBuilder private func node(_ step: JobStep, state: JobStepState) -> some View {
        switch state {
        case .done:
            Circle().fill(Aura.success).frame(width: nodeSize, height: nodeSize)
                .overlay { Image(systemName: "checkmark").font(.system(size: nodeSize * 0.48, weight: .bold)).foregroundStyle(.white) }
        case .skipped:
            Circle().fill(Aura.sunken).frame(width: nodeSize, height: nodeSize)
                .overlay { Circle().strokeBorder(style: StrokeStyle(lineWidth: 1.2, dash: [2.5, 2.5])).foregroundStyle(Aura.ink3) }
                .overlay { Image(systemName: "waveform.slash").font(.system(size: nodeSize * 0.44, weight: .semibold)).foregroundStyle(Aura.ink3) }
        case .active:
            Circle().fill(Aura.accentFill).frame(width: nodeSize, height: nodeSize)
                .overlay { Image(systemName: step.symbol).font(.system(size: nodeSize * 0.48, weight: .bold)).foregroundStyle(.white) }
        case .paused:
            Circle().fill(Aura.ink3.opacity(0.18)).frame(width: nodeSize, height: nodeSize)
                .overlay { Image(systemName: "pause.fill").font(.system(size: nodeSize * 0.42, weight: .bold)).foregroundStyle(Aura.ink2) }
        case .failed:
            Circle().fill(Aura.danger).frame(width: nodeSize, height: nodeSize)
                .overlay { Image(systemName: "exclamationmark").font(.system(size: nodeSize * 0.52, weight: .bold)).foregroundStyle(.white) }
        case .pending:
            Circle().strokeBorder(Aura.lineStrong, lineWidth: 1.5).frame(width: nodeSize - 2, height: nodeSize - 2)
                .overlay { Image(systemName: step.symbol).font(.system(size: nodeSize * 0.40, weight: .medium)).foregroundStyle(Aura.ink3.opacity(0.6)) }
        }
    }

    private func connectorColor(after state: JobStepState) -> Color {
        switch state {
        case .done, .skipped: Aura.success.opacity(0.45)
        case .failed: Aura.danger.opacity(0.5)
        default: Aura.lineStrong
        }
    }

    private var accessibilityText: String {
        if let index = states.firstIndex(where: { [.active, .paused, .failed].contains($0) }) {
            return "步骤 \(index + 1)/\(JobVisuals.steps.count)，\(JobVisuals.steps[index].title)"
        }
        let done = states.filter { $0 == .done || $0 == .skipped }.count
        return done == 0 ? "步骤尚未开始" : "步骤已完成 \(done)/\(JobVisuals.steps.count)"
    }
}

/// 任务详情里的阶段轨（36pt 徽章 + 步骤名）。
struct AuraStageRail: View {
    let states: [JobStepState]

    var body: some View {
        HStack(alignment: .top, spacing: 4) {
            ForEach(Array(JobVisuals.steps.enumerated()), id: \.offset) { index, step in
                let state = states[safe: index] ?? .pending
                VStack(spacing: 6) {
                    badge(step, state: state)
                    Text(step.title)
                        .font(.system(size: 11, weight: state == .active || state == .failed ? .semibold : .regular))
                        .foregroundStyle(textColor(state))
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(step.title)，\(stateText(state))")
            }
        }
    }

    @ViewBuilder private func badge(_ step: JobStep, state: JobStepState) -> some View {
        let size: CGFloat = 36
        switch state {
        case .done:
            Circle().fill(Aura.success.opacity(0.16)).frame(width: size, height: size)
                .overlay { Image(systemName: "checkmark").font(.system(size: 14, weight: .bold)).foregroundStyle(Aura.successText) }
                .overlay { Circle().strokeBorder(Aura.successText.opacity(0.35), lineWidth: 1) }
        case .skipped:
            Circle().fill(Aura.sunken).frame(width: size, height: size)
                .overlay { Circle().strokeBorder(style: StrokeStyle(lineWidth: 1.2, dash: [3, 3])).foregroundStyle(Aura.ink3) }
                .overlay { Image(systemName: "waveform.slash").font(.system(size: 14, weight: .semibold)).foregroundStyle(Aura.ink3) }
        case .active:
            Circle().fill(Aura.accentFill).frame(width: size, height: size)
                .overlay { Image(systemName: step.symbol).font(.system(size: 15, weight: .bold)).foregroundStyle(.white) }
        case .paused:
            Circle().fill(Aura.sunken).frame(width: size, height: size)
                .overlay { Image(systemName: "pause.fill").font(.system(size: 13, weight: .bold)).foregroundStyle(Aura.ink2) }
                .overlay { Circle().strokeBorder(Aura.lineStrong, lineWidth: 1) }
        case .failed:
            Circle().fill(Aura.danger.opacity(0.16)).frame(width: size, height: size)
                .overlay { Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 14, weight: .bold)).foregroundStyle(Aura.dangerText) }
                .overlay { Circle().strokeBorder(Aura.dangerText.opacity(0.4), lineWidth: 1) }
        case .pending:
            Circle().fill(Aura.sunken).frame(width: size, height: size)
                .overlay { Image(systemName: step.symbol).font(.system(size: 14, weight: .medium)).foregroundStyle(Aura.ink3.opacity(0.65)) }
                .overlay { Circle().strokeBorder(Aura.line, lineWidth: 1) }
        }
    }

    private func textColor(_ state: JobStepState) -> Color {
        switch state {
        case .active: Aura.ink
        case .failed: Aura.dangerText
        case .done: Aura.ink2
        case .paused: Aura.ink2
        default: Aura.ink3
        }
    }

    private func stateText(_ state: JobStepState) -> String {
        switch state {
        case .done: "已完成"
        case .skipped: "已跳过"
        case .active: "进行中"
        case .paused: "已暂停"
        case .failed: "失败"
        case .pending: "未开始"
        }
    }
}

// MARK: - 生成页视频预览卡

struct AuraVideoPreviewCard: View {
    let info: VideoInfo
    let summary: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            AuraThumb(url: info.cover, width: nil, radius: 12, maxPixel: 360)
                .overlay(alignment: .bottomTrailing) {
                    if info.duration > 0 {
                        AuraDurationBadge(text: JobVisuals.duration(info.duration)).padding(6)
                    }
                }
            Text(info.title)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Aura.ink)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            HStack(spacing: 6) {
                if !info.owner.isEmpty {
                    Text(info.owner).lineLimit(1)
                    Text("·")
                }
                Text(JobVisuals.duration(info.duration)).monospacedDigit()
                Spacer(minLength: 6)
                Text(summary)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Aura.accentText)
                    .padding(.horizontal, 7).padding(.vertical, 3)
                    .background(Capsule().fill(Aura.accentTint))
                    .lineLimit(1)
            }
            .font(.system(size: 13))
            .foregroundStyle(Aura.ink2)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("视频预览：\(info.title)，\(info.owner)，时长 \(JobVisuals.duration(info.duration))，\(summary)")
    }
}

// MARK: - 风格预览条

struct AuraStylePreviewStrip: View {
    @Binding var style: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 10) {
                ForEach(StyleCatalog.all) { item in
                    card(item)
                }
            }
            .padding(.vertical, 6)
            .padding(.horizontal, 2)
        }
    }

    private func card(_ item: StyleOption) -> some View {
        let on = style == item.id
        return Button {
            withAnimation(reduceMotion || AuraStaticUI.enabled ? nil : AuraMotion.press) { style = item.id }
        } label: {
            VStack(spacing: 6) {
                MiniStyleArt(kind: item.id)
                    .frame(width: 60, height: 68)
                    .padding(6)
                    .background(RoundedRectangle(cornerRadius: AuraRadius.small, style: .continuous).fill(Aura.surface))
                    .overlay {
                        RoundedRectangle(cornerRadius: AuraRadius.small, style: .continuous)
                            .strokeBorder(on ? Aura.accentText : Aura.line, lineWidth: on ? 1.5 : 1)
                    }
                    .overlay(alignment: .topTrailing) {
                        if on {
                            Image(systemName: "checkmark")
                                .font(.system(size: 8, weight: .bold)).foregroundStyle(.white)
                                .frame(width: 16, height: 16)
                                .background(Circle().fill(Aura.accentText))
                                .offset(x: 4, y: -4)
                        }
                    }
                Text(item.name)
                    .font(.system(size: 12, weight: on ? .semibold : .regular))
                    .foregroundStyle(on ? Aura.ink : Aura.ink2)
                    .lineLimit(1)
            }
            .frame(width: 76)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("style-\(item.id)")
        .accessibilityLabel("\(item.name)，风格预览")
        .accessibilityHint("选择后会改变笔记的写法")
        .accessibilityAddTraits(on ? [.isSelected] : [])
    }
}

/// 9 种风格的迷你版式示意（纯 Shape 自绘，不用图片素材）。
private struct MiniStyleArt: View {
    let kind: String
    private var line: Color { Aura.ink3.opacity(0.38) }
    private var strong: Color { Aura.ink2.opacity(0.55) }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            switch kind {
            case "minimal":
                bar(strong, w: 0.62, h: 5)
                capsule(0.9, h: 3)
                capsule(0.75, h: 3)
                capsule(0.5, h: 3)
            case "detailed":
                bar(strong, w: 0.7, h: 5)
                capsule(1.0, h: 3); capsule(0.95, h: 3); capsule(1.0, h: 3); capsule(0.8, h: 3)
                bar(strong, w: 0.45, h: 4)
                capsule(0.9, h: 3); capsule(0.7, h: 3)
            case "tutorial":
                bar(strong, w: 0.55, h: 5)
                numbered(1); numbered(2); numbered(3)
                capsule(0.6, h: 3)
            case "academic":
                bar(strong, w: 0.68, h: 5)
                capsule(0.92, h: 3)
                RoundedRectangle(cornerRadius: 3).fill(Aura.ink3.opacity(0.16)).frame(height: 12).overlay(Capsule().fill(Aura.accentText.opacity(0.5)).frame(width: 22, height: 4))
                capsule(0.85, h: 3); capsule(0.6, h: 3)
            case "xiaohongshu":
                bar(strong, w: 0.8, h: 6)
                RoundedRectangle(cornerRadius: 3).fill(Aura.accentText.opacity(0.22)).frame(height: 14)
                capsule(0.88, h: 3); capsule(0.7, h: 3)
                HStack(spacing: 3) { Circle().fill(Aura.accentText.opacity(0.45)).frame(width: 6, height: 6); Circle().fill(Aura.warn.opacity(0.6)).frame(width: 6, height: 6); Circle().fill(Aura.success.opacity(0.55)).frame(width: 6, height: 6) }
            case "life_journal":
                capsule(0.42, h: 4)
                bar(strong, w: 0.5, h: 4)
                capsule(0.9, h: 3); capsule(0.8, h: 3); capsule(0.45, h: 3)
            case "task_oriented":
                bar(strong, w: 0.55, h: 5)
                checkRow(0.85); checkRow(0.7); checkRow(0.78); checkRow(0.5)
            case "business":
                bar(strong, w: 0.6, h: 5)
                HStack(alignment: .bottom, spacing: 4) {
                    RoundedRectangle(cornerRadius: 1.5).fill(Aura.accentText.opacity(0.35)).frame(width: 7, height: 14)
                    RoundedRectangle(cornerRadius: 1.5).fill(Aura.accentText.opacity(0.55)).frame(width: 7, height: 22)
                    RoundedRectangle(cornerRadius: 1.5).fill(Aura.accentText.opacity(0.4)).frame(width: 7, height: 18)
                    RoundedRectangle(cornerRadius: 1.5).fill(Aura.accentText.opacity(0.65)).frame(width: 7, height: 28)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                capsule(0.8, h: 3); capsule(0.55, h: 3)
            default: // meeting_minutes
                bar(strong, w: 0.6, h: 5)
                blockRow(); blockRow(); blockRow()
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func bar(_ color: Color, w: CGFloat, h: CGFloat) -> some View {
        GeometryReader { geo in
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: geo.size.width * w, height: h)
        }
        .frame(height: 6)
    }

    private func capsule(_ ratio: CGFloat, h: CGFloat) -> some View {
        GeometryReader { geo in
            RoundedRectangle(cornerRadius: h / 2).fill(line).frame(width: geo.size.width * ratio, height: h)
        }
        .frame(height: h)
    }

    private func numbered(_ n: Int) -> some View {
        HStack(spacing: 4) {
            Circle().fill(Aura.accentText.opacity(0.22)).frame(width: 9, height: 9)
                .overlay { Text("\(n)").font(.system(size: 6, weight: .bold)).foregroundStyle(Aura.accentText) }
            RoundedRectangle(cornerRadius: 1.5).fill(line).frame(height: 3.5)
        }
    }

    private func checkRow(_ ratio: CGFloat) -> some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 2).strokeBorder(Aura.ink3.opacity(0.5), lineWidth: 1).frame(width: 8, height: 8)
            GeometryReader { geo in
                RoundedRectangle(cornerRadius: 1.5).fill(line).frame(width: geo.size.width * ratio, height: 3.5)
            }.frame(height: 4)
        }
    }

    private func blockRow() -> some View {
        HStack(spacing: 4) {
            Circle().fill(Aura.accentText.opacity(0.4)).frame(width: 5, height: 5)
            RoundedRectangle(cornerRadius: 1.5).fill(line).frame(height: 3.5)
        }
    }
}

// MARK: - 首字母字徽（服务商 / 账号）

struct AuraProviderMark: View {
    let name: String
    var size: CGFloat = 28

    private var letter: String {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        if let first = trimmed.first, first.isASCII, first.isLetter { return String(first).uppercased() }
        if trimmed.hasPrefix("OpenAI") { return "O" }
        if trimmed.hasPrefix("OpenRouter") { return "O" }
        if trimmed.hasPrefix("Google") { return "G" }
        if trimmed.hasPrefix("Anthropic") { return "A" }
        if trimmed.hasPrefix("通义") { return "通" }
        if trimmed.hasPrefix("自定义") { return "自" }
        return String(trimmed.prefix(1))
    }

    var body: some View {
        Text(letter)
            .font(.system(size: size * 0.46, weight: .bold, design: .rounded))
            .foregroundStyle(Aura.accentText)
            .frame(width: size, height: size)
            .background(RoundedRectangle(cornerRadius: size * 0.3, style: .continuous).fill(Aura.accentTint))
            .overlay {
                RoundedRectangle(cornerRadius: size * 0.3, style: .continuous)
                    .strokeBorder(Aura.accentText.opacity(0.22), lineWidth: 1)
            }
            .accessibilityHidden(true)
    }
}

// MARK: - 空态

struct AuraEmptyArt: View {
    let symbol: String
    let title: String
    let caption: String

    var body: some View {
        VStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(RadialGradient(colors: [Aura.accentText.opacity(0.18), Aura.accentText.opacity(0.02)],
                                         center: .center, startRadius: 4, endRadius: 46))
                    .frame(width: 88, height: 88)
                Image(systemName: symbol)
                    .font(.system(size: 30, weight: .medium))
                    .foregroundStyle(Aura.accentText.opacity(0.85))
            }
            Text(title)
                .font(.system(size: 16, weight: .semibold, design: .rounded))
                .foregroundStyle(Aura.ink)
            Text(caption)
                .font(.system(size: 13))
                .foregroundStyle(Aura.ink3)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 26)
    }
}

// MARK: - 页内大标题 / 搜索胶囊

struct AuraPageHeader: View {
    let title: String
    var trailing: AnyView? = nil

    var body: some View {
        HStack(alignment: .lastTextBaseline) {
            Text(title)
                .font(.system(size: 30, weight: .bold, design: .rounded))
                .foregroundStyle(Aura.ink)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            if let trailing { trailing }
        }
    }
}

struct AuraSearchField: View {
    let placeholder: String
    @Binding var text: String
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Aura.accentText)
            TextField("", text: $text, prompt: Text(placeholder).foregroundStyle(Aura.ink3))
                .font(.system(size: 15))
                .foregroundStyle(Aura.ink)
                .textFieldStyle(.plain)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .focused($focused)
                .submitLabel(.search)
                .accessibilityIdentifier("search-field")
            if !text.isEmpty {
                Button("清除搜索", systemImage: "xmark.circle.fill") { text = "" }
                    .labelStyle(.iconOnly)
                    .foregroundStyle(Aura.ink3)
                    .buttonStyle(.plain)
                    .frame(width: 30, height: 30)       // 视觉 30
                    .contentShape(Rectangle())
                    .frame(width: 44, height: 44)       // 热区 44
            }
            if focused {
                // 点击输入框弹出键盘后显示，一键收起键盘（不改变搜索内容）
                Button {
                    focused = false
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "keyboard.chevron.compact.down")
                            .font(.system(size: 12, weight: .semibold))
                        Text("收起")
                            .font(.system(size: 13, weight: .semibold))
                    }
                    .foregroundStyle(Aura.accentText)
                    .padding(.horizontal, 10)
                    .frame(height: 30)
                    .background(Capsule().fill(Aura.accentTint))
                    .contentShape(Rectangle())
                    .frame(minHeight: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("收起键盘")
                .accessibilityIdentifier("dismiss-keyboard")
                .transition(.opacity.combined(with: .scale(scale: 0.92)))
            }
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 44)
        .auraInset(radius: 999)
        .animation(AuraStaticUI.enabled ? nil : .snappy(duration: 0.18), value: focused)
    }
}

// MARK: - 悬浮 TabBar

struct AuraFloatingTabBar: View {
    @Binding var selection: AppTab
    @Namespace private var namespace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private struct Item {
        let tab: AppTab
        let title: String
        let symbol: String
        let selectedSymbol: String
        let identifier: String
    }

    private let items: [Item] = [
        .init(tab: .create, title: "生成", symbol: "plus.circle", selectedSymbol: "plus.circle.fill", identifier: "tab-create"),
        .init(tab: .notes, title: "笔记", symbol: "book", selectedSymbol: "book.fill", identifier: "tab-notes"),
        .init(tab: .favorites, title: "收藏", symbol: "bookmark", selectedSymbol: "bookmark.fill", identifier: "tab-favorites"),
        .init(tab: .settings, title: "设置", symbol: "gearshape", selectedSymbol: "gearshape.fill", identifier: "tab-settings"),
    ]

    var body: some View {
        HStack(spacing: 0) {
            ForEach(items, id: \.tab) { item in
                let on = item.tab == selection
                Button {
                    withAnimation(reduceMotion || AuraStaticUI.enabled ? nil : AuraMotion.tab) { selection = item.tab }
                } label: {
                    VStack(spacing: 2) {
                        Image(systemName: on ? item.selectedSymbol : item.symbol)
                            .font(.system(size: 19, weight: .semibold))
                        Text(item.title).font(.system(size: 10, weight: .medium))
                    }
                    .foregroundStyle(on ? Color.white : Aura.ink2)
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .background {
                        if on {
                            Capsule().fill(Aura.accentFill)
                                .matchedGeometryEffect(id: "aura.tab", in: namespace)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier(item.identifier)
                .accessibilityLabel(item.title)
                .accessibilityAddTraits(on ? [.isSelected] : [])
            }
        }
        .padding(6)
        .frame(height: 60)
        .background {
            if reduceTransparency {
                Capsule().fill(Aura.surface)
            } else {
                Capsule().fill(.ultraThinMaterial).overlay { Capsule().fill(Aura.surface.opacity(0.86)) }
            }
        }
        .overlay(Capsule().strokeBorder(Aura.lineStrong, lineWidth: 1))
        .shadow(color: Color(hex: "#101522").opacity(0.16), radius: 14, x: 0, y: 8)
        .padding(.horizontal, 28)
        .padding(.bottom, 6)
        .ignoresSafeArea(.keyboard, edges: .bottom)
    }
}

// MARK: - 未配置提示 / 完成胶囊

struct AuraConfigBanner: View {
    let action: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "exclamationmark.circle.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Aura.warnText)
                Text("还没有配置 AI 模型，生成笔记前需要先完成设置。")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Aura.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button("设置 AI 模型后即可开始生成", action: action)
                .buttonStyle(AuraSoftButtonStyle(small: true))
        }
        .padding(.horizontal, AuraSpace.card)
        .padding(.top, AuraSpace.card)
        .padding(.bottom, AuraSpace.card)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: AuraRadius.control, style: .continuous).fill(Aura.warn.opacity(0.10)))
        .overlay {
            RoundedRectangle(cornerRadius: AuraRadius.control, style: .continuous)
                .strokeBorder(Aura.warn.opacity(0.28), lineWidth: 1)
        }
    }
}

struct AuraCompletionBanner: View {
    let job: NoteJob
    let onOpen: () -> Void
    let onClose: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            AuraThumb(url: job.info?.cover, width: 40, radius: 8, maxPixel: 160)
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Aura.successText)
            Text("笔记已生成")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Aura.ink)
                .lineLimit(1)
            Spacer(minLength: 4)
            Button("查看", action: onOpen)
                .buttonStyle(AuraSoftButtonStyle(small: true))
                .accessibilityIdentifier("completion-open")
            Button("关闭", systemImage: "xmark", action: onClose)
                .labelStyle(.iconOnly)
                .buttonStyle(.plain)
                .foregroundStyle(Aura.ink3)
                .frame(width: 44, height: 44)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .auraRaised(radius: AuraRadius.row)
    }
}

// MARK: - 任务卡

struct AuraJobCard: View {
    let job: NoteJob
    let onStart: () -> Void
    let onPause: () -> Void
    let onOptions: () -> Void
    let onDelete: () -> Void
    let onDetail: () -> Void

    private var active: Bool { job.stage.active || job.stage == .queued }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            AuraStepChain(states: JobVisuals.stepStates(for: job))
            if job.stage == .failed && !job.message.isEmpty {
                Text(job.message)
                    .font(.system(size: 12))
                    .foregroundStyle(Aura.dangerText)
                    .lineLimit(1)
            }
            Rectangle().fill(Aura.line).frame(height: 1)
            actions
        }
        .padding(16)
        .background {
            if job.stage.active {
                Color.clear.auraRaised(radius: AuraRadius.card)
            } else {
                Color.clear.auraSoft(radius: AuraRadius.card)
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: AuraRadius.card, style: .continuous))
        .onTapGesture { onDetail() }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            AuraThumb(url: job.info?.cover, width: 96, radius: 12, maxPixel: 360)
                .overlay(alignment: .bottomTrailing) {
                    if let info = job.info, info.duration > 0 {
                        AuraDurationBadge(text: JobVisuals.duration(info.duration)).padding(6)
                    }
                }
            VStack(alignment: .leading, spacing: 4) {
                Text(job.title)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Aura.ink)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                if let info = job.info, !info.owner.isEmpty {
                    Text(info.owner)
                        .font(.system(size: 13))
                        .foregroundStyle(Aura.ink2)
                        .lineLimit(1)
                }
                HStack(spacing: 5) {
                    AuraStatusBadge(tone: job.stage.tone, symbol: job.stage.symbol, size: 16)
                    Text(statusText)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Aura.toneText(job.stage.tone))
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            ring
        }
    }

    private var statusText: String {
        if job.stage.active, !job.message.isEmpty { return job.message }
        return job.stage.shortLabel
    }

    @ViewBuilder private var ring: some View {
        switch job.stage {
        case .failed:
            AuraProgressRing(fraction: job.fraction, tone: .danger, size: 52, centerSymbol: "exclamationmark")
        case .success:
            AuraProgressRing(fraction: 1, tone: .success, size: 52, centerSymbol: "checkmark", showsPercent: false)
        case .pending:
            AuraProgressRing(fraction: 0, tone: .neutral, size: 52, centerSymbol: "circle.dashed")
        case .paused, .systemPaused:
            AuraProgressRing(fraction: job.fraction, tone: .neutral, size: 52, centerSymbol: "pause.fill")
        default:
            AuraProgressRing(fraction: job.fraction, tone: .accent, size: 52)
        }
    }

    private var actions: some View {
        HStack(spacing: 8) {
            if job.canStart {
                Button(startTitle, systemImage: "play.fill", action: onStart)
                    .buttonStyle(AuraSoftButtonStyle())
            } else {
                Button("暂停", systemImage: "pause.fill", action: onPause)
                    .buttonStyle(AuraSoftButtonStyle())
            }
            Button("选项", systemImage: "slider.horizontal.3", action: onOptions)
                .buttonStyle(AuraSoftButtonStyle())
            Button("详情", systemImage: "info.circle", action: onDetail)
                .labelStyle(.iconOnly)
                .buttonStyle(AuraSoftButtonStyle())
            Spacer(minLength: 4)
            Button("删除", systemImage: "trash", role: .destructive, action: onDelete)
                .labelStyle(.iconOnly)
                .buttonStyle(AuraDangerButtonStyle())
        }
    }

    private var startTitle: String {
        switch job.stage {
        case .pending: "开始"
        case .failed: "重试"
        default: "继续"
        }
    }
}

// MARK: - 任务详情

struct AuraJobDetailSheet: View {
    let job: NoteJob
    let onStart: () -> Void
    let onOptions: () -> Void
    let onDelete: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .top, spacing: 12) {
                    AuraThumb(url: job.info?.cover, width: 96, radius: 12, maxPixel: 360)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(job.title)
                            .font(.system(size: 17, weight: .semibold, design: .default))
                            .foregroundStyle(Aura.ink)
                            .lineLimit(3)
                        HStack(spacing: 6) {
                            AuraStatusBadge(tone: job.stage.tone, symbol: job.stage.symbol, size: 20)
                            Text(job.stage == .systemPaused ? job.stage.label : job.stage.shortLabel)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(Aura.toneText(job.stage.tone))
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 10) {
                    Text("处理进度").font(.system(size: 13, weight: .semibold)).foregroundStyle(Aura.ink2)
                    AuraStageRail(states: JobVisuals.stepStates(for: job))
                    if job.stage.active || job.stage == .paused || job.stage == .systemPaused {
                        HStack(spacing: 10) {
                            AuraProgressRing(fraction: job.fraction, tone: job.stage == .systemPaused ? .warn : .accent, size: 44, lineWidth: 3.5)
                            Text(job.message.isEmpty ? job.stage.shortLabel : job.message)
                                .font(.system(size: 13))
                                .foregroundStyle(Aura.ink2)
                        }
                    }
                }
                .padding(AuraSpace.card)
                .frame(maxWidth: .infinity, alignment: .leading)
                .auraSoft(radius: AuraRadius.control)

                if job.stage == .failed {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("失败原因", systemImage: "exclamationmark.triangle.fill")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Aura.dangerText)
                        Text(job.message.isEmpty ? "任务未能完成" : job.message)
                            .font(.system(size: 13))
                            .foregroundStyle(Aura.ink)
                            .textSelection(.enabled)
                    }
                    .padding(AuraSpace.card)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: AuraRadius.control, style: .continuous).fill(Aura.danger.opacity(0.08)))
                    .overlay {
                        RoundedRectangle(cornerRadius: AuraRadius.control, style: .continuous)
                            .strokeBorder(Aura.danger.opacity(0.24), lineWidth: 1)
                    }
                }

                VStack(alignment: .leading, spacing: 10) {
                    Text("当前选项").font(.system(size: 13, weight: .semibold)).foregroundStyle(Aura.ink2)
                    Text(AuraJobCard.optionsSummary(job.options))
                        .font(.system(size: 13))
                        .foregroundStyle(Aura.ink)
                    Text("模型：\(job.options.provider.model.isEmpty ? "未配置" : job.options.provider.model)")
                        .font(.system(size: 13))
                        .foregroundStyle(Aura.ink2)
                }
                .padding(AuraSpace.card)
                .frame(maxWidth: .infinity, alignment: .leading)
                .auraSoft(radius: AuraRadius.control)

                VStack(spacing: 10) {
                    if job.canStart {
                        Button(startTitle, action: { onStart(); dismiss() })
                            .buttonStyle(AuraPrimaryButtonStyle())
                    }
                    HStack(spacing: 10) {
                        Button("修改选项", systemImage: "slider.horizontal.3", action: { dismiss(); onOptions() })
                            .buttonStyle(AuraSoftButtonStyle(expands: true))
                        Button("删除", systemImage: "trash", role: .destructive, action: { dismiss(); onDelete() })
                            .labelStyle(.titleAndIcon)
                            .buttonStyle(AuraDangerButtonStyle(expands: true))
                    }
                }
            }
            .padding(20)
        }
        .auraPageBackground()
        .presentationDetents([.medium, .large])
        .presentationCornerRadius(AuraRadius.sheet)
        .presentationDragIndicator(.visible)
    }

    private var startTitle: String {
        switch job.stage {
        case .pending: "开始"
        case .failed: "重试"
        default: "继续"
        }
    }
}

extension AuraJobCard {
    static func styleName(_ options: NoteOptions) -> String {
        StyleCatalog.name(for: options.prompt.style)
    }

    static func formatsSummary(_ options: NoteOptions) -> String {
        let formats = options.effectivePrompt.formats
        return formats.isEmpty ? "无附加格式" : formats.map {
            switch $0 {
            case "toc": "目录"
            case "link": "原片跳转"
            case "screenshot": "截图"
            case "summary": "AI 总结"
            default: $0
            }
        }.joined(separator: " · ")
    }

    static func optionsSummary(_ options: NoteOptions) -> String {
        var parts = [styleName(options)]
        if options.effectivePrompt.formats.contains("screenshot") { parts.append("截图 开") }
        parts.append(TranscriberCatalog.name(options.transcriber))
        return parts.joined(separator: " · ")
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
