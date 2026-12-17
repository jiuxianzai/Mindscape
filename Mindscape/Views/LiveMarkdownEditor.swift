import AppKit
import SwiftUI

/// 备注的实时 Markdown 编辑器：底层始终保存原始 Markdown，
/// 光标所在的行走「源码模式」，其余行隐藏语法标记并按 Markdown 样式显示。
struct LiveMarkdownEditor: NSViewRepresentable {
    @Binding var text: String
    var focusToken: Int
    /// 撤销 / 重做后模型会跳过输入框直接回退，靠这个令牌把文本同步回编辑器
    var syncToken: Int = 0
    var onFocus: (NSTextView) -> Void
    var onFocusChange: (Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        let textView = QuoteTextView(frame: NSRect(x: 0, y: 0, width: 0, height: 14))

        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.documentView = textView

        // 与 NSTextView.scrollableTextView() 的配置保持一致：宽度跟随滚动视图，
        // 高度随内容增长，长文在侧栏宽度内自动折行并纵向滚动。
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: 0, height: 10_000_000)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width, .height]
        textView.textContainer?.containerSize = NSSize(width: 0, height: 10_000_000)
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.heightTracksTextView = false
        textView.textContainer?.lineFragmentPadding = 0

        textView.delegate = context.coordinator
        textView.isRichText = false
        textView.allowsUndo = true
        // 必须让 NSTextView 走 drawBackground，QuoteTextView 才能画引用块；
        // 背景保持透明，露出的仍是 SwiftUI 的编辑区底色。
        textView.drawsBackground = true
        textView.backgroundColor = .clear
        textView.textContainerInset = NSSize(width: 4, height: 4)
        textView.font = LiveMarkdownStyler.bodyFont
        textView.textColor = .labelColor
        textView.typingAttributes = LiveMarkdownStyler.baseAttributes
        // 选区底色用半透明：刚给选中的文字上高亮时，高亮底色能透过选区显示出来。
        textView.selectedTextAttributes = [
            .backgroundColor: NSColor.selectedTextBackgroundColor.withAlphaComponent(0.35),
            .foregroundColor: NSColor.labelColor
        ]
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.string = text

        context.coordinator.textView = textView
        context.coordinator.lastSyncToken = syncToken
        context.coordinator.installOutsideClickMonitor()
        context.coordinator.applyStyles(force: true)
        return scroll
    }

    static func dismantleNSView(_ scroll: NSScrollView, coordinator: Coordinator) {
        coordinator.removeOutsideClickMonitor()
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let textView = scroll.documentView as? NSTextView else { return }
        context.coordinator.parent = self

        // 编辑中文本视图才是唯一真相：SwiftUI 的 binding 可能还慢一拍，
        // 这时用旧的 text 回写会把刚输入的内容抹掉。只有撤销 / 重做这类
        // 「模型主动回退」才用 syncToken 强制回写；组字期间先跳过，等组字结束。
        let coordinator = context.coordinator
        let editing = textView.window?.firstResponder === textView
        let externalSync = coordinator.lastSyncToken != syncToken
        if externalSync, !textView.hasMarkedText() {
            coordinator.lastSyncToken = syncToken
        }
        if textView.string != text,
           !textView.hasMarkedText(),
           !editing || externalSync {
            let selection = textView.selectedRange()
            textView.string = text
            let length = (text as NSString).length
            let location = min(selection.location, length)
            let maxLength = max(0, length - location)
            textView.setSelectedRange(NSRange(location: location, length: min(selection.length, maxLength)))
            coordinator.forceNextStyle = true
        }

        if focusToken != context.coordinator.lastFocusToken {
            context.coordinator.lastFocusToken = focusToken
            DispatchQueue.main.async {
                textView.window?.makeFirstResponder(textView)
            }
        }

        context.coordinator.applyStyles(force: false)
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: LiveMarkdownEditor
        weak var textView: NSTextView?
        var lastFocusToken = 0
        var lastSyncToken = 0
        var forceNextStyle = false

        private var isEditing = false
        private var isStyling = false
        private var lastStyleKey = ""
        private var outsideClickMonitor: Any?
        private var reportedFocus = false

        init(_ parent: LiveMarkdownEditor) {
            self.parent = parent
        }

        func textDidBeginEditing(_ notification: Notification) {
            guard !isStyling else { return }
            isEditing = true
            reportedFocus = true
            if let textView {
                parent.onFocus(textView)
            }
            parent.onFocusChange(true)
            applyStyles(force: true)
        }

        func textDidEndEditing(_ notification: Notification) {
            guard !isStyling else { return }
            if let textView {
                parent.text = textView.string
            }
            isEditing = false
            reportedFocus = false
            parent.onFocusChange(false)
            applyStyles(force: true)
        }

        func textDidChange(_ notification: Notification) {
            guard !isStyling, let textView else { return }
            parent.text = textView.string
            applyStyles(force: true)
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            // setAttributedString / setSelectedRange 会再次触发 selection 回调，
            // 不挡住会递归到栈溢出。
            guard !isStyling else { return }
            applyStyles(force: false)
        }

        func installOutsideClickMonitor() {
            guard outsideClickMonitor == nil else { return }
            outsideClickMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
                guard let self, let textView = self.textView,
                      let window = textView.window, event.window === window else { return event }
                let point = textView.convert(event.locationInWindow, from: nil)
                if !textView.bounds.contains(point) {
                    self.isEditing = false
                    self.applyStyles(force: true)
                }
                return event
            }
        }

        func removeOutsideClickMonitor() {
            if let outsideClickMonitor {
                NSEvent.removeMonitor(outsideClickMonitor)
                self.outsideClickMonitor = nil
            }
        }

        deinit {
            removeOutsideClickMonitor()
        }

        func applyStyles(force: Bool) {
            guard let textView else { return }
            // 输入法组字期间重排属性串会打断 marked text，等组字结束再排版。
            guard !textView.hasMarkedText() else { return }

            // 只认实际的 first responder：点画布 / 其它输入框后，即使没收到
            // textDidEndEditing，下一次布局也会把所有行恢复成渲染态。
            let editing = textView.window?.firstResponder === textView
            if editing, !reportedFocus {
                reportedFocus = true
                parent.onFocus(textView)
                parent.onFocusChange(true)
            } else if !editing, reportedFocus {
                reportedFocus = false
                parent.onFocusChange(false)
            }

            let active = editing ? activeLineRanges(in: textView) : []
            let selection = textView.selectedRange()
            let key = styleKey(active, editing: editing, selection: selection, textView: textView)
            guard force || forceNextStyle || key != lastStyleKey else { return }
            forceNextStyle = false
            lastStyleKey = key

            isStyling = true
            let styled = LiveMarkdownStyler.attributedString(
                textView.string,
                activeRanges: active,
                selection: editing ? selection : nil,
                isDark: isDarkAppearance(for: textView)
            )
            textView.textStorage?.setAttributedString(styled)
            let length = (textView.string as NSString).length
            let location = min(selection.location, length)
            let maxLength = max(0, length - location)
            textView.setSelectedRange(NSRange(location: location, length: min(selection.length, maxLength)))
            textView.typingAttributes = LiveMarkdownStyler.baseAttributes
            isStyling = false
        }

        private func activeLineRanges(in textView: NSTextView) -> [NSRange] {
            let ns = textView.string as NSString
            let selection = textView.selectedRange()
            let start = min(selection.location, ns.length)

            if selection.length == 0 {
                return [ns.lineRange(for: NSRange(location: start, length: 0))]
            }

            let end = min(NSMaxRange(selection), ns.length)
            var ranges: [NSRange] = []
            var cursor = start
            while cursor <= end {
                let line = ns.lineRange(for: NSRange(location: min(cursor, ns.length), length: 0))
                ranges.append(line)
                let next = NSMaxRange(line)
                if next >= end || next <= cursor { break }
                cursor = next
            }
            return ranges.isEmpty ? [ns.lineRange(for: NSRange(location: start, length: 0))] : ranges
        }

        private func styleKey(
            _ active: [NSRange],
            editing: Bool,
            selection: NSRange,
            textView: NSTextView
        ) -> String {
            let ranges = active.map { "\($0.location)-\($0.length)" }.joined(separator: ",")
            let caret = editing ? "\(selection.location)-\(selection.length)" : "-"
            return "\(editing)-\(ranges)-\(caret)-\(textView.string.hashValue)"
        }

        private func isDarkAppearance(for textView: NSTextView) -> Bool {
            textView.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        }
    }
}

