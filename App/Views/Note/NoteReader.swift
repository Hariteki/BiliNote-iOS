import SwiftMath
import SwiftUI
import UIKit

/// 圆角卡片（引用 / 代码 / 公式 / 提示条）的绘制参数：TextKit 的 NSTextTableBlock 只能画直角底色，
/// 由自定义 NSLayoutManager 在文字下方补画圆角底板与描边。
let auraCardAttribute = NSAttributedString.Key("AuraCardBackground")
let auraTableAttribute = NSAttributedString.Key("AuraTableBackground")

final class AuraCardStyle: NSObject {
    let background: UIColor
    let border: UIColor
    let radius: CGFloat
    let padH: CGFloat
    let padV: CGFloat

    init(background: UIColor, border: UIColor, radius: CGFloat, padH: CGFloat, padV: CGFloat) {
        self.background = background
        self.border = border
        self.radius = radius
        self.padH = padH
        self.padV = padV
    }
}

/// 真实表格（多行多列 NSTextTable）的圆角裁剪参数：TextKit 只能画直角表格，
/// 由 AuraCardLayoutManager 把表格绘制裁剪到圆角外框内并补画圆角描边。
final class AuraTableStyle: NSObject {
    let radius: CGFloat
    let border: UIColor
    let padH: CGFloat
    let padV: CGFloat
    var range: NSRange

    init(radius: CGFloat, border: UIColor, padH: CGFloat, padV: CGFloat, range: NSRange) {
        self.radius = radius
        self.border = border
        self.padH = padH
        self.padV = padV
        self.range = range
    }
}

private final class AuraCardLayoutManager: NSLayoutManager {
    override func drawBackground(forGlyphRange glyphsToShow: NSRange, at origin: CGPoint) {
        guard let storage = textStorage, let container = textContainers.first else { return }
        let tables = activeTables(in: storage, container: container, origin: origin, visible: glyphsToShow)
        if tables.isEmpty || UIGraphicsGetCurrentContext() == nil {
            super.drawBackground(forGlyphRange: glyphsToShow, at: origin)
        } else if let context = UIGraphicsGetCurrentContext() {
            // 第一遍：绘制表格以外的背景（行内代码底色等），用 even-odd 裁掉表格区域
            let outside = CGMutablePath()
            outside.addRect(context.boundingBoxOfClipPath)
            for table in tables {
                // 排除区外扩 8pt：TextKit 单元格描边/抗锯齿会稍微超出表格行片段包围盒，
                // 外扩不足会在圆角外漏出直角的细线残影；外扩后表格外只剩卡片本身，不会误伤其他背景。
                let expanded = table.rect.insetBy(dx: -8, dy: -8)
                outside.addPath(UIBezierPath(roundedRect: expanded, cornerRadius: table.style.radius).cgPath)
            }
            context.saveGState()
            context.addPath(outside)
            context.clip(using: .evenOdd)
            super.drawBackground(forGlyphRange: glyphsToShow, at: origin)
            context.restoreGState()

            // 第二遍：表格自身底色 / 斑马纹 / 单元格网格，裁剪到圆角外框内
            for table in tables {
                let path = UIBezierPath(roundedRect: table.rect, cornerRadius: table.style.radius)
                context.saveGState()
                context.addPath(path.cgPath)
                context.clip()
                super.drawBackground(forGlyphRange: table.glyphRange, at: origin)
                context.restoreGState()

                let stroke = UIBezierPath(roundedRect: table.rect.insetBy(dx: 0.5, dy: 0.5),
                                          cornerRadius: max(0, table.style.radius - 0.5))
                stroke.lineWidth = 1
                table.style.border.setStroke()
                stroke.stroke()
            }
        }

        // 圆角卡片底板（引用 / 代码 / 公式 / 无声提示）
        let characterRange = self.characterRange(forGlyphRange: glyphsToShow, actualGlyphRange: nil)
        guard characterRange.length > 0, characterRange.location < storage.length else { return }
        let source = storage.string as NSString
        var seen = Set<Int>()
        storage.enumerateAttribute(auraCardAttribute, in: characterRange) { value, range, _ in
            guard value is AuraCardStyle else { return }
            let paragraph = source.paragraphRange(for: NSRange(location: range.location, length: 0))
            guard let card = storage.attribute(auraCardAttribute, at: paragraph.location,
                                               effectiveRange: nil) as? AuraCardStyle,
                  seen.insert(paragraph.location).inserted else { return }
            let glyphRange = self.glyphRange(forCharacterRange: paragraph, actualCharacterRange: nil)
            // 逐行 usedRect 求并集：贴合文字实际占位，视觉上下留白对称
            var union = CGRect.null
            self.enumerateLineFragments(forGlyphRange: glyphRange) { _, usedRect, _, _, _ in
                union = union.union(usedRect)
            }
            let width = container.size.width
            guard width > 0, !union.isNull, union.height > 0 else { return }
            // 中文字形在 usedRect 中偏上（下方留出西文下伸部空间），底板整体上移半个差值让上下留白对称
            let textSize = cardTextFontSize(in: storage, paragraph: paragraph)
            let opticalShift = textSize * 0.176
            let rect = CGRect(x: origin.x, y: origin.y + union.minY - card.padV - opticalShift,
                              width: width, height: union.height + card.padV * 2)
            let fill = UIBezierPath(roundedRect: rect, cornerRadius: card.radius)
            card.background.setFill()
            fill.fill()
            if card.border.cgColor.alpha > 0 {
                let stroke = UIBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5),
                                          cornerRadius: max(0, card.radius - 0.5))
                stroke.lineWidth = 1
                card.border.setStroke()
                stroke.stroke()
            }
        }
    }

    /// 卡片段落里可见文本（排除附件占位、换行与行分隔符）的最大字号；纯公式/纯图片卡片返回 0。
    private func cardTextFontSize(in storage: NSTextStorage, paragraph: NSRange) -> CGFloat {
        let ns = storage.string as NSString
        var largest: CGFloat = 0
        let end = min(NSMaxRange(paragraph), ns.length)
        var index = paragraph.location
        while index < end {
            let code = ns.character(at: index)
            if code != 0x0A, code != 0x2028, code != 0xFFFC, code != 0x09, code != 0x20 {
                if let font = storage.attribute(.font, at: index, effectiveRange: nil) as? UIFont {
                    largest = max(largest, font.pointSize)
                }
            }
            index += 1
        }
        return largest
    }

    private struct ActiveTable {
        let style: AuraTableStyle
        let glyphRange: NSRange
        let rect: CGRect
    }

    private func activeTables(in storage: NSTextStorage, container: NSTextContainer,
                              origin: CGPoint, visible: NSRange) -> [ActiveTable] {
        var styles: [AuraTableStyle] = []
        var seen = Set<ObjectIdentifier>()
        storage.enumerateAttribute(auraTableAttribute, in: NSRange(location: 0, length: storage.length)) { value, _, _ in
            guard let style = value as? AuraTableStyle else { return }
            if seen.insert(ObjectIdentifier(style)).inserted { styles.append(style) }
        }
        var result: [ActiveTable] = []
        for style in styles {
            let range = style.range
            guard range.length > 0, range.location >= 0, NSMaxRange(range) <= storage.length else { continue }
            let glyphRange = self.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            guard NSIntersectionRange(glyphRange, visible).length > 0 else { continue }
            var union = CGRect.null
            self.enumerateLineFragments(forGlyphRange: glyphRange) { fragment, _, _, _, _ in
                union = union.union(fragment)
            }
            guard !union.isNull, union.height > 0, container.size.width > 0 else { continue }
            let rect = CGRect(x: origin.x, y: origin.y + union.minY - style.padV,
                              width: container.size.width, height: union.height + style.padV * 2)
            result.append(ActiveTable(style: style, glyphRange: glyphRange, rect: rect))
        }
        return result
    }
}

