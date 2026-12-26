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

    @Namespace private var mediaNS
    @State private var showCamera = false
    @State private var showPhotosSheet = false
    @State private var showScanner = false
    @State private var showHostFilePicker = false
    @State private var documentPresenter = DocumentPickerPresenter()
    @State private var lightbox: LightboxTarget?
    @State private var cameraDetent: PresentationDetent = .fraction(0.62)
    @State private var photoSelection: [PhotosPickerItem] = []
    @State private var keepControlsExpanded = false
    @State private var restoreFocusAfterPicker = false
    @State private var isLoadingPhotos = false

    @ScaledMetric(relativeTo: .caption) private var permissionChipWidth: CGFloat = 64

    // Permission popover keeps the composer engaged while the system menu opens.
    @State private var permissionPickerPresented = false
    @State private var restoreFocusAfterPermission = false

    // Press-and-hold voice gesture state (UIKit long-press recognizer survives row swaps).
    @State private var holdStartedTask: Task<Void, Never>?
    @State private var holdStartInFlight = false
    @State private var pendingHoldRelease = false
    @State private var isMicTouchDown = false
    @State private var holdTriggered = false
    @State private var voiceFlowActive = false
    @State private var isFinalizingVoice = false

    public init(isInputFocused: FocusState<Bool>.Binding, isPlusExpanded: Binding<Bool>) {
        self._isInputFocused = isInputFocused
        self._isPlusExpanded = isPlusExpanded
    }

    // One shared curve for width/tray/voice transitions: mixing two springs caused
    // the island to wobble when the keyboard was already up.
    private static var contentSpring: Animation { .snappy(duration: 0.26, extraBounce: 0) }
    private static let shellRadius: CGFloat = UUSAYRadius.xl
    // Exact natural height of the tray: 64 tile + 12 + 44 chip row + 12 + 0.6
    // divider + 12 spacing + 12 top + 8 bottom.
    private static let trayHeight: CGFloat = UUSAYSize.tile + UUSAYSpacing.sm + UUSAYSize.control + UUSAYSpacing.sm + 0.6 + UUSAYSpacing.sm + UUSAYSpacing.xs
    private static let voiceStatusHeight: CGFloat = 24

    private var shellShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: Self.shellRadius, style: .continuous)
    }

    private var permColor: Color {
        UUSAYTheme.permissionColor(store.autonomyMode, rootTakeover: store.rootTakeoverActive)
    }

    private var canSend: Bool {
        !store.chat.inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !store.chat.attachments.isEmpty
    }

    /// Idle = short capsule (+ / text / mic). Focus, draft text, attachments,
    /// editing, streaming or the + tray reveal the wider permission/send controls.
    /// Voice mode deliberately does NOT change the horizontal shell width, so
    /// pressing the mic never shifts the control out from under the finger.
    private var showsExpandedControls: Bool {
        isInputFocused || store.chat.isEditing || canSend || isPlusExpanded || store.chat.isStreaming || keepControlsExpanded || permissionPickerPresented
    }

    /// Visible voice surface includes the preparation window (touch-down, touch
    /// timer, permission/startup). It appears immediately on press instead of
    /// waiting for `isRecording`, so the gesture never feels dead.
    private var isVoiceSessionActive: Bool {
        voiceFlowActive || isFinalizingVoice || store.voice.isRecording
    }

    private static func clamp(_ value: CGFloat) -> CGFloat {
        max(0, min(1, value))
    }

    @ViewBuilder
    private func islandBody(expanded: CGFloat, tray: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            // Integrated Doubao-style Edit Banner
            if store.chat.isEditing {
                editBanner
            }

            // The `+` tray lives INSIDE the same glass shell and is revealed by
            // moving only the shell's TOP edge upward. Keep the tray at its natural
            // height and clip it inside a window whose height is the interpolated
            // tray progress. Its tiles/chips are therefore laid out at full size
            // every frame and simply uncovered from the bottom of the shell.
            integratedPlusTray
                .fixedSize(horizontal: false, vertical: true)
                .frame(height: Self.trayHeight * tray, alignment: .bottom)
                .clipped()
                .opacity(tray)
                .allowsHitTesting(isPlusExpanded)
                .accessibilityHidden(!isPlusExpanded)

            // Voice mode extends the same island upward with a slim status strip.
            voiceStatusStrip
                .frame(height: isVoiceSessionActive ? Self.voiceStatusHeight : 0, alignment: .bottom)
                .clipped()
                .opacity(isVoiceSessionActive ? 1 : 0)
                .allowsHitTesting(false)
                .accessibilityHidden(!isVoiceSessionActive)

            // Attachment Thumbnail Preview Strip
            if !store.chat.attachments.isEmpty {
                attachmentStrip
            }

            // The normal row remains mounted and interactive underneath while
            // recording, so the UIKit long-press recognizer on the mic keeps
            // receiving move/end events even after the voice row appears on top.
            // This is what makes release-to-send and slide-up cancel reliable.
            inputRow(expanded: expanded, tray: tray)
        }
        .uusayGlassRect(cornerRadius: Self.shellRadius, interactive: false)
        .padding(
            .horizontal,
            UUSAYSpacing.xxl + (UUSAYSpacing.sm - UUSAYSpacing.xxl) * expanded
        )
        .padding(.top, UUSAYSpacing.xxs)
        .padding(.bottom, UUSAYSpacing.xs)
    }

    public var body: some View {
        // Animate one explicit pair of progress values instead of letting the
        // layout system discover a dozen independent frame changes inside the
        // island. SwiftUI interpolates these two numbers every display frame and
        // calls `islandBody` with the intermediate values, so the shell height,
        // tray window, input row, chip slot and + rotation are all driven by the
        // exact same clock — no leaf view can drift, compress or escape the shell.
        ComposerShell(
            expandedProgress: showsExpandedControls ? 1 : 0,
            trayProgress: isPlusExpanded ? 1 : 0
        ) { expanded, tray in
            islandBody(expanded: Self.clamp(expanded), tray: Self.clamp(tray))
        }
        .animation(Self.contentSpring, value: showsExpandedControls)
        .animation(Self.contentSpring, value: isPlusExpanded)
        .animation(Self.contentSpring, value: store.chat.attachments.count)
        .animation(Self.contentSpring, value: isVoiceSessionActive)
        .onChange(of: isInputFocused) { _, focused in
            // Focusing the field folds the attachment tray away; the tray and
            // permission chip animate through the same layout transaction as
            // every other expanded-controls change.
            if focused, isPlusExpanded {
                isPlusExpanded = false
            }
        }
        .onChange(of: store.voice.isRecording) { _, recording in
            if !recording, !holdStartInFlight, !isMicTouchDown, !isFinalizingVoice {
                voiceFlowActive = false
            }
        }
        .onChange(of: store.voice.errorMessage) { _, message in
            guard let message, !message.isEmpty, !holdStartInFlight else { return }
            store.voice.errorMessage = nil
            holdStartedTask?.cancel()
            holdStartedTask = nil
            holdTriggered = false
            pendingHoldRelease = false
            isMicTouchDown = false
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
            // 系统识别自行收尾时，把已识别出的文字自动落回输入框，避免语音条消失、内容丢失。
            guard let autoText, !autoText.isEmpty else { return }
            store.voice.autoCommittedText = nil
            holdStartedTask?.cancel()
            holdStartedTask = nil
            holdTriggered = false
            pendingHoldRelease = false
            isMicTouchDown = false
            voiceFlowActive = false
            let cur = store.chat.inputText
            store.chat.inputText = cur.isEmpty ? autoText : "\(cur) \(autoText)"
            if store.prefs.voiceAutoSend {
                Task { await store.chat.send(store: store) }
            } else {
                isInputFocused = true
            }
        }
        .sheet(isPresented: $showCamera, onDismiss: finishPickerPresentation) {
            CameraHalfSheetView { data, name in
                store.chat.attachments.append(PendingAttachment(filename: name, data: data, isImage: true, mimeType: "image/jpeg"))
            }
            .presentationDetents([.fraction(0.62), .large], selection: $cameraDetent)
            .presentationCornerRadius(UUSAYRadius.xxl)
            .presentationDragIndicator(.hidden)
            .presentationBackground(.black)
            .navigationTransition(.zoom(sourceID: "camera-entry", in: mediaNS))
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
        .fullScreenCover(isPresented: $showScanner, onDismiss: finishPickerPresentation) {
            DocumentScannerView { pages in
                for (idx, data) in pages.enumerated() {
                    let name = "scan_\(Int(Date().timeIntervalSince1970))_\(idx + 1).jpg"
                    store.chat.attachments.append(PendingAttachment(filename: name, data: data, isImage: true, mimeType: "image/jpeg"))
                }
            }
            .ignoresSafeArea()
        }
        .sheet(isPresented: $showHostFilePicker, onDismiss: finishPickerPresentation) {
            HostFileQuickAttachSheet { filePath in
                let cur = store.chat.inputText
                store.chat.inputText = cur.isEmpty ? "请查看主机文件 `\(filePath)` 并分析：" : "\(cur) `\(filePath)`"
                isInputFocused = true
            }
        }
        .fullScreenCover(item: $lightbox, onDismiss: finishPickerPresentation) { target in
            ImageLightboxView(data: target.data, filename: target.name)
        }
    }

    // MARK: - Edit Banner (Doubao Ref Photo 1)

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
        .padding(.top, UUSAYSpacing.sm)
        .padding(.bottom, UUSAYSpacing.xxs)
    }

    // MARK: - Single Permanent Input Row (Normal ↔ Voice)

    private func inputRow(expanded: CGFloat, tray: CGFloat) -> some View {
        ZStack(alignment: .trailing) {
            // Keep the normal row fully interactive underneath while recording:
            // disabling hit testing here would cancel the in-flight UIKit gesture
            // on the mic the moment voice UI appears. The voice row on top wins
            // new touches, while the active mic gesture keeps receiving move/end.
            normalInputRow(expanded: expanded, tray: tray)
                .opacity(isVoiceSessionActive ? 0 : 1)
                .accessibilityHidden(isVoiceSessionActive)
            if isVoiceSessionActive {
                voiceRecordingRow
                    .transition(.opacity)
            }
        }
        .frame(minHeight: UUSAYSize.control + UUSAYSpacing.xs)
    }

    @ScaledMetric(relativeTo: .body) private var inputFontSize: CGFloat = 16

    private func normalInputRow(expanded: CGFloat, tray: CGFloat) -> some View {
        @Bindable var chat = store.chat

        return HStack(alignment: .bottom, spacing: 0) {
            // `+` is always resident in the row — never migrates to another toolbar.
            Button {
                togglePlus()
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: UUSAYSize.icon16, weight: .medium))
                    .foregroundStyle(.primary)
                    .rotationEffect(.degrees(45 * tray))
                    .frame(width: UUSAYSize.control, height: UUSAYSize.control)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isPlusExpanded ? "收起功能面板" : "展开附件与快捷功能")
            .accessibilityIdentifier("composer.plus")

            TextField(
                chat.isEditing
                    ? "修改你的消息..."
                    : (chat.isStreaming ? "补充指令..." : "发消息或按住说话"),
                text: $chat.inputText,
                axis: .vertical
            )
            .lineLimit(1...6)
            .font(.system(size: inputFontSize * store.prefs.textScale))
            .focused($isInputFocused)
            .accessibilityIdentifier("composer.input")
            .submitLabel(.return)
            .padding(.vertical, UUSAYSpacing.sm)
            .frame(minHeight: UUSAYSize.control)

            if !chat.isEditing {
                // Always mounted, revealed by width from the trailing edge. Focus,
                // typing and the + tray all drive the exact same layout animation,
                // so the chip grows in place instead of flying in from a corner.
                permissionChipSlot(progress: expanded)
            }

            // Voice is never removed by expansion. It yields the trailing slot
            // only when there is an actual send/stop/confirm action to show.
            trailingInputControl
        }
        .padding(.horizontal, UUSAYSpacing.xs)
        .padding(.vertical, UUSAYSpacing.xxs)
    }

    @ViewBuilder
    private var trailingInputControl: some View {
        if store.chat.isEditing {
            confirmEditOrbButton
        } else if store.chat.isStreaming && !canSend {
            stopOrbButton
        } else if canSend {
            sendOrbButton(enabled: true)
        } else {
            micControlButton
        }
    }

    // MARK: - Permission Chip (popover keeps focus & expanded controls stable)

    private func permissionChipSlot(progress: CGFloat) -> some View {
        // The slot reserves the final trailing space from the same animated
        // progress as the shell, and the chip scales/fades from its own trailing
        // anchor in place — never clipped by a hard vertical slot edge.
        permissionChip
            .fixedSize(horizontal: true, vertical: false)
            .scaleEffect(0.72 + 0.28 * progress, anchor: .trailing)
            .opacity(progress)
            .frame(width: permissionChipWidth * progress, alignment: .trailing)
            .allowsHitTesting(showsExpandedControls)
            .accessibilityHidden(!showsExpandedControls)
            .padding(.trailing, UUSAYSpacing.xxs * progress)
    }

    private var permissionChip: some View {
        Button {
            HapticsEngine.button(store.prefs, style: .light)
            restoreFocusAfterPermission = isInputFocused
            permissionPickerPresented = true
        } label: {
            HStack(spacing: UUSAYSpacing.xxs) {
                Image(systemName: store.rootTakeoverActive ? "flame.fill" : store.autonomyMode.symbolName)
                    .font(.system(size: UUSAYSize.icon16, weight: .semibold))
                    .frame(width: UUSAYSize.icon16, height: UUSAYSize.icon16)
                Text(store.rootTakeoverActive ? "接管" : store.autonomyMode.shortTitle)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(permColor)
            .padding(.horizontal, UUSAYSpacing.xs)
            .frame(height: UUSAYSize.icon32)
            .background(Capsule().fill(permColor.opacity(0.14)))
            .frame(height: UUSAYSize.control, alignment: .center)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .popover(isPresented: $permissionPickerPresented, attachmentAnchor: .rect(.bounds), arrowEdge: .bottom) {
            permissionPopover
                .presentationCompactAdaptation(.popover)
                // iOS 26's default popover chrome is almost fully transparent and
                // has no usable backdrop blur over the chat canvas, so the big
                // empty-state title and messages bleed straight through the menu.
                // Give the popover a real material surface so it stays readable.
                .presentationBackground(.regularMaterial)
        }
        .accessibilityLabel("切换权限模式")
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

            Rectangle()
                .fill(UUSAYTheme.hairline(scheme))
                .frame(height: 0.6)
                .padding(.vertical, UUSAYSpacing.xxs)

            Toggle(isOn: Binding(
                get: { store.prefs.teamCollaborationEnabled },
                set: { store.prefs.teamCollaborationEnabled = $0 }
            )) {
                Label("多代理协作模式", systemImage: "person.2")
                    .font(.subheadline)
            }
            .tint(permColor)
            .padding(.horizontal, UUSAYSpacing.sm)
            .frame(minHeight: UUSAYSize.control)
        }
        .padding(.bottom, UUSAYSpacing.xs)
        .frame(width: 286)
    }

    // MARK: - `+` Tray (inside the very same shell, natural height)

    private var integratedPlusTray: some View {
        VStack(alignment: .leading, spacing: UUSAYSpacing.sm) {
            HStack(spacing: UUSAYSpacing.xs) {
                trayTile("照片", symbol: "photo.on.rectangle") {
                    beginPickerPresentation()
                    showPhotosSheet = true
                }

                trayTile("拍照", symbol: "camera") {
                    beginPickerPresentation()
                    if UIImagePickerController.isSourceTypeAvailable(.camera) {
                        showCamera = true
                    } else {
                        finishPickerPresentation()
                        store.showToast("当前设备不支持相机", isError: true)
                    }
                }
                .matchedTransitionSource(id: "camera-entry", in: mediaNS)

                trayTile("文件", symbol: "paperclip") {
                    beginPickerPresentation()
                    presentDocumentPicker()
                }
            }

            // Fixed 44pt hit row: avoids a flexible-height horizontal ScrollView
            // changing the shell's measured height during the reveal animation.
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: UUSAYSpacing.xs) {
                    trayPill("扫描文档", symbol: "doc.viewfinder") {
                        beginPickerPresentation()
                        if VNDocumentCameraViewController.isSupported {
                            showScanner = true
                        } else {
                            finishPickerPresentation()
                            store.showToast("当前设备不支持文档扫描", isError: true)
                        }
                    }
                    trayPill("主机文件", symbol: "doc.badge.gearshape") {
                        beginPickerPresentation()
                        showHostFilePicker = true
                    }
                    trayPill("一键体检", symbol: "waveform.path.ecg") {
                        closePlus()
                        let checkPrompt = "请检查当前主机 5 个核心服务、内存占用与安全校验状态，给我简明结论。"
                        // 若输入框里已有未发送的草稿，和体检指令合并发送而不是直接覆盖，
                        // 既不丢用户写了一半的内容，也避免发送后再异步还回草稿与切会话竞态。
                        let existing = store.chat.inputText.trimmingCharacters(in: .whitespacesAndNewlines)
                        store.chat.inputText = existing.isEmpty ? checkPrompt : "\(existing)\n\n\(checkPrompt)"
                        Task { await store.chat.send(store: store) }
                    }
                    Button {
                        HapticsEngine.button(store.prefs, style: .soft)
                        store.prefs.teamCollaborationEnabled.toggle()
                    } label: {
                        HStack(spacing: UUSAYSpacing.xxs) {
                            Image(systemName: store.prefs.teamCollaborationEnabled ? "checkmark.circle.fill" : "person.2")
                                .font(.system(size: 12, weight: .semibold))
                                .frame(width: UUSAYSize.icon16, height: UUSAYSize.icon16)
                            Text("协作模式")
                                .font(.caption.weight(.medium))
                        }
                        .foregroundStyle(store.prefs.teamCollaborationEnabled ? Color.white : Color.primary)
                        .padding(.horizontal, UUSAYSpacing.sm)
                        .frame(height: UUSAYSize.icon32)
                        .background(
                            Capsule().fill(store.prefs.teamCollaborationEnabled ? store.prefs.accentTheme.color : UUSAYTheme.subtleFill(scheme))
                        )
                        .frame(height: UUSAYSize.control)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.vertical, 0)
            }
            .scrollIndicators(.hidden)
            .frame(height: UUSAYSize.control)

            Rectangle()
                .fill(UUSAYTheme.hairline(scheme))
                .frame(height: 0.6)
        }
        .padding(.horizontal, UUSAYSpacing.sm)
        .padding(.top, UUSAYSpacing.sm)
        .padding(.bottom, UUSAYSpacing.xs)
    }

    private func trayTile(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: UUSAYSpacing.xs) {
                Image(systemName: symbol)
                    .font(.system(size: 20, weight: .medium))
                    .frame(width: UUSAYSize.icon24, height: UUSAYSize.icon24)
                Text(title)
                    .font(.caption.weight(.medium))
            }
            .foregroundStyle(.primary)
            .frame(maxWidth: .infinity)
            .frame(height: UUSAYSize.tile)
            .background(
                RoundedRectangle(cornerRadius: UUSAYRadius.concentric(outer: Self.shellRadius, inset: UUSAYSpacing.sm), style: .continuous)
                    .fill(UUSAYTheme.subtleFill(scheme))
            )
        }
        .buttonStyle(.plain)
    }

    private func trayPill(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: UUSAYSpacing.xxs) {
                Image(systemName: symbol)
                    .font(.system(size: 12, weight: .medium))
                    .frame(width: UUSAYSize.icon16, height: UUSAYSize.icon16)
                Text(title)
                    .font(.caption.weight(.medium))
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, UUSAYSpacing.sm)
            .frame(height: UUSAYSize.icon32)
            .background(Capsule().fill(UUSAYTheme.subtleFill(scheme)))
            .frame(height: UUSAYSize.control)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Action Orbs & Dual-Mode Mic (Tap OR Press-and-Hold + Slide-Up Cancel)

    private var micControlButton: some View {
        // A single UIKit control draws the mic AND owns the gesture. Putting a
        // transparent recognizer under/over a SwiftUI Image inside a glassEffect
        // was fragile; a real UIView on top always receives the touch.
        MicHoldControl(
            onBegan: micTouchBegan,
            onMoved: micTouchMoved,
            onEnded: micTouchEnded,
            onCancelled: micTouchCancelled
        )
        .frame(width: UUSAYSize.control, height: UUSAYSize.control)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel("轻点听写，按住说话，松开发送，上滑取消")
        .accessibilityAction {
            Task { await startTapVoice() }
        }
    }

    private func sendOrbButton(enabled: Bool) -> some View {
        Button {
            closePlus()
            if store.prefs.dismissKeyboardOnSend { isInputFocused = false }
            Task { await store.chat.send(store: store) }
        } label: {
            Image(systemName: store.chat.isStreaming ? "arrow.turn.up.right" : "arrow.up")
                .font(.system(size: UUSAYSize.icon16, weight: .bold))
                .foregroundStyle(enabled ? Color.white : Color.secondary)
                .frame(width: UUSAYSize.icon32, height: UUSAYSize.icon32)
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
                .font(.system(size: UUSAYSize.icon16, weight: .bold))
                .foregroundStyle(enabled ? Color.white : Color.secondary)
                .frame(width: UUSAYSize.icon32, height: UUSAYSize.icon32)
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
            RoundedRectangle(cornerRadius: UUSAYSpacing.xxs, style: .continuous)
                .fill(scheme == .dark ? Color.black : Color.white)
                .frame(width: UUSAYSpacing.sm, height: UUSAYSpacing.sm)
                .frame(width: UUSAYSize.icon32, height: UUSAYSize.icon32)
                .background(Circle().fill(Color.primary))
        }
        .buttonStyle(.plain)
        .frame(width: 44, height: 44)
        .contentShape(Rectangle())
        .accessibilityLabel("停止生成")
    }

    // MARK: - Voice Status Strip (extends the island upward while recording)

    private var voiceStatusStrip: some View {
        let canceling = store.voice.isCancelingHold
        return HStack(spacing: UUSAYSpacing.xs) {
            Circle()
                .fill(canceling ? Color.red : store.prefs.accentTheme.color)
                .frame(width: 6, height: 6)
            Text(voiceStatusText)
            .font(.caption2.weight(.medium))
            .foregroundStyle(canceling ? Color.red : Color.secondary)
            .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, UUSAYSpacing.sm)
        .padding(.top, UUSAYSpacing.xs)
        .frame(height: Self.voiceStatusHeight, alignment: .topLeading)
    }

    // MARK: - Voice Recording Row (same shell, same row, same 48pt height)

    private var voiceStatusText: String {
        let canceling = store.voice.isCancelingHold
        if canceling { return "松开取消" }
        if !store.voice.isRecording { return "正在准备语音输入…" }
        return store.voice.isHoldMode ? "松开发送 · 上滑取消" : "正在聆听，完成后点确认"
    }

    private var voiceRecordingRow: some View {
        let canceling = store.voice.isCancelingHold
        let barColor: Color = canceling ? .red : store.prefs.accentTheme.color
        let ready = store.voice.isRecording
        return HStack(spacing: 8) {
            Button {
                HapticsEngine.voice(store.prefs)
                cancelVoiceSession(showToast: false)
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
                    !ready
                        ? "正在准备…"
                        : (store.voice.transcript.isEmpty
                            ? (store.voice.isHoldMode ? "正在说话…" : "正在聆听…")
                            : store.voice.transcript)
                )
                .font(.system(size: 15 * store.prefs.textScale))
                .foregroundStyle(store.voice.transcript.isEmpty ? .secondary : .primary)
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
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    // MARK: - Attachment Preview Strip

    private var attachmentStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: UUSAYSpacing.xs) {
                ForEach(store.chat.attachments) { att in
                    ZStack(alignment: .topTrailing) {
                        Group {
                            if att.isImage {
                                AttachmentThumbnailView(att: att)
                                    .onTapGesture {
                                        beginPickerPresentation()
                                        lightbox = LightboxTarget(data: att.data, name: att.filename)
                                    }
                            } else {
                                VStack(spacing: UUSAYSpacing.xxs) {
                                    Image(systemName: "doc.text")
                                        .font(.system(size: 20))
                                        .frame(width: UUSAYSize.icon24, height: UUSAYSize.icon24)
                                        .foregroundStyle(.primary)
                                    Text(att.filename)
                                        .font(.caption2)
                                        .lineLimit(2)
                                        .multilineTextAlignment(.center)
                                }
                                .padding(UUSAYSpacing.xs)
                                .frame(width: UUSAYSize.tile, height: UUSAYSize.tile)
                                .background(
                                    RoundedRectangle(cornerRadius: UUSAYRadius.md, style: .continuous)
                                        .fill(UUSAYTheme.subtleFill(scheme))
                                )
                            }
                        }

                        Button {
                            withAnimation(UUSAYMotion.quick) {
                                store.chat.attachments.removeAll { $0.id == att.id }
                            }
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: UUSAYSize.icon24, height: UUSAYSize.icon24)
                                .background(Circle().fill(Color.black.opacity(0.78)))
                                .frame(width: UUSAYSize.control, height: UUSAYSize.control)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("移除附件 \(att.filename)")
                    }
                }
            }
            .padding(.horizontal, UUSAYSpacing.sm)
        }
        .scrollIndicators(.hidden)
        .padding(.top, UUSAYSpacing.xxs)
        .padding(.bottom, UUSAYSpacing.xs)
    }

    // MARK: - Helpers

    private func beginPickerPresentation() {
        restoreFocusAfterPicker = isInputFocused
        keepControlsExpanded = true
    }

    private func finishPickerPresentation() {
        keepControlsExpanded = false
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

    private func togglePlus() {
        HapticsEngine.button(store.prefs, style: .light)
        // One path for keyboard-visible and keyboard-hidden states. The chat
        // screen no longer lets SwiftUI's automatic keyboard avoidance relayout
        // the scroll view when the keyboard is up; it owns that inset itself, so
        // growing the bar is the same single layout animation in both states.
        isPlusExpanded.toggle()
    }

    private func closePlus() {
        guard isPlusExpanded else { return }
        isPlusExpanded = false
    }

    // MARK: - Voice State Machine (touch down → hold → release / slide cancel)

    private func micTouchBegan() {
        guard !store.voice.isRecording, !isFinalizingVoice, !holdStartInFlight else { return }
        isMicTouchDown = true
        holdTriggered = false
        pendingHoldRelease = false
        // Show the voice surface immediately — feedback starts on touch-down,
        // not after permission checks / audio engine startup finish.
        voiceFlowActive = true
        holdStartedTask?.cancel()
        holdStartedTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(240))
            guard !Task.isCancelled, isMicTouchDown else { return }
            holdTriggered = true
            HapticsEngine.voice(store.prefs)
            await beginVoice(holdMode: true)
        }
    }

    private func micTouchMoved(_ translationY: CGFloat) {
        guard isMicTouchDown else { return }
        let holdMode = holdTriggered || store.voice.isHoldMode
        guard holdMode else { return }
        let canceling = translationY < -56
        if canceling != store.voice.isCancelingHold {
            withAnimation(UUSAYMotion.quick) {
                store.voice.isCancelingHold = canceling
            }
            HapticsEngine.button(store.prefs, style: .light)
        }
    }

    private func micTouchEnded() {
        guard isMicTouchDown else { return }
        isMicTouchDown = false
        holdStartedTask?.cancel()
        holdStartedTask = nil
        let wasHold = holdTriggered
        holdTriggered = false
        if wasHold {
            if holdStartInFlight {
                pendingHoldRelease = true
                return
            }
            if store.voice.isRecording {
                if store.voice.isCancelingHold {
                    cancelVoiceSession(showToast: true)
                } else {
                    finishVoice(forceAutoSend: true)
                }
            } else if !isFinalizingVoice {
                pendingHoldRelease = true
                voiceFlowActive = false
            }
        } else {
            // Short tap = tap-to-dictate mode.
            Task { await startTapVoice() }
        }
    }

    private func micTouchCancelled() {
        isMicTouchDown = false
        holdStartedTask?.cancel()
        holdStartedTask = nil
        holdTriggered = false
        pendingHoldRelease = false
        if store.voice.isRecording {
            cancelVoiceSession(showToast: true)
        } else if !holdStartInFlight {
            voiceFlowActive = false
        }
    }

    private func cancelVoiceSession(showToast: Bool) {
        holdStartedTask?.cancel()
        holdStartedTask = nil
        holdTriggered = false
        pendingHoldRelease = false
        isMicTouchDown = false
        isFinalizingVoice = false
        if store.voice.isRecording || voiceFlowActive {
            store.voice.cancel()
        }
        store.voice.isCancelingHold = false
        voiceFlowActive = false
        if showToast { store.showToast("已取消语音") }
    }

    private func startTapVoice() async {
        guard !isFinalizingVoice else { return }
        voiceFlowActive = true
        HapticsEngine.voice(store.prefs)
        await beginVoice(holdMode: false)
        if !store.voice.isRecording, !holdStartInFlight {
            voiceFlowActive = false
        }
    }

    private func beginVoice(holdMode: Bool) async {
        closePlus()
        isInputFocused = false
        holdStartInFlight = true
        let ok = await store.voice.start(localeIdentifier: store.prefs.voiceLocale, holdMode: holdMode)
        holdStartInFlight = false
        if !ok {
            pendingHoldRelease = false
            voiceFlowActive = false
            if let err = store.voice.errorMessage {
                store.voice.errorMessage = nil
                store.showToast(err, isError: true)
            }
            return
        }
        guard holdMode else { return }
        // Finger lifted while microphone permission / engine startup was still in flight.
        if pendingHoldRelease || !isMicTouchDown {
            pendingHoldRelease = false
            guard store.voice.isHoldMode else { return }
            if store.voice.isCancelingHold {
                cancelVoiceSession(showToast: true)
            } else {
                finishVoice(forceAutoSend: true)
            }
        }
    }

    private func finishVoice(forceAutoSend: Bool) {
        guard !isFinalizingVoice else { return }
        isFinalizingVoice = true
        Task { @MainActor in
            // Let the recognizer flush the last words before collecting text;
            // immediately cancelling here used to drop the tail of short utterances.
            let text = await store.voice.stopAndCollect()
            isFinalizingVoice = false
            store.voice.isCancelingHold = false
            voiceFlowActive = false
            if text.isEmpty {
                if forceAutoSend {
                    store.showToast("没有识别到语音内容", isError: true)
                }
                return
            }
            let cur = store.chat.inputText
            store.chat.inputText = cur.isEmpty ? text : "\(cur) \(text)"
            if forceAutoSend || store.prefs.voiceAutoSend {
                Task { await store.chat.send(store: store) }
            } else {
                isInputFocused = true
            }
        }
    }

}

