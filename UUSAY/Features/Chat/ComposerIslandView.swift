import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

private struct LightboxTarget: Identifiable {
    let id = UUID()
    let data: Data
    let name: String
}

/// 单壳输入岛（最终定稿）：
/// - 只有一个输入岛动态承载单行 / 最多 4 行 / 附件预览 / 语音聆听四种状态；
/// - `+` 直接唤出系统原生液态玻璃菜单（照片 / 拍照 / 文件），不再向上展开托盘；
/// - 权限「自主⌄」与「工作模式」位于输入岛上方的工具栏，不占用输入行；
/// - 输入超过 4 行后内部滚动，按钮固定在输入岛底部，整体始终贴底向上生长。
public struct ComposerIslandView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.colorScheme) private var scheme
    @FocusState.Binding var isInputFocused: Bool

    @State private var showCamera = false
    @State private var showPhotosSheet = false
    @State private var documentPresenter = DocumentPickerPresenter()
    @State private var lightbox: LightboxTarget?
    @State private var cameraDetent: PresentationDetent = .fraction(0.62)
    @State private var photoSelection: [PhotosPickerItem] = []
    @State private var restoreFocusAfterPicker = false
    @State private var isLoadingPhotos = false

    @State private var permissionPickerPresented = false
    @State private var restoreFocusAfterPermission = false

    @State private var voiceFlowActive = false
    @State private var isFinalizingVoice = false
    @State private var restoreFocusAfterVoice = false

    @State private var textViewHeight: CGFloat = 20
    @State private var textProxy = ComposerTextProxy()

    @ScaledMetric(relativeTo: .body) private var inputFontSize: CGFloat = 16

    public init(isInputFocused: FocusState<Bool>.Binding) {
        self._isInputFocused = isInputFocused
    }

    private static var contentSpring: Animation { .snappy(duration: 0.24, extraBounce: 0) }
    private static var heightSpring: Animation { .snappy(duration: 0.20, extraBounce: 0) }
    private static let shellRadius: CGFloat = UUSAYRadius.xl
    private static let singleLineHeight: CGFloat = 52
    private static let textVerticalPadding: CGFloat = 16
    private static let maxInputLines: Int = 4

    private var effectiveFontSize: CGFloat {
        inputFontSize * store.prefs.textScale
    }

    private var permColor: Color {
        UUSAYTheme.permissionColor(store.autonomyMode, rootTakeoverActive: store.rootTakeoverActive)
    }

    private var canSend: Bool {
        !store.chat.inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !store.chat.attachments.isEmpty
    }

    private var isVoiceSessionActive: Bool {
        voiceFlowActive || isFinalizingVoice || store.voice.isRecording
    }

    private var showsToolbar: Bool {
        guard !isVoiceSessionActive else { return false }
        return isInputFocused || canSend || store.chat.isEditing || store.chat.isStreaming || permissionPickerPresented
    }

    private var trailingReserve: CGFloat {
        if store.chat.isEditing { return UUSAYSize.control }
        if store.chat.isStreaming && !canSend { return UUSAYSize.control }
        return UUSAYSize.control + (canSend ? UUSAYSize.control : 0)
    }

    private var inputPlaceholder: String {
        if store.chat.isEditing { return "修改你的消息…" }
        if store.chat.isStreaming { return "补充指令…" }
        return "输入任务或问题……"
    }

    public var body: some View {
        VStack(spacing: 0) {
            if showsToolbar {
                toolbarRow
                    .padding(.horizontal, UUSAYSpacing.sm)
                    .padding(.bottom, 6)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }

            islandBody
                .padding(.horizontal, UUSAYSpacing.sm)
        }
        .animation(Self.contentSpring, value: showsToolbar)
        .animation(Self.contentSpring, value: store.chat.attachments.count)
        .animation(Self.contentSpring, value: isVoiceSessionActive)
        .animation(Self.heightSpring, value: textViewHeight)
        .animation(Self.contentSpring, value: canSend)
        .onChange(of: store.voice.isRecording) { _, recording in
            if !recording, !isFinalizingVoice {
                voiceFlowActive = false
            }
        }
        .onChange(of: store.voice.errorMessage) { _, message in
            guard let message, !message.isEmpty else { return }
            store.voice.errorMessage = nil
            isFinalizingVoice = false
            voiceFlowActive = false
            if store.voice.isRecording { store.voice.cancel() }
            store.showToast(message, isError: true)
        }
        .onChange(of: permissionPickerPresented) { _, presented in
            if !presented, restoreFocusAfterPermission {
                restoreFocusAfterPermission = false
                Task { @MainActor in
                    await Task.yield()
                    isInputFocused = true
                }
            }
        }
        .onChange(of: store.voice.autoCommittedText) { _, autoText in
            // 系统自行收尾：把识别文字插回当前光标位置，保留草稿，不自动发送。
            guard let autoText, !autoText.isEmpty else { return }
            store.voice.autoCommittedText = nil
            isFinalizingVoice = false
            voiceFlowActive = false
            insertDictatedText(autoText)
        }
        .sheet(isPresented: $showCamera, onDismiss: finishPickerPresentation) {
            CameraHalfSheetView { data, name in
                store.chat.attachments.append(PendingAttachment(filename: name, data: data, isImage: true, mimeType: "image/jpeg"))
            }
            .presentationDetents([.fraction(0.62), .large], selection: $cameraDetent)
            .presentationCornerRadius(UUSAYRadius.xxl)
            .presentationDragIndicator(.hidden)
            .presentationBackground(.black)
        }
        // Native system Photos picker sheet: Cancel/Add, search, albums, privacy
        // prompt, Face ID unlock and interactive swipe-to-dismiss are all supplied
        // by the system. Do not embed it in a custom detent sheet.
        .photosPicker(
            isPresented: $showPhotosSheet,
            selection: $photoSelection,
            maxSelectionCount: 10,
            selectionBehavior: .default,
            matching: .images,
            preferredItemEncoding: .current
        )
        .onChange(of: showPhotosSheet) { _, presented in
            if !presented { finishPickerPresentation() }
        }
        .onChange(of: photoSelection) { _, items in
            guard !items.isEmpty else { return }
            loadSelectedPhotos(items)
        }
        .fullScreenCover(item: $lightbox, onDismiss: finishPickerPresentation) { target in
            ImageLightboxView(data: target.data, filename: target.name)
        }
    }

    // MARK: - Toolbar Above the Island (Work Mode + Autonomy)

    private var toolbarRow: some View {
        HStack(spacing: UUSAYSpacing.xs) {
            workModeMenu
            Spacer(minLength: UUSAYSpacing.xs)
            permissionChip
        }
        .frame(height: 32)
    }

    private var workModeMenu: some View {
        let collaborating = store.prefs.teamCollaborationEnabled
        return Menu {
            Button {
                HapticsEngine.button(store.prefs, style: .light)
                store.prefs.teamCollaborationEnabled = false
            } label: {
                Label("标准模式", systemImage: collaborating ? "bolt.fill" : "checkmark")
            }
            Button {
                HapticsEngine.button(store.prefs, style: .soft)
                store.prefs.teamCollaborationEnabled = true
            } label: {
                Label("多代理协作", systemImage: collaborating ? "checkmark" : "person.2")
            }
        } label: {
            HStack(spacing: UUSAYSpacing.xxs) {
                Image(systemName: collaborating ? "person.2.fill" : "slider.horizontal.3")
                    .font(.system(size: 11, weight: .semibold))
                    .frame(width: 14, height: 14)
                Text("工作模式")
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .bold))
            }
            .foregroundStyle(collaborating ? store.prefs.accentTheme.color : Color.primary)
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background(
                Capsule().fill(collaborating ? store.prefs.accentTheme.color.opacity(0.14) : UUSAYTheme.subtleFill(scheme))
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("工作模式")
        .accessibilityValue(collaborating ? "多代理协作" : "标准模式")
        .accessibilityIdentifier("composer.workMode")
    }

    private var permissionChip: some View {
        Button {
            HapticsEngine.button(store.prefs, style: .light)
            restoreFocusAfterPermission = isInputFocused
            permissionPickerPresented = true
        } label: {
            HStack(spacing: UUSAYSpacing.xxs) {
                Image(systemName: store.rootTakeoverActive ? "flame.fill" : store.autonomyMode.symbolName)
                    .font(.system(size: 13, weight: .semibold))
                    .frame(width: 14, height: 14)
                Text(store.rootTakeoverActive ? "接管" : store.autonomyMode.shortTitle)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .bold))
            }
            .foregroundStyle(permColor)
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background(Capsule().fill(permColor.opacity(0.14)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .popover(isPresented: $permissionPickerPresented, attachmentAnchor: .rect(.bounds), arrowEdge: .bottom) {
            permissionPopover
                .presentationCompactAdaptation(.popover)
                .presentationBackground(.regularMaterial)
        }
        .accessibilityLabel("切换权限模式")
        .accessibilityValue(store.rootTakeoverActive ? "接管" : store.autonomyMode.title)
        .accessibilityIdentifier("composer.permission")
    }

    private var permissionPopover: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("权限模式")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, UUSAYSpacing.sm)
                .padding(.top, UUSAYSpacing.sm)
                .padding(.bottom, UUSAYSpacing.xs)

            ForEach(AutonomyMode.allCases) { mode in
                Button {
                    HapticsEngine.button(store.prefs, style: .light)
                    permissionPickerPresented = false
                    Task { await store.setAutonomyMode(mode) }
                } label: {
                    HStack(spacing: UUSAYSpacing.sm) {
                        Image(systemName: mode.symbolName)
                            .frame(width: UUSAYSize.icon16, height: UUSAYSize.icon16)
                            .foregroundStyle(store.autonomyMode == mode ? permColor : .secondary)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(mode.title)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.primary)
                            Text(mode.subtitle)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: UUSAYSpacing.xs)
                        if store.autonomyMode == mode {
                            Image(systemName: "checkmark")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(permColor)
                        }
                    }
                    .padding(.horizontal, UUSAYSpacing.sm)
                    .frame(minHeight: UUSAYSize.control)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.bottom, UUSAYSpacing.xs)
        .frame(width: 286)
    }

    // MARK: - Island Body

    @ViewBuilder
    private var islandBody: some View {
        VStack(alignment: .leading, spacing: 0) {
            if store.chat.isEditing, !isVoiceSessionActive {
                editBanner
            }

            if !store.chat.attachments.isEmpty, !isVoiceSessionActive {
                attachmentStrip
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }

            if isVoiceSessionActive {
                voiceRecordingRow
                    .transition(.opacity)
            } else {
                normalInputRow
                    .transition(.opacity)
            }
        }
        .uusayGlassRect(cornerRadius: Self.shellRadius, interactive: false)
    }

    // MARK: - Edit Banner

    private var editBanner: some View {
        HStack(spacing: UUSAYSpacing.xs) {
            Capsule()
                .fill(store.prefs.accentTheme.color)
                .frame(width: 4, height: UUSAYSpacing.md)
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
                    .frame(width: UUSAYSize.icon24, height: UUSAYSize.icon24)
                    .background(Circle().fill(UUSAYTheme.subtleFill(scheme)))
                    .frame(width: UUSAYSize.control, height: UUSAYSize.control)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("取消修改")
        }
        .padding(.horizontal, UUSAYSpacing.md)
        .padding(.top, UUSAYSpacing.xs)
        .padding(.bottom, UUSAYSpacing.xxs)
    }

    // MARK: - Normal Input Row (single line → 4 lines → internal scroll)

    private var normalInputRow: some View {
        @Bindable var chat = store.chat

        return HStack(alignment: .top, spacing: 0) {
            plusMenu

            ZStack(alignment: .bottomTrailing) {
                ComposerTextView(
                    text: $chat.inputText,
                    contentHeight: $textViewHeight,
                    fontSize: effectiveFontSize,
                    maxLines: Self.maxInputLines,
                    isFocused: $isInputFocused,
                    proxy: textProxy
                )
                .frame(height: max(textViewHeight, 20))
                .padding(.vertical, Self.textVerticalPadding)
                .padding(.leading, 2)
                .padding(.trailing, trailingReserve + UUSAYSpacing.xxs)
                .overlay(alignment: .topLeading) {
                    if chat.inputText.isEmpty {
                        Text(inputPlaceholder)
                            .font(.system(size: effectiveFontSize))
                            .foregroundStyle(Color(uiColor: .placeholderText))
                            .lineLimit(1)
                            .padding(.top, Self.textVerticalPadding)
                            .padding(.leading, 2)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }

                trailingInputControls
                    .frame(height: UUSAYSize.control, alignment: .bottom)
                    .padding(.bottom, UUSAYSpacing.xxs)
            }
            .frame(minHeight: Self.singleLineHeight, alignment: .top)
        }
        .frame(minHeight: Self.singleLineHeight)
        .padding(.horizontal, UUSAYSpacing.xs)
    }

    private var plusMenu: some View {
        Menu {
            Button {
                beginPickerPresentation()
                showPhotosSheet = true
            } label: {
                Label("照片", systemImage: "photo.on.rectangle")
            }

            Button {
                beginPickerPresentation()
                if UIImagePickerController.isSourceTypeAvailable(.camera) {
                    showCamera = true
                } else {
                    finishPickerPresentation()
                    store.showToast("当前设备不支持相机", isError: true)
                }
            } label: {
                Label("拍照", systemImage: "camera")
            }

            Button {
                beginPickerPresentation()
                presentDocumentPicker()
            } label: {
                Label("文件", systemImage: "paperclip")
            }
        } label: {
            Image(systemName: "plus")
                .font(.system(size: UUSAYSize.icon16, weight: .medium))
                .foregroundStyle(.primary)
                .frame(width: UUSAYSize.control, height: UUSAYSize.control)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .tint(.primary)
        .padding(.top, UUSAYSpacing.xxs)
        .accessibilityLabel("添加照片、拍照或文件")
        .accessibilityIdentifier("composer.plus")
    }

    @ViewBuilder
    private var trailingInputControls: some View {
        if store.chat.isEditing {
            confirmEditOrbButton
        } else if store.chat.isStreaming && !canSend {
            stopOrbButton
        } else {
            HStack(spacing: 0) {
                micControlButton
                if canSend {
                    sendOrbButton(enabled: true)
                        .transition(.opacity.combined(with: .scale(scale: 0.86)))
                }
            }
        }
    }

    // MARK: - Action Buttons

    private var micControlButton: some View {
        Button {
            HapticsEngine.voice(store.prefs)
            restoreFocusAfterVoice = isInputFocused
            voiceFlowActive = true
            Task { await startTapVoice() }
        } label: {
            Image(systemName: "mic")
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(.primary)
                .frame(width: UUSAYSize.control, height: UUSAYSize.control)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("语音输入")
        .accessibilityIdentifier("composer.mic")
    }

    private func sendOrbButton(enabled: Bool) -> some View {
        Button {
            if store.prefs.dismissKeyboardOnSend { isInputFocused = false }
            Task { await store.chat.send(store: store) }
        } label: {
            Image(systemName: "arrow.up")
                .font(.system(size: UUSAYSize.icon16, weight: .bold))
                .foregroundStyle(enabled ? Color.white : Color.secondary)
                .frame(width: UUSAYSize.icon32, height: UUSAYSize.icon32)
                .background(
                    Circle().fill(enabled ? store.prefs.accentTheme.color : UUSAYTheme.subtleFill(scheme))
                )
                .frame(width: UUSAYSize.control, height: UUSAYSize.control)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(store.chat.isStreaming ? "发送补充指令" : "发送消息")
        .accessibilityIdentifier("composer.send")
    }

    private var confirmEditOrbButton: some View {
        let enabled = !store.chat.inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return Button {
            isInputFocused = false
            Task { await store.chat.commitEditAndRegenerate(store: store) }
        } label: {
            Image(systemName: "checkmark")
                .font(.system(size: UUSAYSize.icon16, weight: .bold))
                .foregroundStyle(enabled ? Color.white : Color.secondary)
                .frame(width: UUSAYSize.icon32, height: UUSAYSize.icon32)
                .background(
                    Circle().fill(enabled ? store.prefs.accentTheme.color : UUSAYTheme.subtleFill(scheme))
                )
                .frame(width: UUSAYSize.control, height: UUSAYSize.control)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel("确认修改并重新生成")
    }

    private var stopOrbButton: some View {
        Button {
            HapticsEngine.warning(store.prefs)
            store.chat.stopStreaming(api: store.api)
            store.showToast("已停止生成")
        } label: {
            RoundedRectangle(cornerRadius: UUSAYSpacing.xxs, style: .continuous)
                .fill(scheme == .dark ? Color.black : Color.white)
                .frame(width: UUSAYSpacing.sm, height: UUSAYSpacing.sm)
                .frame(width: UUSAYSize.icon32, height: UUSAYSize.icon32)
                .background(Circle().fill(Color.primary))
                .frame(width: UUSAYSize.control, height: UUSAYSize.control)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("停止生成")
    }

    // MARK: - Voice Recording State (in-place inside the same island)

    private var voiceStatusCaption: String {
        if isFinalizingVoice { return "正在整理…" }
        if store.voice.isRecording { return "正在聆听" }
        return "正在准备…"
    }

    private var voiceRecordingRow: some View {
        let barColor = store.prefs.accentTheme.color
        return VStack(spacing: 2) {
            HStack(spacing: 0) {
                Button {
                    HapticsEngine.voice(store.prefs)
                    cancelVoiceSession()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.primary)
                        .frame(width: 34, height: 34)
                        .background(Circle().fill(UUSAYTheme.subtleFill(scheme)))
                        .frame(width: UUSAYSize.control, height: UUSAYSize.control)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("取消语音")
                .accessibilityIdentifier("composer.voice.cancel")

                Spacer(minLength: 0)

                HStack(alignment: .center, spacing: 2.5) {
                    ForEach(Array(store.voice.audioLevels.enumerated()), id: \.offset) { _, lvl in
                        Capsule()
                            .fill(barColor)
                            .frame(width: 3, height: max(4, CGFloat(lvl) * 24))
                            .animation(.easeOut(duration: 0.10), value: lvl)
                    }
                }
                .frame(width: 86, height: 28, alignment: .center)
                .clipped()

                Spacer(minLength: 0)

                Button {
                    HapticsEngine.voice(store.prefs)
                    finishVoice()
                } label: {
                    Image(systemName: "checkmark")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 34, height: 34)
                        .background(Circle().fill(barColor))
                        .frame(width: UUSAYSize.control, height: UUSAYSize.control)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("完成语音输入")
                .accessibilityIdentifier("composer.voice.confirm")
            }

            Text(voiceStatusCaption)
                .font(.caption.weight(.medium))
                .foregroundStyle(UUSAYTheme.secondaryText(scheme))
                .frame(maxWidth: .infinity, alignment: .center)
        }
        .padding(.top, 6)
        .padding(.bottom, 8)
        .padding(.horizontal, 4)
        .frame(maxWidth: .infinity)
        .accessibilityIdentifier("composer.voice")
    }

    // MARK: - Attachment Preview Strip

    private var attachmentStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: UUSAYSpacing.xs) {
                ForEach(store.chat.attachments) { att in
                    if att.isImage {
                        imageAttachmentChip(att)
                    } else {
                        fileAttachmentChip(att)
                    }
                }
            }
            .padding(.horizontal, UUSAYSpacing.xs)
            .padding(.top, 6)
            .padding(.bottom, 4)
        }
        .scrollIndicators(.hidden)
        .frame(height: 56)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(UUSAYTheme.hairline(scheme))
                .frame(height: 0.6)
                .padding(.horizontal, UUSAYSpacing.xs)
        }
    }

    private func imageAttachmentChip(_ att: PendingAttachment) -> some View {
        ZStack(alignment: .topTrailing) {
            Button {
                beginPickerPresentation()
                lightbox = LightboxTarget(data: att.data, name: att.filename)
            } label: {
                AttachmentThumbnailView(att: att, size: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("查看附件 \(att.filename)")

            Button {
                removeAttachment(att)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 20, height: 20)
                    .background(Circle().fill(Color.black.opacity(0.78)))
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.9), lineWidth: 1))
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .offset(x: 4, y: -4)
            .accessibilityLabel("移除附件 \(att.filename)")
        }
        .frame(width: 46, height: 46)
    }

    private func fileAttachmentChip(_ att: PendingAttachment) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "doc.text")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.primary)
                .frame(width: 16, height: 16)
            Text(att.filename)
                .font(.caption.weight(.medium))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: 140, alignment: .leading)
            Button {
                removeAttachment(att)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("移除附件 \(att.filename)")
        }
        .padding(.leading, 10)
        .padding(.trailing, 2)
        .frame(height: 40)
        .background(Capsule().fill(UUSAYTheme.subtleFill(scheme)))
        .overlay(Capsule().strokeBorder(UUSAYTheme.hairline(scheme), lineWidth: 0.6))
    }

    private func removeAttachment(_ att: PendingAttachment) {
        withAnimation(UUSAYMotion.quick) {
            store.chat.attachments.removeAll { $0.id == att.id }
        }
    }

    // MARK: - Helpers

    private func beginPickerPresentation() {
        restoreFocusAfterPicker = isInputFocused
    }

    private func finishPickerPresentation() {
        guard restoreFocusAfterPicker else { return }
        restoreFocusAfterPicker = false
        Task { @MainActor in
            await Task.yield()
            isInputFocused = true
        }
    }

    private func presentDocumentPicker() {
        documentPresenter.present(allowsMultipleSelection: true) { result in
            finishPickerPresentation()
            handleFilePickerResult(result)
        }
    }

    private func loadSelectedPhotos(_ items: [PhotosPickerItem]) {
        guard !isLoadingPhotos else { return }
        isLoadingPhotos = true
        photoSelection = []
        Task { @MainActor in
            var attachments: [PendingAttachment] = []
            var failed = 0
            for (index, item) in items.enumerated() {
                guard let raw = try? await item.loadTransferable(type: Data.self), !raw.isEmpty else {
                    failed += 1
                    continue
                }
                let data = UIImage(data: raw)?.uusayJPEGData() ?? raw
                let name = "img_\(Int(Date().timeIntervalSince1970))_\(index)_\(Int.random(in: 100...999)).jpg"
                attachments.append(PendingAttachment(filename: name, data: data, isImage: true, mimeType: "image/jpeg"))
            }
            isLoadingPhotos = false
            if !attachments.isEmpty {
                store.chat.attachments.append(contentsOf: attachments)
            }
            if failed > 0 {
                store.showToast("有 \(failed) 张照片无法读取，已跳过", isError: true)
            }
        }
    }

    private func handleFilePickerResult(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let error):
            if (error as? CancellationError) != nil { return }
            let ns = error as NSError
            if ns.domain == NSCocoaErrorDomain && ns.code == NSUserCancelledError { return }
            store.showToast("无法打开文件：\(error.localizedDescription)", isError: true)
        case .success(let urls):
            guard !urls.isEmpty else { return }
            Task { @MainActor in
                var attachments: [PendingAttachment] = []
                var failed = 0
                for url in urls {
                    // asCopy: true hands us a private copy inside the app sandbox.
                    // No security-scoped bookmark or provider permission is needed.
                    let raw = await Task.detached(priority: .userInitiated) {
                        try? Data(contentsOf: url, options: .mappedIfSafe)
                    }.value
                    guard let raw, !raw.isEmpty else {
                        failed += 1
                        continue
                    }
                    let ext = url.pathExtension.lowercased()
                    let contentType = UTType(filenameExtension: ext)
                    let isImg = contentType?.conforms(to: .image) ?? false
                    if isImg, let jpeg = UIImage(data: raw)?.uusayJPEGData() {
                        let base = url.deletingPathExtension().lastPathComponent
                        attachments.append(PendingAttachment(
                            filename: "\(base).jpg",
                            data: jpeg,
                            isImage: true,
                            mimeType: "image/jpeg"
                        ))
                    } else {
                        attachments.append(PendingAttachment(
                            filename: url.lastPathComponent,
                            data: raw,
                            isImage: isImg,
                            mimeType: contentType?.preferredMIMEType ?? "application/octet-stream"
                        ))
                    }
                }
                if !attachments.isEmpty {
                    store.chat.attachments.append(contentsOf: attachments)
                }
                if failed > 0 || attachments.isEmpty {
                    store.showToast(failed > 0 ? "有 \(failed) 个文件无法读取，已跳过" : "没有可添加的文件", isError: true)
                }
            }
        }
    }

    // MARK: - Voice State Machine (tap mic → listen in place → confirm inserts at cursor)

    private func startTapVoice() async {
        guard !isFinalizingVoice else { return }
        isInputFocused = false
        voiceFlowActive = true
        let ok = await store.voice.start(localeIdentifier: store.prefs.voiceLocale, holdMode: false)
        if !ok {
            voiceFlowActive = false
            if let err = store.voice.errorMessage {
                store.voice.errorMessage = nil
                store.showToast(err, isError: true)
            }
        }
    }

    private func cancelVoiceSession() {
        isFinalizingVoice = false
        if store.voice.isRecording || voiceFlowActive {
            store.voice.cancel()
        }
        store.voice.isCancelingHold = false
        voiceFlowActive = false
        if restoreFocusAfterVoice {
            restoreFocusAfterVoice = false
            isInputFocused = true
        }
    }

    private func finishVoice() {
        guard !isFinalizingVoice else { return }
        isFinalizingVoice = true
        Task { @MainActor in
            let text = await store.voice.stopAndCollect()
            isFinalizingVoice = false
            voiceFlowActive = false
            guard !text.isEmpty else {
                store.showToast("没有识别到语音内容", isError: true)
                return
            }
            insertDictatedText(text)
        }
    }

    /// 把识别结果插入光标位置（没有光标记录时追加到草稿末尾），保留原草稿且不自动发送。
    private func insertDictatedText(_ text: String) {
        let current = store.chat.inputText
        let ns = current as NSString
        let rawRange = textProxy.lastSelection ?? NSRange(location: ns.length, length: 0)
        let location = max(0, min(rawRange.location == NSNotFound ? ns.length : rawRange.location, ns.length))
        let length = max(0, min(rawRange.length, ns.length - location))
        let safeRange = NSRange(location: location, length: length)
        let updated = ns.replacingCharacters(in: safeRange, with: text)
        let newCursor = location + (text as NSString).length
        textProxy.pendingSelection = NSRange(location: newCursor, length: 0)
        store.chat.inputText = updated
        isInputFocused = true
    }
}

