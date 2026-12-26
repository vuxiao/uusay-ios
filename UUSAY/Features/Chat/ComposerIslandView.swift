import PhotosUI
import SwiftUI
import UniformTypeIdentifiers
import VisionKit

private struct LightboxTarget: Identifiable {
    let id = UUID()
    let data: Data
    let name: String
}

public struct ComposerIslandView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.colorScheme) private var scheme
    @FocusState.Binding var isInputFocused: Bool

    @Namespace private var glassNS
    @State private var showPlusSheet = false
    @State private var showPlusPopover = false
    @State private var showCamera = false
    @State private var showScanner = false
    @State private var showFileImporter = false
    @State private var showHostFilePicker = false
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var showInlinePhotosPicker = false
    @State private var lightbox: LightboxTarget?

    public init(isInputFocused: FocusState<Bool>.Binding) {
        self._isInputFocused = isInputFocused
    }

    private var isExpanded: Bool {
        isInputFocused || !store.chat.inputText.isEmpty || !store.chat.attachments.isEmpty || store.voice.isRecording
    }

    private var permColor: Color {
        UUSAYTheme.permissionColor(store.autonomyMode, rootTakeover: store.rootTakeoverActive)
    }

    public var body: some View {
        @Bindable var chat = store.chat

        VStack(alignment: .leading, spacing: 8) {
            // Upward Liquid Glass popover when keyboard is UP (strict spatial causality: grows UP from `+`)
            if showPlusPopover {
                plusPopoverMenu
                    .padding(.leading, 8)
                    .transition(.scale(scale: 0.86, anchor: .bottomLeading).combined(with: .opacity))
            }

            GlassEffectContainer(spacing: 10) {
                if store.voice.isRecording {
                    voiceRecordingBar
                        .glassEffectID("composer-shell", in: glassNS)
                        .transition(.asymmetric(insertion: .opacity.combined(with: .scale(scale: 0.96)), removal: .opacity))
                } else if isExpanded {
                    expandedIsland(text: $chat.inputText)
                        .glassEffectID("composer-shell", in: glassNS)
                } else {
                    collapsedCapsule
                        .glassEffectID("composer-shell", in: glassNS)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 4)
        .padding(.bottom, 6)
        .animation(.spring(response: 0.36, dampingFraction: 0.84), value: isExpanded)
        .animation(.spring(response: 0.30, dampingFraction: 0.84), value: store.voice.isRecording)
        .animation(.spring(response: 0.28, dampingFraction: 0.85), value: showPlusPopover)
        .onChange(of: isInputFocused) { _, focused in
            if !focused && showPlusPopover {
                showPlusPopover = false
            }
        }
        .onChange(of: photoItems) { _, newItems in
            guard !newItems.isEmpty else { return }
            Task { await loadPhotos(newItems) }
        }
        .photosPicker(isPresented: $showInlinePhotosPicker, selection: $photoItems, maxSelectionCount: 10, matching: .images)
        .sheet(isPresented: $showPlusSheet) {
            plusBottomSheet
                .presentationDetents([.fraction(0.46), .medium])
                .presentationDragIndicator(.visible)
        }
        .fullScreenCover(isPresented: $showCamera) {
            CameraPickerView { data, name in
                store.chat.attachments.append(PendingAttachment(filename: name, data: data, isImage: true, mimeType: "image/jpeg"))
            }
            .ignoresSafeArea()
        }
        .fullScreenCover(isPresented: $showScanner) {
            DocumentScannerView { pages in
                for (idx, data) in pages.enumerated() {
                    let name = "scan_\(Int(Date().timeIntervalSince1970))_\(idx + 1).jpg"
                    store.chat.attachments.append(PendingAttachment(filename: name, data: data, isImage: true, mimeType: "image/jpeg"))
                }
            }
            .ignoresSafeArea()
        }
        .fileImporter(isPresented: $showFileImporter, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result {
                for url in urls {
                    let access = url.startAccessingSecurityScopedResource()
                    defer { if access { url.stopAccessingSecurityScopedResource() } }
                    if let data = try? Data(contentsOf: url) {
                        let name = url.lastPathComponent
                        let ext = url.pathExtension.lowercased()
                        let isImg = ["png", "jpg", "jpeg", "gif", "webp", "heic"].contains(ext)
                        store.chat.attachments.append(PendingAttachment(
                            filename: name,
                            data: data,
                            isImage: isImg,
                            mimeType: isImg ? "image/\(ext == "jpg" ? "jpeg" : ext)" : "application/octet-stream"
                        ))
                    }
                }
            }
        }
        .sheet(isPresented: $showHostFilePicker) {
            HostFileQuickAttachSheet { filePath in
                let cur = store.chat.inputText
                store.chat.inputText = cur.isEmpty ? "请查看主机文件 `\(filePath)` 并分析：" : "\(cur) `\(filePath)`"
                isInputFocused = true
            }
        }
        .fullScreenCover(item: $lightbox) { target in
            ImageLightboxView(data: target.data, filename: target.name)
        }
    }

    // MARK: - Collapsed Single-Line Liquid Glass Capsule

    private var collapsedCapsule: some View {
        HStack(spacing: 8) {
            Button {
                triggerPlusMenu()
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(.primary)
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("添加附件或快捷功能")

            Button {
                HapticsEngine.button(store.prefs, style: .soft)
                isInputFocused = true
            } label: {
                HStack {
                    Text(store.chat.isStreaming ? "输入以补充或纠偏..." : "发消息或按住说话")
                        .font(.body)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if store.chat.isStreaming {
                stopOrbButton
            } else {
                Button {
                    Task { await startVoice() }
                } label: {
                    Image(systemName: "mic")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(.primary)
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("语音输入")
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .uusayGlassCapsule(interactive: true)
    }

    // MARK: - Expanded Concentric Dual-Row Liquid Glass Island

    private func expandedIsland(text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if !store.chat.attachments.isEmpty {
                attachmentStrip
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }

            TextField(
                store.chat.isStreaming ? "补充指令，实时纠偏..." : "给 UUSAY 下达目标或提问",
                text: text,
                axis: .vertical
            )
            .lineLimit(1...6)
            .font(.system(size: 16 * store.prefs.textScale))
            .focused($isInputFocused)
            .padding(.horizontal, 12)
            .padding(.top, store.chat.attachments.isEmpty ? 10 : 4)
            .padding(.bottom, 2)

            HStack(spacing: 8) {
                Button {
                    triggerPlusMenu()
                } label: {
                    Image(systemName: showPlusPopover ? "xmark" : "plus")
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(.primary)
                        .rotationEffect(.degrees(showPlusPopover ? 90 : 0))
                        .frame(width: 40, height: 40)
                        .background(Circle().fill(Color.primary.opacity(0.06)))
                }
                .buttonStyle(.plain)
                .frame(minWidth: 44, minHeight: 44)
                .accessibilityLabel("添加附件或快捷功能")

                // Compact 3-tier Permission Shield Menu (native Liquid Glass dropdown)
                Menu {
                    ForEach(AutonomyMode.allCases) { mode in
                        Button {
                            Task { await store.setAutonomyMode(mode) }
                        } label: {
                            Label(
                                "\(mode.title) — \(mode.subtitle)",
                                systemImage: store.autonomyMode == mode ? "checkmark" : mode.symbolName
                            )
                        }
                    }
                    Divider()
                    Toggle(isOn: Binding(
                        get: { store.prefs.teamCollaborationEnabled },
                        set: { store.prefs.teamCollaborationEnabled = $0 }
                    )) {
                        Label("多代理协作模式", systemImage: "person.2")
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: store.rootTakeoverActive ? "flame.fill" : store.autonomyMode.symbolName)
                            .font(.system(size: 13, weight: .semibold))
                        Text(store.rootTakeoverActive ? "接管" : store.autonomyMode.shortTitle)
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(permColor)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(Capsule().fill(permColor.opacity(0.12)))
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .accessibilityLabel("切换权限模式")

                if store.prefs.teamCollaborationEnabled {
                    Text("协作")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(store.prefs.accentTheme.color)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(store.prefs.accentTheme.color.opacity(0.12)))
                }

                Spacer()

                Button {
                    Task { await startVoice() }
                } label: {
                    Image(systemName: "mic")
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 40, height: 40)
                }
                .buttonStyle(.plain)
                .frame(minWidth: 44, minHeight: 44)
                .accessibilityLabel("语音输入")

                if store.chat.isStreaming && text.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    stopOrbButton
                } else {
                    sendOrbButton(enabled: !text.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !store.chat.attachments.isEmpty)
                }
            }
            .padding(.horizontal, 2)
        }
        .padding(UUSAYTheme.islandPadding)
        .uusayGlassRect(cornerRadius: UUSAYTheme.islandOuterRadius, interactive: false)
    }

    private func sendOrbButton(enabled: Bool) -> some View {
        Button {
            let dismissAfter = store.prefs.dismissKeyboardOnSend
            if dismissAfter { isInputFocused = false }
            Task { await store.chat.send(store: store) }
        } label: {
            Image(systemName: store.chat.isStreaming ? "arrow.turn.up.right" : "arrow.up")
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(enabled ? Color.white : Color.secondary)
                .frame(width: 36, height: 36)
                .background(
                    Circle().fill(enabled ? store.prefs.accentTheme.color : Color.primary.opacity(0.08))
                )
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .frame(minWidth: 44, minHeight: 44)
        .accessibilityLabel(store.chat.isStreaming ? "发送补充指令" : "发送消息")
    }

    private var stopOrbButton: some View {
        Button {
            HapticsEngine.warning(store.prefs)
            store.chat.stopStreaming(api: store.api)
            store.showToast("已停止生成")
        } label: {
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(Color.white)
                .frame(width: 12, height: 12)
                .frame(width: 36, height: 36)
                .background(Circle().fill(Color.primary))
        }
        .buttonStyle(.plain)
        .frame(minWidth: 44, minHeight: 44)
        .accessibilityLabel("停止生成")
    }

    // MARK: - Voice Recording Bar

    private var voiceRecordingBar: some View {
        HStack(spacing: 12) {
            Button {
                HapticsEngine.voice(store.prefs)
                store.voice.cancel()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 38, height: 38)
                    .background(Circle().fill(Color.primary.opacity(0.08)))
            }
            .buttonStyle(.plain)
            .frame(minWidth: 44, minHeight: 44)
            .accessibilityLabel("取消语音")

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 3) {
                    ForEach(Array(store.voice.audioLevels.enumerated()), id: \.offset) { _, lvl in
                        Capsule()
                            .fill(store.prefs.accentTheme.color)
                            .frame(width: 3, height: max(5, CGFloat(lvl) * 24))
                            .animation(.easeOut(duration: 0.10), value: lvl)
                    }
                    Spacer()
                }
                Text(store.voice.transcript.isEmpty ? "正在聆听..." : store.voice.transcript)
                    .font(.caption)
                    .foregroundStyle(store.voice.transcript.isEmpty ? .secondary : .primary)
                    .lineLimit(1)
            }

            Button {
                HapticsEngine.voice(store.prefs)
                let text = store.voice.stop()
                if !text.isEmpty {
                    let cur = store.chat.inputText
                    store.chat.inputText = cur.isEmpty ? text : "\(cur) \(text)"
                    if store.prefs.voiceAutoSend {
                        Task { await store.chat.send(store: store) }
                    } else {
                        isInputFocused = true
                    }
                }
            } label: {
                Image(systemName: "checkmark")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 38, height: 38)
                    .background(Circle().fill(store.prefs.accentTheme.color))
            }
            .buttonStyle(.plain)
            .frame(minWidth: 44, minHeight: 44)
            .accessibilityLabel("完成语音输入")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .uusayGlassCapsule(interactive: false)
    }

    // MARK: - Attachment Preview Strip

    private var attachmentStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(store.chat.attachments) { att in
                    ZStack(alignment: .topTrailing) {
                        Group {
                            if att.isImage, let uiImg = UIImage(data: att.data) {
                                Image(uiImage: uiImg)
                                    .resizable()
                                    .scaledToFill()
                                    .frame(width: 64, height: 64)
                                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                                    .onTapGesture {
                                        lightbox = LightboxTarget(data: att.data, name: att.filename)
                                    }
                            } else {
                                VStack(spacing: 4) {
                                    Image(systemName: "doc.text")
                                        .font(.system(size: 20))
                                        .foregroundStyle(store.prefs.accentTheme.color)
                                    Text(att.filename)
                                        .font(.caption2)
                                        .lineLimit(2)
                                        .multilineTextAlignment(.center)
                                }
                                .padding(6)
                                .frame(width: 76, height: 64)
                                .background(
                                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                                        .fill(Color.primary.opacity(0.06))
                                )
                            }
                        }

                        Button {
                            withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) {
                                store.chat.attachments.removeAll { $0.id == att.id }
                            }
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 22, height: 22)
                                .background(Circle().fill(Color.black.opacity(0.75)))
                        }
                        .buttonStyle(.plain)
                        .offset(x: 6, y: -6)
                        .accessibilityLabel("移除附件 \(att.filename)")
                    }
                    .padding(.top, 6)
                    .padding(.trailing, 4)
                }
            }
            .padding(.horizontal, 8)
        }
    }

    // MARK: - Dual-Mode `+` (Upward Popover when keyboard UP, Bottom Sheet when keyboard DOWN)

    private func triggerPlusMenu() {
        HapticsEngine.button(store.prefs, style: .light)
        if isInputFocused {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
                showPlusPopover.toggle()
            }
        } else {
            showPlusSheet = true
        }
    }

    private var plusPopoverMenu: some View {
        VStack(alignment: .leading, spacing: 2) {
            popoverRow("拍照", symbol: "camera") {
                showPlusPopover = false
                isInputFocused = false
                if UIImagePickerController.isSourceTypeAvailable(.camera) {
                    showCamera = true
                } else {
                    store.showToast("当前设备不支持相机", isError: true)
                }
            }
            popoverRow("照片", symbol: "photo.on.rectangle") {
                showPlusPopover = false
                showInlinePhotosPicker = true
            }
            popoverRow("文件", symbol: "paperclip") {
                showPlusPopover = false
                showFileImporter = true
            }
            Divider().padding(.vertical, 4).opacity(0.5)
            popoverRow("引用主机文件", symbol: "doc.badge.gearshape") {
                showPlusPopover = false
                showHostFilePicker = true
            }
            popoverRow("主机一键体检", symbol: "waveform.path.ecg") {
                showPlusPopover = false
                store.chat.inputText = "请检查当前主机 5 个核心服务、内存占用与安全校验状态，给我简明结论。"
                Task { await store.chat.send(store: store) }
            }
        }
        .padding(8)
        .frame(width: 210)
        .uusayGlassRect(cornerRadius: 22, interactive: false)
        .shadow(color: .black.opacity(0.14), radius: 22, y: 8)
    }

    private func popoverRow(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .font(.system(size: 16, weight: .medium))
                    .frame(width: 22)
                Text(title)
                    .font(.subheadline.weight(.medium))
                Spacer()
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(minHeight: 42)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var plusBottomSheet: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                // 3 primary glass action tiles
                HStack(spacing: 12) {
                    sheetTile("照片", symbol: "photo.on.rectangle") {
                        showPlusSheet = false
                        showInlinePhotosPicker = true
                    }
                    sheetTile("拍照", symbol: "camera") {
                        showPlusSheet = false
                        if UIImagePickerController.isSourceTypeAvailable(.camera) {
                            showCamera = true
                        } else {
                            store.showToast("当前设备不支持相机", isError: true)
                        }
                    }
                    sheetTile("文件", symbol: "paperclip") {
                        showPlusSheet = false
                        showFileImporter = true
                    }
                }
                .padding(.top, 20)

                VStack(spacing: 4) {
                    sheetListRow("扫描文档", subtitle: "自动切边增强纸质或屏幕内容", symbol: "doc.viewfinder") {
                        showPlusSheet = false
                        if VNDocumentCameraViewController.isSupported {
                            showScanner = true
                        } else {
                            store.showToast("当前设备不支持文档扫描", isError: true)
                        }
                    }
                    sheetListRow("引用主机文件", subtitle: "把服务器上的代码或日志放进对话", symbol: "doc.badge.gearshape") {
                        showPlusSheet = false
                        showHostFilePicker = true
                    }
                    sheetListRow("主机一键体检", subtitle: "检查负载、内存、服务与安全门禁", symbol: "waveform.path.ecg") {
                        showPlusSheet = false
                        store.chat.inputText = "请检查当前主机 5 个核心服务、内存占用与安全校验状态，给我简明结论。"
                        Task { await store.chat.send(store: store) }
                    }
                    sheetListRow("打开操控台", subtitle: "直接执行命令管理服务器", symbol: "apple.terminal") {
                        showPlusSheet = false
                        store.push(.terminal)
                    }
                    Toggle(isOn: Binding(
                        get: { store.prefs.teamCollaborationEnabled },
                        set: { store.prefs.teamCollaborationEnabled = $0 }
                    )) {
                        HStack(spacing: 14) {
                            Image(systemName: "person.2")
                                .font(.system(size: 18))
                                .frame(width: 26)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("多代理协作")
                                    .font(.body.weight(.medium))
                                Text("规划与执行分工协作处理复杂任务")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .tint(store.prefs.accentTheme.color)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 10)
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 24)
        }
    }

    private func sheetTile(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 10) {
                Image(systemName: symbol)
                    .font(.system(size: 22, weight: .medium))
                Text(title)
                    .font(.subheadline.weight(.medium))
            }
            .foregroundStyle(.primary)
            .frame(maxWidth: .infinity)
            .frame(height: 92)
            .background(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(Color.primary.opacity(0.06))
            )
        }
        .buttonStyle(.plain)
    }

    private func sheetListRow(_ title: String, subtitle: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: symbol)
                    .font(.system(size: 18))
                    .foregroundStyle(.primary)
                    .frame(width: 26)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.body.weight(.medium))
                        .foregroundStyle(.primary)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 10)
            .frame(minHeight: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Helpers

    private func startVoice() async {
        HapticsEngine.voice(store.prefs)
        isInputFocused = false
        let ok = await store.voice.start(localeIdentifier: store.prefs.voiceLocale)
        if !ok, let err = store.voice.errorMessage {
            store.showToast(err, isError: true)
        }
    }

    private func loadPhotos(_ items: [PhotosPickerItem]) async {
        for item in items {
            if let data = try? await item.loadTransferable(type: Data.self) {
                let name = "img_\(Int(Date().timeIntervalSince1970))_\(Int.random(in: 100...999)).jpg"
                store.chat.attachments.append(PendingAttachment(filename: name, data: data, isImage: true, mimeType: "image/jpeg"))
            }
        }
        photoItems = []
    }
}

