import SwiftUI

/// 笔记详情加载中的过渡页：延续详情页结构（分段条 → 16:9 头图 → 真实标题 / meta → 呼吸骨架），
/// 不再是一枚系统 ProgressView 孤零零转圈；读取完成后由 NotePage 原位替换。
struct NoteLoadingView: View {
    let job: NoteJob
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var breathing = false

    private let segments: [AuraSegmentItem] = [
        .init(id: "笔记", title: "笔记", symbol: "doc.richtext"),
        .init(id: "原文", title: "原文", symbol: "captions.bubble"),
        .init(id: "问答", title: "问答", symbol: "bubble.left.and.bubble.right"),
    ]

    var body: some View {
        VStack(spacing: 0) {
            // 与 NotePage 相同的分段条位置：静态占位，避免加载完成时整页跳动
            AuraSegmented(items: segments, selection: .constant("笔记"))
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .padding(.horizontal, AuraSpace.page)
                .padding(.top, 8)
                .padding(.bottom, 10)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    hero
                    VStack(alignment: .leading, spacing: 6) {
                        Text(job.title)
                            .font(.system(size: 20, weight: .bold))
                            .foregroundStyle(Aura.ink)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        if !meta.isEmpty {
                            Text(meta)
                                .font(.system(size: 13))
                                .foregroundStyle(Aura.ink2)
                                .lineLimit(1)
                        }
                    }
                    skeleton
                        .opacity(breathing ? 0.55 : 1)
                    status
                }
                .padding(.horizontal, AuraSpace.page)
                .padding(.top, 2)
                .padding(.bottom, 32)
            }
            .scrollDisabled(true)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .auraPageBackground()
        .navigationTitle("视频笔记")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .onAppear {
            guard !reduceMotion, !AuraStaticUI.enabled else { return }
            withAnimation(.easeInOut(duration: 0.95).repeatForever(autoreverses: true)) { breathing = true }
        }
    }

    private var meta: String {
        var parts: [String] = []
        if let info = job.info {
            if !info.owner.isEmpty { parts.append(info.owner) }
            if info.duration > 0 { parts.append(JobVisuals.duration(info.duration)) }
        }
        parts.append(StyleCatalog.name(for: job.options.prompt.style))
        return parts.joined(separator: " · ")
    }

    private var hero: some View {
        AuraThumb(url: job.info?.cover, width: nil, radius: AuraRadius.control, maxPixel: 720,
                  localFallback: job.directory.appending(path: "images/0.jpg"))
            .overlay {
                Circle()
                    .fill(Aura.scrim.opacity(0.55))
                    .frame(width: 52, height: 52)
                    .overlay {
                        Image(systemName: "play.fill")
                            .font(.system(size: 17, weight: .bold))
                            .foregroundStyle(.white)
                            .offset(x: 1.5)
                    }
            }
            .overlay(alignment: .bottomTrailing) {
                if let info = job.info, info.duration > 0 {
                    AuraDurationBadge(text: JobVisuals.duration(info.duration)).padding(10)
                }
            }
            .accessibilityHidden(true)
    }

    private var skeleton: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 10) {
                SkeletonBar(height: 22, fraction: 0.56, radius: 8)
                SkeletonBar(height: 12, fraction: 0.96)
                SkeletonBar(height: 12, fraction: 1.0)
                SkeletonBar(height: 12, fraction: 0.7)
            }
            // 引用卡位：与阅读页引用卡同圆角体量
            RoundedRectangle(cornerRadius: AuraRadius.inset, style: .continuous)
                .fill(Aura.accentTint)
                .frame(height: 78)
                .overlay(alignment: .leading) {
                    VStack(alignment: .leading, spacing: 9) {
                        SkeletonBar(height: 11, fraction: 0.78)
                        SkeletonBar(height: 11, fraction: 0.52)
                    }
                    .padding(.horizontal, 16)
                }
            VStack(alignment: .leading, spacing: 10) {
                SkeletonBar(height: 20, fraction: 0.34, radius: 8)
                SkeletonBar(height: 12, fraction: 0.92)
                SkeletonBar(height: 12, fraction: 0.62)
            }
        }
        .accessibilityHidden(true)
    }

    private var status: some View {
        HStack(spacing: 8) {
            ProgressView()
                .controlSize(.small)
                .tint(Aura.accentText)
            Text("正在打开笔记…")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Aura.ink3)
            Spacer(minLength: 0)
        }
        .padding(.top, 2)
        .accessibilityElement(children: .combine)
    }
}

/// 骨架条：按容器宽度比例伸缩的圆角占位。
private struct SkeletonBar: View {
    let height: CGFloat
    let fraction: CGFloat
    var radius: CGFloat = 6

    var body: some View {
        GeometryReader { geo in
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(Aura.sunken)
                .frame(width: max(height, geo.size.width * fraction))
        }
        .frame(height: height)
    }
}