// MARK: - UIKit Multiline Text View (max 4 visible lines, internal scroll, cursor-aware)

@MainActor
final class ComposerTextProxy {
    weak var textView: UITextView?
    var lastSelection: NSRange?
    var pendingSelection: NSRange?
}

private struct ComposerTextView: UIViewRepresentable {
    @Binding var text: String
    @Binding var contentHeight: CGFloat
    let fontSize: CGFloat
    let maxLines: Int
    let isFocused: FocusState<Bool>.Binding
    let proxy: ComposerTextProxy

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> AutoSizingTextView {
        let tv = AutoSizingTextView()
        tv.delegate = context.coordinator
        tv.backgroundColor = .clear
        tv.isOpaque = false
        tv.textColor = .label
        tv.textContainerInset = .zero
        tv.textContainer.lineFragmentPadding = 0
        tv.textContainer.widthTracksTextView = true
        tv.isScrollEnabled = true
        tv.alwaysBounceVertical = false
        tv.showsVerticalScrollIndicator = false
        tv.isDirectionalLockEnabled = true
        tv.font = .systemFont(ofSize: fontSize)
        tv.text = text
        tv.accessibilityIdentifier = "composer.input"
        tv.accessibilityLabel = "输入消息"
        tv.onWidthChange = { [weak coordinator = context.coordinator] in
            coordinator?.scheduleRecalculate()
        }
        context.coordinator.textView = tv
        proxy.textView = tv
        context.coordinator.applyPendingSelection()
        DispatchQueue.main.async {
            context.coordinator.recalculate()
            context.coordinator.syncFocus()
        }
        return tv
    }

