import AppKit

struct MapTheme: Identifiable, Hashable {
    let id: String
    let name: String
    let isDark: Bool
    let showsGrid: Bool

    let background: NSColor
    let backgroundBottom: NSColor
    let grid: NSColor
    let rootFill: NSColor
    let rootText: NSColor
    let branchFill: NSColor
    let branchText: NSColor
    let nodeFill: NSColor
    let nodeText: NSColor
    let border: NSColor
    let connector: NSColor
    let accent: NSColor

    static let defaultThemeID = "paper"

    private static func theme(
        id: String,
        name: String,
        isDark: Bool,
        showsGrid: Bool,
        bg: String,
        bgBottom: String? = nil,
        grid: String,
        rootFill: String,
        rootText: String,
        branchFill: String,
        branchText: String,
        nodeFill: String,
        nodeText: String,
        border: String,
        connector: String,
        accent: String
    ) -> MapTheme {
        MapTheme(
            id: id,
            name: name,
            isDark: isDark,
            showsGrid: showsGrid,
            background: NSColor(hex: bg),
            backgroundBottom: NSColor(hex: bgBottom ?? bg),
            grid: NSColor(hex: grid),
            rootFill: NSColor(hex: rootFill),
            rootText: NSColor(hex: rootText),
            branchFill: NSColor(hex: branchFill),
            branchText: NSColor(hex: branchText),
            nodeFill: NSColor(hex: nodeFill),
            nodeText: NSColor(hex: nodeText),
            border: NSColor(hex: border),
            connector: NSColor(hex: connector),
            accent: NSColor(hex: accent)
        )
    }

    static let all: [MapTheme] = [
        theme(
            id: "paper", name: String(localized: "纸白"), isDark: false, showsGrid: true,
            bg: "#FAF8F4", bgBottom: "#F4F1EB", grid: "#E7E1D7",
            rootFill: "#23211E", rootText: "#FBFAF7",
            branchFill: "#F0EBE2", branchText: "#3B3733",
            nodeFill: "#FFFFFF", nodeText: "#3B3733",
            border: "#E5DED2", connector: "#C5BBA9", accent: "#C26A4A"
        ),
        theme(
            id: "midnight", name: String(localized: "深空"), isDark: true, showsGrid: true,
            bg: "#0E0F13", bgBottom: "#12141A", grid: "#22252D",
            rootFill: "#F1F2F6", rootText: "#0E0F13",
            branchFill: "#1E2129", branchText: "#E8E9EF",
            nodeFill: "#191B22", nodeText: "#D9DBE4",
            border: "#2A2E38", connector: "#3E4453", accent: "#7C9CFF"
        ),
        theme(
            id: "morandi", name: String(localized: "莫兰迪"), isDark: false, showsGrid: true,
            bg: "#F1EFEA", bgBottom: "#EAE6DF", grid: "#DDD7CD",
            rootFill: "#6C7A6E", rootText: "#F7F8F5",
            branchFill: "#E5E0D6", branchText: "#3F443D",
            nodeFill: "#FBFAF7", nodeText: "#3F443D",
            border: "#D8D1C5", connector: "#B5AD9F", accent: "#7E8F80"
        ),
        theme(
            id: "corporate", name: String(localized: "商务蓝"), isDark: false, showsGrid: true,
            bg: "#F6F8FC", bgBottom: "#EEF3FA", grid: "#DEE6F1",
            rootFill: "#1E3A5F", rootText: "#FFFFFF",
            branchFill: "#E4EEFA", branchText: "#233A56",
            nodeFill: "#FFFFFF", nodeText: "#2B3A4A",
            border: "#D8E2EE", connector: "#A9BED6", accent: "#2F6FEB"
        ),
        theme(
            id: "blueprint", name: String(localized: "蓝图"), isDark: true, showsGrid: true,
            bg: "#0F2A44", bgBottom: "#0B2238", grid: "#1B3D5C",
            rootFill: "#E9F3FC", rootText: "#0F2A44",
            branchFill: "#173F5F", branchText: "#D9EBFA",
            nodeFill: "#123451", nodeText: "#CFE3F5",
            border: "#2A5478", connector: "#4C7EA3", accent: "#6FB3E0"
        ),
        theme(
            id: "neon", name: String(localized: "霓虹"), isDark: true, showsGrid: false,
            bg: "#0A0A0E", bgBottom: "#0E0E15", grid: "#1C1C26",
            rootFill: "#C8FF4D", rootText: "#0A0A0E",
            branchFill: "#1B1B25", branchText: "#E9E9F2",
            nodeFill: "#14141C", nodeText: "#D7D7E2",
            border: "#2C2C3C", connector: "#4A3D8F", accent: "#C8FF4D"
        ),
        theme(
            id: "sand", name: String(localized: "暖砂"), isDark: false, showsGrid: true,
            bg: "#F7F0E7", bgBottom: "#F1E7DA", grid: "#E6D8C6",
            rootFill: "#8A5A3B", rootText: "#FFF9F2",
            branchFill: "#F0E2D1", branchText: "#4A382B",
            nodeFill: "#FFFCF8", nodeText: "#4A382B",
            border: "#E4D3BF", connector: "#C6AE94", accent: "#C97B4A"
        ),
        theme(
            id: "ink", name: String(localized: "墨线"), isDark: false, showsGrid: false,
            bg: "#F4F4F4", bgBottom: "#EFEFEF", grid: "#E0E0E0",
            rootFill: "#111111", rootText: "#FFFFFF",
            branchFill: "#ECECEC", branchText: "#1A1A1A",
            nodeFill: "#FFFFFF", nodeText: "#2A2A2A",
            border: "#D6D6D6", connector: "#BDBDBD", accent: "#111111"
        )
    ]

