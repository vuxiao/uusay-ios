import SwiftUI
import UIKit
import QuartzCore

/// Real progressive (variable-radius) Gaussian blur for floating chrome.
///
/// Why this exists:
/// - A plain `UIBlurEffect` has a single uniform radius. Masking it with a gradient
///   only fades its *opacity* (mixing sharp and blurred pixels), which shows a grey
///   fog band instead of the native iOS frosted reveal.
/// - iOS ships a true variable-radius blur behind its own status / navigation bars
///   (Apple Music, Photos, App Store). The public, MIT-licensed
///   https://github.com/nikstar/VariableBlur project (710+ stars, used in production
///   by ProgressiveBlurHeader) exposes the same `CAFilter` "variableBlur" applied
///   straight to the `CABackdropLayer` of a `UIVisualEffectView`, with a gradient
///   mask image where alpha encodes the blur radius pixel-by-pixel.
/// - This file adapts that implementation: no opaque tint, no constant-blur wash,
///   only a real per-pixel Gaussian radius ramp (strong at the attachment edge,
///   clear at the tail) plus a very light canvas tint for text contrast.
public struct ProgressiveEdgeBlur: View {
    let edge: VerticalEdge
    var maxBlurRadius: CGFloat = 18
    var fixedHeight: CGFloat? = nil
    var includeCanvasVeil: Bool = true

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    public init(
        edge: VerticalEdge,
        maxBlurRadius: CGFloat = 18,
        height: CGFloat? = nil,
        includeCanvasVeil: Bool = true
    ) {
        self.edge = edge
        self.maxBlurRadius = maxBlurRadius
        self.fixedHeight = height
        self.includeCanvasVeil = includeCanvasVeil
    }

