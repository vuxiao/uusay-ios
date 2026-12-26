import SwiftUI
import UIKit

/// Real Gaussian (UIKit `UIBlurEffect`) frosted chrome band for floating headers,
/// bottom docks and the composer island.
///
/// - The blur is rendered by `UIVisualEffectView` itself (the gradient mask is attached
///   directly to the effect view, as UIKit requires — masking a superview breaks the effect).
/// - A soft canvas-coloured veil sits on top of the blur so text behind the chrome dissolves
///   into the page instead of staying legible through it.
/// - Both edges fade smoothly to fully transparent, so there is never a hard cutoff line.
/// - The band is flexible: it fills whatever height the host chrome proposes, so it grows
///   with the composer / expanded attachment tray and reaches under the status bar and the
///   home indicator when the host ignores those safe-area edges.
public struct ProgressiveEdgeBlur: View {
    let edge: VerticalEdge
    var fixedHeight: CGFloat? = nil
    var includeCanvasVeil: Bool = true

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    public init(edge: VerticalEdge, height: CGFloat? = nil, includeCanvasVeil: Bool = true) {
        self.edge = edge
        self.fixedHeight = height
        self.includeCanvasVeil = includeCanvasVeil
    }

    public var body: some View {
        let canvas = UUSAYTheme.surfaceBackground(scheme)
        ZStack {
            if reduceTransparency {
                canvas.opacity(0.985)
            } else {
                GaussianBlurView(edge: edge)
            }
            if includeCanvasVeil {
                LinearGradient(
                    stops: veilStops(canvas: canvas),
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
        }
        .frame(maxWidth: .infinity, maxHeight: fixedHeight ?? .infinity)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func veilStops(canvas: Color) -> [Gradient.Stop] {
        let topStops: [(CGFloat, CGFloat)] = reduceTransparency
            ? [(1.0, 0.0), (0.99, 0.52), (0.90, 0.74), (0.68, 0.89), (0.0, 1.0)]
            : [(0.88, 0.0), (0.72, 0.54), (0.42, 0.77), (0.14, 0.91), (0.0, 1.0)]
        let bottomStops: [(CGFloat, CGFloat)] = reduceTransparency
            ? [(0.0, 0.0), (0.68, 0.11), (0.90, 0.26), (0.99, 0.48), (1.0, 1.0)]
            : [(0.0, 0.0), (0.14, 0.09), (0.42, 0.23), (0.72, 0.46), (0.88, 1.0)]

        let pairs = edge == .top ? topStops : bottomStops
        return pairs.map { opacity, location in
            .init(color: canvas.opacity(opacity), location: location)
        }
    }
}

/// Vertical Gaussian blur whose alpha ramps smoothly along the attachment edge.
private struct GaussianBlurView: UIViewRepresentable {
    let edge: VerticalEdge

    func makeUIView(context: Context) -> GaussianBlurEffectView {
        GaussianBlurEffectView(edge: edge)
    }

    func updateUIView(_ uiView: GaussianBlurEffectView, context: Context) {
        uiView.update(edge: edge)
    }
}

private final class GaussianBlurEffectView: UIVisualEffectView {
    private let maskLayer = CAGradientLayer()
    private var edge: VerticalEdge

    init(edge: VerticalEdge) {
        self.edge = edge
        super.init(effect: UIBlurEffect(style: .systemUltraThinMaterial))
        isUserInteractionEnabled = false
        backgroundColor = .clear
        contentView.backgroundColor = .clear
        configureMask()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(edge newEdge: VerticalEdge) {
        guard newEdge != edge else { return }
        edge = newEdge
        configureMask()
        applyMask()
    }

    private func configureMask() {
        // Fully frosted behind the controls, then an ease-out tail toward the content.
        let alphas: [CGFloat]
        let locations: [NSNumber]
        if edge == .top {
            alphas = [1.0, 1.0, 0.94, 0.70, 0.34, 0.0]
            locations = [0.0, 0.74, 0.82, 0.90, 0.96, 1.0]
        } else {
            alphas = [0.0, 0.34, 0.70, 0.94, 1.0, 1.0]
            locations = [0.0, 0.04, 0.10, 0.18, 0.26, 1.0]
        }
        maskLayer.colors = alphas.map { UIColor.black.withAlphaComponent($0).cgColor }
        maskLayer.locations = locations
        maskLayer.startPoint = CGPoint(x: 0.5, y: 0.0)
        maskLayer.endPoint = CGPoint(x: 0.5, y: 1.0)
        maskLayer.actions = ["bounds": NSNull(), "position": NSNull()]
    }

    private func applyMask() {
        // UIKit copies the mask internally; re-assigning after a geometry change keeps it in sync.
        layer.mask = maskLayer
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        maskLayer.frame = bounds
        CATransaction.commit()
        applyMask()
    }
}

public extension View {
    /// Attach a full-width Gaussian frosted band behind a top chrome bar. The band grows
    /// upward behind the status bar (when the safe area allows it) and fades below the bar.
    func uusayTopChromeBackdrop() -> some View {
        background(alignment: .top) {
            ProgressiveEdgeBlur(edge: .top)
                .ignoresSafeArea(.container, edges: .top)
        }
    }

    /// Attach a full-width Gaussian frosted band behind a bottom dock / composer. The band
    /// grows downward behind the home indicator and fades upward above the controls.
    func uusayBottomChromeBackdrop() -> some View {
        background(alignment: .bottom) {
            ProgressiveEdgeBlur(edge: .bottom)
                .ignoresSafeArea(.container, edges: .bottom)
        }
    }
}