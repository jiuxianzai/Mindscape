import AppKit
import SwiftUI
import XCTest
@testable import Mindscape

@MainActor
final class ImpactRegressionTests: XCTestCase {
    // MARK: - Highlight bounds

    func testHighlightRecolorsSegmentContainingSingleEquals() {
        let text = "==a=b=="
        let edit = MarkdownFormatting.apply(
            .highlight(.green),
            to: text,
            selection: NSRange(location: 2, length: 1)
        )
        XCTAssertEqual(edit.text, "=={green}a=b==")
    }

    func testHighlightRecolorsEscapedEqualsInsideSegment() {
        let text = "==a\\=b=="
        let edit = MarkdownFormatting.apply(
            .highlight(.green),
            to: text,
            selection: NSRange(location: 2, length: 1)
        )
        XCTAssertEqual(edit.text, "=={green}a\\=b==")
    }

    func testHighlightColorPrefersSuffixLikeRenderer() {
        let text = "=={green}文字=={red}"
        let edit = MarkdownFormatting.apply(
            .highlight(.red),
            to: text,
            selection: NSRange(location: 9, length: 2)
        )
        XCTAssertEqual(edit.text, "文字")
    }

    func testHighlightDoesNotTreatEscapedMarkerAsHighlight() {
        let text = "\\==文字=="
        let edit = MarkdownFormatting.apply(
            .highlight(.green),
            to: text,
            selection: NSRange(location: 3, length: 2)
        )
        XCTAssertEqual(edit.text, "\\===={green}文字====")
    }

    // MARK: - LiveMarkdownEditor

    private final class NoteModel: ObservableObject {
        @Published var text: String
        @Published var syncToken = 0
        init(_ text: String) { self.text = text }
    }

    private struct Host: View {
        @ObservedObject var model: NoteModel
        var body: some View {
            VStack {
                LiveMarkdownEditor(
                    text: Binding(
                        get: { model.text },
                        set: { model.text = $0 }
                    ),
                    focusToken: 0,
                    syncToken: model.syncToken,
                    onFocus: { _ in },
                    onFocusChange: { _ in }
                )
                .frame(width: 320, height: 180)
            }
        }
    }

    private static var retained: [Any] = []

