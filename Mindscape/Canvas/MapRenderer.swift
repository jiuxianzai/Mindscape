import AppKit
import CoreText

struct RenderSelection {
    var ids: Set<UUID> = []
    /// 正在一起拖动的节点（多选时为整组）
    var dragNodeIDs: Set<UUID> = []
    var dragOffset: CGSize = .zero
    var dimmed: Set<UUID> = []
    /// 专注 / 演示模式下被弱化节点的透明度
    var dimAlpha: CGFloat = 0.35
    var dropTargetID: UUID?
    /// 拖拽落点虚线的动画相位
    var dashPhase: CGFloat = 0
    /// 正在内联编辑的节点：画布不再绘制它的文字和图标，避免与输入框重影
    var editingNodeID: UUID?
    /// 图内搜索命中的节点；activeSearchID 是当前定位到的那一个
    var searchMatches: Set<UUID> = []
    var activeSearchID: UUID?
    /// 所有需要显示折叠 / 展开控件的父节点
    var collapseControlIDs: Set<UUID> = []
    var activeCollapseControlID: UUID?
    /// 折叠/展开时淡出的旧节点与淡入的新节点
    var ghostFrames: [UUID: CGRect] = [:]
    var ghostLevels: [UUID: Int] = [:]
    var ghostAlpha: CGFloat = 0
    var alphaOverrides: [UUID: CGFloat] = [:]
    /// 画布上的内容卡片（含动画中的位置与透明度）
    var contentCards: [ContentCard] = []
    var cardFrames: [UUID: CGRect] = [:]
    var cardAlphas: [UUID: CGFloat] = [:]
    /// 画布上选中的备注卡片（单节点选中且卡片可见）
    var selectedCardID: UUID?
    /// 卡片正文的滚动位置（世界坐标下按点数）
    var cardScrollOffsets: [UUID: CGFloat] = [:]
    /// 指针当前悬停的卡片；只有悬停或选中的卡片才画滚动条
    var hoveredCardID: UUID?
    /// 是否画卡片上的交互控件（放大按钮）。导出时关闭，避免把 UI 画进图片。
    var showsCardActions = false
}

private final class QuoteLayoutCacheKey: Hashable {
    let display: NSAttributedString
    let width: CGFloat

    init(display: NSAttributedString, width: CGFloat) {
        self.display = display
        self.width = width
    }

    static func == (lhs: QuoteLayoutCacheKey, rhs: QuoteLayoutCacheKey) -> Bool {
        lhs.display === rhs.display && lhs.width == rhs.width
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(ObjectIdentifier(display))
        hasher.combine(width)
    }
}

private final class QuoteLayoutBundle {
    let storage: NSTextStorage
    let layout: NSLayoutManager
    let container: NSTextContainer

    init(display: NSAttributedString, width: CGFloat) {
        storage = NSTextStorage(attributedString: display)
        layout = NSLayoutManager()
        container = NSTextContainer(
            containerSize: CGSize(width: width, height: .greatestFiniteMagnitude)
        )
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
    }
}

enum MapRenderer {
    private static var quoteLayoutCache: [QuoteLayoutCacheKey: QuoteLayoutBundle] = [:]

    // MARK: - Background

    static func drawBackground(theme: MapTheme, in rect: CGRect) {
        guard let context = NSGraphicsContext.current?.cgContext else {
            theme.background.setFill()
            rect.fill()
            return
        }
        let colors = [theme.background.cgColor, theme.backgroundBottom.cgColor] as CFArray
        if let space = CGColorSpace(name: CGColorSpace.sRGB),
           let gradient = CGGradient(colorsSpace: space, colors: colors, locations: [0, 1]) {
            context.saveGState()
            context.clip(to: rect)
            context.drawLinearGradient(
                gradient,
                start: CGPoint(x: rect.midX, y: rect.minY),
                end: CGPoint(x: rect.midX, y: rect.maxY),
                options: []
            )
            context.restoreGState()
        } else {
            theme.background.setFill()
            rect.fill()
        }
    }

    // MARK: - Full content

    static func draw(
        map: MindMap,
        layout: LayoutResult,
        theme: MapTheme,
        selection: RenderSelection,
        visibleRect: CGRect = .infinite,
        in context: CGContext
    ) {
        drawConnectors(
            map: map,
            layout: layout,
            theme: theme,
            dimmed: selection.dimmed,
            dimAlpha: selection.dimAlpha,
            alphaOverrides: selection.alphaOverrides,
            visibleRect: visibleRect
        )
        drawContentCards(map: map, theme: theme, selection: selection, visibleRect: visibleRect)
        drawNodes(map: map, layout: layout, theme: theme, selection: selection, visibleRect: visibleRect)
    }

    // MARK: - Content cards

    /// 卡片画在连线和节点之间：节点永远压住卡片，卡片压住连线。
    private static func drawContentCards(
        map: MindMap,
        theme: MapTheme,
        selection: RenderSelection,
        visibleRect: CGRect
    ) {
        guard !selection.contentCards.isEmpty,
              let context = NSGraphicsContext.current?.cgContext else { return }

        for card in selection.contentCards {
            let alpha = (selection.cardAlphas[card.nodeID] ?? 1)
                * (selection.dimmed.contains(card.nodeID) ? selection.dimAlpha : 1)
                * (selection.alphaOverrides[card.nodeID] ?? 1)
            guard alpha > 0.01 else { continue }

            let offset = selection.dragNodeIDs.contains(card.nodeID) ? selection.dragOffset : .zero
            var rect = selection.cardFrames[card.nodeID] ?? card.rect
            rect = rect.offsetBy(dx: offset.width, dy: offset.height)
            guard rect.insetBy(dx: -80, dy: -80).intersects(visibleRect) else { continue }

            context.saveGState()
            context.setAlpha(alpha)

            if let block = card.block {
                drawCardBrace(block: block.offsetBy(dx: offset.width, dy: offset.height), card: rect, side: card.side, theme: theme)
            } else {
                drawCardLeader(
                    from: CGPoint(x: card.anchor.x + offset.width, y: card.anchor.y + offset.height),
                    to: CGPoint(x: card.attach.x + offset.width, y: card.attach.y + offset.height),
                    theme: theme
                )
            }
            drawCardBody(
                map: map,
                card: card,
                rect: rect,
                theme: theme,
                selection: selection,
                scrollOffset: selection.cardScrollOffsets[card.nodeID] ?? 0,
                showScrollbar: selection.selectedCardID == card.nodeID
                    || selection.hoveredCardID == card.nodeID
            )

            context.restoreGState()
        }
    }