/// 目录跳转请求：`heading` 为 NoteDocument.outline 的下标，`serial` 递增用于去重。
struct NoteJumpRequest: Equatable {
    let heading: Int
    let serial: Int
}

/// 单文本流阅读文档：整篇笔记（头图、标题、正文、截图、公式、落款）是一份 NSAttributedString，
/// 放进同一个 UITextView 里呈现——长按拖动可以原生跨段落选择与复制。
struct NoteReaderContent {
    let id = UUID()
    let attributed: NSAttributedString
    /// 与 NoteDocument.outline 同序的章节标题字符范围
    let headingRanges: [NSRange]
    let accentColor: UIColor
}

struct NoteReaderInput {
    let markdown: String
    let info: VideoInfo
    let directory: URL
    let noAudio: Bool
    let provider: LLMProvider
    let created: Date?
    let styleID: String?
    let screenshots: [NoteScreenshot]
    let width: CGFloat
    let base: CGFloat
    let scheme: ColorScheme
    let cover: UIImage?
}

// MARK: - 页面

struct NoteReaderView: View {
    let markdown: String
    let info: VideoInfo
    let directory: URL
    let noAudio: Bool
    let provider: LLMProvider
    let created: Date?
    let styleID: String?
    let screenshots: [NoteScreenshot]
    let jumpRequest: NoteJumpRequest?
    @Binding var preview: NoteScreenshot?

    @Environment(\.colorScheme) private var scheme
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .body) private var base: CGFloat = 17
    @State private var content: NoteReaderContent?
    @State private var renderedWidth: Int = 0
    @State private var cover: UIImage?
    @State private var coverRevision = 0

    private struct BuildKey: Hashable {
        let markdown: String
        let width: Int
        let baseTenths: Int
        let dark: Bool
        let coverRevision: Int
        let directory: String
        let title: String
        let owner: String
        let duration: Int
        let webpageUrl: String
        let coverURL: String
        let noAudio: Bool
        let model: String
        let styleID: String?
        let created: Double?
        let screenshotCount: Int
    }

    var body: some View {
        GeometryReader { geo in
            let width = max(1, geo.size.width - AuraSpace.page * 2)
            let key = BuildKey(markdown: markdown, width: Int(width.rounded()),
                               baseTenths: Int((base * 10).rounded()),
                               dark: scheme == .dark, coverRevision: coverRevision,
                               directory: directory.path, title: info.title, owner: info.owner,
                               duration: info.duration, webpageUrl: info.webpageUrl, coverURL: info.cover,
                               noAudio: noAudio, model: provider.model, styleID: styleID,
                               created: created?.timeIntervalSince1970, screenshotCount: screenshots.count)
            Group {
                if let content, renderedWidth == key.width {
                    NoteReaderTextView(
                        content: content,
                        jumpRequest: jumpRequest,
                        animateJump: !(reduceMotion || AuraStaticUI.enabled),
                        onOpenURL: { openURL($0) },
                        onOpenVideo: {
                            if let url = URL(string: info.webpageUrl), url.scheme == "https" { openURL(url) }
                        },
                        onOpenShot: { id in
                            if let item = screenshots.first(where: { $0.id == id }) {
                                preview = item
                            } else {
                                preview = NoteScreenshot(id: id, label: "原片截图",
                                                         url: directory.appending(path: "images/\(id).jpg"))
                            }
                        }
                    )
                } else {
                    Color.clear
                }
            }
            .task(id: key) {
                let built = NoteReaderBuilder.make(NoteReaderInput(
                    markdown: markdown, info: info, directory: directory, noAudio: noAudio,
                    provider: provider, created: created, styleID: styleID, screenshots: screenshots,
                    width: CGFloat(key.width), base: CGFloat(key.baseTenths) / 10,
                    scheme: key.dark ? .dark : .light, cover: cover))
                content = built
                renderedWidth = key.width
            }
        }
        .task(id: "\(info.cover)|\(directory.path)") { await loadCover() }
    }

    private func loadCover() async {
        let local = directory.appending(path: "images/0.jpg")
        if cover == nil, let image = UIImage(contentsOfFile: local.path) {
            cover = image
            coverRevision += 1
        }
        if let remote = try? await NoteCache.shared.thumbnail(info.cover, maxPixel: 720) {
            cover = remote
            coverRevision += 1
        }
    }
}

// MARK: - 原生文本视图

struct NoteReaderTextView: UIViewRepresentable {
    let content: NoteReaderContent
    let jumpRequest: NoteJumpRequest?
    let animateJump: Bool
    let onOpenURL: (URL) -> Void
    let onOpenVideo: () -> Void
    let onOpenShot: (Int) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onOpenURL: onOpenURL, onOpenVideo: onOpenVideo, onOpenShot: onOpenShot)
    }

    func makeUIView(context: Context) -> UITextView {
        // TextKit 1 自定义栈：NSTextTable 负责表格/卡片内距，AuraCardLayoutManager 补画圆角卡片底板
        // （TextKit 2 不绘制 NSTextBlock 底色，默认 TextKit 1 的 NSTextTableBlock 只能画直角）
        let storage = NSTextStorage()
        let layout = AuraCardLayoutManager()
        storage.addLayoutManager(layout)
        let container = NSTextContainer(size: CGSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        container.heightTracksTextView = false
        layout.addTextContainer(container)
        let view = UITextView(frame: .zero, textContainer: container)
        view.isEditable = false
        view.isSelectable = true
        view.isScrollEnabled = true
        view.backgroundColor = .clear
        view.textContainerInset = UIEdgeInsets(top: 4, left: AuraSpace.page, bottom: 28, right: AuraSpace.page)
        view.textContainer.lineFragmentPadding = 0
        view.alwaysBounceVertical = true
        view.dataDetectorTypes = []
        view.keyboardDismissMode = .interactive
        view.adjustsFontForContentSizeCategory = false
        view.delegate = context.coordinator
        view.accessibilityIdentifier = "note-reader"
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        context.coordinator.onOpenURL = onOpenURL
        context.coordinator.onOpenVideo = onOpenVideo
        context.coordinator.onOpenShot = onOpenShot
        view.tintColor = content.accentColor
        view.linkTextAttributes = [.foregroundColor: content.accentColor]

        if context.coordinator.appliedID != content.id {
            let previousOffset = view.contentOffset
            let hadContent = context.coordinator.appliedID != nil
            context.coordinator.appliedID = content.id
            view.attributedText = content.attributed
            view.layoutIfNeeded()
            if hadContent, previousOffset.y > 0 {
                let maxY = max(0, view.contentSize.height - view.bounds.height + view.adjustedContentInset.bottom)
                view.setContentOffset(CGPoint(x: previousOffset.x, y: min(previousOffset.y, maxY)), animated: false)
            }
        }

        if let jumpRequest, jumpRequest.serial != context.coordinator.lastJumpSerial {
            context.coordinator.lastJumpSerial = jumpRequest.serial
            context.coordinator.scroll(to: jumpRequest.heading, in: view, content: content, animated: animateJump)
        }
    }

    @MainActor
    final class Coordinator: NSObject, UITextViewDelegate {
        var onOpenURL: (URL) -> Void
        var onOpenVideo: () -> Void
        var onOpenShot: (Int) -> Void
        var appliedID: UUID?
        var lastJumpSerial = 0

        init(onOpenURL: @escaping (URL) -> Void,
             onOpenVideo: @escaping () -> Void,
             onOpenShot: @escaping (Int) -> Void) {
            self.onOpenURL = onOpenURL
            self.onOpenVideo = onOpenVideo
            self.onOpenShot = onOpenShot
        }

        private func route(_ url: URL) {
            if url.scheme == "bilinote" {
                switch url.host {
                case "video": onOpenVideo()
                case "shot": if let id = Int(url.lastPathComponent) { onOpenShot(id) }
                default: break
                }
                return
            }
            if ["http", "https"].contains(url.scheme?.lowercased() ?? "") { onOpenURL(url) }
        }

        func textView(_ textView: UITextView, shouldInteractWith URL: URL, in characterRange: NSRange,
                      interaction: UITextItemInteraction) -> Bool {
            route(URL)
            return false
        }

        func textView(_ textView: UITextView, primaryActionFor textItem: UITextItem,
                      defaultAction: UIAction) -> UIAction? {
            guard case .link(let url) = textItem.content else { return defaultAction }
            return UIAction { [weak self] _ in self?.route(url) }
        }

        func scroll(to heading: Int, in textView: UITextView, content: NoteReaderContent, animated: Bool) {
            guard heading >= 0, heading < content.headingRanges.count else { return }
            let range = content.headingRanges[heading]
            guard range.location != NSNotFound, range.location < textView.textStorage.length else { return }
            textView.layoutIfNeeded()
            let layout = textView.layoutManager
            layout.ensureLayout(for: textView.textContainer)
            let glyphRange = layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            let rect = layout.boundingRect(forGlyphRange: glyphRange, in: textView.textContainer)
            let maxY = max(0, textView.contentSize.height - textView.bounds.height + textView.adjustedContentInset.bottom)
            let target = min(max(0, rect.minY + textView.textContainerInset.top - 8), maxY)
            if animated {
                UIView.animate(withDuration: 0.28, delay: 0, options: [.curveEaseInOut, .allowUserInteraction]) {
                    textView.setContentOffset(CGPoint(x: 0, y: target), animated: false)
                }
            } else {
                textView.setContentOffset(CGPoint(x: 0, y: target), animated: false)
            }
        }
    }
}

