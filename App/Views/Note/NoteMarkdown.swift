import MarkdownUI
import SwiftMath
import SwiftUI

/// 正文和问答共用 Markdown 主题（Aura 阅读）。只渲染本地公式与截图，避免自动请求模型写入的远程图片。
struct NoteMarkdown: View {
    let source: String
    @ScaledMetric(relativeTo: .body) private var size = 17
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let rendered = InlineMath(source: source, size: size, scheme: scheme)
        Markdown(rendered.text)
            .markdownTheme(.aura)
            .markdownImageProvider(rendered)
            .markdownInlineImageProvider(rendered)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .environment(\.openURL, OpenURLAction { url in
                ["https", "http"].contains(url.scheme?.lowercased()) ? .systemAction : .discarded
            })
    }
}

struct NoteFormula: View {
    let latex: String
    @ScaledMetric(relativeTo: .body) private var size = 19
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ScrollView(.horizontal) {
            if let image = mathImage(latex, size: size, scheme: scheme, mode: .display) {
                image.accessibilityLabel("公式 \(latex)")
            } else {
                Text(latex).monospaced().textSelection(.enabled)
            }
        }
        .defaultScrollAnchor(.center, for: .alignment)
    }
}

private func mathImage(_ latex: String, size: CGFloat, scheme: ColorScheme, mode: MTMathUILabelMode) -> Image? {
    let formula = latex.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !formula.isEmpty else { return nil }
    let traits = UITraitCollection(userInterfaceStyle: scheme == .dark ? .dark : .light)
    var renderer = MathImage(latex: formula, fontSize: size, textColor: .label.resolvedColor(with: traits), labelMode: mode)
    guard let output = renderer.asImage().1 else { return nil }
    return Image(uiImage: output)
}

private struct InlineMath: ImageProvider, InlineImageProvider {
    private static let pattern = try! NSRegularExpression(pattern:
        #"(?ms)^ {0,3}(\x60{3,}|~{3,})[^\n]*\n.*?(?:^ {0,3}\1[ \t]*$|\z)|\x60+[^\n\x60]*\x60+|(?<![\\$])\$(?![\s$])([^$\n]*?\S)(?<!\\)\$(?!\$)|\\\((.+?)\\\)"#)
    private(set) var text = ""
    private var images = [String: Image]()

    init(source: String, size: CGFloat, scheme: ColorScheme) {
        guard source.contains("$") || source.contains("\\(") else { text = source; return }
        var cursor = source.startIndex
        for token in Self.pattern.matches(in: source, range: NSRange(source.startIndex..., in: source)) {
            guard let formula = Range(token.range(at: 2), in: source) ?? Range(token.range(at: 3), in: source),
                  let range = Range(token.range, in: source) else { continue }
            text += source[cursor..<range.lowerBound]
            let latex = String(source[formula])
            if let image = mathImage(latex, size: size, scheme: scheme, mode: .text) {
                let key = "/note-formula/\(images.count)-\(Int(size))-\(scheme == .dark ? 1 : 0)"
                images[key] = image
                let label = latex.replacingOccurrences(of: "]", with: "\\]")
                text += "![公式 \(label)](\(key))"
            } else {
                text += "\u{60}\(latex)\u{60}"
            }
            cursor = range.upperBound
        }
        text += source[cursor...]
    }

    func makeImage(url: URL?) -> some View {
        if let url, let image = images[url.path] {
            image
        } else {
            Label("图片不可用", systemImage: "photo").foregroundStyle(.secondary)
        }
    }

    func image(with url: URL, label: String) async throws -> Image {
        images[url.path] ?? Image(systemName: "photo")
    }
}

/// 供 TextKit 阅读器（`NoteReader`）使用的公式位图渲染：返回图像 + 基线度量。
struct RenderedFormula {
    let image: UIImage
    let ascent: CGFloat
    let descent: CGFloat
}

enum FormulaImageRenderer {
    @MainActor
    static func render(_ latex: String, fontSize: CGFloat, scheme: ColorScheme,
                       mode: MTMathUILabelMode, color: UIColor? = nil) -> RenderedFormula? {
        let formula = latex.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !formula.isEmpty else { return nil }
        let traits = UITraitCollection(userInterfaceStyle: scheme == .dark ? .dark : .light)
        let textColor = color ?? UIColor(Aura.ink).resolvedColor(with: traits)
        var renderer = MathImage(latex: formula, fontSize: fontSize, textColor: textColor, labelMode: mode)
        let result = renderer.asImage()
        guard let image = result.1 else { return nil }
        let info = result.2
        return RenderedFormula(image: image,
                               ascent: info?.ascent ?? image.size.height * 0.8,
                               descent: info?.descent ?? image.size.height * 0.2)
    }
}
