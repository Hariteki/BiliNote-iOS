import SwiftUI
import UIKit

/// 全篇「选择文本」：SwiftUI 的 `.textSelection` 每个 `Text` 各自独立（段落、列表项都是单独的 Text），
/// 在正文里长按只能选中当前一段，无法拖选跨段。这里把整篇笔记渲染进同一个只读 `UITextView`，
/// 单一文本容器里可以原生拖动手柄跨段选择、拷贝，也可以一键复制全文。
struct NoteSelectionSheet: View {
    let markdown: String
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @ScaledMetric(relativeTo: .body) private var base: CGFloat = 17
    @State private var copied = false

    var body: some View {
        let content = NoteSelectionText.make(markdown: markdown, base: base, scheme: scheme)
        NavigationStack {
            ZStack {
                AuraBackground()
                VStack(alignment: .leading, spacing: 8) {
                    Text("长按正文并拖动两端手柄，可跨段选择后拷贝")
                        .font(.system(size: 12))
                        .foregroundStyle(Aura.ink3)
                        .padding(.horizontal, AuraSpace.page)
                        .padding(.top, 6)
                    NoteSelectableTextView(attributed: content)
                }
            }
            .navigationTitle("选择文本")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("完成") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(copied ? "已复制" : "复制全文") {
                        UIPasteboard.general.string = content.string.replacingOccurrences(of: "\u{2028}", with: "\n")
                        withAnimation(AuraStaticUI.enabled ? nil : .default) { copied = true }
                        Task {
                            try? await Task.sleep(for: .seconds(1.5))
                            withAnimation(AuraStaticUI.enabled ? nil : .default) { copied = false }
                        }
                    }
                    .fontWeight(.semibold)
                    .accessibilityIdentifier("copy-all-text")
                }
            }
            .sensoryFeedback(.success, trigger: copied) { _, newValue in newValue }
        }
    }
}

private struct NoteSelectableTextView: UIViewRepresentable {
    let attributed: NSAttributedString

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UITextView {
        // TextKit 1：完整支持 NSTextBlock / NSTextTable 的底色与内距（TextKit 2 不绘制非表格块底色）
        let view = UITextView(usingTextLayoutManager: false)
        view.isEditable = false
        view.isSelectable = true
        view.isScrollEnabled = true
        view.backgroundColor = .clear
        view.textContainerInset = UIEdgeInsets(top: 10, left: AuraSpace.page, bottom: 32, right: AuraSpace.page)
        view.textContainer.lineFragmentPadding = 0
        view.alwaysBounceVertical = true
        view.dataDetectorTypes = []
        view.adjustsFontForContentSizeCategory = false
        view.delegate = context.coordinator
        view.accessibilityIdentifier = "note-selection-text"
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        guard !view.attributedText.isEqual(to: attributed) else { return }
        view.attributedText = attributed
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        func textView(_ textView: UITextView, shouldInteractWith URL: URL, in characterRange: NSRange,
                      interaction: UITextItemInteraction) -> Bool {
            guard ["http", "https"].contains(URL.scheme?.lowercased() ?? "") else { return false }
            UIApplication.shared.open(URL)
            return false
        }
    }
}

/// 把笔记 Markdown 转成 Aura 阅读风格的 `NSAttributedString`（单一文本流）：
/// 标题 / 段落 / 引用卡 / 列表项 / 代码块 / 表格 / 分隔线均支持；公式保留为 LaTeX 文本，截图占位省略。
enum NoteSelectionText {
    @MainActor
    static func make(markdown: String, base: CGFloat, scheme: ColorScheme) -> NSAttributedString {
        let palette = Palette(scheme: scheme)
        let source = preprocess(markdown)
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .full)
        guard let content = try? AttributedString(markdown: source, options: options) else {
            let fallback = NSMutableAttributedString(string: markdown, attributes: [
                .font: UIFont.systemFont(ofSize: base),
                .foregroundColor: palette.ink,
            ])
            return fallback
        }

        var blocks = [Block]()
        for run in content.runs {
            let text = String(content[run.range].characters)
            guard !text.isEmpty else { continue }
            let components = run.presentationIntent?.components ?? []
            let meta = metadata(components)
            let inline = run.inlinePresentationIntent ?? []
            let piece = Piece(text: text,
                              bold: inline.contains(.stronglyEmphasized),
                              italic: inline.contains(.emphasized),
                              code: inline.contains(.code),
                              strike: inline.contains(.strikethrough),
                              link: run.link)
            if !blocks.isEmpty, blocks[blocks.count - 1].key == meta.key {
                blocks[blocks.count - 1].pieces.append(piece)
            } else {
                blocks.append(Block(key: meta.key, kind: meta.kind, pieces: [piece]))
            }
        }

