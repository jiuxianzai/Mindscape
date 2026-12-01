import Foundation

/// 备注工具栏可以执行的 Markdown 动作。
enum MarkdownAction: Equatable {
    case bold
    case italic
    case strikethrough
    case inlineCode
    case highlight(NoteMarkdown.HighlightColor)
    case heading(Int)
    case bulletList
    case orderedList
    case quote
    case codeBlock
    case clearFormatting
    case link(URL)
}

struct MarkdownEdit: Equatable {
    var text: String
    var selection: NSRange
}

/// 备注里的 Markdown 编辑逻辑：只管文本和选区，不碰 UI。
/// 工具栏、卡片快捷操作、测试都走这一份实现。
enum MarkdownFormatting {
    // MARK: - 入口

    static func apply(_ action: MarkdownAction, to text: String, selection: NSRange) -> MarkdownEdit {
        let ns = text as NSString
        let range = clamped(selection, ns.length)

        switch action {
        case .bold:
            return applyInlineOrLines("**", "**", placeholder: "文字", text: text, selection: range)
        case .italic:
            return applyInlineOrLines("*", "*", placeholder: "文字", text: text, selection: range)
        case .strikethrough:
            return applyInlineOrLines("~~", "~~", placeholder: "文字", text: text, selection: range)
        case .inlineCode:
            return applyInlineOrLines("`", "`", placeholder: "代码", text: text, selection: range)
        case .highlight(let color):
            return applyHighlightOrLines(color, text: text, selection: range)
        case .heading(let level):
            return applyBlock(.heading(max(1, min(level, 6))), text: text, selection: range)
        case .bulletList:
            return applyBlock(.bullet, text: text, selection: range)
        case .orderedList:
            return applyBlock(.ordered, text: text, selection: range)
        case .quote:
            return applyBlock(.quote, text: text, selection: range)
        case .codeBlock:
            return applyCodeBlock(text: text, selection: range)
        case .clearFormatting:
            return applyClear(text: text, selection: range)
        case .link(let url):
            return applyLink(url, text: text, selection: range)
        }
    }

    /// 卡片上的快捷操作没有文本选区，按整条备注处理。
    static func applyToWholeNote(_ action: MarkdownAction, to text: String) -> String {
        switch action {
        case .bold:
            return applyWholeInline(text, prefix: "**", suffix: "**")
        case .italic:
            return applyWholeInline(text, prefix: "*", suffix: "*")
        case .strikethrough:
            return applyWholeInline(text, prefix: "~~", suffix: "~~")
        case .inlineCode:
            return applyWholeInline(text, prefix: "`", suffix: "`")
        case .highlight(let color):
            return applyWholeHighlight(text, color: color)
        case .heading(let level):
            return applyBlock(.heading(max(1, min(level, 6))), text: text, selection: NSRange(location: 0, length: (text as NSString).length)).text
        case .bulletList:
            return applyBlock(.bullet, text: text, selection: NSRange(location: 0, length: (text as NSString).length)).text
        case .orderedList:
            return applyBlock(.ordered, text: text, selection: NSRange(location: 0, length: (text as NSString).length)).text
        case .quote:
            return applyBlock(.quote, text: text, selection: NSRange(location: 0, length: (text as NSString).length)).text
        case .codeBlock:
            return applyWholeCodeBlock(text)
        case .clearFormatting:
            return plainText(text)
        case .link:
            return text
        }
    }

    /// 只留下文字，去掉所有 Markdown 标记。
    static func plainText(_ text: String) -> String {
        let document = NoteMarkdown.parse(text)
        var lines: [String] = []
        for line in document.lines {
            switch line.kind {
            case .blank:
                lines.append("")
            case .rule:
                continue
            case .text, .heading, .bullet, .ordered, .task, .quote, .code:
                lines.append(line.runs.map(\.text).joined())
            }
        }
        return lines.joined(separator: "\n")
    }

    // MARK: - 行内样式

    private static func applyInlineOrLines(
        _ prefix: String,
        _ suffix: String,
        placeholder: String,
        text: String,
        selection: NSRange
    ) -> MarkdownEdit {
        let ns = text as NSString
        let range = clamped(selection, ns.length)
        if range.length > 0, ns.substring(with: range).contains("\n") {
            return applyInlineLines(prefix, suffix, text: text, selection: range)
        }
        return applyInline(prefix, suffix, placeholder: placeholder, text: text, selection: range)
    }