    func updateUIView(_ uiView: AutoSizingTextView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.textView = uiView
        proxy.textView = uiView
        context.coordinator.applyFontIfNeeded()
        context.coordinator.syncText()
        context.coordinator.applyPendingSelection()
        context.coordinator.syncFocus()
        context.coordinator.recalculate()
    }

    @MainActor
    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: ComposerTextView
        weak var textView: AutoSizingTextView?
        private var lastRecalcWidth: CGFloat = 0
        private var recalcScheduled = false
        private var applyingExternalText = false

        init(_ parent: ComposerTextView) {
            self.parent = parent
        }

        func applyFontIfNeeded() {
            guard let textView else { return }
            let font = UIFont.systemFont(ofSize: parent.fontSize)
            if textView.font?.pointSize != font.pointSize {
                textView.font = font
                recalcScheduled = false
                recalculate()
            }
        }

        func syncText() {
            guard let textView else { return }
            guard textView.text != parent.text else { return }
            applyingExternalText = true
            textView.text = parent.text
            applyingExternalText = false
            let length = (parent.text as NSString).length
            let current = textView.selectedRange
            if current.location == NSNotFound || current.location > length {
                textView.selectedRange = NSRange(location: length, length: 0)
            } else if current.location + current.length > length {
                textView.selectedRange = NSRange(location: current.location, length: max(0, length - current.location))
            }
        }

