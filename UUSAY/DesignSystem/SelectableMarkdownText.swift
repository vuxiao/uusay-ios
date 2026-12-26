import SwiftUI
import UIKit

// MARK: - CJK-Safe Inline Markdown Renderer

public enum MarkdownInlineRenderer {
    public static func attributedString(
        from raw: String,
        fontSize: CGFloat,
        textColor: UIColor,
        secondaryColor: UIColor,
        codeBackground: UIColor,
        accentColor: UIColor,
        baseWeight: UIFont.Weight = .regular,
        lineSpacing: CGFloat = 4
    ) -> NSAttributedString {
        let result = NSMutableAttributedString()
        let baseFont = UIFont.systemFont(ofSize: fontSize, weight: baseWeight)
        let boldFont = UIFont.systemFont(ofSize: fontSize, weight: .semibold)
        let italicFont = UIFont.italicSystemFont(ofSize: fontSize)
        let boldItalicFont: UIFont = {
            if let desc = boldFont.fontDescriptor.withSymbolicTraits([.traitBold, .traitItalic]) {
                return UIFont(descriptor: desc, size: fontSize)
            }
            return boldFont
        }()
        let codeFont = UIFont.monospacedSystemFont(ofSize: max(11, fontSize - 1.5), weight: .regular)

        let baseAttrs: [NSAttributedString.Key: Any] = [
            .font: baseFont,
            .foregroundColor: textColor,
        ]

        let chars = Array(raw)
        var i = 0
        var buf = ""

        func flush(_ attrs: [NSAttributedString.Key: Any] = baseAttrs) {
            if !buf.isEmpty {
                result.append(NSAttributedString(string: buf, attributes: attrs))
                buf = ""
            }
        }

        func findClosing(_ marker: [Character], from start: Int) -> Int? {
            let mLen = marker.count
            guard start + mLen <= chars.count else { return nil }
            var j = start
            while j + mLen <= chars.count {
                var matched = true
                for k in 0..<mLen {
                    if chars[j + k] != marker[k] {
                        matched = false
                        break
                    }
                }
                if matched {
                    return j
                }
                j += 1
            }
            return nil
        }

        while i < chars.count {
            let ch = chars[i]

            // Escaped markdown char
            if ch == "\\", i + 1 < chars.count {
                let next = chars[i + 1]
                if "*_`~[]()\\".contains(next) {
                    buf.append(next)
                    i += 2
                    continue
                }
            }

            // Inline code: `...`
            if ch == "`", let close = findClosing(["`"], from: i + 1), close > i + 1 {
                flush()
                let code = String(chars[(i + 1)..<close])
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: codeFont,
                    .foregroundColor: textColor,
                    .backgroundColor: codeBackground,
                ]
                result.append(NSAttributedString(string: " \(code) ", attributes: attrs))
                i = close + 1
                continue
            }

            // Bold + Italic: ***...***
            if ch == "*", i + 2 < chars.count, chars[i + 1] == "*", chars[i + 2] == "*",
               let close = findClosing(["*", "*", "*"], from: i + 3), close > i + 3 {
                flush()
                let inner = String(chars[(i + 3)..<close])
                result.append(NSAttributedString(string: inner, attributes: [
                    .font: boldItalicFont,
                    .foregroundColor: textColor,
                ]))
                i = close + 3
                continue
            }

            // Bold: **...** (CJK-safe: works immediately beside Chinese text & punctuation!)
            if ch == "*", i + 1 < chars.count, chars[i + 1] == "*",
               let close = findClosing(["*", "*"], from: i + 2), close > i + 2 {
                flush()
                let inner = String(chars[(i + 2)..<close])
                let sub = attributedString(
                    from: inner,
                    fontSize: fontSize,
                    textColor: textColor,
                    secondaryColor: secondaryColor,
                    codeBackground: codeBackground,
                    accentColor: accentColor,
                    baseWeight: .semibold,
                    lineSpacing: lineSpacing
                )
                result.append(sub)
                i = close + 2
                continue
            }

            // Strikethrough: ~~...~~
            if ch == "~", i + 1 < chars.count, chars[i + 1] == "~",
               let close = findClosing(["~", "~"], from: i + 2), close > i + 2 {
                flush()
                let inner = String(chars[(i + 2)..<close])
                result.append(NSAttributedString(string: inner, attributes: [
                    .font: baseFont,
                    .foregroundColor: secondaryColor,
                    .strikethroughStyle: NSUnderlineStyle.single.rawValue,
                ]))
                i = close + 2
                continue
            }

            // Italic: *...* (only when non-space after opening *)
            if ch == "*", i + 1 < chars.count, chars[i + 1] != " ", chars[i + 1] != "*",
               let close = findClosing(["*"], from: i + 1), close > i + 1, chars[close - 1] != " " {
                flush()
                let inner = String(chars[(i + 1)..<close])
                result.append(NSAttributedString(string: inner, attributes: [
                    .font: italicFont,
                    .foregroundColor: textColor,
                ]))
                i = close + 1
                continue
            }

            // Markdown link: [label](url)
            if ch == "[", let closeBracket = findClosing(["]"], from: i + 1),
               closeBracket + 1 < chars.count, chars[closeBracket + 1] == "(",
               let closeParen = findClosing([")"], from: closeBracket + 2) {
                let label = String(chars[(i + 1)..<closeBracket])
                let urlString = String(chars[(closeBracket + 2)..<closeParen]).trimmingCharacters(in: .whitespaces)
                if !label.isEmpty, let url = URL(string: urlString), ["http", "https", "mailto"].contains(url.scheme?.lowercased() ?? "") {
                    flush()
                    result.append(NSAttributedString(string: label, attributes: [
                        .font: baseFont,
                        .foregroundColor: accentColor,
                        .link: url,
                        .underlineStyle: NSUnderlineStyle.single.rawValue,
                    ]))
                    i = closeParen + 1
                    continue
                }
            }

            buf.append(ch)
            i += 1
        }