    /// 多行选区按行处理：整段包一层 ** 会在换行处失效，还会把每行的标题 / 列表标记吞掉。
    private static func applyInlineLines(
        _ prefix: String,
        _ suffix: String,
        text: String,
        selection: NSRange
    ) -> MarkdownEdit {
        let lines = splitLines(text)
        let range = clamped(selection, (text as NSString).length)
        let indices = selectedLineIndices(lines, range: range, textLength: (text as NSString).length)
        let fences = fenceFlags(lines)
        let eligible = indices.filter {
            !fences[$0] && !lines[$0].text.trimmingCharacters(in: .whitespaces).isEmpty
        }
        guard !eligible.isEmpty else { return MarkdownEdit(text: text, selection: range) }

        let parsed = eligible.map { parseLine(lines[$0].text) }
        let allWrapped = parsed.allSatisfy { isWrapped($0.content, prefix: prefix, suffix: suffix) }
        let allMarked = parsed.allSatisfy {
            isWrapped($0.content, prefix: prefix, suffix: suffix)
                || containsInlineMarker($0.content, prefix: prefix)
        }
        var newLines = indices.map { lines[$0].text }

        for (slot, index) in indices.enumerated() {
            guard !fences[index], !lines[index].text.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
            let line = parseLine(lines[index].text)
            let content: String
            if allWrapped {
                content = unwrap(line.content, prefix: prefix, suffix: suffix)
            } else if allMarked {
                // 每一行都已经有标记时，再点一次表示关闭；部分加粗的行要清掉标记
                content = isWrapped(line.content, prefix: prefix, suffix: suffix)
                    ? unwrap(line.content, prefix: prefix, suffix: suffix)
                    : stripInlineMarker(line.content, prefix: prefix)
            } else if isWrapped(line.content, prefix: prefix, suffix: suffix)
                        || containsInlineMarker(line.content, prefix: prefix) {
                content = line.content
            } else {
                content = prefix + line.content + suffix
            }
            newLines[slot] = line.indent + line.marker + content
        }
        return replace(lines: lines, indices: indices, with: newLines, in: text)
    }

    private static func applyHighlightOrLines(
        _ color: NoteMarkdown.HighlightColor,
        text: String,
        selection: NSRange
    ) -> MarkdownEdit {
        let ns = text as NSString
        let range = clamped(selection, ns.length)
        if range.length > 0, ns.substring(with: range).contains("\n") {
            return applyHighlightLines(color, text: text, selection: range)
        }
        return applyHighlight(color, text: text, selection: range)
    }

    private static func applyHighlightLines(
        _ color: NoteMarkdown.HighlightColor,
        text: String,
        selection: NSRange
    ) -> MarkdownEdit {
        let lines = splitLines(text)
        let range = clamped(selection, (text as NSString).length)
        let indices = selectedLineIndices(lines, range: range, textLength: (text as NSString).length)
        let fences = fenceFlags(lines)
        let eligible = indices.filter {
            !fences[$0] && !lines[$0].text.trimmingCharacters(in: .whitespaces).isEmpty
        }
        guard !eligible.isEmpty else { return MarkdownEdit(text: text, selection: range) }

        let parsed = eligible.map { parseLine(lines[$0].text) }
        let wrappers = parsed.map { highlightWrapper($0.content) }
        let allSameColor = wrappers.allSatisfy { $0?.color == color }
        let prefix = highlightPrefix(color)
        var newLines = indices.map { lines[$0].text }

        for (slot, index) in indices.enumerated() {
            guard !fences[index], !lines[index].text.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
            let line = parseLine(lines[index].text)
            let content: String
            if allSameColor {
                content = wrappers[slot]?.inner ?? line.content
            } else {
                content = prefix + stripHighlightMarkers(line.content) + "=="
            }
            newLines[slot] = line.indent + line.marker + content
        }
        return replace(lines: lines, indices: indices, with: newLines, in: text)
    }