    /// 大括号：尖端指向卡片，弯钩朝子节点块。
    private static func drawCardBrace(block: CGRect, card: CGRect, side: ContentCard.Side, theme: MapTheme) {
        if side == .below {
            drawCardBraceBelow(block: block, card: card, theme: theme)
            return
        }
        let top = block.minY
        let bottom = block.maxY
        guard bottom > top else { return }
        let spikeY = min(max(card.midY, top), bottom)
        let width = ContentCardLayout.braceWidth(span: block.height)
        // 右侧卡片：括号的弯钩在左边、尖端朝右；左侧镜像
        let direction: CGFloat = side == .left ? -1 : 1
        let tipX = side == .left ? card.maxX + 2 : card.minX - 2
        let endX = tipX - direction * width
        let stemX = tipX - direction * width * 0.5
        let r = max(min(width, (spikeY - top) / 2, (bottom - spikeY) / 2), 1)
        let k: CGFloat = 0.5523

        let path = NSBezierPath()
        path.move(to: CGPoint(x: endX, y: top))
        path.curve(
            to: CGPoint(x: stemX, y: top + r),
            controlPoint1: CGPoint(x: endX + (stemX - endX) * k, y: top),
            controlPoint2: CGPoint(x: stemX, y: top + r - r * k)
        )
        path.line(to: CGPoint(x: stemX, y: spikeY - r))
        path.curve(
            to: CGPoint(x: tipX, y: spikeY),
            controlPoint1: CGPoint(x: stemX, y: spikeY - r + r * k),
            controlPoint2: CGPoint(x: tipX + (stemX - tipX) * k, y: spikeY)
        )
        path.curve(
            to: CGPoint(x: stemX, y: spikeY + r),
            controlPoint1: CGPoint(x: tipX + (stemX - tipX) * k, y: spikeY),
            controlPoint2: CGPoint(x: stemX, y: spikeY + r - r * k)
        )
        path.line(to: CGPoint(x: stemX, y: bottom - r))
        path.curve(
            to: CGPoint(x: endX, y: bottom),
            controlPoint1: CGPoint(x: stemX, y: bottom - r + r * k),
            controlPoint2: CGPoint(x: endX + (stemX - endX) * k, y: bottom)
        )
        path.lineWidth = 2
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        theme.connector.setStroke()
        path.stroke()
    }

    /// 竖排布局：横向大括号罩住一整行，尖端朝下指着总结卡。
    private static func drawCardBraceBelow(block: CGRect, card: CGRect, theme: MapTheme) {
        let left = block.minX
        let right = block.maxX
        guard right - left > 1 else { return }
        let width = ContentCardLayout.braceWidth(span: block.width)
        let tipY = card.minY - 2
        let endY = tipY - width
        let stemY = tipY - width * 0.5
        let tipX = min(max(card.midX, left + width), right - width)
        let r = max(min(width, (tipX - left) / 2, (right - tipX) / 2), 1)
        let k: CGFloat = 0.5523

        let path = NSBezierPath()
        path.move(to: CGPoint(x: left, y: endY))
        path.curve(
            to: CGPoint(x: left + r, y: stemY),
            controlPoint1: CGPoint(x: left, y: endY + (stemY - endY) * k),
            controlPoint2: CGPoint(x: left + r - r * k, y: stemY)
        )
        path.line(to: CGPoint(x: tipX - r, y: stemY))
        path.curve(
            to: CGPoint(x: tipX, y: tipY),
            controlPoint1: CGPoint(x: tipX - r + r * k, y: stemY),
            controlPoint2: CGPoint(x: tipX, y: tipY - (tipY - stemY) * k)
        )
        path.curve(
            to: CGPoint(x: tipX + r, y: stemY),
            controlPoint1: CGPoint(x: tipX, y: tipY - (tipY - stemY) * k),
            controlPoint2: CGPoint(x: tipX + r - r * k, y: stemY)
        )
        path.line(to: CGPoint(x: right - r, y: stemY))
        path.curve(
            to: CGPoint(x: right, y: endY),
            controlPoint1: CGPoint(x: right - r + r * k, y: stemY),
            controlPoint2: CGPoint(x: right, y: endY + (stemY - endY) * k)
        )
        path.lineWidth = 2
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        theme.connector.setStroke()
        path.stroke()
    }

    private static func drawCardLeader(from anchor: CGPoint, to attach: CGPoint, theme: MapTheme) {
        let path = NSBezierPath()
        path.move(to: anchor)

        let rightward = attach.x >= anchor.x
        let direction: CGFloat = rightward ? 1 : -1
        let dy = abs(attach.y - anchor.y)
        if dy > 6 {
            // 卡片为了让开别的分支被上下挪过：用折线，别拉一根斜线穿过节点
            let elbowX = anchor.x + direction * 16
            path.line(to: CGPoint(x: elbowX, y: anchor.y))
            path.line(to: CGPoint(x: elbowX, y: attach.y))
            path.line(to: attach)
        } else {
            path.line(to: attach)
        }
        path.lineWidth = 1.3
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        theme.connector.setStroke()
        path.stroke()

        let dotRect = CGRect(x: attach.x - 2.6, y: attach.y - 2.6, width: 5.2, height: 5.2)
        theme.accent.setFill()
        NSBezierPath(ovalIn: dotRect).fill()
    }

