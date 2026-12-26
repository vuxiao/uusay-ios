import SwiftUI
import UIKit

// MARK: - Live Keyboard Height Observer (for edge-to-edge scrolling behind Liquid Glass keyboard)

@MainActor
@Observable
public final class KeyboardObserver {
    public var height: CGFloat = 0
    public var isVisible: Bool = false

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
            MainActor.assumeIsolated {
                self?.applyFrame(endFrame, duration: duration)
            }
        }
        let hideToken = nc.addObserver(
            forName: UIResponder.keyboardWillHideNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let duration = (notification.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? NSNumber)?.doubleValue ?? 0.25
            MainActor.assumeIsolated {
                withAnimation(.easeOut(duration: max(0.18, duration))) {
                    self?.height = 0
                    self?.isVisible = false
                }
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

    private func applyFrame(_ endFrame: CGRect?, duration: Double) {
        guard let endFrame else { return }
        let screenHeight = UIScreen.main.bounds.height
        let overlap = max(0, screenHeight - endFrame.origin.y)
        withAnimation(.easeOut(duration: max(0.18, duration))) {
            self.height = overlap
            self.isVisible = overlap > 24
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
        GlassEffectContainer(spacing: 10) {
            ZStack {
                Text(title)
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    // 标题始终几何居中；右侧按钮较多时（如文件编辑器）按实测宽度让出空间，避免叠字。
                    .padding(.horizontal, max(64, trailingWidth + 24))

                HStack(spacing: 10) {
                    leadingButton
                    Spacer(minLength: 8)
                    HStack(spacing: 6) {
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
            .frame(minHeight: 44)
            .padding(.horizontal, 14)
            .padding(.top, 4)
            .padding(.bottom, 8)
        }
        // Breathing room below the controls doubles as the fade-out tail of the frosted bar.
        .padding(.bottom, 20)
        .uusayTopChromeBackdrop()
    }

    @ViewBuilder
    private var leadingButton: some View {
        switch leadingMode {
        case .sidebar:
            Button {
                HapticsEngine.sidebar(store.prefs)
                withAnimation(.spring(response: 0.34, dampingFraction: 0.88)) {
                    store.isSidebarOpen.toggle()
                }
            } label: {
                ZStack(alignment: .topTrailing) {
                    SidebarLinesIcon()
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                    if store.hasSidebarDot {
                        Circle()
                            .fill(store.sidebarDotColor)
                            .frame(width: 8, height: 8)
                            .offset(x: -7, y: 8)
                    }
                }
            }
            .buttonStyle(.plain)
            .frame(minWidth: 44, minHeight: 44)
            .uusayGlassCircle(interactive: true)
            .accessibilityLabel("打开侧边栏")

        case .back:
            Button {
                HapticsEngine.button(store.prefs, style: .light)
                dismiss()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .frame(minWidth: 44, minHeight: 44)
            .uusayGlassCircle(interactive: true)
            .accessibilityLabel("返回")

        case .close:
            Button {
                HapticsEngine.button(store.prefs, style: .light)
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .frame(minWidth: 44, minHeight: 44)
            .uusayGlassCircle(interactive: true)
            .accessibilityLabel("关闭")

        case .none:
            Color.clear.frame(width: 44, height: 44)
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
            UUSAYTheme.surfaceBackground(scheme)
                .ignoresSafeArea()

            // Native iOS 26 scroll-edge treatment: the floating Liquid Glass header is a real
            // safe-area inset, and the system soft edge effect replaces the old double blur.
            let scroll = ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    content()
                }
                .padding(.horizontal, UUSAYTheme.screenSideMargin)
                .padding(.top, 8)
                .padding(.bottom, 16)
            }
            .scrollDismissesKeyboard(.interactively)
            // We render our own guaranteed Gaussian frosted bar behind the floating header.
            // (Native `.soft` scroll edge effect is fully transparent on iOS 27, which left
            // text visibly colliding with the header controls.)
            .scrollEdgeEffectHidden(true, for: .all)
            .safeAreaInset(edge: .top, spacing: 0) {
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
    let text: String

    public init(_ text: String) {
        self.text = text
    }

    public var body: some View {
        Text(text)
            .font(.footnote.weight(.medium))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 14)
            .padding(.bottom, 6)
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
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 14)
                    .padding(.top, 7)
            }
        }
    }
}

public struct UUSAYCardDivider: View {
    @Environment(\.colorScheme) private var scheme
    var leadingInset: CGFloat = 16

    public init(leadingInset: CGFloat = 16) {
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
        HStack(spacing: 14) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(tint)
                    .frame(width: 24, alignment: .center)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.body)
                    .foregroundStyle(tint)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 8)
            if let value, !value.isEmpty {
                Text(value)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, subtitle == nil ? 13 : 11)
        .frame(minHeight: 50)
        .contentShape(Rectangle())
    }
}
