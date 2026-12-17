import AppKit
import XCTest
@testable import Mindscape

@MainActor
final class NoteCardStyleTests: XCTestCase {
    private func composite(_ foreground: NSColor, over background: NSColor) -> NSColor {
        guard let fg = foreground.usingColorSpace(.sRGB),
              let bg = background.usingColorSpace(.sRGB) else { return foreground }
        let alpha = fg.alphaComponent
        return NSColor(
            srgbRed: fg.redComponent * alpha + bg.redComponent * (1 - alpha),
            green: fg.greenComponent * alpha + bg.greenComponent * (1 - alpha),
            blue: fg.blueComponent * alpha + bg.blueComponent * (1 - alpha),
            alpha: 1
        )
    }

    func testDefaultStyleMatchesTheme() {
        for theme in MapTheme.all {
            for isSummary in [false, true] {
                let style = theme.noteCardStyle(colorHex: nil, isSummary: isSummary)
                XCTAssertEqual(style.fill, isSummary ? theme.contentSummaryFill : theme.contentCardFill)
                XCTAssertEqual(style.border, theme.contentCardBorder)
                XCTAssertEqual(style.text, theme.contentCardText)
                XCTAssertEqual(style.tagText, theme.contentCardTagText)
                XCTAssertEqual(style.accent, theme.accent)
                XCTAssertEqual(style.palette.body, theme.noteMarkdownPalette.body)
                XCTAssertEqual(style.palette.link, theme.noteMarkdownPalette.link)
                XCTAssertEqual(style.isDark, theme.isDark)
            }
        }
    }

    func testInvalidHexFallsBackToDefault() {
        let theme = MapTheme.byID("paper")
        let defaultFill = theme.contentCardFill
        for hex in [nil, "", "   ", "not-a-color", "#GGGGGG", "#12345", "#1234567"] {
            let style = theme.noteCardStyle(colorHex: hex, isSummary: false)
            XCTAssertEqual(style.fill, defaultFill, "\(String(describing: hex)) 应回退默认")
        }
    }

    func testCustomStyleContrastAcrossThemesAndColors() {
        for theme in MapTheme.all {
            for hex in NoteColorPalette.hexes {
                for isSummary in [false, true] {
                    let style = theme.noteCardStyle(colorHex: hex, isSummary: isSummary)
                    let fill = style.fill
                    let label = "\(theme.id) \(hex) summary=\(isSummary)"

                    let body = composite(style.palette.body, over: fill)
                    XCTAssertGreaterThanOrEqual(body.contrastRatio(with: fill), 4.5, "\(label) 正文")
                    let secondary = composite(style.palette.secondary, over: fill)
                    XCTAssertGreaterThanOrEqual(secondary.contrastRatio(with: fill), 4.5, "\(label) 次要文字")
                    let code = composite(style.palette.code, over: fill)
                    XCTAssertGreaterThanOrEqual(code.contrastRatio(with: fill), 4.5, "\(label) 代码")
                    let tag = composite(style.tagText, over: fill)
                    XCTAssertGreaterThanOrEqual(tag.contrastRatio(with: fill), 4.5, "\(label) 卡片标签")
                    XCTAssertGreaterThanOrEqual(style.palette.link.contrastRatio(with: fill), 4.5, "\(label) 链接")
                    XCTAssertGreaterThanOrEqual(style.palette.marker.contrastRatio(with: fill), 4.5, "\(label) 列表标记")

                    for highlight in NoteMarkdown.HighlightColor.allCases {
                        let highlightFill = highlight.fill(isDark: style.isDark)
                        XCTAssertGreaterThanOrEqual(
                            style.palette.highlightText.contrastRatio(with: highlightFill),
                            4.5,
                            "\(label) 高亮 \(highlight)"
                        )
                    }

                    let quoteBody = composite(style.palette.body, over: style.quoteFill)
                    XCTAssertGreaterThanOrEqual(
                        quoteBody.contrastRatio(with: style.quoteFill),
                        4.5,
                        "\(label) 引用正文"
                    )
                }
            }
        }
    }

    func testCustomStyleDiffersFromDefaultAndSummaryIsDenser() {
        for theme in MapTheme.all {
            for hex in NoteColorPalette.hexes {
                let note = theme.noteCardStyle(colorHex: hex, isSummary: false)
                let summary = theme.noteCardStyle(colorHex: hex, isSummary: true)
                let defaultNote = theme.noteCardStyle(colorHex: nil, isSummary: false)
                XCTAssertNotEqual(note.fill, defaultNote.fill, "\(theme.id) \(hex) 自定义底色应区别于默认")
                XCTAssertNotEqual(note.fill, summary.fill, "\(theme.id) \(hex) 总结卡应比备注卡更实")
                XCTAssertNotEqual(note.cacheKey, summary.cacheKey)
                XCTAssertNotEqual(note.cacheKey, defaultNote.cacheKey)
            }
        }
    }

