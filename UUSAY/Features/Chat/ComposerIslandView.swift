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
    @State private var isPlusExpanded = false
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

    public init(isInputFocused: FocusState<Bool>.Binding) {
        self._isInputFocused = isInputFocused
    }

    private var isExpanded: Bool {
        isInputFocused
            || isPlusExpanded
            || store.chat.isEditing
            || !store.chat.inputText.isEmpty
            || !store.chat.attachments.isEmpty
    }

    private var permColor: Color {
        UUSAYTheme.permissionColor(store.autonomyMode, rootTakeover: store.rootTakeoverActive)
    }

    private var canSend: Bool {
        !store.chat.inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !store.chat.attachments.isEmpty
    }

    public var body: some View {
        @Bindable var chat = store.chat

        GlassEffectContainer(spacing: 8) {
            if store.voice.isRecording {
                voiceRecordingBar
                    .glassEffectID("composer-shell", in: glassNS)
                    .padding(.horizontal, 12)
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
            } else {
                // Single persistent TextField NEVER unmounted between collapsed & expanded states!
                VStack(alignment: .leading, spacing: 0) {
                    // Integrated Doubao-style Edit Banner
                    if chat.isEditing {
                        editBanner
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    }

                    // Integrated Expanding `+` Tray (ONE seamless Liquid Glass container — zero detached sheet!)
                    if isPlusExpanded {
                        integratedPlusTray
                            .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .bottom)))
                    }

                    // Attachment Thumbnail Preview Strip
                    if !chat.attachments.isEmpty {
                        attachmentStrip
                            .padding(.top, 8)
                            .transition(.opacity.combined(with: .move(edge: .bottom)))
                    }

                    // Permanent Live Input Row
                    HStack(alignment: .center, spacing: 4) {
                        if !isExpanded {
                            Button {
                                togglePlus()
                            } label: {
                                Image(systemName: "plus")
                                    .font(.system(size: 18, weight: .medium))
                                    .foregroundStyle(.primary)
                                    .frame(width: 40, height: 40)
                                    .contentShape(Circle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("展开附件与快捷功能")
                        }

                        TextField(
                            chat.isEditing
                                ? "修改你的消息..."
                                : (chat.isStreaming ? "补充指令..." : "发消息或按住说话"),
                            text: $chat.inputText,
                            axis: .vertical
                        )
                        .lineLimit(isExpanded ? 1...6 : 1...1)
                        .font(.system(size: 16 * store.prefs.textScale))
                        .focused($isInputFocused)
                        .submitLabel(.return)
                        .padding(.horizontal, isExpanded ? 12 : 2)
                        .padding(.top, isExpanded ? (chat.attachments.isEmpty && !chat.isEditing && !isPlusExpanded ? 10 : 6) : 0)
                        .padding(.bottom, isExpanded ? 4 : 0)
                        .frame(minHeight: 40)

                        if !isExpanded {
                            if chat.isStreaming {
                                stopOrbButton(compact: true)
                            } else {
                                micControlButton(compact: true)
                            }
                        }
                    }
                    .padding(.horizontal, isExpanded ? 2 : 6)
                    .padding(.vertical, isExpanded ? 0 : 4)

                    // Expanded Bottom Toolbar Row
                    if isExpanded {
                        expandedToolbarRow
                            .padding(.horizontal, 6)
                            .padding(.bottom, 6)
                            .transition(.opacity.combined(with: .move(edge: .bottom)))
                    }
                }
                .background(
                    RoundedRectangle(cornerRadius: isExpanded ? UUSAYTheme.islandOuterRadius : 25, style: .continuous)
                        .fill(scheme == .dark ? Color(white: 0.08).opacity(0.28) : Color.white.opacity(0.22))
                )
                .uusayGlassRect(cornerRadius: isExpanded ? UUSAYTheme.islandOuterRadius : 25, interactive: false)
                .glassEffectID("composer-shell", in: glassNS)
                // Shorter, cleaner resting capsule that smoothly widens when focused/expanded!
                .padding(.horizontal, isExpanded ? 12 : 34)
            }
        }
        .padding(.top, 4)
        .padding(.bottom, 6)
        .animation(.spring(response: 0.34, dampingFraction: 0.85), value: isExpanded)
        .animation(.spring(response: 0.30, dampingFraction: 0.86), value: isPlusExpanded)
        .animation(.spring(response: 0.28, dampingFraction: 0.85), value: store.voice.isRecording)
        .animation(.spring(response: 0.28, dampingFraction: 0.85), value: store.chat.isEditing)
        .onChange(of: photoItems) { _, newItems in
            guard !newItems.isEmpty else { return }
            Task { await loadPhotos(newItems) }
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
                store.chat.cancelEditing()
                isInputFocused = false
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(UUSAYTheme.subtleFill(scheme)))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("取消修改")
        }
        .padding(.horizontal, 14)
        .padding(.top, 10)
        .padding(.bottom, 2)
    }

    // MARK: - Integrated Expanding `+` Tray (Zero Detached Sheet!)

    private var integratedPlusTray: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                trayTile("照片", symbol: "photo.on.rectangle") {
                    isPlusExpanded = false
                    showInlinePhotosPicker = true
                }
                trayTile("拍照", symbol: "camera") {
                    isPlusExpanded = false
                    isInputFocused = false
                    if UIImagePickerController.isSourceTypeAvailable(.camera) {
                        showCamera = true
                    } else {
                        store.showToast("当前设备不支持相机", isError: true)
                    }
                }
                trayTile("文件", symbol: "paperclip") {
                    isPlusExpanded = false
                    showFileImporter = true
                }
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    trayPill("扫描文档", symbol: "doc.viewfinder") {
                        isPlusExpanded = false
                        isInputFocused = false
                        if VNDocumentCameraViewController.isSupported {
                            showScanner = true
                        } else {
                            store.showToast("当前设备不支持文档扫描", isError: true)
                        }
                    }
                    trayPill("主机文件", symbol: "doc.badge.gearshape") {
                        isPlusExpanded = false
                        showHostFilePicker = true
                    }
                    trayPill("一键体检", symbol: "waveform.path.ecg") {
                        isPlusExpanded = false
                        store.chat.inputText = "请检查当前主机 5 个核心服务、内存占用与安全校验状态，给我简明结论。"
                        Task { await store.chat.send(store: store) }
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
                        .padding(.vertical, 7)
                        .background(
                            Capsule().fill(store.prefs.teamCollaborationEnabled ? store.prefs.accentTheme.color : UUSAYTheme.subtleFill(scheme))
                        )
                    }
                    .buttonStyle(.plain)
                }
            }

            Rectangle()
                .fill(UUSAYTheme.hairline(scheme))
                .frame(height: 0.6)
        }
        .padding(.horizontal, 10)
        .padding(.top, 10)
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
            .padding(.vertical, 7)
            .background(Capsule().fill(UUSAYTheme.subtleFill(scheme)))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Expanded Bottom Toolbar Row

    private var expandedToolbarRow: some View {
        HStack(spacing: 6) {
            Button {
                togglePlus()
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(.primary)
                    .rotationEffect(.degrees(isPlusExpanded ? 45 : 0))
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(UUSAYTheme.subtleFill(scheme)))
            }
            .buttonStyle(.plain)
            .frame(minWidth: 40, minHeight: 40)
            .accessibilityLabel(isPlusExpanded ? "收起功能面板" : "展开附件与快捷功能")

            // Compact 3-tier Permission Shield Menu (native iOS 26 Liquid Glass dropdown)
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
                        .font(.system(size: 12, weight: .semibold))
                    Text(store.rootTakeoverActive ? "接管" : store.autonomyMode.shortTitle)
                        .font(.caption.weight(.semibold))
                }
                .foregroundStyle(permColor)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Capsule().fill(permColor.opacity(0.12)))
                .frame(minHeight: 36)
                .contentShape(Capsule())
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

            Spacer(minLength: 4)

            if !store.chat.isEditing {
                micControlButton(compact: false)
            }

            if store.chat.isEditing {
                confirmEditOrbButton
            } else if store.chat.isStreaming && !canSend {
                stopOrbButton(compact: false)
            } else {
                sendOrbButton(enabled: canSend)
            }
        }
    }

    // MARK: - Action Orbs & Dual-Mode Mic (Tap OR Press-and-Hold + Slide-Up Cancel)

    private func micControlButton(compact: Bool) -> some View {
        Image(systemName: "mic")
            .font(.system(size: compact ? 17 : 16, weight: .medium))
            .foregroundStyle(compact ? .primary : .secondary)
            .frame(width: compact ? 40 : 36, height: compact ? 40 : 36)
            .contentShape(Circle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { val in
                        if holdDetectTask == nil && !didTriggerHold {
                            holdDetectTask = Task { @MainActor in
                                try? await Task.sleep(for: .milliseconds(260))
                                guard !Task.isCancelled else { return }
                                didTriggerHold = true
                                isPlusExpanded = false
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
            isPlusExpanded = false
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
        .frame(minWidth: 40, minHeight: 40)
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
        .frame(minWidth: 40, minHeight: 40)
        .accessibilityLabel("确认修改并重新生成")
    }

    private func stopOrbButton(compact: Bool) -> some View {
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
        .frame(minWidth: compact ? 40 : 40, minHeight: 40)
        .accessibilityLabel("停止生成")
    }

    // MARK: - Voice Recording Bar (Tap Dictation OR Hold-to-Speak)

    private var voiceRecordingBar: some View {
        let canceling = store.voice.isCancelingHold
        let barColor: Color = canceling ? .red : store.prefs.accentTheme.color
        return HStack(spacing: 12) {
            Button {
                HapticsEngine.voice(store.prefs)
                store.voice.cancel()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(UUSAYTheme.subtleFill(scheme)))
            }
            .buttonStyle(.plain)
            .frame(minWidth: 42, minHeight: 42)
            .accessibilityLabel("取消语音")

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 3) {
                    ForEach(Array(store.voice.audioLevels.enumerated()), id: \.offset) { _, lvl in
                        Capsule()
                            .fill(barColor)
                            .frame(width: 3, height: max(5, CGFloat(lvl) * 22))
                            .animation(.easeOut(duration: 0.10), value: lvl)
                    }
                    Spacer()
                }
                Text(
                    canceling
                        ? "松开手指，取消发送"
                        : (store.voice.transcript.isEmpty
                            ? (store.voice.isHoldMode ? "松开发送，上滑取消..." : "正在聆听...")
                            : store.voice.transcript)
                )
                .font(.caption)
                .foregroundStyle(canceling ? .red : (store.voice.transcript.isEmpty ? .secondary : .primary))
                .lineLimit(1)
            }

            Button {
                HapticsEngine.voice(store.prefs)
                finishVoice(forceAutoSend: false)
            } label: {
                Image(systemName: "checkmark")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(barColor))
            }
            .buttonStyle(.plain)
            .frame(minWidth: 42, minHeight: 42)
            .accessibilityLabel("完成语音输入")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .uusayGlassCapsule(interactive: false, tint: canceling ? Color.red.opacity(0.28) : nil)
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
                                    .frame(width: 62, height: 62)
                                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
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
                        }
                        .buttonStyle(.plain)
                        .offset(x: 6, y: -6)
                        .accessibilityLabel("移除附件 \(att.filename)")
                    }
                    .padding(.top, 6)
                    .padding(.trailing, 4)
                }
            }
            .padding(.horizontal, 10)
        }
    }

    // MARK: - Helpers

    private func togglePlus() {
        HapticsEngine.button(store.prefs, style: .light)
        withAnimation(.spring(response: 0.30, dampingFraction: 0.86)) {
            isPlusExpanded.toggle()
        }
    }

    private func startTapVoice() async {
        isPlusExpanded = false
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

private struct HostFileQuickAttachSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let onPick: (String) -> Void

    @State private var currentPath = "/root"
    @State private var entries: [FsEntry] = []
    @State private var loading = true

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
                        UUSAYCardDivider(leadingInset: 54)
                    }

                    if loading {
                        ProgressView()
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
