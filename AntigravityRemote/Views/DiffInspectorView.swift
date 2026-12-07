import SwiftUI

struct DiffInspectorView: View {
    let sessionId: String

    @EnvironmentObject private var apiClient: AntigravityAPIClient
    @Environment(\.presentationMode) private var presentationMode

    @State private var diffs: [FileDiffItem] = []
    @State private var isLoading = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationView {
            Group {
                if isLoading {
                    ProgressView("正在拉取代码变更...")
                } else if let errorMessage = errorMessage {
                    VStack(spacing: 12) {
                        Image(systemName: "exclamationmark.triangle")
                            .font(.largeTitle)
                            .foregroundColor(.orange)
                        Text(errorMessage)
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal)
                        Button("重试") {
                            Task { await loadDiffs() }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                } else if diffs.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "checkmark.seal")
                            .font(.largeTitle)
                            .foregroundColor(.green)
                        Text("当前会话暂无未提交代码变更")
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                    }
                } else {
                    List(diffs) { item in
                        DisclosureGroup {
                            ScrollView(.horizontal, showsIndicators: true) {
                                VStack(alignment: .leading, spacing: 2) {
                                    ForEach(Array(item.patch.components(separatedBy: "\n").enumerated()), id: \.offset) { _, line in
                                        Text(line.isEmpty ? " " : line)
                                            .font(.system(.caption2, design: .monospaced))
                                            .foregroundColor(diffLineColor(line))
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                            .padding(.horizontal, 4)
                                            .background(diffLineBackground(line))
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
                                        .font(.caption2.weight(.bold))
                                        .foregroundColor(.blue)
                                    Text("+\(item.additions)")
                                        .font(.caption2.monospacedDigit())
                                        .foregroundColor(.green)
                                    Text("-\(item.deletions)")
                                        .font(.caption2.monospacedDigit())
                                        .foregroundColor(.red)
                                }
                            }
                        }
                    }
                    .listStyle(InsetGroupedListStyle())
                }
            }
            .navigationTitle("代码变更 (Git Diff)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("关闭") {
                        presentationMode.wrappedValue.dismiss()
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        Task { await loadDiffs() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                }
            }
            .onAppear {
                Task { await loadDiffs() }
            }
        }
        .navigationViewStyle(.stack)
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

    private func diffLineColor(_ line: String) -> Color {
        if line.hasPrefix("+") && !line.hasPrefix("+++") { return .green }
        if line.hasPrefix("-") && !line.hasPrefix("---") { return .red }
        if line.hasPrefix("@@") { return .blue }
        return .primary
    }

    private func diffLineBackground(_ line: String) -> Color {
        if line.hasPrefix("+") && !line.hasPrefix("+++") { return Color.green.opacity(0.1) }
        if line.hasPrefix("-") && !line.hasPrefix("---") { return Color.red.opacity(0.1) }
        return .clear
    }
}