    private static func applyInline(
        _ prefix: String,
        _ suffix: String,
        placeholder: String,
        text: String,
        selection: NSRange
    ) -> MarkdownEdit {
        let ns = text as NSString
        let range = clamped(selection, ns.length)
        let prefixLength = (prefix as NSString).length
        let suffixLength = (suffix as NSString).length

        if range.length == 0 {
            let replacement = prefix + placeholder + suffix
            let newText = ns.replacingCharacters(in: range, with: replacement)
            return MarkdownEdit(
                text: newText,
                selection: NSRange(location: range.location + prefixLength, length: (placeholder as NSString).length)
            )
        }

        let selected = ns.substring(with: range)
        if isWrapped(selected, prefix: prefix, suffix: suffix) {
            let inner = unwrap(selected, prefix: prefix, suffix: suffix)
            let newText = ns.replacingCharacters(in: range, with: inner)
            return MarkdownEdit(
                text: newText,
                selection: NSRange(location: range.location, length: (inner as NSString).length)
            )
        }

        if range.location >= prefixLength,
           NSMaxRange(range) + suffixLength <= ns.length,
           ns.substring(with: NSRange(location: range.location - prefixLength, length: prefixLength)) == prefix,
           ns.substring(with: NSRange(location: NSMaxRange(range), length: suffixLength)) == suffix,
           !ambiguousSingleMarker(prefix, in: ns, range: range) {
            let mutable = NSMutableString(string: text)
            mutable.replaceCharacters(in: NSRange(location: NSMaxRange(range), length: suffixLength), with: "")
            mutable.replaceCharacters(in: NSRange(location: range.location - prefixLength, length: prefixLength), with: "")
            return MarkdownEdit(
                text: mutable as String,
                selection: NSRange(location: range.location - prefixLength, length: range.length)
            )
        }

        let replacement = prefix + selected + suffix
        let newText = ns.replacingCharacters(in: range, with: replacement)
        return MarkdownEdit(
            text: newText,
            selection: NSRange(location: range.location + prefixLength, length: (selected as NSString).length)
        )
    }

    private static func isWrapped(_ content: String, prefix: String, suffix: String) -> Bool {
        let ns = content as NSString
        let prefixLength = (prefix as NSString).length
        let suffixLength = (suffix as NSString).length
        guard ns.length >= prefixLength + suffixLength,
              ns.hasPrefix(prefix), ns.hasSuffix(suffix) else { return false }
        if prefix == "*" && ns.hasPrefix("**") && ns.hasSuffix("**") { return false }
        if prefix == "_" && ns.hasPrefix("__") && ns.hasSuffix("__") { return false }
        if prefix == "`" && ns.hasPrefix("``") && ns.hasSuffix("``") { return false }
        return true
    }

    private static func unwrap(_ content: String, prefix: String, suffix: String) -> String {
        let ns = content as NSString
        return ns.substring(with: NSRange(
            location: (prefix as NSString).length,
            length: ns.length - (prefix as NSString).length - (suffix as NSString).length
        ))
    }

    /// 选区在 **粗体** 里面时，点斜体不能把粗体的两个星号拆掉。
    private static func ambiguousSingleMarker(_ prefix: String, in ns: NSString, range: NSRange) -> Bool {
        guard prefix == "*" || prefix == "_" || prefix == "`" else { return false }
        let doubled = String(repeating: prefix, count: 2)
        if range.location >= 2,
           ns.substring(with: NSRange(location: range.location - 2, length: 2)) == doubled {
            return true
        }
        if NSMaxRange(range) + 2 <= ns.length,
           ns.substring(with: NSRange(location: NSMaxRange(range), length: 2)) == doubled {
            return true
        }
        return false
    }

    // MARK: - 高亮

    private struct HighlightBounds {
        var openRange: NSRange
        var closeRange: NSRange
        var contentRange: NSRange
        var color: NoteMarkdown.HighlightColor
        var includesMarkers: Bool
        var content: String
    }

    private static func highlightPrefix(_ color: NoteMarkdown.HighlightColor) -> String {
        color == .yellow ? "==" : "=={\(color.token)}"
    }

