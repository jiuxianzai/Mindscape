import AppKit
import XCTest
@testable import Mindscape

@MainActor
final class NoteMarkdownTests: XCTestCase {
    private func attributed(_ source: String) -> NSAttributedString {
        NoteMarkdown.attributed(NoteMarkdown.parse(source))
    }

    private func fontAt(_ string: NSAttributedString, _ location: Int) -> NSFont? {
        string.attribute(.font, at: location, effectiveRange: nil) as? NSFont
    }

    private func roleAt(_ string: NSAttributedString, _ location: Int) -> NoteMarkdown.Role? {
        guard let raw = string.attribute(NoteMarkdown.roleAttribute, at: location, effectiveRange: nil) as? Int else {
            return nil
        }
        return NoteMarkdown.Role(rawValue: raw)
    }

    private func range(of text: String, in string: NSAttributedString) -> NSRange {
        (string.string as NSString).range(of: text)
    }

    private func highlightAt(_ string: NSAttributedString, _ location: Int) -> NoteMarkdown.HighlightColor? {
        guard let raw = string.attribute(NoteMarkdown.highlightAttribute, at: location, effectiveRange: nil) as? Int else {
            return nil
        }
        return NoteMarkdown.HighlightColor(rawValue: raw)
    }

    private func makePalette(isDark: Bool) -> NoteMarkdown.Palette {
        NoteMarkdown.Palette(
            isDark: isDark,
            body: .red,
            secondary: .green,
            code: .blue,
            codeBackground: .yellow,
            link: .purple,
            marker: .orange,
            rule: .brown,
            highlightText: .black
        )
    }

    // MARK: - 基础

    func testPlainTextIsUnchanged() {
        let source = "第一行\n第二行"
        let document = NoteMarkdown.parse(source)
        XCTAssertEqual(document.lines.map(\.kind), [.text, .text])
        XCTAssertEqual(attributed(source).string, source)
    }

    func testEmptyNoteProducesEmptyDocument() {
        let document = NoteMarkdown.parse("")
        XCTAssertTrue(document.isEmpty)
        XCTAssertEqual(attributed("").length, 0)
    }

    func testHeadingWithoutSpaceStaysLiteral() {
        let document = NoteMarkdown.parse("#标题")
        XCTAssertEqual(document.lines.first?.kind, .text)
        XCTAssertEqual(attributed("#标题").string, "#标题")
    }

    // MARK: - 标题

    func testHeadingsDropHashesAndGetBiggerFonts() {
        let document = NoteMarkdown.parse("## 这是标题 ##")
        XCTAssertEqual(document.lines.first?.kind, .heading(2))
        XCTAssertEqual(document.lines.first?.runs.map(\.text).joined(), "这是标题")

        let string = attributed("## 这是标题 ##")
        XCTAssertEqual(string.string, "这是标题")
        XCTAssertEqual(fontAt(string, 0), NSFont.systemFont(ofSize: 15, weight: .semibold))
    }

    func testHeadingLevelsUseDifferentSizes() {
        XCTAssertEqual(fontAt(attributed("# 一级"), 0)?.pointSize, 17)
        XCTAssertEqual(fontAt(attributed("### 三级"), 0)?.pointSize, 13.5)
        XCTAssertEqual(fontAt(attributed("#### 四级"), 0)?.pointSize, 12.5)
    }

    func testHeadingInsideTextKeepsParagraphSpacing() {
        let string = attributed("前言\n## 标题\n正文")
        XCTAssertEqual(string.string, "前言\n标题\n正文")
        let paragraph = string.attribute(.paragraphStyle, at: range(of: "标题", in: string).location, effectiveRange: nil) as? NSParagraphStyle
        XCTAssertEqual(paragraph?.paragraphSpacingBefore, 7)
    }

    // MARK: - 行内语法

    func testBoldItalicAndStrikeAreApplied() {
        let string = attributed("这是 **粗体** 和 *斜体* 以及 ~~删除~~")
        XCTAssertEqual(string.string, "这是 粗体 和 斜体 以及 删除")

        let boldLocation = range(of: "粗体", in: string).location
        XCTAssertEqual(fontAt(string, boldLocation), NSFont.systemFont(ofSize: 12, weight: .semibold))

        let italicLocation = range(of: "斜体", in: string).location
        let italicFont = fontAt(string, italicLocation)
        XCTAssertTrue(italicFont?.fontDescriptor.symbolicTraits.contains(.italic) ?? false)

        let strikeLocation = range(of: "删除", in: string).location
        XCTAssertEqual(
            string.attribute(.strikethroughStyle, at: strikeLocation, effectiveRange: nil) as? Int,
            NSUnderlineStyle.single.rawValue
        )
    }