        func applyPendingSelection() {
            guard let textView, let pending = parent.proxy.pendingSelection else { return }
            let length = ((textView.text ?? "") as NSString).length
            let location = max(0, min(pending.location == NSNotFound ? length : pending.location, length))
            let range = NSRange(location: location, length: 0)
            textView.selectedRange = range
            parent.proxy.lastSelection = range
            parent.proxy.pendingSelection = nil
            DispatchQueue.main.async { [weak textView] in
                textView?.scrollRangeToVisible(range)
            }
        }

        func syncFocus() {
            guard let textView else { return }
            let wantsFocus = parent.isFocused.wrappedValue
            if wantsFocus, !textView.isFirstResponder {
                DispatchQueue.main.async { [weak self, weak textView] in
                    guard let self, let textView else { return }
                    if self.parent.isFocused.wrappedValue, !textView.isFirstResponder {
                        textView.becomeFirstResponder()
                    }
                }
            } else if !wantsFocus, textView.isFirstResponder {
                DispatchQueue.main.async { [weak self, weak textView] in
                    guard let self, let textView else { return }
                    if !self.parent.isFocused.wrappedValue, textView.isFirstResponder {
                        textView.resignFirstResponder()
                    }
                }
            }
        }

        func scheduleRecalculate() {
            guard !recalcScheduled else { return }
            recalcScheduled = true
            DispatchQueue.main.async { [weak self] in
                self?.recalcScheduled = false
                self?.recalculate()
            }
        }

