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
            // 收尾标记可能带后缀色（==文字=={red}）：先统一回 ==，再换开头，
            // 否则新色的前缀会被旧色的后缀盖掉，看起来像没生效。
            mutable.replaceCharacters(in: existing.closeRange, with: "==")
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

    private struct HighlightSpan {
        var range: NSRange
        var openRange: NSRange
        var closeRange: NSRange
        var contentRange: NSRange
        var content: String
        var color: NoteMarkdown.HighlightColor
    }

    /// 扫出一行里的高亮片段。语法和 `NoteMarkdown.matchHighlight` 保持一致：
    /// - `==内容==`、`=={色}内容==`、`==内容=={色}`
    /// - 内容里允许单个 `=` 和转义 `\=`，只有未转义的 `==` 才是收尾
    /// - 不认识的色名整段按普通文字处理
    /// 后置色名和前置色名同时存在时后置优先，和卡片渲染一致。
    private static func highlightSpans(in ns: NSString, lineRange: NSRange) -> [HighlightSpan] {
        guard lineRange.length > 0 else { return [] }
        var end = NSMaxRange(lineRange)
        while end > lineRange.location,
              ns.character(at: end - 1) == 10 || ns.character(at: end - 1) == 13 {
            end -= 1
        }

        var spans: [HighlightSpan] = []
        var index = lineRange.location
        while index + 1 < end {
            guard ns.character(at: index) == 61,
                  ns.character(at: index + 1) == 61,
                  !isEscaped(ns, at: index) else {
                index += 1
                continue
            }

            var cursor = index + 2
            var color = NoteMarkdown.HighlightColor.yellow
            if cursor < end, ns.character(at: cursor) == 123 {
                guard let brace = closingBrace(ns, from: cursor + 1, end: end),
                      let named = NoteMarkdown.HighlightColor.named(
                          ns.substring(with: NSRange(location: cursor + 1, length: brace - cursor - 1))
                      ) else {
                    index += 1
                    continue
                }
                color = named
                cursor = brace + 1
            }

            guard let close = closingDoubleEquals(ns, from: cursor, end: end), close > cursor else {
                index += 1
                continue
            }

            var spanEnd = close + 2
            if spanEnd < end, ns.character(at: spanEnd) == 123,
               let brace = closingBrace(ns, from: spanEnd + 1, end: end),
               let named = NoteMarkdown.HighlightColor.named(
                   ns.substring(with: NSRange(location: spanEnd + 1, length: brace - spanEnd - 1))
               ) {
                color = named
                spanEnd = brace + 1
            }

            let contentRange = NSRange(location: cursor, length: close - cursor)
            spans.append(HighlightSpan(
                range: NSRange(location: index, length: spanEnd - index),
                openRange: NSRange(location: index, length: cursor - index),
                closeRange: NSRange(location: close, length: spanEnd - close),
                contentRange: contentRange,
                content: ns.substring(with: contentRange),
                color: color
            ))
            index = spanEnd
        }
        return spans
    }

    private static func closingBrace(_ ns: NSString, from start: Int, end: Int) -> Int? {
        var index = start
        while index < end, index - start < 24 {
            if ns.character(at: index) == 125 { return index }
            index += 1
        }
        return nil
    }

    private static func closingDoubleEquals(_ ns: NSString, from start: Int, end: Int) -> Int? {
        var index = start
        while index + 1 < end {
            if ns.character(at: index) == 92 {
                index += 2
                continue
            }
            if ns.character(at: index) == 61, ns.character(at: index + 1) == 61 {
                return index
            }
            index += 1
        }
        return nil
    }

    /// 反斜杠按奇偶判断：`\==` 是两个反斜杠加高亮开头，不算转义。
    private static func isEscaped(_ ns: NSString, at index: Int) -> Bool {
        var backslashes = 0
        var cursor = index - 1
        while cursor >= 0, ns.character(at: cursor) == 92 {
            backslashes += 1
            cursor -= 1
        }
        return backslashes % 2 == 1
    }

    private static func highlightBounds(in ns: NSString, range: NSRange) -> HighlightBounds? {
        // 用和高亮语法同一套扫描找包住选区的那一段高亮：选区只覆盖了
        // `==文字` 或 `文字==` 的一部分时也能认出整段，不会把选区再包一层
        // 标记变成 `=={色}==文字====`；选区在两段高亮之间时也不会误判。
        let lineRange = ns.lineRange(for: NSRange(location: min(range.location, ns.length), length: 0))
        guard let span = highlightSpans(in: ns, lineRange: lineRange).first(where: {
            NSIntersectionRange($0.range, range).length > 0
        }) else {
            return nil
        }
        let includesMarkers = range.location == span.range.location
            && NSMaxRange(range) == NSMaxRange(span.range)
        return HighlightBounds(
            openRange: span.openRange,
            closeRange: span.closeRange,
            contentRange: span.contentRange,
            color: span.color,
            includesMarkers: includesMarkers,
            content: span.content
        )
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
        let range = NSRange(location: 0, length: ns.length)
        guard let span = highlightSpans(in: ns, lineRange: range).first,
              span.range == range else { return nil }
        return (span.color, span.content)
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
