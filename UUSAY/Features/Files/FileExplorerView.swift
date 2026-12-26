import SwiftUI
import UniformTypeIdentifiers

public struct FileExplorerView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.colorScheme) private var scheme

    let initialPath: String
    public var isWorkspaceRoot: Bool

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
    @State private var loadGeneration = 0
    @State private var pendingDelete: FsEntry?

    public init(initialPath: String = "/root", isWorkspaceRoot: Bool = false) {
        self.initialPath = initialPath
        self.isWorkspaceRoot = isWorkspaceRoot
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
        UUSAYUnifiedPage(
            title: "系统文件",
            leadingMode: isWorkspaceRoot ? .sidebar : .back,
            onRefresh: { await load(currentPath) }
        ) {
            HStack(spacing: 0) {
                Button {
                    store.prefs.toggleBookmark(currentPath)
                    store.showToast(store.prefs.fileBookmarks.contains(currentPath) ? "已收藏目录" : "已取消收藏")
                } label: {
                    Image(systemName: store.prefs.fileBookmarks.contains(currentPath) ? "star.fill" : "star")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(.primary)
                        .frame(width: 42, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(store.prefs.fileBookmarks.contains(currentPath) ? "取消收藏当前目录" : "收藏当前目录")

                Menu {
                    Button { showUploadImporter = true } label: {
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
                    Button { showBackupsSheet = true } label: {
                        Label("历史备份与还原", systemImage: "clock.arrow.circlepath")
                    }
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(.primary)
                        .frame(width: 42, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("新建、上传或查看备份")
            }
            .padding(.horizontal, 2)
            .uusayGlassCapsule(interactive: true)
        } content: {
            // Path Navigation Card (Back / Forward / Up / Editable Path Bar)
            VStack(spacing: 10) {
                HStack(spacing: 6) {
                    navIconButton("chevron.left", disabled: backStack.isEmpty) { goBack() }
                    navIconButton("chevron.right", disabled: forwardStack.isEmpty) { goForward() }
                    navIconButton("arrow.up", disabled: currentPath == "/") {
                        if currentPath != parentPath { navigate(to: parentPath) }
                    }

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
                        .frame(height: 36)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(UUSAYTheme.subtleFill(scheme))
                        )
                }

                // Bookmarks Strip
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(store.prefs.fileBookmarks, id: \.self) { bm in
                            Button {
                                navigate(to: bm)
                            } label: {
                                Text(bm)
                                    .font(.caption.monospaced())
                                    .foregroundStyle(bm == currentPath ? .primary : .secondary)
                                    .padding(.horizontal, 11)
                                    .frame(minHeight: 34)
                                    .background(
                                        Capsule().fill(bm == currentPath ? UUSAYTheme.cardBackground(scheme) : UUSAYTheme.subtleFill(scheme))
                                    )
                                    .overlay(
                                        Capsule().strokeBorder(bm == currentPath ? Color.primary.opacity(0.4) : Color.clear, lineWidth: 0.75)
                                    )
                                    .contentShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                // Inline filter
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField("筛选当前目录", text: $filterText)
                        .font(.subheadline)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    if !filterText.isEmpty {
                        Button { filterText = "" } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .frame(width: 32, height: 36)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("清除筛选")
                    }
                }
                .padding(.horizontal, 12)
                .frame(height: 36)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(UUSAYTheme.subtleFill(scheme))
                )
            }

            // Directory Listing Card
            if isLoading && entries.isEmpty {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 48)
            } else if let errorMessage {
                ContentUnavailableView {
                    Label("读取失败", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(errorMessage)
                } actions: {
                    Button("重试") { Task { await load(currentPath) } }
                }
                .padding(.top, 24)
            } else if filteredEntries.isEmpty {
                ContentUnavailableView("目录为空", systemImage: "folder", description: Text(filterText.isEmpty ? "这里还没有文件或目录。" : "没有匹配「\(filterText)」的项目。"))
                    .padding(.top, 24)
            } else {
                UUSAYCardGroup {
                    ForEach(Array(filteredEntries.enumerated()), id: \.element.id) { idx, ent in
                        Button {
                            if ent.isDir {
                                navigate(to: ent.path)
                            } else {
                                store.push(.editor(path: ent.path))
                            }
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: iconFor(ent))
                                    .font(.system(size: 17, weight: .medium))
                                    .foregroundStyle(.primary)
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
                            .padding(.horizontal, 16)
                            .padding(.vertical, 11)
                            .frame(minHeight: 50)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            if !ent.isDir {
                                Button {
                                    store.push(.editor(path: ent.path))
                                } label: {
                                    Label("打开编辑", systemImage: "pencil")
                                }
                            }
                            Button {
                                UIPasteboard.general.string = ent.path
                                store.showToast("已复制路径")
                            } label: {
                                Label("复制路径", systemImage: "doc.on.doc")
                            }
                            if !ent.writeBlocked {
                                Divider()
                                Button(role: .destructive) {
                                    pendingDelete = ent
                                } label: {
                                    Label("删除", systemImage: "trash")
                                }
                            }
                        }

                        if idx < filteredEntries.count - 1 {
                            UUSAYCardDivider(leadingInset: 52)
                        }
                    }
                }
                .opacity(isLoading ? 0.55 : 1)
                .allowsHitTesting(!isLoading)
                .animation(.easeInOut(duration: 0.16), value: isLoading)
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
        .confirmationDialog(
            "删除「\(pendingDelete?.name ?? "")」？",
            isPresented: Binding(
                get: { pendingDelete != nil },
                set: { if !$0 { pendingDelete = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("删除", role: .destructive) {
                if let ent = pendingDelete {
                    pendingDelete = nil
                    Task { await deleteEntry(ent) }
                }
            }
            Button("取消", role: .cancel) { pendingDelete = nil }
        } message: {
            Text(pendingDelete?.isDir == true ? "将递归删除该目录及其中的全部内容。" : "删除后无法恢复。")
        }
        .task {
            await load(initialPath)
        }
    }

    private func navIconButton(_ symbol: String, disabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(disabled ? .tertiary : .primary)
                .frame(width: 40, height: 40)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(UUSAYTheme.subtleFill(scheme))
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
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
        // 快速连续导航时只接受最后一次请求的结果，避免慢响应把当前目录覆盖回旧路径。
        loadGeneration &+= 1
        let gen = loadGeneration
        isLoading = true
        errorMessage = nil
        defer { if gen == loadGeneration { isLoading = false } }

        do {
            let resp = try await api.listFiles(path: path)
            guard gen == loadGeneration else { return }
            currentPath = resp.path
            parentPath = resp.parent
            pathInput = resp.path
            entries = resp.entries
            filterText = ""
        } catch APIError.http(let status, _) where status == 400 || status == 404 {
            if (try? await api.readFile(path: path)) != nil {
                guard gen == loadGeneration else { return }
                store.push(.editor(path: path))
            } else if gen == loadGeneration {
                errorMessage = "无法打开路径：\(path)"
            }
        } catch {
            guard gen == loadGeneration else { return }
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
        if ent.isDir { return "folder" }
        if ent.isImage { return "photo" }
        if ent.isSymlink { return "link" }
        return "doc.text"
    }
}

private struct BackupsSheetView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let onRestored: () -> Void

    @State private var backups: [BackupEntryDTO] = []
    @State private var loading = true
    @State private var loadFailed = false
    @State private var pendingRestore: BackupEntryDTO?

    var body: some View {
        NavigationStack {
            UUSAYUnifiedPage(title: "历史备份", leadingMode: .close) {
                if loading {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .padding(.top, 24)
                } else if loadFailed {
                    ContentUnavailableView {
                        Label("读取备份失败", systemImage: "exclamationmark.triangle")
                    } description: {
                        Text("请检查网络或主机状态后重试。")
                    } actions: {
                        Button("重试") {
                            Task { await loadBackups() }
                        }
                    }
                    .padding(.top, 24)
                } else if backups.isEmpty {
                    ContentUnavailableView("暂无备份", systemImage: "clock")
                        .padding(.top, 24)
                } else {
                    UUSAYCardGroup {
                        ForEach(Array(backups.enumerated()), id: \.element.id) { idx, b in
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
                                    pendingRestore = b
                                }
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 12)
                                .frame(minHeight: 36)
                                .background(Capsule().fill(Color.primary.opacity(0.08)))
                                .contentShape(Capsule())
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                            if idx < backups.count - 1 {
                                UUSAYCardDivider()
                            }
                        }
                    }
                }
            }
            .confirmationDialog(
                "还原「\(pendingRestore?.origPath ?? "")」的历史版本？",
                isPresented: Binding(
                    get: { pendingRestore != nil },
                    set: { if !$0 { pendingRestore = nil } }
                ),
                titleVisibility: .visible
            ) {
                Button("还原", role: .destructive) {
                    if let b = pendingRestore {
                        pendingRestore = nil
                        Task { await restore(b) }
                    }
                }
                Button("取消", role: .cancel) { pendingRestore = nil }
            } message: {
                Text("原路径当前内容会被这份备份覆盖。")
            }
            .task {
                await loadBackups()
            }
        }
    }

    private func loadBackups() async {
        guard let api = store.api else {
            loading = false
            loadFailed = true
            return
        }
        loading = true
        loadFailed = false
        defer { loading = false }
        do {
            backups = try await api.listBackups()
        } catch {
            loadFailed = true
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
