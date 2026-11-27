import AppKit
import CoreGraphics

/// 画布上的「节点内容卡片」。
///
/// 只负责几何：卡片放在哪、括号罩住哪一块、引线从哪连到哪。
/// 绘制在 `MapRenderer`，动画在 `MindCanvasView`。
struct ContentCard: Equatable {
    enum Kind: Equatable {
        /// 叶子节点 / 折叠节点：一张小卡片，短线连到节点。
        case note
        /// 有子节点的节点：总结卡片，大括号罩住整块子节点。
        case summary
    }

    enum Side: Equatable {
        case right
        case left
        case below
        case above
    }

    let nodeID: UUID
    let kind: Kind
    let side: Side
    /// 卡片矩形（世界坐标）
    let rect: CGRect
    /// 总结卡：大括号要罩住的子节点块；nil 表示只用一根短线连过去
    let block: CGRect?
    /// 引线起点（节点边 / 子节点块边）
    let anchor: CGPoint
    /// 引线终点（卡片边）
    let attach: CGPoint

    var textWidth: CGFloat { rect.width - ContentCardLayout.textInsetX * 2 }
    var isSummary: Bool { kind == .summary }
    var drawsBrace: Bool { kind == .summary && block != nil }
}

enum ContentCardLayout {
    // 尺寸
    static let textInsetX: CGFloat = 14
    static let topInset: CGFloat = 11
    static let bottomInset: CGFloat = 12
    static let tagHeight: CGFloat = 13
    static let tagGap: CGFloat = 4
    static let cornerRadius: CGFloat = 14
    static let maxLines = 8

    // 间距
    static let sideGap: CGFloat = 18
    /// 折叠节点右侧有「藏了多少个」的数字圆，卡片要让开它
    static let collapsedGap: CGFloat = 44
    static let braceGap: CGFloat = 10
    static let rootGap: CGFloat = 18

    static let fontSize: CGFloat = 12
    static let lineSpacing: CGFloat = 4.5
    static let minHeight: CGFloat = 46
    static let minWidth: CGFloat = 148

    // MARK: - 尺寸

    static func width(forLevel level: Int) -> CGFloat {
        switch level {
        case 0: return 300
        case 1: return 260
        default: return 236
        }
    }

    /// 括号宽度跟着跨度走：太窄像一根竖杠，太宽又抢戏。
    static func braceWidth(span: CGFloat) -> CGFloat {
        min(max(span * 0.085, 16), 22)
    }

    static func cardHeight(for text: TextLayout) -> CGFloat {
        max(ceil(tagHeight + tagGap + text.height + topInset + bottomInset), minHeight)
    }

    /// 内容短就别撑满整条最大宽度，卡片会更好看。
    static func cardWidth(for note: String, level: Int) -> CGFloat {
        let source = bounded(note)
        let key = WidthKey(text: source, level: level)
        if let cached = widthCache[key] { return cached }

        let maxWidth = width(forLevel: level)
        let attributes: [NSAttributedString.Key: Any] = [.font: bodyFont]
        let single = (source as NSString).boundingRect(
            with: CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: attributes
        ).width
        let width = min(max(ceil(single) + textInsetX * 2, minWidth), maxWidth)
        if widthCache.count > 400 { widthCache.removeAll(keepingCapacity: true) }
        widthCache[key] = width
        return width
    }

    static var bodyFont: NSFont {
        NSFont.systemFont(ofSize: fontSize)
    }

    // MARK: - 文本

    struct TextLayout {
        /// 真正要画出来的文字（超长时已经截好并补了省略号）
        let display: String
        let height: CGFloat
        let truncated: Bool
    }

    /// 卡片最多显示 8 行，正文再长也用不上；先截到 600 字再测量/缓存，
    /// 免得十万字的备注每次按键都做一次整段文本排版（会直接把主线程卡住）。
    static let maxMeasuredCharacters = 600

    private static func bounded(_ note: String) -> String {
        guard note.count > maxMeasuredCharacters else { return note }
        return String(note.prefix(maxMeasuredCharacters)) + "…"
    }

    private struct WidthKey: Hashable {
        let text: String
        let level: Int
    }

    private struct TextKey: Hashable {
        let text: String
        let width: Int
    }

    /// 单行自然宽度要量一次整段文字，比文字排版还贵；按「文本 + 层级」缓存，
    /// 601 个节点 / 70 张卡的排布从 56ms 降到个位数毫秒。
    private static var widthCache: [WidthKey: CGFloat] = [:]

    private static var textCache: [TextKey: TextLayout] = [:]

    private static var paragraphStyle: NSParagraphStyle {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = lineSpacing
        paragraph.lineBreakMode = .byWordWrapping
        return paragraph
    }