    private static func applyHighlight(
        _ color: NoteMarkdown.HighlightColor,
        text: String,
        selection: NSRange
    ) -> MarkdownEdit {
        let ns = text as NSString
        let range = clamped(selection, ns.length)
        let prefix = highlightPrefix(color)
        let prefixLength = (prefix as NSString).length

        if range.length == 0 {
            let placeholder = "高亮"
            let replacement = prefix + placeholder + "=="
            let newText = ns.replacingCharacters(in: range, with: replacement)
            return MarkdownEdit(
                text: newText,
                selection: NSRange(location: range.location + prefixLength, length: (placeholder as NSString).length)
            )
        }

        if let existing = highlightBounds(in: ns, range: range) {
            if existing.color == color {
                let mutable = NSMutableString(string: text)
                if existing.includesMarkers {
                    mutable.replaceCharacters(in: range, with: existing.content)
                    return MarkdownEdit(
                        text: mutable as String,
                        selection: NSRange(location: range.location, length: (existing.content as NSString).length)
                    )
                }
                mutable.replaceCharacters(in: existing.closeRange, with: "")
                mutable.replaceCharacters(in: existing.openRange, with: "")
                return MarkdownEdit(
                    text: mutable as String,
                    selection: NSRange(
                        location: existing.contentRange.location - existing.openRange.length,
                        length: existing.contentRange.length
                    )
                )
            }

            if existing.includesMarkers {
                let replacement = prefix + existing.content + "=="
                let newText = ns.replacingCharacters(in: range, with: replacement)
                return MarkdownEdit(
                    text: newText,
                    selection: NSRange(location: range.location + prefixLength, length: (existing.content as NSString).length)
                )
            }
            let mutable = NSMutableString(string: text)
            mutable.replaceCharacters(in: existing.openRange, with: prefix)
            return MarkdownEdit(
                text: mutable as String,
                selection: NSRange(
                    location: existing.contentRange.location + prefixLength - existing.openRange.length,
                    length: existing.contentRange.length
                )
            )
        }

        let selected = ns.substring(with: range)
        let replacement = prefix + selected + "=="
        let newText = ns.replacingCharacters(in: range, with: replacement)
        return MarkdownEdit(
            text: newText,
            selection: NSRange(location: range.location + prefixLength, length: (selected as NSString).length)
        )
    }

    private static func highlightBounds(in ns: NSString, range: NSRange) -> HighlightBounds? {
        let selected = ns.substring(with: range)
        let selectedNS = selected as NSString
        if let open = openMarker(selectedNS, at: 0),
           selectedNS.length >= open.length + 2,
           selectedNS.hasSuffix("==") {
            let contentLength = selectedNS.length - open.length - 2
            if contentLength > 0 {
                return HighlightBounds(
                    openRange: NSRange(location: range.location, length: open.length),
                    closeRange: NSRange(location: range.location + range.length - 2, length: 2),
                    contentRange: NSRange(location: range.location + open.length, length: contentLength),
                    color: open.color,
                    includesMarkers: true,
                    content: selectedNS.substring(with: NSRange(location: open.length, length: contentLength))
                )
            }
        }

        guard let openStart = doubleEqualsBefore(ns, before: range.location),
              let open = openMarker(ns, at: openStart),
              openStart + open.length <= range.location,
              let closeStart = doubleEqualsAfter(ns, from: NSMaxRange(range)),
              closeStart >= openStart + open.length,
              closeStart > openStart + open.length else { return nil }

        return HighlightBounds(
            openRange: NSRange(location: openStart, length: open.length),
            closeRange: NSRange(location: closeStart, length: 2),
            contentRange: NSRange(location: openStart + open.length, length: closeStart - openStart - open.length),
            color: open.color,
            includesMarkers: false,
            content: ns.substring(with: NSRange(location: openStart + open.length, length: closeStart - openStart - open.length))
        )
    }

    private static func openMarker(_ ns: NSString, at index: Int) -> (length: Int, color: NoteMarkdown.HighlightColor)? {
        guard index + 1 < ns.length,
              ns.character(at: index) == 61,
              ns.character(at: index + 1) == 61 else { return nil }
        if index + 2 < ns.length, ns.character(at: index + 2) == 123 {
            var cursor = index + 3
            while cursor < ns.length, cursor - (index + 3) < 24 {
                if ns.character(at: cursor) == 125 {
                    let token = ns.substring(with: NSRange(location: index + 3, length: cursor - (index + 3)))
                    guard let color = NoteMarkdown.HighlightColor.named(token) else { return nil }
                    return (cursor + 1 - index, color)
                }
                cursor += 1
            }
            return nil
        }
        return (2, .yellow)
    }

    private static func doubleEqualsBefore(_ ns: NSString, before location: Int) -> Int? {
        var index = location - 2
        while index >= 0 {
            if ns.character(at: index) == 61, ns.character(at: index + 1) == 61 { return index }
            index -= 1
        }
        return nil
    }

    private static func doubleEqualsAfter(_ ns: NSString, from location: Int) -> Int? {
        var index = location
        while index + 1 < ns.length {
            if ns.character(at: index) == 92 {
                index += 2
                continue
            }
            if ns.character(at: index) == 61, ns.character(at: index + 1) == 61 { return index }
            index += 1
        }
        return nil
    }

    // MARK: - 链接

