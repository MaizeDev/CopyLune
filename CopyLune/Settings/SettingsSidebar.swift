import SwiftUI

enum SettingsPage: String, CaseIterable, Identifiable {
    case general = "通用"
    case theme = "主题"
    case shortcuts = "快捷键"
    case history = "历史记录"
    case cleanup = "清理"
    case files = "文件与图片"
    case privacy = "隐私与权限"
    case about = "关于"

    var id: Self { self }
    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .theme: "paintpalette"
        case .shortcuts: "command"
        case .history: "clock.arrow.circlepath"
        case .cleanup: "trash"
        case .files: "photo.on.rectangle"
        case .privacy: "hand.raised"
        case .about: "info.circle"
        }
    }

    var iconColor: Color {
        switch self {
        case .general: .gray
        case .theme: .teal
        case .shortcuts: .purple
        case .history: .blue
        case .cleanup: .orange
        case .files: .cyan
        case .privacy: .green
        case .about: .indigo
        }
    }
}

@Observable @MainActor
final class SettingsNavigation {
    var page: SettingsPage = .general
}

struct SettingsSidebar: View {
    @Binding var selection: SettingsPage
    @FocusState private var focusedPage: SettingsPage?

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            group("使用体验", [.general, .theme, .shortcuts])
            group("数据管理", [.history, .cleanup, .files])
            group("应用", [.privacy, .about])
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.top, 22)
        .frame(width: 182)
        .background(.regularMaterial)
        .onChange(of: selection) { focusedPage = selection }
    }

    private func group(_ title: String, _ pages: [SettingsPage]) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.callout.weight(.medium)).foregroundStyle(.secondary)
                .padding(.leading, 10).padding(.bottom, 4)
            ForEach(pages) { page in
                let isSelected = selection == page
                Button {
                    selection = page
                    focusedPage = page
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: page.symbol)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.white)
                            .frame(width: 20, height: 20)
                            .background(page.iconColor.gradient, in: .rect(cornerRadius: 5))
                            .shadow(color: .black.opacity(0.18), radius: 1, y: 1)
                        Text(page.rawValue)
                            .fontWeight(isSelected ? .medium : .regular)
                            .foregroundStyle(isSelected ? Color.white : Color.primary)
                    }
                    .padding(.horizontal, 10)
                    .frame(maxWidth: .infinity, minHeight: 33, alignment: .leading)
                    .background(isSelected ? Color.blue : Color.clear, in: .rect(cornerRadius: 7))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focused($focusedPage, equals: page)
                .focusEffectDisabled()
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
    }
}