    private static func drawCardBody(
        map: MindMap,
        card: ContentCard,
        rect: CGRect,
        theme: MapTheme,
        selection: RenderSelection,
        scrollOffset: CGFloat,
        showScrollbar: Bool
    ) {
        let radius = ContentCardLayout.cornerRadius
        let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
        let fill = card.isSummary ? theme.contentSummaryFill : theme.contentCardFill

        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(theme.isDark ? 0.38 : 0.07)
        shadow.shadowBlurRadius = 9
        shadow.shadowOffset = CGSize(width: 0, height: 2)
        shadow.set()
        fill.setFill()
        path.fill()
        NSGraphicsContext.restoreGraphicsState()

        theme.contentCardBorder.setStroke()
        path.lineWidth = 1
        path.stroke()

        if selection.searchMatches.contains(card.nodeID) {
            let active = selection.activeSearchID == card.nodeID
            theme.accent.withAlphaComponent(active ? 0.9 : 0.45).setStroke()
            path.lineWidth = active ? 2 : 1.4
            path.stroke()
        }

        if selection.selectedCardID == card.nodeID {
            theme.accent.withAlphaComponent(0.95).setStroke()
            path.lineWidth = 2
            path.stroke()
        }

        // 标签：小圆点 +「节点名 · 备注 / 总结」，一眼能看出这张卡属于哪个节点
        let nodeTitle = (map.node(card.nodeID)?.text ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let title = nodeTitle.isEmpty ? String(localized: "未命名") : nodeTitle
        let kind = card.isSummary ? String(localized: "总结") : String(localized: "备注")
        let note = map.node(card.nodeID)?.note ?? ""
        let hasNote = !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let dotRect = CGRect(x: rect.minX + ContentCardLayout.textInsetX, y: rect.minY + ContentCardLayout.topInset + 3.5, width: 5, height: 5)
        theme.accent.withAlphaComponent(0.9).setFill()
        NSBezierPath(ovalIn: dotRect).fill()

        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        paragraph.alignment = .left
        let label = NSMutableAttributedString()
        label.append(NSAttributedString(string: title, attributes: [
            .font: NSFont.systemFont(ofSize: 9, weight: .semibold),
            .foregroundColor: theme.contentCardText,
            .paragraphStyle: paragraph
        ]))
        label.append(NSAttributedString(string: " · " + kind, attributes: [
            .font: NSFont.systemFont(ofSize: 9, weight: .medium),
            .foregroundColor: theme.contentCardTagText,
            .paragraphStyle: paragraph,
            .kern: 0.3
        ]))
        let labelOriginX = dotRect.maxX + 5
        let labelRect = CGRect(
            x: labelOriginX,
            y: rect.minY + ContentCardLayout.topInset - 1,
            width: max(
                rect.maxX - ContentCardLayout.textInsetX - labelOriginX - (hasNote ? 20 : 0),
                10
            ),
            height: ContentCardLayout.tagHeight + 2
        )
        label.draw(with: labelRect, options: [.usesLineFragmentOrigin, .usesFontLeading])

        if hasNote, selection.showsCardActions, selection.hoveredCardID == card.nodeID {
            let buttonRect = ContentCardLayout.expandButtonRect(for: rect)
            theme.contentCardText.withAlphaComponent(0.06).setFill()
            NSBezierPath(
                roundedRect: buttonRect,
                xRadius: 4,
                yRadius: 4
            ).fill()
            drawCardExpandGlyph(
                in: buttonRect.insetBy(dx: 3, dy: 3),
                color: theme.contentCardTagText
            )
        }

        guard !note.isEmpty else { return }
        let textRect = CGRect(
            x: rect.minX + ContentCardLayout.textInsetX,
            y: rect.minY + ContentCardLayout.topInset + ContentCardLayout.tagHeight + ContentCardLayout.tagGap,
            width: max(rect.width - ContentCardLayout.textInsetX * 2, 24),
            height: max(rect.height - ContentCardLayout.topInset - ContentCardLayout.tagHeight - ContentCardLayout.tagGap - ContentCardLayout.bottomInset, 12)
        )
        drawCardText(
            note,
            in: textRect,
            theme: theme,
            scrollOffset: scrollOffset,
            showScrollbar: showScrollbar
        )
    }

    private static func drawCardText(
        _ note: String,
        in rect: CGRect,
        theme: MapTheme,
        scrollOffset: CGFloat,
        showScrollbar: Bool
    ) {
        // 卡片高度固定为最多 8 行的视口，正文完整排版后在视口里滚动。
        let display = ContentCardLayout.fullThemedText(for: note, width: rect.width, theme: theme)
        let truncated = ContentCardLayout.textLayout(for: note, width: rect.width).truncated
        let contentHeight = ContentCardLayout.fullTextHeight(for: note, width: rect.width, theme: theme)
        let maxOffset = truncated ? max(contentHeight - rect.height, 0) : 0
        let offset = min(max(scrollOffset, 0), maxOffset)

        drawQuoteBlocks(
            in: rect,
            display: display,
            theme: theme,
            scrollOffset: offset
        )

        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: rect).addClip()
        display.draw(
            with: CGRect(
                x: rect.minX,
                y: rect.minY - offset,
                width: rect.width,
                height: max(contentHeight, rect.height)
            ),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        )
        NSGraphicsContext.restoreGraphicsState()

        // 卡片排版取整、引用缩进和行距会有几个点的误差，小于 18pt 不当作真正的溢出。
        guard showScrollbar, maxOffset > 18 else { return }
        let thumbHeight = max(18, rect.height * rect.height / max(contentHeight, 1))
        let progress = maxOffset > 0 ? offset / maxOffset : 0
        let thumbY = rect.minY + (rect.height - thumbHeight) * progress
        theme.contentCardText.withAlphaComponent(0.28).setFill()
        NSBezierPath(
            roundedRect: CGRect(x: rect.maxX + 6, y: thumbY, width: 3, height: thumbHeight),
            xRadius: 1.5,
            yRadius: 1.5
        ).fill()
    }

    /// 引用块：4pt 外边距、文字缩进 16pt，浅灰底 + 左侧 2.5pt 灰线。
    /// 最后一行后面由段落间距留出 8pt 外边距，普通正文不会贴住引用。
    private static func drawQuoteBlocks(
        in rect: CGRect,
        display: NSAttributedString,
        theme: MapTheme,
        scrollOffset: CGFloat
    ) {
        guard display.length > 0 else { return }

        // 先只检查属性，没有引用段落就不创建布局管理器，避免每张普通卡片都多一次排版。
        let fullRange = NSRange(location: 0, length: display.length)
        var quoteRanges: [NSRange] = []
        display.enumerateAttribute(NoteMarkdown.quoteAttribute, in: fullRange) { value, range, _ in
            guard value as? Bool == true else { return }
            quoteRanges.append(range)
        }
        guard !quoteRanges.isEmpty else { return }

        let cacheKey = QuoteLayoutCacheKey(display: display, width: rect.width)
        let bundle: QuoteLayoutBundle
        if let cached = quoteLayoutCache[cacheKey] {
            bundle = cached
        } else {
            bundle = QuoteLayoutBundle(display: display, width: rect.width)
            if quoteLayoutCache.count > 256 {
                quoteLayoutCache.removeAll(keepingCapacity: true)
            }
            quoteLayoutCache[cacheKey] = bundle
        }
        let layout = bundle.layout
        let container = bundle.container
        layout.ensureLayout(for: container)

        var lineBoxes: [(top: CGFloat, bottom: CGFloat)] = []
        for range in quoteRanges {
            let glyphRange = layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            guard glyphRange.length > 0 else { continue }
            layout.enumerateLineFragments(forGlyphRange: glyphRange) { lineRect, _, _, lineGlyphRange, _ in
                guard lineRect.height > 0, lineGlyphRange.length > 0 else { return }
                var charRange = layout.characterRange(
                    forGlyphRange: lineGlyphRange,
                    actualGlyphRange: nil
                )
                let source = display.string as NSString
                while charRange.length > 0 {
                    let code = source.character(at: NSMaxRange(charRange) - 1)
                    if code == 10 || code == 13 {
                        charRange.length -= 1
                    } else {
                        break
                    }
                }
                guard charRange.length > 0 else { return }

                let charIndex = layout.characterIndexForGlyph(at: lineGlyphRange.location)
                let font = display.attribute(.font, at: charIndex, effectiveRange: nil) as? NSFont
                    ?? NSFont.systemFont(ofSize: 12)
                let lineHeight = font.ascender - font.descender + font.leading
                let leading = max(lineRect.height - lineHeight, 0)
                let baseline = lineRect.minY + leading / 2 + font.ascender

                // 字体 ascender/descender 会把 CJK 的引用块上下撑得不对称；
                // 用 CTLine 的实际字形外接框，让上下 padding 都是 4pt。
                let ctLine = CTLineCreateWithAttributedString(
                    display.attributedSubstring(from: charRange)
                )
                let ink = CTLineGetBoundsWithOptions(ctLine, .useGlyphPathBounds)
                if ink.height > 0 {
                    lineBoxes.append((
                        top: baseline - ink.maxY,
                        bottom: baseline - ink.minY
                    ))
                } else {
                    lineBoxes.append((
                        top: baseline - font.ascender,
                        bottom: baseline - font.descender
                    ))
                }
            }
        }
        guard !lineBoxes.isEmpty else { return }

        let ordered = lineBoxes.sorted { $0.top < $1.top }
        var merged: [(top: CGFloat, bottom: CGFloat)] = []
        for box in ordered {
            if let last = merged.last, box.top <= last.bottom + 16 {
                merged[merged.count - 1].bottom = max(last.bottom, box.bottom)
            } else {
                merged.append((top: box.top, bottom: box.bottom))
            }
        }

        let blockX = rect.minX
        let blockWidth = rect.width
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: rect).addClip()

