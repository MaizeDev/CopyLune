//
//  SearchBar.swift
//  CopyLune
//

import SwiftUI

struct SearchBar: View {
    @Environment(\.panelColors) private var colors

    @Binding
    var text: String

    let focusRequest: Int
    let searchingApps: Bool

    @FocusState
    private var isFocused: Bool

    var body: some View {
        VStack(spacing: HistoryPanelLayout.searchBottomGap) {
            HStack(spacing: 12) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 20, weight: .regular))
                    .foregroundStyle(colors.secondary)

                TextField(
                    "",
                    text: $text,
                    prompt: Text(searchingApps ? "搜索应用" : "搜索剪贴板历史")
                        .foregroundStyle(colors.secondary)
                )
                .textFieldStyle(.plain)
                .focused($isFocused)
                .font(SpotlightTheme.searchFont)

                if !text.isEmpty {
                    Button {
                        text = ""
                        isFocused = true
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .frame(width: HistoryPanelLayout.clearButtonSize, height: HistoryPanelLayout.clearButtonSize)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("清除搜索")
                    .foregroundStyle(colors.secondary)
                    .buttonStyle(.plain)
                    .help("清除搜索")
                }
            }
            .padding(.horizontal, HistoryPanelLayout.searchInset)
            .frame(height: HistoryPanelLayout.searchHeight)

            Rectangle()
                .fill(SpotlightTheme.separator)
                .frame(height: 1)
        }
        .onAppear {
            isFocused = true
        }
        .onChange(of: focusRequest) {
            isFocused = true
        }
    }
}
