import SwiftUI
import UIKit

// MARK: - Live Keyboard Height Observer (for edge-to-edge scrolling behind Liquid Glass keyboard)

@MainActor
@Observable
public final class KeyboardObserver {
    public var height: CGFloat = 0
    public var isVisible: Bool = false
    @ObservationIgnored
    public var onFrameChange: ((_ overlap: CGFloat, _ duration: Double, _ curve: Int) -> Void)?

    @ObservationIgnored
    nonisolated(unsafe) private var tokens: [NSObjectProtocol] = []

    public init() {
        let nc = NotificationCenter.default
        let changeToken = nc.addObserver(
            forName: UIResponder.keyboardWillChangeFrameNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let endFrame = (notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue
            let duration = (notification.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? NSNumber)?.doubleValue ?? 0.25
            let curve = (notification.userInfo?[UIResponder.keyboardAnimationCurveUserInfoKey] as? NSNumber)?.intValue ?? 7
            MainActor.assumeIsolated {
                self?.applyFrame(endFrame, duration: duration, curve: curve)
            }
        }
        let hideToken = nc.addObserver(
            forName: UIResponder.keyboardWillHideNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let duration = (notification.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? NSNumber)?.doubleValue ?? 0.25
            let curve = (notification.userInfo?[UIResponder.keyboardAnimationCurveUserInfoKey] as? NSNumber)?.intValue ?? 7
            MainActor.assumeIsolated {
                self?.commit(next: 0, duration: duration, curve: curve)
            }
        }
        tokens = [changeToken, hideToken]
    }

    deinit {
        let nc = NotificationCenter.default
        for token in tokens {
            nc.removeObserver(token)
        }
    }

    private func applyFrame(_ endFrame: CGRect?, duration: Double, curve: Int) {
        guard let endFrame else { return }
        let screenHeight = UIScreen.main.bounds.height
        let overlap = max(0, screenHeight - endFrame.origin.y)
        let next = overlap > 24 ? overlap : 0
        guard abs(next - height) > 0.5 || (isVisible != (next > 0)) else { return }
        commit(next: next, duration: duration, curve: curve)
    }

    private func commit(next: CGFloat, duration: Double, curve: Int) {
        let visible = next > 24
        onFrameChange?(next, duration, curve)
        if duration <= 0.001 {
            self.height = next
            self.isVisible = visible
        } else {
            withAnimation(Self.keyboardAnimation(duration: duration, curve: curve)) {
                self.height = next
                self.isVisible = visible
            }
        }
    }

    /// Match the system keyboard curve without compressing duration.
    private static func keyboardAnimation(duration: Double, curve: Int) -> Animation {
        let d = max(0.12, min(0.5, duration))
        switch curve {
        case 0: return .timingCurve(0.4, 0.0, 0.2, 1.0, duration: d)
        case 1: return .easeIn(duration: d)
        case 2: return .easeOut(duration: d)
        case 3: return .linear(duration: d)
        default: return .interpolatingSpring(mass: 3, stiffness: 1000, damping: 500, initialVelocity: 0)
        }
    }
}

// MARK: - Unified Leading Button Mode

public enum UUSAYLeadingMode {
    case sidebar
    case back
    case close
    case none
}

// MARK: - Unified Floating Liquid Glass Header Bar

public struct UUSAYUnifiedHeaderBar<Trailing: View>: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var trailingWidth: CGFloat = 0

    let title: String
    let leadingMode: UUSAYLeadingMode
    @ViewBuilder let trailing: () -> Trailing

    public init(
        title: String,
        leadingMode: UUSAYLeadingMode,
        @ViewBuilder trailing: @escaping () -> Trailing
    ) {
        self.title = title
        self.leadingMode = leadingMode
        self.trailing = trailing
    }

    public var body: some View {
        GlassEffectContainer(spacing: UUSAYSpacing.xs) {
            ZStack {
                Text(title)
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    // 标题始终几何居中；右侧按钮较多时（如文件编辑器）按实测宽度让出空间，避免叠字。
                    .padding(.horizontal, max(UUSAYSize.tile, trailingWidth + UUSAYSpacing.lg))

                HStack(spacing: UUSAYSpacing.xs) {
                    leadingButton
                    Spacer(minLength: UUSAYSpacing.xs)
                    HStack(spacing: UUSAYSpacing.xxs) {
                        trailing()
                    }
                    .onGeometryChange(for: CGFloat.self) { proxy in
                        proxy.size.width
                    } action: { newWidth in
                        if abs(newWidth - trailingWidth) > 0.5 {
                            trailingWidth = newWidth
                        }
                    }
                }
            }
            .frame(minHeight: UUSAYSize.control)
            .padding(.horizontal, UUSAYSpacing.md)
            .padding(.top, UUSAYSpacing.xs)
            .padding(.bottom, UUSAYSpacing.xs)
        }
    }

