import SwiftUI

/// 备注编辑器是 SwiftUI TextEditor，这里只弱持有它底层的 NSTextView，
/// 工具栏要读选区、改文字时用。
private final class WeakNoteTextView {
    weak var view: NSTextView?
}

private struct NoteToolbarWidthPreference: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

struct InspectorView: View {
    @Bindable var editor: MapEditor
    var onShowHistory: () -> Void = {}

    @State private var showLayoutPicker = false
    @State private var showLinkEditor = false
    @State private var linkText = ""
    @State private var noteTextView = WeakNoteTextView()
    @State private var noteToolbarWidth: CGFloat = 0
    @State private var noteFocusToken = 0
    @State private var expandedNote: ExpandedNoteTarget?
    @State private var showNoteHelp = false
    @FocusState private var noteFieldFocused: Bool
    @State private var snapshotFeedback: String?
    @State private var snapshotFeedbackIcon = "checkmark.circle.fill"
    @State private var snapshotFeedbackTask: Task<Void, Never>?

    private var selectedNode: MindNode? {
        guard editor.selection.count == 1, let id = editor.selection.first else { return nil }
        return editor.map.node(id)
    }

    private let accent = Color(nsColor: NSColor(hex: "#C26A4A"))
    private let paletteHexes = NoteColorPalette.hexes
    private let actionColumns = [
        GridItem(.flexible(), spacing: 6),
        GridItem(.flexible(), spacing: 6)
    ]

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if editor.selection.count > 1 {
                        batchContent
                    } else if let node = selectedNode {
                        nodeContent(node)
                    } else {
                        documentContent
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(Color(nsColor: .windowBackgroundColor).opacity(0.32))
        .frame(minWidth: 250)
        .overlay(alignment: .bottom) {
            if let snapshotFeedback {
                Label(snapshotFeedback, systemImage: snapshotFeedbackIcon)
                    .font(.system(size: 10.5, weight: .medium))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(.regularMaterial, in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08)))
                    .padding(.bottom, 14)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.18), value: snapshotFeedback)
        .sheet(item: $expandedNote) { target in
            NoteExpandedView(editor: editor, nodeID: target.id)
        }
        .onReceive(NotificationCenter.default.publisher(for: .mindscapeEditNote)) { note in
            guard let id = note.userInfo?["nodeID"] as? UUID,
                  editor.selection == [id] else { return }
            // 等属性面板切换到该节点后再聚焦，否则焦点会落在旧视图上
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) {
                noteFocusToken += 1
            }
        }
        .onChange(of: noteFieldFocused) { _, focused in
            guard focused, let textView = NSApp.keyWindow?.firstResponder as? NSTextView else { return }
            noteTextView.view = textView
        }
        .onDisappear {
            snapshotFeedbackTask?.cancel()
        }
    }

    private var header: some View {
        HStack {
            Text("属性")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)
                .tracking(0.4)
            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
    }

    // MARK: - Node

    private func nodeContent(_ node: MindNode) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 7) {
                sectionLabel("节点文字")
                TextField("节点文字", text: Binding(
                    get: { editor.map.node(node.id)?.text ?? "" },
                    set: { editor.setText($0, for: node.id) }
                ), axis: .vertical)
                .textFieldStyle(.plain)
                .lineLimit(1...4)
                .font(.system(size: 13.5))
                .padding(9)
                .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }

            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 6) {
                    sectionLabel("备注")
                    Spacer(minLength: 8)
                    Button {
                        showNoteHelp.toggle()
                    } label: {
                        Image(systemName: "info.circle")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 20, height: 20)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(String(localized: "Markdown 语法提示"))
                    .accessibilityLabel(Text(String(localized: "Markdown 语法提示")))
                    .popover(isPresented: $showNoteHelp, arrowEdge: .bottom) {
                        NoteSyntaxHelpView()
                    }
                    Button {
                        expandedNote = ExpandedNoteTarget(id: node.id)
                    } label: {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 20, height: 20)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(String(localized: "放大查看备注"))
                    .accessibilityLabel(Text(String(localized: "放大查看备注")))
                }
                MarkdownInspectorToolbar(
                    onAction: applyNoteMarkdown,
                    onLink: openLinkEditor,
                    width: noteToolbarWidth > 0 ? noteToolbarWidth : nil
                )
                .popover(isPresented: $showLinkEditor, arrowEdge: .bottom) {
                    linkEditorPopover
                }

                LiveMarkdownEditor(
                    text: Binding(
                        get: { editor.map.node(node.id)?.note ?? "" },
                        set: { editor.setNote($0, for: node.id) }
                    ),
                    focusToken: noteFocusToken,
                    syncToken: editor.undoRedoToken,
                    onFocus: { textView in
                        noteTextView.view = textView
                        noteFieldFocused = true
                    },
                    onFocusChange: { focused in
                        noteFieldFocused = focused
                    }
                )
                .frame(height: 200)
                .padding(6)
                .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("在画布上展示备注")
                            .font(.system(size: 11.5))
                        Text("画布右侧显示成内容卡片")
                            .font(.system(size: 9.5))
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 6)
                    Toggle("", isOn: Binding(
                        get: { editor.map.node(node.id)?.showsContent ?? false },
                        set: { editor.setShowsContent($0, for: node.id) }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .disabled(editor.map.node(node.id)?.note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
                }
                .padding(.top, 2)

                if node.showsContent {
                    VStack(alignment: .leading, spacing: 7) {
                        sectionLabel("备注背景")
                        HStack(spacing: 8) {
                            noteColorSwatch(hex: nil, current: node.noteColorHex, id: node.id)
                            ForEach(paletteHexes, id: \.self) { hex in
                                noteColorSwatch(hex: hex, current: node.noteColorHex, id: node.id)
                            }
                        }
                        Text("只影响画布上的备注卡片")
                            .font(.system(size: 9.5))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.top, 2)
                }
            }
            .background(
                GeometryReader { proxy in
                    Color.clear.preference(key: NoteToolbarWidthPreference.self, value: proxy.size.width)
                }
            )
            .onPreferenceChange(NoteToolbarWidthPreference.self) { width in
                if abs(width - noteToolbarWidth) > 0.5 {
                    noteToolbarWidth = width
                }
            }

            IconPickerView(editor: editor, node: node)

            VStack(alignment: .leading, spacing: 8) {
                sectionLabel("颜色")
                HStack(spacing: 8) {
                    colorSwatch(hex: nil, current: node.colorHex, id: node.id)
                    ForEach(paletteHexes, id: \.self) { hex in
                        colorSwatch(hex: hex, current: node.colorHex, id: node.id)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 7) {
                sectionLabel("操作")
                LazyVGrid(columns: actionColumns, spacing: 6) {
                    actionButton("添加子主题", icon: "plus") {
                        editor.addChild(to: node.id)
                    }
                    actionButton("添加同级主题", icon: "arrow.turn.down.right") {
                        editor.addSibling(after: node.id)
                    }
                    actionButton("复制子树", icon: "doc.on.doc") {
                        editor.copySelection()
                    }
                    actionButton("创建副本", icon: "plus.square.on.square") {
                        editor.duplicateSelection()
                    }
                    actionButton(
                        node.collapsed ? "展开" : "折叠",
                        icon: node.collapsed ? "chevron.down" : "chevron.right",
                        enabled: !editor.map.children(of: node.id).isEmpty
                    ) {
                        editor.toggleCollapse(node.id)
                    }
                    actionButton(
                        "删除节点",
                        icon: "trash",
                        destructive: true,
                        enabled: !editor.map.rootIDs.contains(node.id) || editor.map.rootIDs.count > 1
                    ) {
                        editor.delete(id: node.id)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                sectionLabel("信息")
                infoRow("节点数", value: "\(editor.map.nodes.count)")
                infoRow("更新", value: RelativeDate.short(editor.map.updatedAt))
            }
        }
    }

    // MARK: - Batch

    private var batchColorValues: Set<String> {
        Set(editor.selectedNodes.map { $0.colorHex ?? "" })
    }

    private var batchNoteColorValues: Set<String> {
        Set(editor.selectedNodes.map { $0.noteColorHex ?? "" })
    }

    private var batchIconValues: Set<String> {
        Set(editor.selectedNodes.map { $0.icon ?? "" })
    }

    private var batchIcon: String? {
        let values = batchIconValues
        guard values.count == 1, let value = values.first, !value.isEmpty else { return nil }
        return value
    }

    private var batchContent: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 5) {
                Text("已选择 \(editor.selection.count) 个节点")
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                Text("批量修改会作为一次操作撤销。")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: 8) {
                sectionLabel("批量颜色")
                HStack(spacing: 8) {
                    batchColorSwatch(hex: nil)
                    ForEach(paletteHexes, id: \.self) { hex in
                        batchColorSwatch(hex: hex)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                sectionLabel("批量备注背景")
                HStack(spacing: 8) {
                    batchNoteColorSwatch(hex: nil)
                    ForEach(paletteHexes, id: \.self) { hex in
                        batchNoteColorSwatch(hex: hex)
                    }
                }
                Text("只影响画布上的备注卡片")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
            }

            IconPickerView(
                editor: editor,
                nodeIDs: Array(editor.selection),
                currentIcon: batchIcon
            )

            VStack(alignment: .leading, spacing: 7) {
                sectionLabel("操作")
                LazyVGrid(columns: actionColumns, spacing: 6) {
                    actionButton("复制所选", icon: "doc.on.doc") {
                        editor.copySelection()
                    }
                    actionButton("创建副本", icon: "plus.square.on.square") {
                        editor.duplicateSelection()
                    }
                    actionButton("折叠 / 展开", icon: "chevron.up.chevron.down") {
                        editor.toggleCollapse(ids: editor.selection)
                    }
                    actionButton("删除所选", icon: "trash", destructive: true) {
                        editor.deleteSelection()
                    }
                }
            }

            if editor.map.layout == .free {
                VStack(alignment: .leading, spacing: 7) {
                    sectionLabel("对齐与等距")
                    LazyVGrid(columns: actionColumns, spacing: 6) {
                        ForEach(MapEditor.FreeArrangement.allCases) { option in
                            actionButton(
                                option.title,
                                icon: option.symbol,
                                enabled: !option.needsThree || editor.selection.count >= 3
                            ) {
                                let frames = LayoutEngine.layout(editor.map).frames
                                editor.arrangeSelection(option, frames: frames)
                            }
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                sectionLabel("信息")
                infoRow("节点数", value: "\(editor.map.nodes.count)")
                infoRow("已选", value: "\(editor.selection.count)")
            }
        }
    }

    private func swatch(
        hex: String?,
        isSelected: Bool,
        fill: Color,
        help: String,
        accessibilityLabel: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .fill(fill)
                    .frame(width: 19, height: 19)
                    .overlay(Circle().strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.5))
                if isSelected {
                    Circle()
                        .strokeBorder(Color.white, lineWidth: 2)
                        .frame(width: 12, height: 12)
                }
                if hex == nil {
                    Image(systemName: "xmark")
                        .font(.system(size: 7, weight: .bold))
                        .foregroundStyle(.secondary)
                }
            }
            .overlay(
                Circle()
                    .strokeBorder(Color(nsColor: NSColor(hex: "#C26A4A")), lineWidth: isSelected ? 1.6 : 0)
                    .frame(width: 23, height: 23)
            )
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func batchColorSwatch(hex: String?) -> some View {
        let values = batchColorValues
        let isSelected = values.count == 1 && values.first == (hex ?? "")
        return swatch(
            hex: hex,
            isSelected: isSelected,
            fill: hex.map { Color(nsColor: NSColor(hex: $0)) } ?? Color.primary.opacity(0.08),
            help: hex == nil ? "恢复默认颜色" : "应用到所选节点",
            accessibilityLabel: hex == nil
                ? String(localized: "默认颜色")
                : String(format: String(localized: "颜色：%@"), colorName(for: hex))
        ) {
            editor.setColor(hex, for: editor.selection)
        }
    }

    private func noteSwatchFill(hex: String?) -> Color {
        if let hex {
            return Color(nsColor: editor.theme.noteCardStyle(colorHex: hex, isSummary: false).fill)
        }
        return Color(nsColor: editor.theme.contentCardFill)
    }

    private func noteColorSwatch(hex: String?, current: String?, id: UUID) -> some View {
        let isSelected = (hex ?? "").uppercased() == (current ?? "").uppercased()
        return swatch(
            hex: hex,
            isSelected: isSelected,
            fill: noteSwatchFill(hex: hex),
            help: hex == nil ? "恢复默认备注背景" : "使用该颜色作为备注卡片背景",
            accessibilityLabel: hex == nil
                ? String(localized: "默认背景")
                : String(format: String(localized: "备注背景：%@"), colorName(for: hex))
        ) {
            editor.setNoteColor(hex, for: id)
        }
    }

    private func batchNoteColorSwatch(hex: String?) -> some View {
        let values = batchNoteColorValues
        let isSelected = values.count == 1 && values.first?.uppercased() == (hex ?? "").uppercased()
        return swatch(
            hex: hex,
            isSelected: isSelected,
            fill: noteSwatchFill(hex: hex),
            help: hex == nil ? "恢复默认备注背景" : "应用到所选节点的备注背景",
            accessibilityLabel: hex == nil
                ? String(localized: "默认背景")
                : String(format: String(localized: "备注背景：%@"), colorName(for: hex))
        ) {
            editor.setNoteColor(hex, for: editor.selection)
        }
    }

    // MARK: - Document

    private var documentContent: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 5) {
                Text(editor.map.title)
                    .font(.system(size: 16, weight: .semibold, design: .rounded))
                    .lineLimit(3)
                Text("\(editor.map.nodes.count) 个节点")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 6) {
                sectionLabel("文档信息")
                infoRow("创建", value: RelativeDate.full(editor.map.createdAt))
                infoRow("更新", value: RelativeDate.short(editor.map.updatedAt))
            }

            VStack(alignment: .leading, spacing: 7) {
                sectionLabel("布局")
                layoutPickerButton
            }

            if editor.map.layout == .mindMap {
                VStack(alignment: .leading, spacing: 7) {
                    sectionLabel("分支排列")
                    Picker("分支排列", selection: Binding(
                        get: { editor.map.resolvedMindMapLayoutMode },
                        set: { editor.setMindMapLayoutMode($0) }
                    )) {
                        ForEach(MindMapLayoutMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .controlSize(.small)
                    Text(editor.map.resolvedMindMapLayoutMode.subtitle)
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("拖动节点可调整左右换边和上下顺序，子节点会跟随移动")
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                sectionLabel("主题")
                // 直接铺成两列网格：当前浅色/深色外观对应的主题完整显示，
                // 不会因为菜单滚动只看到选中项附近的几个。
                ThemePickerGrid(selectedID: editor.map.themeID) { themeID in
                    editor.setTheme(themeID)
                }
                Text("浅色 / 深色主题分别保存")
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 7) {
                sectionLabel("操作")
                LazyVGrid(columns: actionColumns, spacing: 6) {
                    actionButton("适配画布", icon: "arrow.up.left.and.arrow.down.right") {
                        editor.requestFit()
                    }
                    actionButton("历史版本", icon: "clock.arrow.circlepath") {
                        onShowHistory()
                    }
                }
                actionButton("创建快照", icon: "camera") {
                    let success = editor.createSnapshot()
                    showSnapshotFeedback(
                        success ? String(localized: "快照已创建") : String(localized: "创建快照失败"),
                        success: success
                    )
                }
            }
        }
    }

    // MARK: - Markdown toolbar

    private func activeNoteTextView() -> NSTextView? {
        if let view = noteTextView.view, view.window != nil {
            return view
        }
        guard noteFieldFocused,
              let view = NSApp.keyWindow?.firstResponder as? NSTextView else { return nil }
        noteTextView.view = view
        return view
    }

    private func applyNoteMarkdown(_ action: MarkdownAction) {
        guard let node = selectedNode, let textView = activeNoteTextView() else { return }
        let edit = MarkdownFormatting.apply(action, to: textView.string, selection: textView.selectedRange())
        applyNoteEdit(edit, to: textView, nodeID: node.id)
    }

    private func applyNoteEdit(_ edit: MarkdownEdit, to textView: NSTextView, nodeID: UUID) {
        if textView.string != edit.text {
            let font = textView.font ?? NSFont.systemFont(ofSize: 12.5)
            let color = textView.textColor ?? NSColor.labelColor
            textView.string = edit.text
            textView.font = font
            textView.textColor = color
            textView.textStorage?.addAttributes(
                [.font: font, .foregroundColor: color],
                range: NSRange(location: 0, length: (edit.text as NSString).length)
            )
            editor.setNote(edit.text, for: nodeID)
        }
        textView.setSelectedRange(edit.selection)
        textView.window?.makeFirstResponder(textView)
        noteFieldFocused = true
        noteTextView.view = textView
    }

    private func openLinkEditor() {
        guard let textView = activeNoteTextView() else { return }
        noteTextView.view = textView
        linkText = ""
        showLinkEditor = true
    }

    private var normalizedLink: URL? {
        let trimmed = linkText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let url = URL(string: trimmed), let scheme = url.scheme, !scheme.isEmpty {
            if (scheme == "http" || scheme == "https") && url.host == nil { return nil }
            return url
        }
        return URL(string: "https://\(trimmed)")
    }

    private func commitLink() {
        guard let url = normalizedLink,
              let node = selectedNode,
              let textView = noteTextView.view else {
            showLinkEditor = false
            return
        }
        let edit = MarkdownFormatting.apply(.link(url), to: textView.string, selection: textView.selectedRange())
        applyNoteEdit(edit, to: textView, nodeID: node.id)
        showLinkEditor = false
        DispatchQueue.main.async {
            textView.window?.makeFirstResponder(textView)
        }
    }

    private var linkEditorPopover: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("插入链接")
                .font(.system(size: 12, weight: .semibold))
            TextField("https://example.com", text: $linkText)
                .textFieldStyle(.roundedBorder)
                .frame(width: 240)
                .onSubmit { commitLink() }
            HStack {
                Spacer()
                Button("取消") { showLinkEditor = false }
                Button("插入") { commitLink() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(normalizedLink == nil)
            }
        }
        .padding(12)
    }

    private func showSnapshotFeedback(_ message: String, success: Bool) {
        snapshotFeedbackTask?.cancel()
        snapshotFeedbackIcon = success ? "checkmark.circle.fill" : "exclamationmark.circle.fill"
        snapshotFeedback = message
        snapshotFeedbackTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.8))
            guard !Task.isCancelled else { return }
            withAnimation {
                snapshotFeedback = nil
            }
        }
    }

    // MARK: - Controls

    private var layoutPickerButton: some View {
        Button {
            showLayoutPicker.toggle()
        } label: {
            pickerLabel(icon: "square.grid.2x2", title: editor.map.layout.title)
        }
        .buttonStyle(.plain)
        .popover(isPresented: $showLayoutPicker, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(MapLayout.allCases) { layout in
                    Button {
                        editor.setLayout(layout)
                        showLayoutPicker = false
                    } label: {
                        pickerOption(
                            title: layout.title,
                            icon: layout.symbol,
                            selected: editor.map.layout == layout
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(6)
            .frame(width: 200)
        }
    }

    private func pickerLabel(icon: String, title: String) -> some View {
        HStack(spacing: 6) {
            Text(title)
                .font(.system(size: 11.5, weight: .medium))
                .lineLimit(1)
            Spacer(minLength: 0)
            Image(systemName: icon)
                .font(.system(size: 10.5, weight: .medium))
            Image(systemName: "chevron.up.chevron.down")
                .font(.system(size: 8.5, weight: .semibold))
                .foregroundStyle(.secondary)
        }
        .foregroundStyle(Color.primary.opacity(0.78))
        .padding(.horizontal, 9)
        .frame(height: 28)
        .frame(maxWidth: .infinity)
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
    }

    private func pickerOption(title: String, icon: String?, selected: Bool) -> some View {
        HStack(spacing: 8) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 14)
            }
            Text(title)
                .font(.system(size: 11.5))
                .foregroundStyle(.primary)
            Spacer(minLength: 0)
            if selected {
                Image(systemName: "checkmark")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(accent)
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 27)
        .contentShape(Rectangle())
    }

    private func actionButton(
        _ title: String,
        icon: String,
        destructive: Bool = false,
        enabled: Bool = true,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Text(title.l10n)
                    .font(.system(size: 11.5, weight: .medium))
                    .lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: icon)
                    .font(.system(size: 10.5, weight: .medium))
            }
            .foregroundStyle(destructive ? Color.red : Color.primary.opacity(0.78))
            .padding(.horizontal, 9)
            .frame(height: 28)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(destructive ? Color.red.opacity(0.07) : Color.primary.opacity(0.045))
            )
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
    }

    private func colorSwatch(hex: String?, current: String?, id: UUID) -> some View {
        let isSelected = (hex ?? "") == (current ?? "")
        return swatch(
            hex: hex,
            isSelected: isSelected,
            fill: hex.map { Color(nsColor: NSColor(hex: $0)) } ?? Color.primary.opacity(0.08),
            help: hex == nil ? "默认颜色" : "使用该颜色",
            accessibilityLabel: hex == nil
                ? String(localized: "默认颜色")
                : String(format: String(localized: "颜色：%@"), colorName(for: hex))
        ) {
            editor.setColor(hex, for: id)
        }
    }

    private func colorName(for hex: String?) -> String {
        switch hex?.uppercased() {
        case "#E8836B": return String(localized: "珊瑚")
        case "#E6B450": return String(localized: "琥珀")
        case "#7FB89A": return String(localized: "薄荷")
        case "#7BA7D9": return String(localized: "天蓝")
        case "#A28BC9": return String(localized: "紫罗兰")
        case "#4A4A52": return String(localized: "石墨")
        default: return hex ?? String(localized: "默认颜色")
        }
    }

    private func infoRow(_ label: String, value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label.l10n)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .font(.system(size: 11, weight: .medium))
                .lineLimit(1)
        }
    }

    private func sectionLabel(_ text: String) -> some View {
        Text(text.l10n)
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(.secondary)
            .textCase(.uppercase)
            .tracking(0.4)
    }
}
