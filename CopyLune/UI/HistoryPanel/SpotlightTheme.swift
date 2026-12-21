import SwiftUI

/// 所有尺寸/颜色集中在这里，改外观只动这个文件。
enum SpotlightTheme {
    // 尺寸
    static let panelRadius: CGFloat = 26
    static let panelPadding: CGFloat = 12
    static let rowHeight: CGFloat = 58
    static let rowRadius: CGFloat = 14
    static let iconSize: CGFloat = 38
    static let chipHeight: CGFloat = 30
    static let chipRadius: CGFloat = 10

    // 颜色
    static let rowHover = Color.primary.opacity(0.07)
    static let chipFill = Color.primary.opacity(0.055)
    static let separator = Color(nsColor: .separatorColor)

    // 字体
    static let searchFont = Font.system(size: 22, weight: .regular)
    static let titleFont = Font.system(size: 14, weight: .semibold)
    static let subtitleFont = Font.system(size: 12)
    static let chipFont = Font.system(size: 12, weight: .medium)
}

/// Resolve once per panel appearance. Never put theme-specific colors in the preview cache.
struct PanelColors {
    var panel = Color(nsColor: .windowBackgroundColor)
    var reading = Color(nsColor: .textBackgroundColor)
    var ink = Color.primary
    var secondary = Color.secondary
    var accent = Color.accentColor
    var buttonFill = Color.accentColor
    var onAccent = Color.white
    var favorite = Color(nsColor: .systemOrange)
    var border = Color.primary.opacity(0.12)
    var glassTint = Color.clear
    var rowSelected: Color { accent.opacity(0.20) }
    var chipSelected: Color { accent.opacity(0.22) }

    init(_ palette: PanelPalette = .system, scheme: ColorScheme = .light, contrast: ColorSchemeContrast = .standard) {
        if contrast == .increased {
            border = .primary.opacity(0.5)
            secondary = .primary
            return
        }
        guard palette == .moonlight else { return }
        func adaptive(_ light: Int, _ dark: Int) -> Color {
            let rgb = scheme == .dark ? dark : light
            return Color(.sRGB, red: Double(rgb >> 16) / 255,
                         green: Double((rgb >> 8) & 255) / 255, blue: Double(rgb & 255) / 255)
        }
        panel = adaptive(0xEFF1F5, 0x303239)
        reading = adaptive(0xFCFCFE, 0x24262C)
        ink = adaptive(0x1E232B, 0xF5F6F9)
        secondary = adaptive(0x58616F, 0xB8C0CD)
        accent = adaptive(0x2877E6, 0x5B9DFF)
        buttonFill = adaptive(0x1F65CB, 0x75AEFF)
        onAccent = adaptive(0xFFFFFF, 0x101D31)
        favorite = adaptive(0xA5630B, 0xFFC968)
        glassTint = panel.opacity(0.22)
    }
}

extension EnvironmentValues {
    @Entry var panelColors = PanelColors()
}
