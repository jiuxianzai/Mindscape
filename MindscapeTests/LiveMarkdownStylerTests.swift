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
        XCTAssertNil(result.attribute(.backgroundColor, at: content, effectiveRange: nil))
    }

}
