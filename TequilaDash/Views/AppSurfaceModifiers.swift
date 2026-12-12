import SwiftUI

/// Step 3 批 8-B / 8-C：把「阴影」与「胶囊毛玻璃」这两类**分散的原始写法**
/// 收敛到 DesignSystem 已有的 token 上（AppShadow / 与 appGlass 同源的 material）.
///
/// 为什么单开一个文件、不改 `DesignSystem.swift`：
/// `DesignSystem.swift` 是本批其它成员的写域，且本批做的是「调用点接 token」，
/// 不是改 token 本身.这里**只读引用** `AppShadow.card(_:)` / `AppShadow.raised(_:)`
/// 及其半径与偏移常量，`DesignSystem.swift` 一行未动.
///
/// 为什么 `appGlassCapsule()` 不复用 `appGlass(radius:)`：
/// `AppGlassBackground.body` 的形状**硬编码**为
/// `RoundedRectangle(cornerRadius:style:.continuous)`，传不进 `Capsule`.
/// 故按「方案 β」另给一个 Capsule 形状的毛玻璃口：材质仍取 `.ultraThinMaterial`
/// （与 `appGlass` 同源），不新造第二套材质语言.
///
/// 只新增 `View` extension 方法，**不新增顶层类型、不改既有函数签名**
/// （本机只有 `swiftc -parse`，查不出类型错 / 缺 return / 跨结构体引用成员）.
extension View {
    /// 卡片投影（**双层**：接触层 `AppShadow.card` + 环境层 `AppShadow.cardAmbient`）.
    ///
    /// 浅色黑 6% + 7% / 深色黑 45% + 50%；接触层 radius 2.5 y 1、环境层 radius 16 y 8.
    /// 两层连续 `.shadow()` 叠加：近层压出清晰边界，远层把卡片整个托起来.
    /// 只留一层会走向两个极端 —— 小半径像贴纸、大半径糊成一团灰（判据见 `AppShadow` 定义处）.
    /// 调用方须先取 `@Environment(\.colorScheme)` 再传入，视图才能在明暗切换时重算.
    func appCardShadow(_ colorScheme: ColorScheme) -> some View {
        self
            .shadow(color: AppShadow.card(colorScheme),
                    radius: AppShadow.cardRadius,
                    x: 0,
                    y: AppShadow.cardY)
            .shadow(color: AppShadow.cardAmbient(colorScheme),
                    radius: AppShadow.cardAmbientRadius,
                    x: 0,
                    y: AppShadow.cardAmbientY)
    }

    /// 浮层投影（**双层**：接触层 `AppShadow.raised` + 环境层 `AppShadow.raisedAmbient`）：
    /// 浅色黑 10% + 12% / 深色黑 55% + 60%，半径 3/22、偏移 y 2/12.
    /// 用于悬浮、拖拽中的元素（如底部临时提示条）.
    func appRaisedShadow(_ colorScheme: ColorScheme) -> some View {
        self
            .shadow(color: AppShadow.raised(colorScheme),
                    radius: AppShadow.raisedRadius,
                    x: 0,
                    y: AppShadow.raisedY)
            .shadow(color: AppShadow.raisedAmbient(colorScheme),
                    radius: AppShadow.raisedAmbientRadius,
                    x: 0,
                    y: AppShadow.raisedAmbientY)
    }

    /// `Capsule` 形状的毛玻璃底：与 `appGlass(radius:)` 同材质（`.ultraThinMaterial`），
    /// 只有形状不同 —— 承载胶囊形浮层（toast / 底部提示条）.
    ///
    /// 用法：`.appGlassCapsule()`；需要描边时在调用点自行
    /// `.overlay(Capsule().stroke(...))`（与本口同源，本口不代管描边）.
    func appGlassCapsule() -> some View {
        background(.ultraThinMaterial, in: Capsule())
    }
}
