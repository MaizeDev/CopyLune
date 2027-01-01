import SwiftUI

struct FilePrompt: Identifiable {
    let id = UUID()
    let row: HistoryRow
    let uncertain: Bool

    func others(in rows: [HistoryRow]) -> Int {
        rows.count - (rows.contains(where: { $0.id == row.id }) ? 1 : 0)
    }
}

struct FileCleanupDialog: View {
    let prompt: FilePrompt
    let panel: HistoryPanelViewState
    let cleanup: InvalidCleanup
    @State private var ready = false
    @State private var confirmation: [HistoryRow] = []
    @State private var confirmSingle = false

    private var row: HistoryRow { prompt.row }
    private var others: Int { prompt.others(in: cleanup.candidates) }
    private var checking: Bool { !ready || cleanup.checking }
    private var name: String {
        let first = row.fileURL?.lastPathComponent ?? "文件记录"
        return row.fileURLs.count > 1 ? "\(first) 等 \(row.fileURLs.count) 个文件" : first
    }

    var body: some View {
        ZStack {
            Color.black.opacity(0.24).contentShape(Rectangle()).onTapGesture {}
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top, spacing: 14) {
                    Image(systemName: prompt.uncertain ? "questionmark.folder" : "exclamationmark.triangle.fill")
                        .font(.system(size: 29)).foregroundStyle(.orange).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(title).font(.headline)
                        Text(name).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                            .help(row.fileURL?.path ?? name)
                        Text(explanation).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                if !prompt.uncertain && confirmation.isEmpty {
                    Divider()
                    if checking {
                        HStack { ProgressView().controlSize(.small); Text("正在检查其他记录…") }
                    } else {
                        Text(others == 0 ? "没有其他可清理的失效记录。" : "除此之外，还有 \(others) 条失效记录可清理。")
                    }
                }
                HStack {
                    Button("取消", action: panel.dismissPrompt).keyboardShortcut(.defaultAction)
                    Spacer()
                    if cleanup.deleting {
                        ProgressView().controlSize(.small)
                    } else if prompt.uncertain {
                        Button("重新检查") {
                            panel.dismissPrompt()
                            panel.inspectFile(row, explicit: true)
                        }
                    } else if !confirmation.isEmpty {
                        Button(confirmSingle ? "确认清除" : "清理 \(confirmation.count) 条", role: .destructive) {
                            remove(confirmation, single: confirmSingle)
                        }
                    } else {
                        Button(row.isProtected ? "清除这条…" : "清除这条", role: .destructive) {
                            if row.isProtected { confirmSingle = true; confirmation = [row] }
                            else { remove([row], single: true) }
                        }
                        if !checking && others > 0 {
                            Button(row.isProtected ? "清理其他 \(others) 条…" : "清理全部 \(cleanup.candidates.count) 条…",
                                   role: .destructive) { confirmation = cleanup.candidates }
                        }
                    }
                }
            }
            .padding(22).frame(maxWidth: 422)
            .background(.regularMaterial, in: .rect(cornerRadius: 18))
            .overlay { RoundedRectangle(cornerRadius: 18).stroke(.separator, lineWidth: 0.5) }
            .shadow(color: .black.opacity(0.22), radius: 22, y: 8)
            .padding(.horizontal, 16)
        }
        .onChange(of: cleanup.candidates) {
            if ready && !row.isProtected && !cleanup.deleting && !cleanup.candidates.contains(row) {
                panel.dismissPrompt()
                panel.showNotice("记录状态已变化，请重新检查。")
            }
        }
        .task {
            guard !prompt.uncertain else { return }
            await cleanup.refresh()
            guard !Task.isCancelled, panel.filePrompt?.id == prompt.id else { return }
            if !row.isProtected && !cleanup.candidates.contains(row) {
                panel.dismissPrompt()
                panel.showNotice("当前记录已恢复或暂时无法确认，已保留。")
                return
            }
            ready = true
        }
    }

    private var title: String {
        if prompt.uncertain { return "暂时无法确认文件状态" }
        if confirmSingle { return "清除这条受保护的记录？" }
        if !confirmation.isEmpty { return "清理 \(confirmation.count) 条失效记录？" }
        return row.fileURLs.count > 1 ? "找不到这组文件" : "找不到这份文件"
    }

    private var explanation: String {
        if prompt.uncertain { return "请检查磁盘连接和访问权限，或等待副本保存完成。记录会保留。" }
        if confirmSingle { return "这条记录已固定或收藏。清除后可在浮窗中短暂撤销。" }
        if !confirmation.isEmpty { return "清理范围包括当前筛选以外的普通记录，无法撤销。固定和收藏的记录会保留。" }
        return "原路径下找不到文件，历史中也没有副本。" + (row.isProtected
            ? "这条记录已固定或收藏，批量清理会保留它。" : "只移除历史记录，固定和收藏的记录会保留。")
    }

    private func remove(_ rows: [HistoryRow], single: Bool) {
        Task {
            guard panel.filePrompt?.id == prompt.id, !cleanup.deleting else { return }
            let snapshot = await cleanup.remove(rows, single: single) { panel.filePrompt?.id == prompt.id }
            guard panel.filePrompt?.id == prompt.id else { return }
            panel.dismissPrompt()
            if let snapshot { panel.offerUndo(for: snapshot) }
            else if let message = cleanup.message { panel.showNotice(message) }
        }
    }
}
