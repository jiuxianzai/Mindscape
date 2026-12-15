import AppKit
import XCTest
@testable import Mindscape

final class LiveMarkdownStylerTests: XCTestCase {
    private func styled(_ text: String, active: [NSRange] = []) -> NSAttributedString {
        LiveMarkdownStyler.attributedString(text, activeRanges: active, isDark: false)
    }

    private func font(_ text: NSAttributedString, at index: Int) -> NSFont {
        text.attribute(.font, at: index, effectiveRange: nil) as? NSFont ?? NSFont.systemFont(ofSize: 12.5)
    }

    func testInactiveBoldHidesMarkersAndStylesContent() {
        let text = "**粗体**"
        let result = styled(text)
        XCTAssertLessThan(font(result, at: 0).pointSize, 1)
        XCTAssertLessThan(font(result, at: 1).pointSize, 1)
        XCTAssertTrue(font(result, at: 2).fontDescriptor.symbolicTraits.contains(.bold))
    }

    func testActiveLineKeepsMarkersVisible() {
        let text = "**粗体**"
        let result = styled(text, active: [NSRange(location: 0, length: (text as NSString).length)])
        XCTAssertGreaterThan(font(result, at: 0).pointSize, 10)
        XCTAssertGreaterThan(font(result, at: 1).pointSize, 10)
    }

    func testHeadingHidesHashesAndEnlargesContent() {
        let text = "# 标题"
        let result = styled(text)
        XCTAssertLessThan(font(result, at: 0).pointSize, 1)
        XCTAssertGreaterThan(font(result, at: 2).pointSize, 15)
    }

    func testHighlightHidesSyntaxAndPaintsBackground() {
        let text = "=={red}重点=="
        let result = styled(text)
        XCTAssertLessThan(font(result, at: 0).pointSize, 1)
        let background = result.attribute(.backgroundColor, at: 7, effectiveRange: nil) as? NSColor
        XCTAssertNotNil(background)
    }

    func testInlineCodeUsesMonospacedFont() {
        let text = "前 `code` 后"
        let result = styled(text)
        XCTAssertTrue(font(result, at: 3).isFixedPitch)
        XCTAssertLessThan(font(result, at: 2).pointSize, 1)
    }

    func testFenceHidesFenceAndStylesCodeContent() {
        let text = "```\ncode\n```"
        let result = styled(text)
        XCTAssertLessThan(font(result, at: 0).pointSize, 1)
        XCTAssertTrue(font(result, at: 4).isFixedPitch)
    }

    func testQuoteRendersBlockAndItalicContent() {
        let text = "> 引用"
        let result = styled(text)
        let index = (text as NSString).range(of: "引用").location
        XCTAssertEqual(
            result.attribute(NoteMarkdown.quoteAttribute, at: index, effectiveRange: nil) as? Bool,
            true
        )
        XCTAssertNotNil(result.attribute(.obliqueness, at: index, effectiveRange: nil))
    }

    func testActiveQuoteKeepsSourceWithoutBlock() {
        let text = "> 引用"
        let full = NSRange(location: 0, length: (text as NSString).length)
        let result = styled(text, active: [full])
        XCTAssertNil(result.attribute(NoteMarkdown.quoteAttribute, at: 0, effectiveRange: nil))
        XCTAssertGreaterThan(font(result, at: 0).pointSize, 10)
    }

    func testActiveLineRendersInlineSpanAwayFromCaret() {
        let text = "前文 ==高亮== 后文"
        let full = NSRange(location: 0, length: (text as NSString).length)
        let result = LiveMarkdownStyler.attributedString(
            text,
            activeRanges: [full],
            selection: NSRange(location: 0, length: 0),
            isDark: false
        )
        let marker = (text as NSString).range(of: "==").location
        let content = (text as NSString).range(of: "高亮").location
        XCTAssertLessThan(font(result, at: marker).pointSize, 1)
        XCTAssertNotNil(result.attribute(.backgroundColor, at: content, effectiveRange: nil))
    }

    func testActiveLineRevealsInlineSpanUnderCaret() {
        let text = "前文 ==高亮== 后文"
        let full = NSRange(location: 0, length: (text as NSString).length)
        let marker = (text as NSString).range(of: "==").location
        let content = (text as NSString).range(of: "高亮").location
        let result = LiveMarkdownStyler.attributedString(
            text,
            activeRanges: [full],
            selection: NSRange(location: content, length: 0),
            isDark: false
        )
        XCTAssertGreaterThan(font(result, at: marker).pointSize, 10)
        // 源码模式下也保留高亮底色，刚上色时能立刻看出效果
        XCTAssertNotNil(result.attribute(.backgroundColor, at: content, effectiveRange: nil))
    }