        let fillColor: NSColor = theme.isDark
            ? NSColor(hex: "#24211D")
            : NSColor(hex: "#F3EFE6")
        let barColor: NSColor = theme.isDark
            ? NSColor(hex: "#4B453C")
            : NSColor(hex: "#DAD2C3")

        for block in merged {
            // 上下各 4pt 内边距；CJK 字形的 descender 会让视觉重心偏下，
            // 整块上移 3pt，让看到的上下留白相等。
            let opticalShift: CGFloat = 5
            let top = rect.minY - scrollOffset + block.top - 4 - opticalShift
            let bottom = rect.minY - scrollOffset + block.bottom + 4 - opticalShift
            let visibleTop = max(top, rect.minY)
            let visibleBottom = min(bottom, rect.maxY)
            guard visibleBottom > visibleTop + 0.5 else { continue }

            let blockRect = CGRect(
                x: blockX,
                y: visibleTop,
                width: blockWidth,
                height: visibleBottom - visibleTop
            )
            fillColor.setFill()
            NSBezierPath(
                roundedRect: blockRect,
                xRadius: 6,
                yRadius: 6
            ).fill()

            // 左侧色条：与块同高，左缘保持直角。
            let barRect = CGRect(
                x: blockX,
                y: visibleTop,
                width: 5,
                height: visibleBottom - visibleTop
            )
            barColor.setFill()
            NSBezierPath(rect: barRect).fill()
        }