    // MARK: - 内容卡片

    /// 内容卡片只在主题内部取色：节点填色和分支填色之间调一个中间调，
    /// 不引入新色相；换主题时卡片跟着换，不会从画面里跳出来。
    var contentCardFill: NSColor {
        // 浅色：一张比画布更白的纸；深色：比画布略亮一档
        Self.mix(isDark ? nodeFill : .white, isDark ? branchFill : background, fraction: isDark ? 0.55 : 0.10, lift: isDark ? 0.03 : 0)
    }

    /// 总结卡比备注卡再实一点，用来区分「一组内容的总结」和「单个节点的备注」。
    var contentSummaryFill: NSColor {
        // 总结卡再往分支色靠一点，和备注卡区分开
        Self.mix(isDark ? nodeFill : .white, branchFill, fraction: isDark ? 0.9 : 0.42, lift: isDark ? 0.05 : 0)
    }

    /// 边框跟着主题走，只朝强调色偏一点点。
    var contentCardBorder: NSColor {
        Self.mix(border, accent, fraction: 0.15)
    }

    var contentCardText: NSColor {
        nodeText.withAlphaComponent(isDark ? 0.86 : 0.84)
    }

    var contentCardTagText: NSColor {
        nodeText.withAlphaComponent(0.42)
    }

    /// 备注里的 Markdown 在卡片上的取色。全部从主题内部推导：
    /// 代码底色用文字色的低透明度版本，盖在备注卡和总结卡上都不会突兀。
    var noteMarkdownPalette: NoteMarkdown.Palette {
        NoteMarkdown.Palette(
            isDark: isDark,
            body: contentCardText,
            secondary: nodeText.withAlphaComponent(isDark ? 0.62 : 0.58),
            code: nodeText.withAlphaComponent(isDark ? 0.92 : 0.88),
            codeBackground: nodeText.withAlphaComponent(isDark ? 0.16 : 0.07),
            link: accent,
            marker: accent.withAlphaComponent(0.85),
            rule: nodeText.withAlphaComponent(isDark ? 0.25 : 0.16),
            highlightText: nodeText
        )
    }

    private static func mix(_ a: NSColor, _ b: NSColor, fraction: CGFloat, lift: CGFloat = 0) -> NSColor {
        guard let lhs = a.usingColorSpace(.sRGB), let rhs = b.usingColorSpace(.sRGB) else { return a }
        let t = min(max(fraction, 0), 1)
        func channel(_ x: CGFloat, _ y: CGFloat) -> CGFloat {
            min(max(x + (y - x) * t + (1 - x) * lift, 0), 1)
        }
        return NSColor(
            srgbRed: channel(lhs.redComponent, rhs.redComponent),
            green: channel(lhs.greenComponent, rhs.greenComponent),
            blue: channel(lhs.blueComponent, rhs.blueComponent),
            alpha: 1
        )
    }

    static func byID(_ id: String) -> MapTheme {
        all.first(where: { $0.id == id }) ?? all[0]
    }
}

/// 浅色外观只显示浅色主题，深色外观只显示深色主题。
/// 每个文件分别记住 pair；未设置时浅色默认纸白、深色默认深空。
enum ThemePolicy {
    static let darkFallbackID = "midnight"
    static let lightFallbackID = "paper"

    static func defaultID(isDark: Bool) -> String {
        isDark ? darkFallbackID : lightFallbackID
    }

    static func allows(_ id: String, isDark: Bool) -> Bool {
        guard let theme = MapTheme.all.first(where: { $0.id == id }) else { return false }
        return theme.isDark == isDark
    }

    static func adjusted(_ id: String, isDark: Bool) -> String {
        allows(id, isDark: isDark) ? id : defaultID(isDark: isDark)
    }
}
