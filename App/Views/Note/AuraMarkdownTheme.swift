import MarkdownUI
import SwiftUI

/// 「Aura 阅读」Markdown 主题（v2.2 笔记专项美化，2026-12-28 改为纯排版层级）。
///
/// 参考主流 Markdown 文档软件（Typora 主题体系 / Bear / iA Writer / GitHub）的通用做法：
/// - 阅读优先：正文继承系统 Body（随 Dynamic Type 缩放）+ 舒展行距，段距 14pt；
/// - **层级不靠装饰线**：无 H1 短线、无 H2 竖条、无引用竖条；只用 字号 × 字重 × 文字颜色 分层：
///   H1 ink Bold 1.70em → H2 ink Bold 1.34em → H3 ink Semibold 1.14em → H4 ink2 Semibold 1.02em
///   → H5 ink2 Semibold 0.92em → H6 ink3 Semibold 0.86em；
/// - 引用 = accentTint 软底卡 + 描边，文字降为 ink2（不再加左侧强调条）；
/// - 代码块 = 圆角卡片 + 语言标签；表格 = 表头底色 + 斑马纹 + 圆角外框；
/// - 强调色只给「链接 / 行内代码 / 列表标记 / 任务勾选 / 分隔点」，正文与标题保持 ink 黑度。
/// Swift 6 严格并发下，MarkdownUI 的 block 构建闭包是非隔离的：这里统一把样式交给小的 `View` 包装类型，
/// 在它们的 `body`（MainActor）里再调用 SwiftUI 修饰器。
extension Theme {
    static var aura: Theme {
        Theme()
            .text {
                ForegroundColor(Aura.ink)
            }
            .strong {
                FontWeight(.semibold)
            }
            .emphasis {
                FontStyle(.italic)
            }
            .code {
                FontFamilyVariant(.monospaced)
                FontSize(.em(0.86))
                ForegroundColor(Aura.accentText)
                BackgroundColor(Aura.sunken)
            }
            .link {
                ForegroundColor(Aura.accentText)
                UnderlineStyle(.single)
            }
            .heading1 { AuraMDHeading1(label: $0.label) }
            .heading2 { AuraMDHeading2(label: $0.label) }
            .heading3 { AuraMDHeading3(label: $0.label) }
            .heading4 { AuraMDHeading4(label: $0.label) }
            .heading5 { AuraMDHeading5(label: $0.label) }
            .heading6 { AuraMDHeading6(label: $0.label) }
            .paragraph { AuraMDParagraph(label: $0.label) }
            .blockquote { AuraMDBlockquote(label: $0.label) }
            .codeBlock { AuraMDCodeBlock(label: $0.label, language: $0.language) }
            .list { AuraMDList(label: $0.label) }
            .listItem { AuraMDListItem(label: $0.label) }
            .bulletedListMarker { AuraMDBullet(level: $0.listLevel) }
            .numberedListMarker { AuraMDNumber(number: $0.itemNumber) }
            .taskListMarker { AuraMDTask(done: $0.isCompleted) }
            .table { AuraMDTable(label: $0.label) }
            .tableCell { AuraMDTableCell(label: $0.label, row: $0.row) }
            .thematicBreak { AuraMDRule() }
            .image { AuraMDImage(label: $0.label) }
    }
}

// MARK: - 标题

private struct AuraMDHeading1: View {
    let label: BlockConfiguration.Label
    var body: some View {
        label
            .fixedSize(horizontal: false, vertical: true)
            .relativeLineSpacing(.em(0.06))
            .markdownTextStyle {
                ForegroundColor(Aura.ink)
                FontWeight(.bold)
                FontSize(.em(1.7))
            }
            .markdownMargin(top: 28, bottom: 16)
    }
}

private struct AuraMDHeading2: View {
    let label: BlockConfiguration.Label
    var body: some View {
        label
            .fixedSize(horizontal: false, vertical: true)
            .relativeLineSpacing(.em(0.08))
            .markdownTextStyle {
                ForegroundColor(Aura.ink)
                FontWeight(.bold)
                FontSize(.em(1.34))
            }
            .markdownMargin(top: 26, bottom: 10)
    }
}

private struct AuraMDHeading3: View {
    let label: BlockConfiguration.Label
    var body: some View {
        label
            .fixedSize(horizontal: false, vertical: true)
            .relativeLineSpacing(.em(0.08))
            .markdownTextStyle {
                ForegroundColor(Aura.ink)
                FontWeight(.semibold)
                FontSize(.em(1.14))
            }
            .markdownMargin(top: 20, bottom: 8)
    }
}

private struct AuraMDHeading4: View {
    let label: BlockConfiguration.Label
    var body: some View {
        label
            .fixedSize(horizontal: false, vertical: true)
            .markdownTextStyle {
                ForegroundColor(Aura.ink2)
                FontWeight(.semibold)
                FontSize(.em(1.02))
            }
            .markdownMargin(top: 18, bottom: 6)
    }
}

private struct AuraMDHeading5: View {
    let label: BlockConfiguration.Label
    var body: some View {
        label
            .fixedSize(horizontal: false, vertical: true)
            .markdownTextStyle {
                ForegroundColor(Aura.ink2)
                FontWeight(.semibold)
                FontSize(.em(0.92))
            }
            .markdownMargin(top: 16, bottom: 6)
    }
}

private struct AuraMDHeading6: View {
    let label: BlockConfiguration.Label
    var body: some View {
        label
            .fixedSize(horizontal: false, vertical: true)
            .markdownTextStyle {
                ForegroundColor(Aura.ink3)
                FontWeight(.semibold)
                FontSize(.em(0.86))
            }
            .markdownMargin(top: 16, bottom: 4)
    }
}

// MARK: - 段落 / 引用 / 代码块

