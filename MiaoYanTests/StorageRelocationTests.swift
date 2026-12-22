import XCTest

@testable import MiaoYan

/// Renaming a folder moves everything under it; every registered subfolder
/// and every note below must follow, or their saves hit a path that is gone.
final class StorageRelocationTests: XCTestCase {

    @MainActor
    private func withMoveLibrary(storage suppliedStorage: Storage? = nil, _ body: (Storage, Project, Project, URL) async throws -> Void) async throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("MiaoYanFolderMove-\(UUID().uuidString)")
        let rootURL = base.appendingPathComponent("Library", isDirectory: true)
        let sourceURL = rootURL.appendingPathComponent("Work", isDirectory: true)
        try FileManager.default.createDirectory(at: sourceURL.appendingPathComponent("Nested"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: rootURL.appendingPathComponent("Archive"), withIntermediateDirectories: true)
        let storage = suppliedStorage ?? Storage(loadsLibrary: false)
        let root = Project(url: rootURL, isRoot: true, isDefault: true)
        _ = storage.add(project: root)
        let source = try XCTUnwrap(storage.getChildProjects(project: root).first { $0.url.path == sourceURL.path })
        _ = storage.subfolders(of: source)
        defer {
            let projects = storage.getProjects().filter { $0.url.path.hasPrefix(rootURL.path) }
            for project in projects {
                UserDefaults.standard.removeObject(forKey: project.url.path)
                storage.removeBy(project: project)
            }
            try? FileManager.default.removeItem(at: base)
        }
        try await body(storage, root, source, base)
    }

    /// A test build whose settings name a folder that is gone used to fall
    /// back to the iCloud library and load the maintainer's own notes.
    @MainActor
    func testTheTestsNeverOpenTheLibraryTheSettingsName() throws {
        let defaults = UserDefaults.standard
        let saved = defaults.object(forKey: "storageUrl")
        defer { defaults.set(saved, forKey: "storageUrl") }
        defaults.set("/nonexistent/MiaoYan-\(UUID().uuidString)", forKey: "storageUrl")

        let library = try XCTUnwrap(UserDefaultsManagement.testLibrary)
        XCTAssertEqual(UserDefaultsManagement.storageUrl, library)
        XCTAssertEqual(UserDefaultsManagement.storagePath, library.path)
        XCTAssertTrue(library.path.hasPrefix(FileManager.default.temporaryDirectory.resolvingSymlinksInPath().path))
    }

    /// Only the Trash folder itself is kept out of the sidebar; a folder whose
    /// name or ancestor merely contains "Trash" is the user's own.
    @MainActor
    func testFolderNamedLikeTrashIsListedButTrashIsNot() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("MiaoYanTrashName-\(UUID().uuidString)")
        let rootURL = base.appendingPathComponent("Library", isDirectory: true)
        for name in ["Trash Talk", "Trash", "Recycle Trash Can"] {
            try FileManager.default.createDirectory(at: rootURL.appendingPathComponent(name), withIntermediateDirectories: true)
        }
        let storage = Storage(loadsLibrary: false)
        let root = Project(url: rootURL, isRoot: true, isDefault: true)
        _ = storage.add(project: root)
        defer {
            for project in storage.getProjects().filter({ $0.url.path.hasPrefix(rootURL.path) }) {
                UserDefaults.standard.removeObject(forKey: project.url.path)
                storage.removeBy(project: project)
            }
            try? FileManager.default.removeItem(at: base)
        }

