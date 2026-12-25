import Foundation

extension URL {
    public func extendedAttribute(forName name: String) throws -> Data {
        try withUnsafeFileSystemRepresentation { fileSystemPath -> Data in
            let length = getxattr(fileSystemPath, name, nil, 0, 0, 0)
            guard length >= 0 else { throw URL.posixError(errno) }

            var data = Data(count: length)
            let count = data.count
            let result = data.withUnsafeMutableBytes {
                getxattr(fileSystemPath, name, $0.baseAddress, count, 0, 0)
            }
            guard result >= 0 else { throw URL.posixError(errno) }
            return data
        }
    }

    public func setExtendedAttribute(data: Data, forName name: String) throws {
        try withUnsafeFileSystemRepresentation { fileSystemPath in
            let result = data.withUnsafeBytes {
                setxattr(fileSystemPath, name, $0.baseAddress, data.count, 0, 0)
            }
            guard result == 0 else { throw URL.posixError(errno) }
        }
    }

    public func removeExtendedAttribute(forName name: String) throws {
        try withUnsafeFileSystemRepresentation { fileSystemPath in
            let result = removexattr(fileSystemPath, name, 0)
            guard result == 0 else { throw URL.posixError(errno) }
        }
    }

    private static func posixError(_ err: Int32) -> NSError {
        NSError(
            domain: NSPOSIXErrorDomain,
            code: Int(err),
            userInfo: [NSLocalizedDescriptionKey: String(cString: strerror(err))]
        )
    }

    public subscript(queryParam: String) -> String? {
        guard let url = URLComponents(string: absoluteString) else { return nil }
        return url.queryItems?.first(where: { $0.name == queryParam })?.value
    }

    public func isRemote() -> Bool {
        absoluteString.hasPrefix("http://") || absoluteString.hasPrefix("https://")
    }

    public var attributes: [FileAttributeKey: Any]? {
        do {
            return try FileManager.default.attributesOfItem(atPath: path)
        } catch let error as NSError {
            // Handle error tracking on main thread for actor isolation
            Task { @MainActor in
                AppDelegate.trackError(error, context: "URL+.fileAttributeError")
            }
        }
        return nil
    }

    public var fileSize: UInt64 {
        self.attributes?[.size] as? UInt64 ?? UInt64(0)
    }

    public var typeIdentifier: String? {
        (try? resourceValues(forKeys: [.typeIdentifierKey]))?.typeIdentifier
    }

    public func isInside(directory: URL) -> Bool {
        let rootPath = directory.resolvingSymlinksInPath().standardizedFileURL.path
        let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        let path = resolvingSymlinksInPath().standardizedFileURL.path
        return path == rootPath || path.hasPrefix(prefix)
    }
}