private struct AuraMDParagraph: View {
    let label: BlockConfiguration.Label
    var body: some View {
        label
            .fixedSize(horizontal: false, vertical: true)
            .relativeLineSpacing(.em(0.42))
            .markdownMargin(top: 0, bottom: 14)
    }
}

private struct AuraMDBlockquote: View {
    let label: BlockConfiguration.Label
    var body: some View {
        label
            // 无左侧竖条：引用靠「文字降为 ink2 + 略带字重的 medium」与正文区分，底色仍为 accentTint 软卡
            .markdownTextStyle {
                ForegroundColor(Aura.ink2)
                FontWeight(.medium)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            // 四边对称内距：上下 12、左右 14
            .padding(.vertical, 12)
            .padding(.horizontal, AuraSpace.inset)
            .background(RoundedRectangle(cornerRadius: AuraRadius.inset, style: .continuous).fill(Aura.accentTint))
            .overlay {
                RoundedRectangle(cornerRadius: AuraRadius.inset, style: .continuous)
                    .strokeBorder(Aura.accentText.opacity(0.14), lineWidth: 1)
            }
            .clipShape(RoundedRectangle(cornerRadius: AuraRadius.inset, style: .continuous))
            .markdownMargin(top: 4, bottom: 16)
    }
}

private struct AuraMDCodeBlock: View {
    let label: CodeBlockConfiguration.Label
    let language: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let language, !language.isEmpty {
                HStack(spacing: 6) {
                    Circle().fill(Aura.accentText.opacity(0.75)).frame(width: 6, height: 6)
                    Text(language.uppercased())
                        .font(.system(size: 10.5, weight: .bold))
                        .tracking(1.0)
                        .foregroundStyle(Aura.ink3)
                }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                label
                    .fixedSize(horizontal: false, vertical: true)
                    .relativeLineSpacing(.em(0.28))
                    .markdownTextStyle {
                        FontFamilyVariant(.monospaced)
                        FontSize(.em(0.82))
                        ForegroundColor(Aura.ink)
                    }
            }
        }
        .padding(AuraSpace.inset)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: AuraRadius.inset, style: .continuous).fill(Aura.sunken))
        .overlay {
            RoundedRectangle(cornerRadius: AuraRadius.inset, style: .continuous)
                .strokeBorder(Aura.line, lineWidth: 1)
        }
        .markdownMargin(top: 4, bottom: 16)
    }
}

// MARK: - 列表

private struct AuraMDList: View {
    let label: BlockConfiguration.Label
    var body: some View {
        label.markdownMargin(top: 0, bottom: 12)
    }
}

private struct AuraMDListItem: View {
    let label: BlockConfiguration.Label
    var body: some View {
        label.markdownMargin(top: 3)
    }
}

private struct AuraMDBullet: View {
    let level: Int
    var body: some View {
        let primary = level <= 1
        Circle()
            .fill(Aura.accentText.opacity(primary ? 0.9 : 0.45))
            .frame(width: primary ? 5.5 : 4.5, height: primary ? 5.5 : 4.5)
            .relativeFrame(minWidth: .em(1.5), alignment: .trailing)
    }
}

private struct AuraMDNumber: View {
    let number: Int
    var body: some View {
        Text("\(number).")
            .fontWeight(.semibold)
            .monospacedDigit()
            .foregroundStyle(Aura.accentText)
            .relativeFrame(minWidth: .em(1.7), alignment: .trailing)
    }
}

private struct AuraMDTask: View {
    let done: Bool
    var body: some View {
        Image(systemName: done ? "checkmark.square.fill" : "square")
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(done ? Aura.accentText : Aura.ink3)
            .relativeFrame(minWidth: .em(1.5), alignment: .trailing)
    }
}

// MARK: - 表格 / 分隔线 / 图片

private struct AuraMDTable: View {
    let label: BlockConfiguration.Label
    var body: some View {
        label
            .fixedSize(horizontal: false, vertical: true)
            .markdownTableBorderStyle(.init(.horizontalBorders, color: Aura.lineStrong, width: 1))
            .markdownTableBackgroundStyle(TableBackgroundStyle(background: { (row: Int, _: Int) -> Color in
                if row == 0 { return Aura.sunken }
                return row % 2 == 0 ? Aura.sunken.opacity(0.28) : Color.clear
            }))
            .clipShape(RoundedRectangle(cornerRadius: AuraRadius.small, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: AuraRadius.small, style: .continuous)
                    .strokeBorder(Aura.lineStrong, lineWidth: 1)
            }
            .markdownMargin(top: 4, bottom: 16)
    }
}

private struct AuraMDTableCell: View {
    let label: TableCellConfiguration.Label
    let row: Int
    var body: some View {
        label
            .markdownTextStyle {
                if row == 0 {
                    FontWeight(.semibold)
                } else {
                    FontWeight(.regular)
                }
                FontSize(.em(0.88))
                ForegroundColor(Aura.ink)
                BackgroundColor(nil)
            }
            .fixedSize(horizontal: false, vertical: true)
            .relativeLineSpacing(.em(0.3))
            .padding(.vertical, 8)
            .padding(.horizontal, 12)
    }
}

private struct AuraMDRule: View {
    var body: some View {
        HStack(spacing: 6) {
            ForEach(0..<3, id: \.self) { _ in
                Circle().fill(Aura.ink3.opacity(0.55)).frame(width: 4, height: 4)
            }
        }
        .frame(maxWidth: .infinity)
        .markdownMargin(top: 22, bottom: 22)
        .accessibilityLabel("分隔线")
    }
}

private struct AuraMDImage: View {
    let label: BlockConfiguration.Label
    var body: some View {
        label.markdownMargin(top: 4, bottom: 16)
    }
}
