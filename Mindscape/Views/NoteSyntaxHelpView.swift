import SwiftUI

/// 「备注」标题栏 info 图标的 Markdown 语法提示。
struct NoteSyntaxHelpView: View {
    private struct Example: Identifiable {
        let syntax: String
        let label: String
        var id: String { syntax }
    }

    private let examples: [Example] = [
        Example(syntax: "**粗体**", label: "粗体"),
        Example(syntax: "*斜体*", label: "斜体"),
        Example(syntax: "~~删除线~~", label: "删除线"),
        Example(syntax: "`代码`", label: "行内代码"),
        Example(syntax: "[文字](url)", label: "链接"),
        Example(syntax: "# 标题", label: "标题"),
        Example(syntax: "- 列表", label: "列表"),
        Example(syntax: "> 引用", label: "引用"),
        Example(syntax: "```代码块```", label: "代码块"),
        Example(syntax: "==文字==", label: "背景高亮")
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                Image(systemName: "info.circle")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                Text("Markdown 语法提示")
                    .font(.system(size: 12, weight: .semibold))
            }

            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 6) {
                ForEach(examples) { example in
                    GridRow {
                        Text(verbatim: example.syntax)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.primary)
                        Text(LocalizedStringKey(example.label))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Divider()

            Text("背景高亮：==文字== 默认黄色；=={红}文字== 可换色（黄/橙/红/绿/蓝/紫/粉/灰）。目前只支持背景高亮，不支持文字颜色。")
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Text("光标所在行显示源码，其余行实时渲染")
                .font(.system(size: 10.5))
                .foregroundStyle(.tertiary)
        }
        .padding(14)
        .frame(width: 320)
    }
}
