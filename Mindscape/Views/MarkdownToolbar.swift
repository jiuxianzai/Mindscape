import AppKit
import SwiftUI

private enum MarkdownToolbarStyle {
    static let accent = Color(nsColor: NSColor(hex: "#C26A4A"))
    static let buttonSize = CGSize(width: 26, height: 24)
}

/// 工具条按钮的即时悬浮提示。系统 .help 有一两秒延迟，这里补一个立刻出现的。
private struct MarkdownHoverTooltip: ViewModifier {
    let text: String
    let visible: Bool

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .top) {
                if visible {
                    Text(text)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.5)
                        )
                        .fixedSize()
                        .offset(y: -24)
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }
            }
            .zIndex(visible ? 10 : 0)
            .animation(.easeOut(duration: 0.1), value: visible)
    }
}

struct MarkdownToolButton: View {
    let symbol: String
    let help: String
    var active = false
    var action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11.5, weight: .semibold))
                .frame(width: MarkdownToolbarStyle.buttonSize.width, height: MarkdownToolbarStyle.buttonSize.height)
                .foregroundStyle(active ? MarkdownToolbarStyle.accent : Color.primary.opacity(0.74))
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(hovering ? Color.primary.opacity(0.08) : Color.clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .modifier(MarkdownHoverTooltip(text: help, visible: hovering))
        .help(help)
        .accessibilityLabel(Text(help))
    }
}

struct MarkdownHighlightMenu: View {
    var help: String = String(localized: "背景高亮")
    var onPick: (NoteMarkdown.HighlightColor) -> Void
    @State private var hovering = false

    var body: some View {
        Menu {
            ForEach(NoteMarkdown.HighlightColor.allCases, id: \.rawValue) { color in
                Button {
                    onPick(color)
                } label: {
                    Label {
                        Text(String(format: String(localized: "%@高亮"), color.title))
                    } icon: {
                        Image(systemName: "rectangle.fill")
                            .foregroundStyle(Color(nsColor: color.fill(isDark: false)))
                    }
                }
            }
        } label: {
            HStack(spacing: 2) {
                Image(systemName: "highlighter")
                    .font(.system(size: 11.5, weight: .semibold))
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(Color(nsColor: NoteMarkdown.HighlightColor.yellow.fill(isDark: false)))
                    .frame(width: 6, height: 4)
            }
            .foregroundStyle(Color.primary.opacity(0.74))
            .frame(width: 28, height: MarkdownToolbarStyle.buttonSize.height)
            .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .onHover { hovering = $0 }
        .modifier(MarkdownHoverTooltip(text: help, visible: hovering))
        .help(help)
        .accessibilityLabel(Text(help))
    }
}

struct MarkdownHeadingMenu: View {
    var onPick: (Int) -> Void
    @State private var hovering = false

    var body: some View {
        Menu {
            ForEach(1...3, id: \.self) { level in
                Button("H\(level)") { onPick(level) }
            }
        } label: {
            Text("H")
                .font(.system(size: 11.5, weight: .bold))
                .foregroundStyle(Color.primary.opacity(0.74))
                .frame(width: MarkdownToolbarStyle.buttonSize.width, height: MarkdownToolbarStyle.buttonSize.height)
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .onHover { hovering = $0 }
        .modifier(MarkdownHoverTooltip(text: String(localized: "标题"), visible: hovering))
        .help(String(localized: "标题"))
        .accessibilityLabel(Text(String(localized: "标题")))
    }
}

/// 备注工具栏的自适应排版：一行塞到塞不下再换行，行内按剩余空间轻微拉开；
/// 所有行都从左边起排，不居中。
private struct MarkdownToolbarFlow: Layout {
    var spacing: CGFloat = 2
    var maxJustifiedSpacing: CGFloat = 6

    private struct Row {
        var indices: [Int] = []
        var sizes: [CGSize] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func rows(subviews: Subviews, maxWidth: CGFloat) -> [Row] {
        var rows: [Row] = []
        var current = Row()

        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let nextWidth = current.indices.isEmpty ? size.width : current.width + spacing + size.width
            if !current.indices.isEmpty && nextWidth > maxWidth {
                rows.append(current)
                current = Row()
            }

            if current.indices.isEmpty {
                current.width = size.width
            } else {
                current.width += spacing + size.width
            }
            current.indices.append(index)
            current.sizes.append(size)
            current.height = max(current.height, size.height)
        }

        if !current.indices.isEmpty {
            rows.append(current)
        }
        return rows
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let proposedWidth = proposal.width ?? .infinity
        let rows = rows(subviews: subviews, maxWidth: proposedWidth)
        let intrinsicWidth = rows.map(\.width).max() ?? 0
        let width = proposedWidth.isFinite ? proposedWidth : intrinsicWidth
        let height = rows.reduce(0) { $0 + $1.height }
            + CGFloat(max(rows.count - 1, 0)) * spacing
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let rows = rows(subviews: subviews, maxWidth: bounds.width)
        var y = bounds.minY

        for row in rows {
            let extra = max(0, bounds.width - row.width)
            let gap: CGFloat
            if row.indices.count > 1 {
                gap = min(maxJustifiedSpacing, spacing + extra / CGFloat(row.indices.count - 1))
            } else {
                gap = spacing
            }

            var x = bounds.minX

            for (slot, index) in row.indices.enumerated() {
                let size = row.sizes[slot]
                subviews[index].place(
                    at: CGPoint(x: x, y: y + (row.height - size.height) / 2),
                    proposal: ProposedViewSize(size)
                )
                x += size.width + gap
            }
            y += row.height + spacing
        }
    }
}

struct MarkdownInspectorToolbar: View {
    var onAction: (MarkdownAction) -> Void
    var onLink: () -> Void
    var width: CGFloat?

    var body: some View {
        MarkdownToolbarFlow(spacing: 2) {
            MarkdownToolButton(symbol: "bold", help: String(localized: "加粗")) { onAction(.bold) }
            MarkdownToolButton(symbol: "italic", help: String(localized: "斜体")) { onAction(.italic) }
            MarkdownToolButton(symbol: "strikethrough", help: String(localized: "删除线")) { onAction(.strikethrough) }
            MarkdownHighlightMenu { onAction(.highlight($0)) }
            MarkdownToolButton(
                symbol: "chevron.left.forwardslash.chevron.right",
                help: String(localized: "行内代码")
            ) { onAction(.inlineCode) }
            MarkdownToolButton(symbol: "link", help: String(localized: "链接"), action: onLink)
            MarkdownHeadingMenu { onAction(.heading($0)) }
            MarkdownToolButton(symbol: "list.bullet", help: String(localized: "无序列表")) { onAction(.bulletList) }
            MarkdownToolButton(symbol: "list.number", help: String(localized: "有序列表")) { onAction(.orderedList) }
            MarkdownToolButton(symbol: "text.quote", help: String(localized: "引用")) { onAction(.quote) }
            MarkdownToolButton(symbol: "curlybraces.square", help: String(localized: "代码块")) { onAction(.codeBlock) }
            MarkdownToolButton(symbol: "eraser", help: String(localized: "清空格式")) { onAction(.clearFormatting) }
        }
        .padding(3)
        .frame(width: width, alignment: .leading)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}
