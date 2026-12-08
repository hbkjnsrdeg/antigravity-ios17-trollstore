import SwiftUI

struct DiffInspectorView: View {
    let sessionId: String

    @Environment(AGYProtocolClient.self) private var apiClient
    @Environment(\.dismiss) private var dismiss

    @State private var diffs: [FileDiffItem] = []
    @State private var isLoading = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Group {
                if isLoading {
                    ProgressView("正在拉取远程 Git Diff...")
                } else if let errorMessage {
                    ContentUnavailableView {
                        Label("拉取失败", systemImage: "exclamationmark.triangle")
                    } description: {
                        Text(errorMessage)
                    } actions: {
                        Button("重试") { Task { await loadDiffs() } }
                            .buttonStyle(.borderedProminent)
                    }
                } else if diffs.isEmpty {
                    ContentUnavailableView(
                        "暂无未提交变更",
                        systemImage: "checkmark.seal",
                        description: Text("当前远程工作区没有检测到代码 Diff。")
                    )
                } else {
                    List(diffs) { item in
                        DisclosureGroup {
                            ScrollView(.horizontal, showsIndicators: true) {
                                VStack(alignment: .leading, spacing: 2) {
                                    ForEach(Array(item.patch.components(separatedBy: "\n").enumerated()), id: \.offset) { _, line in
                                        Text(line.isEmpty ? " " : line)
                                            .font(.system(.caption2, design: .monospaced))
                                            .foregroundStyle(diffColor(line))
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                            .padding(.horizontal, 4)
                                            .background(diffBackground(line))
                                    }
                                }
                            }
                            .padding(.vertical, 4)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.path)
                                    .font(.system(.subheadline, design: .monospaced))
                                    .lineLimit(1)
                                HStack(spacing: 8) {
                                    Text(item.status.uppercased())
                                        .font(.caption2.bold())
                                        .foregroundStyle(.blue)
                                    Text("+\(item.additions)")
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.green)
                                    Text("-\(item.deletions)")
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.red)
                                }
                            }
                        }
                    }
                    .listStyle(.insetGrouped)
                }
            }
            .navigationTitle("代码变更 (Git Diff)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button { Task { await loadDiffs() } } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                }
            }
            .task { await loadDiffs() }
        }
    }

    private func loadDiffs() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            diffs = try await apiClient.fetchDiffs(sessionId: sessionId)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func diffColor(_ line: String) -> Color {
        if line.hasPrefix("+") && !line.hasPrefix("+++") { return .green }
        if line.hasPrefix("-") && !line.hasPrefix("---") { return .red }
        if line.hasPrefix("@@") { return .blue }
        return .primary
    }

    private func diffBackground(_ line: String) -> Color {
        if line.hasPrefix("+") && !line.hasPrefix("+++") { return .green.opacity(0.1) }
        if line.hasPrefix("-") && !line.hasPrefix("---") { return .red.opacity(0.1) }
        return .clear
    }
}