    @ViewBuilder
    private var leadingButton: some View {
        switch leadingMode {
        case .sidebar:
            Button {
                HapticsEngine.sidebar(store.prefs)
                withAnimation(UUSAYMotion.reveal) {
                    store.isSidebarOpen.toggle()
                }
            } label: {
                ZStack(alignment: .topTrailing) {
                    SidebarLinesIcon()
                        .frame(width: UUSAYSize.control, height: UUSAYSize.control)
                    if store.hasSidebarDot {
                        Circle()
                            .fill(store.sidebarDotColor)
                            .frame(width: 8, height: 8)
                            .offset(x: -7, y: 8)
                    }
                }
                .frame(width: UUSAYSize.control, height: UUSAYSize.control)
            }
            .buttonStyle(UUSAYGlassCircleButtonStyle())
            .accessibilityLabel("打开侧边栏")

        case .back:
            Button {
                HapticsEngine.button(store.prefs, style: .light)
                dismiss()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.primary)
                    .frame(width: UUSAYSize.control, height: UUSAYSize.control)
            }
            .buttonStyle(UUSAYGlassCircleButtonStyle())
            .accessibilityLabel("返回")

        case .close:
            Button {
                HapticsEngine.button(store.prefs, style: .light)
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.primary)
                    .frame(width: UUSAYSize.control, height: UUSAYSize.control)
            }
            .buttonStyle(UUSAYGlassCircleButtonStyle())
            .accessibilityLabel("关闭")

        case .none:
            Color.clear.frame(width: UUSAYSize.control, height: UUSAYSize.control)
        }
    }
}

public extension UUSAYUnifiedHeaderBar where Trailing == EmptyView {
    init(title: String, leadingMode: UUSAYLeadingMode) {
        self.init(title: title, leadingMode: leadingMode) { EmptyView() }
    }
}

// MARK: - Unified Full-Bleed Page Shell (replaces stock gray insetGrouped List)

public struct UUSAYUnifiedPage<Trailing: View, Content: View>: View {
    @Environment(\.colorScheme) private var scheme

    let title: String
    let leadingMode: UUSAYLeadingMode
    var refreshAction: (() async -> Void)? = nil
    @ViewBuilder let trailing: () -> Trailing
    @ViewBuilder let content: () -> Content

    public init(
        title: String,
        leadingMode: UUSAYLeadingMode,
        onRefresh: (() async -> Void)? = nil,
        @ViewBuilder trailing: @escaping () -> Trailing,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.title = title
        self.leadingMode = leadingMode
        self.refreshAction = onRefresh
        self.trailing = trailing
        self.content = content
    }

    public var body: some View {
        ZStack(alignment: .top) {
            // Every page owns an opaque surface. During a NavigationStack push/pop both
            // the outgoing and incoming pages are snapshotted; a transparent page lets the
            // UIKit container's gray system background flash through.
            UUSAYTheme.surfaceBackground(scheme)
                .ignoresSafeArea()

            // Native iOS 26 scroll-edge treatment: the floating Liquid Glass header is a real
            // safe-area inset, and the system soft edge effect replaces the old double blur.
            let scroll = ScrollView {
                VStack(alignment: .leading, spacing: UUSAYSpacing.lg) {
                    content()
                }
                .padding(.horizontal, UUSAYTheme.screenSideMargin)
                .padding(.top, UUSAYSpacing.xs)
                .padding(.bottom, UUSAYSpacing.lg)
            }
            .scrollDismissesKeyboard(.interactively)
            // Native soft scroll edge effect rendered by the system behind the custom bar.
            .scrollEdgeEffectStyle(.soft, for: .all)
            .safeAreaBar(edge: .top) {
                UUSAYUnifiedHeaderBar(title: title, leadingMode: leadingMode, trailing: trailing)
            }

            if let refreshAction {
                scroll.refreshable {
                    await refreshAction()
                }
            } else {
                scroll
            }
        }
        .toolbar(.hidden, for: .navigationBar)
    }
}

public extension UUSAYUnifiedPage where Trailing == EmptyView {
    init(
        title: String,
        leadingMode: UUSAYLeadingMode,
        onRefresh: (() async -> Void)? = nil,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.init(title: title, leadingMode: leadingMode, onRefresh: onRefresh, trailing: { EmptyView() }, content: content)
    }
}

// MARK: - Unified 24pt Hairline Card Group & Monochrome Rows

public struct UUSAYSectionLabel: View {
    @Environment(\.colorScheme) private var scheme
    let text: String

    public init(_ text: String) {
        self.text = text
    }

