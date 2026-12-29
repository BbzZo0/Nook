import AppKit

private final class QueryField: NSTextField {
    override var needsPanelToBecomeKey: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {
        window?.makeKey()
        super.mouseDown(with: event)
    }
}

private final class SearchTable: NSTableView {
    override var acceptsFirstResponder: Bool { false }
}

private final class SearchSelection: NSTableRowView {
    override func drawSelection(in dirtyRect: NSRect) {
        NSColor.ink(0xFFFFFF, 0.115).setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 0, dy: 1), xRadius: 10, yRadius: 10).fill()
    }
}

private final class SearchCell: NSTableCellView {
    private let glyph = NSImageView()
    private let name = label("", 13, .mainInk, .medium)
    private let kind = label("", 11, .quietInk)

    init(width: CGFloat) {
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: 38))
        identifier = .init("search-cell")
        glyph.frame = CGRect(x: 9, y: 9, width: 20, height: 20)
        glyph.imageScaling = .scaleNone
        name.frame = CGRect(x: 37, y: 10, width: width-102, height: 18)
        kind.frame = CGRect(x: width-58, y: 11, width: 46, height: 16)
        kind.alignment = .right
        [glyph, name, kind].forEach(addSubview)
    }
    required init?(coder: NSCoder) { fatalError() }

    func show(_ hit: SearchHit) {
        glyph.image = symbol(hit.icon, 14, .quietInk, .medium)
        name.stringValue = hit.title
        kind.stringValue = hit.scope.rawValue
        toolTip = hit.title
    }
}

