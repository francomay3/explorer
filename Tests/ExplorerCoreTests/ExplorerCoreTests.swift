import ExplorerCore
import Foundation

private struct TestFailure: Error, CustomStringConvertible {
    let description: String
}

@main
enum ExplorerCoreTests {
    static func main() {
        let tests: [(String, () throws -> Void)] = [
            ("path boundaries", testPathContainsRespectsSegmentBoundaries),
            ("history", testHistoryDropsTheForwardStack),
            ("folders stay above files", testFoldersStayAboveFiles),
            ("size ties break by name", testEqualSizesBreakTheTieByName),
            ("symlink and package flags", testSymlinkFoldersStayOutOfTheTreeButCanBeOpened),
            ("scan one level", testScanIsOneLevelAndCanShowHiddenFiles),
            ("create and rename", testCreateFolderPicksTheNextFreeNameAndRenameRefusesCollisions),
            ("store load and new folder", testStoreLoadsAFolderAndFocusesANewOneForRename),
            ("up selects the folder left", testUpFocusesTheFolderJustLeft),
            ("move into a folder", testMoveRefusesToEnterItselfAndMovesAFile),
            ("copy appends a number", testCopyAppendsANumberAndRefusesItself),
            ("copy keeps the extension", testCopyPutsTheNumberBeforeTheLastExtension),
            ("typed paths", testTypedPaths),
            ("hidden files start visible", testFreshStoreShowsHiddenFiles),
            ("folder size windows", testFolderSizeWindows),
            ("folder size cache", testFolderSizeCacheReusesChildrenAndKeepsDeltas),
            ("folder view memory", testFolderViewMemoryFollowsTheCountUnlessChosen),
            ("folder filter", testFolderFilterStaysInTheOpenFolder),
            ("advanced search", testAdvancedSearch),
            ("search count cache", testSearchCountCacheReusesFolders),
            ("search starts with the count", testSearchDoesNotWaitForTheCount),
            ("ignore rules", testIgnoreRulesFollowTheGitignoreFormat),
            ("column layouts", testColumnLayoutsAreSavedPerFolderAndFollowRenames),
            ("sort by new columns", testSortByExtensionAndPermissions),
            ("sort by media", testSortByMediaDetails),
            ("scan fills file details", testScanFillsTheFileDetails),
            ("preview cache", testPreviewCacheDropsABitmapWhenTheFileChanges),
            ("archive names", testArchiveNamesAndPlacement),
            ("zip round trip", testZipRoundTrip),
            ("rar decompress", testRarDecompress),
        ]
        var failed = 0
        for (name, test) in tests {
            do {
                try test()
                print("ok  \(name)")
            } catch {
                failed += 1
                print("FAIL \(name): \(error)")
            }
        }
        if failed > 0 {
            print("\(failed) failed")
            exit(1)
        }
        print("\(tests.count) passed")
    }
}

private func expect(_ condition: Bool, _ message: String) throws {
    if !condition { throw TestFailure(description: message) }
}

private func expectEqual<T: Equatable>(_ actual: T, _ expected: T, _ message: String) throws {
    if actual != expected {
        throw TestFailure(description: "\(message): expected \(expected), got \(actual)")
    }
}

private func unwrap<T>(_ value: T?, _ message: String) throws -> T {
    guard let value else { throw TestFailure(description: message) }
    return value
}

private func expectThrows(_ body: () throws -> Void, _ check: (Error) -> Bool) throws {
    do {
        try body()
    } catch let failure as TestFailure {
        throw failure
    } catch {
        if !check(error) {
            throw TestFailure(description: "unexpected error \(error)")
        }
        return
    }
    throw TestFailure(description: "expected an error")
}

private func testPathContainsRespectsSegmentBoundaries() throws {
    let home = URL(fileURLWithPath: "/Users/framay")
    try expect(Paths.contains(directory: home, url: home), "home contains itself")
    try expect(Paths.contains(directory: home, url: URL(fileURLWithPath: "/Users/framay/Desktop")), "home contains Desktop")
    try expect(!Paths.contains(directory: home, url: URL(fileURLWithPath: "/Users/framay-other")), "home does not contain a sibling prefix")
    try expect(Paths.contains(directory: URL(fileURLWithPath: "/"), url: home), "root contains home")
    try expect(Paths.parent(of: URL(fileURLWithPath: "/")) == nil, "root has no parent")
    try expectEqual(Paths.parent(of: home)?.path, "/Users", "parent of home")
}

private func testHistoryDropsTheForwardStack() throws {
    var history = NavigationHistory(startingAt: URL(fileURLWithPath: "/a"))
    history.go(URL(fileURLWithPath: "/a/b"))
    history.go(URL(fileURLWithPath: "/a/b/c"))
    try expectEqual(history.back()?.path, "/a/b", "back once")
    try expectEqual(history.back()?.path, "/a", "back twice")
    try expectEqual(history.forward()?.path, "/a/b", "forward")
    history.go(URL(fileURLWithPath: "/a/d"))
    try expect(!history.canGoForward, "forward stack was dropped")
    try expectEqual(history.current.path, "/a/d", "current after jump")
    history.go(history.current)
    try expectEqual(history.back()?.path, "/a/b", "duplicate visit was not recorded")
    try expectEqual(history.forward()?.path, "/a/d", "forward stays on the new branch")
}

private func testFoldersStayAboveFiles() throws {
    let items = [
        FileItem.sample(name: "b.txt", size: 1),
        FileItem.sample(name: "A.txt", size: 50),
        FileItem.sample(name: "folder", isDirectory: true),
    ]
    try expectEqual(
        sortFileItems(items, column: .name, ascending: true).map(\.name),
        ["folder", "A.txt", "b.txt"],
        "name sort"
    )
    try expectEqual(
        sortFileItems(items, column: .size, ascending: false).map(\.name),
        ["folder", "A.txt", "b.txt"],
        "size sort"
    )
}

private func testEqualSizesBreakTheTieByName() throws {
    let items = [
        FileItem.sample(name: "b.txt", size: 5),
        FileItem.sample(name: "a.txt", size: 5),
    ]
    try expectEqual(
        sortFileItems(items, column: .size, ascending: false).map(\.name),
        ["a.txt", "b.txt"],
        "tie break"
    )
}

private func testSymlinkFoldersStayOutOfTheTreeButCanBeOpened() throws {
    let link = FileItem.sample(name: "Link", isDirectory: true, isSymbolicLink: true)
    try expect(link.opensAsFolder, "symlink folder opens")
    try expect(!link.appearsInTree, "symlink folder stays out of the tree")
    let package = FileItem.sample(name: "Demo.app", isDirectory: true, isPackage: true)
    try expect(!package.opensAsFolder, "package is a file")
}

private func testScanIsOneLevelAndCanShowHiddenFiles() throws {
    let directory = try makeTemp()
    defer { try? FileManager.default.removeItem(at: directory) }
    try FileManager.default.createDirectory(
        at: directory.appendingPathComponent("Sub/Nested"),
        withIntermediateDirectories: true
    )
    try Data("x".utf8).write(to: directory.appendingPathComponent(".secret"))
    try Data("y".utf8).write(to: directory.appendingPathComponent("visible.txt"))
    let target = directory.appendingPathComponent("Target")
    try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
    try FileManager.default.createSymbolicLink(
        at: directory.appendingPathComponent("Link"),
        withDestinationURL: target
    )
    try FileManager.default.createDirectory(
        at: directory.appendingPathComponent("Demo.app"),
        withIntermediateDirectories: true
    )

    let visible = try DirectoryScanner.scan(url: directory, showHidden: false)
    try expect(visible.contains { $0.name == "Sub" }, "lists the child folder")
    try expect(visible.contains { $0.name == "visible.txt" }, "lists the file")
    try expect(!visible.contains { $0.name == "Nested" }, "does not recurse")
    try expect(!visible.contains { $0.name == ".secret" }, "hides dotfiles")

    let link = try unwrap(visible.first { $0.name == "Link" }, "missing link")
    try expect(link.isSymbolicLink && link.opensAsFolder && !link.appearsInTree, "link flags")

    let app = try unwrap(visible.first { $0.name == "Demo.app" }, "missing app")
    try expect(app.isPackage && !app.opensAsFolder, "app bundle is a package")

    let hidden = try DirectoryScanner.scan(url: directory, showHidden: true)
    try expect(hidden.contains { $0.name == ".secret" }, "shows dotfiles when asked")
}

