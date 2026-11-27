import AppKit
import XCTest
@testable import Mindscape

@MainActor
final class ContentCardLayoutTests: XCTestCase {
    private func makeBranchMap(layout: MapLayout = .mindMap) -> (MindMap, UUID, UUID, [UUID]) {
        let root = MindNode(text: "中心主题", order: 0)
        let branch = MindNode(parentID: root.id, text: "体验", order: 0, branchSide: .right)
        var kids: [MindNode] = []
        for (index, title) in ["画布", "输入", "外观"].enumerated() {
            kids.append(MindNode(parentID: branch.id, text: title, order: index))
        }
        var map = MindMap(nodes: [root, branch] + kids)
        map.layout = layout
        return (map, root.id, branch.id, kids.map(\.id))
    }

    private func nodeIndex(of id: UUID, in map: MindMap) -> Int {
        map.nodes.firstIndex(where: { $0.id == id }) ?? 0
    }

    func testLeafCardSitsRightWithShortLeader() {
        var (map, root, _, _) = makeBranchMap()
        let index = nodeIndex(of: root, in: map)
        map.nodes[index].note = "根节点的备注"
        map.nodes[index].showsContent = true

        let layout = LayoutEngine.layout(map)
        let cards = ContentCardLayout.cards(for: map, layout: layout)
        let card = try? XCTUnwrap(cards[root])
        guard let card, let frame = layout.frames[root] else { return XCTFail("missing card") }

        XCTAssertEqual(card.kind, .note)
        XCTAssertNil(card.block)
        XCTAssertEqual(card.side, .below)
        XCTAssertGreaterThan(card.rect.minY, frame.maxY)
        XCTAssertEqual(card.rect.midX, frame.midX, accuracy: 1)
        XCTAssertEqual(card.anchor.y, frame.maxY, accuracy: 0.5)
    }

    func testSummaryCardWrapsChildrenBlock() {
        var (map, _, branch, kids) = makeBranchMap()
        let index = nodeIndex(of: branch, in: map)
        map.nodes[index].note = "体验这条线只做三件事"
        map.nodes[index].showsContent = true

        let layout = LayoutEngine.layout(map)
        let cards = ContentCardLayout.cards(for: map, layout: layout)
        guard let card = cards[branch], let block = card.block else { return XCTFail("missing summary") }

        XCTAssertEqual(card.kind, .summary)
        XCTAssertEqual(card.side, .right)
        XCTAssertGreaterThan(card.rect.minX, block.maxX)
        XCTAssertEqual(card.rect.midY, block.midY, accuracy: 1)
        for kid in kids {
            guard let frame = layout.frames[kid] else { return XCTFail("kid not laid out") }
            XCTAssertTrue(block.contains(frame), "block \(block) should contain \(frame)")
        }
    }

    func testChildCardPushesParentSummaryRight() {
        var (map, _, branch, kids) = makeBranchMap()
        var index = nodeIndex(of: branch, in: map)
        map.nodes[index].note = "一整块的总结"
        map.nodes[index].showsContent = true
        let baseline = ContentCardLayout.cards(for: map, layout: LayoutEngine.layout(map))[branch]
        guard let baseline else { return XCTFail("missing baseline") }

        index = nodeIndex(of: kids[0], in: map)
        map.nodes[index].note = "画布自己的备注"
        map.nodes[index].showsContent = true
        let pushed = ContentCardLayout.cards(for: map, layout: LayoutEngine.layout(map))[branch]
        guard let pushed else { return XCTFail("missing pushed") }

        XCTAssertGreaterThan(pushed.rect.minX, baseline.rect.minX + 120)
        XCTAssertGreaterThan(pushed.block?.maxX ?? 0, baseline.block?.maxX ?? 0)
    }

    func testCollapsedNodeFallsBackToNoteCard() {
        var (map, _, branch, _) = makeBranchMap()
        let index = nodeIndex(of: branch, in: map)
        map.nodes[index].note = "折叠后只剩自己"
        map.nodes[index].showsContent = true
        map.nodes[index].collapsed = true

        let layout = LayoutEngine.layout(map)
        let cards = ContentCardLayout.cards(for: map, layout: layout)
        guard let card = cards[branch], let frame = layout.frames[branch] else { return XCTFail("missing card") }

        XCTAssertEqual(card.kind, .note)
        XCTAssertNil(card.block)
        XCTAssertGreaterThan(card.rect.minX, frame.maxX + 20, "要让开折叠数字圆")
    }

    func testEmptyNoteProducesNoCard() {
        var (map, _, branch, _) = makeBranchMap()
        let index = nodeIndex(of: branch, in: map)
        map.nodes[index].showsContent = true
        map.nodes[index].note = "   \n "
        let cards = ContentCardLayout.cards(for: map, layout: LayoutEngine.layout(map))
        XCTAssertNil(cards[branch])
    }

    func testLeftBranchMirrorsToLeft() {
        let root = MindNode(text: "中心主题", order: 0)
        var left = MindNode(parentID: root.id, text: "左侧分支", order: 0, branchSide: .left)
        left.note = "左分支的备注"
        left.showsContent = true
        var map = MindMap(nodes: [root, left])
        map.layout = .mindMap

        let layout = LayoutEngine.layout(map)
        let cards = ContentCardLayout.cards(for: map, layout: layout)
        guard let card = cards[left.id], let frame = layout.frames[left.id] else { return XCTFail("missing card") }

        XCTAssertEqual(card.side, .left)
        XCTAssertLessThan(card.rect.maxX, frame.minX)
        XCTAssertEqual(card.attach.x, card.rect.maxX, accuracy: 0.5)
    }