    private static func applyLink(_ url: URL, text: String, selection: NSRange) -> MarkdownEdit {
        let ns = text as NSString
        let range = clamped(selection, ns.length)
        let destination = url.absoluteString

        if range.length == 0 {
            let placeholder = "文字"
            let replacement = "[\(placeholder)](\(destination))"
            let newText = ns.replacingCharacters(in: range, with: replacement)
            return MarkdownEdit(
                text: newText,
                selection: NSRange(location: range.location + 1, length: (placeholder as NSString).length)
            )
        }

        let selected = ns.substring(with: range)
        if let label = markdownLinkLabel(selected) {
            let replacement = "[\(label)](\(destination))"
            let newText = ns.replacingCharacters(in: range, with: replacement)
            return MarkdownEdit(
                text: newText,
                selection: NSRange(location: range.location + 1, length: (label as NSString).length)
            )
        }

        let replacement = "[\(selected)](\(destination))"
        let newText = ns.replacingCharacters(in: range, with: replacement)
        return MarkdownEdit(
            text: newText,
            selection: NSRange(location: range.location + 1, length: (selected as NSString).length)
        )
    }

    private static func markdownLinkLabel(_ content: String) -> String? {
        let ns = content as NSString
        guard ns.hasPrefix("["), ns.hasSuffix(")") else { return nil }
        guard let closeBracket = content.firstIndex(of: "]") else { return nil }
        let afterBracket = content.index(after: closeBracket)
        guard afterBracket < content.endIndex, content[afterBracket] == "(" else { return nil }
        return String(content[content.index(after: content.startIndex)..<closeBracket])
    }

    // MARK: - 行级样式

    private enum BlockStyle: Equatable {
        case heading(Int)
        case bullet
        case ordered
        case quote
        case task
    }

    private struct ParsedLine {
        var indent: String
        var marker: String
        var content: String
        var style: BlockStyle?
    }

    private static func applyBlock(_ style: BlockStyle, text: String, selection: NSRange) -> MarkdownEdit {
        let lines = splitLines(text)
        let range = clamped(selection, (text as NSString).length)
        let indices = selectedLineIndices(lines, range: range, textLength: (text as NSString).length)
        let fences = fenceFlags(lines)
        let eligible = indices.filter {
            !fences[$0] && !lines[$0].text.trimmingCharacters(in: .whitespaces).isEmpty
        }
        guard !eligible.isEmpty else { return MarkdownEdit(text: text, selection: range) }

        let parsed = eligible.map { parseLine(lines[$0].text) }
        let allMatch = parsed.allSatisfy { $0.style == style }
        var newLines = indices.map { lines[$0].text }
        var orderedNumber = 1

        for (slot, index) in indices.enumerated() {
            guard !fences[index], !lines[index].text.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
            let line = parseLine(lines[index].text)
            if allMatch {
                newLines[slot] = line.indent + line.content
            } else {
                let marker: String
                switch style {
                case .heading(let level):
                    marker = String(repeating: "#", count: level) + " "
                case .bullet:
                    marker = "- "
                case .ordered:
                    marker = "\(orderedNumber). "
                    orderedNumber += 1
                case .quote:
                    marker = "> "
                case .task:
                    marker = "- [ ] "
                }
                newLines[slot] = line.indent + marker + line.content
            }
        }

        return replace(lines: lines, indices: indices, with: newLines, in: text)
    }

