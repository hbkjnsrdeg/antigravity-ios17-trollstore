import SwiftUI
import UIKit

struct WorkspaceFilesView: View {
    let sessionId: String
    let currentDir: String

    @Environment(AGYProtocolClient.self) private var apiClient
    @Environment(\.dismiss) private var dismiss

    @State private var entries: [RemoteFileEntry] = []
    @State private var isLoading = false
    @State private var errorMessage: String?

    init(sessionId: String, currentDir: String = "") {
        self.sessionId = sessionId
        self.currentDir = currentDir
    }

    var body: some View {
        Group {
            if isLoading {
                ProgressView("正在读取远程目录...")
            } else if let errorMessage {
                ContentUnavailableView {
                    Label("目录读取失败", systemImage: "folder.badge.questionmark")
                } description: {
                    Text(errorMessage)
                } actions: {
                    Button("重试") { Task { await loadEntries() } }
                        .buttonStyle(.borderedProminent)
                }
            } else if entries.isEmpty {
                ContentUnavailableView(
                    "空目录",
                    systemImage: "folder",
                    description: Text("该远程路径下暂无文件。")
                )
            } else {
                List(entries) { entry in
                    if entry.isDirectory {
                        NavigationLink {
                            WorkspaceFilesView(sessionId: sessionId, currentDir: entry.path)
                        } label: {
                            Label(entry.name, systemImage: "folder.fill")
                                .foregroundStyle(.primary)
                        }
                    } else {
                        NavigationLink {
                            RemoteFileViewer(sessionId: sessionId, entry: entry)
                        } label: {
                            HStack {
                                Label(entry.name, systemImage: "doc.text")
                                Spacer()
                                if let size = entry.sizeBytes {
                                    Text(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file))
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
                .listStyle(.insetGrouped)
            }
        }
        .navigationTitle(currentDir.isEmpty ? "远程文件树" : (currentDir as NSString).lastPathComponent)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if currentDir.isEmpty {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            ToolbarItem(placement: .primaryAction) {
                Button { Task { await loadEntries() } } label: {
                    Image(systemName: "arrow.clockwise")
                }
            }
        }
        .task { await loadEntries() }
    }

    private func loadEntries() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            let list = try await apiClient.fetchWorkspaceFiles(sessionId: sessionId, dirPath: currentDir)
            entries = list.sorted { lhs, rhs in
                if lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory }
                return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

private struct RemoteFileViewer: View {
    let sessionId: String
    let entry: RemoteFileEntry

    @Environment(AGYProtocolClient.self) private var apiClient
    @State private var content: String = ""
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var copied = false

    var body: some View {
        Group {
            if isLoading {
                ProgressView("正在加载文件内容...")
            } else if let errorMessage {
                ContentUnavailableView("无法读取文件", systemImage: "doc.badge.ellipsis", description: Text(errorMessage))
            } else {
                ScrollView([.vertical, .horizontal]) {
                    Text(content)
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding()
                }
            }
        }
        .navigationTitle(entry.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    UIPasteboard.general.string = content
                    copied = true
                } label: {
                    Image(systemName: copied ? "checkmark" : "doc.on.doc")
                }
            }
        }
        .task {
            isLoading = true
            defer { isLoading = false }
            do {
                content = try await apiClient.fetchFileContent(sessionId: sessionId, filePath: entry.path)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}
