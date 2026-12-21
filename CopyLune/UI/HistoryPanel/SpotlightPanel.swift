import SwiftUI

/// Keep one material surface for the floating panel; rows provide contrast, not more glass.
struct SpotlightPanel<Content: View>: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(AppPreferences.self) private var preferences
    @ViewBuilder var content: Content

    @Environment(\.panelColors) private var colors

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: SpotlightTheme.panelRadius, style: .continuous)
        let panel = content.padding(SpotlightTheme.panelPadding)
        if reduceTransparency || !preferences.useGlass {
            panel.background(colors.panel, in: shape)
                .overlay(shape.strokeBorder(SpotlightTheme.separator))
        } else if #available(macOS 26.0, *) {
            // 单独捕获窗口时没有桌面可供玻璃采样，给它一层接近透明的底色。
            let backdrop: Color = colorScheme == .dark ? .black : .white
            panel.background(colors.glassTint, in: shape).glassEffect(.regular, in: shape)
                .background(backdrop.opacity(0.01), in: shape)
        } else {
            panel.background(colors.glassTint, in: shape).background(.regularMaterial, in: shape)
                .overlay(shape.strokeBorder(SpotlightTheme.separator))
        }
    }
}
