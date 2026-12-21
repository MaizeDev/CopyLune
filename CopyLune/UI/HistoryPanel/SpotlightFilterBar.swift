import SwiftUI

struct SpotlightFilterBar: View {
    let panel: HistoryPanelViewState
    private static let types: [HistoryPanelTypeFilter] = [.text, .image, .link, .file, .app]

    @Environment(\.panelColors) private var colors

    var body: some View {
        let favorites = panel.selectedSection == .favorites
        HStack(spacing: 8) {
            category(.all, selected: !favorites && panel.selectedTypeFilter == .all)
            chip(HistoryPanelSection.favorites.title, symbol: favorites ? "star.fill" : "star",
                 selected: favorites, action: panel.toggleFavorites)
                .help(favorites ? "取消收藏筛选" : "只看收藏，可与其他分类组合")
            ForEach(Self.types) { type in
                category(type, selected: panel.selectedTypeFilter == type)
            }
        }
        .padding(.vertical, 8)
    }

    private func category(_ type: HistoryPanelTypeFilter, selected: Bool) -> some View {
        chip(type.title, symbol: type.symbol, selected: selected) { panel.selectCategory(type) }
    }

    private func chip(_ title: String, symbol: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: symbol)
                Text(title).lineLimit(1)
            }
            .font(SpotlightTheme.chipFont)
            .foregroundStyle(selected ? colors.ink : colors.secondary)
            .frame(maxWidth: .infinity)
            .frame(height: SpotlightTheme.chipHeight)
            .background(selected ? colors.chipSelected : SpotlightTheme.chipFill,
                        in: RoundedRectangle(cornerRadius: SpotlightTheme.chipRadius, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
