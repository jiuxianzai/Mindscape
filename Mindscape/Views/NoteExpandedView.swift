import AppKit
import SwiftUI

/// 大窗备注的目标；sheet(item:) 需要 Identifiable。
struct ExpandedNoteTarget: Identifiable, Equatable {
    let id: UUID
}

/// 备注大窗：直接编辑，和右侧面板共用同一份 Markdown 与实时渲染。
struct NoteExpandedView: View {
    @Bindable var editor: MapEditor
    let nodeID: UUID
    @Environment(\.dismiss) private var dismiss
    @State private var focusToken = 0

    private var node: MindNode? { editor.map.node(nodeID) }
    private var isSummary: Bool { !editor.map.children(of: nodeID).isEmpty }
    private var note: String { node?.note ?? "" }

    private var noteBinding: Binding<String> {
        Binding(
            get: { editor.map.node(nodeID)?.note ?? "" },
            set: { editor.setNote($0, for: nodeID) }
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            editorArea
            footer
        }
        .frame(width: 820, height: 620)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                focusToken += 1
            }
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "arrow.up.left.and.arrow.down.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.accentColor)
                .frame(width: 24, height: 24)
                .background(
                    Color.accentColor.opacity(0.12),
                    in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                )

            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: node?.text ?? "")
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(1)
                Text(isSummary ? String(localized: "总结") : String(localized: "备注"))
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 12)

            Button {
                dismiss()
            } label: {
                Text("完成")
                    .font(.system(size: 11.5, weight: .medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .keyboardShortcut(.return, modifiers: [.command])
            .help(String(localized: "⌘↩ 完成"))

            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
            .help(String(localized: "关闭"))
            .accessibilityLabel(Text(String(localized: "关闭")))
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
    }

    private var editorArea: some View {
        ZStack(alignment: .topLeading) {
            LiveMarkdownEditor(
                text: noteBinding,
                focusToken: focusToken,
                syncToken: editor.undoRedoToken,
                onFocus: { _ in },
                onFocusChange: { _ in }
            )
            .padding(10)
            .background(
                Color(nsColor: .textBackgroundColor),
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
            )

            if note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text("直接输入 Markdown，这里会实时渲染")
                    .font(.system(size: 12))
                    .foregroundStyle(.tertiary)
                    .padding(.leading, 24)
                    .padding(.top, 22)
                    .allowsHitTesting(false)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var footer: some View {
        HStack {
            Text("Markdown 实时渲染 · 修改会自动保存 · ⌘↩ 完成")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
            Spacer()
        }
        .padding(.horizontal, 18)
        .padding(.bottom, 12)
    }
}