private func testCreateFolderPicksTheNextFreeNameAndRenameRefusesCollisions() throws {
    let directory = try makeTemp()
    defer { try? FileManager.default.removeItem(at: directory) }
    let first = try FileActions.createFolder(in: directory, baseName: "New Folder")
    let second = try FileActions.createFolder(in: directory, baseName: "New Folder")
    try expectEqual(first.lastPathComponent, "New Folder", "first folder name")
    try expectEqual(second.lastPathComponent, "New Folder (2)", "second folder name")

    let file = directory.appendingPathComponent("a.txt")
    try Data("a".utf8).write(to: file)
    try Data("b".utf8).write(to: directory.appendingPathComponent("b.txt"))
    let item = try unwrap(DirectoryScanner.scan(url: directory, showHidden: false).first { $0.name == "a.txt" }, "missing a.txt")
    try expectThrows({ _ = try FileActions.rename(item: item, to: "b.txt") }) { ($0 as? FileActionError) == .alreadyExists("b.txt") }
    try expectThrows({ _ = try FileActions.rename(item: item, to: "   ") }) { ($0 as? FileActionError) == .emptyName }
    try expectThrows({ _ = try FileActions.rename(item: item, to: "a/b") }) { ($0 as? FileActionError) == .invalidName }
    let renamed = try FileActions.rename(item: item, to: "c.txt")
    try expectEqual(renamed.lastPathComponent, "c.txt", "renamed")
    try expect(FileManager.default.fileExists(atPath: renamed.path), "renamed file exists")
}

private func testStoreLoadsAFolderAndFocusesANewOneForRename() throws {
    let directory = try makeTemp()
    defer { try? FileManager.default.removeItem(at: directory) }
    try FileManager.default.createDirectory(at: directory.appendingPathComponent("Sub"), withIntermediateDirectories: true)
    let suite = "explorer.tests.\(UUID().uuidString)"
    let defaults = try unwrap(UserDefaults(suiteName: suite), "defaults suite")
    defer { defaults.removePersistentDomain(forName: suite) }

    let store = BrowserStore(startingAt: directory, defaults: defaults)
    store.performsLoadsInline = true
    store.start()
    try expect(!store.snapshot.isLoading, "load finished")
    try expect(store.snapshot.items.contains { $0.name == "Sub" }, "lists Sub")

    let sub = directory.appendingPathComponent("Sub")
    store.open(sub)
    try expect(store.snapshot.canGoBack, "can go back")
    try expect(Paths.same(store.snapshot.url, sub), "opened Sub")
    store.back()
    try expect(Paths.same(store.snapshot.url, directory), "back at the parent")

    try store.createFolder(named: "New Folder")
    let focus = store.takePendingFocus()
    try expectEqual(focus?.startRename, true, "new folder wants a rename")
    try expectEqual(focus?.url.lastPathComponent, "New Folder", "new folder name")
    try expect(store.snapshot.items.contains { $0.name == "New Folder" }, "new folder is listed")
}

private func testUpFocusesTheFolderJustLeft() throws {
    let directory = try makeTemp()
    defer { try? FileManager.default.removeItem(at: directory) }
    let sub = directory.appendingPathComponent("Sub")
    try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
    let suite = "explorer.tests.\(UUID().uuidString)"
    let defaults = try unwrap(UserDefaults(suiteName: suite), "defaults suite")
    defer { defaults.removePersistentDomain(forName: suite) }

    let store = BrowserStore(startingAt: directory, defaults: defaults)
    store.performsLoadsInline = true
    store.start()
    store.open(sub)
    try expect(store.takePendingFocus() == nil, "opening a folder selects nothing")
    store.up()
    try expect(Paths.same(store.snapshot.url, directory), "up opens the parent")
    let focus = try unwrap(store.takePendingFocus(), "up remembers the folder we left")
    try expect(Paths.same(focus.url, sub), "up selects that folder")
    try expectEqual(focus.startRename, false, "up does not start a rename")
    try expect(store.takePendingFocus() == nil, "the focus is consumed once")

    let root = BrowserStore(startingAt: URL(fileURLWithPath: "/"), defaults: defaults)
    root.performsLoadsInline = true
    root.up()
    try expect(Paths.same(root.snapshot.url, URL(fileURLWithPath: "/")), "the top of the disk has no parent")
    try expect(root.takePendingFocus() == nil, "up at the top selects nothing")
}

private func testMoveRefusesToEnterItselfAndMovesAFile() throws {
    let root = try makeTemp()
    defer { try? FileManager.default.removeItem(at: root) }
    let folder = root.appendingPathComponent("Dest", isDirectory: true)
    let nested = folder.appendingPathComponent("Nested", isDirectory: true)
    try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
    let file = root.appendingPathComponent("note.txt")
    try Data("hola".utf8).write(to: file)

    try expect(!FileActions.canMove([folder], to: folder), "a folder cannot move into itself")
    try expect(!FileActions.canMove([folder], to: nested), "a folder cannot move into its child")
    try expect(!FileActions.canMove([file], to: root), "an item already in the folder stays")
    try expect(FileActions.canMove([file], to: folder), "a file can move into another folder")
    try expectThrows({ try FileActions.move([folder], to: nested) }) { ($0 as? FileActionError) == .couldNotMove }

    try FileActions.move([file], to: folder)
    let arrived = folder.appendingPathComponent("note.txt")
    try expect(!FileManager.default.fileExists(atPath: file.path), "the source is gone")
    try expect(FileManager.default.fileExists(atPath: arrived.path), "the file arrived")

    let other = root.appendingPathComponent("other.txt")
    try Data("x".utf8).write(to: other)
    try Data("y".utf8).write(to: folder.appendingPathComponent("other.txt"))
    try expectThrows({ try FileActions.move([other], to: folder) }) { ($0 as? FileActionError) == .alreadyExists("other.txt") }
    try expect(FileManager.default.fileExists(atPath: other.path), "a collision leaves the original in place")
}

private func testCopyAppendsANumberAndRefusesItself() throws {
    let root = try makeTemp()
    defer { try? FileManager.default.removeItem(at: root) }
    let dest = root.appendingPathComponent("Dest", isDirectory: true)
    try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
    let file = root.appendingPathComponent("note.txt")
    try Data("hola".utf8).write(to: file)

    try FileActions.duplicate([file], to: dest)
    try expect(FileManager.default.fileExists(atPath: file.path), "copy leaves the original")
    try expect(FileManager.default.fileExists(atPath: dest.appendingPathComponent("note.txt").path), "copy keeps the name")

    try FileActions.duplicate([file], to: root)
    let firstCopy = root.appendingPathComponent("note (2).txt")
    try expect(FileManager.default.fileExists(atPath: firstCopy.path), "the first extra copy is (2) before the extension")
    try FileActions.duplicate([file], to: root)
    try expect(FileManager.default.fileExists(atPath: root.appendingPathComponent("note (3).txt").path), "the next copy is (3)")
    try expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("note.txt (2)").path), "the number does not follow the extension")

    try expectThrows({ try FileActions.duplicate([dest], to: dest) }) { ($0 as? FileActionError) == .couldNotCopy }
}