        let output = NSMutableAttributedString()
        var previous: Kind?
        var table: NSTextTable?
        var tableColumns = 0

        for block in blocks {
            // 表格：同一个 table 复用同一张表；每个单元格各自一个段落。
            if case .table(let columns, let isHeader, let row, let column, _) = block.kind {
                if let current = table, tableColumns != columns || current.numberOfColumns != columns {
                    table = nil
                }
                if table == nil {
                    let created = NSTextTable()
                    created.numberOfColumns = columns
                    created.collapsesBorders = true
                    created.layoutAlgorithm = .automatic
                    created.setContentWidth(100, type: .percentage)
                    table = created
                    tableColumns = columns
                }
                guard let table else { continue }
                appendTableCell(to: output, pieces: block.pieces, table: table,
                                columns: columns, isHeader: isHeader, row: row, column: column,
                                previous: previous, base: base, palette: palette)
                previous = block.kind
                continue
            }
            table = nil

            let gap = Self.gap(from: previous, to: block.kind)
            switch block.kind {
            case .heading(let level):
                let sizes: [CGFloat] = [1.70, 1.34, 1.14, 1.02, 0.92, 0.86]
                let weights: [UIFont.Weight] = [.bold, .bold, .semibold, .semibold, .semibold, .semibold]
                let colors: [UIColor] = [palette.ink, palette.ink, palette.ink, palette.ink2, palette.ink2, palette.ink3]
                let index = min(max(level, 1), 6) - 1
                let font = UIFont.systemFont(ofSize: base * sizes[index], weight: weights[index])
                let style = paragraphStyle(lineSpacing: font.pointSize * 0.08, before: gap)
                appendParagraph(to: output, pieces: block.pieces, font: font, color: colors[index],
                                style: style, baseIsBold: weights[index] == .bold,
                                headFontSize: base, palette: palette)
            case .paragraph:
                let font = UIFont.systemFont(ofSize: base)
                let style = paragraphStyle(lineSpacing: base * 0.42, before: gap)
                appendParagraph(to: output, pieces: block.pieces, font: font, color: palette.ink,
                                style: style, headFontSize: base, palette: palette)
            case .quote:
                let style = cardStyle(background: palette.accentTint, border: palette.accentBorder,
                                      padH: 14, padV: 12, lineSpacing: base * 0.42, before: gap)
                let font = UIFont.systemFont(ofSize: base, weight: .medium)
                appendParagraph(to: output, pieces: block.pieces, font: font, color: palette.ink2,
                                style: style, headFontSize: base, palette: palette)
            case .list(_, let ordered, let depth):
                appendListItem(to: output, block: block, ordered: ordered, depth: depth, gap: gap,
                               base: base, palette: palette)
            case .code(let language):
                var text = block.pieces.map(\.text).joined()
                while text.hasSuffix("\n") { text.removeLast() }
                // 代码块放进 1×1 表格单元格绘制圆角感的卡片底（TextKit 1 对非表格 NSTextBlock 不绘制底色）；
                // 行间用行分隔符 U+2028 保持同一段落，避免每行被当成独立段落。
                let style = cardStyle(background: palette.sunken, border: palette.line,
                                      padH: 14, padV: 14, lineSpacing: base * 0.82 * 0.28, before: gap)
                let font = UIFont.monospacedSystemFont(ofSize: base * 0.82, weight: .regular)
                if let language, !language.isEmpty {
                    let labelAttributes: [NSAttributedString.Key: Any] = [
                        .font: UIFont.systemFont(ofSize: 10.5, weight: .bold),
                        .foregroundColor: palette.ink3,
                        .kern: 1.0,
                        .paragraphStyle: style,
                    ]
                    output.append(NSAttributedString(string: language.uppercased() + "\u{2028}", attributes: labelAttributes))
                }
                let lines = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\n", with: "\u{2028}")
                let attributes: [NSAttributedString.Key: Any] = [
                    .font: font,
                    .foregroundColor: palette.ink,
                    .paragraphStyle: style,
                ]
                output.append(NSAttributedString(string: lines, attributes: attributes))
                output.append(NSAttributedString(string: "\n", attributes: [.paragraphStyle: style]))
            case .rule:
                let font = UIFont.systemFont(ofSize: base, weight: .semibold)
                let style = paragraphStyle(lineSpacing: 0, before: gap, alignment: .center)
                let attributes: [NSAttributedString.Key: Any] = [
                    .font: font,
                    .foregroundColor: palette.ink3.withAlphaComponent(0.55),
                    .kern: 2,
                    .paragraphStyle: style,
                ]
                output.append(NSAttributedString(string: "·  ·  ·\n", attributes: attributes))
            case .table:
                break
            }
            previous = block.kind
        }