    private static func parseLine(_ line: String) -> ParsedLine {
        let ns = line as NSString
        var index = 0
        while index < ns.length {
            let code = ns.character(at: index)
            guard code == 32 || code == 9 else { break }
            index += 1
        }
        let indent = ns.substring(to: index)
        let rest = ns.substring(from: index)
        let restNS = rest as NSString

        guard restNS.length > 0 else {
            return ParsedLine(indent: indent, marker: "", content: "", style: nil)
        }

        if restNS.character(at: 0) == 35 {
            var level = 0
            while level < 6, level < restNS.length, restNS.character(at: level) == 35 { level += 1 }
            if level > 0, level < restNS.length,
               restNS.character(at: level) == 32 || restNS.character(at: level) == 9 {
                var end = level + 1
                while end < restNS.length, restNS.character(at: end) == 32 || restNS.character(at: end) == 9 { end += 1 }
                return ParsedLine(
                    indent: indent,
                    marker: restNS.substring(to: end),
                    content: restNS.substring(from: end),
                    style: .heading(level)
                )
            }
        }

        if restNS.length >= 5,
           restNS.character(at: 0) == 45, restNS.character(at: 1) == 32,
           restNS.character(at: 2) == 91, restNS.character(at: 4) == 93 {
            let state = restNS.character(at: 3)
            if (state == 32 || state == 120 || state == 88),
               restNS.length > 5,
               restNS.character(at: 5) == 32 || restNS.character(at: 5) == 9 {
                var end = 5
                while end < restNS.length, restNS.character(at: end) == 32 || restNS.character(at: end) == 9 { end += 1 }
                return ParsedLine(
                    indent: indent,
                    marker: restNS.substring(to: end),
                    content: restNS.substring(from: end),
                    style: .task
                )
            }
        }

        let first = restNS.character(at: 0)
        if (first == 45 || first == 42 || first == 43),
           restNS.length > 1,
           restNS.character(at: 1) == 32 || restNS.character(at: 1) == 9 {
            var end = 1
            while end < restNS.length, restNS.character(at: end) == 32 || restNS.character(at: end) == 9 { end += 1 }
            return ParsedLine(
                indent: indent,
                marker: restNS.substring(to: end),
                content: restNS.substring(from: end),
                style: .bullet
            )
        }

        var digits = 0
        while digits < restNS.length, restNS.character(at: digits) >= 48, restNS.character(at: digits) <= 57, digits < 4 {
            digits += 1
        }
        if digits > 0, digits < restNS.length {
            let delimiter = restNS.character(at: digits)
            if (delimiter == 46 || delimiter == 41), digits + 1 < restNS.length {
                let spacing = restNS.character(at: digits + 1)
                if spacing == 32 || spacing == 9 {
                    var end = digits + 1
                    while end < restNS.length, restNS.character(at: end) == 32 || restNS.character(at: end) == 9 { end += 1 }
                    return ParsedLine(
                        indent: indent,
                        marker: restNS.substring(to: end),
                        content: restNS.substring(from: end),
                        style: .ordered
                    )
                }
            }
        }

        if restNS.character(at: 0) == 62 {
            var end = 1
            while end < restNS.length, restNS.character(at: end) == 32 || restNS.character(at: end) == 9 { end += 1 }
            return ParsedLine(
                indent: indent,
                marker: restNS.substring(to: end),
                content: restNS.substring(from: end),
                style: .quote
            )
        }

        return ParsedLine(indent: indent, marker: "", content: rest, style: nil)
    }

    // MARK: - 代码块 / 清空

    private static func applyCodeBlock(text: String, selection: NSRange) -> MarkdownEdit {
        let lines = splitLines(text)
        let range = clamped(selection, (text as NSString).length)
        let indices = selectedLineIndices(lines, range: range, textLength: (text as NSString).length)
        guard !indices.isEmpty else {
            return MarkdownEdit(text: text, selection: range)
        }

        let block = indices.map { lines[$0].text }
        let trimmedFirst = block.first?.trimmingCharacters(in: .whitespaces) ?? ""
        let trimmedLast = block.last?.trimmingCharacters(in: .whitespaces) ?? ""
        let wasFenced = block.count >= 2
            && isFenceLine(trimmedFirst)
            && isFenceLine(trimmedLast)
            && trimmedFirst.first == trimmedLast.first

        let newLines: [String]
        if wasFenced {
            newLines = Array(block.dropFirst().dropLast())
        } else {
            let fence = fenceMarker(for: block.joined(separator: "\n"))
            newLines = [fence] + block + [fence]
        }

        let edit = replace(lines: lines, indices: indices, with: newLines, in: text)
        guard !wasFenced, newLines.count >= 3 else { return edit }

        let firstLineLength = (newLines[0] + "\n" as NSString).length
        let inner = newLines.dropFirst().dropLast().joined(separator: "\n")
        return MarkdownEdit(
            text: edit.text,
            selection: NSRange(location: edit.selection.location + firstLineLength, length: (inner as NSString).length)
        )
    }

    private static func applyWholeCodeBlock(_ text: String) -> String {
        var lines = text.components(separatedBy: "\n")
        let trimmedFirst = lines.first?.trimmingCharacters(in: .whitespaces) ?? ""
        let trimmedLast = lines.last?.trimmingCharacters(in: .whitespaces) ?? ""
        if lines.count >= 2, isFenceLine(trimmedFirst), isFenceLine(trimmedLast),
           trimmedFirst.first == trimmedLast.first {
            lines.removeFirst()
            lines.removeLast()
            return lines.joined(separator: "\n")
        }
        let fence = fenceMarker(for: text)
        return "\(fence)\n\(text)\n\(fence)"
    }

