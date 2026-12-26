import PhotosUI
import SwiftUI
import UniformTypeIdentifiers
import VisionKit

private struct LightboxTarget: Identifiable {
    let id = UUID()
    let data: Data
    let name: String
}

/// 单壳输入岛：
/// - 全状态只有一个 Liquid Glass 外壳（圆角 28、水平边距 12、输入行 48pt 固定高），
///   不再随聚焦/展开/语音切换几何，消除“从底部扯上来”的重排感；
/// - `+` 附件面板常驻在壳内，用高度 0 ↔ 实测自然高度 + 底部对齐裁切，从输入行上沿向上揭开；
/// - 拍照/照片录音走同一行内容替换，外壳与胶囊一字不动，语音不再是另一套胶囊；
/// - 全部动画只由 `withAnimation` 驱动（再无 `.animation(value:)` 叠加）。
public struct ComposerIslandView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.colorScheme) private var scheme
    @FocusState.Binding var isInputFocused: Bool
    @Binding var isPlusExpanded: Bool

    @Namespace private var glassNS
    @State private var trayHeight: CGFloat = 0
    @State private var showCamera = false
    @State private var showScanner = false
    @State private var showFileImporter = false
    @State private var showHostFilePicker = false
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var showInlinePhotosPicker = false
    @State private var lightbox: LightboxTarget?

    // Press-and-hold voice gesture state
    @State private var holdDetectTask: Task<Void, Never>?
    @State private var didTriggerHold = false

    public init(isInputFocused: FocusState<Bool>.Binding, isPlusExpanded: Binding<Bool>) {
        self._isInputFocused = isInputFocused
        self._isPlusExpanded = isPlusExpanded
    }

    private static var revealSpring: Animation { .spring(response: 0.38, dampingFraction: 0.86) }
    private static var contentSpring: Animation { .spring(response: 0.34, dampingFraction: 0.86) }
    private static let shellRadius: CGFloat = 28

    private var shellShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: Self.shellRadius, style: .continuous)
    }

    private var permColor: Color {
        UUSAYTheme.permissionColor(store.autonomyMode, rootTakeover: store.rootTakeoverActive)
    }

    private var canSend: Bool {
        !store.chat.inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !store.chat.attachments.isEmpty
    }

    public var body: some View {
        @Bindable var chat = store.chat

        GlassEffectContainer(spacing: 10) {
            VStack(alignment: .leading, spacing: 0) {
                // Integrated Doubao-style Edit Banner
                if chat.isEditing {
                    editBanner
                }

                // Height-revealed `+` tray: always in the hierarchy so its natural height is measured,
                // clipped to 0 when collapsed and unveiled upward from the input row's top edge when expanded.
                plusTrayReveal

                // Attachment Thumbnail Preview Strip
                if !chat.attachments.isEmpty {
                    attachmentStrip
                        .padding(.top, 6)
                        .padding(.bottom, 8)
                }

                // The single permanent input row: normal ↔ voice recording stays inside this same row.
                inputRow
            }
            .animation(Self.contentSpring, value: chat.attachments.count)
            .animation(Self.contentSpring, value: chat.isEditing)
            .animation(.easeInOut(duration: 0.16), value: store.voice.isRecording)
            // 兜底：无论从哪里把 isPlusExpanded 置回 false（新建对话、切会话、侧栏等），
            // 高度揭示与加号旋转都走同一套展开/收起弹簧，不会出现「啪」地瞬收。
            .animation(Self.revealSpring, value: isPlusExpanded)
            .clipShape(shellShape)
            .uusayGlassRect(cornerRadius: Self.shellRadius, interactive: false)
            .glassEffectID("composer-shell", in: glassNS)
        }
        .padding(.horizontal, 12)
        .padding(.top, 4)
        .padding(.bottom, 6)
        .onChange(of: photoItems) { _, newItems in
            guard !newItems.isEmpty else { return }
            Task { await loadPhotos(newItems) }
        }
        .onChange(of: store.voice.autoCommittedText) { _, autoText in
            // 系统识别自行收尾时，把已识别出的文字自动落回输入框，避免语音条消失、内容丢失。
            guard let autoText, !autoText.isEmpty else { return }
            store.voice.autoCommittedText = nil
            // 若识别是在按住说话期间自行收尾，语音行会立刻切回普通输入行；
            // 这里同步复位长按状态，避免旧手势的 onEnded 不再到达而让下一次按住失灵。
            holdDetectTask?.cancel()
            holdDetectTask = nil
            didTriggerHold = false
            let cur = store.chat.inputText
            store.chat.inputText = cur.isEmpty ? autoText : "\(cur) \(autoText)"
            if store.prefs.voiceAutoSend {
                Task { await store.chat.send(store: store) }
            } else {
                isInputFocused = true
            }
        }
        .photosPicker(isPresented: $showInlinePhotosPicker, selection: $photoItems, maxSelectionCount: 10, matching: .images)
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
                var failedCount = 0
                for url in urls {
                    let access = url.startAccessingSecurityScopedResource()
                    defer { if access { url.stopAccessingSecurityScopedResource() } }
                    guard let raw = try? Data(contentsOf: url) else {
                        failedCount += 1
                        continue
                    }
                    let name = url.lastPathComponent
                    let ext = url.pathExtension.lowercased()
                    let isImg = ["png", "jpg", "jpeg", "gif", "webp", "heic", "heif"].contains(ext)
                    // 从「文件」App 选的 HEIC/大图同样统一转成缩放后的 JPEG，避免各上游对 HEIC 支持不一致。
                    if isImg, let jpeg = UIImage(data: raw)?.uusayJPEGData() {
                        let base = url.deletingPathExtension().lastPathComponent
                        store.chat.attachments.append(PendingAttachment(
                            filename: "\(base).jpg",
                            data: jpeg,
                            isImage: true,
                            mimeType: "image/jpeg"
                        ))
                    } else {
                        store.chat.attachments.append(PendingAttachment(
                            filename: name,
                            data: raw,
                            isImage: isImg,
                            mimeType: isImg ? "image/\(ext == "jpg" ? "jpeg" : ext)" : "application/octet-stream"
                        ))
                    }
                }
                if failedCount > 0 {
                    store.showToast("有 \(failedCount) 个文件无法读取，已跳过", isError: true)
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

    // MARK: - Edit Banner (Doubao Ref Photo 1)

    private var editBanner: some View {
        HStack(spacing: 8) {
            Capsule()
                .fill(store.prefs.accentTheme.color)
                .frame(width: 3, height: 14)
            Text("修改消息")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            Spacer()
            Button {
                HapticsEngine.button(store.prefs, style: .light)
                withAnimation(Self.contentSpring) {
                    store.chat.cancelEditing()
                }
                isInputFocused = false
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(UUSAYTheme.subtleFill(scheme)))
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("取消修改")
        }
        .padding(.horizontal, 14)
        .padding(.top, 10)
        .padding(.bottom, 2)
    }

    // MARK: - Single Permanent Input Row (Normal ↔ Voice)

    @ViewBuilder
    private var inputRow: some View {
        if store.voice.isRecording {
            voiceRecordingRow
        } else {
            normalInputRow
        }
    }

    private var normalInputRow: some View {
        @Bindable var chat = store.chat

        return HStack(alignment: .bottom, spacing: 0) {
            // `+` is always resident in the row — never migrates to another toolbar.
            Button {
                togglePlus()
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(.primary)
                    .rotationEffect(.degrees(isPlusExpanded ? 45 : 0))
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isPlusExpanded ? "收起功能面板" : "展开附件与快捷功能")

            TextField(
                chat.isEditing
                    ? "修改你的消息..."
                    : (chat.isStreaming ? "补充指令..." : "发消息或按住说话"),
                text: $chat.inputText,
                axis: .vertical
            )
            .lineLimit(1...6)
            .font(.system(size: 16 * store.prefs.textScale))
            .focused($isInputFocused)
            .submitLabel(.return)
            .padding(.vertical, 10)
            .frame(minHeight: 44)

            if !chat.isEditing {
                permissionChip
                micControlButton
            }

            if chat.isEditing {
                confirmEditOrbButton
            } else if chat.isStreaming && !canSend {
                stopOrbButton
            } else {
                sendOrbButton(enabled: canSend)
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
    }

    // MARK: - Permission Chip (single source of truth for autonomy mode)

    private var permissionChip: some View {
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
            HStack(spacing: 4) {
                Image(systemName: store.rootTakeoverActive ? "flame.fill" : store.autonomyMode.symbolName)
                    .font(.system(size: 11, weight: .semibold))
                Text(store.rootTakeoverActive ? "接管" : store.autonomyMode.shortTitle)
                    .font(.caption2.weight(.semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(permColor)
            .padding(.horizontal, 8)
            .frame(height: 30)
            .background(Capsule().fill(permColor.opacity(0.12)))
            .frame(height: 44, alignment: .center)
            .contentShape(Rectangle())
        }
        .accessibilityLabel("切换权限模式")
    }

    // MARK: - Height-Revealed `+` Tray (inside the very same shell)

    private var plusTrayReveal: some View {
        integratedPlusTray
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { newHeight in
                if newHeight > 1, abs(newHeight - trayHeight) > 0.5 {
                    trayHeight = newHeight
                }
            }
            .frame(height: isPlusExpanded ? trayHeight : 0, alignment: .bottom)
            .clipped()
            .opacity(isPlusExpanded ? 1 : 0)
            .allowsHitTesting(isPlusExpanded)
            .accessibilityHidden(!isPlusExpanded)
    }

    private var integratedPlusTray: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                trayTile("照片", symbol: "photo.on.rectangle") {
                    closePlus()
                    showInlinePhotosPicker = true
                }
                trayTile("拍照", symbol: "camera") {
                    closePlus()
                    isInputFocused = false
                    if UIImagePickerController.isSourceTypeAvailable(.camera) {
                        showCamera = true
                    } else {
                        store.showToast("当前设备不支持相机", isError: true)
                    }
                }
                trayTile("文件", symbol: "paperclip") {
                    closePlus()
                    showFileImporter = true
                }
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    trayPill("扫描文档", symbol: "doc.viewfinder") {
                        closePlus()
                        isInputFocused = false
                        if VNDocumentCameraViewController.isSupported {
                            showScanner = true
                        } else {
                            store.showToast("当前设备不支持文档扫描", isError: true)
                        }
                    }
                    trayPill("主机文件", symbol: "doc.badge.gearshape") {
                        closePlus()
                        showHostFilePicker = true
                    }
                    trayPill("一键体检", symbol: "waveform.path.ecg") {
                        closePlus()
                        let previousDraft = store.chat.inputText
                        store.chat.inputText = "请检查当前主机 5 个核心服务、内存占用与安全校验状态，给我简明结论。"
                        Task {
                            await store.chat.send(store: store)
                            // 发送流程把输入框清空了；若用户原本有未发送草稿，发送后原样还回，避免被快捷指令覆盖丢失。
                            if !previousDraft.isEmpty && store.chat.inputText.isEmpty {
                                store.chat.inputText = previousDraft
                            }
                        }
                    }
                    Button {
                        HapticsEngine.button(store.prefs, style: .soft)
                        store.prefs.teamCollaborationEnabled.toggle()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: store.prefs.teamCollaborationEnabled ? "checkmark.circle.fill" : "person.2")
                                .font(.system(size: 12, weight: .semibold))
                            Text("协作模式")
                                .font(.caption.weight(.medium))
                        }
                        .foregroundStyle(store.prefs.teamCollaborationEnabled ? Color.white : Color.primary)
                        .padding(.horizontal, 11)
                        .frame(minHeight: 36)
                        .background(
                            Capsule().fill(store.prefs.teamCollaborationEnabled ? store.prefs.accentTheme.color : UUSAYTheme.subtleFill(scheme))
                        )
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }

            Rectangle()
                .fill(UUSAYTheme.hairline(scheme))
                .frame(height: 0.6)
        }
        .padding(.horizontal, 10)
        .padding(.top, 12)
    }

    private func trayTile(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: 19, weight: .medium))
                Text(title)
                    .font(.caption.weight(.medium))
            }
            .foregroundStyle(.primary)
            .frame(maxWidth: .infinity)
            .frame(height: 66)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(UUSAYTheme.subtleFill(scheme))
            )
        }
        .buttonStyle(.plain)
    }

    private func trayPill(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.system(size: 12, weight: .medium))
                Text(title)
                    .font(.caption.weight(.medium))
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, 11)
            .frame(minHeight: 36)
            .background(Capsule().fill(UUSAYTheme.subtleFill(scheme)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Action Orbs & Dual-Mode Mic (Tap OR Press-and-Hold + Slide-Up Cancel)

    private var micControlButton: some View {
        Image(systemName: "mic")
            .font(.system(size: 17, weight: .medium))
            .foregroundStyle(.primary)
            .frame(width: 44, height: 44)
            .contentShape(Circle())
            .accessibilityAddTraits(.isButton)
            .accessibilityAction {
                Task { await startTapVoice() }
            }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { val in
                        if holdDetectTask == nil && !didTriggerHold {
                            holdDetectTask = Task { @MainActor in
                                try? await Task.sleep(for: .milliseconds(260))
                                guard !Task.isCancelled else { return }
                                didTriggerHold = true
                                closePlus()
                                isInputFocused = false
                                HapticsEngine.voice(store.prefs)
                                let ok = await store.voice.start(localeIdentifier: store.prefs.voiceLocale, holdMode: true)
                                if !ok {
                                    if let err = store.voice.errorMessage {
                                        store.showToast(err, isError: true)
                                    }
                                    return
                                }
                                // 手指在首次授权弹窗 / 启动期间已经松开：不能把录音留在后台空转，
                                // 有识别结果就直接发送，没有就取消。
                                if !didTriggerHold && store.voice.isHoldMode {
                                    if store.voice.transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                        store.voice.cancel()
                                    } else {
                                        finishVoice(forceAutoSend: true)
                                    }
                                }
                            }
                        }
                        if store.voice.isRecording && store.voice.isHoldMode {
                            let canceling = val.translation.height < -52
                            if canceling != store.voice.isCancelingHold {
                                store.voice.isCancelingHold = canceling
                                HapticsEngine.button(store.prefs, style: .light)
                            }
                        }
                    }
                    .onEnded { _ in
                        holdDetectTask?.cancel()
                        holdDetectTask = nil
                        if didTriggerHold {
                            didTriggerHold = false
                            if store.voice.isRecording {
                                if store.voice.isCancelingHold {
                                    store.voice.cancel()
                                    store.showToast("已取消语音")
                                } else {
                                    finishVoice(forceAutoSend: true)
                                }
                            }
                        } else {
                            // Short tap -> hands-free live dictation
                            Task { await startTapVoice() }
                        }
                    }
            )
            .accessibilityLabel("轻点听写或按住说话")
    }

    private func sendOrbButton(enabled: Bool) -> some View {
        Button {
            closePlus()
            if store.prefs.dismissKeyboardOnSend { isInputFocused = false }
            Task { await store.chat.send(store: store) }
        } label: {
            Image(systemName: store.chat.isStreaming ? "arrow.turn.up.right" : "arrow.up")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(enabled ? Color.white : Color.secondary)
                .frame(width: 34, height: 34)
                .background(
                    Circle().fill(enabled ? store.prefs.accentTheme.color : UUSAYTheme.subtleFill(scheme))
                )
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .frame(width: 44, height: 44)
        .contentShape(Rectangle())
        .accessibilityLabel(store.chat.isStreaming ? "发送补充指令" : "发送消息")
    }

    private var confirmEditOrbButton: some View {
        let enabled = !store.chat.inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return Button {
            isInputFocused = false
            Task { await store.chat.commitEditAndRegenerate(store: store) }
        } label: {
            Image(systemName: "checkmark")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(enabled ? Color.white : Color.secondary)
                .frame(width: 34, height: 34)
                .background(
                    Circle().fill(enabled ? store.prefs.accentTheme.color : UUSAYTheme.subtleFill(scheme))
                )
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .frame(width: 44, height: 44)
        .contentShape(Rectangle())
        .accessibilityLabel("确认修改并重新生成")
    }

    private var stopOrbButton: some View {
        Button {
            HapticsEngine.warning(store.prefs)
            store.chat.stopStreaming(api: store.api)
            store.showToast("已停止生成")
        } label: {
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(scheme == .dark ? Color.black : Color.white)
                .frame(width: 11, height: 11)
                .frame(width: 34, height: 34)
                .background(Circle().fill(Color.primary))
        }
        .buttonStyle(.plain)
        .frame(width: 44, height: 44)
        .contentShape(Rectangle())
        .accessibilityLabel("停止生成")
    }

    // MARK: - Voice Recording Row (same shell, same row, same 48pt height)

    private var voiceRecordingRow: some View {
        let canceling = store.voice.isCancelingHold
        let barColor: Color = canceling ? .red : store.prefs.accentTheme.color
        return HStack(spacing: 8) {
            Button {
                HapticsEngine.voice(store.prefs)
                store.voice.cancel()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(UUSAYTheme.subtleFill(scheme)))
            }
            .buttonStyle(.plain)
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
            .accessibilityLabel("取消语音")

            HStack(spacing: 8) {
                HStack(alignment: .center, spacing: 2.5) {
                    ForEach(Array(store.voice.audioLevels.enumerated()), id: \.offset) { _, lvl in
                        Capsule()
                            .fill(barColor)
                            .frame(width: 3, height: max(5, CGFloat(lvl) * 22))
                            .animation(.easeOut(duration: 0.10), value: lvl)
                    }
                }
                .frame(width: 56, alignment: .leading)
                .clipped()

                Text(
                    canceling
                        ? "松开发送，上滑取消"
                        : (store.voice.transcript.isEmpty
                            ? (store.voice.isHoldMode ? "松开发送，上滑取消..." : "正在聆听...")
                            : store.voice.transcript)
                )
                .font(.system(size: 15 * store.prefs.textScale))
                .foregroundStyle(canceling ? .red : (store.voice.transcript.isEmpty ? .secondary : .primary))
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            Button {
                HapticsEngine.voice(store.prefs)
                finishVoice(forceAutoSend: false)
            } label: {
                Image(systemName: "checkmark")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(barColor))
            }
            .buttonStyle(.plain)
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
            .accessibilityLabel("完成语音输入")
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .frame(minHeight: 48)
    }

    // MARK: - Attachment Preview Strip

    private var attachmentStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(store.chat.attachments) { att in
                    ZStack(alignment: .topTrailing) {
                        Group {
                            if att.isImage {
                                AttachmentThumbnailView(att: att)
                                    .onTapGesture {
                                        lightbox = LightboxTarget(data: att.data, name: att.filename)
                                    }
                            } else {
                                VStack(spacing: 4) {
                                    Image(systemName: "doc.text")
                                        .font(.system(size: 19))
                                        .foregroundStyle(.primary)
                                    Text(att.filename)
                                        .font(.caption2)
                                        .lineLimit(2)
                                        .multilineTextAlignment(.center)
                                }
                                .padding(6)
                                .frame(width: 74, height: 62)
                                .background(
                                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                                        .fill(UUSAYTheme.subtleFill(scheme))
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
                                .frame(width: 36, height: 36)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .offset(x: 12, y: -12)
                        .accessibilityLabel("移除附件 \(att.filename)")
                    }
                    .padding(.top, 10)
                    .padding(.trailing, 6)
                }
            }
            .padding(.horizontal, 12)
        }
    }

    // MARK: - Helpers

    private func togglePlus() {
        HapticsEngine.button(store.prefs, style: .light)
        withAnimation(Self.revealSpring) {
            isPlusExpanded.toggle()
        }
    }

    private func closePlus() {
        guard isPlusExpanded else { return }
        withAnimation(Self.revealSpring) {
            isPlusExpanded = false
        }
    }

    private func startTapVoice() async {
        closePlus()
        isInputFocused = false
        HapticsEngine.voice(store.prefs)
        let ok = await store.voice.start(localeIdentifier: store.prefs.voiceLocale, holdMode: false)
        if !ok, let err = store.voice.errorMessage {
            store.showToast(err, isError: true)
        }
    }

    private func finishVoice(forceAutoSend: Bool) {
        let text = store.voice.stop()
        if !text.isEmpty {
            let cur = store.chat.inputText
            store.chat.inputText = cur.isEmpty ? text : "\(cur) \(text)"
            if forceAutoSend || store.prefs.voiceAutoSend {
                Task { await store.chat.send(store: store) }
            } else {
                isInputFocused = true
            }
        }
    }

    private func loadPhotos(_ items: [PhotosPickerItem]) async {
        for item in items {
            guard let raw = try? await item.loadTransferable(type: Data.self) else { continue }
            // 相册原图可能是 HEIC：统一转码并缩到 2048px 内的 JPEG，避免「.jpg 扩展名 + HEIC 字节」被上游拒收。
            let data = UIImage(data: raw)?.uusayJPEGData() ?? raw
            let name = "img_\(Int(Date().timeIntervalSince1970))_\(Int.random(in: 100...999)).jpg"
            store.chat.attachments.append(PendingAttachment(filename: name, data: data, isImage: true, mimeType: "image/jpeg"))
        }
        photoItems = []
    }
}

private struct AttachmentThumbnailView: View {
    let att: PendingAttachment
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(uiColor: .secondarySystemFill))
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: "photo")
                    .font(.system(size: 18))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: 62, height: 62)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .task(id: att.id) {
            guard att.isImage, image == nil else { return }
            let raw = att.data
            let thumbData = await Task.detached(priority: .userInitiated) {
                ImageDownsampler.thumbnailJPEG(from: raw, maxPixel: 240)
            }.value
            if let thumbData, let decoded = UIImage(data: thumbData) {
                image = decoded
            }
        }
    }
}

