import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.openSettings) private var openSettings
    @State private var columnVisibility: NavigationSplitViewVisibility = .all

    var body: some View {
        @Bindable var app = app
        NavigationSplitView(columnVisibility: $columnVisibility) {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 230, ideal: 272, max: 340)
        } detail: {
            Group {
                if let editor = app.editor {
                    WorkspaceView(editor: editor)
                        .id(editor.map.id)
                } else {
                    EmptyStateView()
                }
            }
            .frame(minWidth: 560, minHeight: 420)
        }
        .tint(Color(nsColor: NSColor(hex: "#C26A4A")))
        .overlay(alignment: .top) {
            if app.updates.shouldShowBanner {
                UpdateBanner()
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.2), value: app.updates.shouldShowBanner)
        // 浮层打开时把底下的窗口内容（含工具栏）一起禁用，避免点到后面的按钮
        .disabled(app.isTrashPresented)
        .overlay {
            if app.isTrashPresented {
                TrashDialog { app.isTrashPresented = false }
            }
        }
        .animation(.easeOut(duration: 0.16), value: app.isTrashPresented)
        .onDisappear {
            // 窗口关掉时浮层状态不该跟着 AppModel 活下去，
            // 否则再打开窗口会看到一个「开着浮层、底下全禁用」的界面
            app.isTrashPresented = false
        }
        .task {
            app.applyAppearance()
            AgentCoordinator.shared.attach(app: app)
            // 等主窗口稳定后再问，避免首启弹窗和窗口创建抢焦点。
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            app.updates.presentAutoCheckConsentIfNeeded {
                AgentOnboarding.presentIfNeeded {
                    FirstRunPromptCoordinator.shared.finish()
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .mindscapeOpenAgentSettings)) { _ in
            openSettings()
        }
        .alert("提示", isPresented: Binding(
            get: { app.startupError != nil },
            set: { if !$0 { app.startupError = nil } }
        )) {
            Button("好") { app.startupError = nil }
        } message: {
            Text(app.startupError ?? "")
        }
    }
}
