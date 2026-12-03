import Darwin
import Foundation

/// Calls `onChange` on the main queue when a file is written or replaced.
/// `FolderWatcher` watches the directory, which does not change when an editor saves into an existing file.
public final class FileContentWatcher {
    public var onChange: (() -> Void)?

    private var source: DispatchSourceFileSystemObject?
    private var pending: DispatchWorkItem?
    private var url: URL?
    private let debounce: TimeInterval

    /// A burst of writes, such as a save that updates the file more than once, reports once.
    public init(debounce: TimeInterval = 0.15) {
        self.debounce = debounce
    }

    deinit { stop() }

    /// Watches `url`. Does nothing when that file is already open.
    public func watch(_ url: URL) {
        if let current = self.url, Paths.same(current, url), source != nil { return }
        start(url)
    }

    /// Opens the path again. A save that replaces the file leaves the old descriptor on the deleted inode.
    public func restart() {
        guard let url else { return }
        start(url)
    }

    public func stop() {
        pending?.cancel()
        pending = nil
        source?.cancel()
        source = nil
        url = nil
    }

    private func start(_ url: URL) {
        pending?.cancel()
        pending = nil
        source?.cancel()
        source = nil
        self.url = url
        let fd = open(url.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .extend, .delete, .rename],
            queue: .main
        )
        source.setEventHandler { [weak self] in self?.schedule() }
        source.setCancelHandler { close(fd) }
        self.source = source
        source.resume()
    }

    private func schedule() {
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.onChange?() }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + debounce, execute: work)
    }
}
