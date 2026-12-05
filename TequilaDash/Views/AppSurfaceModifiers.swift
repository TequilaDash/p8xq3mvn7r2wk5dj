import SwiftUI

/// Step 3 批 8-B / 8-C：把「阴影」这类**分散的原始写法**收敛到 DesignSystem 已有的 token 上
/// （`AppShadow`）.
///
/// 为什么单开一个文件、不改 `DesignSystem.swift`：
/// `DesignSystem.swift` 是本批其它成员的写域，且本批做的是「调用点接 token」，
/// 不是改 token 本身.这里**只读引用** `AppShadow.card(_:)` / `AppShadow.raised(_:)`
/// 及其半径与偏移常量.
///
/// ## 胶囊玻璃已迁走
/// 本文件原先还有一个无参 `appGlassCapsule()`（`.ultraThinMaterial` + `Capsule`）.
/// 玻璃材质统一改由 `AppGlass.swift` 的 `appGlassCapsule(kind:tint:interactive:)` 提供
/// （底层是 LiquidGlassKit：iOS 26 走原生玻璃，旧系统走材质 + 色调 + 边缘高光 + 阴影），
/// 全仓只有一个实现，避免两个同名重载在无参调用时产生歧义.
extension View {
    /// 卡片投影（值语义 = `AppShadow.card`）.
    ///
    /// 浅色：黑 6% / 深色：黑 35%，radius 8 / y 2（判据见 `AppShadow` 定义处）.
    /// 起深色不再取 `.clear` —— 只靠 0.5pt 描边撑卡片边界观感偏平.
    /// 调用方须先取 `@Environment(\.colorScheme)` 再传入，视图才能在明暗切换时重算.
    func appCardShadow(_ colorScheme: ColorScheme) -> some View {
        shadow(color: AppShadow.card(colorScheme),
               radius: AppShadow.cardRadius,
               x: 0,
               y: AppShadow.cardY)
    }

    /// 浮层投影（值语义 = `AppShadow.raised`）：浅色黑 18% / 深色黑 55%，
    /// radius 12 / y 4.用于悬浮、拖拽中的元素（如底部临时提示条）.
    func appRaisedShadow(_ colorScheme: ColorScheme) -> some View {
        shadow(color: AppShadow.raised(colorScheme),
               radius: AppShadow.raisedRadius,
               x: 0,
               y: AppShadow.raisedY)
    }
}
