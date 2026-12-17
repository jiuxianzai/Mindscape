import AppKit
import SwiftUI

/// 回收站浮层。
///
/// 用窗口内的浮层而不是系统 sheet：sheet 必须点按钮才能关，点旁边的遮罩没有任何反应。
/// 这里点遮罩、按 Esc、点「完成」都能关掉。
struct TrashDialog: View {
    @Environment(AppModel.self) private var app
    var onClose: () -> Void

    @State private var confirmingEmpty = false

    var body: some View {
        ZStack {
            Color.black.opacity(0.26)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture(perform: onClose)
                .accessibilityHidden(true)

            panel
                .transition(.scale(scale: 0.98).combined(with: .opacity))
        }
        .transition(.opacity)
    }

    private var panel: some View {
        VStack(spacing: 0) {
            header
            Divider()
            content
        }
        .frame(width: 560, height: 440)
        .background(Color(nsColor: .windowBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.24), radius: 26, y: 12)
        // 浮层打开时把第一响应者从画布上抢过来，空格 / 回车不会穿透到背后的节点；
        // Esc 也由这个视图直接处理，隐藏按钮的 cancelAction 在无边框浮层里不生效。
        .background(DialogFocusCatcher(onEscape: onClose, escapeEnabled: !confirmingEmpty))
        .accessibilityAddTraits(.isModal)
        .alert("清空回收站？", isPresented: $confirmingEmpty) {
            Button("取消", role: .cancel) {}
            Button("清空", role: .destructive) {
                app.emptyTrash()
            }
        } message: {
            Text("回收站里的 \(app.trashDocuments.count) 张导图将被彻底删除，无法恢复。")
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("回收站")
                    .font(.system(size: 15, weight: .semibold))
                Text("删除的导图会保留在这里，可随时恢复。")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("清空回收站…", role: .destructive) {
                confirmingEmpty = true
            }
            .controlSize(.small)
            .disabled(app.trashDocuments.isEmpty)

            Button("完成") { onClose() }
                .keyboardShortcut(.defaultAction)

        }
        .padding(16)
    }

    @ViewBuilder
    private var content: some View {
        if app.trashDocuments.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "trash")
                    .font(.system(size: 26))
                    .foregroundStyle(.tertiary)
                Text("回收站是空的")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List {
                ForEach(app.trashDocuments) { record in
                    row(for: record)
                }
            }
            .listStyle(.inset)
            .scrollContentBackground(.hidden)
        }
    }

    private func row(for record: DocumentRecord) -> some View {
        HStack(spacing: 10) {
            Image(systemName: record.layout.symbol)
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(record.title)
                    .font(.system(size: 12.5, weight: .medium))
                Text("删除于 \(record.deletedAt.map { RelativeDate.short($0) } ?? "—")")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("恢复") { app.restoreDocument(record.id) }
                .controlSize(.small)
            Button("彻底删除", role: .destructive) {
                app.deletePermanently(record.id)
            }
            .controlSize(.small)
        }
        .padding(.vertical, 3)
    }
}

/// 把键盘焦点从画布上抢过来，并吞掉按键。
/// 否则浮层打开时按空格 / 回车会落到背后画布的节点上。
/// 关闭时把焦点还给打开前的那个响应者（画布、搜索框都算），还不了就退回画布。
struct DialogFocusCatcher: NSViewRepresentable {
    var onEscape: () -> Void
    var escapeEnabled: Bool

    func makeNSView(context: Context) -> NSView {
        let view = FocusView()
        view.onEscape = onEscape
        view.escapeEnabled = escapeEnabled
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        guard let view = nsView as? FocusView else { return }
        view.onEscape = onEscape
        view.escapeEnabled = escapeEnabled
    }

    final class FocusView: NSView {
        /// 打开浮层前拿着键盘的那个视图 / 编辑器
        private weak var previousResponder: NSResponder?
        var onEscape: (() -> Void)?
        var escapeEnabled = true

        override var acceptsFirstResponder: Bool { true }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            if previousResponder == nil, !(window.firstResponder is FocusView) {
                previousResponder = window.firstResponder
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.window === window else { return }
                window.makeFirstResponder(self)
            }
        }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            if newWindow == nil, let window {
                var restored = false
                if let previous = previousResponder,
                   let view = previous as? NSView,
                   view.window === window {
                    restored = window.makeFirstResponder(previous)
                }
                if !restored {
                    // 原来的响应者已经不在这个窗口上了：退回画布
                    DispatchQueue.main.async {
                        NotificationCenter.default.post(
                            name: .mindscapeRestoreCanvasFocus,
                            object: nil
                        )
                    }
                }
            }
            super.viewWillMove(toWindow: newWindow)
        }

        override func keyDown(with event: NSEvent) {
            // Esc 关闭浮层；确认框弹着的时候不关，留给确认框自己处理。
            if event.keyCode == 53, escapeEnabled {
                onEscape?()
                return
            }
            // 其余按键直接吞掉，不要让它们穿透到背后的画布。
        }
    }
}
