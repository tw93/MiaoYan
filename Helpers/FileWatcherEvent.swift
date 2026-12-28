import Foundation

class FileWatcherEvent {
    var id: FSEventStreamEventId
    var path: String
    var flags: FSEventStreamEventFlags

    init(_ eventId: FSEventStreamEventId, _ eventPath: String, _ eventFlags: FSEventStreamEventFlags) {
        id = eventId
        path = eventPath
        flags = eventFlags
    }
}

extension FileWatcherEvent: @unchecked Sendable {}

/// The following code is to differentiate between the FSEvent flag types (aka file event types)
extension FileWatcherEvent {
    /* general */
    var fileChange: Bool { (flags & FSEventStreamEventFlags(kFSEventStreamEventFlagItemIsFile)) != 0 }
    var dirChange: Bool { (flags & FSEventStreamEventFlags(kFSEventStreamEventFlagItemIsDir)) != 0 }
    /* CRUD */
    var created: Bool { (flags & FSEventStreamEventFlags(kFSEventStreamEventFlagItemCreated)) != 0 }
    var removed: Bool { (flags & FSEventStreamEventFlags(kFSEventStreamEventFlagItemRemoved)) != 0 }
    var renamed: Bool { (flags & FSEventStreamEventFlags(kFSEventStreamEventFlagItemRenamed)) != 0 }
    var modified: Bool { (flags & FSEventStreamEventFlags(kFSEventStreamEventFlagItemModified)) != 0 }
}

/// Convenience
extension FileWatcherEvent {
    /* File */
    var fileCreated: Bool { fileChange && created }
    var fileRemoved: Bool { fileChange && removed }
    var fileRenamed: Bool { fileChange && renamed }
    /* Directory */
    var dirRemoved: Bool { dirChange && removed }
    var dirRenamed: Bool { dirChange && renamed }
    /// A folder, or a link that may open one, came, went or changed its name.
    var folderChange: Bool {
        let isLink = (flags & FSEventStreamEventFlags(kFSEventStreamEventFlagItemIsSymlink)) != 0
        return (dirChange || isLink) && (created || removed || renamed)
    }
    /// File Provider can report a child folder materialization as a modified
    /// event on its parent directory rather than a created event on the child.
    var folderChildrenModified: Bool {
        dirChange && modified && !folderChange
    }
    /// Too much happened at once to be sent as events of their own.
    var mustScanFolder: Bool { (flags & FSEventStreamEventFlags(kFSEventStreamEventFlagMustScanSubDirs)) != 0 }
}

/// Simplifies debugging
extension FileWatcherEvent {
    var description: String {
        var result = "The \(fileChange ? "file" : "directory") \(path) was"
        if created {
            result += " created"
        }
        if removed {
            result += " removed"
        }
        if renamed {
            result += " renamed"
        }
        if modified {
            result += " modified"
        }
        return result
    }
}