    private static func isFenceLine(_ trimmed: String) -> Bool {
        guard trimmed.count >= 3, let first = trimmed.first, first == "`" || first == "~" else { return false }
        return trimmed.allSatisfy { $0 == first }
    }

    private static func fenceMarker(for text: String) -> String {
        if text.contains("```") {
            return text.contains("~~~") ? "````" : "~~~"
        }
        return "```"
    }

    private static func applyClear(text: String, selection: NSRange) -> MarkdownEdit {
        let ns = text as NSString
        let range = clamped(selection, ns.length)

        if range.length == 0 {
            let cleared = plainText(text)
            return MarkdownEdit(
                text: cleared,
                selection: NSRange(location: 0, length: (cleared as NSString).length)
            )
        }

        let lines = splitLines(text)
        let indices = selectedLineIndices(lines, range: range, textLength: ns.length)
        guard let first = indices.first, let last = indices.last else {
            return MarkdownEdit(text: text, selection: range)
        }
        let blockStart = lines[first].fullRange.location
        let blockEnd = NSMaxRange(lines[last].fullRange)
        let block = ns.substring(with: NSRange(location: blockStart, length: blockEnd - blockStart))
        let cleared = plainText(block)
        let newText = ns.replacingCharacters(
            in: NSRange(location: blockStart, length: blockEnd - blockStart),
            with: cleared
        )
        return MarkdownEdit(
            text: newText,
            selection: NSRange(location: blockStart, length: (cleared as NSString).length)
        )
    }

    // MARK: - 整条备注

    private static func applyWholeInline(_ text: String, prefix: String, suffix: String) -> String {
        let lines = splitLines(text)
        let fences = fenceFlags(lines)
        var eligible: [Int] = []
        for index in lines.indices where !fences[index] && !lines[index].text.trimmingCharacters(in: .whitespaces).isEmpty {
            eligible.append(index)
        }
        guard !eligible.isEmpty else { return text }

        let parsed = eligible.map { parseLine(lines[$0].text) }
        let allWrapped = parsed.allSatisfy { isWrapped($0.content, prefix: prefix, suffix: suffix) }
        let allMarked = parsed.allSatisfy {
            isWrapped($0.content, prefix: prefix, suffix: suffix)
                || containsInlineMarker($0.content, prefix: prefix)
        }
        var newTexts = lines.map(\.text)

        for (slot, index) in eligible.enumerated() {
            let line = parsed[slot]
            let content: String
            if allWrapped {
                content = unwrap(line.content, prefix: prefix, suffix: suffix)
            } else if allMarked {
                content = isWrapped(line.content, prefix: prefix, suffix: suffix)
                    ? unwrap(line.content, prefix: prefix, suffix: suffix)
                    : stripInlineMarker(line.content, prefix: prefix)
            } else if isWrapped(line.content, prefix: prefix, suffix: suffix)
                        || containsInlineMarker(line.content, prefix: prefix) {
                content = line.content
            } else {
                content = prefix + line.content + suffix
            }
            newTexts[index] = line.indent + line.marker + content
        }
        return newTexts.joined(separator: "\n")
    }

    private static func containsInlineMarker(_ content: String, prefix: String) -> Bool {
        content.contains(prefix)
    }

    private static func stripInlineMarker(_ content: String, prefix: String) -> String {
        switch prefix {
        case "**":
            return content.replacingOccurrences(of: "**", with: "")
        case "*":
            return content.replacingOccurrences(
                of: "(?<!\\*)\\*(?!\\*)",
                with: "",
                options: .regularExpression
            )
        case "~~":
            return content.replacingOccurrences(of: "~~", with: "")
        case "`":
            return content.replacingOccurrences(of: "`", with: "")
        default:
            return content.replacingOccurrences(of: prefix, with: "")
        }
    }

    private static func stripHighlightMarkers(_ content: String) -> String {
        var result = content.replacingOccurrences(
            of: "==\\{[^}]*\\}",
            with: "",
            options: .regularExpression
        )
        result = result.replacingOccurrences(of: "==", with: "")
        return result
    }

