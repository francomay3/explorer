import AppKit
import ExplorerCore

/// The main window's search results. One path per file, filled in as matches are found.
final class SearchResultsController: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    let view = SearchResultsView()
    let tableView = NSTableView()
    var onOpen: ((FileItem) -> Void)?
    var onStop: (() -> Void)?
    var onSelectionChange: (() -> Void)?

    private let scrollView = NSScrollView()
    private var items: [FileItem] = []
    private var root = URL(fileURLWithPath: "/")

    override init() {
        super.init()
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("path"))
        column.title = L10n.name
        column.resizingMask = .autoresizingMask
        column.minWidth = 160
        column.width = 640
        tableView.addTableColumn(column)
        tableView.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        tableView.headerView = nil
        tableView.rowHeight = 22
        tableView.style = .plain
        tableView.usesAlternatingRowBackgroundColors = true
        tableView.allowsMultipleSelection = true
        tableView.allowsEmptySelection = true
        tableView.backgroundColor = .textBackgroundColor
        tableView.intercellSpacing = NSSize(width: 3, height: 2)
        tableView.dataSource = self
        tableView.delegate = self
        tableView.doubleAction = #selector(openRow(_:))
        tableView.target = self
        tableView.setAccessibilityIdentifier("advanced-search-results")

        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = true
        scrollView.backgroundColor = .textBackgroundColor
        scrollView.borderType = .noBorder
        scrollView.documentView = tableView
        view.scrollView = scrollView
        view.addSubview(scrollView)
        view.stopButton.target = self
        view.stopButton.action = #selector(stop(_:))
        view.setRunning(false)
    }

    private var statusQuery = ""
    private var statusRoot = ""
    private var running = false

    func begin(query: String, root: URL, showsPercent: Bool) {
        self.root = root.standardized
        items = []
        tableView.reloadData()
        statusQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        statusRoot = root.path
        running = true
        if showsPercent {
            view.showSearching(query: statusQuery, root: statusRoot, percent: 0)
        } else {
            view.showSearching(query: statusQuery, root: statusRoot)
        }
    }

    func showProgress(_ percent: Int) {
        guard running else { return }
        view.showSearching(query: statusQuery, root: statusRoot, percent: percent)
    }

    func append(_ item: FileItem) {
        items.append(item)
        tableView.insertRows(at: IndexSet(integer: items.count - 1), withAnimation: [])
    }

    func finish() {
        running = false
        view.setRunning(false, count: items.count)
    }

    func numberOfRows(in tableView: NSTableView) -> Int {
        items.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard items.indices.contains(row) else { return nil }
        let item = items[row]
        let id = NSUserInterfaceItemIdentifier("search-path")
        let cell = (tableView.makeView(withIdentifier: id, owner: nil) as? NameCell) ?? NameCell()
        cell.identifier = id
        let path = AdvancedSearch.displayPath(of: item.url, root: root)
        cell.show(name: path, icon: Icons.file(item.url))
        cell.nameField.lineBreakMode = .byTruncatingMiddle
        return cell
    }

    func selectedItems() -> [FileItem] {
        tableView.selectedRowIndexes.compactMap { index in
            items.indices.contains(index) ? items[index] : nil
        }
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        onSelectionChange?()
    }

    @objc private func openRow(_ sender: Any?) {
        let row = tableView.clickedRow
        guard items.indices.contains(row) else { return }
        onOpen?(items[row])
    }

    @objc private func stop(_ sender: Any?) {
        onStop?()
    }
}

final class SearchResultsView: NSView {
    let statusField = NSTextField(labelWithString: "")
    let stopButton = NSButton()
    var scrollView: NSScrollView?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        statusField.font = .systemFont(ofSize: 13)
        statusField.textColor = .secondaryLabelColor
        statusField.lineBreakMode = .byTruncatingTail
        stopButton.title = L10n.stop
        stopButton.bezelStyle = .rounded
        stopButton.controlSize = .small
        stopButton.font = .systemFont(ofSize: 12)
        addSubview(statusField)
        addSubview(stopButton)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func showSearching(query: String, root: String) {
        stopButton.isEnabled = true
        statusField.stringValue = L10n.searching(query: query, root: root)
    }

    func showSearching(query: String, root: String, percent: Int) {
        stopButton.isEnabled = true
        statusField.stringValue = L10n.searching(query: query, root: root, percent: percent)
    }

    func setRunning(_ running: Bool, count: Int = 0) {
        stopButton.isEnabled = running
        if count == 0 {
            statusField.stringValue = L10n.noMatches
        } else {
            statusField.stringValue = L10n.items(count)
        }
    }

    override func layout() {
        super.layout()
        stopButton.sizeToFit()
        let buttonWidth = max(stopButton.frame.width + 12, 64)
        stopButton.frame = NSRect(x: bounds.width - 12 - buttonWidth, y: bounds.height - 28, width: buttonWidth, height: 22)
        statusField.frame = NSRect(x: 12, y: bounds.height - 26, width: max(0, stopButton.frame.minX - 20), height: 18)
        scrollView?.frame = NSRect(x: 0, y: 0, width: bounds.width, height: max(0, bounds.height - 36))
    }
}