/// A real UIKit control for the mic button: it draws the SF Symbol and owns an
/// eager long-press recognizer. Keeping the touch target itself as a UIView (on
/// top, with nothing covering it) removes the SwiftUI hit-testing fragility of
/// the previous transparent-overlay approach.
private struct MicHoldControl: UIViewRepresentable {
    let onBegan: () -> Void
    let onMoved: (CGFloat) -> Void
    let onEnded: () -> Void
    let onCancelled: () -> Void

    @MainActor
    final class Coordinator: NSObject {
        var parent: MicHoldControl
        var startY: CGFloat = 0

        init(_ parent: MicHoldControl) { self.parent = parent }

        @objc func handlePress(_ recognizer: UILongPressGestureRecognizer) {
            // Use window coordinates: dismissing the keyboard moves the composer
            // (and this view) down while the finger stays put. View-local coordinates
            // would suddenly shift by hundreds of points and falsely trigger cancel.
            let location = recognizer.location(in: nil)
            switch recognizer.state {
            case .began:
                startY = location.y
                parent.onBegan()
            case .changed:
                parent.onMoved(location.y - startY)
            case .ended:
                parent.onEnded()
            case .cancelled, .failed:
                parent.onCancelled()
            default:
                break
            }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UIView {
        let container = UIView()
        container.backgroundColor = .clear
        container.isOpaque = false
        container.isUserInteractionEnabled = true

        let config = UIImage.SymbolConfiguration(pointSize: 17, weight: .medium)
        let imageView = UIImageView(image: UIImage(systemName: "mic", withConfiguration: config))
        imageView.tintColor = .label
        imageView.contentMode = .center
        imageView.isUserInteractionEnabled = false
        imageView.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(imageView)
        NSLayoutConstraint.activate([
            imageView.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            imageView.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            imageView.widthAnchor.constraint(equalToConstant: 44),
            imageView.heightAnchor.constraint(equalToConstant: 44)
        ])

        let press = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handlePress(_:)))
        press.minimumPressDuration = 0.01
        press.allowableMovement = 10_000
        press.cancelsTouchesInView = true
        press.delaysTouchesBegan = false
        press.delaysTouchesEnded = false
        container.addGestureRecognizer(press)
        return container
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.parent = self
    }
}

private struct AttachmentThumbnailView: View {
    let att: PendingAttachment
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: UUSAYRadius.md, style: .continuous)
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
        .frame(width: UUSAYSize.tile, height: UUSAYSize.tile)
        .clipShape(RoundedRectangle(cornerRadius: UUSAYRadius.md, style: .continuous))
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
                            UUSAYCardDivider(leadingInset: 52)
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
                                UUSAYCardDivider(leadingInset: 52)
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

// MARK: - Animatable two-axis shell progress

/// Interpolates the shell's horizontal expansion and tray reveal as one pair.
/// Body is re-evaluated each frame with intermediate progress values, so every
/// geometric dependency inside the island stays locked to the same animation
/// clock instead of SwiftUI animating individual leaf frames independently.
private struct ComposerShell<Content: View>: View, Animatable {
    var expandedProgress: CGFloat
    var trayProgress: CGFloat
    let content: (_ expanded: CGFloat, _ tray: CGFloat) -> Content

    nonisolated var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(expandedProgress, trayProgress) }
        set {
            expandedProgress = newValue.first
            trayProgress = newValue.second
        }
    }

    var body: some View {
        content(expandedProgress, trayProgress)
    }
}
