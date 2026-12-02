import AppKit
import Foundation

/// 备注里的「简单 Markdown」。
///
/// 只覆盖内容卡片上真正画得出来的几种语法：
/// - 标题 `#` ~ `######`
/// - 粗体 `**` / `__`、斜体 `*` / `_`、删除线 `~~`
/// - 行内代码、围栏代码块
/// - 无序 / 有序 / 任务列表、引用 `>`、分隔线 `---`
/// - 链接 `[文字](url)`、反斜杠转义
///
/// 解析结果只描述「这一行是什么 + 每段文字什么样式」。颜色不写进属性串，
/// 由 `colorized(_:palette:)` 在绘制时按主题补上——测量只关心字体和段落，
/// 不需要主题，也就不会因为换主题把排布缓存全部作废。
enum NoteMarkdown {
    // MARK: - 样式角色

    /// 一段文字在卡片里的语义，绘制时按当前主题翻译成颜色。
    enum Role: Int {
        case body
        case secondary
        case code
        case link
        case marker
        case rule
    }

    /// 高亮颜色。`==文字==` 默认黄色，`=={red}文字==` / `==文字=={red}` 换色。
    enum HighlightColor: Int, CaseIterable {
        case yellow
        case orange
        case red
        case green
        case blue
        case purple
        case pink
        case gray

        static let defaultColor: HighlightColor = .yellow

        /// 写回 Markdown 时用的规范色名
        var token: String {
            switch self {
            case .yellow: return "yellow"
            case .orange: return "orange"
            case .red: return "red"
            case .green: return "green"
            case .blue: return "blue"
            case .purple: return "purple"
            case .pink: return "pink"
            case .gray: return "gray"
            }
        }

        /// 菜单 / 提示里显示的名字
        var title: String {
            switch self {
            case .yellow: return String(localized: "黄色")
            case .orange: return String(localized: "橙色")
            case .red: return String(localized: "红色")
            case .green: return String(localized: "绿色")
            case .blue: return String(localized: "蓝色")
            case .purple: return String(localized: "紫色")
            case .pink: return String(localized: "粉色")
            case .gray: return String(localized: "灰色")
            }
        }

        /// 语法里认的色名：中英文都行，大小写不敏感。
        static func named(_ raw: String) -> HighlightColor? {
            switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "yellow", "amber", "黄", "黄色", "金黄": return .yellow
            case "orange", "橙", "橙色": return .orange
            case "red", "红", "红色": return .red
            case "green", "绿", "绿色": return .green
            case "blue", "蓝", "蓝色": return .blue
            case "purple", "violet", "紫", "紫色": return .purple
            case "pink", "粉", "粉色": return .pink
            case "gray", "grey", "灰", "灰色": return .gray
            default: return nil
            }
        }