        if output.string.hasSuffix("\n") { output.deleteCharacters(in: NSRange(location: output.length - 1, length: 1)) }
        return output
    }

    // MARK: - 块解析

    private struct Palette {
        let ink: UIColor
        let ink2: UIColor
        let ink3: UIColor
        let accent: UIColor
        let accentTint: UIColor
        let accentBorder: UIColor
        let sunken: UIColor
        let line: UIColor
        let lineStrong: UIColor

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
            sunken = resolve(Aura.sunken)
            let base = scheme == .dark ? UIColor.white : UIColor(hex: "#101522")
            line = base.withAlphaComponent(0.07)
            lineStrong = base.withAlphaComponent(0.14)
        }
    }

    private enum Kind: Equatable {
        case heading(Int)
        case paragraph
        case quote
        case list(ordinal: Int, ordered: Bool, depth: Int)
        case code(language: String?)
        case table(columns: Int, isHeader: Bool, row: Int, column: Int, tableID: Int)
        case rule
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
    }

    private struct Block {
        let key: Int
        let kind: Kind
        var pieces: [Piece]
    }

    private static func metadata(_ components: [PresentationIntent.IntentType]) -> Metadata {
        guard let first = components.first else { return Metadata(key: -1, kind: .paragraph) }
        // 表格单元格：第一个组件是 tableCell，后续包含行 / 表组件与列信息。
        if case .tableCell(let column) = first.kind {
            var columns = 1
            var tableID = first.identity
            var isHeader = false
            var row = 0
            for component in components {
                switch component.kind {
                case .table(let info):
                    columns = max(1, info.count)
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
                            kind: .table(columns: columns, isHeader: isHeader, row: row, column: column, tableID: tableID))
        }
        switch first.kind {
        case .header(let level):
            return Metadata(key: first.identity, kind: .heading(level))
        case .codeBlock(let language):
            return Metadata(key: first.identity, kind: .code(language: language))
        case .thematicBreak:
            return Metadata(key: first.identity, kind: .rule)
        default:
            break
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
        guard let previous else { return 0 }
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
        default:
            break
        }
        switch previous {
        case .heading(let level): return headingBottom(level)
        case .quote: return 16
        case .code: return 16
        case .table: return 16
        case .list: return 12
        default: return 14
        }
    }

    /// 引用 / 代码卡片：TextKit 1 只对 NSTextTableBlock 绘制底色与内距，用 1×1 表格做成整宽卡片。
    private static func cardStyle(background: UIColor, border: UIColor, padH: CGFloat, padV: CGFloat,
                                  lineSpacing: CGFloat, before: CGFloat) -> NSParagraphStyle {
        let table = NSTextTable()
        table.numberOfColumns = 1
        table.collapsesBorders = true
        table.setContentWidth(100, type: .percentage)
        let cell = NSTextTableBlock(table: table, startingRow: 0, rowSpan: 1, startingColumn: 0, columnSpan: 1)
        cell.backgroundColor = background
        cell.setWidth(1, type: .absolute, for: .border)
        cell.setBorderColor(border)
        if #available(iOS 27.0, *) {
            cell.setWidth(padH, type: .absolute, for: .padding, rectEdge: .minXEdge)
            cell.setWidth(padH, type: .absolute, for: .padding, rectEdge: .maxXEdge)
            cell.setWidth(padV, type: .absolute, for: .padding, rectEdge: .minYEdge)
            cell.setWidth(padV, type: .absolute, for: .padding, rectEdge: .maxYEdge)
        } else {
            cell.setWidth(max(padH, padV), type: .absolute, for: .padding)
        }
        return paragraphStyle(lineSpacing: lineSpacing, before: before, blocks: [cell])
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

    private static func appendParagraph(to output: NSMutableAttributedString, pieces: [Piece], font: UIFont,
                                        color: UIColor, style: NSParagraphStyle, baseIsBold: Bool = false,
                                        headFontSize: CGFloat, palette: Palette) {
        for piece in pieces {
            output.append(attributed(piece, baseFont: font, color: color, style: style,
                                     baseIsBold: baseIsBold, headFontSize: headFontSize, palette: palette))
        }
        output.append(NSAttributedString(string: "\n", attributes: [.paragraphStyle: style]))
    }

    private static func appendListItem(to output: NSMutableAttributedString, block: Block, ordered: Bool,
                                       depth: Int, gap: CGFloat, base: CGFloat, palette: Palette) {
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

        let marker: String
        if case .list(let ordinal, _, _) = block.kind {
            marker = ordered ? "\(ordinal).\t" : "•\t"
        } else {
            marker = "•\t"
        }
        let markerFont = UIFont.systemFont(ofSize: base, weight: ordered ? .semibold : .regular)
        let markerColor = depth == 0 ? palette.accent : palette.accent.withAlphaComponent(0.55)
        var markerAttributes: [NSAttributedString.Key: Any] = [
            .font: markerFont,
            .foregroundColor: markerColor,
            .paragraphStyle: style,
        ]
        if ordered { markerAttributes[.paragraphStyle] = style }
        output.append(NSAttributedString(string: marker, attributes: markerAttributes))

        let font = UIFont.systemFont(ofSize: base)
        for piece in block.pieces {
            output.append(attributed(piece, baseFont: font, color: palette.ink, style: style,
                                     headFontSize: base, palette: palette))
        }
        output.append(NSAttributedString(string: "\n", attributes: [.paragraphStyle: style]))
    }

    private static func appendTableCell(to output: NSMutableAttributedString, pieces: [Piece], table: NSTextTable,
                                        columns: Int, isHeader: Bool, row: Int, column: Int, previous: Kind?,
                                        base: CGFloat, palette: Palette) {
        let cell = NSTextTableBlock(table: table, startingRow: row, rowSpan: 1,
                                    startingColumn: column, columnSpan: 1)
        cell.backgroundColor = isHeader ? palette.sunken : (row > 0 && row % 2 == 0 ? palette.sunken.withAlphaComponent(0.28) : .clear)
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
        let before: CGFloat
        if case .table = previous { before = 0 } else { before = 16 }
        let style = paragraphStyle(lineSpacing: size * 0.3, before: before, blocks: [cell])
        let font = UIFont.systemFont(ofSize: size, weight: isHeader ? .semibold : .regular)
        appendParagraph(to: output, pieces: pieces, font: font, color: palette.ink, style: style,
                        headFontSize: base, palette: palette)
    }

    // MARK: - 行内样式

    private static func attributed(_ piece: Piece, baseFont: UIFont, color: UIColor, style: NSParagraphStyle,
                                   baseIsBold: Bool = false, headFontSize: CGFloat, palette: Palette) -> NSAttributedString {
        var font = baseFont
        var foreground = color
        var attributes: [NSAttributedString.Key: Any] = [.paragraphStyle: style]

        if piece.code {
            font = UIFont.monospacedSystemFont(ofSize: baseFont.pointSize * 0.86, weight: .regular)
            foreground = palette.accent
            attributes[.backgroundColor] = palette.sunken
        } else {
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

    // MARK: - 预处理：公式 → LaTeX 文本、本地截图占位丢弃

    private static let tokenRegex = try! NSRegularExpression(pattern:
        #"(?ms)^ {0,3}(\x60{3,}|~{3,})[^\n]*\n.*?(?:^ {0,3}\1[ \t]*$|\z)|\x60+[^\n\x60]*\x60+|!\[([^\]\n]*)\]\(/local-img/([0-9]+)\)|(?<!\\)\$\$(.+?)(?<!\\)\$\$|\\\[(.+?)\\\]|(?<![\\$])\$(?![\s$])([^$\n]*?\S)(?<!\\)\$(?!\$)|\\\((.+?)\\\)"#)

    static func preprocess(_ markdown: String) -> String {
        let body = markdown.replacingOccurrences(of: #"^>\s*来源链接：[^\n]*\n*"#, with: "", options: .regularExpression)
        guard body.contains("$") || body.contains("\\(") || body.contains("/local-img/") else { return body }
        var output = ""
        var cursor = body.startIndex
        for match in tokenRegex.matches(in: body, range: NSRange(body.startIndex..., in: body)) {
            guard let range = Range(match.range, in: body) else { continue }
            output += body[cursor..<range.lowerBound]
            cursor = range.upperBound
            if Range(match.range(at: 3), in: body) != nil {
                // 本地截图：选择模式省略图片（不影响文本流）
                output += ""
            } else if let formula = Range(match.range(at: 4), in: body) ?? Range(match.range(at: 5), in: body) {
                let latex = body[formula].trimmingCharacters(in: .whitespacesAndNewlines)
                output += "\n\n```latex\n\(latex)\n```\n\n"
            } else if let formula = Range(match.range(at: 6), in: body) ?? Range(match.range(at: 7), in: body) {
                output += inlineCode(String(body[formula]).trimmingCharacters(in: .whitespaces))
            } else {
                output += body[range]
            }
        }
        output += body[cursor...]
        return output
    }

    private static func inlineCode(_ text: String) -> String {
        text.contains("`") ? "`` \(text) ``" : "`\(text)`"
    }
}
