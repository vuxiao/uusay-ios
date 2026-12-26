import SwiftUI
import UIKit

/// Silky progressive optical Gaussian edge blur with zero hard cutoff line.
/// Uses a masked `UIVisualEffectView` (cubic ease-out alpha ramp) layered with a subtle
/// canvas tint veil so scrolling text and cards dissolve smoothly behind floating bars.
public struct ProgressiveEdgeBlur: View {
    let edge: VerticalEdge
    let height: CGFloat
    var includeCanvasVeil: Bool = true

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    public init(edge: VerticalEdge, height: CGFloat = 112, includeCanvasVeil: Bool = true) {
        self.edge = edge
        self.height = height
        self.includeCanvasVeil = includeCanvasVeil
    }

    public var body: some View {
        let canvas = UUSAYTheme.surfaceBackground(scheme)
        ZStack {
            if !reduceTransparency {
                MaskedBlurView(edge: edge, style: scheme == .dark ? .systemUltraThinMaterialDark : .systemUltraThinMaterialLight)
            }
            if includeCanvasVeil {
                let stops: [Gradient.Stop] = edge == .top
                    ? [
                        .init(color: canvas.opacity(reduceTransparency ? 1.0 : 0.94), location: 0.0),
                        .init(color: canvas.opacity(reduceTransparency ? 0.92 : 0.72), location: 0.36),
                        .init(color: canvas.opacity(reduceTransparency ? 0.55 : 0.28), location: 0.72),
                        .init(color: canvas.opacity(0.0), location: 1.0),
                    ]
                    : [
                        .init(color: canvas.opacity(0.0), location: 0.0),
                        .init(color: canvas.opacity(reduceTransparency ? 0.55 : 0.28), location: 0.28),
                        .init(color: canvas.opacity(reduceTransparency ? 0.92 : 0.72), location: 0.64),
                        .init(color: canvas.opacity(reduceTransparency ? 1.0 : 0.94), location: 1.0),
                    ]
                LinearGradient(stops: stops, startPoint: .top, endPoint: .bottom)
            }
        }
        .frame(height: height)
        .frame(maxWidth: .infinity)
        .allowsHitTesting(false)
    }
}

private struct MaskedBlurView: UIViewRepresentable {
    let edge: VerticalEdge
    let style: UIBlurEffect.Style

    func makeUIView(context: Context) -> MaskedBlurUIView {
        MaskedBlurUIView(edge: edge, style: style)
    }

    func updateUIView(_ uiView: MaskedBlurUIView, context: Context) {
        uiView.update(edge: edge, style: style)
    }
}

private final class MaskedBlurUIView: UIView {
    private let effectView: UIVisualEffectView
    private let maskLayer = CAGradientLayer()
    private var currentEdge: VerticalEdge
    private var currentStyle: UIBlurEffect.Style

    init(edge: VerticalEdge, style: UIBlurEffect.Style) {
        self.currentEdge = edge
        self.currentStyle = style
        self.effectView = UIVisualEffectView(effect: UIBlurEffect(style: style))
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        effectView.isUserInteractionEnabled = false
        addSubview(effectView)
        layer.mask = maskLayer
        configureMaskColors()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(edge: VerticalEdge, style: UIBlurEffect.Style) {
        if style != currentStyle {
            currentStyle = style
            effectView.effect = UIBlurEffect(style: style)
        }
        if edge != currentEdge {
            currentEdge = edge
            configureMaskColors()
        }
    }

    private func configureMaskColors() {
        if currentEdge == .top {
            maskLayer.colors = [
                UIColor.black.withAlphaComponent(1.0).cgColor,
                UIColor.black.withAlphaComponent(0.92).cgColor,
                UIColor.black.withAlphaComponent(0.65).cgColor,
                UIColor.black.withAlphaComponent(0.25).cgColor,
                UIColor.black.withAlphaComponent(0.0).cgColor,
            ]
            maskLayer.locations = [0.0, 0.28, 0.56, 0.80, 1.0]
        } else {
            maskLayer.colors = [
                UIColor.black.withAlphaComponent(0.0).cgColor,
                UIColor.black.withAlphaComponent(0.25).cgColor,
                UIColor.black.withAlphaComponent(0.65).cgColor,
                UIColor.black.withAlphaComponent(0.92).cgColor,
                UIColor.black.withAlphaComponent(1.0).cgColor,
            ]
            maskLayer.locations = [0.0, 0.20, 0.44, 0.72, 1.0]
        }
        maskLayer.startPoint = CGPoint(x: 0.5, y: 0.0)
        maskLayer.endPoint = CGPoint(x: 0.5, y: 1.0)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        effectView.frame = bounds
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        maskLayer.frame = bounds
        CATransaction.commit()
    }
}
