import Foundation
import XCTest
@testable import Mindscape

final class MarkdownFormattingTests: XCTestCase {
    private func apply(_ action: MarkdownAction, _ text: String, _ selection: NSRange) -> MarkdownEdit {
        MarkdownFormatting.apply(action, to: text, selection: selection)
    }

    private func range(of needle: String, in text: String) -> NSRange {
        (text as NSString).range(of: needle)
    }

    private func whole(_ action: MarkdownAction, _ text: String) -> String {
        MarkdownFormatting.applyToWholeNote(action, to: text)
    }

    // MARK: - 行内样式

    func testBoldWrapsSelection() {
        let edit = apply(.bold, "这是重点内容", range(of: "重点", in: "这是重点内容"))
        XCTAssertEqual(edit.text, "这是**重点**内容")
        XCTAssertEqual(edit.selection, NSRange(location: 4, length: 2))
    }

    func testBoldUnwrapsWhenSelectionInsideMarkers() {
        let text = "这是**重点**内容"
        let edit = apply(.bold, text, range(of: "重点", in: text))
        XCTAssertEqual(edit.text, "这是重点内容")
        XCTAssertEqual(edit.selection, NSRange(location: 2, length: 2))
    }

    func testBoldUnwrapsWhenSelectionIncludesMarkers() {
        let text = "这是**重点**内容"
        let edit = apply(.bold, text, range(of: "**重点**", in: text))
        XCTAssertEqual(edit.text, "这是重点内容")
    }

    func testEmptySelectionInsertsPlaceholder() {
        let edit = apply(.bold, "", NSRange(location: 0, length: 0))
        XCTAssertEqual(edit.text, "**文字**")
        XCTAssertEqual(edit.selection, NSRange(location: 2, length: 2))
    }

    func testItalicInsideBoldAddsItalicWithoutBreakingBold() {
        let text = "**重点**"
        let edit = apply(.italic, text, range(of: "重点", in: text))
        XCTAssertEqual(edit.text, "***重点***")
    }

    func testItalicTogglesOff() {
        let text = "*重点*"
        let edit = apply(.italic, text, range(of: "重点", in: text))
        XCTAssertEqual(edit.text, "重点")
    }

    func testBoldAcrossMultipleLinesWrapsEachLine() {
        let text = "## 标题\n- 列表\n> 引用"
        let edit = apply(.bold, text, NSRange(location: 0, length: (text as NSString).length))
        XCTAssertEqual(edit.text, "## **标题**\n- **列表**\n> **引用**")
    }

    func testHighlightAcrossMultipleLinesAppliesPerLine() {
        let text = "## 标题\n- 列表"
        let edit = apply(.highlight(.red), text, NSRange(location: 0, length: (text as NSString).length))
        XCTAssertEqual(edit.text, "## =={red}标题==\n- =={red}列表==")
    }

    func testStrikethroughWrapsAndUnwraps() {
        let wrapped = apply(.strikethrough, "重点", range(of: "重点", in: "重点"))
        XCTAssertEqual(wrapped.text, "~~重点~~")
        let unwrapped = apply(.strikethrough, wrapped.text, NSRange(location: 2, length: 2))
        XCTAssertEqual(unwrapped.text, "重点")
    }

    func testInlineCode() {
        let wrapped = apply(.inlineCode, "let x = 1", NSRange(location: 0, length: 9))
        XCTAssertEqual(wrapped.text, "`let x = 1`")
        let unwrapped = apply(.inlineCode, wrapped.text, NSRange(location: 1, length: 9))
        XCTAssertEqual(unwrapped.text, "let x = 1")
    }

    func testLinkWrapsSelection() {
        let text = "去看文档"
        let edit = apply(.link(URL(string: "https://e.co")!), text, range(of: "文档", in: text))
        XCTAssertEqual(edit.text, "去看[文档](https://e.co)")
        XCTAssertEqual(edit.selection, NSRange(location: 3, length: 2))
    }

    func testLinkUpdatesExistingLink() {
        let text = "[文档](old)"
        let edit = apply(.link(URL(string: "https://e.co")!), text, NSRange(location: 0, length: (text as NSString).length))
        XCTAssertEqual(edit.text, "[文档](https://e.co)")
        XCTAssertEqual(edit.selection, NSRange(location: 1, length: 2))
    }

    func testLinkWithNoSelectionInsertsPlaceholder() {
        let edit = apply(.link(URL(string: "https://e.co")!), "", NSRange(location: 0, length: 0))
        XCTAssertEqual(edit.text, "[文字](https://e.co)")
        XCTAssertEqual(edit.selection, NSRange(location: 1, length: 2))
    }

    // MARK: - 高亮

