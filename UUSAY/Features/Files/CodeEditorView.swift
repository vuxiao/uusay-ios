import SwiftUI
import UIKit

public struct CodeEditorView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme

    let filePath: String

    @State private var content = ""
    @State private var originalContent = ""
    @State private var sha256 = ""
    @State private var modeOctal = ""
    @State private var fileSize: UInt64 = 0
    @State private var isWritable = true
    @State private var isBinary = false
    @State private var imageData: Data?
    @State private var isLoading = true
    @State private var isSaving = false
    @State private var errorMessage: String?
    @State private var showConflictAlert = false
    @State private var showDeleteConfirm = false
    @State private var exportURL: URL?

    public init(filePath: String) {
        self.filePath = filePath
    }

    private var isDirty: Bool { content != originalContent }

    private var lineCount: Int {
        content.isEmpty ? 1 : content.components(separatedBy: "\n").count
    }

    private var fileName: String {
        (filePath as NSString).lastPathComponent
    }

    private var isImageFile: Bool {
        let ext = (fileName as NSString).pathExtension.lowercased()
        return ["png", "jpg", "jpeg", "gif", "webp", "heic", "bmp"].contains(ext)
    }

    public var body: some View {
        ZStack(alignment: .top) {
            UUSAYTheme.surfaceBackground(scheme)
                .ignoresSafeArea()

            VStack(spacing: 0) {
                Group {
                    if isLoading {
                        Spacer()
                        ProgressView("读取文件中...")
                        Spacer()
                    } else if let errorMessage {
                        Spacer()
                        ContentUnavailableView("无法打开文件", systemImage: "exclamationmark.triangle", description: Text(errorMessage))
                        Spacer()
                    } else if let imageData, let uiImg = UIImage(data: imageData) {
                        ScrollView([.horizontal, .vertical]) {
                            Image(uiImage: uiImg)
                                .resizable()
                                .scaledToFit()
                                .padding()
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if isBinary {
                        Spacer()
                        ContentUnavailableView("二进制文件", systemImage: "doc.zipper", description: Text("该文件不支持文本编辑，你可以导出保存到手机。"))
                        Spacer()
                    } else {
                        TextEditor(text: $content)
                            .font(.system(size: 13.5 * store.prefs.textScale, design: .monospaced))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .disabled(!isWritable)
                            .padding(.horizontal, 10)
                            .padding(.top, 4)
                            .scrollContentBackground(.hidden)
                    }
                }

                Rectangle()
                    .fill(UUSAYTheme.hairline(scheme))
                    .frame(height: 0.6)

                HStack(spacing: 10) {
                    if isDirty {
                        Circle().fill(Color.orange).frame(width: 7, height: 7)
                    }
                    Text(filePath)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    if !isBinary && imageData == nil {
                        Text("\(lineCount) 行 · \(modeOctal)")
                            .font(.caption2.monospaced())
                            .foregroundStyle(.tertiary)
                    } else {
                        Text(ByteFormatter.format(fileSize))
                            .font(.caption2.monospaced())
                            .foregroundStyle(.tertiary)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 9)
                .background(UUSAYTheme.surfaceBackground(scheme))
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                UUSAYUnifiedHeaderBar(title: isDirty ? "\(fileName) •" : fileName, leadingMode: .back) {
                HStack(spacing: 4) {
                    if let exportURL {
                        ShareLink(item: exportURL) {
                            Image(systemName: "square.and.arrow.up")
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(.primary)
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .accessibilityLabel("分享文件")
                    }

                    Menu {
                        if !isBinary && imageData == nil {
                            Button {
                                writeTempExport(data: content.data(using: .utf8) ?? Data())
                                store.showToast("已准备导出文件")
                            } label: {
                                Label("准备导出分享", systemImage: "square.and.arrow.up")
                            }
                        }
                        Button {
                            store.prefs.codeWrapLines.toggle()
                        } label: {
                            Label(store.prefs.codeWrapLines ? "代码块关闭自动换行" : "代码块开启自动换行", systemImage: "text.word.spacing")
                        }
                        if isWritable {
                            Divider()
                            Button(role: .destructive) {
                                showDeleteConfirm = true
                            } label: {
                                Label("删除文件", systemImage: "trash")
                            }
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(.primary)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }

                    if !isBinary && imageData == nil && isWritable {
                        Button {
                            Task { await save(force: false) }
                        } label: {
                            if isSaving {
                                ProgressView().controlSize(.small).frame(width: 44, height: 44)
                            } else {
                                Text("保存")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(isDirty ? .primary : .tertiary)
                                    .padding(.horizontal, 10)
                                    .frame(minWidth: 44, minHeight: 44)
                                    .contentShape(Rectangle())
                            }
                        }
                        .buttonStyle(.plain)
                        .disabled(!isDirty || isSaving)
                    }
                }
                .padding(.horizontal, 2)
                .uusayGlassCapsule(interactive: true)
                }
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .alert("检测到内容冲突", isPresented: $showConflictAlert) {
            Button("取消", role: .cancel) {}
            Button("重新加载") { Task { await load() } }
            Button("强制覆盖", role: .destructive) { Task { await save(force: true) } }
        } message: {
            Text("该文件在你编辑期间已被其他操作修改。要丢弃本地修改重新加载，还是强制覆盖写入？")
        }
        .confirmationDialog("确认删除 \(fileName)？", isPresented: $showDeleteConfirm, titleVisibility: .visible) {
            Button("删除文件", role: .destructive) {
                Task { await deleteNow() }
            }
            Button("取消", role: .cancel) {}
        }
        .task { await load() }
    }

    private func load() async {
        guard let api = store.api else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        if isImageFile {
            do {
                let data = try await api.downloadFile(path: filePath)
                imageData = data
                fileSize = UInt64(data.count)
                writeTempExport(data: data)
            } catch {
                errorMessage = error.localizedDescription
            }
            return
        }

        do {
            let resp = try await api.readFile(path: filePath)
            content = resp.content
            originalContent = resp.content
            sha256 = resp.sha256
            modeOctal = resp.modeOctal
            fileSize = resp.size
            isWritable = resp.writable
            isBinary = resp.isBinary
            if resp.isBinary {
                if let raw = try? await api.downloadFile(path: filePath) {
                    writeTempExport(data: raw)
                }
            } else {
                writeTempExport(data: resp.content.data(using: .utf8) ?? Data())
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func save(force: Bool) async {
        guard let api = store.api else { return }
        isSaving = true
        defer { isSaving = false }
        // 保存期间编辑器仍可继续输入：提交与落盘对应的是发起保存那一刻的文本快照，
        // 写成功只把这份快照记为「已保存基线」，保存途中新敲的字仍保持未保存（脏）状态。
        let snapshot = content
        do {
            let res = try await api.writeFile(
                path: filePath,
                content: snapshot,
                expectedSHA256: force ? nil : sha256,
                force: force
            )
            originalContent = snapshot
            if let newSha = res.sha256 { sha256 = newSha }
            HapticsEngine.replyDone(store.prefs)
            store.showToast("已保存 \(fileName)")
        } catch APIError.conflict {
            showConflictAlert = true
        } catch {
            store.showToast(error.localizedDescription, isError: true)
        }
    }

    private func deleteNow() async {
        guard let api = store.api else { return }
        do {
            try await api.deleteFile(path: filePath)
            store.showToast("已删除 \(fileName)")
            dismiss()
        } catch {
            store.showToast(error.localizedDescription, isError: true)
        }
    }

    /// 用路径的稳定 FNV-1a 哈希做前缀：不同目录下的同名文件（如两个 README.md）
    /// 导出到临时目录时不会互相覆盖。
    private var exportFileName: String {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in filePath.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100000001b3
        }
        return String(format: "%016llx", hash) + "-" + fileName
    }

    private func writeTempExport(data: Data) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("uusay-export", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let tmp = dir.appendingPathComponent(exportFileName)
        if (try? data.write(to: tmp, options: .atomic)) != nil {
            exportURL = tmp
        }
    }
}