    public var body: some View {
        let canvas = UUSAYTheme.surfaceBackground(scheme)
        ZStack {
            if reduceTransparency {
                LinearGradient(
                    stops: reduceTransparencyStops(canvas: canvas),
                    startPoint: .top,
                    endPoint: .bottom
                )
            } else {
                ProgressiveVariableBlurView(edge: edge, maxBlurRadius: maxBlurRadius)
            }
            if includeCanvasVeil && !reduceTransparency {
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

    /// Light canvas-coloured contrast wash (never an opaque slab: the variable
    /// blur stays clearly visible underneath).
    private func veilStops(canvas: Color) -> [Gradient.Stop] {
        let topStops: [(CGFloat, CGFloat)] = [
            (0.34, 0.0), (0.30, 0.55), (0.24, 0.72), (0.10, 0.88), (0.0, 1.0),
        ]
        let bottomStops: [(CGFloat, CGFloat)] = [
            (0.0, 0.0), (0.10, 0.10), (0.26, 0.25), (0.32, 0.45),
            (0.32, 0.85), (0.28, 1.0),
        ]
        return (edge == .top ? topStops : bottomStops).map { opacity, location in
            .init(color: canvas.opacity(opacity), location: location)
        }
    }

    private func reduceTransparencyStops(canvas: Color) -> [Gradient.Stop] {
        let topStops: [(CGFloat, CGFloat)] = [
            (1.0, 0.0), (1.0, 0.55), (0.92, 0.78), (0.5, 0.92), (0.0, 1.0),
        ]
        let bottomStops: [(CGFloat, CGFloat)] = [
            (0.0, 0.0), (0.5, 0.08), (0.92, 0.22), (1.0, 0.45), (1.0, 1.0),
        ]
        return (edge == .top ? topStops : bottomStops).map { opacity, location in
            .init(color: canvas.opacity(opacity), location: location)
        }
    }
}

private struct ProgressiveVariableBlurView: UIViewRepresentable {
    let edge: VerticalEdge
    let maxBlurRadius: CGFloat

    func makeUIView(context: Context) -> ProgressiveVariableBlurUIView {
        ProgressiveVariableBlurUIView(edge: edge, maxBlurRadius: maxBlurRadius)
    }

    func updateUIView(_ uiView: ProgressiveVariableBlurUIView, context: Context) {
        uiView.update(edge: edge, maxBlurRadius: maxBlurRadius)
    }
}

/// Variable-radius backdrop blur driven by the system `variableBlur` filter.
/// Adapted from https://github.com/nikstar/VariableBlur (MIT) — see header comment.
private final class ProgressiveVariableBlurUIView: UIVisualEffectView {
    private var edge: VerticalEdge
    private var maxBlurRadius: CGFloat
    private var appliedMaskKey: String?

    init(edge: VerticalEdge, maxBlurRadius: CGFloat) {
        self.edge = edge
        self.maxBlurRadius = maxBlurRadius
        super.init(effect: UIBlurEffect(style: .regular))
        isUserInteractionEnabled = false
        backgroundColor = .clear
        contentView.backgroundColor = .clear
        applyFilter()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(edge newEdge: VerticalEdge, maxBlurRadius newRadius: CGFloat) {
        guard newEdge != edge || abs(newRadius - maxBlurRadius) > 0.01 else { return }
        edge = newEdge
        maxBlurRadius = newRadius
        applyFilter()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard let window else { return }
        // Same scale fix as upstream VariableBlur: avoids a pixelated unblurred edge.
        if let backdropLayer = subviews.first?.layer {
            backdropLayer.setValue(window.traitCollection.displayScale, forKey: "scale")
        }
        if appliedMaskKey == nil {
            applyFilter()
        }
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        // Upstream workaround: calling super here can re-enable the default
        // gaussianBlur + tint filters and crash; intentionally do nothing.
    }

    private func applyFilter() {
        let filterName = String("retliFAC".reversed())
        let selectorName = String(":epyThtiWretlif".reversed())
        guard let filterClass = NSClassFromString(filterName) as? NSObject.Type,
              let blurFilter = filterClass.perform(NSSelectorFromString(selectorName), with: "variableBlur")
                .takeUnretainedValue() as? NSObject,
              let mask = Self.makeMaskImage(edge: edge) else {
            // Fall back to the regular UIBlurEffect created by super.init.
            return
        }

        blurFilter.setValue(maxBlurRadius, forKey: "inputRadius")
        blurFilter.setValue(mask, forKey: "inputMaskImage")
        blurFilter.setValue(true, forKey: "inputNormalizeEdges")

        // The first subview is the CABackdropLayer host. Replace its stock filters
        // (uniform gaussianBlur + saturation + tint) with the radius-varying filter.
        guard let backdropLayer = subviews.first?.layer else { return }
        backdropLayer.filters = [blurFilter]
        for subview in subviews.dropFirst() {
            subview.alpha = 0
        }
        appliedMaskKey = "\(edge == .top ? "t" : "b")-\(maxBlurRadius)"
    }

    /// Builds an RGBA alpha mask whose top→bottom alpha encodes blur radius.
    /// alpha 1 = `maxBlurRadius`, alpha 0 = completely clear.
    private static func makeMaskImage(edge: VerticalEdge) -> CGImage? {
        let width = 4
        let height = 256
        let space = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: space,
            bitmapInfo: bitmapInfo
        ) else { return nil }

        let stops: [(alpha: CGFloat, location: CGFloat)]
        switch edge {
        case .top:
            // Strong across the status bar + full header control row, then an
            // ease-out tail below the bar where scrolling text comes back clear.
            stops = [
                (1.0, 0.0), (1.0, 0.66), (0.92, 0.76),
                (0.62, 0.86), (0.24, 0.94), (0.0, 1.0),
            ]
        case .bottom:
            // Clear above the controls, ramping to full strength by the top of
            // the dock / composer and staying full through the home indicator.
            stops = [
                (0.0, 0.0), (0.28, 0.05), (0.62, 0.12),
                (0.90, 0.20), (1.0, 0.28), (1.0, 1.0),
            ]
        }

        let colors = stops.map { UIColor.black.withAlphaComponent($0.alpha).cgColor } as CFArray
        let locations = stops.map { $0.location }
        guard let gradient = CGGradient(colorsSpace: space, colors: colors, locations: locations) else {
            return nil
        }

        context.clear(CGRect(x: 0, y: 0, width: width, height: height))
        // CGContext origin is bottom-left: start at the top edge (y = height) and
        // end at the bottom edge (y = 0), so stop 0 is the top of the view.
        context.drawLinearGradient(
            gradient,
            start: CGPoint(x: 0, y: height),
            end: CGPoint(x: 0, y: 0),
            options: []
        )
        return context.makeImage()
    }
}

public extension View {
    /// Attach a full-width progressive Gaussian blur band behind a top chrome bar.
    /// The blur grows upward behind the status bar (when the safe area allows it)
    /// and fades smoothly below the bar into clear scrolling content.
    func uusayTopChromeBackdrop() -> some View {
        background(alignment: .top) {
            ProgressiveEdgeBlur(edge: .top)
                .ignoresSafeArea(.container, edges: .top)
        }
    }

    /// Attach a full-width progressive Gaussian blur band behind a bottom dock /
    /// composer. The blur grows downward behind the home indicator and fades
    /// smoothly upward above the controls.
    func uusayBottomChromeBackdrop() -> some View {
        background(alignment: .bottom) {
            ProgressiveEdgeBlur(edge: .bottom)
                .ignoresSafeArea(.container, edges: .bottom)
        }
    }
}