    func testActiveLineSelectionKeepsHighlightBackground() {
        let text = "前文 ==高亮== 后文"
        let full = NSRange(location: 0, length: (text as NSString).length)
        let marker = (text as NSString).range(of: "==").location
        let content = (text as NSString).range(of: "高亮").location
        let result = LiveMarkdownStyler.attributedString(
            text,
            activeRanges: [full],
            selection: NSRange(location: content, length: 2),
            isDark: false
        )
        XCTAssertGreaterThan(font(result, at: marker).pointSize, 10)
        XCTAssertNotNil(result.attribute(.backgroundColor, at: content, effectiveRange: nil))
    }

    func testUnderscoreEmphasisRenders() {
        let text = "__下划线粗体__ 和 _下划线斜体_"
        let result = styled(text)
        let boldMarker = (text as NSString).range(of: "__").location
        let boldContent = (text as NSString).range(of: "下划线粗体").location
        let italicMarker = (text as NSString).range(of: "_下划线斜体_").location
        let italicContent = (text as NSString).range(of: "下划线斜体").location
        XCTAssertLessThan(font(result, at: boldMarker).pointSize, 1)
        XCTAssertTrue(font(result, at: boldContent).fontDescriptor.symbolicTraits.contains(.bold))
        XCTAssertLessThan(font(result, at: italicMarker).pointSize, 1)
        XCTAssertTrue(font(result, at: italicContent).fontDescriptor.symbolicTraits.contains(.italic))
    }

    func testNestedBoldItalicRenders() {
        let text = "**粗体里有 *斜体* 结尾**"
        let result = styled(text)
        let outer = (text as NSString).range(of: "**").location
        let inner = (text as NSString).range(of: "*斜体*").location
        let content = (text as NSString).range(of: "斜体").location
        XCTAssertLessThan(font(result, at: outer).pointSize, 1)
        XCTAssertLessThan(font(result, at: inner).pointSize, 1)
        XCTAssertTrue(font(result, at: content).fontDescriptor.symbolicTraits.contains(.bold))
        XCTAssertTrue(font(result, at: content).fontDescriptor.symbolicTraits.contains(.italic))
    }

    func testSuffixHighlightColorRenders() {
        let text = "==文字=={red}"
        let result = styled(text)
        let marker = (text as NSString).range(of: "==").location
        let content = (text as NSString).range(of: "文字").location
        let suffix = (text as NSString).range(of: "{red}").location
        XCTAssertLessThan(font(result, at: marker).pointSize, 1)
        XCTAssertNotNil(result.attribute(.backgroundColor, at: content, effectiveRange: nil))
        XCTAssertLessThan(font(result, at: suffix).pointSize, 1)
    }

    func testEscapedMarkersRemainLiteral() {
        let text = "\\*不是斜体\\*"
        let result = styled(text)
        XCTAssertLessThan(font(result, at: 0).pointSize, 1)
        XCTAssertGreaterThan(font(result, at: 1).pointSize, 10)
        let content = (text as NSString).range(of: "不是斜体").location
        XCTAssertFalse(font(result, at: content).fontDescriptor.symbolicTraits.contains(.italic))
    }

    func testActiveLineOnlyRevealsSpanUnderCaret() {
        let text = "==一== 普通 ==二=="
        let full = NSRange(location: 0, length: (text as NSString).length)
        let firstMarker = (text as NSString).range(of: "==").location
        let secondMarker = (text as NSString).range(of: "==", options: .backwards).location
        let firstContent = (text as NSString).range(of: "一").location
        let secondContent = (text as NSString).range(of: "二").location
        let plain = (text as NSString).range(of: "普通").location

        let away = LiveMarkdownStyler.attributedString(
            text,
            activeRanges: [full],
            selection: NSRange(location: plain, length: 0),
            isDark: false
        )
        XCTAssertLessThan(font(away, at: firstMarker).pointSize, 1)
        XCTAssertLessThan(font(away, at: secondMarker).pointSize, 1)
        XCTAssertNotNil(away.attribute(.backgroundColor, at: firstContent, effectiveRange: nil))
        XCTAssertNotNil(away.attribute(.backgroundColor, at: secondContent, effectiveRange: nil))

        let insideFirst = LiveMarkdownStyler.attributedString(
            text,
            activeRanges: [full],
            selection: NSRange(location: firstContent, length: 0),
            isDark: false
        )
        XCTAssertGreaterThan(font(insideFirst, at: firstMarker).pointSize, 10)
        XCTAssertLessThan(font(insideFirst, at: secondMarker).pointSize, 1)
        XCTAssertNotNil(insideFirst.attribute(.backgroundColor, at: firstContent, effectiveRange: nil))
        XCTAssertNotNil(insideFirst.attribute(.backgroundColor, at: secondContent, effectiveRange: nil))
    }

}