    private static func measure(_ string: String, width: CGFloat) -> CGFloat {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: bodyFont,
            .paragraphStyle: paragraphStyle
        ]
        return ceil((string as NSString).boundingRect(
            with: CGSize(width: max(width, 24), height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: attributes
        ).height)
    }

    static func textLayout(for note: String, width: CGFloat) -> TextLayout {
        let source = bounded(note)
        let key = TextKey(text: source, width: Int((width * 2).rounded()))
        if let cached = textCache[key] { return cached }

        let full = measure(source, width: width)
        let lineHeight = bodyFont.ascender - bodyFont.descender + bodyFont.leading + lineSpacing
        let maxHeight = ceil(lineHeight * CGFloat(maxLines))

        var result = TextLayout(display: source, height: full, truncated: source.count < note.count)
        if full > maxHeight + 0.5 {
            let display = truncated(source, width: width, maxHeight: maxHeight)
            result = TextLayout(display: display, height: measure(display, width: width), truncated: true)
        }

        if textCache.count > 400 {
            textCache.removeAll(keepingCapacity: true)
        }
        textCache[key] = result
        return result
    }

    static func displayText(for note: String, width: CGFloat) -> String {
        textLayout(for: note, width: width).display
    }

    /// 找出最后一条能完整放下的行，从那里截断并补省略号。
    private static func truncated(_ note: String, width: CGFloat, maxHeight: CGFloat) -> String {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: bodyFont,
            .paragraphStyle: paragraphStyle
        ]
        let storage = NSTextStorage(string: note, attributes: attributes)
        let manager = NSLayoutManager()
        storage.addLayoutManager(manager)
        let container = NSTextContainer(size: CGSize(width: max(width, 24), height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        manager.addTextContainer(container)
        manager.ensureLayout(for: container)

        var lastGlyph = 0
        manager.enumerateLineFragments(
            forGlyphRange: manager.glyphRange(for: container)
        ) { rect, _, _, lineGlyphRange, _ in
            if rect.maxY <= maxHeight + 0.5 {
                lastGlyph = lineGlyphRange.location + lineGlyphRange.length
            }
        }

        let glyphRange = NSRange(location: 0, length: max(lastGlyph, 1))
        let charRange = manager.characterRange(forGlyphRange: glyphRange, actualGlyphRange: nil)
        let ns = note as NSString
        var cut = min(charRange.location + charRange.length, ns.length)
        while cut > 0 {
            let head = ns.substring(to: cut)
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "，,。.、；;：:"))
            let candidate = head + "…"
            if measure(candidate, width: width) <= maxHeight { return candidate }
            cut = max(cut - 1, 0)
        }
        return "…"
    }

    // MARK: - 排布

    /// 自底向上算卡片：子节点先占位，父节点的括号和总结再往外让。
    /// `layout.frames` 里没有的节点（折叠起来的子树）不参与，卡片随分支一起消失。
    static func cards(for map: MindMap, layout: LayoutResult) -> [UUID: ContentCard] {
        var cards: [UUID: ContentCard] = [:]
        guard !map.nodes.isEmpty, !layout.frames.isEmpty else { return cards }

        var byID: [UUID: MindNode] = [:]
        byID.reserveCapacity(map.nodes.count)
        var orderByParent: [UUID: [(order: Int, id: UUID)]] = [:]
        for node in map.nodes {
            byID[node.id] = node
            if let parent = node.parentID {
                orderByParent[parent, default: []].append((node.order, node.id))
            }
        }
        // children(of:) 每次都会全表过滤 + 排序；这里建一次索引，
        // 601 个节点的排布从 ~54ms 降到几毫秒。
        for key in orderByParent.keys {
            orderByParent[key]?.sort { $0.order < $1.order }
        }

        // 每个节点「整块」的范围：自己的框 + 所有子孙的框 + 子孙的卡片
        var extents: [UUID: CGRect] = [:]
        var occupied: [CGRect] = []

        for id in layout.drawOrder.reversed() {
            guard let node = byID[id], let frame = layout.frames[id] else { continue }

            var block: CGRect = .null
            var extent = frame
            let children = (orderByParent[id] ?? []).map(\.id).filter { layout.frames[$0] != nil }
            for child in children {
                guard let childExtent = extents[child] else { continue }
                block = block.union(childExtent)
                extent = extent.union(childExtent)
            }

            if node.showsContent,
               let card = makeCard(node: node, frame: frame, children: children, block: block, layout: layout, map: map) {
                // 注意：这里不能排除自己的子树。卡片被避让挪动时一旦压到自己的
                // 子节点（比如深链的总结卡落回第四级身上）就没人拦得住。
                let resolved = avoiding(card, occupied: occupied, frames: layout.frames)
                cards[id] = resolved
                occupied.append(resolved.rect)
                extent = extent.union(resolved.rect)
            }

            extents[id] = extent
        }
        return cards
    }

    private static func makeCard(
        node: MindNode,
        frame: CGRect,
        children: [UUID],
        block: CGRect,
        layout: LayoutResult,
        map: MindMap
    ) -> ContentCard? {
        let note = node.note.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !note.isEmpty else { return nil }

        let level = min(layout.depths[node.id] ?? 0, 2)
        let width = cardWidth(for: note, level: level)
        let text = textLayout(for: note, width: width - textInsetX * 2)
        let height = cardHeight(for: text)

        if node.parentID == nil {
            return rootCard(node: node, frame: frame, width: width, height: height, map: map)
        }
        // 组织架构 / 树形是上下排的：卡片放右侧会压到隔壁分支，
        // 统一改成「整块下方居中」，括号也跟着转成横向。
        let vertical = map.layout == .orgChart || map.layout == .tree || map.layout == .timeline
        if vertical {
            if children.isEmpty || node.collapsed {
                return verticalNoteCard(node: node, frame: frame, width: width, height: height, map: map)
            }
            return verticalSummaryCard(node: node, frame: frame, block: block, width: width, height: height)
        }
        if children.isEmpty || node.collapsed {
            return noteCard(node: node, frame: frame, width: width, height: height, layout: layout, map: map)
        }
        return summaryCard(node: node, frame: frame, block: block, width: width, height: height, layout: layout, map: map)
    }

    /// 根节点两侧都有东西，统一放到上下方，用一根短竖线连过去。
    private static func rootCard(
        node: MindNode,
        frame: CGRect,
        width: CGFloat,
        height: CGFloat,
        map: MindMap
    ) -> ContentCard {
        let vertical = map.layout == .orgChart || map.layout == .tree || map.layout == .timeline
        if vertical {
            let rect = CGRect(
                x: frame.midX - width / 2,
                y: frame.minY - rootGap - height,
                width: width,
                height: height
            )
            return ContentCard(
                nodeID: node.id, kind: .note, side: .above, rect: rect, block: nil,
                anchor: CGPoint(x: frame.midX, y: frame.minY),
                attach: CGPoint(x: rect.midX, y: rect.maxY)
            )
        }
        let rect = CGRect(
            x: frame.midX - width / 2,
            y: frame.maxY + rootGap,
            width: width,
            height: height
        )
        return ContentCard(
            nodeID: node.id, kind: .note, side: .below, rect: rect, block: nil,
            anchor: CGPoint(x: frame.midX, y: frame.maxY),
            attach: CGPoint(x: rect.midX, y: rect.minY)
        )
    }

    /// 竖排布局：叶子 / 折叠节点的卡片放在节点正下方。
    private static func verticalNoteCard(
        node: MindNode,
        frame: CGRect,
        width: CGFloat,
        height: CGFloat,
        map: MindMap
    ) -> ContentCard {
        let gap = node.collapsed && !map.children(of: node.id).isEmpty ? collapsedGap : sideGap
        let rect = CGRect(
            x: frame.midX - width / 2,
            y: frame.maxY + gap,
            width: width,
            height: height
        )
        return ContentCard(
            nodeID: node.id, kind: .note, side: .below, rect: rect, block: nil,
            anchor: CGPoint(x: frame.midX, y: frame.maxY),
            attach: CGPoint(x: rect.midX, y: rect.minY)
        )
    }

    /// 竖排布局：总结卡放在整块子树下方，横向大括号罩住这一整行。
    private static func verticalSummaryCard(
        node: MindNode,
        frame: CGRect,
        block: CGRect,
        width: CGFloat,
        height: CGFloat
    ) -> ContentCard {
        let span = max(block.width, 1)
        let offset = braceGap + braceWidth(span: span) + 2
        let rect = CGRect(
            x: block.midX - width / 2,
            y: block.maxY + offset,
            width: width,
            height: height
        )
        return ContentCard(
            nodeID: node.id, kind: .summary, side: .below, rect: rect, block: block,
            anchor: CGPoint(x: block.midX, y: block.maxY),
            attach: CGPoint(x: rect.midX, y: rect.minY)
        )
    }

    private static func noteCard(
        node: MindNode,
        frame: CGRect,
        width: CGFloat,
        height: CGFloat,
        layout: LayoutResult,
        map: MindMap
    ) -> ContentCard {
        let side = side(for: node, layout: layout, map: map)
        // 折叠节点右侧有数字圆，卡片和引线都要让开
        let gap = node.collapsed && !map.children(of: node.id).isEmpty ? collapsedGap : sideGap
        if side == .left {
            let rect = CGRect(
                x: frame.minX - gap - width,
                y: frame.midY - height / 2,
                width: width,
                height: height
            )
            return ContentCard(
                nodeID: node.id, kind: .note, side: .left, rect: rect, block: nil,
                anchor: CGPoint(x: frame.minX, y: frame.midY),
                attach: CGPoint(x: rect.maxX, y: rect.midY)
            )
        }
        let rect = CGRect(
            x: frame.maxX + gap,
            y: frame.midY - height / 2,
            width: width,
            height: height
        )
        return ContentCard(
            nodeID: node.id, kind: .note, side: .right, rect: rect, block: nil,
            anchor: CGPoint(x: frame.maxX, y: frame.midY),
            attach: CGPoint(x: rect.minX, y: rect.midY)
        )
    }

    /// 有子节点：总结卡放在子节点块外侧，大括号把整块收到卡片上。
    private static func summaryCard(
        node: MindNode,
        frame: CGRect,
        block: CGRect,
        width: CGFloat,
        height: CGFloat,
        layout: LayoutResult,
        map: MindMap
    ) -> ContentCard {
        let side = side(for: node, layout: layout, map: map)
        let span = max(block.height, 1)
        let offset = braceGap + braceWidth(span: span) + 2

        // 括号图自己已经有一组大括号了，再叠一层会瞎；只补一根短线
        let drawsBrace = map.layout != .braceMap
        let braceBlock = drawsBrace ? block : nil

        if side == .left {
            let rect = CGRect(
                x: block.minX - offset - width,
                y: block.midY - height / 2,
                width: width,
                height: height
            )
            return ContentCard(
                nodeID: node.id, kind: .summary, side: .left, rect: rect, block: braceBlock,
                anchor: CGPoint(x: block.minX, y: block.midY),
                attach: CGPoint(x: rect.maxX, y: rect.midY)
            )
        }
        let rect = CGRect(
            x: block.maxX + offset,
            y: block.midY - height / 2,
            width: width,
            height: height
        )
        return ContentCard(
            nodeID: node.id, kind: .summary, side: .right, rect: rect, block: braceBlock,
            anchor: CGPoint(x: block.maxX, y: block.midY),
            attach: CGPoint(x: rect.minX, y: rect.midY)
        )
    }

    /// 左分支 / 逻辑图（左）镜像到左边，其余一律右边。
    static func side(for node: MindNode, layout: LayoutResult, map: MindMap) -> ContentCard.Side {
        switch map.layout {
        case .logicLeft:
            return .left
        case .mindMap:
            guard let parentID = node.parentID,
                  let parentFrame = layout.frames[parentID],
                  let frame = layout.frames[node.id] else { return .right }
            return frame.midX < parentFrame.midX ? .left : .right
        default:
            return .right
        }
    }

    /// 很密的图里卡片可能压到别的分支或自己的子孙：先朝「外侧」让
    /// （下方的卡往下、上方的卡往上），外侧走不通再反向找。
    private static func avoiding(
        _ card: ContentCard,
        occupied: [CGRect],
        frames: [UUID: CGRect]
    ) -> ContentCard {
        func collides(_ rect: CGRect) -> Bool {
            if occupied.contains(where: { $0.insetBy(dx: -6, dy: -6).intersects(rect) }) { return true }
            return frames.values.contains { $0.insetBy(dx: -6, dy: -6).intersects(rect) }
        }
        guard collides(card.rect) else { return card }

        let outward: CGFloat = card.side == .above ? -1 : 1
        var resolved = card.rect
        for step in 1...40 {
            let delta = CGFloat(step) * 12
            let first = card.rect.offsetBy(dx: 0, dy: delta * outward)
            if !collides(first) { resolved = first; break }
            let second = card.rect.offsetBy(dx: 0, dy: -delta * outward)
            if !collides(second) { resolved = second; break }
        }
        guard resolved != card.rect else { return card }

        let attach: CGPoint
        switch card.side {
        case .right: attach = CGPoint(x: resolved.minX, y: resolved.midY)
        case .left: attach = CGPoint(x: resolved.maxX, y: resolved.midY)
        case .below: attach = CGPoint(x: resolved.midX, y: resolved.minY)
        case .above: attach = CGPoint(x: resolved.midX, y: resolved.maxY)
        }
        // 让得太远时，固定宽度的大括号会跟子节点块脱开；
        // 这时改成折线引线，读起来还是「这块内容的总结」。
        let displaced = abs(resolved.midY - card.rect.midY)
        return ContentCard(
            nodeID: card.nodeID, kind: card.kind, side: card.side,
            rect: resolved, block: displaced > 40 ? nil : card.block,
            anchor: card.anchor,
            attach: attach
        )
    }

    // MARK: - 边界

    /// 导图内容的真实边界：节点 + 卡片。适配画布、导出都用它。
    static func contentBounds(layout: LayoutResult, cards: [UUID: ContentCard]) -> CGRect {
        var bounds = layout.bounds
        for card in cards.values {
            bounds = bounds.union(card.rect)
            if let block = card.block {
                bounds = bounds.union(block)
            }
        }
        return bounds
    }
}
