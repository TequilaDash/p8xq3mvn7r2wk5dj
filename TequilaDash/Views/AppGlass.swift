import SwiftUI
import LiquidGlassKit

// MARK: - Liquid Glass 基础层
//
// ## 为什么单独一个文件
// 玻璃材质由 **LiquidGlassKit**（MIT，https://github.com/muhittincamdali/LiquidGlassKit）
// 提供，全仓**只有本文件 import 它**：
//   · iOS 26+：走 SwiftUI 原生 `glassEffect`（折射背后内容、响应按压、相邻玻璃可融合）；
//   · iOS 18–25：走库自带的回落路径 —— `Material` 模糊 + 色调叠层 + 边缘高光 + 阴影，
//     并在「减弱透明度」时改画不透明底、「增强对比度」时改用主色描边.
// 这样非 iOS 26 设备也有完整的玻璃观感，而不是退化成一块灰卡.
//
// 页面与组件**只调本文件这一层**，不直接碰 `glassSurface` / `glassEffect`：
// 万一将来换库或换实现，只需要改这一个文件.
//
// ## 硬规则（沿用 DesignSystem 文件头，永久生效）
// 1. 不做全宽深色实底 banner；深色品牌色只出现在紧凑的连续圆角图标块里.
// 2. 一律连续圆角（`RoundedCornerStyle.continuous`）.
// 3. 玻璃只做**容器材质**，不承载文字颜色；前景色仍走语义色 / `.primary` / `.secondary`.
// 4. 不使用棕色 / 褐色 / 驼色 / 土黄等 earthy 色调.
//
// ## 库 API 口径（读源码确认，勿凭 README 猜）
// · `glassSurface(_ material: GlassMaterial? = nil, in shape: GlassShape? = nil, interactive: Bool = false)`
// · `GlassMaterial`: `.clear` / `.frosted` / `.tinted(Color)` / `.dark`
// · `GlassShape`: `.roundedRectangle(cornerRadius:)` / `.capsule` / `.circle` / `.topRounded(_:)`
// · `GlassGroup(spacing:)` —— 原生路径下是 `GlassEffectContainer`，回落路径下直接透传
// · `glassTheme(_:)` / `glassRenderingMode(_:)` —— 整棵视图树的默认外观 / 强制回落
// 该库刻意避开 SwiftUI 自己的名字（`glassEffect` / `GlassEffectContainer` / `GlassButtonStyle`），
// 因此与 SwiftUI 同时 import 不会撞名.

/// 玻璃材质档位：本仓只用两档，避免页面各自发明第三档.
enum AppGlassKind {
    /// 标准磨砂玻璃（卡片 / 行 / 浮层）.
    case frosted
    /// 近透明玻璃（叠在已有玻璃上的次级层，避免两层玻璃糊成一片）.
    case clear
}

extension View {

    /// 玻璃容器（连续圆角矩形）.
    ///
    /// 用法：先做完布局（padding / frame），**最后**调本方法 —— 玻璃必须排在布局与视觉
    /// 修饰符之后，否则玻璃形状会跟着内容尺寸走而不是跟着容器走.
    ///
    /// - Parameters:
    ///   - cornerRadius: 连续圆角半径，默认 `AppRadius.card`.
    ///   - kind: 玻璃档位，默认 `.frosted`.
    ///   - tint: 给玻璃染一层模块色（建议传 `AppModule.xxx.tint`，不要传深色实底）.
    ///   - interactive: 仅用于**真正可点按**的元素（按钮 / 可点行）；静态内容传 false.
    func appGlassSurface(
        cornerRadius: CGFloat = AppRadius.card,
        kind: AppGlassKind = .frosted,
        tint: Color? = nil,
        interactive: Bool = false
    ) -> some View {
        glassSurface(
            AppGlass.material(kind: kind, tint: tint),
            in: .roundedRectangle(cornerRadius: cornerRadius),
            interactive: interactive
        )
    }

    /// 玻璃胶囊（chip / 小按钮 / 徽章）.
    func appGlassCapsule(
        kind: AppGlassKind = .frosted,
        tint: Color? = nil,
        interactive: Bool = false
    ) -> some View {
        glassSurface(
            AppGlass.material(kind: kind, tint: tint),
            in: .capsule,
            interactive: interactive
        )
    }

