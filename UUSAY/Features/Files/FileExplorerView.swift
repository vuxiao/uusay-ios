import SwiftUI
import UniformTypeIdentifiers

public struct FileExplorerView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.colorScheme) private var scheme

    let initialPath: String

    @State private var currentPath: String
    @State private var parentPath: String = "/"
    @State private var entries: [FsEntry] = []
    @State private var filterText = ""
    @State private var pathInput = ""
    @State private var backStack: [String] = []
    @State private var forwardStack: [String] = []
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var showUploadImporter = false
    @State private var showNewItemAlert = false
    @State private var newItemIsFolder = true
    @State private var newItemName = ""
    @State private var showBackupsSheet = false

    public init(initialPath: String = "/root") {
        self.initialPath = initialPath
        self._currentPath = State(initialValue: initialPath)
        self._pathInput = State(initialValue: initialPath)
    }

    private var filteredEntries: [FsEntry] {
        let q = filterText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let sorted = entries.sorted { a, b in
            if a.isDir != b.isDir { return a.isDir }
            return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        }
        guard !q.isEmpty else { return sorted }
        return sorted.filter { $0.name.lowercased().contains(q) }
    }

    public var body: some View {
        VStack(spacing: 0) {
            // Editable / Pasteable Path Bar + Back/Forward + Up
            HStack(spacing: 6) {
                Button {
                    goBack()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 14, weight: .semibold))
                        .frame(width: 32, height: 32)
                }
                .disabled(backStack.isEmpty)

                Button {
                    goForward()
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 14, weight: .semibold))
                        .frame(width: 32, height: 32)
                }
                .disabled(forwardStack.isEmpty)

                Button {
                    if currentPath != parentPath {
                        navigate(to: parentPath)
                    }
                } label: {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 13, weight: .semibold))
                        .frame(width: 32, height: 32)
                }
                .disabled(currentPath == "/")

                TextField("输入或粘贴路径跳转", text: $pathInput)
                    .font(.system(size: 13, design: .monospaced))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.go)
                    .onSubmit {
                        let target = pathInput.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !target.isEmpty { navigate(to: target) }
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 34)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.primary.opacity(0.06))
                    )
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)

            // Bookmarks Strip
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(store.prefs.fileBookmarks, id: \.self) { bm in
                        Button {
                            navigate(to: bm)
                        } label: {
                            Text(bm)
                                .font(.caption.monospaced())
                                .foregroundStyle(bm == currentPath ? store.prefs.accentTheme.color : .secondary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(
                                    Capsule().fill(bm == currentPath ? store.prefs.accentTheme.color.opacity(0.14) : Color.primary.opacity(0.05))
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 8)
            }

            Divider().opacity(0.5)

            // Entries List
            List {
                if isLoading && entries.isEmpty {
                    HStack {
                        Spacer()
                        ProgressView()
                        Spacer()
                    }
                    .listRowSeparator(.hidden)
                } else if let errorMessage {
                    ContentUnavailableView {
                        Label("读取失败", systemImage: "exclamationmark.triangle")
                    } description: {
                        Text(errorMessage)
                    } actions: {
                        Button("重试") { Task { await load(currentPath) } }
                    }
                } else if filteredEntries.isEmpty {
                    ContentUnavailableView("目录为空", systemImage: "folder", description: Text(filterText.isEmpty ? "这里还没有文件或目录。" : "没有匹配「\(filterText)」的项目。"))
                } else {
                    ForEach(filteredEntries) { ent in
                        Button {
                            if ent.isDir {
                                navigate(to: ent.path)
                            } else {
                                store.push(.editor(path: ent.path))
                            }
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: iconFor(ent))
                                    .font(.system(size: 18))
                                    .foregroundStyle(colorFor(ent))
                                    .frame(width: 24)
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 4) {
                                        Text(ent.name)
                                            .font(.body)
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)
                                        if ent.writeBlocked {
                                            Image(systemName: "lock.fill")
                                                .font(.caption2)
                                                .foregroundStyle(.tertiary)
                                        }
                                    }
                                    Text(ent.isDir ? "目录 · \(ent.modeOctal)" : "\(ByteFormatter.format(ent.size)) · \(ent.modeOctal)")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if ent.isDir {
                                    Image(systemName: "chevron.right")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.tertiary)
                                }
                            }
                            .frame(minHeight: 40)
                        }
                        .swipeActions(edge: .trailing) {
                            if !ent.writeBlocked {
                                Button(role: .destructive) {
                                    Task { await deleteEntry(ent) }
                                } label: {
                                    Label("删除", systemImage: "trash")
                                }
                            }
                        }
                    }
                }
            }
            .listStyle(.plain)
            .searchable(text: $filterText, prompt: "筛选当前目录")
            .refreshable {
                await load(currentPath)
            }
        }
        .navigationTitle("系统文件")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    store.prefs.toggleBookmark(currentPath)
                    store.showToast(store.prefs.fileBookmarks.contains(currentPath) ? "已收藏目录" : "已取消收藏")
                } label: {
                    Image(systemName: store.prefs.fileBookmarks.contains(currentPath) ? "star.fill" : "star")
                }
                Menu {
                    Button {
                        showUploadImporter = true
                    } label: {
                        Label("上传文件", systemImage: "arrow.up.doc")
                    }
                    Button {
                        newItemIsFolder = true
                        newItemName = ""
                        showNewItemAlert = true
                    } label: {
                        Label("新建文件夹", systemImage: "folder.badge.plus")
                    }
                    Button {
                        newItemIsFolder = false
                        newItemName = ""
                        showNewItemAlert = true
                    } label: {
                        Label("新建文本文件", systemImage: "doc.badge.plus")
                    }
                    Divider()
                    Button {
                        showBackupsSheet = true
                    } label: {
                        Label("历史备份与还原", systemImage: "clock.arrow.circlepath")
                    }
                } label: {
                    Image(systemName: "plus")
                }
            }
        }
        .fileImporter(isPresented: $showUploadImporter, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result {
                Task { await uploadFiles(urls) }
            }
        }
        .alert(newItemIsFolder ? "新建文件夹" : "新建文件", isPresented: $showNewItemAlert) {
            TextField("名称", text: $newItemName)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("取消", role: .cancel) {}
            Button("创建") {
                Task { await createNewItem() }
            }
        }
        .sheet(isPresented: $showBackupsSheet) {
            BackupsSheetView {
                Task { await load(currentPath) }
            }
        }
        .task {
            await load(initialPath)
        }
    }

    private func navigate(to target: String, recordHistory: Bool = true) {
        if recordHistory && target != currentPath {
            backStack.append(currentPath)
            forwardStack.removeAll()
        }
        Task { await load(target) }
    }

    private func goBack() {
        guard let prev = backStack.popLast() else { return }
        forwardStack.append(currentPath)
        Task { await load(prev) }
    }

    private func goForward() {
        guard let next = forwardStack.popLast() else { return }
        backStack.append(currentPath)
        Task { await load(next) }
    }

    private func load(_ path: String) async {
        guard let api = store.api else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            let resp = try await api.listFiles(path: path)
            currentPath = resp.path
            parentPath = resp.parent
            pathInput = resp.path
            entries = resp.entries
        } catch APIError.http(let status, _) where status == 400 || status == 404 {
            // If user typed a direct file path in the bar, open it straight in the Code Editor!
            if (try? await api.readFile(path: path)) != nil {
                store.push(.editor(path: path))
            } else {
                errorMessage = "无法打开路径：\(path)"
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func uploadFiles(_ urls: [URL]) async {
        guard let api = store.api else { return }
        for url in urls {
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url) else { continue }
            do {
                let res = try await api.uploadFile(dir: currentPath, name: url.lastPathComponent, data: data, overwrite: false, autoPrefix: true)
                store.showToast("已上传 \(res.name)")
            } catch {
                store.showToast("上传失败：\(error.localizedDescription)", isError: true)
            }
        }
        await load(currentPath)
    }

    private func createNewItem() async {
        guard let api = store.api else { return }
        let name = newItemName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        let full = currentPath == "/" ? "/\(name)" : "\(currentPath)/\(name)"
        do {
            if newItemIsFolder {
                try await api.makeDirectory(path: full)
                store.showToast("已创建文件夹")
                await load(currentPath)
            } else {
                _ = try await api.writeFile(path: full, content: "", expectedSHA256: nil, force: false)
                await load(currentPath)
                store.push(.editor(path: full))
            }
        } catch {
            store.showToast(error.localizedDescription, isError: true)
        }
    }

    private func deleteEntry(_ ent: FsEntry) async {
        guard let api = store.api else { return }
        do {
            try await api.deleteFile(path: ent.path)
            entries.removeAll { $0.path == ent.path }
            store.showToast("已删除 \(ent.name)")
        } catch {
            store.showToast(error.localizedDescription, isError: true)
        }
    }

    private func iconFor(_ ent: FsEntry) -> String {
        if ent.isDir { return "folder.fill" }
        if ent.isImage { return "photo" }
        if ent.isSymlink { return "link" }
        return "doc.text"
    }

    private func colorFor(_ ent: FsEntry) -> Color {
        if ent.isDir { return store.prefs.accentTheme.color }
        if ent.isImage { return .purple }
        return .secondary
    }
}

private struct BackupsSheetView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let onRestored: () -> Void

    @State private var backups: [BackupEntryDTO] = []
    @State private var loading = true

    var body: some View {
        NavigationStack {
            List {
                if loading {
                    ProgressView().frame(maxWidth: .infinity)
                } else if backups.isEmpty {
                    ContentUnavailableView("暂无备份", systemImage: "clock")
                } else {
                    ForEach(backups) { b in
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(b.origPath)
                                    .font(.subheadline.monospaced())
                                    .lineLimit(1)
                                Text("\(ByteFormatter.format(b.size)) · \(ByteFormatter.relativeTime(b.ts))")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("还原") {
                                Task { await restore(b) }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                }
            }
            .navigationTitle("历史备份")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .task {
                guard let api = store.api else { return }
                backups = (try? await api.listBackups()) ?? []
                loading = false
            }
        }
    }

    private func restore(_ b: BackupEntryDTO) async {
        guard let api = store.api else { return }
        do {
            try await api.restoreBackup(id: b.id)
            store.showToast("已还原 \((b.origPath as NSString).lastPathComponent)")
            onRestored()
            dismiss()
        } catch {
            store.showToast(error.localizedDescription, isError: true)
        }
    }
}
