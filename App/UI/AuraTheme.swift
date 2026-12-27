import SwiftUI
import UIKit

extension UIColor {
    convenience init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var value: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&value)
        let r = CGFloat((value & 0xFF0000) >> 16) / 255
        let g = CGFloat((value & 0x00FF00) >> 8) / 255
        let b = CGFloat(value & 0x0000FF) / 255
        self.init(red: r, green: g, blue: b, alpha: 1)
    }
}

extension Color {
    init(hex: String) {
        self.init(uiColor: UIColor(hex: hex))
    }
}

/// 柔光拟态 Soft Aura · 设计令牌（v2.2）。
/// 所有页面的颜色、圆角、阴影都从这里取，禁止在视图里临时发明数值。
enum Aura {
    // MARK: 动态色
    private static func dyn(_ light: String, _ dark: String) -> Color {
        Color(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark ? UIColor(hex: dark) : UIColor(hex: light)
        })
    }

    // 表面
    static var surface: Color { dyn("#F7F9FE", "#1D2230") }
    static var sunken: Color { dyn("#E4E9F4", "#12151E") }
    static var canvasTop: Color { dyn("#F2F4FB", "#0E1118") }
    static var canvasBottom: Color { dyn("#E8ECF6", "#0E1118") }

    // 文字三级灰阶
    static var ink: Color { dyn("#101522", "#F2F4FA") }
    static var ink2: Color { dyn("#3F4B62", "#A9B1C4") }
    static var ink3: Color { dyn("#5C6880", "#838DA6") }

    // 强调（v2.10 用户定稿：浅色「晴空晚霞」+ 深色独立「夜航蓝」，accentFill 按深浅各一套）
    // 浅色渐变三端对白字：2.50 / 3.04 / 4.11（用户指定高明度天蓝，白字对比低于 4.5，已确认）；accentText #369DEC 对 surface 2.77 / canvas 2.66 / sunken 2.40 / 13% tint 2.45
    // 深色渐变三端对白字：4.56 / 5.05 / 5.21；accentText #A3C1F5 对 surface 8.69 / tint 6.53
    static var accentText: Color { dyn("#369DEC", "#A3C1F5") }
    static var accentTint: Color { dyn("#369DEC", "#A3C1F5").opacity(0.13) }
    static let accentFill = LinearGradient(
        colors: [
            dyn("#54A8FD", "#3E6CF0"),   // 起点：浅 晴空天蓝 H210 S98 L66（白字 2.50）/ 深 夜航蓝 H224 S86 L59（白字 4.56）
            dyn("#5492FD", "#465FF0"),   // 中段：浅 海蓝 H218 S98 L66（白字 3.04）/ 深 靛蓝 H231 S85 L61（白字 5.05）
            dyn("#5470FD", "#4F5AEE"),   // 终点：浅 暮蓝紫 H230 S98 L66（白字 4.11）/ 深 夜紫 H236 S82 L62（白字 5.21）
        ],
        startPoint: .topLeading, endPoint: .bottomTrailing
    )

    // 语义色（点/填充，v2.6 橙红提亮：Apple systemOrange #FF9500 / systemRed #FF3B30，饱和度 100%；深色 #FFB340 / #FF453A）
    static var success: Color { dyn("#30A46C", "#7DCAA6") }
    static var warn: Color { dyn("#FF9500", "#FFB340") }
    static var danger: Color { dyn("#FF3B30", "#FF453A") }

    // 语义文字色（浅色对 surface ≥5.3 / 10% tint ≥4.8 / sunken ≥4.5；深色 ≥6.0）
    // warnText #AD4A06：surface 5.30 / sunken 4.59 / 10% tint 4.91；dangerText #C41C1C：5.65 / 4.89 / 4.95
    // 深色 #FFB340：surface 8.89 / tint 7.29；#FF7A70：surface 6.25 / tint 5.63
    static var successText: Color { dyn("#236F4F", "#7DCAA6") }
    static var warnText: Color { dyn("#AD4A06", "#FFB340") }
    static var dangerText: Color { dyn("#C41C1C", "#FF7A70") }

    // 线条 / 遮罩
    static var line: Color { dyn("#101522", "#FFFFFF").opacity(0.07) }
    static var lineStrong: Color { dyn("#101522", "#FFFFFF").opacity(0.14) }
    static let scrim = Color(hex: "#0E1118")

    static func toneText(_ tone: AuraTone) -> Color {
        switch tone {
        case .neutral: ink2
        case .accent: accentText
        case .success: successText
        case .warn: warnText
        case .danger: dangerText
        }
    }

    static func toneFill(_ tone: AuraTone) -> Color {
        switch tone {
        case .neutral: ink3
        case .accent: accentText
        case .success: success
        case .warn: warn
        case .danger: danger
        }
    }
}

enum AuraRadius {
    static let sheet: CGFloat = 28
    static let card: CGFloat = 24
    /// 行卡 / 聊天气泡（介于卡片 24 与控件 16 之间）
    static let row: CGFloat = 20
    static let control: CGFloat = 16
    /// 阅读卡内嵌块（引用 / 代码 / 公式）
    static let inset: CGFloat = 14
    static let small: CGFloat = 12
}

enum AuraSpace {
    static let page: CGFloat = 20
    static let card: CGFloat = 16
    static let largeCard: CGFloat = 20
    /// 卡片内嵌块的内距（引用 / 代码 / 气泡）
    static let inset: CGFloat = 14
    static let block: CGFloat = 12
}

// MARK: - 背景

