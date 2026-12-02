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

    private func makeEditor() throws -> (MapEditor, DocumentStore) {
        let store = try DocumentStore(inMemory: true)
        let map = MapTemplate.project.makeMap(themeID: "paper", layout: .mindMap)
        return (MapEditor(map: map, store: store), store)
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
            XCTAssertFalse(card.rect.intersects(frame))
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

    /// 括号图的总结卡和自由布局一个样：摆在整块右侧、自带大括号，不再只挂一根引线。
    func testBraceMapSummaryCardFollowsFreeLayout() {
        var (map, _, branch, kids) = makeBranchMap(layout: .braceMap)
        let index = nodeIndex(of: branch, in: map)
        map.nodes[index].note = "括号图里的总结"
        map.nodes[index].showsContent = true

        let layout = LayoutEngine.layout(map)
        let cards = ContentCardLayout.cards(for: map, layout: layout)
        guard let card = cards[branch], let block = card.block else { return XCTFail("missing summary") }

        XCTAssertEqual(card.kind, .summary)
        XCTAssertEqual(card.side, .right)
        XCTAssertTrue(card.drawsBrace, "总结卡要自己带括号")
        XCTAssertEqual(card.rect.midY, block.midY, accuracy: 1)
        let offset = ContentCardLayout.braceGap + ContentCardLayout.braceWidth(span: block.height) + 2
        XCTAssertEqual(card.rect.minX - block.maxX, offset, accuracy: 0.5, "和自由布局一样留出括号的宽度")
        for kid in kids {
            guard let frame = layout.frames[kid] else { return XCTFail("kid not laid out") }
            XCTAssertTrue(block.contains(frame))
            XCTAssertFalse(card.rect.intersects(frame))
        }
    }

    /// 不管哪种布局，总结卡都得是「一块内容 + 一层括号」的形状。
    func testEveryLayoutSummaryCardDrawsItsOwnBrace() {
        for layout in MapLayout.allCases where layout != .free {
            var (map, _, branch, _) = makeBranchMap(layout: layout)
            let index = nodeIndex(of: branch, in: map)
            map.nodes[index].note = "总结"
            map.nodes[index].showsContent = true

            let cards = ContentCardLayout.cards(for: map, layout: LayoutEngine.layout(map))
            guard let card = cards[branch] else { return XCTFail("\(layout.rawValue) 缺总结卡") }
            XCTAssertEqual(card.kind, .summary, layout.rawValue)
            XCTAssertTrue(card.drawsBrace, "\(layout.rawValue) 的总结卡要带括号")
        }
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

    // MARK: - 边界与回归

    func testNoCardsLeavesLayoutBoundsUntouched() {
        let (map, _, _, _) = makeBranchMap()
        let layout = LayoutEngine.layout(map)
        let cards = ContentCardLayout.cards(for: map, layout: layout)
        XCTAssertTrue(cards.isEmpty)
        XCTAssertEqual(ContentCardLayout.contentBounds(layout: layout, cards: cards), layout.bounds)
    }

    func testMultipleHeadsEachGetACard() {
        let first = MindNode(text: "第一个头部", order: 0)
        let second = MindNode(text: "第二个头部", order: 1)
        var left = MindNode(parentID: first.id, text: "A", order: 0)
        left.note = "第一棵树的备注"
        left.showsContent = true
        var right = MindNode(parentID: second.id, text: "B", order: 0)
        right.note = "第二棵树的备注"
        right.showsContent = true
        let map = MindMap(nodes: [first, second, left, right])

        let layout = LayoutEngine.layout(map)
        let cards = ContentCardLayout.cards(for: map, layout: layout)
        XCTAssertNotNil(cards[left.id])
        XCTAssertNotNil(cards[right.id])
        if let card = cards[left.id], let other = layout.frames[right.id] {
            XCTAssertFalse(card.rect.intersects(other))
        }
    }

    func testDeepSubtreeSummarySitsBelowDeepestNode() {
        let root = MindNode(text: "根", order: 0)
        var a = MindNode(parentID: root.id, text: "一级", order: 0)
        let b = MindNode(parentID: a.id, text: "二级", order: 0)
        let c = MindNode(parentID: b.id, text: "三级", order: 0)
        a.note = "整棵子树的总结"
        a.showsContent = true
        var map = MindMap(nodes: [root, a, b, c])
        map.layout = .orgChart

        let layout = LayoutEngine.layout(map)
        let cards = ContentCardLayout.cards(for: map, layout: layout)
        guard let card = cards[a.id], let deepest = layout.frames[c.id] else { return XCTFail("missing") }

        XCTAssertGreaterThan(card.rect.minY, deepest.maxY)
        XCTAssertEqual(card.rect.midX, card.block?.midX ?? -1, accuracy: 1)
        for (id, frame) in layout.frames {
            XCTAssertFalse(card.rect.intersects(frame), "总结卡不能压到节点 \(id)")
        }
    }

    func testFreeLayoutStillPlacesCard() {
        var root = MindNode(text: "根", order: 0)
        root.position = CGPoint(x: 0, y: 0)
        var child = MindNode(parentID: root.id, text: "子", order: 0)
        child.position = CGPoint(x: 300, y: 80)
        child.note = "自由布局的备注"
        child.showsContent = true
        var map = MindMap(nodes: [root, child])
        map.layout = .free

        let layout = LayoutEngine.layout(map)
        let cards = ContentCardLayout.cards(for: map, layout: layout)
        guard let card = cards[child.id], let frame = layout.frames[child.id] else { return XCTFail("missing card") }
        XCTAssertGreaterThan(card.rect.minX, frame.maxX)
    }

    func testTallCardsPushSiblingNodesApartWithoutBendingLeaders() {
        let root = MindNode(text: "学习", order: 0)
        var reading = MindNode(parentID: root.id, text: "阅读", order: 0, branchSide: .right)
        reading.note = String(repeating: "123123123123123123123123", count: 12)
        reading.showsContent = true
        var course = MindNode(parentID: root.id, text: "课程", order: 1, branchSide: .right)
        course.note = String(repeating: "XYZCZX", count: 40)
        course.showsContent = true
        var map = MindMap(nodes: [root, reading, course])
        map.layout = .mindMap

        let layout = LayoutEngine.layout(map)
        let cards = ContentCardLayout.cards(for: map, layout: layout)
        guard let readingFrame = layout.frames[reading.id],
              let courseFrame = layout.frames[course.id],
              let readingCard = cards[reading.id],
              let courseCard = cards[course.id] else { return XCTFail("missing card or frame") }

        XCTAssertLessThan(readingCard.rect.maxY + 8, courseCard.rect.minY, "上下两张卡片不能叠在一起")
        XCTAssertEqual(readingCard.rect.midY, readingFrame.midY, accuracy: 0.5, "高卡片不该被上下挪")
        XCTAssertEqual(courseCard.rect.midY, courseFrame.midY, accuracy: 0.5, "高卡片不该被上下挪")
        XCTAssertEqual(readingCard.anchor.y, readingCard.attach.y, accuracy: 0.5, "引线应该是水平的")
        XCTAssertEqual(courseCard.anchor.y, courseCard.attach.y, accuracy: 0.5, "引线应该是水平的")
    }

    func testLongNoteIsTruncatedToMaxLines() {
        let long = String(repeating: "这是一段很长的备注，用来验证卡片最多八行。", count: 40)
        let layout = ContentCardLayout.textLayout(for: long, width: 200)
        XCTAssertTrue(layout.truncated)
        XCTAssertTrue(layout.display.hasSuffix("…"))
        XCTAssertLessThan(layout.display.count, long.count)
    }

    func testToggleIsUndoable() throws {
        let (editor, _) = try makeEditor()
        let root = editor.map.rootID
        guard let child = editor.addChild(to: root) else { return XCTFail("no child") }
        editor.setNote("备注", for: child)
        editor.setShowsContent(true, for: child)
        XCTAssertEqual(editor.map.node(child)?.showsContent, true)

        editor.undo()
        XCTAssertEqual(editor.map.node(child)?.showsContent, false)
        editor.redo()
        XCTAssertEqual(editor.map.node(child)?.showsContent, true)
    }

    func testDuplicateKeepsContentCardFlag() throws {
        let (editor, _) = try makeEditor()
        let root = editor.map.rootID
        guard let child = editor.addChild(to: root) else { return XCTFail("no child") }
        editor.setNote("备注", for: child)
        editor.setShowsContent(true, for: child)
        editor.select(child)
        editor.duplicateSelection()

        let copies = editor.map.nodes.filter { $0.id != child && $0.note == "备注" }
        XCTAssertEqual(copies.count, 1)
        XCTAssertEqual(copies.first?.showsContent, true)
    }

    func testClearingNoteHidesCardButKeepsFlag() throws {
        let (editor, _) = try makeEditor()
        let root = editor.map.rootID
        guard let child = editor.addChild(to: root) else { return XCTFail("no child") }
        editor.setNote("备注", for: child)
        editor.setShowsContent(true, for: child)

        editor.setNote("", for: child)
        let layout = LayoutEngine.layout(editor.map)
        let cards = ContentCardLayout.cards(for: editor.map, layout: layout)
        XCTAssertNil(cards[child])
        XCTAssertEqual(editor.map.node(child)?.showsContent, true, "清空备注不偷偷改开关状态")
    }

    func testEncodingSkipsFalseFlag() throws {
        let node = MindNode(text: "节点", note: "备注")
        let json = String(data: try JSONEncoder().encode(node), encoding: .utf8) ?? ""
        XCTAssertFalse(json.contains("showsContent"), "没用卡片的导图 JSON 不应该变大")

        var shown = node
        shown.showsContent = true
        let shownJSON = String(data: try JSONEncoder().encode(shown), encoding: .utf8) ?? ""
        XCTAssertTrue(shownJSON.contains("showsContent"))
    }

    func testLogicLeftMirrorsCardToLeft() {
        var (map, _, branch, _) = makeBranchMap(layout: .logicLeft)
        let index = nodeIndex(of: branch, in: map)
        map.nodes[index].note = "逻辑图左的总结"
        map.nodes[index].showsContent = true

        let layout = LayoutEngine.layout(map)
        let cards = ContentCardLayout.cards(for: map, layout: layout)
        guard let card = cards[branch], let block = card.block else { return XCTFail("missing summary") }

        XCTAssertEqual(card.side, .left)
        XCTAssertLessThan(card.rect.maxX, block.minX)
    }

    func testTimelineSummarySitsBelowBlock() {
        var (map, _, branch, _) = makeBranchMap(layout: .timeline)
        let index = nodeIndex(of: branch, in: map)
        map.nodes[index].note = "时间轴的总结"
        map.nodes[index].showsContent = true

        let layout = LayoutEngine.layout(map)
        let cards = ContentCardLayout.cards(for: map, layout: layout)
        guard let card = cards[branch], let block = card.block else { return XCTFail("missing summary") }

        XCTAssertEqual(card.side, .below)
        XCTAssertGreaterThan(card.rect.minY, block.maxY)
    }

    func testCardLayoutScalesToLargeMap() {
        var nodes: [MindNode] = []
        let root = MindNode(text: "根", order: 0)
        nodes.append(root)
        for index in 0..<120 {
            var branch = MindNode(parentID: root.id, text: "分支 \(index)", order: index)
            branch.note = "分支 \(index) 的总结"
            branch.showsContent = index % 3 == 0
            nodes.append(branch)
            for childIndex in 0..<4 {
                var leaf = MindNode(parentID: branch.id, text: "叶 \(index)-\(childIndex)", order: childIndex)
                if childIndex == 0 && index % 4 == 0 {
                    leaf.note = "叶子的备注"
                    leaf.showsContent = true
                }
                nodes.append(leaf)
            }
        }
        let map = MindMap(nodes: nodes)
        let layout = LayoutEngine.layout(map)

        let start = CFAbsoluteTimeGetCurrent()
        var cards: [UUID: ContentCard] = [:]
        for _ in 0..<5 {
            cards = ContentCardLayout.cards(for: map, layout: layout)
        }
        let elapsed = CFAbsoluteTimeGetCurrent() - start
        print("card layout on \(nodes.count) nodes:", elapsed / 5 * 1000, "ms; cards", cards.count)
        XCTAssertFalse(cards.isEmpty)
        // 之前 children(of:) 在逐节点循环里全表过滤 + 排序，是 O(n² log n)：
        // 601 节点 56ms，2000 节点就会卡住主线程。现在建一次索引，2~3ms。
        XCTAssertLessThan(elapsed / 5, 0.03, "600+ 节点的一次排布要控制在 30ms 内")
    }


    // MARK: - 性能 / 内存

    private func residentMemoryBytes() -> Int {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? Int(info.resident_size) : 0
    }

    func testLongNoteMeasurementIsFast() {
        let huge = String(repeating: "超长备注。", count: 10_000)
        let start = CFAbsoluteTimeGetCurrent()
        for _ in 0..<20 {
            _ = ContentCardLayout.textLayout(for: huge, width: 200)
        }
        let perCall = (CFAbsoluteTimeGetCurrent() - start) / 20
        print("long note textLayout:", perCall * 1000, "ms")
        XCTAssertLessThan(perCall, 0.02, "十万字备注的单次测量要在 20ms 内")
    }

    func testRenderFrameBudget() {
        var nodes: [MindNode] = []
        let root = MindNode(text: "根", order: 0)
        nodes.append(root)
        for i in 0..<10 {
            var branch = MindNode(parentID: root.id, text: "分支 \(i)", order: i)
            if i % 2 == 0 {
                branch.note = "分支 \(i) 的总结"
                branch.showsContent = true
            }
            nodes.append(branch)
            for j in 0..<20 {
                var leaf = MindNode(parentID: branch.id, text: "叶 \(i)-\(j)", order: j)
                if j % 3 == 0 {
                    leaf.note = "叶子 \(i)-\(j) 的备注"
                    leaf.showsContent = true
                }
                nodes.append(leaf)
            }
        }
        let map = MindMap(nodes: nodes)
        let layout = LayoutEngine.layout(map)
        let cards = ContentCardLayout.cards(for: map, layout: layout)
        let theme = MapTheme.byID("paper")
        let size = CGSize(width: 1400, height: 900)
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ), let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return XCTFail("bitmap") }

        let selection = RenderSelection(
            contentCards: Array(cards.values),
            cardFrames: cards.mapValues(\.rect),
            cardAlphas: cards.mapValues { _ in 1 }
        )
        let viewport = CGRect(x: 0, y: 0, width: size.width, height: size.height)

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx
        MapRenderer.draw(map: map, layout: layout, theme: theme, selection: selection, visibleRect: viewport, in: ctx.cgContext)

        var total: Double = 0
        let frames = 12
        for _ in 0..<frames {
            let start = CFAbsoluteTimeGetCurrent()
            MapRenderer.draw(map: map, layout: layout, theme: theme, selection: selection, visibleRect: viewport, in: ctx.cgContext)
            total += CFAbsoluteTimeGetCurrent() - start
        }
        NSGraphicsContext.restoreGraphicsState()

        let average = total / Double(frames)
        print("render frame:", average * 1000, "ms; nodes", nodes.count, "cards", cards.count)
        XCTAssertLessThan(average, 0.016, "一帧要压进 16ms（60fps）")
    }

    func testRepeatedTogglesKeepMemoryFlat() {
        guard let (editor, _) = try? makeEditor(), let child = editor.addChild(to: editor.map.rootID) else {
            return XCTFail("editor")
        }
        editor.setNote(String(repeating: "备注内容", count: 120), for: child)
        editor.setShowsContent(true, for: child)

        let before = residentMemoryBytes()
        for i in 0..<300 {
            editor.setShowsContent(i % 2 == 0, for: child)
            _ = ContentCardLayout.cards(for: editor.map, layout: LayoutEngine.layout(editor.map))
        }
        let after = residentMemoryBytes()
        let growth = Double(after - before) / 1024 / 1024
        print("toggle memory growth:", growth, "MB")
        XCTAssertLessThan(growth, 30, "300 次开关笔记卡片，常驻内存不应明显增长")
    }


    /// 卡片排布必须始终是整图布局的零头。这个比例跟机器无关，
    /// 能挡住「卡片又变成瓶颈」的回归（曾经是 56ms 的 O(n²)）。
    func testCardLayoutStaysCheapRelativeToMapLayout() {
        for branches in [10, 20, 40] {
            var nodes: [MindNode] = []
            let root = MindNode(text: "根", order: 0)
            nodes.append(root)
            for i in 0..<branches {
                var branch = MindNode(parentID: root.id, text: "分支 \(i)", order: i)
                branch.note = "分支 \(i) 的总结"
                branch.showsContent = i % 3 == 0
                nodes.append(branch)
                for j in 0..<20 {
                    var leaf = MindNode(parentID: branch.id, text: "叶 \(i)-\(j)", order: j)
                    if j % 9 == 0 {
                        leaf.note = "叶子备注"
                        leaf.showsContent = true
                    }
                    nodes.append(leaf)
                }
            }
            let map = MindMap(nodes: nodes)
            let layout = LayoutEngine.layout(map)

            var layoutTotal: Double = 0
            var cardTotal: Double = 0
            let rounds = 5
            for _ in 0..<rounds {
                let t0 = CFAbsoluteTimeGetCurrent()
                _ = LayoutEngine.layout(map)
                layoutTotal += CFAbsoluteTimeGetCurrent() - t0
                let l = LayoutEngine.layout(map)
                let t1 = CFAbsoluteTimeGetCurrent()
                _ = ContentCardLayout.cards(for: map, layout: l)
                cardTotal += CFAbsoluteTimeGetCurrent() - t1
            }
            let layoutAverage = layoutTotal / Double(rounds)
            let cardAverage = cardTotal / Double(rounds)
            print("nodes \(nodes.count): layout \(layoutAverage * 1000)ms, cards \(cardAverage * 1000)ms")
            XCTAssertLessThanOrEqual(
                cardAverage, layoutAverage * 0.6,
                "\(nodes.count) 个节点时卡片排布不该超过整图布局的 60%"
            )
        }
    }

    func testQuoteCardsExportInEveryTheme() throws {
        for theme in MapTheme.all {
            var node = MindNode(text: "中心主题", order: 0)
            node.note = "# 标题\n> 引用文字\n> 第二行引用\n普通正文"
            node.showsContent = true
            var map = MindMap(nodes: [node])
            map.layout = .mindMap
            map.themeID = theme.id
            let layout = LayoutEngine.layout(map)
            let png = try ExportService.makeData(map: map, layout: layout, format: .png, scale: 1)
            XCTAssertGreaterThan(png.count, 1000, "主题 \(theme.id) 引用卡片导出为空")
            let pdf = try ExportService.makeData(map: map, layout: layout, format: .pdf)
            XCTAssertGreaterThan(pdf.count, 1000, "主题 \(theme.id) 引用卡片 PDF 为空")
        }
    }

    func testLongCardCanScrollBeyondViewport() {
        let note = (1...20).map { "第\($0)行" }.joined(separator: "\n")
        let width = ContentCardLayout.width(forLevel: 2) - ContentCardLayout.textInsetX * 2
        let text = ContentCardLayout.textLayout(for: note, width: width)
        let cardHeight = ContentCardLayout.cardHeight(for: text)
        let viewport = ContentCardLayout.textViewportHeight(
            for: CGRect(x: 0, y: 0, width: ContentCardLayout.width(forLevel: 2), height: cardHeight)
        )
        let contentHeight = ContentCardLayout.fullTextHeight(for: note, width: width, theme: .all[0])
        XCTAssertGreaterThan(contentHeight, viewport)
    }

    func testShortCardDoesNotOverflowViewport() {
        let note = "一行短备注"
        let width = ContentCardLayout.width(forLevel: 2) - ContentCardLayout.textInsetX * 2
        let text = ContentCardLayout.textLayout(for: note, width: width)
        let cardHeight = ContentCardLayout.cardHeight(for: text)
        let viewport = ContentCardLayout.textViewportHeight(
            for: CGRect(x: 0, y: 0, width: ContentCardLayout.width(forLevel: 2), height: cardHeight)
        )
        let contentHeight = ContentCardLayout.fullTextHeight(for: note, width: width, theme: .all[0])
        XCTAssertLessThanOrEqual(contentHeight, viewport)
    }

}