        flush()

        let para = NSMutableParagraphStyle()
        para.lineSpacing = lineSpacing
        result.addAttribute(.paragraphStyle, value: para, range: NSRange(location: 0, length: result.length))
        return result
    }
}

// MARK: - Native UIKit Blue-Selection Text View with Liquid Glass Edit Menu Actions

public struct SelectableTextView: UIViewRepresentable {
    let attributedText: NSAttributedString
    let tintColor: Color
    var hugContent: Bool = false
    var onQuote: ((String) -> Void)? = nil
    var onEdit: (() -> Void)? = nil

    public init(
        attributedText: NSAttributedString,
        tintColor: Color = .accentColor,
        hugContent: Bool = false,
        onQuote: ((String) -> Void)? = nil,
        onEdit: (() -> Void)? = nil
    ) {
        self.attributedText = attributedText
        self.tintColor = tintColor
        self.hugContent = hugContent
        self.onQuote = onQuote
        self.onEdit = onEdit
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(onQuote: onQuote, onEdit: onEdit)
    }

    public func makeUIView(context: Context) -> UITextView {
        let tv = NonScrollingSelectableTextView()
        tv.isEditable = false
        tv.isSelectable = true
        tv.isScrollEnabled = false
        tv.backgroundColor = .clear
        tv.textContainerInset = .zero
        tv.textContainer.lineFragmentPadding = 0
        tv.dataDetectorTypes = [.link]
        tv.adjustsFontForContentSizeCategory = false
        tv.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        tv.setContentHuggingPriority(.required, for: .vertical)
        tv.delegate = context.coordinator
        tv.tintColor = UIColor(tintColor)
        tv.linkTextAttributes = [.foregroundColor: UIColor(tintColor)]
        tv.attributedText = attributedText
        return tv
    }

    public func updateUIView(_ uiView: UITextView, context: Context) {
        context.coordinator.onQuote = onQuote
        context.coordinator.onEdit = onEdit
        uiView.tintColor = UIColor(tintColor)
        uiView.linkTextAttributes = [.foregroundColor: UIColor(tintColor)]
        if !uiView.attributedText.isEqual(to: attributedText) {
            uiView.attributedText = attributedText
            uiView.invalidateIntrinsicContentSize()
        }
    }

    public func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextView, context: Context) -> CGSize? {
        let targetWidth: CGFloat
        if let w = proposal.width, w.isFinite, w > 1 {
            targetWidth = w
        } else {
            targetWidth = max(120, UIScreen.main.bounds.width - 110)
        }
        let fitted = uiView.sizeThatFits(CGSize(width: targetWidth, height: .greatestFiniteMagnitude))
        if hugContent {
            return CGSize(width: ceil(min(targetWidth, fitted.width)), height: ceil(fitted.height))
        }
        return CGSize(width: targetWidth, height: ceil(fitted.height))
    }

    public final class Coordinator: NSObject, UITextViewDelegate {
        var onQuote: ((String) -> Void)?
        var onEdit: (() -> Void)?

        init(onQuote: ((String) -> Void)?, onEdit: (() -> Void)?) {
            self.onQuote = onQuote
            self.onEdit = onEdit
        }

        public func textView(
            _ textView: UITextView,
            editMenuForTextIn range: NSRange,
            suggestedActions: [UIMenuElement]
        ) -> UIMenu? {
            var customActions: [UIMenuElement] = []

            if let swiftRange = Range(range, in: textView.text ?? "") {
                let selected = String((textView.text ?? "")[swiftRange]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !selected.isEmpty, let onQuote {
                    let quoteAction = UIAction(title: "引用追问", image: UIImage(systemName: "text.quote")) { _ in
                        onQuote(selected)
                    }
                    customActions.append(quoteAction)
                }
            }

            if let onEdit {
                let editAction = UIAction(title: "修改", image: UIImage(systemName: "pencil")) { _ in
                    onEdit()
                }
                customActions.append(editAction)
            }

            if customActions.isEmpty {
                return UIMenu(children: suggestedActions)
            }
            return UIMenu(children: customActions + suggestedActions)
        }
    }
}

private final class NonScrollingSelectableTextView: UITextView {
    override var canBecomeFirstResponder: Bool { true }
}