final class SearchPanel: Canvas, NSTextFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
    static let height: CGFloat = 272
    weak var owner: Dashboard?
    let session: SearchSession
    let field: NSTextField = QueryField()
    let table: NSTableView = SearchTable()
    var hits: [SearchHit] { session.hits }
    private let bar = Canvas(frame: .zero)
    private var scope = SearchScope.all
    private let scopes = Canvas(frame: .zero)
    private let scroll = NSScrollView()
    private let message = label("", 13, .quietInk)
    private let status = label("", 11, .quietInk)
    private let hint = label("", 11, .quietInk)
    private var selectedID: UUID?

    init(owner: Dashboard) {
        self.owner = owner
        session = SearchSession(owner.store)
        let width = owner.bounds.width - 36
        super.init(frame: CGRect(x: 18, y: 67, width: width, height: Self.height))
        bar.frame = CGRect(x: 0, y: 7, width: width, height: 36)
        let glass = NSImageView(frame: .init(x: 9, y: 8, width: 20, height: 20))
        glass.image = symbol("magnifyingglass", 14, .quietInk, .medium)
        field.frame = CGRect(x: 36, y: 9, width: width - 76, height: 20)
        field.font = .systemFont(ofSize: 14)
        field.isBezeled = false
        field.drawsBackground = false
        field.textColor = .mainInk
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.focusRingType = .none
        field.delegate = self
        field.setAccessibilityLabel("全局搜索")
        field.unregisterDraggedTypes()
        let close = ActionButton("关闭搜索（Esc）", "xmark", 11, .quietInk)
        close.frame = CGRect(x: width-34, y: 3, width: 30, height: 30)
        close.onPress = { [weak owner] in owner?.endSearch() }
        [glass, field, close].forEach(bar.addSubview)
        scopes.frame = CGRect(x: 0, y: 48, width: width, height: 30)
        let step = (width-4) / CGFloat(SearchScope.allCases.count)
        for (i, category) in SearchScope.allCases.enumerated() {
            let choice = ShelfBar.Choice(category.rawValue)
            let x = (CGFloat(i) * step).rounded()
            choice.frame = .init(x: 2+x, y: 2, width: (CGFloat(i+1) * step).rounded()-x, height: 26)
            choice.state = category == .all ? .on : .off
            choice.setAccessibilitySelected(category == .all)
            choice.onPress = { [weak self] in self?.changeScope(category) }
            scopes.addSubview(choice)
        }
        scroll.frame = .init(x: 0, y: 81, width: width, height: 152)
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.autohidesScrollers = true
        table.style = .plain
        table.headerView = nil
        table.intercellSpacing = .zero
        table.backgroundColor = .clear
        table.rowHeight = 38
        table.focusRingType = .none
        table.usesAutomaticRowHeights = false
        let column = NSTableColumn(identifier: .init("search"))
        column.width = width
        column.resizingMask = [.autoresizingMask]
        table.addTableColumn(column)
        table.frame.size.width = width
        table.delegate = self
        table.dataSource = self
        table.target = self
        table.action = #selector(clickRow)
        scroll.documentView = table
        message.frame = CGRect(x: 0, y: 146, width: width, height: 20)
        message.alignment = .center
        status.frame = CGRect(x: 6, y: 240, width: width-149, height: 17)
        hint.frame = CGRect(x: width-145, y: 240, width: 139, height: 17)
        hint.alignment = .right
        [bar, scopes, scroll, message, status, hint].forEach(addSubview)
        session.changed = { [weak self] in self?.updateResults() }
        refresh()
    }
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        EntryBox.drawPane(in: bar.frame)
        NSColor.ink(0xFFFFFF, 0.055).setFill()
        NSBezierPath(roundedRect: scopes.frame, xRadius: 15, yRadius: 15).fill()
    }

    func focusQuery() {
        window?.makeKey()
        window?.makeFirstResponder(field)
    }
    func stop() {
        session.stop()
        field.delegate = nil
        table.dataSource = nil
        table.delegate = nil
    }

    func changeScope(_ newScope: SearchScope) {
        guard newScope != scope else { focusQuery(); return }
        scope = newScope
        for (button, category) in zip(scopes.subviews, SearchScope.allCases) {
            (button as? ShelfBar.Choice)?.state = category == scope ? .on : .off
            button.setAccessibilitySelected(category == scope)
        }
        refresh()
        focusQuery()
    }
    func refresh() {
        selectedID = nil
        field.placeholderString = scope == .all ? "搜索 Nook" : "搜索" + scope.rawValue + (scope == .shots ? "文字" : "")
        session.update(field.stringValue, scope: scope)
    }

    func controlTextDidChange(_ obj: Notification) {
        guard (field.currentEditor() as? NSTextView)?.hasMarkedText() != true else { return }
        refresh()
    }

    private func updateResults() {
        let selection = selectedID
        table.reloadData()
        scroll.isHidden = hits.isEmpty
        message.isHidden = !hits.isEmpty
        if !hits.isEmpty {
            let row = hits.firstIndex { $0.id == selection } ?? 0
            select(row)
        } else if session.query.isEmpty {
            switch session.scope {
            case .shots: message.stringValue = "输入截图中的文字，在本机识别"
            case .groups: message.stringValue = "输入工作组名称或组内文件名"
            default: message.stringValue = "输入关键词，多个词用空格隔开"
            }
        } else if session.matching { message.stringValue = "正在搜索…" }
        else if let scan = session.scanStatus { message.stringValue = scan }
        else { message.stringValue = "没有找到匹配项" }
        let count = hits.isEmpty ? "" : "\(hits.count) 个结果"
        if session.query.isEmpty { status.stringValue = "仅搜索 Nook 中的内容" }
        else if let scan = session.scanStatus, !hits.isEmpty { status.stringValue = count + "  ·  " + scan }
        else { status.stringValue = count }
        if hits.isEmpty { hint.stringValue = "Esc  关闭" }
    }

    private func select(_ row: Int) {
        guard hits.indices.contains(row) else { return }
        selectedID = hits[row].id
        table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        table.scrollRowToVisible(row)
        let action: String
        switch hits[row].scope {
        case .text: action = "复制"
        case .groups: action = "整组暂存"
        default: action = "定位"
        }
        hint.stringValue = "↑↓  选择     ↩  " + action
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        guard !textView.hasMarkedText() else { return false }
        switch command {
        case #selector(NSResponder.moveUp(_:)): select(max(0, table.selectedRow-1))
        case #selector(NSResponder.moveDown(_:)): select(min(hits.count-1, table.selectedRow+1))
        case #selector(NSResponder.cancelOperation(_:)): owner?.endSearch()
        case #selector(NSResponder.insertNewline(_:)): accept(table.selectedRow)
        default: return false
        }
        return true
    }

    @objc private func clickRow() { accept(table.clickedRow) }
    func accept(_ row: Int) {
        guard hits.indices.contains(row) else { return }
        owner?.openResult(hits[row])
    }

    func numberOfRows(in tableView: NSTableView) -> Int { hits.count }
    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        let id = NSUserInterfaceItemIdentifier("search-selection")
        let view = tableView.makeView(withIdentifier: id, owner: self) as? SearchSelection ?? SearchSelection()
        view.identifier = id
        return view
    }
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard hits.indices.contains(row) else { return nil }
        let cell = tableView.makeView(withIdentifier: .init("search-cell"), owner: self) as? SearchCell ??
            SearchCell(width: tableView.bounds.width)
        cell.show(hits[row])
        return cell
    }
}