        let names = Set(storage.getChildProjects(project: root).map { $0.url.lastPathComponent })
        XCTAssertTrue(names.contains("Trash Talk"))
        XCTAssertTrue(names.contains("Recycle Trash Can"))
        XCTAssertFalse(names.contains("Trash"))
    }

    @MainActor
    func testMovingFolderPreservesNotesAttachmentsHistoryAndSettings() async throws {
        try await withMoveLibrary { storage, root, source, _ in
            let nested = try XCTUnwrap(storage.getChildProjects(project: source).first)
            let url = nested.url.appendingPathComponent("note.md")
            try "unchanged body".write(to: url, atomically: true, encoding: .utf8)
            let note = Note(url: url, with: nested)
            note.content = NSMutableAttributedString(string: "unchanged body")
            storage.add(note)
            let editor = EditTextView(frame: .zero)
            editor.publishStorage(note.content, owner: note)
            let image = nested.url.appendingPathComponent("i/image.png")
            try FileManager.default.createDirectory(at: image.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data([1, 2, 3]).write(to: image)
            source.showInCommon = false
            source.saveSettings()
            nested.saveSettings()
            let oldSource = source.url
            let oldNested = nested.url
            let previousSelected = UserDefaultsManagement.lastSelectedURL
            let previousProject = UserDefaultsManagement.lastProjectPath
            UserDefaultsManagement.lastSelectedURL = note.url
            UserDefaultsManagement.lastProjectPath = nested.url.path
            let versions = AppEnvironment.current.versionManager
            versions.saveVersionIfNeeded(for: note, force: true)
            versions.waitForPendingWork()
            XCTAssertTrue(versions.hasVersions(for: note))
            defer {
                UserDefaultsManagement.lastSelectedURL = previousSelected
                UserDefaultsManagement.lastProjectPath = previousProject
                versions.removeVersions(for: note)
                versions.waitForPendingWork()
            }

            try await storage.moveFolder(source, to: root.url.appendingPathComponent("Archive"))
            versions.waitForPendingWork()

            let expected = root.url.appendingPathComponent("Archive/Work/Nested/note.md")
            XCTAssertEqual(note.url.path, expected.path)
            XCTAssertTrue(storage.getBy(url: expected) === note)
            XCTAssertTrue(editor.storageNote === note)
            XCTAssertEqual(try String(contentsOf: note.url, encoding: .utf8), "unchanged body")
            XCTAssertEqual(try Data(contentsOf: expected.deletingLastPathComponent().appendingPathComponent("i/image.png")), Data([1, 2, 3]))
            XCTAssertEqual(source.parent?.url.path, root.url.appendingPathComponent("Archive").path)
            XCTAssertTrue(nested.parent === source)
            XCTAssertTrue(note.project === nested)
            XCTAssertFalse(FileManager.default.fileExists(atPath: oldSource.path))
            XCTAssertNil(UserDefaults.standard.object(forKey: oldSource.path))
            XCTAssertNil(UserDefaults.standard.object(forKey: oldNested.path))
            XCTAssertEqual(UserDefaults.standard.dictionary(forKey: source.url.path)?["showInCommon"] as? Bool, false)
            XCTAssertEqual(UserDefaultsManagement.lastSelectedURL?.path, expected.path)
            XCTAssertEqual(UserDefaultsManagement.lastProjectPath, nested.url.path)
            XCTAssertEqual(versions.versions(for: note).count, 1)
            XCTAssertEqual(try String(contentsOf: XCTUnwrap(versions.versions(for: note).first?.url), encoding: .utf8), "unchanged body")
            XCTAssertFalse(storage.isMovingFolder)
        }
    }

    /// A library opened through a symlink: storage may record folders and
    /// notes under either spelling, and a rename must move both.
    @MainActor
    func testRenamingAFolderInASymlinkedLibraryMovesItsNotes() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("MiaoYanSymlinkRename-\(UUID().uuidString)")
        let realRoot = base.appendingPathComponent("Real", isDirectory: true)
        let work = realRoot.appendingPathComponent("Work", isDirectory: true)
        try FileManager.default.createDirectory(at: work.appendingPathComponent("Nested"), withIntermediateDirectories: true)
        try "top".write(to: work.appendingPathComponent("top.md"), atomically: true, encoding: .utf8)
        try "deep".write(to: work.appendingPathComponent("Nested/deep.md"), atomically: true, encoding: .utf8)
        let link = base.appendingPathComponent("Link", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: realRoot)
        let storage = Storage(loadsLibrary: false)
        let root = Project(url: link, isRoot: true, isDefault: true)
        _ = storage.add(project: root)
        defer {
            for project in storage.getProjects() { storage.removeBy(project: project) }
            try? FileManager.default.removeItem(at: base)
        }
        let folder = try XCTUnwrap(storage.getChildProjects(project: root).first { $0.url.lastPathComponent == "Work" })
        storage.loadMissingNotes(for: folder)
        for sub in storage.subfolders(of: folder) { storage.loadMissingNotes(for: sub) }
        let notes = storage.noteList.filter { ["top.md", "deep.md"].contains($0.url.lastPathComponent) }
        XCTAssertEqual(notes.count, 2)

        _ = try XCTUnwrap(storage.renameFolder(folder, to: "Play"))

        for note in notes {
            XCTAssertTrue(FileManager.default.fileExists(atPath: note.url.path), note.url.path)
        }
        for project in storage.getProjects() where project.url.path.hasPrefix(base.path) || project.url.path.hasPrefix(base.resolvingSymlinksInPath().path) {
            XCTAssertTrue(FileManager.default.fileExists(atPath: project.url.path), project.url.path)
        }
    }

    @MainActor
    func testPromotingFolderToLibraryRootUpdatesParent() async throws {
        try await withMoveLibrary { storage, root, source, _ in
            let nested = try XCTUnwrap(storage.getChildProjects(project: source).first)
            try await storage.moveFolder(nested, to: root.url)
            XCTAssertEqual(nested.url.path, root.url.appendingPathComponent("Nested").path)
            XCTAssertTrue(nested.parent === root)
            XCTAssertTrue(storage.getChildProjects(project: root).contains { $0 === nested })
            XCTAssertFalse(storage.getChildProjects(project: source).contains { $0 === nested })
        }
    }

    /// Moving a linked folder moved the folder it points to and left the link broken.
    @MainActor
    func testALinkedFolderIsNotMoved() async throws {
        try await withMoveLibrary { storage, root, source, _ in
            let nested = try XCTUnwrap(storage.getChildProjects(project: source).first)
            nested.linkURL = root.url.appendingPathComponent("Alias", isDirectory: false)
            do {
                try await storage.moveFolder(nested, to: root.url)
                XCTFail("a linked folder moved")
            } catch {
                XCTAssertEqual(error as? Storage.FolderMoveError, .protectedFolder)
            }
            XCTAssertTrue(FileManager.default.fileExists(atPath: source.url.appendingPathComponent("Nested").path))
        }
    }

    /// Deleting a folder dropped only its own notes: its registered
    /// subfolders stayed Move targets that recreated the deleted path.
    @MainActor
    func testRemovingAFolderDropsItsSubfoldersAndTheirNotes() async throws {
        try await withMoveLibrary { storage, root, source, _ in
            let nested = try XCTUnwrap(storage.getChildProjects(project: source).first)
            // Registered by path alone, the way a Move or a scan may add one.
            let deeperURL = nested.url.appendingPathComponent("Deeper", isDirectory: true)
            try FileManager.default.createDirectory(at: deeperURL, withIntermediateDirectories: true)
            let deeper = Project(url: deeperURL)
            _ = storage.add(project: deeper)
            let sibling = try XCTUnwrap(storage.getChildProjects(project: root).first { $0.url.lastPathComponent == "Archive" })
            var notes: [Note] = []
            for (folder, name) in [(source, "own.md"), (nested, "nested.md"), (deeper, "deeper.md"), (sibling, "kept.md")] {
                let url = folder.url.appendingPathComponent(name)
                try name.write(to: url, atomically: true, encoding: .utf8)
                let note = Note(url: url, with: folder)
                note.sharedStorage = storage
                note.load()
                storage.add(note)
                notes.append(note)
            }

            storage.removeBy(project: source)

            let paths = storage.getProjects().map(\.url.path)
            for gone in [source, nested, deeper] {
                XCTAssertFalse(paths.contains(gone.url.path), "\(gone.url.lastPathComponent) left storage")
            }
            XCTAssertTrue(paths.contains(sibling.url.path), "a sibling folder stays")
            for note in notes.dropLast() {
                XCTAssertFalse(storage.noteList.contains { $0 === note }, "\(note.name) left storage")
                note.save(attributed: NSAttributedString(string: "late"))
                XCTAssertFalse(note.flushPendingSave(globalStorage: false), "\(note.name) is retired")
            }
            XCTAssertTrue(storage.noteList.contains { $0 === notes.last }, "the sibling's note stays")
        }
    }

    /// Deleting a folder moved it to the Trash first and flushed its notes
    /// afterwards, so an edit typed in the last 1.5s found its file gone and
    /// never reached the Trash copy. Both sidebars delete through
    /// `Storage.trashFolder`, which flushes before the move.
    @MainActor
    func testDeletingAFolderWritesWaitingEditsBeforeTheMove() async throws {
        try await withMoveLibrary { storage, _, source, _ in
            let nested = try XCTUnwrap(storage.getChildProjects(project: source).first)
            var notes: [Note] = []
            for (folder, name) in [(source, "own.md"), (nested, "nested.md")] {
                let url = folder.url.appendingPathComponent(name)
                try "before".write(to: url, atomically: true, encoding: .utf8)
                let note = Note(url: url, with: folder)
                note.sharedStorage = storage
                note.load()
                storage.add(note)
                note.save(attributed: NSAttributedString(string: "typed just now"))
                notes.append(note)
            }

            storage.flushPendingSaves(inside: source)

            for note in notes {
                XCTAssertFalse(note.needsSave, "\(note.name) has no edit left waiting")
                XCTAssertEqual(try String(contentsOf: note.url, encoding: .utf8), "typed just now", note.name)
            }
            let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            for path in ["Shell/ShellModel+Folders.swift", "Views/SidebarProjectView.swift"] {
                let source = try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
                XCTAssertNotNil(source.range(of: "try self.storage.trashFolder(project)"), "\(path) deletes through Storage.trashFolder")
                XCTAssertNil(source.range(of: "FileManager.default.moveItem(at: project.url"), "\(path) moves no folder itself")
            }
            let storageSource = try String(contentsOf: root.appendingPathComponent("Business/Storage.swift"), encoding: .utf8)
            let trashFolder = try XCTUnwrap(storageSource.range(of: "func trashFolder(_ project: Project"))
            let body = storageSource[trashFolder.upperBound...]
            let flush = try XCTUnwrap(body.range(of: "flushPendingSaves(inside: project)"))
            let move = try XCTUnwrap(body.range(of: "try FileManager.default.moveItem(at: listedURL, to: destination)"))
            XCTAssertLessThan(flush.lowerBound, move.lowerBound, "Storage.trashFolder flushes before the folder moves")
        }
    }

    @MainActor
    func testMovingToCurrentParentDoesNothing() async throws {
        try await withMoveLibrary { storage, root, source, _ in
            let before = source.url
            try await storage.moveFolder(source, to: root.url)
            XCTAssertEqual(source.url, before)
            XCTAssertTrue(FileManager.default.fileExists(atPath: before.path))
            XCTAssertTrue(source.parent === root)
        }
    }

    @MainActor
    func testMovedFolderTreeKeepsRegisteredInstanceAndCanMoveAgain() async throws {
        try await withMoveLibrary { storage, root, source, _ in
            try await storage.moveFolder(source, to: root.url.appendingPathComponent("Archive"))
            let parent = try XCTUnwrap(source.parent)
            let rowProject = try XCTUnwrap(storage.subfolders(of: parent).first { $0.url.path == source.url.path })
            XCTAssertTrue(rowProject === source, "a sidebar refresh must not return an unregistered twin")
            try await storage.moveFolder(rowProject, to: root.url)
            XCTAssertEqual(source.url.path, root.url.appendingPathComponent("Work").path)
            XCTAssertTrue(source.parent === root)
        }
    }

    @MainActor
    func testReloadingMovedFolderKeepsOneInstanceOfEachNote() async throws {
        try await withMoveLibrary { storage, root, source, _ in
            let originalURL = source.url.appendingPathComponent("open.md")
            try "open note".write(to: originalURL, atomically: true, encoding: .utf8)
            storage.loadMissingNotes(for: source)
            let open = try XCTUnwrap(storage.getBy(url: originalURL))
            try await storage.moveFolder(source, to: root.url.appendingPathComponent("Archive"))
            try "new external note".write(to: source.url.appendingPathComponent("new.md"), atomically: true, encoding: .utf8)

            storage.loadMissingNotes(for: source)

            XCTAssertEqual(storage.noteList.count, 2)
            XCTAssertEqual(storage.noteList.filter { $0.url.path == open.url.path }.count, 1)
            XCTAssertTrue(storage.getBy(url: open.url) === open)
        }
    }

    @MainActor
    func testMovingFolderFlushesPendingSave() async throws {
        try await withMoveLibrary { storage, root, source, _ in
            let url = source.url.appendingPathComponent("pending.md")
            try "old body".write(to: url, atomically: true, encoding: .utf8)
            let note = Note(url: url, with: source)
            storage.add(note)
            note.save(attributed: NSAttributedString(string: "new body"))
            XCTAssertTrue(note.needsSave)
            try await storage.moveFolder(source, to: root.url.appendingPathComponent("Archive"))
            XCTAssertFalse(note.needsSave)
            XCTAssertEqual(try String(contentsOf: note.url, encoding: .utf8), "new body")
            XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
            AppEnvironment.current.versionManager.removeVersions(for: note)
        }
    }

    @MainActor
    func testFolderMoveRejectsItselfDescendantsAndDestinationAliases() async throws {
        try await withMoveLibrary { storage, root, source, _ in
            let alias = root.url.appendingPathComponent("Alias")
            try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: source.url.appendingPathComponent("Nested"))
            for destination in [source.url, source.url.appendingPathComponent("Nested"), alias] {
                do {
                    try await storage.moveFolder(source, to: destination)
                    XCTFail("a folder cannot move into itself through any path")
                } catch {
                    XCTAssertEqual(error as? Storage.FolderMoveError, .descendant)
                }
                XCTAssertTrue(source.parent === root)
                XCTAssertTrue(FileManager.default.fileExists(atPath: source.url.path))
                XCTAssertFalse(storage.isMovingFolder)
            }
        }
    }

    @MainActor
    func testFolderMoveRejectsConflictWithoutOverwriting() async throws {
        try await withMoveLibrary { storage, root, source, _ in
            let destination = root.url.appendingPathComponent("Archive")
            let conflict = destination.appendingPathComponent("Work")
            try FileManager.default.createDirectory(at: conflict, withIntermediateDirectories: true)
            let sentinel = conflict.appendingPathComponent("keep.md")
            try "keep me".write(to: sentinel, atomically: true, encoding: .utf8)
            do {
                try await storage.moveFolder(source, to: destination)
                XCTFail("a destination with the same name must be preserved")
            } catch {
                XCTAssertEqual(error as? Storage.FolderMoveError, .conflict)
            }
            XCTAssertEqual(try String(contentsOf: sentinel, encoding: .utf8), "keep me")
            XCTAssertTrue(FileManager.default.fileExists(atPath: source.url.path))
            XCTAssertTrue(source.parent === root)
        }
    }

    @MainActor
    func testFolderMoveRejectsOutsideLibraryAndSymlinkEscape() async throws {
        try await withMoveLibrary { storage, root, source, base in
            let outside = base.appendingPathComponent("Outside")
            try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
            let alias = root.url.appendingPathComponent("Escape")
            try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: outside)
            for destination in [outside, alias] {
                do {
                    try await storage.moveFolder(source, to: destination)
                    XCTFail("a destination outside the library must not be accepted")
                } catch {
                    XCTAssertEqual(error as? Storage.FolderMoveError, .invalidDestination)
                }
            }
            XCTAssertTrue(source.parent === root)
            XCTAssertFalse(FileManager.default.fileExists(atPath: outside.appendingPathComponent("Work").path))
        }
    }

    @MainActor
    func testFolderMoveRejectsProtectedDestinationsAndLibraryRoot() async throws {
        try await withMoveLibrary { storage, root, source, _ in
            for name in ["i", "files", ".Trash", ".hidden"] {
                let destination = root.url.appendingPathComponent(name)
                try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
                do {
                    try await storage.moveFolder(source, to: destination)
                    XCTFail("protected folders must not become note destinations")
                } catch {
                    XCTAssertEqual(error as? Storage.FolderMoveError, .invalidDestination)
                }
            }
            do {
                try await storage.moveFolder(root, to: source.url)
                XCTFail("the library root must never be moved")
            } catch {
                XCTAssertEqual(error as? Storage.FolderMoveError, .protectedFolder)
            }
            XCTAssertTrue(FileManager.default.fileExists(atPath: source.url.path))
        }
    }

    @MainActor
    func testFolderMoveRejectsFinderHiddenDestination() async throws {
        try await withMoveLibrary { storage, root, source, _ in
            var hidden = root.url.appendingPathComponent("HiddenByFinder")
            try FileManager.default.createDirectory(at: hidden, withIntermediateDirectories: true)
            var values = URLResourceValues()
            values.isHidden = true
            try hidden.setResourceValues(values)
            XCTAssertEqual(try hidden.resourceValues(forKeys: [.isHiddenKey]).isHidden, true)
            do {
                try await storage.moveFolder(source, to: hidden)
                XCTFail("a Finder-hidden destination must be rejected even without a dot prefix")
            } catch {
                XCTAssertEqual(error as? Storage.FolderMoveError, .invalidDestination)
            }
            XCTAssertTrue(FileManager.default.fileExists(atPath: source.url.path))
        }
    }

    @MainActor
    func testFailedPendingSaveLeavesFolderAtOriginalPath() async throws {
        try await withMoveLibrary { storage, root, source, _ in
            let url = source.url.appendingPathComponent("missing.md")
            try "original".write(to: url, atomically: true, encoding: .utf8)
            let note = Note(url: url, with: source)
            storage.add(note)
            note.save(attributed: NSAttributedString(string: "pending content"))
            try FileManager.default.removeItem(at: url)
            let oldURL = source.url
            do {
                try await storage.moveFolder(source, to: root.url.appendingPathComponent("Archive"))
                XCTFail("a failed save must stop the directory move")
            } catch {
                XCTAssertEqual(error as? Storage.FolderMoveError, .unsavedChanges)
            }
            XCTAssertEqual(source.url, oldURL)
            XCTAssertTrue(source.parent === root)
            XCTAssertTrue(FileManager.default.fileExists(atPath: oldURL.path))
            XCTAssertTrue(note.needsSave)
            note.discardPendingSave()
        }
    }

    @MainActor
    func testSaveDuringRelocationKeepsNewContentUntilFinalPath() async throws {
        try await withMoveLibrary { storage, root, source, _ in
            let oldURL = source.url.appendingPathComponent("editing.md")
            try "original".write(to: oldURL, atomically: true, encoding: .utf8)
            let note = Note(url: oldURL, with: source)
            storage.add(note)
            note.isMovingWithFolder = true
            defer { note.isMovingWithFolder = false; note.discardPendingSave() }
            note.save(attributed: NSAttributedString(string: "edited during move"))
            XCTAssertFalse(note.flushPendingSave(globalStorage: false))
            XCTAssertEqual(try String(contentsOf: oldURL, encoding: .utf8), "original")
            XCTAssertTrue(note.needsSave)

            let target = root.url.appendingPathComponent("Archive/Work")
            try FileManager.default.moveItem(at: source.url, to: target)
            storage.relocateFolder(source, to: target)
            note.isMovingWithFolder = false
            XCTAssertTrue(note.flushPendingSave(globalStorage: false))
            XCTAssertEqual(try String(contentsOf: note.url, encoding: .utf8), "edited during move")
            XCTAssertFalse(FileManager.default.fileExists(atPath: oldURL.path))
            AppEnvironment.current.versionManager.removeVersions(for: note)
        }
    }

    @available(macOS 14, *)
    @MainActor
    func testShellFolderMovePreservesOpenNoteInMultipleSelection() async throws {
        try await withMoveLibrary(storage: AppEnvironment.current.storage) { storage, root, source, _ in
            let previousSort = UserDefaultsManagement.sort
            let previousDirection = UserDefaultsManagement.sortDirection
            UserDefaultsManagement.sort = .title
            UserDefaultsManagement.sortDirection = false
            defer {
                UserDefaultsManagement.sort = previousSort
                UserDefaultsManagement.sortDirection = previousDirection
            }
            let firstURL = source.url.appendingPathComponent("first.md")
            let openURL = source.url.appendingPathComponent("open.md")
            try "first".write(to: firstURL, atomically: true, encoding: .utf8)
            try "open".write(to: openURL, atomically: true, encoding: .utf8)
            storage.loadMissingNotes(for: source)
            let first = try XCTUnwrap(storage.getBy(url: firstURL))
            let open = try XCTUnwrap(storage.getBy(url: openURL))
            let previousSelected = UserDefaultsManagement.lastSelectedURL
            let previousScope = UserDefaults.standard.object(forKey: "ShellScope")
            defer {
                UserDefaultsManagement.lastSelectedURL = previousSelected
                UserDefaults.standard.set(previousScope, forKey: "ShellScope")
            }
            let model = ShellModel()
            model.scope = .project(source.url)
            model.reload()
            for _ in 0..<100 where model.notes.count < 2 { await Task.yield() }
            XCTAssertEqual(model.notes.count, 2)
            model.clickNote(open, modifiers: [])
            model.clickNote(first, modifiers: .command)
            XCTAssertTrue(model.selectedNote === open)
            XCTAssertTrue(model.selectedNotes.first === first)

            try await model.moveFolder(source, to: root.url.appendingPathComponent("Archive"))
            for _ in 0..<100 where model.notes.count < 2 { await Task.yield() }

            XCTAssertEqual(model.selectedNoteURL?.path, open.url.path)
            XCTAssertTrue(model.selectedNote === open)
            XCTAssertTrue(model.isSelected(first))
            XCTAssertTrue(model.isSelected(open))
            XCTAssertEqual(model.scope, .project(source.url))
        }
    }

    @MainActor
    func testRenamingAFolderMovesItsSubfoldersAndTheirNotes() {
        let base = URL(fileURLWithPath: "/tmp/miaoyan-relocate-\(UUID().uuidString)")
        let storage = Storage(loadsLibrary: false)
        let work = Project(url: base.appendingPathComponent("Work"), label: "Work")
        let year = Project(url: base.appendingPathComponent("Work/2024"), label: "2024", parent: work)
        let other = Project(url: base.appendingPathComponent("Workshop"), label: "Workshop")
        _ = storage.add(project: work)
        _ = storage.add(project: year)
        _ = storage.add(project: other)
        let top = Note(url: base.appendingPathComponent("Work/a.md"), with: work)
        let deep = Note(url: base.appendingPathComponent("Work/2024/b.md"), with: year)
        let outside = Note(url: base.appendingPathComponent("Workshop/c.md"), with: other)
        [top, deep, outside].forEach(storage.add)

        storage.relocateFolder(work, to: base.appendingPathComponent("Jobs"))

        XCTAssertEqual(work.url.path, base.appendingPathComponent("Jobs").path)
        XCTAssertEqual(work.label, "Jobs")
        XCTAssertEqual(year.url.path, base.appendingPathComponent("Jobs/2024").path)
        XCTAssertEqual(top.url.path, base.appendingPathComponent("Jobs/a.md").path)
        XCTAssertEqual(deep.url.path, base.appendingPathComponent("Jobs/2024/b.md").path)
        XCTAssertEqual(outside.url.path, base.appendingPathComponent("Workshop/c.md").path, "a sibling sharing the name prefix stays put")
        XCTAssertTrue(storage.getProjects().contains(work), "the renamed folder is still registered")
    }

    @MainActor
    func testRenamingAFolderKeepsItsSettingsAndRejectsBadNames() async throws {
        try await withMoveLibrary { storage, _, source, _ in
            let nested = try XCTUnwrap(storage.getChildProjects(project: source).first)
            source.showInCommon = false
            source.saveSettings()
            let previousSelected = UserDefaultsManagement.lastSelectedURL
            let previousProject = UserDefaultsManagement.lastProjectPath
            defer {
                UserDefaultsManagement.lastSelectedURL = previousSelected
                UserDefaultsManagement.lastProjectPath = previousProject
            }
            let selected = nested.url.appendingPathComponent("note.md")
            UserDefaultsManagement.lastSelectedURL = selected
            UserDefaultsManagement.lastProjectPath = nested.url.path
            let oldPath = source.url.path

            XCTAssertNil(try storage.renameFolder(source, to: "  "))
            XCTAssertNil(try storage.renameFolder(source, to: source.url.lastPathComponent))
            XCTAssertNil(try storage.renameFolder(source, to: "Archive/Work"))
            XCTAssertEqual(source.url.path, oldPath)

            let renamed = try XCTUnwrap(try storage.renameFolder(source, to: " Jobs "))
            XCTAssertEqual(renamed.lastPathComponent, "Jobs")
            XCTAssertTrue(FileManager.default.fileExists(atPath: renamed.path))
            XCTAssertNil(UserDefaults.standard.object(forKey: oldPath))
            source.showInCommon = true
            source.loadSettings()
            XCTAssertFalse(source.showInCommon, "per-folder settings follow the new path")
            XCTAssertEqual(UserDefaultsManagement.lastSelectedURL?.path, renamed.appendingPathComponent("Nested/note.md").path)
            XCTAssertEqual(UserDefaultsManagement.lastProjectPath, renamed.appendingPathComponent("Nested").path)
        }
    }

    /// File events name /private/var/... while folders are registered by the
    /// resolved /var/... path; a note created there must still find its folder.
    @MainActor
    func testFolderLookupFollowsTheDiskPathOfAFileEvent() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("MiaoYanAlias-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let registered = dir.resolvingSymlinksInPath()
        try XCTSkipUnless(registered.path.hasPrefix("/var/"), "needs the /var alias of the temporary directory")
        let storage = Storage(loadsLibrary: false)
        let root = Project(url: registered, label: "alias", isRoot: true, isDefault: true)
        _ = storage.add(project: root)
        defer { storage.removeBy(project: root) }

        let reported = URL(fileURLWithPath: "/private" + registered.path).appendingPathComponent("new.md")
        XCTAssertTrue(storage.getProjectBy(url: reported) === root)
    }

    // MARK: - SwiftUI shell sidebar

    /// Renaming a folder keeps its open subfolders and a chosen one; a
    /// sibling that only shares the name's prefix is left alone.
    @available(macOS 14, *)
    @MainActor
    func testShellRenameMovesExpandedAndChosenSubfoldersWithTheFolder() {
        let old = "/Library/Work"
        let new = "/Library/Jobs"
        let paths = ["/Library/Work", "/Library/Work/Nested", "/Library/Work/Nested/Deep", "/Library/Workshop", "/Library/Archive"]

        let moved = paths.map { ShellModel.relocated(URL(fileURLWithPath: $0, isDirectory: true), from: old, to: new).path }

        XCTAssertEqual(moved, ["/Library/Jobs", "/Library/Jobs/Nested", "/Library/Jobs/Nested/Deep", "/Library/Workshop", "/Library/Archive"])
    }

    /// A top-level folder dragged from a library reached through a symlink
    /// arrives resolved; it must still match its listed row, or the drop
    /// falls through to import and copies the folder into itself.
    @available(macOS 14, *)
    @MainActor
    func testShellFolderDragMatchesListedPathThroughLibrarySymlink() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("MiaoYanSymlinkOrder-\(UUID().uuidString)")
        let real = base.appendingPathComponent("real/Library", isDirectory: true)
        try FileManager.default.createDirectory(at: real.appendingPathComponent("Work"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: real.appendingPathComponent("Archive"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: base.appendingPathComponent("link"), withDestinationURL: base.appendingPathComponent("real"))
        defer { try? FileManager.default.removeItem(at: base) }
        let listed = base.appendingPathComponent("link/Library")
        let paths = [listed.appendingPathComponent("Work").path, listed.appendingPathComponent("Archive").path]
        let dragged = real.appendingPathComponent("Archive").resolvingSymlinksInPath()
        XCTAssertNotEqual(dragged.path, paths[1], "the drag must arrive on the resolved side for this test to mean anything")

        let source = try XCTUnwrap(ShellModel.listedPath(of: dragged, in: paths))
        let target = try XCTUnwrap(ShellModel.listedPath(of: URL(fileURLWithPath: paths[0]), in: paths))

        XCTAssertEqual(source, paths[1])
        XCTAssertEqual(ShellModel.reorderedFolders(paths, moving: source, onto: target), [paths[1], paths[0]])
        XCTAssertNil(ShellModel.listedPath(of: real.appendingPathComponent("Elsewhere"), in: paths))
    }

    /// A file opened from Finder outside the library is listed under Opened
    /// instead of swapping the library away; it never joins the folders or
    /// All Notes, survives a reload, and deleting it there only closes it:
    /// the file stays where it is and stays out of the library's Trash.
    @MainActor
    func testFinderFileOutsideLibraryOpensUnderOpenedAndDeleteOnlyCloses() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("MiaoYanOpened-\(UUID().uuidString)")
        let rootURL = base.appendingPathComponent("Library", isDirectory: true)
        let outsideURL = base.appendingPathComponent("Elsewhere", isDirectory: true)
        try FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outsideURL, withIntermediateDirectories: true)
        let insideFile = rootURL.appendingPathComponent("Inside.md")
        let outsideFile = outsideURL.appendingPathComponent("Outside.md")
        try "# Inside".write(to: insideFile, atomically: true, encoding: .utf8)
        try "# Outside".write(to: outsideFile, atomically: true, encoding: .utf8)
        let storage = Storage(loadsLibrary: false)
        let root = Project(url: rootURL, isRoot: true, isDefault: true)
        _ = storage.add(project: root)
        defer {
            for project in storage.getProjects().filter({ $0.url.path.hasPrefix(rootURL.path) }) {
                UserDefaults.standard.removeObject(forKey: project.url.path)
                storage.removeBy(project: project)
            }
            try? FileManager.default.removeItem(at: base)
        }

        let inside = try XCTUnwrap(storage.openFromFinder(insideFile))
        XCTAssertFalse(inside.project.isExternal)
        XCTAssertTrue(storage.openedNotes.isEmpty)

        // A file deep in a folder nobody has expanded gets its own folder,
        // not the library root.
        let deepFolder = rootURL.appendingPathComponent("A/B", isDirectory: true)
        try FileManager.default.createDirectory(at: deepFolder, withIntermediateDirectories: true)
        let deepFile = deepFolder.appendingPathComponent("Deep.md")
        try "# Deep".write(to: deepFile, atomically: true, encoding: .utf8)
        let deep = try XCTUnwrap(storage.openFromFinder(deepFile))
        XCTAssertEqual(deep.project.url.path, deepFolder.resolvingSymlinksInPath().path)
        XCTAssertFalse(deep.project.isExternal)

        let outside = try XCTUnwrap(storage.openFromFinder(outsideFile))
        XCTAssertTrue(outside.project.isExternal)
        XCTAssertFalse(outside.project.showInCommon)
        XCTAssertTrue(storage.openFromFinder(outsideFile) === outside)
        XCTAssertEqual(storage.openedNotes.count, 1)
        XCTAssertFalse(storage.getProjects().contains { $0.url.path == outside.project.url.path })
        // Its folder is watched, so another app's edit reaches the editor.
        XCTAssertTrue(storage.getProjectPaths().contains(outside.project.url.path))

        storage.loadProjects()
        XCTAssertTrue(storage.noteList.contains { $0 === outside })

        storage.removeNotes(notes: [outside]) { _ in }
        XCTAssertTrue(FileManager.default.fileExists(atPath: outsideFile.path))
        XCTAssertTrue(storage.openedNotes.isEmpty)
        XCTAssertFalse(storage.noteList.contains { $0 === outside })
        XCTAssertFalse(FileManager.default.fileExists(atPath: rootURL.appendingPathComponent("Trash").path))
    }

    /// The App Store build may read only the file Finder opened, so images
    /// beside it showed as broken icons until the user grants the folder
    /// (#582). A folder with no permissions stands in for the sandbox here.
    @MainActor
    func testAnOpenedNoteAsksForItsFolderOnlyWhenItsImagesCannotBeRead() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("MiaoYanGrant-\(UUID().uuidString)")
        let rootURL = base.appendingPathComponent("Library", isDirectory: true)
        let courseURL = base.appendingPathComponent("Course", isDirectory: true)
        try FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: courseURL.appendingPathComponent("images"), withIntermediateDirectories: true)
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: courseURL.appendingPathComponent("images/shot.png"))
        let lessonFile = courseURL.appendingPathComponent("Lesson.md")
        let plainFile = courseURL.appendingPathComponent("Plain.md")
        let insideFile = rootURL.appendingPathComponent("Inside.md")
        let clipFile = courseURL.appendingPathComponent("Clip.md")
        try "# Clip\n\n[Report.pdf](/files/Report.pdf)\n".write(to: clipFile, atomically: true, encoding: .utf8)
        try "# Lesson\n\n![shot](images/shot.png)\n".write(to: lessonFile, atomically: true, encoding: .utf8)
        try "# Plain\n\nNo pictures.\n".write(to: plainFile, atomically: true, encoding: .utf8)
        try "![shot](images/shot.png)\n".write(to: insideFile, atomically: true, encoding: .utf8)
        let storage = Storage(loadsLibrary: false)
        let root = Project(url: rootURL, isRoot: true, isDefault: true)
        _ = storage.add(project: root)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: courseURL.path)
            for project in storage.getProjects().filter({ $0.url.path.hasPrefix(rootURL.path) }) {
                UserDefaults.standard.removeObject(forKey: project.url.path)
                storage.removeBy(project: project)
            }
            try? FileManager.default.removeItem(at: base)
        }

        let lesson = try XCTUnwrap(storage.openFromFinder(lessonFile))
        let plain = try XCTUnwrap(storage.openFromFinder(plainFile))
        let inside = try XCTUnwrap(storage.openFromFinder(insideFile))
        let clip = try XCTUnwrap(storage.openFromFinder(clipFile))
        XCTAssertNil(storage.folderNeedingAccess(for: lesson), "a readable folder, as in the GitHub build, asks nothing")

        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: courseURL.path)
        XCTAssertEqual(storage.folderNeedingAccess(for: lesson)?.path, lesson.project.url.path)
        XCTAssertEqual(storage.folderNeedingAccess(for: clip)?.path, clip.project.url.path, "a linked file with no image needs the folder too")
        XCTAssertNil(storage.folderNeedingAccess(for: plain), "a note with no local images asks nothing")
        XCTAssertNil(storage.folderNeedingAccess(for: inside), "a library note is read through the library's access")
    }

    @MainActor
    func testOpeningExternalNoteFolderPrunesOpenedNoteAndLoadsSiblings() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("MiaoYanOpenFolder-\(UUID().uuidString)")
        let rootURL = base.appendingPathComponent("Library", isDirectory: true)
        let folderA = base.appendingPathComponent("FolderA", isDirectory: true)
        let folderB = base.appendingPathComponent("FolderB", isDirectory: true)
        try FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: folderA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: folderB, withIntermediateDirectories: true)
        let noteA1 = folderA.appendingPathComponent("First.md")
        let noteA2 = folderA.appendingPathComponent("Second.md")
        let noteB1 = folderB.appendingPathComponent("Other.md")
        try "# First".write(to: noteA1, atomically: true, encoding: .utf8)
        try "# Second".write(to: noteA2, atomically: true, encoding: .utf8)
        try "# Other".write(to: noteB1, atomically: true, encoding: .utf8)

        let wasSingleMode = UserDefaultsManagement.isSingleMode
        let oldSinglePath = UserDefaultsManagement.singleModePath
        let oldSingleBookmark = UserDefaultsManagement.singleModeBookmark
        let oldAccessBookmark = UserDefaultsManagement.singleModeAccessBookmark
        let oldRecent = UserDefaultsManagement.recentSingleLocations
        let storage = Storage(loadsLibrary: false)
        let root = Project(url: rootURL, isRoot: true, isDefault: true)
        _ = storage.add(project: root)
        defer {
            UserDefaultsManagement.isSingleMode = wasSingleMode
            UserDefaultsManagement.singleModePath = oldSinglePath
            UserDefaultsManagement.singleModeBookmark = oldSingleBookmark
            UserDefaultsManagement.singleModeAccessBookmark = oldAccessBookmark
            UserDefaultsManagement.recentSingleLocations = oldRecent
            try? FileManager.default.removeItem(at: base)
        }

        let openedA1 = try XCTUnwrap(storage.openFromFinder(noteA1))
        let openedB1 = try XCTUnwrap(storage.openFromFinder(noteB1))
        XCTAssertTrue(openedA1.project.isExternal)
        XCTAssertEqual(storage.openedNotes.count, 2)

        let menuItem = ViewController.makeOpenExternalFolderMenuItem(target: nil)
        XCTAssertEqual(menuItem.identifier?.rawValue, "noteMenu.openFolder")
        XCTAssertEqual(menuItem.action, #selector(ViewController.openExternalNoteFolder(_:)))

        UserDefaultsManagement.beginSingleMode(for: noteA1)
        storage.reconfigureForSingleMode(originalFileURL: noteA1, siblingFiles: [noteA1, noteA2])

        XCTAssertEqual(storage.openedNotes.count, 1, "only external notes outside the opened folder stay in Opened")
        XCTAssertTrue(storage.openedNotes.first === openedB1)
        let folderNotes = storage.noteList.filter { !$0.project.isExternal }
        XCTAssertEqual(Set(folderNotes.map(\.name)), Set(["First.md", "Second.md"]))
        let matched = try XCTUnwrap(storage.getBy(url: noteA1.resolvingSymlinksInPath()))
        XCTAssertFalse(matched.project.isExternal, "getBy(url:) must resolve to the loaded folder note, not a stale external copy")
    }
}
