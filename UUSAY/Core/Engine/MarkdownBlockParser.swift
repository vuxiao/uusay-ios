import Foundation

public enum MarkdownBlock: Identifiable, Equatable, Sendable {
    case heading(id: Int, level: Int, text: String)
    case paragraph(id: Int, text: String)
    case codeBlock(id: Int, language: String, code: String)
    case listItem(id: Int, marker: String, text: String)
    case blockquote(id: Int, text: String)
    case table(id: Int, headers: [String], rows: [[String]])
    case divider(id: Int)

    public var id: Int {
        switch self {
        case .heading(let id, _, _),
             .paragraph(let id, _),
             .codeBlock(let id, _, _),
             .listItem(let id, _, _),
             .blockquote(let id, _),
             .table(let id, _, _),
             .divider(let id):
            return id
        }
    }
}

public enum MarkdownBlockParser {
    public static func parse(_ markdown: String) -> [MarkdownBlock] {
        guard !markdown.isEmpty else { return [] }
        let normalized = markdown.replacingOccurrences(of: "\r\n", with: "\n")
        let lines = normalized.components(separatedBy: "\n")
        var blocks: [MarkdownBlock] = []
        var nextId = 0

        func alloc() -> Int {
            defer { nextId += 1 }
            return nextId
        }

        var i = 0
        var paraBuf: [String] = []

        func flushParagraph() {
            guard !paraBuf.isEmpty else { return }
            let joined = paraBuf.joined(separator: "\n").trimmingCharacters(in: .newlines)
            paraBuf.removeAll(keepingCapacity: true)
            if !joined.isEmpty {
                blocks.append(.paragraph(id: alloc(), text: joined))
            }
        }

        while i < lines.count {
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            // Fenced code block
            if trimmed.hasPrefix("```") {
                flushParagraph()
                let lang = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                var codeLines: [String] = []
                i += 1
                while i < lines.count {
                    let cur = lines[i]
                    if cur.trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                        i += 1
                        break
                    }
                    codeLines.append(cur)
                    i += 1
                }
                blocks.append(.codeBlock(id: alloc(), language: lang, code: codeLines.joined(separator: "\n")))
                continue
            }

            // Blank line
            if trimmed.isEmpty {
                flushParagraph()
                i += 1
                continue
            }

            // Horizontal rule
            if trimmed == "---" || trimmed == "***" || trimmed == "___" {
                flushParagraph()
                blocks.append(.divider(id: alloc()))
                i += 1
                continue
            }

            // Heading
            if trimmed.hasPrefix("#") {
                let level = trimmed.prefix(while: { $0 == "#" }).count
                if (1...6).contains(level) {
                    let after = trimmed.dropFirst(level)
                    if after.first == " " {
                        flushParagraph()
                        blocks.append(.heading(id: alloc(), level: level, text: after.trimmingCharacters(in: .whitespaces)))
                        i += 1
                        continue
                    }
                }
            }

            // Pipe table (header + separator)
            if trimmed.contains("|"), i + 1 < lines.count {
                let sep = lines[i + 1].trimmingCharacters(in: .whitespaces)
                if sep.contains("|"), isTableSeparator(sep) {
                    flushParagraph()
                    let headers = splitTableRow(trimmed)
                    var rows: [[String]] = []
                    i += 2
                    while i < lines.count {
                        let r = lines[i].trimmingCharacters(in: .whitespaces)
                        guard !r.isEmpty, r.contains("|") else { break }
                        rows.append(splitTableRow(r))
                        i += 1
                    }
                    blocks.append(.table(id: alloc(), headers: headers, rows: rows))
                    continue
                }
            }

            // Blockquote
            if trimmed.hasPrefix(">") {
                flushParagraph()
                var qLines: [String] = []
                while i < lines.count {
                    let t = lines[i].trimmingCharacters(in: .whitespaces)
                    guard t.hasPrefix(">") else { break }
                    var content = String(t.dropFirst())
                    if content.hasPrefix(" ") { content.removeFirst() }
                    qLines.append(content)
                    i += 1
                }
                blocks.append(.blockquote(id: alloc(), text: qLines.joined(separator: "\n")))
                continue
            }

            // Unordered list item
            if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") || trimmed.hasPrefix("• ") {
                flushParagraph()
                let content = String(trimmed.dropFirst(2))
                blocks.append(.listItem(id: alloc(), marker: "•", text: content))
                i += 1
                continue
            }

            // Ordered list item
            if let dotIdx = trimmed.firstIndex(of: "."),
               trimmed[..<dotIdx].allSatisfy(\.isNumber),
               !trimmed[..<dotIdx].isEmpty {
                let nextIdx = trimmed.index(after: dotIdx)
                if nextIdx < trimmed.endIndex && trimmed[nextIdx] == " " {
                    flushParagraph()
                    let marker = String(trimmed[...dotIdx])
                    let content = String(trimmed[trimmed.index(after: nextIdx)...])
                    blocks.append(.listItem(id: alloc(), marker: marker, text: content))
                    i += 1
                    continue
                }
            }

            paraBuf.append(line)
            i += 1
        }

        flushParagraph()
        return blocks
    }

    public static func extractMentionedPaths(from text: String) -> [String] {
        guard !text.isEmpty else { return [] }
        // 路径前允许是空白/括号/引号，或紧贴中文（如「已写入/etc/nginx.conf」），否则中文正文里的路径全被漏检。
        let pattern = #"(?:^|[\s`('\"（【]|[\u4e00-\u9fff])(/(?:etc|opt|root|var|usr|home|tmp|srv|proc)/[A-Za-z0-9._/\-]{2,120})"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let nsRange = NSRange(text.startIndex..<text.endIndex, in: text)
        var seen = Set<String>()
        var result: [String] = []
        for match in regex.matches(in: text, range: nsRange) {
            guard match.numberOfRanges >= 2,
                  let range = Range(match.range(at: 1), in: text) else { continue }
            var candidate = String(text[range])
            while candidate.hasSuffix(".") || candidate.hasSuffix(",") || candidate.hasSuffix(")") || candidate.hasSuffix(":") || candidate.hasSuffix(";") {
                candidate.removeLast()
            }
            if !candidate.isEmpty && !seen.contains(candidate) && result.count < 8 {
                seen.insert(candidate)
                result.append(candidate)
            }
        }
        return result
    }

    private static func isTableSeparator(_ line: String) -> Bool {
        let stripped = line.trimmingCharacters(in: CharacterSet(charactersIn: "| "))
        guard !stripped.isEmpty else { return false }
        return stripped.allSatisfy { $0 == "-" || $0 == ":" || $0 == "|" || $0 == " " } && stripped.contains("-")
    }

    private static func splitTableRow(_ line: String) -> [String] {
        var s = line
        if s.hasPrefix("|") { s.removeFirst() }
        if s.hasSuffix("|") { s.removeLast() }
        return s.split(separator: "|", omittingEmptySubsequences: false).map {
            $0.trimmingCharacters(in: .whitespaces)
        }
    }
}