    private static func applyWholeHighlight(_ text: String, color: NoteMarkdown.HighlightColor) -> String {
        let lines = splitLines(text)
        let fences = fenceFlags(lines)
        var eligible: [Int] = []
        for index in lines.indices where !fences[index] && !lines[index].text.trimmingCharacters(in: .whitespaces).isEmpty {
            eligible.append(index)
        }
        guard !eligible.isEmpty else { return text }

        let parsed = eligible.map { parseLine(lines[$0].text) }
        let wrappers = parsed.map { highlightWrapper($0.content) }
        let allSameColor = wrappers.allSatisfy { $0?.color == color }
        let prefix = highlightPrefix(color)
        var newTexts = lines.map(\.text)

        for (slot, index) in eligible.enumerated() {
            let line = parsed[slot]
            let content: String
            if allSameColor {
                content = wrappers[slot]?.inner ?? line.content
            } else {
                content = prefix + stripHighlightMarkers(line.content) + "=="
            }
            newTexts[index] = line.indent + line.marker + content
        }
        return newTexts.joined(separator: "\n")
    }

    private static func highlightWrapper(_ content: String) -> (color: NoteMarkdown.HighlightColor, inner: String)? {
        let ns = content as NSString
        guard ns.length >= 4, ns.hasPrefix("=="), ns.hasSuffix("==") else { return nil }
        guard let open = openMarker(ns, at: 0) else { return nil }
        let length = ns.length - open.length - 2
        guard length > 0 else { return nil }
        return (open.color, ns.substring(with: NSRange(location: open.length, length: length)))
    }

    // MARK: - 行与重建

    private struct LineInfo {
        var text: String
        var contentRange: NSRange
        var fullRange: NSRange
    }

    private static func splitLines(_ text: String) -> [LineInfo] {
        let parts = text.components(separatedBy: "\n")
        var lines: [LineInfo] = []
        lines.reserveCapacity(parts.count)
        var offset = 0
        for (index, part) in parts.enumerated() {
            let length = (part as NSString).length
            let contentRange = NSRange(location: offset, length: length)
            let fullLength = length + (index < parts.count - 1 ? 1 : 0)
            lines.append(LineInfo(
                text: part,
                contentRange: contentRange,
                fullRange: NSRange(location: offset, length: fullLength)
            ))
            offset += fullLength
        }
        return lines
    }

    private static func selectedLineIndices(_ lines: [LineInfo], range: NSRange, textLength: Int) -> [Int] {
        guard !lines.isEmpty else { return [] }
        let start = min(max(range.location, 0), textLength)
        let end = range.length > 0
            ? min(max(NSMaxRange(range) - 1, start), max(textLength - 1, 0))
            : start
        return lines.indices.filter { index in
            let line = lines[index]
            if line.fullRange.length == 0 {
                return index == lines.count - 1 && start >= line.contentRange.location
            }
            return line.fullRange.location <= end && NSMaxRange(line.fullRange) > start
        }
    }

    private static func replace(
        lines: [LineInfo],
        indices: [Int],
        with newLines: [String],
        in text: String
    ) -> MarkdownEdit {
        guard let first = indices.first, let last = indices.last else {
            return MarkdownEdit(text: text, selection: NSRange(location: 0, length: 0))
        }
        let blockStart = lines[first].fullRange.location
        let blockEnd = NSMaxRange(lines[last].fullRange)
        let trailingNewline = lines[last].fullRange.length > lines[last].contentRange.length
        var replacement = newLines.joined(separator: "\n")
        if trailingNewline { replacement += "\n" }
        let range = NSRange(location: blockStart, length: max(blockEnd - blockStart, 0))
        let newText = (text as NSString).replacingCharacters(in: range, with: replacement)
        let selectionLength = max((replacement as NSString).length - (trailingNewline ? 1 : 0), 0)
        return MarkdownEdit(
            text: newText,
            selection: NSRange(location: blockStart, length: selectionLength)
        )
    }

    // MARK: - 围栏

    private static func fenceFlags(_ lines: [LineInfo]) -> [Bool] {
        var flags = [Bool](repeating: false, count: lines.count)
        var fence: Character?
        for (index, line) in lines.enumerated() {
            let trimmed = line.text.trimmingCharacters(in: .whitespaces)
            if let current = fence {
                flags[index] = true
                if trimmed.count >= 3, trimmed.allSatisfy({ $0 == current }) {
                    fence = nil
                }
            } else if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                flags[index] = true
                fence = trimmed.first
            }
        }
        return flags
    }

    private static func clamped(_ range: NSRange, _ length: Int) -> NSRange {
        let location = min(max(range.location, 0), length)
        let maxLength = max(length - location, 0)
        return NSRange(location: location, length: min(max(range.length, 0), maxLength))
    }
}