        NSGraphicsContext.restoreGraphicsState()
    }

    /// 卡片标题右侧的放大图标（两个斜向箭头）。
    private static func drawCardExpandGlyph(in rect: CGRect, color: NSColor) {
        guard rect.width > 2, rect.height > 2 else { return }
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let topRight = CGPoint(x: rect.maxX, y: rect.maxY)
        let bottomLeft = CGPoint(x: rect.minX, y: rect.minY)
        let head: CGFloat = 2.6

        color.setStroke()
        let path = NSBezierPath()
        path.lineWidth = 1
        path.lineCapStyle = .round

        path.move(to: center)
        path.line(to: topRight)
        path.move(to: topRight)
        path.line(to: CGPoint(x: topRight.x - head, y: topRight.y))
        path.move(to: topRight)
        path.line(to: CGPoint(x: topRight.x, y: topRight.y - head))

        path.move(to: bottomLeft)
        path.line(to: center)
        path.move(to: bottomLeft)
        path.line(to: CGPoint(x: bottomLeft.x + head, y: bottomLeft.y))
        path.move(to: bottomLeft)
        path.line(to: CGPoint(x: bottomLeft.x, y: bottomLeft.y + head))

        path.stroke()
    }

    // MARK: - Connectors

    private static func drawConnectors(
        map: MindMap,
        layout: LayoutResult,
        theme: MapTheme,
        dimmed: Set<UUID>,
        dimAlpha: CGFloat,
        alphaOverrides: [UUID: CGFloat],
        visibleRect: CGRect
    ) {
        if map.layout == .timeline {
            drawTimelineAxis(layout: layout, theme: theme, dimmed: dimmed, dimAlpha: dimAlpha)
        }

        for node in map.nodes {
            guard let parentID = node.parentID,
                  let parentRect = layout.frames[parentID],
                  let childRect = layout.frames[node.id],
                  parentRect.union(childRect).intersects(visibleRect) else { continue }

            if map.layout == .braceMap {
                continue
            }

            let baseAlpha = dimmed.contains(node.id) ? max(0.06, dimAlpha * 0.7) : 0.95
            let alpha = baseAlpha * (alphaOverrides[node.id] ?? 1)
            theme.connector.withAlphaComponent(alpha).setStroke()

            let path: NSBezierPath
            switch map.layout {
            case .orgChart, .tree:
                path = orthogonalPath(from: parentRect, to: childRect)
            case .timeline:
                path = timelinePath(from: parentRect, to: childRect)
            case .free:
                path = beamPath(from: parentRect, to: childRect)
            default:
                path = beamPath(from: parentRect, to: childRect)
            }
            let isRootBranch = node.parentID.map { layout.rootIDs.contains($0) } ?? false
            path.lineWidth = isRootBranch ? 2.2 : 1.7
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            path.stroke()
        }

        if map.layout == .braceMap {
            drawBraceConnectors(
                map: map, layout: layout, theme: theme,
                dimmed: dimmed, dimAlpha: dimAlpha, alphaOverrides: alphaOverrides
            )
        }
    }

    /// 命中父节点到子节点的连线；返回连线所属的父节点
    static func connectorParent(
        at point: CGPoint,
        map: MindMap,
        layout: LayoutResult,
        tolerance: CGFloat
    ) -> UUID? {
        guard tolerance > 0 else { return nil }
        for node in map.nodes {
            guard let parentID = node.parentID,
                  let parentRect = layout.frames[parentID],
                  let childRect = layout.frames[node.id] else { continue }
            let hitBounds = parentRect.union(childRect).insetBy(dx: -tolerance, dy: -tolerance)
            guard hitBounds.contains(point) else { continue }

            let path: NSBezierPath
            if map.layout == .braceMap {
                let childRects = (layout.children[parentID] ?? []).compactMap { layout.frames[$0] }
                path = braceConnectorPath(parentRect: parentRect, childRects: childRects)
            } else {
                switch map.layout {
                case .orgChart, .tree:
                    path = orthogonalPath(from: parentRect, to: childRect)
                case .timeline:
                    path = timelinePath(from: parentRect, to: childRect)
                default:
                    path = beamPath(from: parentRect, to: childRect)
                }
            }

            let stroked = path.cgPath.copy(
                strokingWithWidth: max(2, tolerance * 2),
                lineCap: .round,
                lineJoin: .round,
                miterLimit: 10
            )
            if stroked.contains(point) { return parentID }
        }
        return nil
    }

    // MARK: - Brace map

    /// 括号图（Brace Map）的几何：一个大括号把「整体」（父节点）和它的所有「部分」（子节点）括起来。
    ///
    /// 按参考图的口径：括号贴着整体，尖端指向父节点中线；上下两端朝子节点一侧卷出弯钩，
    /// 竖直方向正好罩住最上面那个部分的顶边到最下面那个部分的底边。
    /// **不再给每个子节点画横线**——括号本身就是范围，横线会把括号图又画成逻辑图。
    /// 绘制和命中测试共用这一份几何。
    static func braceConnectorPath(parentRect: CGRect, childRects: [CGRect]) -> NSBezierPath {
        let path = NSBezierPath()
        guard !childRects.isEmpty else { return path }

        let ordered = childRects.sorted { $0.midY < $1.midY }
        let top = ordered.first!.minY
        let bottom = ordered.last!.maxY

        guard ordered.count > 1 else {
            // 只有一个部分：没有可以张开的括号，直接连过去
            let y = ordered[0].midY
            path.move(to: CGPoint(x: parentRect.maxX, y: y))
            path.line(to: CGPoint(x: ordered[0].minX, y: y))
            path.lineWidth = 1.6
            path.lineCapStyle = .round
            return path
        }

        // 括号又窄又高：宽度跟着跨度走，别做成一根粗竖杠
        let nub: CGFloat = 12
        let tipX = parentRect.maxX + nub
        let width = min(max((bottom - top) * 0.075, 12), 20)
        let stemX = tipX + width * 0.5
        let endX = tipX + width
        let spikeY = min(max(parentRect.midY, top), bottom)
        // 弯钩半径：短跨度时两个钩不能叠在一起
        let r = max(min(width, (spikeY - top) / 2, (bottom - spikeY) / 2), 1)
        let k: CGFloat = 0.5523  // 三次贝塞尔逼近四分之一圆弧的系数

        // 整体 → 括号尖端
        path.move(to: CGPoint(x: parentRect.maxX, y: spikeY))
        path.line(to: CGPoint(x: tipX, y: spikeY))

        // 上钩
        path.move(to: CGPoint(x: endX, y: top))
        path.curve(
            to: CGPoint(x: stemX, y: top + r),
            controlPoint1: CGPoint(x: endX + (stemX - endX) * k, y: top),
            controlPoint2: CGPoint(x: stemX, y: top + r - r * k)
        )
        // 上半段竖干
        path.line(to: CGPoint(x: stemX, y: spikeY - r))
        // 半个尖端
        path.curve(
            to: CGPoint(x: tipX, y: spikeY),
            controlPoint1: CGPoint(x: stemX, y: spikeY - r + r * k),
            controlPoint2: CGPoint(x: tipX + (stemX - tipX) * k, y: spikeY)
        )
        path.curve(
            to: CGPoint(x: stemX, y: spikeY + r),
            controlPoint1: CGPoint(x: tipX + (stemX - tipX) * k, y: spikeY),
            controlPoint2: CGPoint(x: stemX, y: spikeY + r - r * k)
        )
        // 下半段竖干
        path.line(to: CGPoint(x: stemX, y: bottom - r))
        // 下钩
        path.curve(
            to: CGPoint(x: endX, y: bottom),
            controlPoint1: CGPoint(x: stemX, y: bottom - r + r * k),
            controlPoint2: CGPoint(x: endX + (stemX - endX) * k, y: bottom)
        )

        path.lineWidth = 1.8
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        return path
    }

    private static func drawBraceConnectors(
        map: MindMap,
        layout: LayoutResult,
        theme: MapTheme,
        dimmed: Set<UUID>,
        dimAlpha: CGFloat,
        alphaOverrides: [UUID: CGFloat]
    ) {
        for node in map.nodes {
            guard let rect = layout.frames[node.id] else { continue }
            let childRects = (layout.children[node.id] ?? []).compactMap { layout.frames[$0] }
            guard !childRects.isEmpty else { continue }

            let baseAlpha = dimmed.contains(node.id) ? max(0.06, dimAlpha * 0.7) : 0.95
            let alpha = baseAlpha * (alphaOverrides[node.id] ?? 1)
            theme.connector.withAlphaComponent(alpha).setStroke()

            braceConnectorPath(parentRect: rect, childRects: childRects).stroke()
        }
    }

    private static func drawTimelineAxis(
        layout: LayoutResult,
        theme: MapTheme,
        dimmed: Set<UUID>,
        dimAlpha: CGFloat
    ) {
        let roots = layout.rootIDs
        for rootID in roots {
            guard let rootRect = layout.frames[rootID] else { continue }
            let milestones = (layout.children[rootID] ?? []).compactMap { layout.frames[$0] }
            guard let last = milestones.max(by: { $0.maxX < $1.maxX }) else { continue }

            let alpha = dimmed.contains(rootID) ? max(0.06, dimAlpha * 0.7) : 0.55
            let path = NSBezierPath()
            path.move(to: CGPoint(x: rootRect.maxX, y: rootRect.midY))
            path.line(to: CGPoint(x: last.maxX, y: rootRect.midY))
            path.lineWidth = 1.4
            theme.connector.withAlphaComponent(alpha).setStroke()
            path.stroke()
        }
    }

    private static func beamPath(from parent: CGRect, to child: CGRect) -> NSBezierPath {
        let toRight = child.midX >= parent.midX
        let start = CGPoint(x: toRight ? parent.maxX : parent.minX, y: parent.midY)
        let end = CGPoint(x: toRight ? child.minX : child.maxX, y: child.midY)
        let distance = max(abs(end.x - start.x) * 0.45, 22)
        let direction: CGFloat = toRight ? 1 : -1

        let path = NSBezierPath()
        path.move(to: start)
        path.curve(
            to: end,
            controlPoint1: CGPoint(x: start.x + distance * direction, y: start.y),
            controlPoint2: CGPoint(x: end.x - distance * direction, y: end.y)
        )
        return path
    }

    private static func orthogonalPath(from parent: CGRect, to child: CGRect) -> NSBezierPath {
        let path = NSBezierPath()
        let start = CGPoint(x: parent.midX, y: parent.maxY)
        let end = CGPoint(x: child.midX, y: child.minY)

        if abs(start.x - end.x) < 1 {
            path.move(to: start)
            path.line(to: end)
            return path
        }

        // 真正取上下节点之间的中点。原来把半程夹到至少 14pt，
        // 小层间距（旧的 16pt）时横线会被推到子节点顶边，竖线只剩 1~2pt，
        // 看起来就像竖线消失。层间距加大后这里也保持对称的上下竖线。
        let midY = start.y + (end.y - start.y) * 0.5
        path.move(to: start)
        path.line(to: CGPoint(x: start.x, y: midY))
        path.line(to: CGPoint(x: end.x, y: midY))
        path.line(to: end)
        return path
    }

    private static func timelinePath(from parent: CGRect, to child: CGRect) -> NSBezierPath {
        if child.minY >= parent.maxY - 2 {
            return orthogonalPath(from: parent, to: child)
        }
        return beamPath(from: parent, to: child)
    }

    // MARK: - Nodes

    private static func drawNodes(
        map: MindMap,
        layout: LayoutResult,
        theme: MapTheme,
        selection: RenderSelection,
        visibleRect: CGRect
    ) {
        let draggedIDs = selection.dragNodeIDs

        // 拖动时在原位置留一个虚线占位，明确节点是从哪里被拿起的
        if abs(selection.dragOffset.width) + abs(selection.dragOffset.height) > 2 {
            for draggedID in draggedIDs {
                guard let original = layout.frames[draggedID],
                      original.intersects(visibleRect) else { continue }
                let level = min(layout.depths[draggedID] ?? 0, 2)
                let radius: CGFloat = level == 0 ? 15 : (level == 1 ? 12 : 11)
                let placeholder = NSBezierPath(roundedRect: original, xRadius: radius, yRadius: radius)
                theme.accent.withAlphaComponent(0.28).setStroke()
                placeholder.lineWidth = 1.5
                placeholder.setLineDash([4, 4], count: 2, phase: selection.dashPhase)
                placeholder.stroke()
            }
        }

        // 每帧只建一次节点索引：原来每个节点都调用 map.node(id)（线性查找），
        // 大图会退化成 O(n²)。这里一次建表，后面都是 O(1)。
        var nodesByID: [UUID: MindNode] = [:]
        nodesByID.reserveCapacity(map.nodes.count)
        for node in map.nodes { nodesByID[node.id] = node }

        // 残影先画：折叠过程中它们是“退场”的一方，要压在下面，
        // 否则会盖住正在移动的真实节点，观感像糊在一起
        for (id, frame) in selection.ghostFrames {
            guard let node = nodesByID[id] else { continue }
            drawNodeIfPresent(
                node, layout: layout, theme: theme, selection: selection,
                dragging: false, frameOverride: frame,
                levelOverride: selection.ghostLevels[id],
                alphaScale: selection.ghostAlpha,
                visibleRect: visibleRect
            )
        }

        // 被拖动的节点最后画，保证浮在其它节点之上
        for id in layout.drawOrder where !draggedIDs.contains(id) {
            guard let node = nodesByID[id] else { continue }
            drawNodeIfPresent(
                node, layout: layout, theme: theme, selection: selection,
                dragging: false, alphaScale: selection.alphaOverrides[id] ?? 1,
                visibleRect: visibleRect
            )
        }
        for id in layout.drawOrder where draggedIDs.contains(id) {
            guard let node = nodesByID[id] else { continue }
            drawNodeIfPresent(
                node, layout: layout, theme: theme, selection: selection,
                dragging: true, alphaScale: selection.alphaOverrides[id] ?? 1,
                visibleRect: visibleRect
            )
        }

        // 所有有子节点的父节点都有自己的 +/− 控件，当前悬停/选中的那个高亮
        for controlID in selection.collapseControlIDs where controlID != selection.activeCollapseControlID {
            guard let node = nodesByID[controlID],
                  let frame = layout.frames[controlID], frame.intersects(visibleRect),
                  let center = NodeControlGeometry.collapseControlCenter(for: controlID, in: map, layout: layout) else { continue }
            drawCollapseControl(
                center: center,
                nodeFrame: frame,
                collapsed: node.collapsed,
                hiddenCount: node.collapsed ? hiddenDescendantCount(of: controlID, layout: layout) : 0,
                theme: theme,
                active: false,
                alpha: controlAlpha(controlID, selection: selection)
            )
        }
        if let active = selection.activeCollapseControlID,
           selection.collapseControlIDs.contains(active),
           let node = nodesByID[active],
           let frame = layout.frames[active], frame.intersects(visibleRect),
           let center = NodeControlGeometry.collapseControlCenter(for: active, in: map, layout: layout) {
            drawCollapseControl(
                center: center,
                nodeFrame: frame,
                collapsed: node.collapsed,
                hiddenCount: node.collapsed ? hiddenDescendantCount(of: active, layout: layout) : 0,
                theme: theme,
                active: true,
                alpha: controlAlpha(active, selection: selection)
            )
        }
    }

    /// 专注模式下，落在焦点之外的控件也要跟着变淡，否则会从灰掉的节点上“跳出来”
    private static func controlAlpha(_ id: UUID, selection: RenderSelection) -> CGFloat {
        selection.dimmed.contains(id) ? selection.dimAlpha : 1
    }

    /// 折叠后被藏起来的节点数量（含更深层级），用于在控件旁给出提示
    static func hiddenDescendantCount(of id: UUID, layout: LayoutResult) -> Int {
        var count = 0
        var seen: Set<UUID> = []
        var stack = layout.children[id] ?? []
        while let current = stack.popLast() {
            guard seen.insert(current).inserted else { continue }
            count += 1
            stack.append(contentsOf: layout.children[current] ?? [])
        }
        return count
    }

    private static func drawCollapseControl(
        center: CGPoint,
        nodeFrame: CGRect,
        collapsed: Bool,
        hiddenCount: Int,
        theme: MapTheme,
        active: Bool,
        alpha: CGFloat
    ) {
        let radius = NodeControlGeometry.radius
        let circle = NSBezierPath(ovalIn: CGRect(
            x: center.x - radius,
            y: center.y - radius,
            width: radius * 2,
            height: radius * 2
        ))

        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent((theme.isDark ? 0.45 : 0.18) * alpha)
        shadow.shadowBlurRadius = 6
        shadow.shadowOffset = CGSize(width: 0, height: 2)
        shadow.set()
        (active ? theme.accent : theme.background).withAlphaComponent(0.98 * alpha).setFill()
        circle.fill()
        NSGraphicsContext.restoreGraphicsState()

        theme.accent.withAlphaComponent(0.9 * alpha).setStroke()
        circle.lineWidth = 1.2
        circle.stroke()

        // 折叠状态只显示一个数字：这个圆本身就是「展开」按钮，不用再并一个 +
        if collapsed, hiddenCount > 0 {
            var countText = "\(hiddenCount)" as NSString
            var fontSize: CGFloat = 9
            var attributes: [NSAttributedString.Key: Any] = [
                .font: NodeMeasurer.rounded(size: fontSize, weight: .semibold),
                .foregroundColor: (active ? NSColor.white : theme.accent).withAlphaComponent(alpha)
            ]
            while countText.size(withAttributes: attributes).width > radius * 2 - 5, fontSize > 5.5 {
                fontSize -= 0.5
                attributes[.font] = NodeMeasurer.rounded(size: fontSize, weight: .semibold)
            }
            if countText.size(withAttributes: attributes).width > radius * 2 - 5 {
                countText = "99+" as NSString
            }
            let textSize = countText.size(withAttributes: attributes)
            countText.draw(
                at: CGPoint(x: center.x - textSize.width / 2, y: center.y - textSize.height / 2),
                withAttributes: attributes
            )
            return
        }

        (active ? NSColor.white : theme.accent).withAlphaComponent(alpha).setStroke()
        let glyph = NSBezierPath()
        glyph.move(to: CGPoint(x: center.x - 4, y: center.y))
        glyph.line(to: CGPoint(x: center.x + 4, y: center.y))
        glyph.lineWidth = 1.5
        glyph.lineCapStyle = .round
        glyph.stroke()
    }

    private static func drawNodeIfPresent(
        _ node: MindNode,
        layout: LayoutResult,
        theme: MapTheme,
        selection: RenderSelection,
        dragging: Bool,
        frameOverride: CGRect? = nil,
        levelOverride: Int? = nil,
        alphaScale: CGFloat = 1,
        visibleRect: CGRect
    ) {
        let id = node.id
        guard var rect = frameOverride ?? layout.frames[id] else { return }
        if dragging {
            rect.origin.x += selection.dragOffset.width
            rect.origin.y += selection.dragOffset.height
        }
        if !rect.intersects(visibleRect) { return }
        let level = levelOverride ?? min(layout.depths[id] ?? 0, 2)
        drawNode(
            node: node,
            rect: rect,
            level: level,
            theme: theme,
            selected: selection.ids.contains(id),
            dimmed: selection.dimmed.contains(id),
            dimAlpha: selection.dimAlpha,
            dropTarget: selection.dropTargetID == id,
            dragPhase: selection.dashPhase,
            dragging: dragging,
            editing: selection.editingNodeID == id,
            searchMatch: selection.searchMatches.contains(id),
            activeSearch: selection.activeSearchID == id,
            alphaScale: alphaScale
        )
    }

    private static func drawNode(
        node: MindNode,
        rect: CGRect,
        level: Int,
        theme: MapTheme,
        selected: Bool,
        dimmed: Bool,
        dimAlpha: CGFloat,
        dropTarget: Bool,
        dragPhase: CGFloat,
        dragging: Bool,
        editing: Bool,
        searchMatch: Bool,
        activeSearch: Bool,
        alphaScale: CGFloat = 1
    ) {
        if dragging {
            NSGraphicsContext.saveGraphicsState()
            let transform = NSAffineTransform()
            transform.translateX(by: rect.midX, yBy: rect.midY)
            transform.scale(by: 1.035)
            transform.translateX(by: -rect.midX, yBy: -rect.midY)
            transform.concat()
        }
        defer {
            if dragging { NSGraphicsContext.restoreGraphicsState() }
        }
        var fill: NSColor
        var textColor: NSColor
        if let hex = node.colorHex {
            fill = NSColor(hex: hex)
            textColor = fill.isLight ? NSColor(hex: "#1E1E1E") : .white
        } else {
            switch level {
            case 0:
                fill = theme.rootFill
                textColor = theme.rootText
            case 1:
                fill = theme.branchFill
                textColor = theme.branchText
            default:
                fill = theme.nodeFill
                textColor = theme.nodeText
            }
        }

        let alpha: CGFloat = (dimmed ? dimAlpha : 1) * alphaScale
        let radius: CGFloat = level == 0 ? 15 : (level == 1 ? 12 : 11)
        let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)

        if dragging {
            NSGraphicsContext.saveGraphicsState()
            let shadow = NSShadow()
            shadow.shadowColor = NSColor.black.withAlphaComponent(theme.isDark ? 0.5 : 0.24)
            shadow.shadowBlurRadius = 20
            shadow.shadowOffset = CGSize(width: 0, height: 7)
            shadow.set()
            fill.withAlphaComponent(alpha).setFill()
            path.fill()
            NSGraphicsContext.restoreGraphicsState()
        }

        if level == 0 {
            NSGraphicsContext.saveGraphicsState()
            if !dragging {
                let shadow = NSShadow()
                shadow.shadowColor = NSColor.black.withAlphaComponent(theme.isDark ? 0.35 : 0.12)
                shadow.shadowBlurRadius = 14
                shadow.shadowOffset = CGSize(width: 0, height: 4)
                shadow.set()
            }
            fill.withAlphaComponent(alpha).setFill()
            path.fill()
            NSGraphicsContext.restoreGraphicsState()
        } else {
            fill.withAlphaComponent(alpha).setFill()
            path.fill()
        }

        if level != 0 || node.colorHex != nil {
            theme.border.withAlphaComponent(alpha).setStroke()
            path.lineWidth = 1
            path.stroke()
        }

        if selected {
            // 描边压在节点边界内侧：选中 / 编辑不会让节点看起来“变大一圈”，
            // 文字相对位置也就不会跟着跳。
            let ring = NSBezierPath(
                roundedRect: rect.insetBy(dx: 1, dy: 1),
                xRadius: max(radius - 1, 2),
                yRadius: max(radius - 1, 2)
            )
            theme.accent.withAlphaComponent(alpha).setStroke()
            ring.lineWidth = 2
            ring.stroke()
        }

        if searchMatch {
            let inset: CGFloat = activeSearch ? -5.5 : -3.5
            let ring = NSBezierPath(
                roundedRect: rect.insetBy(dx: inset, dy: inset),
                xRadius: radius + abs(inset),
                yRadius: radius + abs(inset)
            )
            theme.accent.withAlphaComponent(activeSearch ? 1 : 0.5).setStroke()
            ring.lineWidth = activeSearch ? 2.6 : 1.4
            if activeSearch {
                ring.setLineDash([6, 3], count: 2, phase: dragPhase)
            }
            ring.stroke()
        }

        if dropTarget {
            let ring = NSBezierPath(roundedRect: rect.insetBy(dx: -5, dy: -5), xRadius: radius + 4, yRadius: radius + 4)
            theme.accent.withAlphaComponent(0.85).setStroke()
            ring.lineWidth = 2
            ring.setLineDash([5, 3], count: 2, phase: dragPhase)
            ring.stroke()
        }

        // 文字布局与就地编辑器共用，保证位置一致
        let textLayout = NodeMeasurer.textLayout(for: node, in: rect, level: level)
        if let iconName = node.icon,
           let iconRect = textLayout.iconRect,
           let image = symbolImage(name: iconName, box: iconRect.size, color: textColor, alpha: alpha) {
            // 位图本身已经是图标的原始比例，这里按实际尺寸居中放置，不再拉伸
            let drawRect = CGRect(
                x: iconRect.midX - image.size.width / 2,
                y: iconRect.midY - image.size.height / 2,
                width: image.size.width,
                height: image.size.height
            )
            NSGraphicsContext.saveGraphicsState()
            let flip = NSAffineTransform()
            flip.translateX(by: 0, yBy: drawRect.midY * 2)
            flip.scaleX(by: 1, yBy: -1)
            flip.concat()
            image.draw(in: drawRect, from: .zero, operation: .sourceOver, fraction: 1)
            NSGraphicsContext.restoreGraphicsState()
        }

        // 编辑中由输入控件负责文字，画布只保留图标、背景和边框
        if editing { return }

        let string: NSAttributedString
        if alpha == 1 {
            string = cachedText(
                NodeMeasurer.displayText(node),
                font: textLayout.font,
                color: textColor,
                alignment: textLayout.alignment
            )
        } else {
            string = makeText(
                NodeMeasurer.displayText(node),
                font: textLayout.font,
                color: textColor.withAlphaComponent(alpha),
                alignment: textLayout.alignment
            )
        }
        string.draw(with: textLayout.textRect, options: [.usesLineFragmentOrigin, .usesFontLeading])

        // 笔记标记：贴在文字后面、与文字垂直居中，比角落里的点更容易被看到。
        // 内容卡片已经摊开时就不再点这个点，免得一个孤零零的小圆点留在文字旁边。
        if NodeMeasurer.hasNote(node), !node.showsContent {
            let diameter = NodeMeasurer.noteDotDiameter
            let gap = NodeMeasurer.noteDotGap
            let dotRect = CGRect(
                x: textLayout.textRect.minX + textLayout.measuredSize.width + gap,
                y: textLayout.textRect.midY - diameter / 2,
                width: diameter,
                height: diameter
            )
            theme.accent.withAlphaComponent(0.95 * alpha).setFill()
            NSBezierPath(ovalIn: dotRect).fill()
        }
    }

    private struct TextCacheKey: Hashable {
        let text: String
        let fontName: String
        let pointSize: CGFloat
        let traits: UInt32
        let colorHex: String
        let alignment: Int
    }

    private static var textCache: [TextCacheKey: NSAttributedString] = [:]
    private static var textCacheCost = 0

    private static func cachedText(
        _ text: String,
        font: NSFont,
        color: NSColor,
        alignment: NSTextAlignment
    ) -> NSAttributedString {
        let key = TextCacheKey(
            text: text,
            fontName: font.fontName,
            pointSize: font.pointSize,
            traits: font.fontDescriptor.symbolicTraits.rawValue,
            colorHex: color.hexString,
            alignment: alignment.rawValue
        )
        if let cached = textCache[key] { return cached }
        let string = makeText(text, font: font, color: color, alignment: alignment)
        let cost = text.utf16.count * 2 + 128
        guard cost <= 8_000_000 else { return string }
        if textCache.count > 600 || textCacheCost + cost > 8_000_000 {
            textCache.removeAll(keepingCapacity: true)
            textCacheCost = 0
        }
        textCache[key] = string
        textCacheCost += cost
        return string
    }

    private static func makeText(
        _ text: String,
        font: NSFont,
        color: NSColor,
        alignment: NSTextAlignment
    ) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byWordWrapping
        paragraph.alignment = alignment
        return NSAttributedString(
            string: text,
            attributes: [
                .font: font,
                .foregroundColor: color,
                .paragraphStyle: paragraph
            ]
        )
    }

    private static var symbolCache: [String: NSImage] = [:]
    private static var symbolCacheCost = 0

    /// 把 SF Symbol 栅格化成位图再上色。
    /// `box` 是图标可占用的矩形：内部按符号原始比例等比缩放并居中，绝不做非等比拉伸。
    /// SF Symbols 的宽高比在 0.64~1.78 之间浮动，直接塞进正方形会让竖长的符号变矮、
    /// 横宽的符号变瘦，这是节点里图标看起来"比例不对"的根因。
    private static func symbolImage(name: String, box: CGSize, color: NSColor, alpha: CGFloat) -> NSImage? {
        guard box.width > 0, box.height > 0 else { return nil }
        let cacheKey = "\(name)|\(Int((box.width * 100).rounded()))x\(Int((box.height * 100).rounded()))|\(color.hexString)|\(alpha)"
        if let cached = symbolCache[cacheKey] { return cached }

        guard let base = NSImage(systemSymbolName: name, accessibilityDescription: nil) else { return nil }
        // 这里只能用单色配置：paletteColors 会把 xmark.circle.fill 等符号的
        // 负空间（圆里的 X / 对勾）当成第二层填成同色，渲染出来就是一个实心黑圆。
        let configuration = NSImage.SymbolConfiguration(pointSize: box.height, weight: .medium)
        guard let symbol = base.withSymbolConfiguration(configuration) else { return nil }

        let natural = symbol.size
        guard natural.width > 0, natural.height > 0 else { return nil }
        let scale = min(box.width / natural.width, box.height / natural.height)
        let glyph = CGSize(width: natural.width * scale, height: natural.height * scale)
        guard glyph.width > 0.5, glyph.height > 0.5 else { return nil }

        // 长边固定 160px（对应 Retina 下的清晰度），短边按比例，小符号也不会糊
        let longSide: CGFloat = 160
        let maxExtent = max(glyph.width, glyph.height)
        let pixelWidth = max(Int((longSide * glyph.width / maxExtent).rounded()), 1)
        let pixelHeight = max(Int((longSide * glyph.height / maxExtent).rounded()), 1)

        guard let representation = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelWidth,
            pixelsHigh: pixelHeight,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { return nil }
        representation.size = NSSize(width: glyph.width, height: glyph.height)

        guard let context = NSGraphicsContext(bitmapImageRep: representation) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        NSColor.clear.setFill()
        NSRect(origin: .zero, size: glyph).fill()
        symbol.draw(
            in: NSRect(origin: .zero, size: glyph),
            from: .zero,
            operation: .sourceOver,
            fraction: 1
        )
        // 保留单色渲染出的镂空，再按节点文字色整体着色（sourceIn 只影响已有像素）
        color.withAlphaComponent(alpha).setFill()
        NSRect(origin: .zero, size: glyph).fill(using: .sourceIn)
        NSGraphicsContext.restoreGraphicsState()

        let image = NSImage(size: NSSize(width: glyph.width, height: glyph.height))
        image.addRepresentation(representation)
        let cost = pixelWidth * pixelHeight * 4
        if symbolCache.count > 300 || symbolCacheCost + cost > 40_000_000 {
            symbolCache.removeAll()
            symbolCacheCost = 0
        }
        symbolCache[cacheKey] = image
        symbolCacheCost += cost
        return image
    }

}

private extension NSColor {
    var isLight: Bool {
        guard let color = usingColorSpace(.sRGB) else { return true }
        let luminance = 0.299 * color.redComponent + 0.587 * color.greenComponent + 0.114 * color.blueComponent
        return luminance > 0.62
    }
}
