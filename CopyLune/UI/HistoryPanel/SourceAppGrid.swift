import SwiftUI

struct SourceApp: Identifiable {
    let id: String
    let name: String
    let count: Int

    static func grouped(_ rows: [HistoryRow], query: String = "") -> [Self] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return Dictionary(grouping: rows, by: \.sourceBundleID).compactMap { id, rows -> Self? in
            let name = rows.lazy.map(\.sourceAppName).first { !$0.isEmpty } ?? (id.isEmpty ? "未知来源" : id)
            guard term.isEmpty || name.localizedCaseInsensitiveContains(term)
                    || id.localizedCaseInsensitiveContains(term) else { return nil }
            return SourceApp(id: id, name: name, count: rows.count)
        }.sorted {
            let order = $0.name.localizedStandardCompare($1.name)
            return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
        }
    }

    var icon: NSImage { HistoryPreviewCache.shared.sourceIcon(bundleID: id, fallbackDescription: name) }
}

struct SourceAppGrid: View {
    @Environment(HistoryPanelViewState.self) private var panel
    @Environment(HistoryStore.self) private var store
    @State private var selection: String?
    @State private var hovered: String?
    static let columnCount = 5

    @Environment(\.panelColors) private var colors

    var body: some View {
        let apps = SourceApp.grouped(panel.selectedSection.rows(in: store.rows), query: panel.searchText)
        ScrollViewReader { proxy in
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: Self.columnCount), spacing: 12) {
                    ForEach(apps) { app in
                        Button { panel.openApp(app.id) } label: {
                            VStack(spacing: 4) {
                                Image(nsImage: app.icon).resizable().scaledToFit().frame(width: 64, height: 64)
                                Text(app.name).font(.body.weight(.medium)).lineLimit(1).truncationMode(.middle)
                                Text("\(app.count) 条").font(.caption).foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity).padding(.vertical, 9)
                            .background(selection == app.id ? colors.rowSelected : hovered == app.id ? SpotlightTheme.rowHover : .clear,
                                        in: RoundedRectangle(cornerRadius: 16))
                            .contentShape(Rectangle())
                        }
                        .id(app.id).buttonStyle(.plain).help(app.name)
                        .onHover { hovered = $0 ? app.id : nil }
                        .accessibilityAddTraits(selection == app.id ? .isSelected : [])
                    }
                }.padding(12)
            }
            .modifier(PanelScrollIndicator())
            .overlay {
                if apps.isEmpty { ContentUnavailableView("没有匹配的应用", systemImage: "square.grid.2x2") }
            }
            .onChange(of: panel.selectedSection) { selection = nil }
            .onChange(of: panel.searchText) {
                selection = nil
                if let first = apps.first { proxy.scrollTo(first.id, anchor: .top) }
            }
            .onChange(of: panel.commandRequest) {
                guard !apps.isEmpty, let command = panel.commandRequest?.command else { return }
                switch command {
                case .moveSelection(let step):
                    let current = apps.firstIndex { $0.id == selection }
                    let next = current.map { min(max($0 + step, 0), apps.count - 1) } ?? 0
                    selection = apps[next].id
                    proxy.scrollTo(apps[next].id)
                case .selectItem(let index) where apps.indices.contains(index): panel.openApp(apps[index].id)
                case .chooseSelection:
                    if let app = apps.first(where: { $0.id == selection }) {
                        panel.openApp(app.id)
                    } else if !panel.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        panel.openApp(apps[0].id)
                    }
                default: break
                }
            }
        }
    }
}