    func testHighlightDefaultsToYellow() {
        let edit = apply(.highlight(.yellow), "重点", range(of: "重点", in: "重点"))
        XCTAssertEqual(edit.text, "==重点==")
        XCTAssertEqual(edit.selection, NSRange(location: 2, length: 2))
    }

    func testHighlightWithColor() {
        let edit = apply(.highlight(.red), "重点", range(of: "重点", in: "重点"))
        XCTAssertEqual(edit.text, "=={red}重点==")
        XCTAssertEqual(edit.selection, NSRange(location: 7, length: 2))
    }

    func testHighlightTogglesOffSameColor() {
        let text = "==重点=="
        let edit = apply(.highlight(.yellow), text, range(of: "重点", in: text))
        XCTAssertEqual(edit.text, "重点")
        XCTAssertEqual(edit.selection, NSRange(location: 0, length: 2))
    }

    func testHighlightRecolorsInsideMarkers() {
        let text = "==重点=="
        let edit = apply(.highlight(.red), text, range(of: "重点", in: text))
        XCTAssertEqual(edit.text, "=={red}重点==")
        XCTAssertEqual(edit.selection, NSRange(location: 7, length: 2))
    }

    func testHighlightRecolorsWhenSelectionIncludesMarkers() {
        let text = "=={red}重点=="
        let edit = apply(.highlight(.blue), text, NSRange(location: 0, length: (text as NSString).length))
        XCTAssertEqual(edit.text, "=={blue}重点==")
        XCTAssertEqual(edit.selection, NSRange(location: 8, length: 2))
    }

    func testHighlightRecolorsWhenSelectionPartiallyOverlapsMarkers() {
        let text = "这是一段==测试文字==，用来验证高亮效果。"
        let leading = apply(.highlight(.green), text, NSRange(location: 4, length: 6))
        XCTAssertEqual(leading.text, "这是一段=={green}测试文字==，用来验证高亮效果。")
        XCTAssertEqual(leading.selection, NSRange(location: 13, length: 4))

        let trailing = apply(.highlight(.green), text, NSRange(location: 6, length: 6))
        XCTAssertEqual(trailing.text, "这是一段=={green}测试文字==，用来验证高亮效果。")
        XCTAssertEqual(trailing.selection, NSRange(location: 13, length: 4))
    }

    func testHighlightBetweenTwoHighlightsWrapsOnlySelection() {
        let text = "==A== 普通 ==B=="
        let edit = apply(.highlight(.green), text, range(of: "普通", in: text))
        XCTAssertEqual(edit.text, "==A== =={green}普通== ==B==")
    }

    func testHighlightTogglesOffSelectionIncludingMarkers() {
        let text = "=={red}重点=="
        let edit = apply(.highlight(.red), text, NSRange(location: 0, length: (text as NSString).length))
        XCTAssertEqual(edit.text, "重点")
    }

    // MARK: - 行级样式

    func testBulletAddsAndTogglesOff() {
        let added = apply(.bulletList, "第一项", NSRange(location: 0, length: 0))
        XCTAssertEqual(added.text, "- 第一项")

        let removed = apply(.bulletList, "- 第一项", NSRange(location: 0, length: 0))
        XCTAssertEqual(removed.text, "第一项")
    }

    func testBulletAppliesToAllSelectedLines() {
        let edit = apply(.bulletList, "一\n二", NSRange(location: 0, length: 3))
        XCTAssertEqual(edit.text, "- 一\n- 二")
    }

    func testOrderedListNumbersLinesAndKeepsTrailingNewline() {
        let edit = apply(.orderedList, "一\n二\n", NSRange(location: 0, length: 4))
        XCTAssertEqual(edit.text, "1. 一\n2. 二\n")
    }

    func testSwitchingListStyleRemovesOldMarker() {
        let edit = apply(.orderedList, "- 一\n- 二", NSRange(location: 0, length: 7))
        XCTAssertEqual(edit.text, "1. 一\n2. 二")
    }

    func testListKeepsIndentationForNestedItems() {
        let edit = apply(.orderedList, "  - 一", NSRange(location: 0, length: 0))
        XCTAssertEqual(edit.text, "  1. 一")
    }

    func testHeadingAddsAndTogglesOff() {
        let added = apply(.heading(2), "标题", NSRange(location: 0, length: 0))
        XCTAssertEqual(added.text, "## 标题")

        let removed = apply(.heading(2), "## 标题", NSRange(location: 0, length: 0))
        XCTAssertEqual(removed.text, "标题")
    }

    func testQuoteAddsAndTogglesOff() {
        let added = apply(.quote, "引用", NSRange(location: 0, length: 0))
        XCTAssertEqual(added.text, "> 引用")
        let removed = apply(.quote, "> 引用", NSRange(location: 0, length: 0))
        XCTAssertEqual(removed.text, "引用")
    }

