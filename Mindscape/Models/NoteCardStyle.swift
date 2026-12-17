import AppKit

/// 画布上备注卡片的取色。
///
/// 默认跟随主题；节点设置了备注背景色时，从该颜色推导出一整套卡片配色：
/// 浅色主题调成粉彩纸、深色主题压成深色卡片，文字和 Markdown 颜色按对比度重新取色，
/// 保证 8 套主题 × 6 种颜色下正文、链接、高亮都清楚。
struct NoteCardStyle {
    let fill: NSColor
    let border: NSColor
    let text: NSColor
    let tagText: NSColor
    let accent: NSColor
    let palette: NoteMarkdown.Palette
    let quoteFill: NSColor
    let quoteBar: NSColor
    /// 卡片底色是深色还是浅色（决定高亮用深色底还是粉彩底）。
    let isDark: Bool
    /// 缓存键：主题 + 颜色 + 备注/总结。
    let cacheKey: String
}

enum NoteColorPalette {
    /// 备注背景可选颜色，和节点颜色共用一套色相。
    static let hexes = ["#E8836B", "#E6B450", "#7FB89A", "#7BA7D9", "#A28BC9", "#4A4A52"]
}

private enum NoteCardStyleCache {
    static var styles: [String: NoteCardStyle] = [:]
}

extension MapTheme {
    /// 取一张备注卡片的配色。`colorHex` 为 nil / 非法值时回退到主题默认配色。
    func noteCardStyle(colorHex: String?, isSummary: Bool) -> NoteCardStyle {
        let normalized = NSColor.validHex(colorHex)
        let key = "\(id)|\(normalized ?? "")|\(isSummary ? "summary" : "note")"
        if let cached = NoteCardStyleCache.styles[key] { return cached }

        let style: NoteCardStyle
        if let normalized {
            style = customNoteCardStyle(base: NSColor(hex: normalized), isSummary: isSummary, key: key)
        } else {
            style = defaultNoteCardStyle(isSummary: isSummary, key: key)
        }
        if NoteCardStyleCache.styles.count > 256 {
            NoteCardStyleCache.styles.removeAll(keepingCapacity: true)
        }
        NoteCardStyleCache.styles[key] = style
        return style
    }

    private func defaultNoteCardStyle(isSummary: Bool, key: String) -> NoteCardStyle {
        NoteCardStyle(
            fill: isSummary ? contentSummaryFill : contentCardFill,
            border: contentCardBorder,
            text: contentCardText,
            tagText: contentCardTagText,
            accent: accent,
            palette: noteMarkdownPalette,
            quoteFill: isDark ? NSColor(hex: "#24211D") : NSColor(hex: "#F3EFE6"),
            quoteBar: isDark ? NSColor(hex: "#4B453C") : NSColor(hex: "#DAD2C3"),
            isDark: isDark,
            cacheKey: key
        )
    }

    private func customNoteCardStyle(base: NSColor, isSummary: Bool, key: String) -> NoteCardStyle {
        let baseFill = isSummary ? contentSummaryFill : contentCardFill
        // 浅色主题：把颜色调成粉彩纸；深色主题：压成深色卡片。
        // 总结卡比备注卡再实一点，和默认卡片保持同样的层次。
        let fill: NSColor
        if isDark {
            fill = Self.mix(base, baseFill, fraction: isSummary ? 0.70 : 0.78)
        } else {
            fill = Self.mix(base, baseFill, fraction: isSummary ? 0.64 : 0.72)
        }
        let lightFill = fill.relativeLuminance > 0.35
        let baseText = lightFill ? NSColor(hex: "#1E1E1E") : NSColor.white
        let accent = Self.readableAccent(base: base, on: fill, lightFill: lightFill)
        let palette = NoteMarkdown.Palette(
            isDark: !lightFill,
            body: baseText.withAlphaComponent(0.92),
            secondary: baseText.withAlphaComponent(0.84),
            code: baseText.withAlphaComponent(0.94),
            codeBackground: baseText.withAlphaComponent(lightFill ? 0.07 : 0.16),
            link: accent,
            marker: accent,
            rule: baseText.withAlphaComponent(lightFill ? 0.16 : 0.25),
            highlightText: baseText
        )
        return NoteCardStyle(
            fill: fill,
            border: Self.mix(contentCardBorder, base, fraction: 0.4),
            text: baseText.withAlphaComponent(0.92),
            tagText: baseText.withAlphaComponent(0.84),
            accent: accent,
            palette: palette,
            quoteFill: Self.mix(fill, baseText, fraction: 0.06),
            quoteBar: Self.mix(fill, baseText, fraction: 0.28),
            isDark: !lightFill,
            cacheKey: key
        )
    }

    /// 从底色出发，朝黑 / 白方向调，直到和卡片底色的对比度达到 4.5。
    private static func readableAccent(base: NSColor, on fill: NSColor, lightFill: Bool) -> NSColor {
        let target: NSColor = lightFill ? .black : .white
        var result = base
        var fraction: CGFloat = 0
        while result.contrastRatio(with: fill) < 4.5 && fraction < 1 {
            fraction = min(fraction + 0.06, 1)
            result = mix(base, target, fraction: fraction)
        }
        return result
    }
}