private struct HostFileQuickAttachSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let onPick: (String) -> Void

    @State private var currentPath = "/root"
    @State private var entries: [FsEntry] = []
    @State private var loading = true

    var body: some View {
        NavigationStack {
            List {
                if currentPath != "/" {
                    Button {
                        let parent = (currentPath as NSString).deletingLastPathComponent
                        Task { await load(parent.isEmpty ? "/" : parent) }
                    } label: {
                        Label("返回上级", systemImage: "arrow.up.left")
                    }
                }
                if loading {
                    ProgressView().frame(maxWidth: .infinity)
                } else {
                    ForEach(entries) { ent in
                        Button {
                            if ent.isDir {
                                Task { await load(ent.path) }
                            } else {
                                onPick(ent.path)
                                dismiss()
                            }
                        } label: {
                            HStack {
                                Image(systemName: ent.isDir ? "folder.fill" : "doc.text")
                                    .foregroundStyle(ent.isDir ? Color.blue : Color.secondary)
                                Text(ent.name)
                                    .foregroundStyle(.primary)
                                Spacer()
                                if !ent.isDir {
                                    Text(ByteFormatter.format(ent.size))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle(currentPath)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
            .task { await load(currentPath) }
        }
    }

    private func load(_ path: String) async {
        guard let api = store.api else { return }
        loading = true
        defer { loading = false }
        if let resp = try? await api.listFiles(path: path) {
            currentPath = resp.path
            entries = resp.entries.sorted { a, b in
                if a.isDir != b.isDir { return a.isDir }
                return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
            }
        }
    }
}