    func testBlockStylesSkipFencedCode() {
        let text = "```\n代码\n```"
        let edit = apply(.bulletList, text, NSRange(location: 0, length: (text as NSString).length))
        XCTAssertEqual(edit.text, text)
    }

    func testCodeBlockWrapsSelection() {
        let edit = apply(.codeBlock, "a\nb", NSRange(location: 0, length: 3))
        XCTAssertEqual(edit.text, "```\na\nb\n```")
        XCTAssertEqual(edit.selection, NSRange(location: 4, length: 3))
    }

    func testCodeBlockUnwrapsSelection() {
        let text = "```\na\nb\n```"
        let edit = apply(.codeBlock, text, NSRange(location: 0, length: (text as NSString).length))
        XCTAssertEqual(edit.text, "a\nb")
    }

    // MARK: - 清空格式

    func testClearFormattingStripsEverything() {
        let text = "## 标题\n- **粗体** [链接](url) ==高亮==\n> 引用\n---"
        let edit = apply(.clearFormatting, text, NSRange(location: 0, length: (text as NSString).length))
        XCTAssertEqual(edit.text, "标题\n粗体 链接 高亮\n引用")
    }

    func testClearFormattingWithMixedBoldAndCode() {
        let text = "**粗体** 和 `代码`"
        XCTAssertEqual(whole(.clearFormatting, text), "粗体 和 代码")
    }

    func testClearFormattingExpandsToWholeLines() {
        let text = "a **b** c\nd"
        let edit = apply(.clearFormatting, text, range(of: "b", in: text))
        XCTAssertEqual(edit.text, "a b c\nd")
        XCTAssertEqual(edit.selection, NSRange(location: 0, length: 6))
    }

    // MARK: - 整条备注

    func testWholeNoteBoldToggles() {
        let text = "# 标题\na\n\n```\ncode\n```"
        let bolded = whole(.bold, text)
        XCTAssertEqual(bolded, "# **标题**\n**a**\n\n```\ncode\n```")
        XCTAssertEqual(whole(.bold, bolded), text)
    }

    func testWholeBoldOnSeedNoteDoesNotQuadrupleWrap() {
        let text = "## 格式演示\n==默认黄== =={red}红==\n**粗体** 和 `代码`\n- 列表\n> 引用"
        let result = whole(.bold, text)
        print("SEED WHOLE BOLD:\n" + result)
        XCTAssertFalse(result.contains("****"))
    }

    func testWholeNoteBoldTogglesOffPartiallyBoldLine() {
        let text = "**粗体** 和 `代码`"
        XCTAssertEqual(whole(.bold, text), "粗体 和 `代码`")
    }

    func testWholeNoteBoldTogglesOffMixedLines() {
        let text = "**粗体**\n普通\n**粗体** 和 `代码`"
        let bolded = whole(.bold, text)
        XCTAssertEqual(bolded, "**粗体**\n**普通**\n**粗体** 和 `代码`")
        XCTAssertEqual(whole(.bold, bolded), "粗体\n普通\n粗体 和 `代码`")
    }

    func testWholeNoteHighlightRecolorsExistingLine() {
        let text = "==重点== 普通"
        XCTAssertEqual(whole(.highlight(.red), text), "=={red}重点 普通==")
        XCTAssertEqual(whole(.highlight(.red), "=={red}重点 普通=="), "重点 普通")
    }

    func testWholeNoteHighlightColorAndToggle() {
        let text = "a\nb"
        let red = whole(.highlight(.red), text)
        XCTAssertEqual(red, "=={red}a==\n=={red}b==")
        XCTAssertEqual(whole(.highlight(.red), red), text)
        XCTAssertEqual(whole(.highlight(.blue), red), "=={blue}a==\n=={blue}b==")
    }

    func testWholeNoteCodeBlockToggles() {
        let text = "a\nb"
        let fenced = whole(.codeBlock, text)
        XCTAssertEqual(fenced, "```\na\nb\n```")
        XCTAssertEqual(whole(.codeBlock, fenced), text)
    }

    func testWholeNoteListAndHeading() {
        XCTAssertEqual(whole(.bulletList, "a\nb"), "- a\n- b")
        XCTAssertEqual(whole(.heading(1), "a\nb"), "# a\n# b")
    }

    func testWholeNoteClear() {
        XCTAssertEqual(whole(.clearFormatting, "## 标题\n- **重点**"), "标题\n重点")
    }

    // MARK: - 边界

    func testOutOfBoundsSelectionIsClamped() {
        let edit = apply(.bold, "abc", NSRange(location: 99, length: 99))
        XCTAssertEqual(edit.text, "abc**文字**")
    }

    func testTextIsNotChangedByUnknownWholeNoteLink() {
        let text = "a"
        XCTAssertEqual(whole(.link(URL(string: "https://e.co")!), text), text)
    }
}