// MARK: - Markdown → NSAttributedString

enum NoteReaderBuilder {
    @MainActor
    static func make(_ input: NoteReaderInput) -> NoteReaderContent {
        let palette = Palette(scheme: input.scheme)
        let width = max(1, input.width)
        let base = input.base
        let output = NSMutableAttributedString()
        var headingRanges: [NSRange] = []
        let prepared = preprocess(input.markdown)

        appendHero(to: output, input: input, width: width, palette: palette)
        appendPlain(to: output, text: input.info.title, font: .systemFont(ofSize: 22, weight: .semibold),
                    color: palette.ink, lineSpacing: 1.5, before: 16)

        var metaParts: [String] = []
        if !input.info.owner.isEmpty { metaParts.append(input.info.owner) }
        metaParts.append(JobVisuals.duration(input.info.duration))
        if let styleID = input.styleID { metaParts.append(StyleCatalog.name(for: styleID)) }
        appendPlain(to: output, text: metaParts.joined(separator: " · "), font: .systemFont(ofSize: 13),
                    color: palette.ink2, lineSpacing: 2, before: 6)

        if input.noAudio {
            appendNoAudioBanner(to: output, before: 16, palette: palette)
        }

        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .full)
        if let parsed = try? AttributedString(markdown: prepared.source, options: options) {
            appendBody(to: output, parsed: parsed, prepared: prepared, input: input,
                       width: width, palette: palette, headingRanges: &headingRanges)
        } else {
            appendPlain(to: output, text: input.markdown, font: .systemFont(ofSize: base),
                        color: palette.ink, lineSpacing: base * 0.42, before: 16)
        }