    func testBoldItalicCombines() {
        let string = attributed("***重点***")
        XCTAssertEqual(string.string, "重点")
        let combined = fontAt(string, 0)
        XCTAssertEqual(combined?.pointSize, 12)
        XCTAssertTrue(combined?.fontDescriptor.symbolicTraits.contains(.italic) ?? false)
    }

    func testInlineCodeIsMonospaced() {
        let string = attributed("运行 `swift build` 看看")
        XCTAssertEqual(string.string, "运行 swift build 看看")

        let location = range(of: "swift build", in: string).location
        XCTAssertEqual(fontAt(string, location)?.isFixedPitch, true)
        XCTAssertEqual(roleAt(string, location), .code)
    }

    func testLinksKeepLabelAndAttachURL() {
        let string = attributed("看看 [文档](https://example.com/manual)")
        XCTAssertEqual(string.string, "看看 文档")

        let location = range(of: "文档", in: string).location
        XCTAssertEqual((string.attribute(NoteMarkdown.linkAttribute, at: location, effectiveRange: nil) as? URL)?.absoluteString, "https://example.com/manual")
        XCTAssertEqual(
            string.attribute(.underlineStyle, at: location, effectiveRange: nil) as? Int,
            NSUnderlineStyle.single.rawValue
        )
        XCTAssertEqual(roleAt(string, location), .link)
    }

    func testEscapedMarkersStayLiteral() {
        let string = attributed("\\*\\*不是粗体\\*\\*")
        XCTAssertEqual(string.string, "**不是粗体**")
        XCTAssertNotEqual(fontAt(string, 0), NSFont.systemFont(ofSize: 12, weight: .semibold))
    }

    func testUnderscoreInsideWordIsNotItalic() {
        let string = attributed("foo_bar_baz")
        XCTAssertEqual(string.string, "foo_bar_baz")
        XCTAssertEqual(string.length, 11)
        for index in 0..<string.length {
            let characterFont = fontAt(string, index)
            XCTAssertFalse(characterFont?.fontDescriptor.symbolicTraits.contains(.italic) ?? false)
        }
    }

    func testUnclosedEmphasisStaysLiteral() {
        XCTAssertEqual(attributed("**没有收尾").string, "**没有收尾")
        XCTAssertEqual(attributed("~~没有收尾").string, "~~没有收尾")
    }

    // MARK: - 块级语法

    func testBulletListUsesHangingIndent() {
        let source = "- 第一项\n  - 子项"
        let document = NoteMarkdown.parse(source)
        XCTAssertEqual(document.lines.map(\.kind), [.bullet(0), .bullet(1)])

        let string = attributed(source)
        XCTAssertTrue(string.string.contains("•"))
        XCTAssertFalse(string.string.contains("- "))

        let first = string.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle
        XCTAssertEqual(first?.headIndent, 16)
        XCTAssertEqual(first?.firstLineHeadIndent, 0)
        XCTAssertEqual(roleAt(string, 0), .marker)
    }

    func testOrderedListKeepsNumbers() {
        let document = NoteMarkdown.parse("3. 第三项")
        XCTAssertEqual(document.lines.first?.kind, .ordered(3, 0))
        let string = attributed("3. 第三项")
        XCTAssertEqual(string.string, "3.  第三项")
        let paragraph = string.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle
        XCTAssertEqual(paragraph?.headIndent, 20)
    }

    func testTaskListRendersCheckboxes() {
        let document = NoteMarkdown.parse("- [ ] 待办\n- [x] 已完成")
        XCTAssertEqual(document.lines.map(\.kind), [.task(false, 0), .task(true, 0)])

        let string = attributed("- [ ] 待办\n- [x] 已完成")
        XCTAssertTrue(string.string.contains("☐"))
        XCTAssertTrue(string.string.contains("☑"))
        XCTAssertFalse(string.string.contains("[x]"))
    }

    func testQuoteIsIndentedAndSecondary() {
        let document = NoteMarkdown.parse("> 值得记住的一句")
        XCTAssertEqual(document.lines.first?.kind, .quote)

        let string = attributed("> 值得记住的一句")
        XCTAssertEqual(string.string, "值得记住的一句")
        XCTAssertEqual(roleAt(string, 0), .secondary)
        let paragraph = string.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle
        XCTAssertEqual(paragraph?.headIndent, 20)
    }

