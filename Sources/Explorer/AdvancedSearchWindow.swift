import AppKit
import ExplorerCore

/// The popup next to the path bar. Search closes it and moves the results to the main window.
final class AdvancedSearchWindow: NSWindowController, NSWindowDelegate {
    var onSearch: ((AdvancedSearchRequest) -> Void)?

    private let form = AdvancedSearchForm()
    private let activeDirectory: URL

    init(query: String, regex: Bool, root: URL, hiddenDirectories: Bool) {
        activeDirectory = root
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 440, height: 360),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = L10n.advancedSearch
        super.init(window: window)
        window.delegate = self
        window.contentView = form
        form.queryField.stringValue = query
        form.regexCheck.state = regex ? .on : .off
        form.rootField.stringValue = root.path
        form.hiddenCheck.state = hiddenDirectories ? .on : .off
        form.systemCheck.state = .off
        form.filesCheck.state = .off
        form.subdirsCheck.state = .off
        form.subdirsCheck.target = self
        form.subdirsCheck.action = #selector(subdirsChanged(_:))
        form.searchButton.target = self
        form.searchButton.action = #selector(search(_:))
        form.searchButton.keyEquivalent = "\r"
        resize()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func present(beside parent: NSWindow?) {
        resize()
        guard let window else { return }
        if let parent {
            let size = window.frame.size
            window.setFrameOrigin(NSPoint(
                x: parent.frame.midX - size.width / 2,
                y: parent.frame.midY - size.height / 2
            ))
            parent.addChildWindow(window, ordered: .above)
        }
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(form.queryField)
    }

    func windowWillClose(_ notification: Notification) {
        guard let window, let parent = window.parent else { return }
        parent.removeChildWindow(window)
    }

    @objc private func subdirsChanged(_ sender: Any?) {
        form.showsPatterns = form.subdirsCheck.state == .on
        resize()
    }

    @objc private func search(_ sender: Any?) {
        guard let root = PathInput.resolve(form.rootField.stringValue, relativeTo: activeDirectory),
              directoryExists(root) else {
            form.showError(L10n.pathMissing)
            resize()
            return
        }
        let subdirs = form.subdirsCheck.state == .on
        let request = AdvancedSearchRequest(
            query: form.queryField.stringValue,
            regex: form.regexCheck.state == .on,
            root: root,
            searchSubdirectories: subdirs,
            include: subdirs ? form.includeField.stringValue : "",
            exclude: subdirs ? form.excludeField.stringValue : "",
            hiddenDirectories: form.hiddenCheck.state == .on,
            systemDirectories: form.systemCheck.state == .on,
            searchInsideFiles: form.filesCheck.state == .on
        )
        guard AdvancedSearch.isValid(request) else {
            form.showError(L10n.invalidRegex)
            resize()
            return
        }
        onSearch?(request)
        window?.close()
    }

    private func directoryExists(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && isDirectory.boolValue
    }

    private func resize() {
        let height = form.preferredHeight(width: 440)
        window?.setContentSize(NSSize(width: 440, height: height))
    }
}

final class AdvancedSearchForm: NSView {
    let queryLabel = NSTextField(labelWithString: L10n.searchQuery)
    let queryField = NSTextField()
    let regexCheck = NSButton(checkboxWithTitle: L10n.regex, target: nil, action: nil)
    let rootLabel = NSTextField(labelWithString: L10n.rootDirectory)
    let rootField = NSTextField()
    let subdirsCheck = NSButton(checkboxWithTitle: L10n.searchSubdirectories, target: nil, action: nil)
    let includeLabel = NSTextField(labelWithString: L10n.include)
    let includeField = NSTextField()
    let excludeLabel = NSTextField(labelWithString: L10n.exclude)
    let excludeField = NSTextField()
    let hiddenCheck = NSButton(checkboxWithTitle: L10n.hiddenDirectories, target: nil, action: nil)
    let systemCheck = NSButton(checkboxWithTitle: L10n.systemDirectories, target: nil, action: nil)
    let filesCheck = NSButton(checkboxWithTitle: L10n.searchInsideFiles, target: nil, action: nil)
    let errorLabel = NSTextField(labelWithString: "")
    let searchButton = NSButton(title: L10n.search, target: nil, action: nil)

    var showsPatterns = false

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        for label in [queryLabel, rootLabel, includeLabel, excludeLabel] {
            label.font = .systemFont(ofSize: 13)
            label.textColor = .labelColor
            addSubview(label)
        }
        for field in [queryField, rootField, includeField, excludeField] {
            field.isBezeled = true
            field.bezelStyle = .roundedBezel
            field.font = .systemFont(ofSize: 13)
            field.focusRingType = .none
            field.lineBreakMode = .byTruncatingHead
            addSubview(field)
        }
        rootField.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        for check in [regexCheck, subdirsCheck, hiddenCheck, systemCheck, filesCheck] {
            let title = check.title
            check.controlSize = .small
            check.font = .systemFont(ofSize: 12)
            check.setButtonType(.switch)
            check.title = title
            addSubview(check)
        }
        errorLabel.font = .systemFont(ofSize: 11)
        errorLabel.textColor = .systemRed
        errorLabel.lineBreakMode = .byTruncatingTail
        errorLabel.isHidden = true
        addSubview(errorLabel)
        searchButton.bezelStyle = .rounded
        searchButton.controlSize = .regular
        searchButton.font = .systemFont(ofSize: 13)
        addSubview(searchButton)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func showError(_ text: String) {
        errorLabel.stringValue = text
        errorLabel.isHidden = false
        needsLayout = true
    }

    func preferredHeight(width: CGFloat) -> CGFloat {
        frame = NSRect(x: 0, y: 0, width: width, height: 800)
        layout()
        return searchButton.frame.maxY + 16
    }

    override func layout() {
        super.layout()
        let width = bounds.width
        var y: CGFloat = 16
        func placeLabel(_ label: NSTextField) {
            label.isHidden = false
            label.frame = NSRect(x: 16, y: y, width: width - 32, height: 16)
            y += 20
        }
        func placeField(_ field: NSTextField) {
            field.isHidden = false
            field.frame = NSRect(x: 16, y: y, width: width - 32, height: 24)
            y += 32
        }
        func placeCheck(_ check: NSButton) {
            check.frame = NSRect(x: 16, y: y, width: width - 32, height: 18)
            y += 26
        }
        placeLabel(queryLabel)
        placeField(queryField)
        placeCheck(regexCheck)
        placeLabel(rootLabel)
        placeField(rootField)
        placeCheck(subdirsCheck)
        includeLabel.isHidden = !showsPatterns
        includeField.isHidden = !showsPatterns
        excludeLabel.isHidden = !showsPatterns
        excludeField.isHidden = !showsPatterns
        if showsPatterns {
            placeLabel(includeLabel)
            placeField(includeField)
            placeLabel(excludeLabel)
            placeField(excludeField)
        }
        placeCheck(hiddenCheck)
        placeCheck(systemCheck)
        placeCheck(filesCheck)
        if !errorLabel.isHidden {
            errorLabel.frame = NSRect(x: 16, y: y, width: width - 32, height: 16)
            y += 22
        }
        searchButton.sizeToFit()
        let buttonWidth = max(searchButton.frame.width + 20, 84)
        searchButton.frame = NSRect(x: width - 16 - buttonWidth, y: y, width: buttonWidth, height: 26)
    }
}