    public var body: some View {
        Text(text)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(UUSAYTheme.secondaryText(scheme))
            .padding(.horizontal, UUSAYSpacing.md)
            .padding(.bottom, UUSAYSpacing.xs)
    }
}

public struct UUSAYCardGroup<Content: View>: View {
    @Environment(\.colorScheme) private var scheme
    let header: String?
    let footer: String?
    @ViewBuilder let content: () -> Content

    public init(_ header: String? = nil, footer: String? = nil, @ViewBuilder content: @escaping () -> Content) {
        self.header = header
        self.footer = footer
        self.content = content
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let header, !header.isEmpty {
                UUSAYSectionLabel(header)
            }
            VStack(spacing: 0) {
                content()
            }
            .background(
                RoundedRectangle(cornerRadius: UUSAYTheme.cardCornerRadius, style: .continuous)
                    .fill(UUSAYTheme.cardBackground(scheme))
            )
            .overlay(
                RoundedRectangle(cornerRadius: UUSAYTheme.cardCornerRadius, style: .continuous)
                    .strokeBorder(UUSAYTheme.cardStroke(scheme), lineWidth: 0.75)
            )
            .clipShape(RoundedRectangle(cornerRadius: UUSAYTheme.cardCornerRadius, style: .continuous))

            if let footer, !footer.isEmpty {
                Text(footer)
                    .font(.caption)
                    .foregroundStyle(UUSAYTheme.secondaryText(scheme))
                    .padding(.horizontal, UUSAYSpacing.md)
                    .padding(.top, UUSAYSpacing.xs)
            }
        }
    }
}

public struct UUSAYCardDivider: View {
    @Environment(\.colorScheme) private var scheme
    var leadingInset: CGFloat = UUSAYSpacing.md + UUSAYSize.icon24 + UUSAYSpacing.sm

    public init(leadingInset: CGFloat = UUSAYSpacing.md + UUSAYSize.icon24 + UUSAYSpacing.sm) {
        self.leadingInset = leadingInset
    }

    public var body: some View {
        Rectangle()
            .fill(UUSAYTheme.hairline(scheme))
            .frame(height: 0.6)
            .padding(.leading, leadingInset)
    }
}

public struct UUSAYRowContent: View {
    @Environment(\.colorScheme) private var scheme
    let icon: String?
    let title: String
    var subtitle: String? = nil
    var value: String? = nil
    var tint: Color = .primary
    var showsChevron: Bool = false

    public init(
        icon: String? = nil,
        title: String,
        subtitle: String? = nil,
        value: String? = nil,
        tint: Color = .primary,
        showsChevron: Bool = false
    ) {
        self.icon = icon
        self.title = title
        self.subtitle = subtitle
        self.value = value
        self.tint = tint
        self.showsChevron = showsChevron
    }

    public var body: some View {
        HStack(alignment: .top, spacing: UUSAYSpacing.sm) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: UUSAYSize.icon16, weight: .medium))
                    .foregroundStyle(tint)
                    .frame(width: UUSAYSize.icon24, height: UUSAYSize.icon24)
            }
            VStack(alignment: .leading, spacing: UUSAYSpacing.xxs) {
                // 24pt title box centres the first line on the 24pt icon container.
                Text(title)
                    .font(.body)
                    .foregroundStyle(tint)
                    .frame(minHeight: UUSAYSize.icon24, alignment: .leading)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.footnote)
                        .foregroundStyle(UUSAYTheme.secondaryText(scheme))
                        .lineLimit(2)
                }
            }
            Spacer(minLength: UUSAYSpacing.xs)
            if let value, !value.isEmpty {
                Text(value)
                    .font(.subheadline)
                    .monospacedDigit()
                    .foregroundStyle(UUSAYTheme.secondaryText(scheme))
                    .lineLimit(1)
                    .frame(minHeight: UUSAYSize.icon24, alignment: .center)
            }
            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(UUSAYTheme.tertiaryText(scheme))
                    .frame(width: UUSAYSize.icon16, height: UUSAYSize.icon24)
            }
        }
        .padding(.horizontal, UUSAYSpacing.md)
        .padding(.vertical, subtitle == nil ? UUSAYSpacing.sm : UUSAYSpacing.xs)
        .frame(minHeight: UUSAYSpacing.hud)
        .contentShape(Rectangle())
    }
}

// MARK: - Stable Window Top Inset (immune to keyboard-driven safe-area shifts)

/// Reports the key window's physical top safe area (status bar / Dynamic Island).
/// SwiftUI's own top safe area can shrink by ~19pt while the software keyboard is
/// up, which dragged the chat top bar upward. Anchoring the top bar to this value
/// on a full-screen canvas keeps it pinned to the same pixel in both states.
public struct WindowTopInsetProbe: View {
    public let onChange: (CGFloat) -> Void