    func testFencedCodeBlockIsMonospacedAndPreservesSpaces() {
        let source = "```\nlet value = 1\n  indented\n```"
        let document = NoteMarkdown.parse(source)
        XCTAssertEqual(document.lines.map(\.kind), [.code, .code])

        let string = attributed(source)
        XCTAssertEqual(string.string, "let value = 1\n  indented")
        XCTAssertEqual(fontAt(string, 0)?.isFixedPitch, true)
        XCTAssertEqual(roleAt(string, 0), .code)
        XCTAssertTrue(string.string.contains("  indented"))
    }

    func testUnclosedFenceDoesNotCrash() {
        let source = "```\nlet value = 1"
        let document = NoteMarkdown.parse(source)
        XCTAssertEqual(document.lines.map(\.kind), [.code])
        XCTAssertEqual(attributed(source).string, "let value = 1")
    }

    func testHorizontalRuleBecomesLine() {
        let document = NoteMarkdown.parse("---")
        XCTAssertEqual(document.lines.first?.kind, .rule)
        let string = attributed("---")
        XCTAssertTrue(string.string.contains("─"))
        XCTAssertEqual(roleAt(string, 0), .rule)
    }

    func testBlankLinesKeepParagraphBreaks() {
        let string = attributed("第一段\n\n第二段")
        XCTAssertEqual(string.string, "第一段\n\n第二段")
    }

    // MARK: - 主题上色

    func testColorizedMapsRolesToPalette() {
        let palette = makePalette(isDark: false)
        let string = NoteMarkdown.colorized(attributed("**粗体** `code`\n- 列表"), palette: palette)

        let bold = range(of: "粗体", in: string).location
        XCTAssertEqual(string.attribute(.foregroundColor, at: bold, effectiveRange: nil) as? NSColor, .red)

        let code = range(of: "code", in: string).location
        XCTAssertEqual(string.attribute(.foregroundColor, at: code, effectiveRange: nil) as? NSColor, .blue)
        XCTAssertEqual(string.attribute(.backgroundColor, at: code, effectiveRange: nil) as? NSColor, .yellow)

        let marker = range(of: "•", in: string).location
        XCTAssertEqual(string.attribute(.foregroundColor, at: marker, effectiveRange: nil) as? NSColor, .orange)
    }

    // MARK: - 高亮

    func testHighlightDefaultsToYellow() {
        let string = attributed("这是 ==重点== 内容")
        XCTAssertEqual(string.string, "这是 重点 内容")
        XCTAssertEqual(highlightAt(string, range(of: "重点", in: string).location), .yellow)
    }

    func testHighlightColorPrefix() {
        let string = attributed("=={red}红色== 和 =={蓝}蓝色==")
        XCTAssertEqual(string.string, "红色 和 蓝色")
        XCTAssertEqual(highlightAt(string, range(of: "红色", in: string).location), .red)
        XCTAssertEqual(highlightAt(string, range(of: "蓝色", in: string).location), .blue)
    }

    func testHighlightColorSuffix() {
        let string = attributed("==绿色=={green} 和 ==橙色=={橙}")
        XCTAssertEqual(string.string, "绿色 和 橙色")
        XCTAssertEqual(highlightAt(string, range(of: "绿色", in: string).location), .green)
        XCTAssertEqual(highlightAt(string, range(of: "橙色", in: string).location), .orange)
    }

    func testUnknownHighlightColorStaysLiteral() {
        XCTAssertEqual(attributed("=={nope}文字==").string, "=={nope}文字==")
        XCTAssertNil(highlightAt(attributed("=={nope}文字=="), 0))
    }

    func testUnknownSuffixColorKeepsHighlight() {
        let string = attributed("==文字=={nope}")
        XCTAssertEqual(string.string, "文字{nope}")
        XCTAssertEqual(highlightAt(string, 0), .yellow)
    }

    func testUnclosedHighlightStaysLiteral() {
        XCTAssertEqual(attributed("==没有收尾").string, "==没有收尾")
        XCTAssertEqual(attributed("====").string, "====")
        XCTAssertEqual(attributed("=={red}==").string, "=={red}==")
    }

    func testHighlightKeepsInlineStyles() {
        let string = attributed("=={yellow}**粗体**==")
        XCTAssertEqual(string.string, "粗体")

        let location = range(of: "粗体", in: string).location
        XCTAssertEqual(fontAt(string, location), NSFont.systemFont(ofSize: 12, weight: .semibold))
        XCTAssertEqual(highlightAt(string, location), .yellow)
    }