/// 纸感画布：浅色柔和渐变 + 两枚极淡 aura 光斑；深色为纯深墨底。
struct AuraBackground: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack {
            LinearGradient(colors: [Aura.canvasTop, Aura.canvasBottom], startPoint: .top, endPoint: .bottom)
            if scheme == .light {
                GeometryReader { geo in
                    let w = geo.size.width
                    RadialGradient(colors: [Color(hex: "#FFB1A8").opacity(0.13), .clear],
                                   center: .topLeading, startRadius: 0, endRadius: w * 0.85)
                    .frame(width: w, height: 320)
                    RadialGradient(colors: [Color(hex: "#0AADFF").opacity(0.18), .clear],
                                   center: .topTrailing, startRadius: 0, endRadius: w * 0.6)
                    .frame(width: w, height: 240)
                    .offset(y: 40)
                }
            }
        }
        .ignoresSafeArea()
    }
}

extension View {
    /// 页面背景（画布 + 光斑）。
    func auraPageBackground() -> some View {
        background { AuraBackground() }
    }

    /// L1 轻浮：列表卡、设置分组卡、次按钮、chip。
    func auraSoft(radius: CGFloat = AuraRadius.card) -> some View {
        modifier(AuraSoftModifier(radius: radius))
    }

    /// L2 浮起：输入卡、运行中任务卡。
    func auraRaised(radius: CGFloat = AuraRadius.card) -> some View {
        modifier(AuraRaisedModifier(radius: radius))
    }

    /// 内陷：输入框、分段槽、搜索胶囊。
    func auraInset(radius: CGFloat) -> some View {
        modifier(AuraInsetModifier(radius: radius, small: false))
    }

    /// 内陷（小）：8pt 轨道等细小槽位。
    func auraInsetSM(radius: CGFloat) -> some View {
        modifier(AuraInsetModifier(radius: radius, small: true))
    }

    /// 仅主 CTA 使用的辉光。
    func auraGlow(enabled: Bool = true) -> some View {
        modifier(AuraGlowModifier(enabled: enabled))
    }

    /// 设置类 Form 统一外观：隐藏系统分组底色、铺 Aura 画布、强调色。
    /// 根页与所有二级子页共用，避免出现「首页有画布、子页是系统灰底」的断层。
    func auraForm() -> some View {
        scrollContentBackground(.hidden)
            .background { AuraBackground() }
            .tint(Aura.accentText)
    }
}

struct AuraSoftModifier: ViewModifier {
    let radius: CGFloat
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        content.background {
            let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
            shape.fill(Aura.surface)
                .shadow(color: scheme == .dark ? .black.opacity(0.30) : Color(hex: "#566896").opacity(0.10),
                        radius: 3, x: 0, y: 2)
                .overlay {
                    if scheme == .dark {
                        shape.strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
                    } else {
                        shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.85), .white.opacity(0.2)],
                                                          startPoint: .top, endPoint: .bottom), lineWidth: 1)
                    }
                }
        }
    }
}

struct AuraRaisedModifier: ViewModifier {
    let radius: CGFloat
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        content.background {
            let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
            shape.fill(Aura.surface)
                .shadow(color: scheme == .dark ? .black.opacity(0.35) : Color(hex: "#101522").opacity(0.05),
                        radius: 1.5, x: 0, y: 1)
                .shadow(color: scheme == .dark ? .black.opacity(0.45) : Color(hex: "#566896").opacity(0.20),
                        radius: 11, x: 0, y: 8)
                .overlay {
                    if scheme == .dark {
                        shape.strokeBorder(Color.white.opacity(0.10), lineWidth: 1)
                    } else {
                        shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.95), .white.opacity(0.25)],
                                                          startPoint: .top, endPoint: .bottom), lineWidth: 1)
                    }
                }
        }
    }
}

struct AuraInsetModifier: ViewModifier {
    let radius: CGFloat
    let small: Bool
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        content.background {
            let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
            let dark = scheme == .dark ? Color.black.opacity(0.55) : Color(hex: "#46567D").opacity(small ? 0.18 : 0.16)
            let light = scheme == .dark ? Color.white.opacity(0.05) : Color.white.opacity(small ? 0.35 : 0.55)
            shape
                .fill(Aura.sunken
                    .shadow(.inner(color: dark, radius: small ? 1.5 : 2, x: 0, y: small ? 1.5 : 1))
                    .shadow(.inner(color: light, radius: 1, x: 0, y: -1)))
        }
    }
}

struct AuraGlowModifier: ViewModifier {
    let enabled: Bool
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        content.shadow(color: enabled ? Aura.accentText.opacity(scheme == .dark ? 0.31 : 0.24) : .clear,
                       radius: 10, x: 0, y: 8)
    }
}

// MARK: - 动效常量

enum AuraMotion {
    static let press = Animation.easeOut(duration: 0.12)
    static let release = Animation.spring(response: 0.28, dampingFraction: 0.72)
    static let segment = Animation.spring(response: 0.32, dampingFraction: 0.82)
    static let tab = Animation.spring(response: 0.30, dampingFraction: 0.82)
}

// MARK: - 静态 UI 模式（测试截图用）

enum AuraStaticUI {
    /// UI 测试 / 截图测试启动时设置，关闭动画与循环效果，保证截图为确定帧。
    static var enabled: Bool {
        ProcessInfo.processInfo.environment["AURA_STATIC_UI"] == "1"
            || ProcessInfo.processInfo.arguments.contains("-AuraStaticUI")
    }
}