private func testCopyPutsTheNumberBeforeTheLastExtension() throws {
    let root = try makeTemp()
    defer { try? FileManager.default.removeItem(at: root) }

    let photo = root.appendingPathComponent("mom.jpg")
    try Data("pic".utf8).write(to: photo)
    let first = try FileActions.duplicate([photo], to: root)
    try expectEqual(first[0].lastPathComponent, "mom (2).jpg", "mom.jpg becomes mom (2).jpg")
    try expectEqual(try String(contentsOf: first[0]), "pic", "the copy keeps the bytes")
    try expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("mom.jpg (2)").path), "the old name is not used")

    let second = try FileActions.duplicate([photo], to: root)
    try expectEqual(second[0].lastPathComponent, "mom (3).jpg", "a second collision becomes mom (3).jpg")

    let archive = root.appendingPathComponent("archive.tar.gz")
    try Data("z".utf8).write(to: archive)
    let archiveCopy = try FileActions.duplicate([archive], to: root)
    try expectEqual(archiveCopy[0].lastPathComponent, "archive.tar (2).gz", "only the last extension stays at the end")

    let notes = root.appendingPathComponent("Notes")
    try Data("n".utf8).write(to: notes)
    let notesCopy = try FileActions.duplicate([notes], to: root)
    try expectEqual(notesCopy[0].lastPathComponent, "Notes (2)", "a name with no extension")

    let photos = root.appendingPathComponent("Photos", isDirectory: true)
    try FileManager.default.createDirectory(at: photos, withIntermediateDirectories: true)
    try Data("a".utf8).write(to: photos.appendingPathComponent("a.jpg"))
    let photosCopy = try FileActions.duplicate([photos], to: root)
    try expectEqual(photosCopy[0].lastPathComponent, "Photos (2)", "a directory")
    var isDirectory: ObjCBool = false
    try expect(
        FileManager.default.fileExists(atPath: photosCopy[0].path, isDirectory: &isDirectory) && isDirectory.boolValue,
        "the directory copy is a folder"
    )

    let dotted = root.appendingPathComponent("Trip.photos", isDirectory: true)
    try FileManager.default.createDirectory(at: dotted, withIntermediateDirectories: true)
    let dottedCopy = try FileActions.duplicate([dotted], to: root)
    try expectEqual(dottedCopy[0].lastPathComponent, "Trip.photos (2)", "a directory keeps the number at the end")
}

private func testTypedPaths() throws {
    let root = try makeTemp()
    defer { try? FileManager.default.removeItem(at: root) }
    let child = root.appendingPathComponent("Child", isDirectory: true)
    try FileManager.default.createDirectory(at: child, withIntermediateDirectories: true)

    let absolute = try unwrap(PathInput.resolve(child.path, relativeTo: root), "absolute path")
    try expect(Paths.same(absolute, child), "absolute path resolves")
    let relative = try unwrap(PathInput.resolve("Child", relativeTo: root), "relative path")
    try expect(Paths.same(relative, child), "relative path resolves")
    let parent = try unwrap(PathInput.resolve("..", relativeTo: child), "parent path")
    try expect(Paths.same(parent, root), "dotdot resolves")
    let home = FileManager.default.homeDirectoryForCurrentUser.standardized
    let tilde = try unwrap(PathInput.resolve("~", relativeTo: root), "tilde")
    try expect(Paths.same(tilde, home), "tilde is the home folder")
    try expect(PathInput.resolve("Does Not Exist", relativeTo: root) == nil, "missing path")
    try expect(PathInput.resolve("   ", relativeTo: root) == nil, "blank path")
}

private func testFreshStoreShowsHiddenFiles() throws {
    let name = "dev.framay.explorer.tests.\(UUID().uuidString)"
    let defaults = try unwrap(UserDefaults(suiteName: name), "defaults suite")
    defer { defaults.removePersistentDomain(forName: name) }
    let store = BrowserStore(startingAt: URL(fileURLWithPath: "/tmp"), defaults: defaults)
    try expect(store.snapshot.showHidden, "hidden files are visible until turned off")
    defaults.set(false, forKey: BrowserStore.showHiddenKey)
    let hiddenOff = BrowserStore(startingAt: URL(fileURLWithPath: "/tmp"), defaults: defaults)
    try expect(!hiddenOff.snapshot.showHidden, "an explicit off stays off")
}