    func testHighlightColorizedWithThemeText() {
        let palette = makePalette(isDark: false)
        let string = NoteMarkdown.colorized(attributed("==重点=="), palette: palette)
        let location = range(of: "重点", in: string).location
        XCTAssertEqual(
            string.attribute(.backgroundColor, at: location, effectiveRange: nil) as? NSColor,
            NoteMarkdown.HighlightColor.yellow.fill(isDark: false)
        )
        XCTAssertEqual(
            string.attribute(.foregroundColor, at: location, effectiveRange: nil) as? NSColor,
            palette.highlightText
        )
    }

    func testHighlightUsesDarkFillInDarkTheme() {
        let palette = makePalette(isDark: true)
        let string = NoteMarkdown.colorized(attributed("=={blue}重点=="), palette: palette)
        let location = range(of: "重点", in: string).location
        XCTAssertEqual(
            string.attribute(.backgroundColor, at: location, effectiveRange: nil) as? NSColor,
            NoteMarkdown.HighlightColor.blue.fill(isDark: true)
        )
    }

    func testHighlightOverridesCodeBackground() {
        let palette = makePalette(isDark: false)
        let string = NoteMarkdown.colorized(attributed("==`code`=="), palette: palette)
        let location = range(of: "code", in: string).location
        XCTAssertEqual(fontAt(string, location)?.isFixedPitch, true)
        XCTAssertEqual(
            string.attribute(.backgroundColor, at: location, effectiveRange: nil) as? NSColor,
            NoteMarkdown.HighlightColor.yellow.fill(isDark: false)
        )
    }

    func testThemedTextCacheSeparatesThemes() {
        let note = "==重点=="
        let light = ContentCardLayout.themedText(for: note, width: 200, theme: MapTheme.byID("paper"))
        let dark = ContentCardLayout.themedText(for: note, width: 200, theme: MapTheme.byID("midnight"))

        let lightColor = light.attribute(.backgroundColor, at: 0, effectiveRange: nil) as? NSColor
        let darkColor = dark.attribute(.backgroundColor, at: 0, effectiveRange: nil) as? NSColor
        XCTAssertEqual(lightColor, NoteMarkdown.HighlightColor.yellow.fill(isDark: false))
        XCTAssertEqual(darkColor, NoteMarkdown.HighlightColor.yellow.fill(isDark: true))
        XCTAssertNotEqual(lightColor, darkColor)
    }

    func testHighlightSurvivesTruncation() {
        let source = "=={pink}" + String(repeating: "很长的粉色高亮。", count: 40) + "=="
        let layout = ContentCardLayout.textLayout(for: source, width: 120)
        XCTAssertTrue(layout.truncated)
        XCTAssertEqual(highlightAt(layout.attributed, 0), .pink)
    }

    func testHighlightDoesNotWidenCard() {
        let plain = ContentCardLayout.cardWidth(for: "一段比较长的备注内容文字", level: 2)
        let highlighted = ContentCardLayout.cardWidth(for: "=={red}一段比较长的备注内容文字==", level: 2)
        XCTAssertEqual(plain, highlighted, accuracy: 1)
    }

    func testHighlightHeavyNoteMeasurementIsFast() {
        let start = CFAbsoluteTimeGetCurrent()
        for index in 0..<20 {
            // 每次换一段文字，避开 textLayout 的「文本 + 宽度」缓存，测到真实排版耗时
            let source = String(repeating: "=={red}高亮重点\(index)==，", count: 40)
            _ = ContentCardLayout.textLayout(for: source, width: 200)
        }
        let perCall = (CFAbsoluteTimeGetCurrent() - start) / 20
        print("highlight textLayout:", perCall * 1000, "ms")
        XCTAssertLessThan(perCall, 0.02, "高亮密集的备注单次测量要在 20ms 内")
    }

    // MARK: - 边界

    func testHighlightInsideHeadingListAndQuote() {
        let source = "# ==标题==\n- ==列表==\n> ==引用=="
        let document = NoteMarkdown.parse(source)
        XCTAssertEqual(document.lines.map(\.kind), [.heading(1), .bullet(0), .quote])

        let string = attributed(source)
        XCTAssertEqual(string.string, "标题\n•  列表\n引用")
        for text in ["标题", "列表", "引用"] {
            XCTAssertEqual(highlightAt(string, range(of: text, in: string).location), .yellow)
        }
    }