        func recalculate() {
            guard let textView else { return }
            let width = textView.bounds.width
            guard width > 1 else {
                scheduleRecalculate()
                return
            }
            lastRecalcWidth = width
            let font = textView.font ?? UIFont.systemFont(ofSize: parent.fontSize)
            let maxHeight = ceil(font.lineHeight * CGFloat(parent.maxLines))
            let minHeight = ceil(font.lineHeight)

            let wasScrollEnabled = textView.isScrollEnabled
            let savedOffset = textView.contentOffset
            textView.isScrollEnabled = false
            let fitting = textView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
            let clamped = min(max(ceil(fitting), minHeight), maxHeight)
            let needsScroll = fitting > maxHeight + 0.5
            textView.isScrollEnabled = needsScroll

            if needsScroll, wasScrollEnabled {
                textView.contentOffset = savedOffset
            }

            if abs(clamped - parent.contentHeight) > 0.5 {
                let next = clamped
                DispatchQueue.main.async { [weak self] in
                    self?.parent.contentHeight = next
                }
            }
        }

        func textViewDidBeginEditing(_ textView: UITextView) {
            if !parent.isFocused.wrappedValue {
                parent.isFocused.wrappedValue = true
            }
            applyPendingSelection()
        }

        func textViewDidEndEditing(_ textView: UITextView) {
            if parent.isFocused.wrappedValue {
                parent.isFocused.wrappedValue = false
            }
        }