    func testCustomStyleThemedTextUsesCustomPalette() {
        let theme = MapTheme.byID("paper")
        let defaultText = ContentCardLayout.fullThemedText(for: "正文", width: 200, theme: theme)
        let style = theme.noteCardStyle(colorHex: "#E8836B", isSummary: false)
        let customText = ContentCardLayout.fullThemedText(for: "正文", width: 200, style: style)

        XCTAssertEqual(
            defaultText.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor,
            theme.noteMarkdownPalette.body
        )
        XCTAssertEqual(
            customText.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor,
            style.palette.body
        )
        XCTAssertNotEqual(style.palette.body, theme.noteMarkdownPalette.body)
        XCTAssertEqual(
            ContentCardLayout.fullTextHeight(for: "正文", width: 200, theme: theme),
            ContentCardLayout.fullTextHeight(for: "正文", width: 200, style: style),
            accuracy: 0.001,
            "换配色不应改变卡片文字高度"
        )
    }

    func testNoteColorRoundTripAndLegacyDecoding() throws {
        var node = MindNode(text: "节点", note: "内容")
        node.noteColorHex = "#E8836B"
        let data = try JSONEncoder().encode(node)
        let decoded = try JSONDecoder().decode(MindNode.self, from: data)
        XCTAssertEqual(decoded.noteColorHex, "#E8836B")

        let legacy = Data("{\"text\":\"旧节点\",\"note\":\"旧备注\"}".utf8)
        let old = try JSONDecoder().decode(MindNode.self, from: legacy)
        XCTAssertNil(old.noteColorHex)

        var plain = MindNode(text: "节点")
        let plainJSON = String(decoding: try JSONEncoder().encode(plain), as: UTF8.self)
        XCTAssertFalse(plainJSON.contains("noteColorHex"), "没设置备注背景时 JSON 不应变大")
        plain.noteColorHex = "#7FB89A"
        let coloredJSON = String(decoding: try JSONEncoder().encode(plain), as: UTF8.self)
        XCTAssertTrue(coloredJSON.contains("noteColorHex"))
    }

    func testEditorSetNoteColorUndoAndBatch() throws {
        let store = try DocumentStore(inMemory: true)
        let map = MapTemplate.project.makeMap(themeID: "paper", layout: .mindMap)
        let editor = MapEditor(map: map, store: store)
        let root = editor.map.rootID
        let child = try XCTUnwrap(editor.addChild(to: root))
        editor.setNote("备注", for: child)
        editor.setShowsContent(true, for: child)

        editor.setNoteColor("#E8836B", for: child)
        XCTAssertEqual(editor.map.node(child)?.noteColorHex, "#E8836B")
        XCTAssertEqual(editor.map.node(child)?.showsContent, true, "设置背景色不应改变展示开关")

        editor.undo()
        XCTAssertNil(editor.map.node(child)?.noteColorHex)
        editor.redo()
        XCTAssertEqual(editor.map.node(child)?.noteColorHex, "#E8836B")

        let sibling = try XCTUnwrap(editor.addSibling(after: child))
        editor.setNoteColor("#7BA7D9", for: [child, sibling])
        XCTAssertEqual(editor.map.node(child)?.noteColorHex, "#7BA7D9")
        XCTAssertEqual(editor.map.node(sibling)?.noteColorHex, "#7BA7D9")
        editor.undo()
        XCTAssertEqual(editor.map.node(child)?.noteColorHex, "#E8836B")
        XCTAssertNil(editor.map.node(sibling)?.noteColorHex)

        editor.setNoteColor(nil, for: child)
        XCTAssertNil(editor.map.node(child)?.noteColorHex)
    }

    func testCustomNoteColorExportsInEveryTheme() throws {
        for theme in MapTheme.all {
            var node = MindNode(text: "中心主题", order: 0)
            node.note = "# 标题\n> 引用文字\n==高亮== [链接](https://example.com)"
            node.showsContent = true
            node.noteColorHex = "#E8836B"
            var map = MindMap(nodes: [node])
            map.layout = .mindMap
            map.themeID = theme.id
            let layout = LayoutEngine.layout(map)
            let png = try ExportService.makeData(map: map, layout: layout, format: .png, scale: 1)
            XCTAssertGreaterThan(png.count, 1000, "主题 \(theme.id) 自定义备注底色导出为空")
            let pdf = try ExportService.makeData(map: map, layout: layout, format: .pdf)
            XCTAssertGreaterThan(pdf.count, 1000, "主题 \(theme.id) 自定义备注底色 PDF 为空")
        }
    }

    func testNoteBackgroundLocalization() throws {
        guard let path = Bundle.main.path(forResource: "en", ofType: "lproj"),
              let english = Bundle(path: path) else {
            return XCTFail("en.lproj missing")
        }
        XCTAssertEqual(english.localizedString(forKey: "备注背景", value: nil, table: nil), "Note Background")
        XCTAssertEqual(english.localizedString(forKey: "批量备注背景", value: nil, table: nil), "Batch Note Background")
        XCTAssertEqual(english.localizedString(forKey: "默认背景", value: nil, table: nil), "Default Background")
    }
}