    func testRootCardGoesAboveInVerticalLayouts() {
        var (map, root, _, _) = makeBranchMap(layout: .orgChart)
        let index = nodeIndex(of: root, in: map)
        map.nodes[index].note = "根上的总结"
        map.nodes[index].showsContent = true

        let layout = LayoutEngine.layout(map)
        let cards = ContentCardLayout.cards(for: map, layout: layout)
        guard let card = cards[root], let frame = layout.frames[root] else { return XCTFail("missing card") }

        XCTAssertEqual(card.side, .above)
        XCTAssertLessThan(card.rect.maxY, frame.minY)
    }

    func testOrgChartSummaryCardSitsBelowChildrenBlock() {
        var (map, _, branch, kids) = makeBranchMap(layout: .orgChart)
        let index = nodeIndex(of: branch, in: map)
        map.nodes[index].note = "组织架构里的总结"
        map.nodes[index].showsContent = true

        let layout = LayoutEngine.layout(map)
        let cards = ContentCardLayout.cards(for: map, layout: layout)
        guard let card = cards[branch], let block = card.block else { return XCTFail("missing summary") }

        XCTAssertEqual(card.side, .below)
        XCTAssertGreaterThan(card.rect.minY, block.maxY)
        XCTAssertEqual(card.rect.midX, block.midX, accuracy: 1)
        for kid in kids {
            guard let frame = layout.frames[kid] else { return XCTFail("kid not laid out") }
            XCTAssertTrue(block.contains(frame))
        }
    }

    func testOrgChartLeafCardSitsBelowNode() {
        var (map, _, _, kids) = makeBranchMap(layout: .orgChart)
        let index = nodeIndex(of: kids[0], in: map)
        map.nodes[index].note = "叶子节点的备注"
        map.nodes[index].showsContent = true

        let layout = LayoutEngine.layout(map)
        let cards = ContentCardLayout.cards(for: map, layout: layout)
        guard let card = cards[kids[0]], let frame = layout.frames[kids[0]] else { return XCTFail("missing card") }

        XCTAssertEqual(card.side, .below)
        XCTAssertGreaterThan(card.rect.minY, frame.maxY)
        XCTAssertEqual(card.rect.midX, frame.midX, accuracy: 1)
    }

    func testBraceMapDoesNotStackSecondBrace() {
        var (map, _, branch, _) = makeBranchMap(layout: .braceMap)
        let index = nodeIndex(of: branch, in: map)
        map.nodes[index].note = "括号图里的总结"
        map.nodes[index].showsContent = true

        let layout = LayoutEngine.layout(map)
        let cards = ContentCardLayout.cards(for: map, layout: layout)
        guard let card = cards[branch] else { return XCTFail("missing card") }

        XCTAssertEqual(card.kind, .summary)
        XCTAssertNil(card.block, "括号图已经有一层括号了")
    }

    func testCardColorsStayInThemeFamily() {
        func luminance(_ color: NSColor) -> CGFloat {
            guard let rgb = color.usingColorSpace(.sRGB) else { return 0 }
            return 0.2126 * rgb.redComponent + 0.7152 * rgb.greenComponent + 0.0722 * rgb.blueComponent
        }
        for theme in MapTheme.all {
            let note = luminance(theme.contentCardFill)
            let summary = luminance(theme.contentSummaryFill)
            let background = luminance(theme.background)
            let border = luminance(theme.contentCardBorder)
            XCTAssertGreaterThan(abs(note - background), 0.014, "\(theme.id) 卡片要和画布分开")
            XCTAssertGreaterThan(abs(summary - note), 0.008, "\(theme.id) 总结卡要比备注卡实一点")
            XCTAssertGreaterThan(abs(border - background), 0.02, "\(theme.id) 边框要看得见")
            XCTAssertLessThan(abs(note - background), 0.2, "\(theme.id) 别太突兀")
        }
    }

    func testShowsContentSurvivesRoundTripAndLegacyDecoding() throws {
        var node = MindNode(text: "节点", note: "内容")
        node.showsContent = true
        let data = try JSONEncoder().encode(node)
        let decoded = try JSONDecoder().decode(MindNode.self, from: data)
        XCTAssertTrue(decoded.showsContent)

        let legacy = Data("{\"text\":\"旧节点\",\"note\":\"旧备注\"}".utf8)
        let old = try JSONDecoder().decode(MindNode.self, from: legacy)
        XCTAssertFalse(old.showsContent)
        XCTAssertEqual(old.note, "旧备注")
    }

    func testContentBoundsIncludesCards() {
        var (map, _, branch, _) = makeBranchMap()
        let index = nodeIndex(of: branch, in: map)
        map.nodes[index].note = "总结"
        map.nodes[index].showsContent = true

        let layout = LayoutEngine.layout(map)
        let cards = ContentCardLayout.cards(for: map, layout: layout)
        let bounds = ContentCardLayout.contentBounds(layout: layout, cards: cards)
        guard let card = cards[branch] else { return XCTFail("missing card") }
        XCTAssertTrue(bounds.contains(card.rect))
    }
}