        func textViewDidChange(_ textView: UITextView) {
            if !applyingExternalText, textView.text != parent.text {
                parent.text = textView.text
            }
            recalculate()
            if textView.isScrollEnabled {
                textView.scrollRangeToVisible(textView.selectedRange)
            }
        }

        func textViewDidChangeSelection(_ textView: UITextView) {
            guard textView.isFirstResponder else { return }
            parent.proxy.lastSelection = textView.selectedRange
        }
    }
}

private final class AutoSizingTextView: UITextView {
    var onWidthChange: (() -> Void)?
    private var lastLayoutWidth: CGFloat = 0

    override func layoutSubviews() {
        super.layoutSubviews()
        guard abs(bounds.width - lastLayoutWidth) > 0.5 else { return }
        lastLayoutWidth = bounds.width
        onWidthChange?()
    }
}

private struct AttachmentThumbnailView: View {
    let att: PendingAttachment
    let size: CGFloat
    @State private var image: UIImage?

    init(att: PendingAttachment, size: CGFloat = 44) {
        self.att = att
        self.size = size
    }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: UUSAYRadius.sm, style: .continuous)
                .fill(Color(uiColor: .secondarySystemFill))
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: "photo")
                    .font(.system(size: 16))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: UUSAYRadius.sm, style: .continuous))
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