private struct HostFileQuickAttachSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dismiss) private var dismiss
    let onPick: (String) -> Void

    @State private var currentPath = "/root"
    @State private var entries: [FsEntry] = []
    @State private var loading = true
    @State private var errorMessage: String?
    @State private var loadGeneration = 0

    var body: some View {
        NavigationStack {
            UUSAYUnifiedPage(title: (currentPath as NSString).lastPathComponent.isEmpty ? "/" : (currentPath as NSString).lastPathComponent, leadingMode: .close) {
                UUSAYCardGroup {
                    if currentPath != "/" {
                        Button {
                            let parent = (currentPath as NSString).deletingLastPathComponent
                            Task { await load(parent.isEmpty ? "/" : parent) }
                        } label: {
                            UUSAYRowContent(icon: "arrow.up.left", title: "返回上级")
                        }
                        .buttonStyle(.plain)
                        if loading || errorMessage != nil || !entries.isEmpty {
                            UUSAYCardDivider(leadingInset: 54)
                        }
                    }

                    if loading {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 24)
                    } else if let errorMessage {
                        VStack(spacing: 10) {
                            Label("读取目录失败", systemImage: "exclamationmark.triangle")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.orange)
                            Text(errorMessage)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                            Button("重试") {
                                Task { await load(currentPath) }
                            }
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 14)
                            .frame(minHeight: 36)
                            .background(Capsule().fill(UUSAYTheme.subtleFill(scheme)))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 20)
                    } else if entries.isEmpty {
                        VStack(spacing: 8) {
                            Image(systemName: "folder")
                                .font(.system(size: 24))
                                .foregroundStyle(.secondary)
                            Text("这个目录是空的")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 24)
                    } else {
                        ForEach(Array(entries.enumerated()), id: \.element.id) { idx, ent in
                            Button {
                                if ent.isDir {
                                    Task { await load(ent.path) }
                                } else {
                                    onPick(ent.path)
                                    dismiss()
                                }
                            } label: {
                                UUSAYRowContent(
                                    icon: ent.isDir ? "folder" : "doc.text",
                                    title: ent.name,
                                    value: ent.isDir ? nil : ByteFormatter.format(ent.size),
                                    showsChevron: ent.isDir
                                )
                            }
                            .buttonStyle(.plain)
                            if idx < entries.count - 1 {
                                UUSAYCardDivider(leadingInset: 54)
                            }
                        }
                    }
                }
            }
            .task { await load(currentPath) }
        }
    }

    private func load(_ path: String) async {
        guard let api = store.api else {
            loading = false
            errorMessage = "尚未连接主机"
            return
        }
        loadGeneration &+= 1
        let gen = loadGeneration
        loading = true
        errorMessage = nil
        defer { if gen == loadGeneration { loading = false } }
        do {
            let resp = try await api.listFiles(path: path)
            guard gen == loadGeneration else { return }
            currentPath = resp.path
            entries = resp.entries.sorted { a, b in
                if a.isDir != b.isDir { return a.isDir }
                return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
            }
        } catch {
            guard gen == loadGeneration else { return }
            errorMessage = error.localizedDescription
            entries = []
        }
    }
}