    /// 玻璃圆（图标底 / 头像 / 悬浮钮）.
    func appGlassCircle(
        kind: AppGlassKind = .frosted,
        tint: Color? = nil,
        interactive: Bool = false
    ) -> some View {
        glassSurface(
            AppGlass.material(kind: kind, tint: tint),
            in: .circle,
            interactive: interactive
        )
    }
}

/// 档位 + 色调 → 库材质.
enum AppGlass {
    static func material(kind: AppGlassKind, tint: Color?) -> GlassMaterial {
        if let tint { return .tinted(tint) }
        return kind == .clear ? .clear : .frosted
    }
}

/// 玻璃组：让同一组玻璃元素共享采样区（原生路径下相邻玻璃可融合 / 形变）.
///
/// `spacing` 应当与组内实际间距一致，系统据此判断两个玻璃形状是否要视觉融合.
struct AppGlassGroup<Content: View>: View {
    var spacing: CGFloat
    @ViewBuilder var content: () -> Content

    init(spacing: CGFloat = AppSpacing.row, @ViewBuilder content: @escaping () -> Content) {
        self.spacing = spacing
        self.content = content
    }

    var body: some View {
        GlassGroup(spacing: spacing) { content() }
    }
}

/// 玻璃按钮样式：次级 / 工具类动作走玻璃胶囊（跟手、有按压回弹）.
///
/// 与 `TintedButtonStyle` 的分工：
///   · `TintedButtonStyle` —— 页面主行动，仍是「半透明着色 + 发丝描边」（硬规则 3）；
///   · `AppGlassButtonStyle` —— 次级动作，走玻璃胶囊.
///
/// 按压反馈**不自搓**：`interactive: true` 让原生玻璃自己响应按压；回落路径没有按压态，
/// 这是可接受的（仓库守卫 L2 明确禁止在样式实现处之外直接读 `isPressed`）.
struct AppGlassButtonStyle: ButtonStyle {
    var tint: Color? = nil

    func makeBody(configuration: ButtonStyleConfiguration) -> some View {
        let color = tint ?? AppTheme.accent
        configuration.label
            .font(AppFont.subheadlineEmphasis)
            .foregroundStyle(color)
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .glassSurface(.tinted(color), in: .capsule, interactive: true)
    }
}

// MARK: - 页面底
//
// 玻璃需要「背后有东西」才好看：纯平页底上的玻璃只会退化成一整块灰卡。
// 所以页底给一层**极淡的冷色渐变**（明暗两套），给玻璃提供可折射的层次，
// 同时不做全宽深色实底（硬规则 1）.

extension AppTheme {
    /// 页面底：极淡冷色渐变（浅色 = 近白带一点蓝；深色 = 近黑带一点蓝）.
    static let pageBackground = LinearGradient(
        colors: [
            Color(UIColor { trait in
                trait.userInterfaceStyle == .dark
                    ? UIColor(red: 0x0B / 255, green: 0x0E / 255, blue: 0x14 / 255, alpha: 1)
                    : UIColor(red: 0xF7 / 255, green: 0xF9 / 255, blue: 0xFC / 255, alpha: 1)
            }),
            Color(UIColor { trait in
                trait.userInterfaceStyle == .dark
                    ? UIColor(red: 0x10 / 255, green: 0x14 / 255, blue: 0x1E / 255, alpha: 1)
                    : UIColor(red: 0xEC / 255, green: 0xF1 / 255, blue: 0xF9 / 255, alpha: 1)
            })
        ],
        startPoint: .top,
        endPoint: .bottom
    )
}

extension View {
    /// 统一页面底（玻璃页面的底色）.
    func appPageBackground() -> some View {
        background(AppTheme.pageBackground.ignoresSafeArea())
    }

    /// 列表 / 表单页统一外观：隐藏系统滚动底 + 铺玻璃页底 + 收紧分组间距.
    ///
    /// 只做**容器级**的事，不动行内容 —— 行内容仍由 `AppSettingsRow` / `AppNavRow`
    /// 等共享组件负责，这样 80+ 个列表页一次改完且不会互相踩.
    func appListPage() -> some View {
        self
            .scrollContentBackground(.hidden)
            .appPageBackground()
            .listSectionSpacing(AppSpacing.section)
    }
}