enum LiveMarkdownStyler {
    static let bodySize: CGFloat = 12.5
    static let bodyFont = NSFont.systemFont(ofSize: bodySize)
    static let codeFont = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular)
    static let hiddenFont = NSFont.systemFont(ofSize: 0.1)
    static let accent = NSColor(hex: "#C26A4A")

    static var baseAttributes: [NSAttributedString.Key: Any] {
        [
            .font: bodyFont,
            .foregroundColor: NSColor.labelColor
        ]
    }

    private static let headingRegex = try! NSRegularExpression(pattern: "^(#{1,6})(\\s+)")
    private static let quoteRegex = try! NSRegularExpression(pattern: "^(>\\s?)")
    private static let taskRegex = try! NSRegularExpression(pattern: "^(\\s*[-*+]\\s+\\[[ xX]\\])\\s+")
    private static let bulletRegex = try! NSRegularExpression(pattern: "^(\\s*[-*+])\\s+")
    private static let orderedRegex = try! NSRegularExpression(pattern: "^(\\s*\\d+[.)])\\s+")
    private static let ruleRegex = try! NSRegularExpression(pattern: "^\\s*([-*_])(?:\\s*\\1){2,}\\s*$")

    private static let codeRegex = try! NSRegularExpression(pattern: "(?<!\\\\)(?<!`)" + "`([^`\\n]+)`" + "(?!`)")
    private static let highlightRegex = try! NSRegularExpression(pattern: "(?<!\\\\)==(?:\\{([^}\\n]+)\\})?([^=\\n]+)==(?:\\{([^}\\n]+)\\})?")
    private static let linkRegex = try! NSRegularExpression(pattern: "(?<!\\\\)\\[([^\\]\\n]+)\\]\\(([^)\\n]+)\\)")
    private static let boldRegex = try! NSRegularExpression(pattern: "(?<!\\\\)(?<!\\*)\\*\\*(.+?)\\*\\*(?!\\*)")
    private static let strikeRegex = try! NSRegularExpression(pattern: "(?<!\\\\)~~([^~\\n]+)~~")
    private static let italicRegex = try! NSRegularExpression(pattern: "(?<!\\\\)(?<!\\*)\\*([^*\\n]+)\\*(?!\\*)")
    private static let underscoreBoldRegex = try! NSRegularExpression(pattern: "(?<!\\\\)(?<![\\w_])__([^_\\n]+)__(?![\\w_])")
    private static let underscoreItalicRegex = try! NSRegularExpression(pattern: "(?<!\\\\)(?<![\\w_])_([^_\\n]+)_(?![\\w_])")

    static func attributedString(
        _ text: String,
        activeRanges: [NSRange],
        selection: NSRange? = nil,
        isDark: Bool
    ) -> NSAttributedString {
        let ns = text as NSString
        let result = NSMutableAttributedString(string: text, attributes: baseAttributes)
        guard ns.length > 0 else { return result }

        let full = NSRange(location: 0, length: ns.length)
        result.addAttribute(.paragraphStyle, value: baseParagraph(), range: full)

        var inFence = false
        var cursor = 0
        while cursor < ns.length {
            let lineRange = ns.lineRange(for: NSRange(location: cursor, length: 0))
            let rawLine = ns.substring(with: lineRange)
            let lineText = rawLine.trimmingCharacters(in: .newlines)
            let active = activeRanges.contains { NSIntersectionRange($0, lineRange).length > 0 }
            let trimmed = lineText.trimmingCharacters(in: .whitespaces)
            let fence = trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~")

            if active {
                if fence {
                    styleSourceLine(lineRange, in: result)
                    inFence.toggle()
                } else if inFence {
                    // 代码块里不套行内格式，保持源码。
                    styleSourceLine(lineRange, in: result)
                } else if let selection, lineContains(selection, lineRange) {
                    styleRenderedLine(
                        lineRange,
                        lineText: lineText,
                        in: result,
                        isDark: isDark,
                        activeSelection: selection
                    )
                } else {
                    styleSourceLine(lineRange, in: result)
                }
            } else if inFence {
                if fence {
                    hide(lineRange, in: result)
                    inFence.toggle()
                } else {
                    styleCodeLine(lineRange, in: result)
                }
            } else if fence {
                hide(lineRange, in: result)
                inFence.toggle()
            } else {
                styleRenderedLine(lineRange, lineText: lineText, in: result, isDark: isDark)
            }

            let next = NSMaxRange(lineRange)
            if next <= cursor { break }
            cursor = next
        }
        return result
    }

    private static func styleRenderedLine(
        _ lineRange: NSRange,
        lineText: String,
        in result: NSMutableAttributedString,
        isDark: Bool,
        activeSelection: NSRange? = nil
    ) {
        let nsLine = lineText as NSString
        let length = nsLine.length
        guard length > 0 else { return }

        let fullLine = NSRange(location: lineRange.location, length: length)
        let showBlockPrefix = activeSelection != nil
        var contentStart = 0
        let paragraph = baseParagraph()

        if let match = headingRegex.firstMatch(in: lineText, range: NSRange(location: 0, length: length)) {
            let hashes = match.range(at: 1)
            let spaces = match.range(at: 2)
            if !showBlockPrefix {
                hide(NSRange(location: fullLine.location + hashes.location, length: hashes.length), in: result)
                hide(NSRange(location: fullLine.location + spaces.location, length: spaces.length), in: result)
            }
            contentStart = match.range.length
            let level = hashes.length
            let size: CGFloat = [18, 16, 14, 13, 12.5, 12][max(0, min(level - 1, 5))]
            let font = NSFont.systemFont(ofSize: size, weight: .semibold)
            let content = NSRange(location: fullLine.location + contentStart, length: max(0, length - contentStart))
            result.addAttribute(.font, value: font, range: content)
            paragraph.paragraphSpacingBefore = 6
            paragraph.paragraphSpacing = 2
        } else if let match = quoteRegex.firstMatch(in: lineText, range: NSRange(location: 0, length: length)) {
            contentStart = match.range.length
            let content = NSRange(location: fullLine.location + contentStart, length: max(0, length - contentStart))

            // 渲染态和卡片引用块保持同一套视觉：浅米灰底、左侧 5pt 色条、
            // 上下 8pt、左右 12/8pt 内边距，正文色 + 轻微斜体。
            // 当前正在编辑的源码行不铺块，仍显示 > 原文。
            if !showBlockPrefix {
                hide(NSRange(location: fullLine.location, length: match.range.length), in: result)

                // 引用块背景由 LiveMarkdownEditor 的 QuoteTextView 统一绘制，
                // 这里只负责文字缩进、颜色和段落标记。
                paragraph.headIndent = 20
                paragraph.firstLineHeadIndent = 20
                paragraph.paragraphSpacingBefore = 4
                paragraph.paragraphSpacing = 4
                result.addAttribute(NoteMarkdown.quoteAttribute, value: true, range: fullLine)
                result.addAttribute(.foregroundColor, value: NSColor.labelColor, range: content)
                result.addAttribute(.obliqueness, value: 0.12, range: content)
                if let font = result.attribute(.font, at: content.location, effectiveRange: nil) as? NSFont {
                    let italic = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask)
                    result.addAttribute(.font, value: italic, range: content)
                }
            }
        } else if let match = taskRegex.firstMatch(in: lineText, range: NSRange(location: 0, length: length)) {
            let marker = match.range(at: 1)
            result.addAttribute(
                .foregroundColor,
                value: NSColor.secondaryLabelColor,
                range: NSRange(location: fullLine.location + marker.location, length: marker.length)
            )
            contentStart = match.range.length
        } else if let match = bulletRegex.firstMatch(in: lineText, range: NSRange(location: 0, length: length)) {
            let marker = match.range(at: 1)
            result.addAttribute(
                .foregroundColor,
                value: NSColor.secondaryLabelColor,
                range: NSRange(location: fullLine.location + marker.location, length: marker.length)
            )
            contentStart = match.range.length
        } else if let match = orderedRegex.firstMatch(in: lineText, range: NSRange(location: 0, length: length)) {
            let marker = match.range(at: 1)
            result.addAttribute(
                .foregroundColor,
                value: NSColor.secondaryLabelColor,
                range: NSRange(location: fullLine.location + marker.location, length: marker.length)
            )
            contentStart = match.range.length
        } else if ruleRegex.firstMatch(in: lineText, range: NSRange(location: 0, length: length)) != nil {
            if !showBlockPrefix {
                hide(fullLine, in: result)
            }
            return
        }

        result.addAttribute(.paragraphStyle, value: paragraph, range: fullLine)

        let contentRange = NSRange(location: fullLine.location + contentStart, length: max(0, length - contentStart))
        guard contentRange.length > 0 else { return }
        applyInline(
            to: contentRange,
            in: result,
            isDark: isDark,
            activeSelection: activeSelection
        )
        hideEscapedMarkers(in: contentRange, result: result)
    }

    private static func applyInline(
        to range: NSRange,
        in result: NSMutableAttributedString,
        isDark: Bool,
        activeSelection: NSRange? = nil
    ) {
        let ns = result.string as NSString
        var protected: [NSRange] = []
        let isRevealed: (NSRange) -> Bool = { match in
            guard let activeSelection else { return false }
            if activeSelection.length == 0 {
                return activeSelection.location >= match.location
                    && activeSelection.location <= NSMaxRange(match)
            }
            return NSIntersectionRange(match, activeSelection).length > 0
        }

        for match in codeRegex.matches(in: result.string, range: range) {
            if isRevealed(match.range) {
                protected.append(match.range)
                continue
            }
            let content = match.range(at: 1)
            guard content.location != NSNotFound else { continue }
            hide(NSRange(location: match.range.location, length: content.location - match.range.location), in: result)
            let suffixStart = NSMaxRange(content)
            hide(NSRange(location: suffixStart, length: NSMaxRange(match.range) - suffixStart), in: result)
            result.addAttributes(
                [
                    .font: codeFont,
                    .foregroundColor: NSColor.labelColor,
                    .backgroundColor: NSColor.labelColor.withAlphaComponent(0.07)
                ],
                range: content
            )
            protected.append(content)
        }

        for match in highlightRegex.matches(in: result.string, range: range) {
            guard !intersects(match.range, protected) else { continue }
            let content = match.range(at: 2)
            guard content.location != NSNotFound, content.length > 0 else { continue }
            let prefixColor = match.range(at: 1).location != NSNotFound
                ? ns.substring(with: match.range(at: 1))
                : nil
            let suffixColor = match.range(at: 3).location != NSNotFound
                ? ns.substring(with: match.range(at: 3))
                : nil
            let color = (prefixColor ?? suffixColor)
                .flatMap { NoteMarkdown.HighlightColor.named($0) } ?? .yellow
            // 源码模式下也保留高亮底色：刚用工具条给选中的文字上色时，
            // 光标还停在片段里，如果这时不铺底色，用户看不出高亮是否生效。
            if !isRevealed(match.range) {
                hide(NSRange(location: match.range.location, length: content.location - match.range.location), in: result)
                let suffixStart = NSMaxRange(content)
                hide(NSRange(location: suffixStart, length: NSMaxRange(match.range) - suffixStart), in: result)
            }
            result.addAttributes(
                [
                    .backgroundColor: color.fill(isDark: isDark),
                    .foregroundColor: NSColor.labelColor
                ],
                range: content
            )
        }

        for match in linkRegex.matches(in: result.string, range: range) {
            guard !isRevealed(match.range), !intersects(match.range, protected) else { continue }
            let label = match.range(at: 1)
            guard label.location != NSNotFound, label.length > 0 else { continue }
            hide(NSRange(location: match.range.location, length: label.location - match.range.location), in: result)
            let suffixStart = NSMaxRange(label)
            hide(NSRange(location: suffixStart, length: NSMaxRange(match.range) - suffixStart), in: result)
            result.addAttributes(
                [
                    .foregroundColor: accent,
                    .underlineStyle: NSUnderlineStyle.single.rawValue
                ],
                range: label
            )
        }

        for match in boldRegex.matches(in: result.string, range: range) {
            guard !isRevealed(match.range), !intersects(match.range, protected) else { continue }
            let content = match.range(at: 1)
            guard content.location != NSNotFound, content.length > 0 else { continue }
            hide(NSRange(location: match.range.location, length: content.location - match.range.location), in: result)
            let suffixStart = NSMaxRange(content)
            hide(NSRange(location: suffixStart, length: NSMaxRange(match.range) - suffixStart), in: result)
            applyTrait(.boldFontMask, to: content, in: result)
        }

        for match in underscoreBoldRegex.matches(in: result.string, range: range) {
            if isRevealed(match.range) {
                protected.append(match.range)
                continue
            }
            guard !intersects(match.range, protected) else { continue }
            let content = match.range(at: 1)
            guard content.location != NSNotFound, content.length > 0 else { continue }
            hide(NSRange(location: match.range.location, length: content.location - match.range.location), in: result)
            let suffixStart = NSMaxRange(content)
            hide(NSRange(location: suffixStart, length: NSMaxRange(match.range) - suffixStart), in: result)
            applyTrait(.boldFontMask, to: content, in: result)
        }

        for match in strikeRegex.matches(in: result.string, range: range) {
            guard !isRevealed(match.range), !intersects(match.range, protected) else { continue }
            let content = match.range(at: 1)
            guard content.location != NSNotFound, content.length > 0 else { continue }
            hide(NSRange(location: match.range.location, length: content.location - match.range.location), in: result)
            let suffixStart = NSMaxRange(content)
            hide(NSRange(location: suffixStart, length: NSMaxRange(match.range) - suffixStart), in: result)
            result.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: content)
        }

        for match in italicRegex.matches(in: result.string, range: range) {
            guard !isRevealed(match.range), !intersects(match.range, protected) else { continue }
            let content = match.range(at: 1)
            guard content.location != NSNotFound, content.length > 0 else { continue }
            hide(NSRange(location: match.range.location, length: content.location - match.range.location), in: result)
            let suffixStart = NSMaxRange(content)
            hide(NSRange(location: suffixStart, length: NSMaxRange(match.range) - suffixStart), in: result)
            applyTrait(.italicFontMask, to: content, in: result)
        }

        for match in underscoreItalicRegex.matches(in: result.string, range: range) {
            if isRevealed(match.range) {
                protected.append(match.range)
                continue
            }
            guard !intersects(match.range, protected) else { continue }
            let content = match.range(at: 1)
            guard content.location != NSNotFound, content.length > 0 else { continue }
            hide(NSRange(location: match.range.location, length: content.location - match.range.location), in: result)
            let suffixStart = NSMaxRange(content)
            hide(NSRange(location: suffixStart, length: NSMaxRange(match.range) - suffixStart), in: result)
            applyTrait(.italicFontMask, to: content, in: result)
        }
    }

    private static func applyTrait(_ trait: NSFontTraitMask, to range: NSRange, in result: NSMutableAttributedString) {
        guard range.length > 0 else { return }
        let current = result.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont ?? bodyFont
        let font = NSFontManager.shared.convert(current, toHaveTrait: trait)
        result.addAttribute(.font, value: font, range: range)
    }

    private static func styleSourceLine(_ lineRange: NSRange, in result: NSMutableAttributedString) {
        result.addAttributes(baseAttributes, range: lineRange)
        result.addAttribute(.paragraphStyle, value: baseParagraph(), range: lineRange)
    }

    private static func styleCodeLine(_ lineRange: NSRange, in result: NSMutableAttributedString) {
        result.addAttributes(
            [
                .font: codeFont,
                .foregroundColor: NSColor.labelColor,
                .backgroundColor: NSColor.labelColor.withAlphaComponent(0.07)
            ],
            range: lineRange
        )
        let paragraph = baseParagraph()
        paragraph.headIndent = 8
        paragraph.firstLineHeadIndent = 8
        result.addAttribute(.paragraphStyle, value: paragraph, range: lineRange)
    }

    private static func hideEscapedMarkers(in range: NSRange, result: NSMutableAttributedString) {
        let ns = result.string as NSString
        var index = range.location
        let end = NSMaxRange(range)
        while index + 1 < end {
            if ns.character(at: index) == 92 {
                let next = ns.character(at: index + 1)
                if isMarkdownPunctuation(next) {
                    hide(NSRange(location: index, length: 1), in: result)
                    index += 2
                    continue
                }
            }
            index += 1
        }
    }

    private static func isMarkdownPunctuation(_ character: unichar) -> Bool {
        switch character {
        case 92, 42, 95, 126, 61, 96, 91, 93, 40, 41, 35, 62, 45, 43, 46, 33, 124, 123, 125:
            return true
        default:
            return false
        }
    }

    private static func hide(_ range: NSRange, in result: NSMutableAttributedString) {
        guard range.length > 0, NSMaxRange(range) <= result.length else { return }
        result.addAttributes(
            [
                .font: hiddenFont,
                .foregroundColor: NSColor.clear
            ],
            range: range
        )
    }

    private static func baseParagraph() -> NSMutableParagraphStyle {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 3
        return paragraph
    }

    private static func intersects(_ range: NSRange, _ ranges: [NSRange]) -> Bool {
        ranges.contains { NSIntersectionRange(range, $0).length > 0 }
    }

    private static func lineContains(_ selection: NSRange, _ lineRange: NSRange) -> Bool {
        if selection.length == 0 {
            return selection.location >= lineRange.location
                && selection.location <= NSMaxRange(lineRange)
        }
        return NSIntersectionRange(selection, lineRange).length > 0
    }
}