        /// 高亮底色。浅色主题用粉彩、深色主题用低明度深色，
        /// 高亮里的文字始终用主题的 `nodeText`，深浅两套都能保证对比度。
        func fill(isDark: Bool) -> NSColor {
            switch self {
            case .yellow: return NSColor(hex: isDark ? "#5A480E" : "#F6E08B")
            case .orange: return NSColor(hex: isDark ? "#5F3F16" : "#F6D3A8")
            case .red: return NSColor(hex: isDark ? "#642C25" : "#F4BDB3")
            case .green: return NSColor(hex: isDark ? "#214A33" : "#C3E0CB")
            case .blue: return NSColor(hex: isDark ? "#1E4560" : "#C2D9F1")
            case .purple: return NSColor(hex: isDark ? "#3A2E5C" : "#D8CBEF")
            case .pink: return NSColor(hex: isDark ? "#5D2B40" : "#F3C8D8")
            case .gray: return NSColor(hex: isDark ? "#363A42" : "#DDDDE1")
            }
        }
    }

    struct Palette {
        let isDark: Bool
        let body: NSColor
        let secondary: NSColor
        let code: NSColor
        let codeBackground: NSColor
        let link: NSColor
        let marker: NSColor
        let rule: NSColor
        /// 高亮里的文字颜色：用主题的节点文字色，盖在粉彩 / 深色底上都清楚。
        let highlightText: NSColor
    }

    /// 属性串里记录语义角色，绘制时再上色。
    static let roleAttribute = NSAttributedString.Key("com.youyanping.mindscape.note-role")
    /// 链接目标单独存一个自定义属性。不用系统的 `.link`：AppKit 画它的时候
    /// 会强制用系统链接蓝，盖掉主题色。
    static let linkAttribute = NSAttributedString.Key("com.youyanping.mindscape.note-link")
    /// 高亮颜色（`HighlightColor.rawValue`）。同样存语义，绘制时才按明暗主题取色。
    static let highlightAttribute = NSAttributedString.Key("com.youyanping.mindscape.note-highlight")
    /// 引用段落标记：卡片绘制左侧灰边框时用它定位，避免靠缩进误判有序列表。
    static let quoteAttribute = NSAttributedString.Key("com.youyanping.mindscape.note-quote")

    // MARK: - 文档模型

    struct Run: Equatable {
        var text: String
        var bold = false
        var italic = false
        var strike = false
        var code = false
        var link: URL?
        var highlight: HighlightColor?
        var role: Role = .body
    }

    struct Line: Equatable {
        enum Kind: Equatable {
            case text
            case heading(Int)
            case bullet(Int)
            /// 编号、缩进层级
            case ordered(Int, Int)
            /// 是否勾选、缩进层级
            case task(Bool, Int)
            case quote
            case code
            case rule
            case blank
        }

        var kind: Kind = .text
        var runs: [Run] = []
    }

    struct Document: Equatable {
        var lines: [Line] = []

        var isEmpty: Bool {
            lines.allSatisfy { $0.kind == .blank }
        }
    }

    // MARK: - 解析

    private static var parseCache: [String: Document] = [:]

    static func parse(_ source: String) -> Document {
        if let cached = parseCache[source] { return cached }
        let document = build(source)
        if parseCache.count > 400 {
            parseCache.removeAll(keepingCapacity: true)
        }
        parseCache[source] = document
        return document
    }

    private static func build(_ source: String) -> Document {
        let normalized = source
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let rawLines = normalized.components(separatedBy: "\n")

        var lines: [Line] = []
        lines.reserveCapacity(rawLines.count)
        var fence: Character?

        for raw in rawLines {
            // 制表符按四个空格算缩进，卡片里不会因为 tab 宽度跳来跳去
            let line = raw.replacingOccurrences(of: "\t", with: "    ")
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if let marker = fence {
                if trimmed.count >= 3, trimmed.allSatisfy({ $0 == marker }) {
                    fence = nil
                } else {
                    lines.append(Line(kind: .code, runs: [Run(text: line, code: true, role: .code)]))
                }
                continue
            }

            if (trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~")), let marker = trimmed.first {
                fence = marker
                continue
            }

            if trimmed.isEmpty {
                lines.append(Line(kind: .blank))
                continue
            }
            if isRule(trimmed) {
                lines.append(Line(kind: .rule))
                continue
            }
            if let heading = headingContent(line) {
                lines.append(Line(kind: .heading(heading.level), runs: inlineRuns(heading.content)))
                continue
            }
            if let quote = quoteContent(line) {
                var runs = inlineRuns(quote)
                // 引用整体压暗；引用里的链接、代码保留自己的角色
                for index in runs.indices where runs[index].role == .body {
                    runs[index].role = .secondary
                }
                lines.append(Line(kind: .quote, runs: runs))
                continue
            }
            if let item = bulletContent(line) {
                if let task = taskState(item.content) {
                    lines.append(Line(kind: .task(task.done, item.depth), runs: inlineRuns(task.content)))
                } else {
                    lines.append(Line(kind: .bullet(item.depth), runs: inlineRuns(item.content)))
                }
                continue
            }
            if let item = orderedContent(line) {
                lines.append(Line(kind: .ordered(item.number, item.depth), runs: inlineRuns(item.content)))
                continue
            }
            lines.append(Line(kind: .text, runs: inlineRuns(line)))
        }

        return Document(lines: lines)
    }

    private static func isRule(_ trimmed: String) -> Bool {
        guard trimmed.count >= 3, let first = trimmed.first, "-*_".contains(first) else { return false }
        return trimmed.allSatisfy { $0 == first }
    }

    private static func headingContent(_ line: String) -> (level: Int, content: String)? {
        var index = line.startIndex
        var spaces = 0
        while index < line.endIndex, line[index] == " ", spaces < 3 {
            spaces += 1
            index = line.index(after: index)
        }

        var level = 0
        while index < line.endIndex, line[index] == "#", level < 7 {
            level += 1
            index = line.index(after: index)
        }
        guard (1...6).contains(level) else { return nil }
        guard index == line.endIndex || line[index] == " " || line[index] == "\t" else { return nil }

        var content = index < line.endIndex ? String(line[index...]) : ""
        content = content.trimmingCharacters(in: .whitespaces)
        // 兼容 `## 标题 ##` 这种收尾井号
        while content.hasSuffix("#") {
            content.removeLast()
        }
        content = content.trimmingCharacters(in: .whitespaces)
        return (level, content)
    }

    private static func quoteContent(_ line: String) -> String? {
        var index = line.startIndex
        var spaces = 0
        while index < line.endIndex, line[index] == " ", spaces < 3 {
            spaces += 1
            index = line.index(after: index)
        }
        guard index < line.endIndex, line[index] == ">" else { return nil }
        index = line.index(after: index)
        if index < line.endIndex, line[index] == " " {
            index = line.index(after: index)
        }
        return String(line[index...])
    }

    private static func bulletContent(_ line: String) -> (depth: Int, content: String)? {
        var index = line.startIndex
        var indent = 0
        while index < line.endIndex, line[index] == " " {
            indent += 1
            index = line.index(after: index)
        }
        guard index < line.endIndex, "-*+".contains(line[index]) else { return nil }
        index = line.index(after: index)
        guard index < line.endIndex, line[index] == " " || line[index] == "\t" else { return nil }
        while index < line.endIndex, line[index] == " " {
            index = line.index(after: index)
        }
        return (min(indent / 2, 3), String(line[index...]))
    }

    private static func orderedContent(_ line: String) -> (depth: Int, number: Int, content: String)? {
        var index = line.startIndex
        var indent = 0
        while index < line.endIndex, line[index] == " " {
            indent += 1
            index = line.index(after: index)
        }

        var digits = ""
        while index < line.endIndex, line[index].isNumber, digits.count < 4 {
            digits.append(line[index])
            index = line.index(after: index)
        }
        guard !digits.isEmpty, let number = Int(digits), index < line.endIndex else { return nil }
        guard line[index] == "." || line[index] == ")" else { return nil }
        index = line.index(after: index)
        guard index < line.endIndex, line[index] == " " || line[index] == "\t" else { return nil }
        while index < line.endIndex, line[index] == " " {
            index = line.index(after: index)
        }
        return (min(indent / 2, 3), number, String(line[index...]))
    }

    private static func taskState(_ content: String) -> (done: Bool, content: String)? {
        guard content.count >= 3 else { return nil }
        let lower = content.lowercased()
        guard lower.hasPrefix("[ ]") || lower.hasPrefix("[x]") else { return nil }
        let rest = content.dropFirst(3)
        guard rest.isEmpty || rest.first == " " else { return nil }
        return (lower.hasPrefix("[x]"), String(rest.drop(while: { $0 == " " })))
    }

    // MARK: - 行内语法

    private struct InlineStyle {
        var bold = false
        var italic = false
        var strike = false
        var code = false
        var link: URL?
        var highlight: HighlightColor?
        var role: Role = .body
    }

    private static func inlineRuns(_ text: String) -> [Run] {
        var runs: [Run] = []
        parseInline(text, style: InlineStyle(), depth: 0, into: &runs)
        return runs
    }

    private static func parseInline(_ text: String, style: InlineStyle, depth: Int, into runs: inout [Run]) {
        guard !text.isEmpty, depth <= 4 else {
            append(Run(text: text, bold: style.bold, italic: style.italic, strike: style.strike,
                       code: style.code, link: style.link, highlight: style.highlight, role: style.role), to: &runs)
            return
        }

        let chars = Array(text)
        var buffer = ""
        var index = 0

        func flush() {
            guard !buffer.isEmpty else { return }
            append(Run(text: buffer, bold: style.bold, italic: style.italic, strike: style.strike,
                       code: style.code, link: style.link, highlight: style.highlight, role: style.role), to: &runs)
            buffer.removeAll(keepingCapacity: true)
        }

        while index < chars.count {
            let character = chars[index]

            if character == "\\", index + 1 < chars.count, escapable.contains(chars[index + 1]) {
                buffer.append(chars[index + 1])
                index += 2
                continue
            }

            if character == "`", let close = closingBackticks(chars, from: index + 1) {
                flush()
                let code = String(chars[(index + 1)..<close])
                append(Run(text: code.isEmpty ? " " : code, code: true, highlight: style.highlight, role: .code), to: &runs)
                index = close + 1
                continue
            }

            if character == "[", let link = parseLink(chars, at: index) {
                flush()
                var inner = style
                inner.link = link.url
                inner.role = .link
                parseInline(link.label, style: inner, depth: depth + 1, into: &runs)
                index = link.end
                continue
            }

            if character == "!", index + 1 < chars.count, chars[index + 1] == "[",
               let link = parseLink(chars, at: index + 1) {
                flush()
                var inner = style
                inner.link = link.url
                inner.role = .link
                parseInline(link.label, style: inner, depth: depth + 1, into: &runs)
                index = link.end
                continue
            }

            if character == "=", let highlight = matchHighlight(chars, at: index, style: style) {
                flush()
                parseInline(highlight.inner, style: highlight.style, depth: depth + 1, into: &runs)
                index = highlight.end
                continue
            }

            if character == "*" || character == "_" || character == "~",
               let emphasis = matchEmphasis(chars, at: index, style: style) {
                flush()
                parseInline(emphasis.inner, style: emphasis.style, depth: depth + 1, into: &runs)
                index = emphasis.end
                continue
            }

            buffer.append(character)
            index += 1
        }
        flush()
    }

    private static func append(_ run: Run, to runs: inout [Run]) {
        guard !run.text.isEmpty else { return }
        if var last = runs.last,
           last.bold == run.bold,
           last.italic == run.italic,
           last.strike == run.strike,
           last.code == run.code,
           last.link == run.link,
           last.highlight == run.highlight,
           last.role == run.role {
            last.text += run.text
            runs[runs.count - 1] = last
        } else {
            runs.append(run)
        }
    }

    private static let escapable: Set<Character> = [
        "\\", "`", "*", "_", "~", "=", "[", "]", "(", ")", "#", ">", "-", "+", ".", "!", "|"
    ]

    private static func closingBackticks(_ chars: [Character], from start: Int) -> Int? {
        var index = start
        while index < chars.count {
            if chars[index] == "`" { return index }
            index += 1
        }
        return nil
    }

    private struct LinkMatch {
        let label: String
        let url: URL
        let end: Int
    }

    private static func parseLink(_ chars: [Character], at start: Int) -> LinkMatch? {
        guard start < chars.count, chars[start] == "[" else { return nil }

        var index = start + 1
        var depth = 1
        while index < chars.count {
            if chars[index] == "\\" {
                index += 2
                continue
            }
            if chars[index] == "[" { depth += 1 }
            if chars[index] == "]" {
                depth -= 1
                if depth == 0 { break }
            }
            index += 1
        }
        guard index < chars.count, index + 1 < chars.count, chars[index + 1] == "(" else { return nil }

        let label = String(chars[(start + 1)..<index])
        var cursor = index + 2
        var destination = ""
        var parentheses = 1
        while cursor < chars.count {
            let character = chars[cursor]
            if character == "\\", cursor + 1 < chars.count {
                destination.append(chars[cursor + 1])
                cursor += 2
                continue
            }
            if character == "(" { parentheses += 1 }
            if character == ")" {
                parentheses -= 1
                if parentheses == 0 { break }
            }
            destination.append(character)
            cursor += 1
        }
        guard cursor < chars.count else { return nil }

        let trimmed = destination.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        let urlText = trimmed.split(separator: " ", maxSplits: 1).first.map(String.init) ?? trimmed
        guard let url = URL(string: urlText) else { return nil }
        return LinkMatch(label: label, url: url, end: cursor + 1)
    }

    private struct EmphasisMatch {
        let inner: String
        let style: InlineStyle
        let end: Int
    }

    /// `==文字==`、`=={red}文字==`、`==文字=={red}`。
    /// 颜色名不认识时整段按普通文字处理，避免把用户随手写的花括号吞掉。
    private static func matchHighlight(_ chars: [Character], at start: Int, style: InlineStyle) -> EmphasisMatch? {
        guard start + 1 < chars.count, chars[start] == "=", chars[start + 1] == "=" else { return nil }

        var contentStart = start + 2
        var color = HighlightColor.defaultColor

        if contentStart < chars.count, chars[contentStart] == "{" {
            guard let close = closingBrace(chars, from: contentStart + 1) else { return nil }
            guard let named = HighlightColor.named(String(chars[(contentStart + 1)..<close])) else { return nil }
            color = named
            contentStart = close + 1
        }

        guard contentStart < chars.count, let close = closingDoubleEquals(chars, from: contentStart) else { return nil }
        guard close > contentStart else { return nil }

        var end = close + 2
        // 收尾颜色只在能认出来的时候才吃掉；写错了就把 {…} 留给后面的普通文字，
        // 免得因为一个色名把整段高亮都变成原文。
        if end < chars.count, chars[end] == "{" {
            if let brace = closingBrace(chars, from: end + 1),
               let named = HighlightColor.named(String(chars[(end + 1)..<brace])) {
                color = named
                end = brace + 1
            }
        }

        var next = style
        next.highlight = color
        return EmphasisMatch(inner: String(chars[contentStart..<close]), style: next, end: end)
    }

    private static func closingDoubleEquals(_ chars: [Character], from start: Int) -> Int? {
        var index = start
        while index + 1 < chars.count {
            if chars[index] == "\\" {
                index += 2
                continue
            }
            if chars[index] == "=", chars[index + 1] == "=" { return index }
            index += 1
        }
        return nil
    }

    private static func closingBrace(_ chars: [Character], from start: Int) -> Int? {
        var index = start
        // 色名很短，扫 24 个字符还没碰到 } 就不是颜色标记
        while index < chars.count, index - start < 24 {
            if chars[index] == "}" { return index }
            index += 1
        }
        return nil
    }

    private static func matchEmphasis(_ chars: [Character], at start: Int, style: InlineStyle) -> EmphasisMatch? {
        let character = chars[start]

        if character == "~" {
            guard start + 1 < chars.count, chars[start + 1] == "~" else { return nil }
            guard let close = findMarker(chars, marker: [character, character], from: start + 2, underscore: false) else {
                return nil
            }
            var next = style
            next.strike = true
            return EmphasisMatch(inner: String(chars[(start + 2)..<close]), style: next, end: close + 2)
        }

        if character == "_" {
            guard start + 1 < chars.count, !chars[start + 1].isWhitespace else { return nil }
            if start > 0, isWordCharacter(chars[start - 1]) { return nil }
        }

        var runLength = 0
        while start + runLength < chars.count, chars[start + runLength] == character, runLength < 3 {
            runLength += 1
        }

        for length in stride(from: min(runLength, 3), through: 1, by: -1) {
            let marker = Array(repeating: character, count: length)
            guard let close = findMarker(chars, marker: marker, from: start + length, underscore: character == "_") else {
                continue
            }
            var next = style
            if length >= 2 { next.bold = true }
            if length == 1 || length == 3 { next.italic = true }
            return EmphasisMatch(inner: String(chars[(start + length)..<close]), style: next, end: close + length)
        }
        return nil
    }

    /// 找收尾的标记。下划线额外要求词边界，`foo_bar_baz` 里的下划线不当作斜体。
    private static func findMarker(
        _ chars: [Character],
        marker: [Character],
        from start: Int,
        underscore: Bool
    ) -> Int? {
        guard let first = marker.first, !marker.isEmpty else { return nil }
        var index = start
        while index + marker.count <= chars.count {
            if chars[index] == first {
                var matches = true
                for offset in 1..<marker.count where chars[index + offset] != first {
                    matches = false
                    break
                }
                if matches {
                    let before: Character? = index > 0 ? chars[index - 1] : nil
                    let after: Character? = index + marker.count < chars.count ? chars[index + marker.count] : nil
                    // 更长的同字符串是外层标记的一部分，不能在这里收尾
                    let embedded = marker.count < 3 && (before == first || after == first)
                    let underscoreBlocked = underscore
                        && ((after.map(isWordCharacter) ?? false) || (before?.isWhitespace ?? false))
                    if !embedded && !underscoreBlocked {
                        return index
                    }
                }
            }
            index += 1
        }
        return nil
    }

    private static func isWordCharacter(_ character: Character) -> Bool {
        character.isLetter || character.isNumber
    }

    // MARK: - 属性串

    static let bodyFontSize: CGFloat = 12
    static let lineSpacing: CGFloat = 4.5

    static func attributed(_ document: Document) -> NSAttributedString {
        guard !document.lines.isEmpty else { return NSAttributedString(string: "") }

        let result = NSMutableAttributedString()
        for (index, line) in document.lines.enumerated() {
            if index > 0 {
                result.append(NSAttributedString(
                    string: "\n",
                    attributes: baseAttributes(for: document.lines[index - 1], isFirst: false)
                ))
            }
            let content = NSMutableAttributedString(
                attributedString: lineString(line, isFirst: index == 0)
            )
            // 引用块第一个/最后一个段落各留 4pt 外边距，上下对称。
            if case .quote = line.kind {
                let previousIsQuote = index > 0 && isQuoteLine(document.lines[index - 1])
                let nextIsQuote = index + 1 < document.lines.count
                    && isQuoteLine(document.lines[index + 1])
                if !previousIsQuote || !nextIsQuote,
                   let style = content.attribute(
                       .paragraphStyle,
                       at: 0,
                       effectiveRange: nil
                   ) as? NSParagraphStyle,
                   let spaced = style.mutableCopy() as? NSMutableParagraphStyle {
                    if !previousIsQuote {
                        spaced.paragraphSpacingBefore = 4
                    }
                    if !nextIsQuote {
                        spaced.paragraphSpacing = 4
                    }
                    content.addAttribute(
                        .paragraphStyle,
                        value: spaced,
                        range: NSRange(location: 0, length: content.length)
                    )
                }
            }
            result.append(content)
        }
        return result
    }

    private static func isQuoteLine(_ line: Line) -> Bool {
        if case .quote = line.kind { return true }
        return false
    }

    /// 把语义角色翻译成当前主题的颜色。只改颜色，不改字体和段落，
    /// 所以截断和测量用的属性串可以完全复用到绘制上。
    static func colorized(_ attributed: NSAttributedString, palette: Palette) -> NSAttributedString {
        let result = NSMutableAttributedString(attributedString: attributed)
        let full = NSRange(location: 0, length: result.length)
        guard full.length > 0 else { return result }

        result.enumerateAttribute(roleAttribute, in: full, options: []) { value, range, _ in
            let role = Role(rawValue: (value as? Int) ?? 0) ?? .body
            let color: NSColor
            switch role {
            case .body: color = palette.body
            case .secondary: color = palette.secondary
            case .code: color = palette.code
            case .link: color = palette.link
            case .marker: color = palette.marker
            case .rule: color = palette.rule
            }
            result.addAttribute(.foregroundColor, value: color, range: range)
            if role == .code {
                result.addAttribute(.backgroundColor, value: palette.codeBackground, range: range)
            }
        }

        // 引用块整段用正文色；行内高亮会再覆盖，保持高亮可读。
        result.enumerateAttribute(quoteAttribute, in: full, options: []) { value, range, _ in
            guard value as? Bool == true else { return }
            result.addAttribute(.foregroundColor, value: palette.body, range: range)
        }

        result.enumerateAttribute(.strikethroughStyle, in: full, options: []) { value, range, _ in
            guard value != nil else { return }
            result.addAttribute(.strikethroughColor, value: palette.secondary, range: range)
        }

        // 高亮最后上色：盖在行内代码的底色之上，高亮里的文字统一换成主题的节点文字色，
        // 避免链接色 / 引用灰落在粉彩底上对比度不够。
        result.enumerateAttribute(highlightAttribute, in: full, options: []) { value, range, _ in
            guard let raw = value as? Int, let color = HighlightColor(rawValue: raw) else { return }
            result.addAttribute(.backgroundColor, value: color.fill(isDark: palette.isDark), range: range)
            result.addAttribute(.foregroundColor, value: palette.highlightText, range: range)
        }
        return result
    }

    // MARK: - 画成属性串

    private static func baseAttributes(for line: Line, isFirst: Bool) -> [NSAttributedString.Key: Any] {
        [
            .font: font(size: fontSize(for: line), bold: isHeading(line), italic: false, code: false),
            .paragraphStyle: paragraphStyle(for: line, isFirst: isFirst),
            roleAttribute: Role.body.rawValue
        ]
    }

    private static func isHeading(_ line: Line) -> Bool {
        if case .heading = line.kind { return true }
        return false
    }

    private static func fontSize(for line: Line) -> CGFloat {
        if case .heading(let level) = line.kind {
            switch level {
            case 1: return 17
            case 2: return 15
            case 3: return 13.5
            default: return 12.5
            }
        }
        return bodyFontSize
    }

    private static func paragraphStyle(for line: Line, isFirst: Bool) -> NSParagraphStyle {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byWordWrapping
        paragraph.lineSpacing = lineSpacing

        switch line.kind {
        case .heading(let level):
            paragraph.lineSpacing = 3
            paragraph.paragraphSpacingBefore = isFirst ? 0 : (level <= 2 ? 7 : 5)
        case .bullet(let depth):
            paragraph.headIndent = 16 + CGFloat(depth) * 12
            paragraph.firstLineHeadIndent = CGFloat(depth) * 12
        case .task(_, let depth):
            paragraph.headIndent = 18 + CGFloat(depth) * 12
            paragraph.firstLineHeadIndent = CGFloat(depth) * 12
        case .ordered(_, let depth):
            paragraph.headIndent = 20 + CGFloat(depth) * 12
            paragraph.firstLineHeadIndent = CGFloat(depth) * 12
        case .quote:
            // 参考图：左侧色条 + 文字留白，首行和换行统一缩进。
            paragraph.headIndent = 20
            paragraph.firstLineHeadIndent = 20
        case .code:
            paragraph.lineSpacing = 2
            paragraph.lineBreakMode = .byCharWrapping
            paragraph.headIndent = 6
            paragraph.firstLineHeadIndent = 6
        case .rule:
            paragraph.paragraphSpacingBefore = isFirst ? 0 : 2
            paragraph.paragraphSpacing = 2
        case .text, .blank:
            break
        }
        return paragraph
    }

    private static func lineString(_ line: Line, isFirst: Bool) -> NSAttributedString {
        let paragraph = paragraphStyle(for: line, isFirst: isFirst)
        let size = fontSize(for: line)

        switch line.kind {
        case .blank:
            return NSAttributedString(
                string: "",
                attributes: baseAttributes(for: line, isFirst: isFirst)
            )

        case .rule:
            var attributes = baseAttributes(for: line, isFirst: isFirst)
            attributes[.font] = NSFont.systemFont(ofSize: 9)
            attributes[roleAttribute] = Role.rule.rawValue
            return NSAttributedString(string: String(repeating: "─", count: 28), attributes: attributes)

        case .bullet:
            return prefixed("•  ", runs: line.runs, size: size, paragraph: paragraph)

        case .task(let done, _):
            return prefixed(done ? "☑  " : "☐  ", runs: line.runs, size: size, paragraph: paragraph)

        case .ordered(let number, _):
            return prefixed("\(number).  ", runs: line.runs, size: size, paragraph: paragraph)

        case .quote:
            let result = NSMutableAttributedString(
                attributedString: runsString(line.runs, size: size, paragraph: paragraph)
            )
            let full = NSRange(location: 0, length: result.length)
            result.addAttribute(quoteAttribute, value: true, range: full)
            // 参考图的引用文字是轻微斜体，整块使用正文色，而不是弱化灰。
            result.addAttribute(.obliqueness, value: 0.12, range: full)
            return result

        case .code:
            let text = line.runs.map(\.text).joined()
            var attributes = baseAttributes(for: line, isFirst: isFirst)
            attributes[.font] = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
            attributes[roleAttribute] = Role.code.rawValue
            return NSAttributedString(string: text, attributes: attributes)

        case .heading:
            return runsString(line.runs, size: size, paragraph: paragraph, bold: true)

        case .text:
            return runsString(line.runs, size: size, paragraph: paragraph)
        }
    }

    private static func prefixed(
        _ marker: String,
        runs: [Run],
        size: CGFloat,
        paragraph: NSParagraphStyle
    ) -> NSAttributedString {
        let markerAttributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: max(size - 1.5, 9), weight: .semibold),
            .paragraphStyle: paragraph,
            roleAttribute: Role.marker.rawValue
        ]
        let result = NSMutableAttributedString(string: marker, attributes: markerAttributes)
        result.append(runsString(runs, size: size, paragraph: paragraph))
        return result
    }

    private static func runsString(
        _ runs: [Run],
        size: CGFloat,
        paragraph: NSParagraphStyle,
        bold: Bool = false
    ) -> NSAttributedString {
        let result = NSMutableAttributedString()
        for run in runs where !run.text.isEmpty {
            var attributes: [NSAttributedString.Key: Any] = [
                .font: font(size: size, bold: bold || run.bold, italic: run.italic, code: run.code),
                .paragraphStyle: paragraph,
                roleAttribute: run.role.rawValue
            ]
            if run.strike {
                attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
            }
            if let url = run.link {
                attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue
                attributes[linkAttribute] = url
            }
            if let highlight = run.highlight {
                attributes[highlightAttribute] = highlight.rawValue
            }
            result.append(NSAttributedString(string: run.text, attributes: attributes))
        }
        return result
    }

    private static func font(size: CGFloat, bold: Bool, italic: Bool, code: Bool) -> NSFont {
        if code {
            return NSFont.monospacedSystemFont(ofSize: max(size - 0.5, 8), weight: bold ? .medium : .regular)
        }
        let base = NSFont.systemFont(ofSize: size, weight: bold ? .semibold : .regular)
        guard italic else { return base }

        let traits = base.fontDescriptor.symbolicTraits.union(.italic)
        let descriptor = base.fontDescriptor.withSymbolicTraits(traits)
        if let italicFont = NSFont(descriptor: descriptor, size: size) {
            return italicFont
        }
        return NSFontManager.shared.convert(base, toHaveTrait: .italicFontMask)
    }
}