    func testHighlightColorNamesAreCaseAndSpaceInsensitive() {
        XCTAssertEqual(highlightAt(attributed("=={ Red }重点=="), 0), .red)
        XCTAssertEqual(highlightAt(attributed("=={YELLOW}重点=="), 0), .yellow)
        XCTAssertEqual(highlightAt(attributed("=={灰色}重点=="), 0), .gray)
    }

    func testEscapedHighlightStaysLiteral() {
        let string = attributed("\\=\\=重点\\=\\=")
        XCTAssertEqual(string.string, "==重点==")
        XCTAssertNil(highlightAt(string, 0))
    }

    func testHighlightMarkersInsideCodeStayLiteral() {
        let inline = attributed("运行 `==重点==` 看看")
        XCTAssertTrue(inline.string.contains("==重点=="))
        XCTAssertNil(highlightAt(inline, range(of: "==", in: inline).location))

        let fenced = attributed("```\n==重点==\n```")
        XCTAssertEqual(fenced.string, "==重点==")
        XCTAssertNil(highlightAt(fenced, 0))
        XCTAssertEqual(roleAt(fenced, 0), .code)
    }

    func testHighlightWorksWithEmphasisAndLinks() {
        let string = attributed("==**粗体** 和 [链接](https://example.com)==")
        XCTAssertEqual(string.string, "粗体 和 链接")

        let bold = range(of: "粗体", in: string).location
        XCTAssertEqual(fontAt(string, bold), NSFont.systemFont(ofSize: 12, weight: .semibold))
        XCTAssertEqual(highlightAt(string, bold), .yellow)

        let link = range(of: "链接", in: string).location
        XCTAssertEqual(highlightAt(string, link), .yellow)
        XCTAssertNotNil(string.attribute(NoteMarkdown.linkAttribute, at: link, effectiveRange: nil))
    }

    func testColorizedHighlightOverridesLinkColor() {
        let palette = makePalette(isDark: false)
        let string = NoteMarkdown.colorized(attributed("==[链接](https://example.com)=="), palette: palette)
        let location = range(of: "链接", in: string).location
        XCTAssertEqual(
            string.attribute(.foregroundColor, at: location, effectiveRange: nil) as? NSColor,
            palette.highlightText
        )
    }

    func testHighlightContrastAcrossThemes() {
        for theme in MapTheme.all {
            let palette = theme.noteMarkdownPalette
            for color in NoteMarkdown.HighlightColor.allCases {
                let ratio = contrast(palette.highlightText, color.fill(isDark: theme.isDark))
                XCTAssertGreaterThanOrEqual(ratio, 4.5, "\(theme.id) / \(color) 对比度 \(ratio)")
            }
        }
    }

