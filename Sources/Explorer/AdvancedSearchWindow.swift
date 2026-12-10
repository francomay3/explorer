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
        let height = form.fittedHeight()
        guard let window else { return }
        window.setContentSize(NSSize(width: 440, height: height))
        // A taller content view is clipped, which leaves the popup blank.
        if let content = window.contentView, abs(content.bounds.height - height) > 0.5 {
            content.setFrameSize(NSSize(width: 440, height: height))
        }
        form.needsLayout = true
        form.layoutSubtreeIfNeeded()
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

    func fittedHeight() -> CGFloat {
        var y = Metrics.pad
        func label() { y += Metrics.label + Metrics.labelGap }
        func field() { y += Metrics.field + Metrics.fieldGap }
        func check() { y += Metrics.check + Metrics.checkGap }
        label(); field(); check()
        label(); field(); check()
        if showsPatterns {
            label(); field()
            label(); field()
        }
        check(); check(); check()
        if !errorLabel.isHidden { y += Metrics.error + Metrics.labelGap }
        y += Metrics.button + Metrics.pad
        return y
    }

    override func layout() {
        super.layout()
        let width = bounds.width
        var top = bounds.height - Metrics.pad
        func placeLabel(_ label: NSTextField) {
            label.isHidden = false
            top -= Metrics.label
            label.frame = NSRect(x: Metrics.pad, y: top, width: width - Metrics.pad * 2, height: Metrics.label)
            top -= Metrics.labelGap
        }
        func placeField(_ field: NSTextField) {
            field.isHidden = false
            top -= Metrics.field
            field.frame = NSRect(x: Metrics.pad, y: top, width: width - Metrics.pad * 2, height: Metrics.field)
            top -= Metrics.fieldGap
        }
        func placeCheck(_ check: NSButton) {
            top -= Metrics.check
            check.frame = NSRect(x: Metrics.pad, y: top, width: width - Metrics.pad * 2, height: Metrics.check)
            top -= Metrics.checkGap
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
            top -= Metrics.error
            errorLabel.frame = NSRect(x: Metrics.pad, y: top, width: width - Metrics.pad * 2, height: Metrics.error)
            top -= Metrics.labelGap
        }
        searchButton.sizeToFit()
        let buttonWidth = max(searchButton.frame.width + 20, 84)
        top -= Metrics.button
        searchButton.frame = NSRect(x: width - Metrics.pad - buttonWidth, y: top, width: buttonWidth, height: Metrics.button)
    }
}

private enum Metrics {
    static let pad: CGFloat = 16
    static let label: CGFloat = 16
    static let labelGap: CGFloat = 4
    static let field: CGFloat = 24
    static let fieldGap: CGFloat = 8
    static let check: CGFloat = 18
    static let checkGap: CGFloat = 8
    static let error: CGFloat = 16
    static let button: CGFloat = 26
}