    public init(onChange: @escaping (CGFloat) -> Void) {
        self.onChange = onChange
    }

    public static func current() -> CGFloat {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
            .first(where: { $0.isKeyWindow })?
            .safeAreaInsets.top ?? 0
    }

    public static func currentBottom() -> CGFloat {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
            .first(where: { $0.isKeyWindow })?
            .safeAreaInsets.bottom ?? 0
    }

    public var body: some View {
        ProbeRepresentable(onChange: onChange)
            .frame(width: 1, height: 1)
            .opacity(0.01)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private struct ProbeRepresentable: UIViewRepresentable {
        let onChange: (CGFloat) -> Void

        func makeUIView(context: Context) -> ProbeView {
            let view = ProbeView()
            view.onChange = onChange
            return view
        }

        func updateUIView(_ uiView: ProbeView, context: Context) {
            uiView.onChange = onChange
            uiView.report()
        }

        final class ProbeView: UIView {
            var onChange: ((CGFloat) -> Void)?
            private var last: CGFloat = -1

            override func didMoveToWindow() {
                super.didMoveToWindow()
                DispatchQueue.main.async { [weak self] in self?.report() }
            }

            func report() {
                guard let window else { return }
                let top = max(window.safeAreaInsets.top, WindowTopInsetProbe.current())
                guard top > 0, abs(top - last) > 0.5 else { return }
                last = top
                DispatchQueue.main.async { [weak self] in self?.onChange?(top) }
            }
        }
    }
}

/// Reports both top and bottom physical safe-area insets from the key window.
public struct WindowSafeAreaProbe: View {
    public let onChange: (CGFloat, CGFloat) -> Void

    public init(onChange: @escaping (CGFloat, CGFloat) -> Void) {
        self.onChange = onChange
    }

    public var body: some View {
        ProbeRepresentable(onChange: onChange)
            .frame(width: 1, height: 1)
            .opacity(0.01)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private struct ProbeRepresentable: UIViewRepresentable {
        let onChange: (CGFloat, CGFloat) -> Void

        func makeUIView(context: Context) -> ProbeView {
            let view = ProbeView()
            view.onChange = onChange
            return view
        }

        func updateUIView(_ uiView: ProbeView, context: Context) {
            uiView.onChange = onChange
            uiView.report()
        }

        final class ProbeView: UIView {
            var onChange: ((CGFloat, CGFloat) -> Void)?
            private var lastTop: CGFloat = -1
            private var lastBottom: CGFloat = -1

            override func didMoveToWindow() {
                super.didMoveToWindow()
                DispatchQueue.main.async { [weak self] in self?.report() }
            }

            override func safeAreaInsetsDidChange() {
                super.safeAreaInsetsDidChange()
                DispatchQueue.main.async { [weak self] in self?.report() }
            }

            func report() {
                guard let window else { return }
                let top = max(window.safeAreaInsets.top, WindowTopInsetProbe.current())
                let bottom = max(window.safeAreaInsets.bottom, WindowTopInsetProbe.currentBottom())
                guard abs(top - lastTop) > 0.5 || abs(bottom - lastBottom) > 0.5 else { return }
                lastTop = top
                lastBottom = bottom
                DispatchQueue.main.async { [weak self] in
                    self?.onChange?(top, bottom)
                }
            }
        }
    }
}

/// Locates the owning UIScrollView of a SwiftUI ScrollView (skipping UITextView).
public struct ScrollViewFinder: UIViewRepresentable {
    public let onFound: @MainActor (UIScrollView) -> Void

    public init(onFound: @escaping @MainActor (UIScrollView) -> Void) {
        self.onFound = onFound
    }

    public func makeUIView(context: Context) -> FinderView {
        let view = FinderView()
        view.onFound = onFound
        return view
    }

    public func updateUIView(_ uiView: FinderView, context: Context) {
        uiView.onFound = onFound
        uiView.locateScrollView()
    }

    public final class FinderView: UIView {
        var onFound: (@MainActor (UIScrollView) -> Void)?
        private var reportedID: ObjectIdentifier?

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            backgroundColor = .clear
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        public override func didMoveToWindow() {
            super.didMoveToWindow()
            locateScrollView()
        }

        public override func didMoveToSuperview() {
            super.didMoveToSuperview()
            locateScrollView()
        }

        func locateScrollView() {
            var node = superview
            while let current = node {
                if let sv = current as? UIScrollView, !(sv is UITextView) {
                    let oid = ObjectIdentifier(sv)
                    guard oid != reportedID else { return }
                    reportedID = oid
                    DispatchQueue.main.async { [weak self, weak sv] in
                        guard let sv else { return }
                        self?.onFound?(sv)
                    }
                    return
                }
                node = current.superview
            }
        }
    }
}