/// 实时编辑器里的引用块背景：TextKit 在当前 NSTextView 下不会绘制
/// NSTextBlock 的底色/边条，所以直接在文本层后面按行 fragment 画。
final class QuoteTextView: NSTextView {
    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        guard let layoutManager, let textContainer, let storage = textStorage else { return }

        let full = NSRange(location: 0, length: storage.length)
        guard full.length > 0 else { return }

        var intervals: [(CGFloat, CGFloat)] = []
        storage.enumerateAttribute(NoteMarkdown.quoteAttribute, in: full) { value, range, _ in
            guard value as? Bool == true else { return }
            let glyphs = layoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            guard glyphs.length > 0 else { return }
            layoutManager.enumerateLineFragments(forGlyphRange: glyphs) { _, usedRect, _, _, _ in
                guard usedRect.height > 0 else { return }
                intervals.append((usedRect.minY, usedRect.maxY))
            }
        }
        guard !intervals.isEmpty else { return }

        intervals.sort { $0.0 < $1.0 }
        var merged: [(CGFloat, CGFloat)] = []
        for interval in intervals {
            if let last = merged.last, interval.0 <= last.1 + 16 {
                merged[merged.count - 1].1 = max(last.1, interval.1)
            } else {
                merged.append(interval)
            }
        }

        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let fill = dark ? NSColor(hex: "#24211D") : NSColor(hex: "#F3EFE6")
        let bar = dark ? NSColor(hex: "#4B453C") : NSColor(hex: "#DAD2C3")
        let origin = textContainerOrigin
        let width = textContainer.size.width

        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: rect).addClip()
        for interval in merged {
            let top = origin.y + interval.0 - 4
            let bottom = origin.y + interval.1 + 4
            let block = NSRect(
                x: origin.x,
                y: top,
                width: width,
                height: max(bottom - top, 1)
            )
            fill.setFill()
            NSBezierPath(roundedRect: block, xRadius: 6, yRadius: 6).fill()
            bar.setFill()
            NSBezierPath(rect: NSRect(
                x: origin.x,
                y: top,
                width: 5,
                height: block.height
            )).fill()
        }
        NSGraphicsContext.restoreGraphicsState()
    }
}