        if prepared.source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            appendPlain(to: output, text: "暂无笔记内容", font: .systemFont(ofSize: 15), color: palette.ink3,
                        lineSpacing: 2, before: 16, alignment: .center)
        }

        var captionParts: [String] = []
        if let styleID = input.styleID { captionParts.append("\(StyleCatalog.name(for: styleID))风格") }
        captionParts.append(input.provider.model.isEmpty ? "未配置模型" : input.provider.model)
        if let created = input.created { captionParts.append(created.formatted(date: .abbreviated, time: .shortened)) }
        appendPlain(to: output, text: captionParts.joined(separator: " · "), font: .systemFont(ofSize: 12),
                    color: palette.ink3, lineSpacing: 2, before: 20, headIndent: 4)

        if output.string.hasSuffix("\n") {
            output.deleteCharacters(in: NSRange(location: output.length - 1, length: 1))
        }
        return NoteReaderContent(attributed: output, headingRanges: headingRanges,
                                 accentColor: palette.accent)
    }

    // MARK: 头部

    @MainActor
    private static func appendHero(to output: NSMutableAttributedString, input: NoteReaderInput,
                                   width: CGFloat, palette: Palette) {
        let size = CGSize(width: width, height: width * 9 / 16)
        let image = heroImage(info: input.info, cover: input.cover, size: size, palette: palette)
        let attachment = NSTextAttachment()
        attachment.image = image
        attachment.bounds = CGRect(origin: .zero, size: size)
        let style = paragraphStyle(lineSpacing: 0, before: 0)
        let run = NSMutableAttributedString(attachment: attachment)
        run.addAttributes([.paragraphStyle: style], range: NSRange(location: 0, length: run.length))
        if let source = URL(string: input.info.webpageUrl), source.scheme == "https",
           let internalURL = URL(string: "bilinote://video") {
            run.addAttribute(.link, value: internalURL, range: NSRange(location: 0, length: run.length))
        }
        output.append(run)
        output.append(NSAttributedString(string: "\n", attributes: [
            .font: UIFont.systemFont(ofSize: 17), .paragraphStyle: style,
        ]))
    }

    @MainActor
    private static func heroImage(info: VideoInfo, cover: UIImage?, size: CGSize, palette: Palette) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 3
        format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            let rect = CGRect(origin: .zero, size: size)
            let radius: CGFloat = 16
            let path = UIBezierPath(roundedRect: rect, cornerRadius: radius)
            path.addClip()
            if let cover {
                drawAspectFill(cover, in: rect)
            } else {
                palette.accentTint.setFill()
                UIBezierPath(rect: rect).fill()
                if let symbol = symbolImage("play.rectangle", pointSize: 36, weight: .medium,
                                            color: palette.accent.withAlphaComponent(0.55)) {
                    let s = symbol.size
                    symbol.draw(in: CGRect(x: rect.midX - s.width / 2, y: rect.midY - s.height / 2,
                                           width: s.width, height: s.height))
                }
            }
            let circle = CGRect(x: rect.midX - 23, y: rect.midY - 23, width: 46, height: 46)
            palette.scrim.withAlphaComponent(0.55).setFill()
            UIBezierPath(ovalIn: circle).fill()
            if let play = symbolImage("play.fill", pointSize: 16, weight: .bold, color: .white) {
                let s = play.size
                play.draw(in: CGRect(x: circle.midX - s.width / 2 + 1, y: circle.midY - s.height / 2,
                                     width: s.width, height: s.height))
            }
            if info.duration > 0 {
                let text = JobVisuals.duration(info.duration)
                let attrs: [NSAttributedString.Key: Any] = [.font: durationFont(), .foregroundColor: UIColor.white]
                let textSize = (text as NSString).size(withAttributes: attrs)
                let badgeWidth = max(22, ceil(textSize.width) + 12)
                let badge = CGRect(x: size.width - 8 - badgeWidth, y: size.height - 8 - 22, width: badgeWidth, height: 22)
                palette.scrim.withAlphaComponent(0.92).setFill()
                UIBezierPath(roundedRect: badge, cornerRadius: 8).fill()
                (text as NSString).draw(at: CGPoint(x: badge.midX - textSize.width / 2,
                                                    y: badge.midY - textSize.height / 2), withAttributes: attrs)
            }
            let border = UIBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), cornerRadius: radius)
            border.lineWidth = 1
            palette.line.setStroke()
            border.stroke()
        }
    }

    private static func durationFont() -> UIFont {
        let base = UIFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        if let descriptor = base.fontDescriptor.withDesign(.rounded) {
            return UIFont(descriptor: descriptor, size: 12)
        }
        return base
    }

    private static func drawAspectFill(_ image: UIImage, in rect: CGRect) {
        let scale = max(rect.width / max(1, image.size.width), rect.height / max(1, image.size.height))
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        image.draw(in: CGRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2,
                              width: size.width, height: size.height))
    }

    private static func symbolImage(_ name: String, pointSize: CGFloat, weight: UIImage.SymbolWeight,
                                    color: UIColor) -> UIImage? {
        let config = UIImage.SymbolConfiguration(pointSize: pointSize, weight: weight)
        guard let symbol = UIImage(systemName: name, withConfiguration: config) else { return nil }
        return symbol.withTintColor(color, renderingMode: .alwaysOriginal)
    }

    private static func appendNoAudioBanner(to output: NSMutableAttributedString, before: CGFloat,
                                            palette: Palette) {
        let cardStart = output.length
        let style = cardStyle(padH: 12, padV: 12, lineSpacing: 2, before: before)
        let text = NSMutableAttributedString()
        if let icon = symbolImage("speaker.slash", pointSize: 12, weight: .medium, color: palette.ink2) {
            let attachment = NSTextAttachment()
            attachment.image = icon
            attachment.bounds = CGRect(x: 0, y: -2, width: icon.size.width, height: icon.size.height)
            let glyph = NSMutableAttributedString(attachment: attachment)
            glyph.addAttributes([.paragraphStyle: style], range: NSRange(location: 0, length: glyph.length))
            text.append(glyph)
            text.append(NSAttributedString(string: "  ", attributes: [
                .font: UIFont.systemFont(ofSize: 13), .paragraphStyle: style,
            ]))
        }
        text.append(NSAttributedString(string: "该视频没有声音，已根据画面生成笔记", attributes: [
            .font: UIFont.systemFont(ofSize: 13), .foregroundColor: palette.ink2, .paragraphStyle: style,
        ]))
        text.append(NSAttributedString(string: "\n", attributes: [
            .font: UIFont.systemFont(ofSize: 13), .paragraphStyle: style,
        ]))
        output.append(text)
        markCard(output, from: cardStart, background: palette.surface, border: palette.line,
                 radius: AuraRadius.small, padH: 12, padV: 12)
    }

    private static func appendPlain(to output: NSMutableAttributedString, text: String, font: UIFont,
                                    color: UIColor, lineSpacing: CGFloat, before: CGFloat,
                                    headIndent: CGFloat = 0, alignment: NSTextAlignment = .natural) {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = lineSpacing
        style.paragraphSpacing = 0
        style.paragraphSpacingBefore = before
        style.alignment = alignment
        if headIndent != 0 {
            style.firstLineHeadIndent = headIndent
            style.headIndent = headIndent
        }
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font, .foregroundColor: color, .paragraphStyle: style,
        ]
        output.append(NSAttributedString(string: text + "\n", attributes: attrs))
    }

    // MARK: 正文块

    @MainActor
    private static func appendBody(to output: NSMutableAttributedString, parsed: AttributedString,
                                   prepared: Prepared, input: NoteReaderInput, width: CGFloat,
                                   palette: Palette, headingRanges: inout [NSRange]) {
        var blocks = [Block]()
        for run in parsed.runs {
            let text = String(parsed[run.range].characters)
            guard !text.isEmpty else { continue }
            let components = run.presentationIntent?.components ?? []
            let meta = metadata(components)
            let inline = run.inlinePresentationIntent ?? []
            var pieceText = text
            var placeholder = false
            if run.imageURL != nil {
                pieceText = "图片不可用"
                placeholder = true
            }
            let piece = Piece(text: pieceText,
                              bold: inline.contains(.stronglyEmphasized),
                              italic: inline.contains(.emphasized),
                              code: inline.contains(.code),
                              strike: inline.contains(.strikethrough),
                              link: run.link,
                              placeholder: placeholder)
            if !blocks.isEmpty, blocks[blocks.count - 1].key == meta.key {
                blocks[blocks.count - 1].pieces.append(piece)
            } else {
                blocks.append(Block(key: meta.key, kind: meta.kind, pieces: [piece]))
            }
        }
        guard !blocks.isEmpty else { return }

        let base = input.base
        let scheme = input.scheme
        var previous: Kind?
        var table: NSTextTable?
        var currentTableID: Int?
        var tableColumns = 0
        var tableMark: AuraTableStyle?
        let tablePadH: CGFloat
        let tablePadV: CGFloat
        if #available(iOS 27.0, *) {
            tablePadH = 12
            tablePadV = 8
        } else {
            tablePadH = 10
            tablePadV = 10
        }
        func finalizeTable() {
            guard let mark = tableMark else { return }
            let end = output.length
            let range = NSRange(location: mark.range.location, length: end - mark.range.location)
            tableMark = nil
            guard range.length > 0 else { return }
            mark.range = range
            output.addAttribute(auraTableAttribute, value: mark, range: range)
        }

        for block in blocks {
            if case .table(let columns, let alignments, let isHeader, let row, let column, let tableID) = block.kind {
                let isNewTable = table == nil || currentTableID != tableID || tableColumns != columns
                var before: CGFloat = 0
                if isNewTable {
                    finalizeTable()
                    let prevBacked = previous?.isTableBacked ?? input.noAudio
                    var desired = previous.map { Self.gap(from: $0, to: block.kind) } ?? 16
                    if case .table = previous, prevBacked { desired = 16 }
                    if prevBacked {
                        insertSpacer(to: output, height: desired)
                        before = 0
                    } else {
                        before = desired
                    }
                    let created = NSTextTable()
                    created.numberOfColumns = columns
                    created.collapsesBorders = true
                    created.layoutAlgorithm = .automatic
                    created.setContentWidth(100, type: .percentage)
                    table = created
                    currentTableID = tableID
                    tableColumns = columns
                    tableMark = AuraTableStyle(radius: AuraRadius.small, border: palette.lineStrong,
                                               padH: tablePadH, padV: tablePadV,
                                               range: NSRange(location: output.length, length: 0))
                }
                guard let table else { continue }
                appendTableCell(to: output, pieces: block.pieces, table: table, alignments: alignments,
                                isHeader: isHeader, row: row, column: column, before: before,
                                base: base, palette: palette, prepared: prepared, scheme: scheme)
                previous = block.kind
                continue
            }
            finalizeTable()
            table = nil
            currentTableID = nil

            let prevBacked = previous?.isTableBacked ?? input.noAudio
            let desired = previous.map { Self.gap(from: $0, to: block.kind) } ?? 16
            let stacked = prevBacked && block.kind.isTableBacked
            if stacked { insertSpacer(to: output, height: desired) }
            let gap = stacked ? 0 : desired
            switch block.kind {
            case .heading(let level):
                let sizes: [CGFloat] = [1.70, 1.34, 1.14, 1.02, 0.92, 0.86]
                let weights: [UIFont.Weight] = [.bold, .bold, .semibold, .semibold, .semibold, .semibold]
                let colors: [UIColor] = [palette.ink, palette.ink, palette.ink, palette.ink2, palette.ink2, palette.ink3]
                let index = min(max(level, 1), 6) - 1
                let font = UIFont.systemFont(ofSize: base * sizes[index], weight: weights[index])
                let style = paragraphStyle(lineSpacing: font.pointSize * 0.08, before: gap)
                let start = output.length
                appendParagraph(to: output, pieces: block.pieces, font: font, color: colors[index],
                                style: style, baseIsBold: weights[index] == .bold, palette: palette,
                                prepared: prepared, scheme: scheme)
                let length = max(0, output.length - start - 1)
                headingRanges.append(NSRange(location: start, length: length))
            case .paragraph:
                let font = UIFont.systemFont(ofSize: base)
                let style = paragraphStyle(lineSpacing: base * 0.42, before: gap)
                appendParagraph(to: output, pieces: block.pieces, font: font, color: palette.ink,
                                style: style, palette: palette, prepared: prepared, scheme: scheme)
            case .quote:
                let start = output.length
                let style = cardStyle(padH: 14, padV: 12, lineSpacing: base * 0.42, before: gap)
                let font = UIFont.systemFont(ofSize: base, weight: .medium)
                appendParagraph(to: output, pieces: block.pieces, font: font, color: palette.ink2,
                                style: style, palette: palette, prepared: prepared, scheme: scheme)
                markCard(output, from: start, background: palette.accentTint, border: palette.accentBorder,
                         radius: AuraRadius.inset, padH: 14, padV: 12)
            case .list(_, let ordered, let depth):
                appendListItem(to: output, block: block, ordered: ordered, depth: depth, gap: gap,
                               base: base, palette: palette, prepared: prepared, scheme: scheme)
            case .code(let language):
                let cardStart = output.length
                var text = block.pieces.map(\.text).joined()
                while text.hasSuffix("\n") { text.removeLast() }
                let style = cardStyle(padH: 14, padV: 14, lineSpacing: base * 0.82 * 0.28, before: gap)
                let font = UIFont.monospacedSystemFont(ofSize: base * 0.82, weight: .regular)
                if let language, !language.isEmpty {
                    let marker = NSAttributedString(string: "●  ", attributes: [
                        .font: UIFont.systemFont(ofSize: 7, weight: .semibold),
                        .foregroundColor: palette.accent.withAlphaComponent(0.75),
                        .baselineOffset: 1.5, .kern: 0.5, .paragraphStyle: style,
                    ])
                    let label = NSAttributedString(string: language.uppercased() + "\u{2028}", attributes: [
                        .font: UIFont.systemFont(ofSize: 10.5, weight: .bold),
                        .foregroundColor: palette.ink3, .kern: 1.0, .paragraphStyle: style,
                    ])
                    output.append(marker)
                    output.append(label)
                }
                let lines = text.replacingOccurrences(of: "\r\n", with: "\n")
                    .replacingOccurrences(of: "\n", with: "\u{2028}")
                output.append(NSAttributedString(string: lines, attributes: [
                    .font: font, .foregroundColor: palette.ink, .paragraphStyle: style,
                ]))
                output.append(NSAttributedString(string: "\n", attributes: [.font: font, .paragraphStyle: style]))
                markCard(output, from: cardStart, background: palette.sunken, border: palette.line,
                         radius: AuraRadius.inset, padH: 14, padV: 14)
            case .formula:
                let cardStart = output.length
                let raw = block.pieces.map(\.text).joined().trimmingCharacters(in: .whitespacesAndNewlines)
                let index = Int(raw) ?? -1
                let style = cardStyle(padH: 12, padV: 10, lineSpacing: 0, before: gap, alignment: .center)
                let latex = index >= 0 && index < prepared.blockFormulas.count ? prepared.blockFormulas[index] : ""
                if !latex.isEmpty,
                   let rendered = FormulaImageRenderer.render(latex, fontSize: base * 19 / 17, scheme: scheme,
                                                             mode: .display, color: palette.ink) {
                    let size = rendered.image.size
                    let available = max(48, width - 28)
                    let scale = min(1, available / max(1, size.width))
                    let attachment = NSTextAttachment()
                    attachment.image = rendered.image
                    attachment.bounds = CGRect(x: 0, y: 0, width: size.width * scale, height: size.height * scale)
                    let run = NSMutableAttributedString(attachment: attachment)
                    run.addAttributes([.paragraphStyle: style], range: NSRange(location: 0, length: run.length))
                    output.append(run)
                    output.append(NSAttributedString(string: "\n", attributes: [
                        .font: UIFont.systemFont(ofSize: base), .paragraphStyle: style,
                    ]))
                } else {
                    let font = UIFont.monospacedSystemFont(ofSize: base * 0.82, weight: .regular)
                    output.append(NSAttributedString(string: (latex.isEmpty ? "公式不可用" : latex) + "\n", attributes: [
                        .font: font, .foregroundColor: latex.isEmpty ? palette.ink3 : palette.accent,
                        .paragraphStyle: style,
                    ]))
                }
                markCard(output, from: cardStart, background: palette.sunken, border: palette.line,
                         radius: AuraRadius.inset, padH: 12, padV: 10)
            case .media:
                appendScreenshot(to: output, block: block, input: input, width: width,
                                 gap: gap, palette: palette)
            case .rule:
                let font = UIFont.systemFont(ofSize: base, weight: .semibold)
                let style = paragraphStyle(lineSpacing: 0, before: gap, alignment: .center)
                output.append(NSAttributedString(string: "·  ·  ·\n", attributes: [
                    .font: font, .foregroundColor: palette.ink3.withAlphaComponent(0.55),
                    .kern: 2, .paragraphStyle: style,
                ]))
            case .table:
                break
            }
            previous = block.kind
        }
        finalizeTable()
    }

    @MainActor
    private static func appendScreenshot(to output: NSMutableAttributedString, block: Block,
                                         input: NoteReaderInput, width: CGFloat, gap: CGFloat,
                                         palette: Palette) {
        let raw = block.pieces.map(\.text).joined().trimmingCharacters(in: .whitespacesAndNewlines)
        let id = Int(raw) ?? -1
        let item = input.screenshots.first(where: { $0.id == id })
        let url = item?.url ?? input.directory.appending(path: "images/\(id).jpg")
        let style = paragraphStyle(lineSpacing: 0, before: gap)
        let imageHeight = max(1, width * 9 / 16)
        let size = CGSize(width: width, height: imageHeight)
        if id >= 0, let original = UIImage(contentsOfFile: url.path) {
            let ratio = original.size.width > 0 ? original.size.height / original.size.width : 9 / 16
            let target = CGSize(width: width, height: width * ratio)
            let composited = roundedImage(original, size: target, radius: AuraRadius.small, border: palette.line)
            let attachment = NSTextAttachment()
            attachment.image = composited
            attachment.bounds = CGRect(origin: .zero, size: target)
            let run = NSMutableAttributedString(attachment: attachment)
            let all = NSRange(location: 0, length: run.length)
            run.addAttributes([.paragraphStyle: style], range: all)
            if let link = URL(string: "bilinote://shot/\(id)") {
                run.addAttribute(.link, value: link, range: all)
            }
            output.append(run)
            output.append(NSAttributedString(string: "\n", attributes: [
                .font: UIFont.systemFont(ofSize: 17), .paragraphStyle: style,
            ]))
        } else if id >= 0 {
            let placeholder = screenshotPlaceholder(size: size, palette: palette)
            let attachment = NSTextAttachment()
            attachment.image = placeholder
            attachment.bounds = CGRect(origin: .zero, size: size)
            let run = NSMutableAttributedString(attachment: attachment)
            run.addAttributes([.paragraphStyle: style], range: NSRange(location: 0, length: run.length))
            output.append(run)
            output.append(NSAttributedString(string: "\n", attributes: [
                .font: UIFont.systemFont(ofSize: 17), .paragraphStyle: style,
            ]))
        } else {
            appendPlain(to: output, text: "截图不可用", font: .systemFont(ofSize: 13), color: palette.ink3,
                        lineSpacing: 2, before: gap, alignment: .center)
        }
    }

    private static func roundedImage(_ source: UIImage, size: CGSize, radius: CGFloat, border: UIColor) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 3
        format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            let rect = CGRect(origin: .zero, size: size)
            let path = UIBezierPath(roundedRect: rect, cornerRadius: radius)
            path.addClip()
            drawAspectFill(source, in: rect)
            let borderPath = UIBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), cornerRadius: radius)
            borderPath.lineWidth = 1
            border.setStroke()
            borderPath.stroke()
        }
    }

    private static func screenshotPlaceholder(size: CGSize, palette: Palette) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 3
        format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            let rect = CGRect(origin: .zero, size: size)
            let path = UIBezierPath(roundedRect: rect, cornerRadius: AuraRadius.small)
            palette.sunken.setFill()
            path.fill()
            if let icon = symbolImage("photo", pointSize: 24, weight: .medium, color: palette.ink3.withAlphaComponent(0.6)) {
                let s = icon.size
                icon.draw(in: CGRect(x: rect.midX - s.width / 2, y: rect.midY - s.height - 2, width: s.width, height: s.height))
            }
            let attrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 13), .foregroundColor: palette.ink3,
            ]
            let text = "截图不可用" as NSString
            let textSize = text.size(withAttributes: attrs)
            text.draw(at: CGPoint(x: rect.midX - textSize.width / 2, y: rect.midY + 2), withAttributes: attrs)
            let borderPath = UIBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), cornerRadius: AuraRadius.small)
            borderPath.lineWidth = 1
            palette.line.setStroke()
            borderPath.stroke()
        }
    }

    // MARK: - 块解析

    private struct Palette {
        let ink: UIColor
        let ink2: UIColor
        let ink3: UIColor
        let accent: UIColor
        let accentTint: UIColor
        let accentBorder: UIColor
        let surface: UIColor
        let sunken: UIColor
        let line: UIColor
        let lineStrong: UIColor
        let scrim: UIColor

        @MainActor
        init(scheme: ColorScheme) {
            let traits = UITraitCollection(userInterfaceStyle: scheme == .dark ? .dark : .light)
            func resolve(_ color: Color) -> UIColor { UIColor(color).resolvedColor(with: traits) }
            ink = resolve(Aura.ink)
            ink2 = resolve(Aura.ink2)
            ink3 = resolve(Aura.ink3)
            accent = resolve(Aura.accentText)
            accentTint = accent.withAlphaComponent(0.13)
            accentBorder = accent.withAlphaComponent(0.14)
            surface = resolve(Aura.surface)
            sunken = resolve(Aura.sunken)
            let base = scheme == .dark ? UIColor.white : UIColor(hex: "#101522")
            line = base.withAlphaComponent(0.07)
            lineStrong = base.withAlphaComponent(0.14)
            scrim = resolve(Aura.scrim)
        }
    }

    private enum Kind: Equatable {
        case heading(Int)
        case paragraph
        case quote
        case list(ordinal: Int, ordered: Bool, depth: Int)
        case code(language: String?)
        case formula
        case media
        case table(columns: Int, alignments: [NSTextAlignment], isHeader: Bool, row: Int, column: Int, tableID: Int)
        case rule

        /// 用 NSTextTableBlock 绘制底板的块（卡片/表格）：相邻两个此类块之间 TextKit 会忽略段落间距，需要显式空行。
        var isTableBacked: Bool {
            switch self {
            case .quote, .code, .formula, .table: return true
            default: return false
            }
        }
    }

    private struct Metadata {
        let key: Int
        let kind: Kind
    }

    private struct Piece {
        let text: String
        let bold: Bool
        let italic: Bool
        let code: Bool
        let strike: Bool
        let link: URL?
        let placeholder: Bool
    }

    private struct Block {
        let key: Int
        let kind: Kind
        var pieces: [Piece]
    }

    private static func metadata(_ components: [PresentationIntent.IntentType]) -> Metadata {
        guard let first = components.first else { return Metadata(key: -1, kind: .paragraph) }
        if case .tableCell(let column) = first.kind {
            var columns = 1
            var alignments: [NSTextAlignment] = []
            var tableID = first.identity
            var isHeader = false
            var row = 0
            for component in components {
                switch component.kind {
                case .table(let info):
                    columns = max(1, info.count)
                    alignments = info.map { column in
                        switch column.alignment {
                        case .center: return .center
                        case .right: return .right
                        default: return .left
                        }
                    }
                    tableID = component.identity
                case .tableHeaderRow:
                    isHeader = true
                    row = 0
                case .tableRow(let index):
                    row = index
                default:
                    break
                }
            }
            return Metadata(key: first.identity,
                            kind: .table(columns: columns, alignments: alignments, isHeader: isHeader,
                                         row: row, column: column, tableID: tableID))
        }
        if case .codeBlock(let language) = first.kind {
            switch language {
            case "auramath": return Metadata(key: first.identity, kind: .formula)
            case "aurashot": return Metadata(key: first.identity, kind: .media)
            default: return Metadata(key: first.identity, kind: .code(language: language))
            }
        }
        if case .thematicBreak = first.kind {
            return Metadata(key: first.identity, kind: .rule)
        }
        if components.contains(where: { if case .blockQuote = $0.kind { return true } else { return false } }) {
            return Metadata(key: first.identity, kind: .quote)
        }
        let listItems = components.filter { if case .listItem = $0.kind { return true } else { return false } }
        if let firstItem = listItems.first, case .listItem(let ordinal) = firstItem.kind {
            let ordered = components.contains { if case .orderedList = $0.kind { return true } else { return false } }
            return Metadata(key: first.identity,
                            kind: .list(ordinal: ordinal, ordered: ordered, depth: max(0, listItems.count - 1)))
        }
        if case .header(let level) = first.kind {
            return Metadata(key: first.identity, kind: .heading(level))
        }
        return Metadata(key: first.identity, kind: .paragraph)
    }

    // MARK: - 间距 / 段落样式

    private static func headingTop(_ level: Int) -> CGFloat {
        switch level { case 1: 28; case 2: 26; case 3: 20; case 4: 18; default: 16 }
    }

    private static func headingBottom(_ level: Int) -> CGFloat {
        switch level { case 1: 16; case 2: 10; case 3: 8; case 4: 6; default: 6 }
    }

    private static func gap(from previous: Kind?, to current: Kind) -> CGFloat {
        guard let previous else { return 16 }
        switch current {
        case .heading(let level): return headingTop(level)
        case .list:
            if case .list = previous { return 3 }
            if case .heading(let level) = previous { return headingBottom(level) }
            return 12
        case .table:
            if case .table = previous { return 0 }
            return 16
        case .rule:
            return 22
        case .media, .formula:
            return 12
        default:
            break
        }
        switch previous {
        case .heading(let level): return headingBottom(level)
        case .quote: return 16
        case .code: return 16
        case .table: return 16
        case .list: return 12
        case .media, .formula: return 12
        default: return 14
        }
    }

    /// 卡片段落：用 1×1 透明表格预留内距与整宽换行，圆角底板由 AuraCardLayoutManager 绘制。
    private static func cardStyle(padH: CGFloat, padV: CGFloat, lineSpacing: CGFloat, before: CGFloat,
                                  alignment: NSTextAlignment = .natural) -> NSParagraphStyle {
        let table = NSTextTable()
        table.numberOfColumns = 1
        table.collapsesBorders = true
        table.setContentWidth(100, type: .percentage)
        let cell = NSTextTableBlock(table: table, startingRow: 0, rowSpan: 1, startingColumn: 0, columnSpan: 1)
        cell.backgroundColor = .clear
        cell.setWidth(0, type: .absolute, for: .border)
        if #available(iOS 27.0, *) {
            cell.setWidth(padH, type: .absolute, for: .padding, rectEdge: .minXEdge)
            cell.setWidth(padH, type: .absolute, for: .padding, rectEdge: .maxXEdge)
            cell.setWidth(padV, type: .absolute, for: .padding, rectEdge: .minYEdge)
            cell.setWidth(padV, type: .absolute, for: .padding, rectEdge: .maxYEdge)
        } else {
            cell.setWidth(max(padH, padV), type: .absolute, for: .padding)
        }
        return paragraphStyle(lineSpacing: lineSpacing, before: before, blocks: [cell], alignment: alignment)
    }

    private static func markCard(_ output: NSMutableAttributedString, from start: Int, to end: Int? = nil,
                                 background: UIColor, border: UIColor, radius: CGFloat,
                                 padH: CGFloat, padV: CGFloat) {
        let length = (end ?? output.length) - start
        guard length > 0 else { return }
        output.addAttribute(auraCardAttribute,
                            value: AuraCardStyle(background: background, border: border, radius: radius,
                                                 padH: padH, padV: padV),
                            range: NSRange(location: start, length: length))
    }

    /// 相邻表格底板之间 TextKit 不叠加段落间距：插入一个定高空行占位。
    private static func insertSpacer(to output: NSMutableAttributedString, height: CGFloat) {
        guard height > 0 else { return }
        let style = NSMutableParagraphStyle()
        style.minimumLineHeight = height
        style.maximumLineHeight = height
        style.lineSpacing = 0
        style.paragraphSpacing = 0
        style.paragraphSpacingBefore = 0
        output.append(NSAttributedString(string: "\n", attributes: [
            .font: UIFont.systemFont(ofSize: 1), .paragraphStyle: style,
        ]))
    }

    private static func paragraphStyle(lineSpacing: CGFloat, before: CGFloat, blocks: [NSTextBlock] = [],
                                       alignment: NSTextAlignment = .natural) -> NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = lineSpacing
        style.paragraphSpacing = 0
        style.paragraphSpacingBefore = before
        style.alignment = alignment
        if !blocks.isEmpty { style.textBlocks = blocks }
        return style
    }

    // MARK: - 段落渲染

    @MainActor
    private static func appendParagraph(to output: NSMutableAttributedString, pieces: [Piece], font: UIFont,
                                        color: UIColor, style: NSParagraphStyle, baseIsBold: Bool = false,
                                        palette: Palette, prepared: Prepared, scheme: ColorScheme) {
        for piece in pieces {
            appendPiece(to: output, piece: piece, baseFont: font, color: color, style: style,
                        baseIsBold: baseIsBold, palette: palette, prepared: prepared, scheme: scheme)
        }
        // 段落结束换行必须带同一字体：否则 TextKit 以默认 12pt 计算该行行高，大字标题会与上一行重叠
        output.append(NSAttributedString(string: "\n", attributes: [.font: font, .paragraphStyle: style]))
    }

    @MainActor
    private static func appendPiece(to output: NSMutableAttributedString, piece: Piece, baseFont: UIFont,
                                    color: UIColor, style: NSParagraphStyle, baseIsBold: Bool,
                                    palette: Palette, prepared: Prepared, scheme: ColorScheme) {
        if piece.code, let index = inlineFormulaIndex(piece.text), index < prepared.inlineFormulas.count {
            let latex = prepared.inlineFormulas[index]
            if let rendered = FormulaImageRenderer.render(latex, fontSize: baseFont.pointSize, scheme: scheme,
                                                          mode: .text, color: color) {
                let attachment = NSTextAttachment()
                attachment.image = rendered.image
                let size = rendered.image.size
                attachment.bounds = CGRect(x: 0, y: -rendered.descent, width: size.width, height: size.height)
                let run = NSMutableAttributedString(attachment: attachment)
                run.addAttributes([.paragraphStyle: style], range: NSRange(location: 0, length: run.length))
                output.append(run)
                return
            }
            let fallbackFont = UIFont.monospacedSystemFont(ofSize: baseFont.pointSize * 0.86, weight: .regular)
            output.append(NSAttributedString(string: latex, attributes: [
                .font: fallbackFont, .foregroundColor: palette.accent,
                .backgroundColor: palette.sunken, .paragraphStyle: style,
            ]))
            return
        }
        output.append(attributed(piece, baseFont: baseFont, color: color, style: style,
                                 baseIsBold: baseIsBold, palette: palette))
    }

    private static func inlineFormulaIndex(_ text: String) -> Int? {
        guard text.hasPrefix("AURAINLINE"), text.hasSuffix("X") else { return nil }
        let digits = text.dropFirst("AURAINLINE".count).dropLast()
        guard !digits.isEmpty, digits.allSatisfy(\.isNumber) else { return nil }
        return Int(digits)
    }

    @MainActor
    private static func appendListItem(to output: NSMutableAttributedString, block: Block, ordered: Bool,
                                       depth: Int, gap: CGFloat, base: CGFloat, palette: Palette,
                                       prepared: Prepared, scheme: ColorScheme) {
        let indent = CGFloat(depth) * 20
        let contentIndent = indent + 24
        let style = NSMutableParagraphStyle()
        style.lineSpacing = base * 0.42
        style.paragraphSpacing = 0
        style.paragraphSpacingBefore = gap
        style.firstLineHeadIndent = indent
        style.headIndent = contentIndent
        style.tabStops = [NSTextTab(textAlignment: .left, location: contentIndent)]
        style.defaultTabInterval = 24

        // 任务列表：- [ ] / - [x] 的首段文本前缀换成方框图标
        var pieces = block.pieces
        var checkbox: Bool?
        if let first = pieces.first, !ordered {
            let text = first.text
            if text.hasPrefix("[ ] "), text.count >= 4 {
                checkbox = false
                pieces[0] = Piece(text: String(text.dropFirst(4)), bold: first.bold, italic: first.italic,
                                  code: first.code, strike: first.strike, link: first.link,
                                  placeholder: first.placeholder)
            } else if text.hasPrefix("[x] ") || text.hasPrefix("[X] "), text.count >= 4 {
                checkbox = true
                pieces[0] = Piece(text: String(text.dropFirst(4)), bold: first.bold, italic: first.italic,
                                  code: first.code, strike: first.strike, link: first.link,
                                  placeholder: first.placeholder)
            }
        }

        if let checkbox {
            let symbolName = checkbox ? "checkmark.square.fill" : "square"
            let color = checkbox ? palette.accent : palette.ink3
            if let icon = symbolImage(symbolName, pointSize: 14, weight: .medium, color: color) {
                let attachment = NSTextAttachment()
                attachment.image = icon
                attachment.bounds = CGRect(x: 0, y: -2, width: icon.size.width, height: icon.size.height)
                let marker = NSMutableAttributedString(attachment: attachment)
                marker.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: marker.length))
                output.append(marker)
                output.append(NSAttributedString(string: "\t", attributes: [.paragraphStyle: style]))
            }
        } else {
            let marker: String
            if case .list(let ordinal, _, _) = block.kind {
                marker = ordered ? "\(ordinal).\t" : "•\t"
            } else {
                marker = "•\t"
            }
            let markerFont = UIFont.systemFont(ofSize: base, weight: ordered ? .semibold : .regular)
            let markerColor = depth == 0 ? palette.accent : palette.accent.withAlphaComponent(0.55)
            output.append(NSAttributedString(string: marker, attributes: [
                .font: markerFont, .foregroundColor: markerColor, .paragraphStyle: style,
            ]))
        }

        let font = UIFont.systemFont(ofSize: base)
        for piece in pieces {
            appendPiece(to: output, piece: piece, baseFont: font, color: palette.ink, style: style,
                        baseIsBold: false, palette: palette, prepared: prepared, scheme: scheme)
        }
        output.append(NSAttributedString(string: "\n", attributes: [.font: font, .paragraphStyle: style]))
    }

    @MainActor
    private static func appendTableCell(to output: NSMutableAttributedString, pieces: [Piece], table: NSTextTable,
                                        alignments: [NSTextAlignment], isHeader: Bool, row: Int, column: Int,
                                        before: CGFloat, base: CGFloat, palette: Palette,
                                        prepared: Prepared, scheme: ColorScheme) {
        let cell = NSTextTableBlock(table: table, startingRow: row, rowSpan: 1,
                                    startingColumn: column, columnSpan: 1)
        cell.backgroundColor = isHeader ? palette.sunken
            : (row > 0 && row % 2 == 0 ? palette.sunken.withAlphaComponent(0.28) : .clear)
        cell.setWidth(1, type: .absolute, for: .border)
        cell.setBorderColor(palette.lineStrong)
        if #available(iOS 27.0, *) {
            cell.setWidth(12, type: .absolute, for: .padding, rectEdge: .minXEdge)
            cell.setWidth(12, type: .absolute, for: .padding, rectEdge: .maxXEdge)
            cell.setWidth(8, type: .absolute, for: .padding, rectEdge: .minYEdge)
            cell.setWidth(8, type: .absolute, for: .padding, rectEdge: .maxYEdge)
        } else {
            cell.setWidth(10, type: .absolute, for: .padding)
        }
        let size = base * 0.88
        let alignment = column < alignments.count ? alignments[column] : .natural
        let style = paragraphStyle(lineSpacing: size * 0.3, before: before, blocks: [cell], alignment: alignment)
        let font = UIFont.systemFont(ofSize: size, weight: isHeader ? .semibold : .regular)
        appendParagraph(to: output, pieces: pieces, font: font, color: palette.ink, style: style,
                        palette: palette, prepared: prepared, scheme: scheme)
    }

    // MARK: - 行内样式

    private static func attributed(_ piece: Piece, baseFont: UIFont, color: UIColor, style: NSParagraphStyle,
                                   baseIsBold: Bool = false, palette: Palette) -> NSAttributedString {
        var font = baseFont
        var foreground = piece.placeholder ? palette.ink3 : color
        var attributes: [NSAttributedString.Key: Any] = [.paragraphStyle: style]

        if piece.code {
            font = UIFont.monospacedSystemFont(ofSize: baseFont.pointSize * 0.86, weight: .regular)
            foreground = palette.accent
            attributes[.backgroundColor] = palette.sunken
        } else if !piece.placeholder {
            if piece.bold && !baseIsBold {
                font = UIFont.systemFont(ofSize: baseFont.pointSize, weight: .semibold)
            }
            if piece.italic {
                let traits = font.fontDescriptor.symbolicTraits.union(.traitItalic)
                if let descriptor = font.fontDescriptor.withSymbolicTraits(traits) {
                    font = UIFont(descriptor: descriptor, size: baseFont.pointSize)
                }
            }
        }
        if piece.strike { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
        if let link = piece.link {
            foreground = palette.accent
            attributes[.link] = link
            attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue
        }
        attributes[.font] = font
        attributes[.foregroundColor] = foreground
        return NSAttributedString(string: piece.text, attributes: attributes)
    }

    // MARK: - 预处理：公式 → 占位块 / 占位行内公式，本地截图 → 占位块

    private struct Prepared {
        let source: String
        let inlineFormulas: [String]
        let blockFormulas: [String]
    }

    private static let tokenRegex = try! NSRegularExpression(pattern:
        #"(?ms)^ {0,3}(\x60{3,}|~{3,})[^\n]*\n.*?(?:^ {0,3}\1[ \t]*$|\z)|\x60+[^\n\x60]*\x60+|!\[([^\]\n]*)\]\(/local-img/([0-9]+)\)|(?<!\\)\$\$(.+?)(?<!\\)\$\$|\\\[(.+?)\\\]|(?<![\\$])\$(?![\s$])([^$\n]*?\S)(?<!\\)\$(?!\$)|\\\((.+?)\\\)"#)

    private static func preprocess(_ markdown: String) -> Prepared {
        let body = markdown.replacingOccurrences(of: #"^>\s*来源链接：[^\n]*\n*"#, with: "", options: .regularExpression)
        var output = ""
        var inlineFormulas: [String] = []
        var blockFormulas: [String] = []
        var cursor = body.startIndex
        for match in tokenRegex.matches(in: body, range: NSRange(body.startIndex..., in: body)) {
            guard let range = Range(match.range, in: body) else { continue }
            output += body[cursor..<range.lowerBound]
            cursor = range.upperBound
            if let idRange = Range(match.range(at: 3), in: body) {
                output += "\n\n```aurashot\n\(body[idRange])\n```\n\n"
            } else if let formula = Range(match.range(at: 4), in: body) ?? Range(match.range(at: 5), in: body) {
                let latex = body[formula].trimmingCharacters(in: .whitespacesAndNewlines)
                let index = blockFormulas.count
                blockFormulas.append(latex)
                output += "\n\n```auramath\n\(index)\n```\n\n"
            } else if let formula = Range(match.range(at: 6), in: body) ?? Range(match.range(at: 7), in: body) {
                let latex = String(body[formula]).trimmingCharacters(in: .whitespaces)
                let index = inlineFormulas.count
                inlineFormulas.append(latex)
                output += "`AURAINLINE\(index)X`"
            } else {
                output += body[range]
            }
        }
        output += body[cursor...]
        return Prepared(source: output, inlineFormulas: inlineFormulas, blockFormulas: blockFormulas)
    }
}