    private func luminance(_ color: NSColor) -> CGFloat {
        guard let rgb = color.usingColorSpace(.sRGB) else { return 0 }
        func linear(_ value: CGFloat) -> CGFloat {
            value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(rgb.redComponent) + 0.7152 * linear(rgb.greenComponent) + 0.0722 * linear(rgb.blueComponent)
    }

    private func contrast(_ a: NSColor, _ b: NSColor) -> CGFloat {
        let first = luminance(a)
        let second = luminance(b)
        return (max(first, second) + 0.05) / (min(first, second) + 0.05)
    }

    func testParserSurvivesPathologicalMarkers() {
        let cases = [
            "==", "===", "====", "== ==", "=={", "==}", "=={red", "=={red}==",
            "=={red}==x", "=={red}重点", "==" + String(repeating: "a", count: 2000),
            String(repeating: "[", count: 200), String(repeating: "]", count: 200),
            String(repeating: "**", count: 100), String(repeating: "==", count: 200),
            "\\", "\\\\", "`", "***", "**", "~~", "=={red}**==**",
            "=={red}`code`==", "==[链接](" + String(repeating: "(", count: 100)
        ]
        for source in cases {
            let document = NoteMarkdown.parse(source)
            let string = NoteMarkdown.attributed(document)
            XCTAssertLessThanOrEqual(string.length, source.utf16.count + 32, "「\(source.prefix(20))」属性串长度异常")
            _ = ContentCardLayout.textLayout(for: source, width: 160)
        }
    }

    func testHighlightHintIsLocalized() throws {
        guard let path = Bundle.main.path(forResource: "en", ofType: "lproj"),
              let english = Bundle(path: path) else {
            return XCTFail("en.lproj missing")
        }
        let key = "高亮：==文字== 默认黄色；=={红}文字== 可换色（黄/橙/红/绿/蓝/紫/粉/灰）"
        XCTAssertEqual(
            english.localizedString(forKey: key, value: nil, table: nil),
            "Highlight: ==text== is yellow by default; =={red}text== picks another colour (yellow/orange/red/green/blue/purple/pink/gray)."
        )
    }

    // MARK: - 和卡片配合

    func testCardDisplayDropsMarkers() {
        XCTAssertEqual(ContentCardLayout.displayText(for: "**短备注**", width: 200), "短备注")
        XCTAssertEqual(ContentCardLayout.displayText(for: "==重点==", width: 200), "重点")
        XCTAssertEqual(ContentCardLayout.displayText(for: "=={red}重点==", width: 200), "重点")
        XCTAssertEqual(ContentCardLayout.displayText(for: "## 标题", width: 200), "标题")
        XCTAssertEqual(ContentCardLayout.displayText(for: "- 列表项", width: 200), "•  列表项")
    }

    func testTruncationKeepsStyles() {
        let source = "**" + String(repeating: "很长的粗体备注。", count: 40) + "**"
        let layout = ContentCardLayout.textLayout(for: source, width: 120)
        XCTAssertTrue(layout.truncated)
        XCTAssertTrue(layout.display.hasSuffix("…"))
        XCTAssertEqual(fontAt(layout.attributed, 0), NSFont.systemFont(ofSize: 12, weight: .semibold))
    }

    func testCardTextRendersMarkdownThroughTheme() {
        var node = MindNode(text: "节点")
        node.note = "## 小标题\n- 列表项"
        node.showsContent = true
        var map = MindMap(nodes: [node])
        map.layout = .mindMap

        let layout = LayoutEngine.layout(map)
        let cards = ContentCardLayout.cards(for: map, layout: layout)
        XCTAssertNotNil(cards[node.id])

        let text = ContentCardLayout.themedText(for: node.note, width: 200, theme: .all[0])
        XCTAssertTrue(text.string.contains("小标题"))
        XCTAssertFalse(text.string.contains("##"))
    }

    func testCardExportRendersHighlights() throws {
        var node = MindNode(text: "节点")
        node.note = "=={red}红色高亮== 和 ==默认=="
        node.showsContent = true
        var map = MindMap(nodes: [node])
        map.layout = .mindMap

        let layout = LayoutEngine.layout(map)
        let png = try ExportService.makeData(map: map, layout: layout, format: .png, scale: 1)
        XCTAssertGreaterThan(png.count, 1000)
        let pdf = try ExportService.makeData(map: map, layout: layout, format: .pdf)
        XCTAssertGreaterThan(pdf.count, 1000)

        let markdown = ExportService.markdown(map: map)
        XCTAssertTrue(markdown.contains("=={red}红色高亮=="), "Markdown 导出不应改写备注里的高亮语法")
    }

    func testQuoteBlockHasSymmetricOuterSpacing() {
        let string = attributed("前\n> 第一行\n> 第二行\n后")
        var quoteStyles: [NSParagraphStyle] = []
        string.enumerateAttribute(
            NoteMarkdown.quoteAttribute,
            in: NSRange(location: 0, length: string.length)
        ) { value, range, _ in
            guard value as? Bool == true,
                  let style = string.attribute(.paragraphStyle, at: range.location, effectiveRange: nil) as? NSParagraphStyle else { return }
            quoteStyles.append(style)
        }
        XCTAssertEqual(quoteStyles.count, 2)
        XCTAssertEqual(quoteStyles.first?.paragraphSpacingBefore, 4)
        XCTAssertEqual(quoteStyles.first?.paragraphSpacing, 0)
        XCTAssertEqual(quoteStyles.last?.paragraphSpacingBefore, 0)
        XCTAssertEqual(quoteStyles.last?.paragraphSpacing, 4)
    }

    func testTwoQuoteBlocksBothKeepMarker() {
        let string = attributed("> 第一段引用\n普通正文\n> 第二段引用")
        var count = 0
        string.enumerateAttribute(
            NoteMarkdown.quoteAttribute,
            in: NSRange(location: 0, length: string.length)
        ) { value, _, _ in
            if value as? Bool == true { count += 1 }
        }
        XCTAssertEqual(count, 2)
    }

    func testQuoteParagraphIsMarkedForBorder() {
        let result = attributed("> 引用文字")
        XCTAssertEqual(
            result.attribute(NoteMarkdown.quoteAttribute, at: 0, effectiveRange: nil) as? Bool,
            true
        )
    }
}