private func testFolderFilterStaysInTheOpenFolder() throws {
    let png = FileItem.sample(name: "photo.PNG")
    let text = FileItem.sample(name: "notes.txt")
    let items = [png, text]

    let everything = ItemFilter.filter(items, query: "  ", regex: false)
    try expectEqual(everything.items.map(\.name), ["photo.PNG", "notes.txt"], "a blank query keeps the folder")
    try expect(!everything.invalidPattern, "a blank query is valid")

    let plain = ItemFilter.filter(items, query: "png", regex: false)
    try expectEqual(plain.items.map(\.name), ["photo.PNG"], "plain search matches the name")

    let photos = ItemFilter.filter(items, query: #"\.png$"#, regex: true)
    try expectEqual(photos.items.map(\.name), ["photo.PNG"], "regex matches the extension")
    try expect(ItemFilter.filter(items, query: #"\.png$"#, regex: true).items.allSatisfy { $0.name != "notes.txt" }, "regex does not keep other files")

    let broken = ItemFilter.filter(items, query: "(", regex: true)
    try expect(broken.items.isEmpty, "an invalid pattern matches nothing")
    try expect(broken.invalidPattern, "an invalid pattern is reported")
}

private func testAdvancedSearch() throws {
    try expect(!SystemLocations.skips(URL(fileURLWithPath: "/usr/bin"), searchingFrom: URL(fileURLWithPath: "/usr")), "a system root is still searched")
    try expect(SystemLocations.skips(URL(fileURLWithPath: "/usr/bin"), searchingFrom: URL(fileURLWithPath: "/Users")), "system directories stay out otherwise")
    try expect(!SystemLocations.skips(URL(fileURLWithPath: "/Users/framay"), searchingFrom: URL(fileURLWithPath: "/")), "home is not a system directory")

    let root = try makeTemp()
    defer { try? FileManager.default.removeItem(at: root) }
    try "alpha".write(to: root.appendingPathComponent("a.ts"), atomically: true, encoding: .utf8)
    try "beta".write(to: root.appendingPathComponent("b.js"), atomically: true, encoding: .utf8)
    try FileManager.default.createDirectory(at: root.appendingPathComponent("src"), withIntermediateDirectories: true)
    try "gamma".write(to: root.appendingPathComponent("src/c.ts"), atomically: true, encoding: .utf8)
    try FileManager.default.createDirectory(at: root.appendingPathComponent("src/a"), withIntermediateDirectories: true)
    try "delta".write(to: root.appendingPathComponent("src/a/include"), atomically: true, encoding: .utf8)
    try "epsilon".write(to: root.appendingPathComponent("src/include"), atomically: true, encoding: .utf8)
    try FileManager.default.createDirectory(at: root.appendingPathComponent("other"), withIntermediateDirectories: true)
    try "zeta".write(to: root.appendingPathComponent("other/include"), atomically: true, encoding: .utf8)
    try "skip me".write(to: root.appendingPathComponent("skip.txt"), atomically: true, encoding: .utf8)
    try "drop me".write(to: root.appendingPathComponent("drop.txt"), atomically: true, encoding: .utf8)
    try "keep me".write(to: root.appendingPathComponent("keep.txt"), atomically: true, encoding: .utf8)
    try "skip.txt\n".write(to: root.appendingPathComponent(".explorerignore"), atomically: true, encoding: .utf8)
    try FileManager.default.createDirectory(at: root.appendingPathComponent(".secret"), withIntermediateDirectories: true)
    try "hidden".write(to: root.appendingPathComponent(".secret/hidden.txt"), atomically: true, encoding: .utf8)
    try "note".write(to: root.appendingPathComponent(".note.txt"), atomically: true, encoding: .utf8)
    try FileManager.default.createDirectory(at: root.appendingPathComponent("Widget.app/Contents"), withIntermediateDirectories: true)
    try "inside package".write(to: root.appendingPathComponent("Widget.app/Contents/packaged-only.txt"), atomically: true, encoding: .utf8)
    let outside = try makeTemp()
    defer { try? FileManager.default.removeItem(at: outside) }
    try "secret".write(to: outside.appendingPathComponent("linked-only.txt"), atomically: true, encoding: .utf8)
    try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("link"), withDestinationURL: outside)
    var long = Data(repeating: 0x61, count: 70_000)
    long.append(contentsOf: Array("zebra".utf8))
    try long.write(to: root.appendingPathComponent("long.txt"))
    var huge = Data(repeating: 0x61, count: (1024 * 1024) + 20)
    huge.append(contentsOf: Array("zebra".utf8))
    try huge.write(to: root.appendingPathComponent("huge.txt"))
    try "zebra".write(to: root.appendingPathComponent("pic.png"), atomically: true, encoding: .utf8)
    try "{\\rtf1 zebra}".write(to: root.appendingPathComponent("note.rtf"), atomically: true, encoding: .utf8)
    try Data([0, 1, 2, 3]).write(to: root.appendingPathComponent("binary.dat"))

    let invalid = AdvancedSearchRequest(
        query: "(", regex: true, root: root, searchSubdirectories: false,
        include: "", exclude: "", hiddenDirectories: true, systemDirectories: false, searchInsideFiles: false
    )
    try expect(!AdvancedSearch.isValid(invalid), "an invalid pattern does not start")
    try expect(runSearch(invalid).isEmpty, "an invalid pattern reports nothing")

    let extensions = request(root, query: "", subdirs: true, include: ".ts", exclude: "")
    try expectEqual(Set(runSearch(extensions)), ["a.ts", "src/c.ts"], "an extension include still walks directories")

    let oneLevel = request(root, query: "", subdirs: true, include: "*.ts", exclude: "")
    try expectEqual(Set(runSearch(oneLevel)), ["a.ts"], "a single star stays in one path component")

    let deep = request(root, query: "", subdirs: true, include: "src/**/include", exclude: "")
    try expectEqual(Set(runSearch(deep)), ["src/include", "src/a/include"], "a double star matches any depth, including none")

    let excluded = request(root, query: "", subdirs: true, include: ".txt", exclude: "drop.txt")
    let excludedNames = Set(runSearch(excluded))
    try expect(excludedNames.contains("keep.txt"), "include keeps keep.txt")
    try expect(!excludedNames.contains("drop.txt"), "exclude wins")
    try expect(!excludedNames.contains("skip.txt"), ".explorerignore drops skip.txt")

    let hiddenOff = request(root, query: "txt", subdirs: true, include: "", exclude: "", hidden: false)
    let hiddenNames = Set(runSearch(hiddenOff))
    try expect(hiddenNames.contains(".note.txt"), "a hidden file in the root is still listed")
    try expect(!hiddenNames.contains(".secret/hidden.txt"), "a hidden directory is not entered")
    let hiddenOn = request(root, query: "hidden", subdirs: true, include: "", exclude: "", hidden: true)
    try expectEqual(Set(runSearch(hiddenOn)), [".secret/hidden.txt"], "hidden directories are entered when asked")

    let packaged = request(root, query: "packaged-only", subdirs: true, include: "", exclude: "")
    try expectEqual(runSearch(packaged), [], "packages are not entered")
    let linked = request(root, query: "linked-only", subdirs: true, include: "", exclude: "")
    try expectEqual(runSearch(linked), [], "directory links are not followed")

    let byText = request(root, query: "zebra", subdirs: false, include: "", exclude: "", files: true)
    try expectEqual(Set(runSearch(byText)), ["long.txt"], "text past the preview window is searched, and pictures are not")

    let here = request(root, query: "keep", subdirs: false, include: ".js", exclude: "")
    try expectEqual(Set(runSearch(here)), ["keep.txt"], "patterns apply only when subdirectories are on")

    let counted = request(root, query: "zebra", subdirs: true, include: ".ts", exclude: "", files: true)
    try expectEqual(AdvancedSearch().fileCount(counted), 2, "the count is the files the search would check")
    let countedHere = request(root, query: "zebra", subdirs: false, include: ".ts", exclude: "", files: true)
    try expectEqual(AdvancedSearch().fileCount(countedHere), 12, "the count stays in the root when subdirectories are off")
    let countedText = request(root, query: "zebra", subdirs: true, include: ".txt", exclude: "drop.txt", hidden: false, files: true)
    var countedNames = countedText
    countedNames.searchInsideFiles = false
    try expectEqual(AdvancedSearch().fileCount(countedText), 4, "include, exclude, ignore, and hidden directories apply to the count")
    try expectEqual(AdvancedSearch().fileCount(countedNames), AdvancedSearch().fileCount(countedText), "counting does not read file contents")
    try expectEqual(AdvancedSearch().fileCount(invalid), 0, "an invalid pattern is not counted")
}

private func testSearchCountCacheReusesFolders() throws {
    let root = try makeTemp()
    let database = root.appendingPathComponent("counts.sqlite")
    var clock = Date(timeIntervalSince1970: 1_800_000_000)
    var index: SearchCountIndex? = SearchCountIndex(databaseURL: database)
    let counts = try unwrap(index, "count index")
    counts.performsWorkInline = true
    counts.now = { clock }
    defer {
        index = nil
        try? FileManager.default.removeItem(at: root)
    }

    let parent = root.appendingPathComponent("parent", isDirectory: true)
    let child = parent.appendingPathComponent("child", isDirectory: true)
    let sibling = parent.appendingPathComponent("sibling", isDirectory: true)
    try FileManager.default.createDirectory(at: child, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: sibling, withIntermediateDirectories: true)
    try "a".write(to: child.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
    try "b".write(to: child.appendingPathComponent("b.txt"), atomically: true, encoding: .utf8)
    try "c".write(to: sibling.appendingPathComponent("c.txt"), atomically: true, encoding: .utf8)
    try "loose".write(to: parent.appendingPathComponent("loose.txt"), atomically: true, encoding: .utf8)

    let search = AdvancedSearch()
    let parentRequest = request(parent, query: "", subdirs: true, include: "", exclude: "")
    let first = try unwrap(search.resolvedFileCount(parentRequest, counts: counts), "first count")
    try expectEqual(first, 4, "parent sums its files and its child folders")
    try expectEqual(counts.record(for: child, request: parentRequest)?.count, 2, "child folder is stored")
    try expectEqual(counts.record(for: sibling, request: parentRequest)?.count, 1, "sibling folder is stored")
    let childStamp = try unwrap(counts.record(for: child, request: parentRequest)?.computedAt, "child stamp")

    try "extra".write(to: parent.appendingPathComponent("extra.txt"), atomically: true, encoding: .utf8)
    clock = clock.addingTimeInterval(5 * 60)
    let fresh = try unwrap(search.resolvedFileCount(parentRequest, counts: counts), "fresh count")
    try expectEqual(fresh, 4, "a fresh count is not walked again")
    try expectEqual(counts.record(for: parent, request: parentRequest)?.count, 4, "a fresh total stays")
    try expectEqual(counts.record(for: child, request: parentRequest)?.computedAt, childStamp, "a fresh child is not walked")

    clock = clock.addingTimeInterval(55 * 60)
    let shown = try unwrap(search.resolvedFileCount(parentRequest, counts: counts), "revalidated count")
    try expectEqual(shown, 4, "a revalidate still shows the stored count")
    try expectEqual(counts.record(for: child, request: parentRequest)?.count, 2, "a revalidate reuses the child")
    try expectEqual(counts.record(for: child, request: parentRequest)?.computedAt, childStamp, "a reused child keeps its stamp")
    try expectEqual(counts.record(for: parent, request: parentRequest)?.count, 5, "a revalidate stores the new total for next time")
    let next = try unwrap(search.resolvedFileCount(parentRequest, counts: counts), "count after refresh")
    try expectEqual(next, 5, "the next search uses the refreshed count")

    var otherRules = parentRequest
    otherRules.include = ".nope"
    try expect(counts.storedCount(for: otherRules) == nil, "a different include is not the cached count")
    var flat = parentRequest
    flat.searchSubdirectories = false
    try expect(counts.storedCount(for: flat) == nil, "a search that stays in the folder is not the subtree count")
    var hidden = parentRequest
    hidden.hiddenDirectories = false
    try expect(counts.storedCount(for: hidden) == nil, "hidden rules have their own count")

    let old = root.appendingPathComponent("old", isDirectory: true)
    let oldChild = old.appendingPathComponent("nested", isDirectory: true)
    let kept = old.appendingPathComponent("kept", isDirectory: true)
    try FileManager.default.createDirectory(at: oldChild, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: kept, withIntermediateDirectories: true)
    try "d".write(to: oldChild.appendingPathComponent("file.txt"), atomically: true, encoding: .utf8)
    try "e".write(to: old.appendingPathComponent("loose.txt"), atomically: true, encoding: .utf8)
    try "f".write(to: kept.appendingPathComponent("f.txt"), atomically: true, encoding: .utf8)
    let oldRequest = request(old, query: "", subdirs: true, include: "", exclude: "")
    let keptStamp = clock.addingTimeInterval(-60 * 60)
    counts.remember(url: oldChild, request: oldRequest, count: 5000, computedAt: clock.addingTimeInterval(-8 * 24 * 60 * 60))
    counts.remember(url: kept, request: oldRequest, count: 7, computedAt: keptStamp)
    counts.remember(url: old, request: oldRequest, count: 40, computedAt: clock.addingTimeInterval(-8 * 24 * 60 * 60))
    try expect(counts.readyCount(for: oldRequest) == nil, "a count older than 7 days is not ready")
    let recounted = try unwrap(search.resolvedFileCount(oldRequest, counts: counts), "recount")
    try expectEqual(recounted, 9, "a count older than 7 days is recounted")
    try expectEqual(counts.record(for: oldChild, request: oldRequest)?.count, 1, "a child older than 7 days is walked")
    try expectEqual(counts.record(for: kept, request: oldRequest)?.count, 7, "a younger child is reused")
    try expectEqual(counts.record(for: kept, request: oldRequest)?.computedAt, keptStamp, "a reused child keeps its stamp")
    try expectEqual(counts.record(for: old, request: oldRequest)?.count, 9, "the recounted parent replaces the stale total")
    try expectEqual(counts.readyCount(for: oldRequest), 9, "the recounted total is ready")

    counts.remember(url: root, request: request(root, query: "", subdirs: true, include: "", exclude: ""), count: 42, computedAt: clock)
    index = nil
    let reopened = SearchCountIndex(databaseURL: database)
    try expectEqual(
        reopened.storedCount(for: request(root, query: "", subdirs: true, include: "", exclude: "")),
        42,
        "the count survives a relaunch"
    )
}

private func testSearchDoesNotWaitForTheCount() throws {
    let root = try makeTemp()
    defer { try? FileManager.default.removeItem(at: root) }
    let counts = SearchCountIndex(databaseURL: root.appendingPathComponent("counts.sqlite"))
    let folder = root.appendingPathComponent("folder", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try "a".write(to: folder.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
    try "b".write(to: folder.appendingPathComponent("b.txt"), atomically: true, encoding: .utf8)
    let wanted = request(folder, query: "a", subdirs: true, include: "", exclude: "")

    let hold = DispatchSemaphore(value: 0)
    let gate = NSLock()
    var held = false
    var matched = false
    var sawPercent = false
    var finished = false
    let search = AdvancedSearch()
    search.beforeCountWalk = {
        gate.lock()
        held = true
        gate.unlock()
        hold.wait()
    }
    search.start(wanted, counts: counts, onProgress: { _ in
        gate.lock()
        sawPercent = true
        gate.unlock()
    }, onMatch: { _ in
        gate.lock()
        matched = true
        gate.unlock()
    }, onFinish: {
        gate.lock()
        finished = true
        gate.unlock()
    })
    defer { hold.signal() }

    func state() -> (held: Bool, matched: Bool, sawPercent: Bool, finished: Bool) {
        gate.lock()
        defer { gate.unlock() }
        return (held, matched, sawPercent, finished)
    }
    let reported = pump {
        let now = state()
        return now.held && now.matched
    }
    try expect(reported, "a match is shown while the count walk is still waiting")
    try expect(!state().sawPercent, "the percent stays hidden until the count exists")
    hold.signal()
    let done = pump {
        state().finished && counts.record(for: folder, request: wanted) != nil
    }
    try expect(done, "the search finishes and the count is stored")

    var countedAgain = false
    let again = AdvancedSearch()
    again.beforeCountWalk = { countedAgain = true }
    var firstPercent: Int?
    var againFinished = false
    again.start(wanted, counts: counts, onProgress: { percent in
        if firstPercent == nil { firstPercent = percent }
    }, onMatch: { _ in }, onFinish: { againFinished = true })
    try expect(pump { againFinished }, "a cached search finishes")
    try expect(!countedAgain, "a count younger than 7 days is not walked again")
    try expectEqual(firstPercent, 0, "a ready count shows the percent immediately")
}

private func pump(_ predicate: () -> Bool) -> Bool {
    let deadline = Date().addingTimeInterval(2)
    while !predicate(), Date() < deadline {
        RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.02))
    }
    return predicate()
}

private func request(
    _ root: URL,
    query: String,
    subdirs: Bool,
    include: String,
    exclude: String,
    hidden: Bool = true,
    files: Bool = false
) -> AdvancedSearchRequest {
    AdvancedSearchRequest(
        query: query,
        regex: false,
        root: root,
        searchSubdirectories: subdirs,
        include: include,
        exclude: exclude,
        hiddenDirectories: hidden,
        systemDirectories: false,
        searchInsideFiles: files
    )
}

private func runSearch(_ request: AdvancedSearchRequest) -> [String] {
    var paths: [String] = []
    AdvancedSearch().run(request) { item in
        paths.append(AdvancedSearch.displayPath(of: item.url, root: request.root))
    }
    return paths
}

private func testFolderViewMemoryFollowsTheCountUnlessChosen() throws {
    try expectEqual(FolderViewStore.automaticView(itemCount: 0), "icons", "an empty folder opens as icons")
    try expectEqual(FolderViewStore.automaticView(itemCount: 15), "icons", "15 items still open as icons")
    try expectEqual(FolderViewStore.automaticView(itemCount: 16), "details", "16 items open as details")

    let root = try makeTemp()
    let database = root.appendingPathComponent("views.sqlite")
    var memory: FolderViewStore? = FolderViewStore(databaseURL: database)
    let views = try unwrap(memory, "view store")
    defer {
        memory = nil
        try? FileManager.default.removeItem(at: root)
    }

    let folder = root.appendingPathComponent("Projects", isDirectory: true)
    let child = folder.appendingPathComponent("App", isDirectory: true)
    try FileManager.default.createDirectory(at: child, withIntermediateDirectories: true)
    try expect(views.view(for: folder) == nil, "a new folder has no saved view")
    views.remember(folder, view: "preview")
    views.remember(child, view: "details")
    try expectEqual(views.view(for: folder), "preview", "the chosen view is kept")

    let renamed = root.appendingPathComponent("Code", isDirectory: true)
    views.retarget(from: folder, to: renamed)
    try expect(views.view(for: folder) == nil, "rename drops the old path")
    try expectEqual(views.view(for: renamed), "preview", "rename keeps the view")
    try expectEqual(views.view(for: renamed.appendingPathComponent("App")), "details", "a child view follows the rename")

    views.forget(renamed)
    try expect(views.view(for: renamed) == nil, "forgetting a folder drops it")
    try expect(views.view(for: renamed.appendingPathComponent("App")) == nil, "forgetting a folder drops its children")

    views.remember(folder, view: "icons")
    memory = nil
    let reopened = FolderViewStore(databaseURL: database)
    try expectEqual(reopened.view(for: folder), "icons", "the chosen view survives a relaunch")
}

private func testFolderSizeWindows() throws {
    try expectEqual(FolderSizePolicy.phase(age: FolderSizePolicy.fresh - 1), .fresh, "just inside fresh")
    try expectEqual(FolderSizePolicy.phase(age: FolderSizePolicy.fresh), .revalidating, "fresh ends at 15 minutes")
    try expectEqual(FolderSizePolicy.phase(age: FolderSizePolicy.staleAfter - 1), .revalidating, "inside the revalidate window")
    try expectEqual(FolderSizePolicy.phase(age: FolderSizePolicy.staleAfter), .stale, "stale after 7 days")
}

private func testFolderSizeCacheReusesChildrenAndKeepsDeltas() throws {
    let root = try makeTemp()
    let database = root.appendingPathComponent("sizes.sqlite")
    var clock = Date(timeIntervalSince1970: 1_800_000_000)
    var index: FolderSizeIndex? = FolderSizeIndex(databaseURL: database)
    let sizes = try unwrap(index, "index")
    sizes.performsWorkInline = true
    sizes.now = { clock }
    defer {
        index = nil
        try? FileManager.default.removeItem(at: root)
    }

    let parent = root.appendingPathComponent("parent", isDirectory: true)
    let child = parent.appendingPathComponent("child", isDirectory: true)
    let sibling = parent.appendingPathComponent("sibling", isDirectory: true)
    try FileManager.default.createDirectory(at: child, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: sibling, withIntermediateDirectories: true)
    try Data(count: 10).write(to: child.appendingPathComponent("file.bin"))
    try Data(count: 4).write(to: sibling.appendingPathComponent("file.bin"))
    let bulk = root.appendingPathComponent("bulk", isDirectory: true)
    let linked = bulk.appendingPathComponent("linked", isDirectory: true)
    try FileManager.default.createDirectory(at: linked, withIntermediateDirectories: true)
    try Data(count: 10).write(to: linked.appendingPathComponent("file.bin"))
    try FileManager.default.createSymbolicLink(
        at: bulk.appendingPathComponent("link"),
        withDestinationURL: linked
    )
    try Data(count: 5).write(to: bulk.appendingPathComponent(".secret"))
    let package = bulk.appendingPathComponent("Foo.app/Contents", isDirectory: true)
    try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
    try Data(count: 9).write(to: package.appendingPathComponent("data.bin"))

    sizes.noteVisible([child, sibling, parent])
    try expectEqual(sizes.record(for: child)?.bytes, 10, "child folder")
    try expectEqual(sizes.record(for: sibling)?.bytes, 4, "sibling folder")
    try expectEqual(sizes.record(for: parent)?.bytes, 14, "parent sums cached children")
    let siblingStamp = try unwrap(sizes.record(for: sibling)?.computedAt, "sibling stamp")

    let file = child.appendingPathComponent("file.bin")
    let removal = sizes.planRemoval(of: [file])
    try FileManager.default.removeItem(at: file)
    sizes.finishRemoval(removal, succeeded: [file])
    try expectEqual(sizes.record(for: child)?.bytes, 0, "deleted file leaves the child")
    try expectEqual(sizes.record(for: parent)?.bytes, 4, "deleted file leaves the parent")
    try expectEqual(sizes.record(for: sibling)?.bytes, 4, "sibling bytes stay")
    try expectEqual(sizes.record(for: sibling)?.computedAt, siblingStamp, "sibling is not walked again")

    let folderRemoval = sizes.planRemoval(of: [sibling])
    try FileManager.default.removeItem(at: sibling)
    sizes.finishRemoval(folderRemoval, succeeded: [sibling])
    try expect(sizes.record(for: sibling) == nil, "deleted folder drops its row")
    try expectEqual(sizes.record(for: parent)?.bytes, 0, "deleted folder leaves the parent")
    try expectEqual(sizes.record(for: child)?.bytes, 0, "the other child stays")

    let origin = root.appendingPathComponent("origin", isDirectory: true)
    let other = root.appendingPathComponent("other", isDirectory: true)
    try FileManager.default.createDirectory(at: origin, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
    let moving = origin.appendingPathComponent("note.bin")
    try Data(count: 6).write(to: moving)
    sizes.noteVisible([origin, other])
    try expectEqual(sizes.record(for: origin)?.bytes, 6, "origin before the move")
    try expectEqual(sizes.record(for: other)?.bytes, 0, "destination before the move")
    let move = sizes.planMove(of: [moving], to: other)
    try FileManager.default.moveItem(at: moving, to: other.appendingPathComponent("note.bin"))
    sizes.finishMove(move)
    try expectEqual(sizes.record(for: origin)?.bytes, 0, "move subtracts from the old folder")
    try expectEqual(sizes.record(for: other)?.bytes, 6, "move adds to the new folder")

    let renamed = root.appendingPathComponent("other-renamed", isDirectory: true)
    sizes.noteRenamed(from: other, to: renamed)
    try FileManager.default.moveItem(at: other, to: renamed)
    try expect(sizes.record(for: other) == nil, "rename drops the old path")
    try expectEqual(sizes.record(for: renamed)?.bytes, 6, "rename keeps the size")

    let source = root.appendingPathComponent("source", isDirectory: true)
    let copies = root.appendingPathComponent("copies", isDirectory: true)
    try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: copies, withIntermediateDirectories: true)
    let original = source.appendingPathComponent("note.bin")
    try Data(count: 4).write(to: original)
    sizes.noteVisible([source, copies])
    let created = try FileActions.duplicate([original], to: copies)
    sizes.noteCopied(from: [original], to: created)
    try expectEqual(sizes.record(for: source)?.bytes, 4, "copy keeps the original folder")
    try expectEqual(sizes.record(for: copies)?.bytes, 4, "copy adds to the destination")

    sizes.noteVisible([bulk])
    let bulkBytes = try unwrap(sizes.record(for: bulk)?.bytes, "bulk size")
    let linkSize = try unwrap(
        (try? bulk.appendingPathComponent("link").resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init),
        "symlink size"
    )
    try expectEqual(bulkBytes, 10 + linkSize + 5 + 9, "hidden files and packages count, symlinks are not walked")
    try expectEqual(sizes.record(for: bulk.appendingPathComponent("Foo.app"))?.bytes, 9, "a package keeps its own total")

    let freshFolder = root.appendingPathComponent("fresh", isDirectory: true)
    try FileManager.default.createDirectory(at: freshFolder, withIntermediateDirectories: true)
    let freshFile = freshFolder.appendingPathComponent("file.bin")
    try Data(count: 3).write(to: freshFile)
    sizes.noteVisible([freshFolder])
    let freshStamp = try unwrap(sizes.record(for: freshFolder)?.computedAt, "fresh stamp")
    try Data(count: 9).write(to: freshFile)
    clock = clock.addingTimeInterval(5 * 60)
    sizes.noteVisible([freshFolder])
    try expectEqual(sizes.record(for: freshFolder)?.bytes, 3, "a fresh size is not walked again")
    try expectEqual(sizes.record(for: freshFolder)?.computedAt, freshStamp, "a fresh stamp stays")

    let held = root.appendingPathComponent("held", isDirectory: true)
    let nested = held.appendingPathComponent("nested", isDirectory: true)
    try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
    try Data(count: 3).write(to: nested.appendingPathComponent("file.bin"))
    try Data(count: 4).write(to: held.appendingPathComponent("loose.bin"))
    sizes.remember(url: nested, bytes: 5000, computedAt: clock.addingTimeInterval(-8 * 24 * 60 * 60))
    sizes.remember(url: held, bytes: 1, computedAt: clock.addingTimeInterval(-60 * 60))
    sizes.noteVisible([held])
    try expectEqual(sizes.record(for: nested)?.bytes, 5000, "a revalidate reuses the child")
    try expectEqual(sizes.record(for: held)?.bytes, 5004, "a revalidate sums the cached child")

    let old = root.appendingPathComponent("old", isDirectory: true)
    let oldChild = old.appendingPathComponent("nested", isDirectory: true)
    try FileManager.default.createDirectory(at: oldChild, withIntermediateDirectories: true)
    try Data(count: 3).write(to: oldChild.appendingPathComponent("file.bin"))
    try Data(count: 4).write(to: old.appendingPathComponent("loose.bin"))
    sizes.remember(url: oldChild, bytes: 5000, computedAt: clock.addingTimeInterval(-8 * 24 * 60 * 60))
    sizes.remember(url: old, bytes: 1, computedAt: clock.addingTimeInterval(-8 * 24 * 60 * 60))
    sizes.noteVisible([old])
    try expectEqual(sizes.record(for: oldChild)?.bytes, 3, "a stale child is walked")
    try expectEqual(sizes.record(for: old)?.bytes, 7, "a stale parent picks up the walked child")

    sizes.remember(url: root, bytes: 42, computedAt: clock)
    index = nil
    let reopened = FolderSizeIndex(databaseURL: database)
    try expectEqual(reopened.record(for: root)?.bytes, 42, "the size survives a relaunch")
}

private func testArchiveNamesAndPlacement() throws {
    try expectEqual(Archives.zipName(for: ["Photos"], isTaken: { _ in false }), "Photos.zip", "one item")
    try expectEqual(Archives.zipName(for: ["a.txt", "b.txt"], isTaken: { _ in false }), "Archive.zip", "several items")
    try expectEqual(
        Archives.zipName(for: ["Photos"], isTaken: { $0 == "Photos.zip" }),
        "Photos (1).zip",
        "a taken zip gets a number before the extension"
    )
    try expectEqual(
        try Archives.extractPlacement(
            archiveName: "Photos.zip",
            entries: ["Photos/", "Photos/a.jpg", "__MACOSX/x"],
            isTaken: { _ in false }
        ),
        .alongside("Photos"),
        "one folder is placed beside the archive"
    )
    try expectEqual(
        try Archives.extractPlacement(
            archiveName: "Photos.zip",
            entries: ["Photos/a.jpg"],
            isTaken: { $0 == "Photos" }
        ),
        .alongside("Photos (1)"),
        "an existing folder gets a number"
    )
    try expectEqual(
        try Archives.extractPlacement(
            archiveName: "Archive.zip",
            entries: ["a.txt", "b.txt"],
            isTaken: { _ in false }
        ),
        .folder("Archive"),
        "loose files land in a folder"
    )
    try expectEqual(
        try Archives.extractPlacement(
            archiveName: "notes.txt.zip",
            entries: ["notes.txt"],
            isTaken: { $0 == "notes.txt" }
        ),
        .alongside("notes (1).txt"),
        "a single file keeps its extension"
    )
    try expectThrows({
        _ = try Archives.extractPlacement(archiveName: "x.zip", entries: ["../nope"], isTaken: { _ in false })
    }, { ($0 as? ArchiveError) == .unsafePath })
    try expectThrows({
        _ = try Archives.extractPlacement(archiveName: "x.zip", entries: ["..\\nope"], isTaken: { _ in false })
    }, { ($0 as? ArchiveError) == .unsafePath })

    // 7-Zip prints the archive, a dashed line, then one block per entry separated by a blank line.
    let listing = """
    Path = /tmp/Archive.zip
    Type = zip

    ----------
    Path = Folder With Space
    Folder = +
    Size = 0

    Path = Folder With Space/file.txt
    Folder = -
    Size = 2
    """
    try expectEqual(
        Archives.sevenZipEntries(listing),
        ["Folder With Space/", "Folder With Space/file.txt"],
        "7-Zip listing keeps the folder and skips the archive itself"
    )
}

private func testZipRoundTrip() throws {
    let directory = try makeTemp()
    defer { try? FileManager.default.removeItem(at: directory) }
    let photos = directory.appendingPathComponent("Photos", isDirectory: true)
    try FileManager.default.createDirectory(at: photos.appendingPathComponent("Nested"), withIntermediateDirectories: true)
    try Data("pic".utf8).write(to: photos.appendingPathComponent("a.jpg"))
    try Data("secret".utf8).write(to: photos.appendingPathComponent(".hidden"))
    try Data("deep".utf8).write(to: photos.appendingPathComponent("Nested/b.txt"))
    let notes = directory.appendingPathComponent("notes.txt")
    try Data("hello".utf8).write(to: notes)
    let folderNamedZip = directory.appendingPathComponent("folder.zip", isDirectory: true)
    try FileManager.default.createDirectory(at: folderNamedZip, withIntermediateDirectories: true)

    try expect(Archives.format(of: folderNamedZip) == nil, "a folder named .zip is not an archive")
    try expect(Archives.format(of: notes) == nil, "a text file is not an archive")
    try expect(!Archives.canDecompress([notes, photos]), "mixed items are not decompressed together")

    let photoZip = try Archives.compress([photos])
    try expectEqual(photoZip.lastPathComponent, "Photos.zip", "a folder keeps its name")
    try expect(Archives.format(of: photoZip) == .zip, "the new file is a zip")
    let photoCopy = try Archives.decompress(photoZip)
    try expectEqual(photoCopy.lastPathComponent, "Photos (1)", "the original folder keeps its name")
    try expectEqual(try String(contentsOf: photoCopy.appendingPathComponent("a.jpg")), "pic", "photo bytes")
    try expectEqual(try String(contentsOf: photoCopy.appendingPathComponent(".hidden")), "secret", "hidden files are kept")
    try expectEqual(try String(contentsOf: photoCopy.appendingPathComponent("Nested/b.txt")), "deep", "nested files are kept")

    let notesZip = try Archives.compress([notes])
    try expectEqual(notesZip.lastPathComponent, "notes.txt.zip", "a file keeps its extension")
    let notesCopy = try Archives.decompress(notesZip)
    try expectEqual(notesCopy.lastPathComponent, "notes (1).txt", "the original file keeps its name")
    try expectEqual(try String(contentsOf: notesCopy), "hello", "note bytes")

    let real = directory.appendingPathComponent("real", isDirectory: true)
    try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
    try Data("inside".utf8).write(to: real.appendingPathComponent("inside.txt"))
    let link = directory.appendingPathComponent("link")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
    let linkZip = try Archives.compress([link])
    let linkCopy = try Archives.decompress(linkZip)
    let linkValues = try linkCopy.resourceValues(forKeys: [.isSymbolicLinkKey])
    try expect(linkValues.isSymbolicLink == true, "a symlink is stored as a link")

    try Data().write(to: directory.appendingPathComponent("Archive.zip"))
    let bundle = try Archives.compress([notes, photos])
    try expectEqual(bundle.lastPathComponent, "Archive (1).zip", "Archive.zip was already there")
    let expanded = try Archives.decompress(bundle)
    try expectEqual(expanded.lastPathComponent, "Archive (1)", "several items share a folder")
    var isDirectory: ObjCBool = false
    try expect(
        FileManager.default.fileExists(atPath: expanded.path, isDirectory: &isDirectory) && isDirectory.boolValue,
        "the bundle is a folder"
    )
    try expectEqual(try String(contentsOf: expanded.appendingPathComponent("notes.txt")), "hello", "bundled note")
    try expectEqual(try String(contentsOf: expanded.appendingPathComponent("Photos/a.jpg")), "pic", "bundled photo")

    let slip = directory.appendingPathComponent("slip.zip")
    let slipBytes = Data(base64Encoded: "UEsDBBQAAAAAACVLcV0QP9GrBAAAAAQAAAAOAAAALi4vZXNjYXBlZC50eHRub3BlUEsDBBQAAAAAACVLcV2pNed1AwAAAAMAAAAGAAAAb2sudHh0eWVzUEsBAhQDFAAAAAAAJUtxXRA/0asEAAAABAAAAA4AAAAAAAAAAAAAAIABAAAAAC4uL2VzY2FwZWQudHh0UEsBAhQDFAAAAAAAJUtxXak153UDAAAAAwAAAAYAAAAAAAAAAAAAAIABMAAAAG9rLnR4dFBLBQYAAAAAAgACAHAAAABXAAAAAAA=")!
    try slipBytes.write(to: slip)
    try expectThrows({
        _ = try Archives.decompress(slip)
    }, { ($0 as? ArchiveError) == .unsafePath })
    try expect(!FileManager.default.fileExists(atPath: directory.appendingPathComponent("escaped.txt").path), "a slip path is not written")
    try expect(!FileManager.default.fileExists(atPath: directory.appendingPathComponent("ok.txt").path), "a refused archive writes nothing")
}

private func testRarDecompress() throws {
    let directory = try makeTemp()
    defer { try? FileManager.default.removeItem(at: directory) }
    let archive = directory.appendingPathComponent("hello.rar")
    let bytes = Data(base64Encoded: "UmFyIRoHAM+QcwAADQAAAAAAAAAoknQAACkACgAAAAoAAAAAndKAsQAAAAAUMAkAIAAAAGhlbGxvLnR4dGhlbGxvIHJhcgoEsHsAAAcA")!
    try bytes.write(to: archive)
    try expect(Archives.format(of: archive) == .rar, "rar extension")
    try expect(Archives.canDecompress([archive]), "a rar can be decompressed")
    do {
        let file = try Archives.decompress(archive)
        try expectEqual(file.lastPathComponent, "hello.txt", "the file lands beside the archive")
        try expectEqual(try String(contentsOf: file, encoding: .utf8), "hello rar\n", "rar bytes")
    } catch ArchiveError.rarUnavailable {
        return
    }
}

private final class CachedPreview: NSObject {
    let name: String
    init(_ name: String) { self.name = name }
}

private func testPreviewCacheDropsABitmapWhenTheFileChanges() throws {
    let directory = try makeTemp()
    defer { try? FileManager.default.removeItem(at: directory) }
    var file = directory.appendingPathComponent("photo.jpg")
    try Data("red".utf8).write(to: file)
    let before = try unwrap(PreviewStamp.read(file), "stamp of the original file")
    let cache = PreviewCache<CachedPreview>()
    cache.store(CachedPreview("old"), for: file, maxPixel: 1600, stamp: before)

    let cached = cache.imageIfCurrent(for: file, maxPixel: 1600)
    try expectEqual(cached?.name, "old", "an unchanged file reuses its preview")
    try expect(cache.imageIfCurrent(for: file, maxPixel: 128) == nil, "a thumbnail is cached apart from the preview")

    try Data("blue-pixels".utf8).write(to: file)
    file.removeAllCachedResourceValues()
    let after = try unwrap(PreviewStamp.read(file), "stamp after the save")
    try expect(before != after, "the save changes the file stamp")
    try expect(cache.image(for: file, maxPixel: 1600, stamp: after) == nil, "a path-only cache would still return the old bitmap")
    try expect(cache.imageIfCurrent(for: file, maxPixel: 1600) == nil, "the preview follows the file now on disk")

    cache.storeIfUnchanged(CachedPreview("stale"), for: file, maxPixel: 1600, stamp: before)
    try expect(cache.imageIfCurrent(for: file, maxPixel: 1600) == nil, "a decode that started before the save is not kept")

    cache.store(CachedPreview("new"), for: file, maxPixel: 1600, stamp: after)
    try expectEqual(cache.imageIfCurrent(for: file, maxPixel: 1600)?.name, "new", "the saved file is cached under its new stamp")

    cache.invalidate(file)
    try expect(cache.imageIfCurrent(for: file, maxPixel: 1600) == nil, "invalidating drops the bitmap even when the stamp is unchanged")
}

private func makeTemp() throws -> URL {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("explorer-tests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private extension FileItem {
    static func sample(
        name: String,
        isDirectory: Bool = false,
        isPackage: Bool = false,
        isSymbolicLink: Bool = false,
        size: Int64? = nil
    ) -> FileItem {
        FileItem(
            url: URL(fileURLWithPath: "/tmp/\(name)"),
            name: name,
            displayName: name,
            isDirectory: isDirectory,
            isPackage: isPackage,
            isSymbolicLink: isSymbolicLink,
            isHidden: false,
            size: size,
            modified: nil,
            kind: isDirectory ? "Folder" : "Document"
        )
    }
}

extension ExplorerCoreTests {
    static func testIgnoreRulesFollowTheGitignoreFormat() throws {
        let rules = IgnoreRules(parsing: """
        # comment
        .DS_Store
        *.log
        build/
        /top.txt
        docs/*.tmp
        !keep.log
        **/cache
        """, base: "/base")
        func url(_ path: String) -> URL { URL(fileURLWithPath: "/base/" + path) }
        let cases: [(String, Bool, Bool)] = [
            (".DS_Store", false, true),
            ("a/.DS_Store", false, true),
            ("x.log", false, true),
            ("keep.log", false, false),
            ("build", true, true),
            ("build", false, false),
            ("top.txt", false, true),
            ("sub/top.txt", false, false),
            ("docs/a.tmp", false, true),
            ("other/a.tmp", false, false),
            ("deep/er/cache", true, true),
            ("readme.md", false, false),
        ]
        for (path, isDirectory, expected) in cases {
            let actual = rules.ignores(url(path), isDirectory: isDirectory)
            if actual != expected {
                throw TestFailure(description: "\(path) dir=\(isDirectory): expected \(expected), got \(actual)")
            }
        }
        if rules.ignores(URL(fileURLWithPath: "/elsewhere/.DS_Store"), isDirectory: false) {
            throw TestFailure(description: "rules leaked outside their base")
        }
    }
}

extension ExplorerCoreTests {
    static func testColumnLayoutsAreSavedPerFolderAndFollowRenames() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("columns-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let database = dir.appendingPathComponent("test.sqlite")
        let photos = URL(fileURLWithPath: "/tmp/Photos", isDirectory: true)
        let layout = [ColumnSetting(id: "name", width: 300), ColumnSetting(id: "dimensions", width: 110)]

        var store = FolderColumnStore(databaseURL: database)
        if store.layout(for: photos) != nil { throw TestFailure(description: "a new folder should have no saved layout") }
        store.save(layout, for: photos)
        store = FolderColumnStore(databaseURL: database)
        if store.layout(for: photos) != layout { throw TestFailure(description: "layout did not survive a restart") }

        let renamed = URL(fileURLWithPath: "/tmp/Pictures", isDirectory: true)
        store.retarget(from: photos, to: renamed)
        if store.layout(for: photos) != nil || store.layout(for: renamed) != layout {
            throw TestFailure(description: "layout did not follow the rename")
        }
        store.reset(renamed)
        store = FolderColumnStore(databaseURL: database)
        if store.layout(for: renamed) != nil { throw TestFailure(description: "reset did not remove the layout") }
    }

    static func testSortByExtensionAndPermissions() throws {
        func item(_ name: String, mode: Int) -> FileItem {
            FileItem(
                url: URL(fileURLWithPath: "/tmp/\(name)"), name: name, displayName: name, isDirectory: false,
                isPackage: false, isSymbolicLink: false, isHidden: false, size: 1, modified: nil, kind: "Document",
                permissions: mode
            )
        }
        let items = [item("b.txt", mode: 0o755), item("a.png", mode: 0o600), item("c.md", mode: 0o644)]
        let byExtension = sortFileItems(items, column: .ext, ascending: true).map(\.name)
        if byExtension != ["c.md", "a.png", "b.txt"] { throw TestFailure(description: "extension order: \(byExtension)") }
        let byPermissions = sortFileItems(items, column: .permissions, ascending: true).map(\.name)
        if byPermissions != ["a.png", "c.md", "b.txt"] { throw TestFailure(description: "permission order: \(byPermissions)") }
    }
}

extension ExplorerCoreTests {
    static func testSortByMediaDetails() throws {
        func item(_ name: String, _ media: MediaInfo?) -> FileItem {
            FileItem(
                url: URL(fileURLWithPath: "/tmp/\(name)"), name: name, displayName: name, isDirectory: false,
                isPackage: false, isSymbolicLink: false, isHidden: false, size: 1, modified: nil, kind: "Image",
                media: media
            )
        }
        let early = Date(timeIntervalSince1970: 1_000)
        let late = Date(timeIntervalSince1970: 2_000)
        let items = [
            item("big.png", MediaInfo(width: 4000, height: 3000, taken: late)),
            item("note.txt", MediaInfo(taken: early)),
            item("small.png", MediaInfo(width: 100, height: 100, taken: early)),
            item("clip.mov", MediaInfo(width: 1920, height: 1080, taken: late, duration: 30)),
            item("unread.png", nil),
        ]
        func names(_ column: SortColumn, _ ascending: Bool) -> [String] {
            sortFileItems(items, column: column, ascending: ascending).map(\.name)
        }
        let taken = names(.taken, true)
        if Array(taken.prefix(2)) != ["small.png", "big.png"] || taken.last != "unread.png" && taken.last != "note.txt" {
            throw TestFailure(description: "taken order: \(taken)")
        }
        if !taken.suffix(2).contains("note.txt") { throw TestFailure(description: "a plain file's date must sort last: \(taken)") }
        let size = names(.dimensions, false)
        if Array(size.prefix(3)) != ["big.png", "clip.mov", "small.png"] { throw TestFailure(description: "dimension order: \(size)") }
        let length = names(.duration, true)
        if length.first != "clip.mov" { throw TestFailure(description: "duration order: \(length)") }
    }
}

extension ExplorerCoreTests {
    static func testScanFillsTheFileDetails() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("details-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("Report.TXT")
        try "hello".write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o640], ofItemAtPath: file.path)
        let items = try DirectoryScanner.scan(url: dir, showHidden: true)
        guard let item = items.first else { throw TestFailure(description: "nothing scanned") }
        if item.permissions != 0o640 { throw TestFailure(description: "permissions: \(String(describing: item.permissions))") }
        if item.fileExtension != "txt" { throw TestFailure(description: "extension: \(item.fileExtension)") }
        if item.created == nil || item.accessed == nil || item.modified == nil {
            throw TestFailure(description: "dates missing: \(String(describing: item.created)) \(String(describing: item.accessed))")
        }
        if item.owner != NSUserName() { throw TestFailure(description: "owner: \(String(describing: item.owner))") }
    }
}