    private func hostEditor(
        text: String,
        width: CGFloat = 320,
        height: CGFloat = 200
    ) -> (NSWindow, NSHostingView<Host>, NoteModel, NSTextView?) {
        let model = NoteModel(text)
        let controller = NSHostingController(rootView: Host(model: model))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: width, height: height),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.contentViewController = controller
        window.setContentSize(NSSize(width: width, height: height))
        window.makeKeyAndOrderFront(nil)
        for _ in 0..<4 {
            controller.view.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        }
        let textView = firstTextView(in: window.contentView!)
        Self.retained.append([window, controller, model])
        return (window, controller.view as! NSHostingView<Host>, model, textView)
    }

    private func firstTextView(in view: NSView) -> NSTextView? {
        if let textView = view as? NSTextView { return textView }
        for subview in view.subviews {
            if let found = firstTextView(in: subview) { return found }
        }
        return nil
    }

    private func attachCanvasToWindow(_ canvas: MindCanvasView) -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 700),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.contentView = canvas
        canvas.layout()
        return window
    }

    private func makeKeyEvent(_ characters: String, keyCode: UInt16, in window: NSWindow) -> NSEvent? {
        NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            characters: characters,
            charactersIgnoringModifiers: characters,
            isARepeat: false,
            keyCode: keyCode
        )
    }

    func testLiveEditorWrapsLongTextWithinSidebarWidth() {
        let long = String(repeating: "这是一段很长的备注，用来验证侧栏宽度内自动折行。", count: 12)
        let (window, _, _, maybeTextView) = hostEditor(text: long, width: 320, height: 200)
        let textView = try! XCTUnwrap(maybeTextView)
        XCTAssertGreaterThan(textView.frame.width, 100, "textView width collapsed")
        XCTAssertLessThanOrEqual(textView.frame.width, 320, "textView wider than sidebar")
        XCTAssertGreaterThan(textView.frame.height, 100, "long text did not wrap")
    }

    func testLiveEditorSyncsModelUndoWhileEditing() {
        let (window, _, model, maybeTextView) = hostEditor(text: "hello")
        let textView = try! XCTUnwrap(maybeTextView)
        window.makeFirstResponder(textView)
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        textView.setSelectedRange(NSRange(location: 5, length: 0))
        textView.insertText("!", replacementRange: NSRange(location: NSNotFound, length: 0))
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertEqual(model.text, "hello!")

        // 模拟菜单 ⌘Z：模型回退并递增撤销令牌，SwiftUI 刷新视图
        model.text = "hello"
        model.syncToken += 1
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        XCTAssertEqual(textView.string, "hello", "模型撤销后编辑框没有同步")
    }

    func testLiveEditorKeepsMarkedTextWhileStyling() {
        let (window, _, _, maybeTextView) = hostEditor(text: "hello")
        let textView = try! XCTUnwrap(maybeTextView)
        window.makeFirstResponder(textView)
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        textView.setSelectedRange(NSRange(location: 5, length: 0))
        textView.setMarkedText(
            "ni",
            selectedRange: NSRange(location: 2, length: 0),
            replacementRange: NSRange(location: NSNotFound, length: 0)
        )
        RunLoop.main.run(until: Date().addingTimeInterval(0.15))
        XCTAssertTrue(textView.hasMarkedText(), "组字被实时排版清掉了")
    }



    func testWholeNoteHighlightUnderstandsSuffixColor() {
        XCTAssertEqual(
            MarkdownFormatting.applyToWholeNote(.highlight(.red), to: "==文字=={red}"),
            "文字"
        )
        XCTAssertEqual(
            MarkdownFormatting.applyToWholeNote(.highlight(.green), to: "==a=b=="),
            "=={green}a=b=="
        )
    }

    func testUndoRedoTokenBumpsOnlyForUndoRedo() throws {
        let store = try DocumentStore(inMemory: true)
        var map = MindMap.blank(title: "t", themeID: "paper", layout: .mindMap)
        let editor = MapEditor(map: map, store: store)
        let token = editor.undoRedoToken
        _ = editor.addChild(to: map.rootID)
        XCTAssertEqual(editor.undoRedoToken, token, "普通编辑不该递增撤销令牌")
        editor.undo()
        XCTAssertEqual(editor.undoRedoToken, token + 1)
        editor.redo()
        XCTAssertEqual(editor.undoRedoToken, token + 2)
    }

    func testLongRootCardsAcrossHeadsDoNotOverlap() {
        var first = MindNode(text: "头一", order: 0)
        first.note = String(repeating: "第一棵树的根备注。", count: 20)
        first.showsContent = true
        var second = MindNode(text: "头二", order: 1)
        second.note = String(repeating: "第二棵树的根备注。", count: 20)
        second.showsContent = true
        var map = MindMap(nodes: [first, second])
        map.layout = .mindMap
        let layout = LayoutEngine.layout(map)
        let cards = ContentCardLayout.cards(for: map, layout: layout)
        guard let a = cards[first.id], let b = cards[second.id] else {
            return XCTFail("多个头部节点的根备注卡片缺失")
        }
        XCTAssertFalse(a.rect.intersects(b.rect), "两个头部节点的根卡片叠在一起")
    }


    func testLiveEditorDocumentHeightFitsContent() {
        let (window, _, _, maybeTextView) = hostEditor(text: "hello", width: 320, height: 200)
        _ = window
        guard let textView = maybeTextView, let scroll = textView.enclosingScrollView else {
            return XCTFail("missing editor")
        }
        XCTAssertLessThan(textView.frame.height, 2000, "短备注的文档高度不应是 10M")
        XCTAssertLessThan(scroll.documentView?.frame.height ?? 0, 2000, "滚动视图文档高度不应是 10M")
    }

    func testLiveEditorShortNoteIsNotScrollable() {
        let (window, _, _, maybeTextView) = hostEditor(text: "hello", width: 320, height: 200)
        _ = window
        guard let textView = maybeTextView, let scroll = textView.enclosingScrollView else {
            return XCTFail("missing editor")
        }
        let maxY = max((scroll.documentView?.frame.height ?? 0) - scroll.contentSize.height, 0)
        XCTAssertLessThan(maxY, 2, "短备注不应能在空白区域滚动")
    }


    func testTrashFocusViewClosesOnEscapeOnlyWhenEnabled() throws {
        var closeCount = 0
        let view = DialogFocusCatcher.FocusView()
        view.onEscape = { closeCount += 1 }
        view.escapeEnabled = true

        let escape = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: 0,
            context: nil,
            characters: "\u{1b}",
            charactersIgnoringModifiers: "\u{1b}",
            isARepeat: false,
            keyCode: 53
        ))
        view.keyDown(with: escape)
        XCTAssertEqual(closeCount, 1, "Esc 应该关闭浮层")

        view.escapeEnabled = false
        view.keyDown(with: escape)
        XCTAssertEqual(closeCount, 1, "确认框弹出时 Esc 不能关浮层")

        let other = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: 0,
            context: nil,
            characters: "a",
            charactersIgnoringModifiers: "a",
            isARepeat: false,
            keyCode: 0
        ))
        view.escapeEnabled = true
        view.keyDown(with: other)
        XCTAssertEqual(closeCount, 1, "其它按键应该被吞掉")
    }

    // MARK: - Canvas IME

    func testCanvasModelUpdateDuringMarkedTextKeepsComposition() throws {
        let store = try DocumentStore(inMemory: true)
        var map = MindMap.blank(title: "t", themeID: "paper", layout: .logicRight)
        let child = MindNode(parentID: map.rootID, text: "abc", order: 0)
        map.nodes.append(child)
        let editor = MapEditor(map: map, store: store)
        let canvas = MindCanvasView(frame: NSRect(x: 0, y: 0, width: 900, height: 640))
        canvas.attach(editor: editor, theme: MapTheme.byID("paper"))
        _ = attachCanvasToWindow(canvas)
        canvas.beginEditing(child.id)
        let textView = try XCTUnwrap(canvas.subviews.compactMap { $0 as? NSTextView }.last)
        textView.setSelectedRange(NSRange(location: 3, length: 0))
        textView.setMarkedText(
            "ni",
            selectedRange: NSRange(location: 2, length: 0),
            replacementRange: NSRange(location: NSNotFound, length: 0)
        )
        // 模型被外部改动（例如撤销）后刷新画布，不能清掉组字
        editor.setText("changed", for: child.id)
        canvas.attach(editor: editor, theme: MapTheme.byID("paper"))
        XCTAssertTrue(textView.hasMarkedText(), "组字被模型回写清掉了")
        canvas.commitEditing()
    }

    func testFirstKeyIsPostedOnceAndInsertedOnce() throws {
        let store = try DocumentStore(inMemory: true)
        let map = MapTemplate.project.makeMap(themeID: "paper", layout: .mindMap)
        let editor = MapEditor(map: map, store: store)
        let canvas = MindCanvasView(frame: NSRect(x: 0, y: 0, width: 900, height: 700))
        canvas.attach(editor: editor, theme: MapTheme.byID("paper"))
        let window = attachCanvasToWindow(canvas)
        let branch = try XCTUnwrap(editor.map.nodes.first(where: { $0.text == "里程碑" }))
        editor.select(branch.id)

        let event = try XCTUnwrap(makeKeyEvent("a", keyCode: 0, in: window))
        canvas.keyDown(with: event)
        let textView = try XCTUnwrap(canvas.subviews.compactMap { $0 as? NSTextView }.last)
        XCTAssertEqual(textView.string, branch.text, "首键在派发前就写进了输入框")

        let posted = NSApp.nextEvent(
            matching: .keyDown,
            until: Date().addingTimeInterval(0.05),
            inMode: .default,
            dequeue: true
        )
        XCTAssertNotNil(posted, "首键没有放回事件队列")
        if let posted { window.sendEvent(posted) }
        XCTAssertEqual(textView.string, "a", "首键被处理了不止一次")
        let extra = NSApp.nextEvent(
            matching: .keyDown,
            until: Date().addingTimeInterval(0.02),
            inMode: .default,
            dequeue: true
        )
        XCTAssertNil(extra, "事件队列里残留了重复按键")
        canvas.commitEditing()
    }

    // MARK: - Card layout

    func testReservedHeightMatchesActualCardHeight() {
        for style in [MapLayout.mindMap, .logicRight, .logicLeft, .braceMap] {
            let root = MindNode(text: "中心", order: 0)
            var branch = MindNode(parentID: root.id, text: "分支", order: 0, branchSide: .right)
            branch.note = String(repeating: "这是一段很长的备注，用来验证卡片预留高度。", count: 6)
            branch.showsContent = true
            var child = MindNode(parentID: branch.id, text: "子节点", order: 0)
            child.note = "子节点备注\n- 列表\n> 引用"
            child.showsContent = true
            var sibling = MindNode(parentID: root.id, text: "兄弟", order: 1, branchSide: .right)
            sibling.note = "短备注"
            sibling.showsContent = true
            var map = MindMap(nodes: [root, branch, child, sibling])
            map.layout = style
            let layout = LayoutEngine.layout(map)
            let cards = ContentCardLayout.cards(for: map, layout: layout)
            for node in map.nodes where node.showsContent && node.parentID != nil {
                guard let card = cards[node.id] else {
                    XCTFail("\(style.rawValue) 缺少卡片 \(node.text)")
                    continue
                }
                let level = min(layout.depths[node.id] ?? 0, 2)
                let reserved = ContentCardLayout.reservedHeight(for: node.note, level: level)
                XCTAssertEqual(card.rect.height, reserved ?? -1, accuracy: 0.5, "\(style.rawValue) \(node.text)")
            }
        }
    }

    func testLongCardsDoNotOverlapInAllHorizontalLayouts() {
        for style in [MapLayout.mindMap, .logicRight, .logicLeft, .braceMap] {
            let root = MindNode(text: "中心", order: 0)
            var first = MindNode(parentID: root.id, text: "第一", order: 0, branchSide: .right)
            first.note = String(repeating: "第一张很长的备注。", count: 20)
            first.showsContent = true
            var second = MindNode(parentID: root.id, text: "第二", order: 1, branchSide: .right)
            second.note = String(repeating: "第二张很长的备注。", count: 20)
            second.showsContent = true
            var map = MindMap(nodes: [root, first, second])
            map.layout = style
            let layout = LayoutEngine.layout(map)
            let cards = ContentCardLayout.cards(for: map, layout: layout)
            guard let a = cards[first.id], let b = cards[second.id] else {
                XCTFail("\(style.rawValue) 缺少卡片")
                continue
            }
            XCTAssertFalse(a.rect.intersects(b.rect), "\(style.rawValue) 卡片重叠")
        }
    }

    // MARK: - Export

    func testLongMarkdownCardExportsInEveryLayout() throws {
        for style in MapLayout.allCases {
            var node = MindNode(text: "中心主题", order: 0)
            node.note = (1...20).map { "第\($0)行 **粗体** ==高亮==" }.joined(separator: "\n")
            node.showsContent = true
            var map = MindMap(nodes: [node])
            map.layout = style
            let layout = LayoutEngine.layout(map)
            let png = try ExportService.makeData(map: map, layout: layout, format: .png, scale: 1)
            XCTAssertGreaterThan(png.count, 1000, "\(style.rawValue) 导出为空")
        }
    }
}
