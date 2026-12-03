import CryptoKit
import Foundation
import Security

/// Where pasted images go when Image Upload is set to S3 / R2: any bucket
/// that speaks the S3 API (Cloudflare R2, Amazon S3, MinIO and the like),
/// written with a signed PUT so nobody has to install an uploader app.
struct S3UploadConfig: Equatable, Sendable {
    /// The bucket's S3 API address as the provider shows it:
    /// `https://<account>.r2.cloudflarestorage.com/<bucket>` on R2 (and
    /// `host/bucket` anywhere else), or `<bucket>.s3.<region>.amazonaws.com`
    /// on Amazon. The bucket and the signing region are read from it, so
    /// there is nothing else to type for them.
    var endpoint = ""
    var accessKeyID = ""
    var secretAccessKey = ""
    /// The address the bucket is read from, `https://img.example.com`.
    var publicURL = ""

    /// Every field filled, an address that names a host and a bucket, and
    /// both addresses ones the system lets the app reach.
    var isComplete: Bool {
        endpointBase != nil && bucket != nil
            && [accessKeyID, secretAccessKey, publicURL].allSatisfy { !$0.trimmed.isEmpty }
            && Self.isLoadable(endpoint) && Self.isLoadable(publicURL)
    }

    /// `https`, or `http` to this Mac or the local network (a MinIO on
    /// `127.0.0.1` or `nas.local`). App Transport Security allows local
    /// networking only, so plain `http` to any other host was saved and
    /// then failed on every paste, and it would send the picture in the
    /// clear.
    static func isLoadable(_ address: String) -> Bool {
        let trimmed = address.trimmed
        guard let parts = URLComponents(string: trimmed.contains("://") ? trimmed : "https://" + trimmed),
            var host = parts.host?.lowercased(), !host.isEmpty
        else { return false }
        if host.hasSuffix(".") { host.removeLast() }
        switch parts.scheme?.lowercased() {
        case "https": return true
        #if os(macOS)
            case "http":
                if host.contains(":") {
                    // IPv6: loopback, link-local and unique local addresses.
                    let address = host.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
                    return address == "::1" || ["fe80:", "fc", "fd"].contains { address.hasPrefix($0) }
                }
                let octets = host.split(separator: ".").map { UInt8($0) }
                if octets.count == 4, let first = octets[0], let second = octets[1], !octets.contains(nil) {
                    // Loopback, the private ranges and link-local; any other
                    // address is out on the internet.
                    return first == 127 || first == 10 || (first == 192 && second == 168) || (first == 172 && (16...31).contains(second))
                        || (first == 169 && second == 254)
                }
                return !host.contains(".") || host.hasSuffix(".local")
        #endif
        default: return false
        }
    }

    private var parts: URLComponents? {
        let trimmed = endpoint.trimmed
        let parts = URLComponents(string: trimmed.contains("://") ? trimmed : "https://" + trimmed)
        guard let host = parts?.host, !host.isEmpty else { return nil }
        return parts
    }

    private var hostLabels: [String] { parts?.host?.lowercased().split(separator: ".").map(String.init) ?? [] }

    private static func isRegionLabel(_ label: String) -> Bool {
        label.range(of: #"^[a-z]{2}(-[a-z]+)+-\d+$"#, options: .regularExpression) != nil
    }

    /// Where `s3` starts a virtual-hosted S3 endpoint (`photos.s3.eu-west-1.…`,
    /// `photos.s3.us-west-004.backblazeb2.com`, `photos.s3.cn-north-1.amazonaws.com.cn`):
    /// the labels before it are the bucket name. Uses the last `s3` / `s3-<region>`
    /// label so a bucket itself named `s3-photos` stays intact, while a host
    /// like `api.s3-proxy.corp.com` (not a region label and not AWS) is left as-is.
    private var virtualHostedS3Label: Int? {
        guard let lowerHost = parts?.host?.lowercased() else { return nil }
        let labels = hostLabels
        guard let s3 = labels.lastIndex(where: { $0 == "s3" || $0.hasPrefix("s3-") }), s3 > 0 else { return nil }
        // Wasabi's us-east-1 address carries no region (`photos.s3.wasabisys.com`).
        if lowerHost.hasSuffix(".amazonaws.com") || lowerHost.hasSuffix(".amazonaws.com.cn") || lowerHost.hasSuffix(".wasabisys.com") {
            return s3
        }
        let nonDualstack = Array(labels.dropFirst(s3)).filter { $0 != "dualstack" }
        let regionCandidate: String
        if labels[s3].hasPrefix("s3-") {
            regionCandidate = String(labels[s3].dropFirst(3))
        } else {
            regionCandidate = nonDualstack.count > 1 ? nonDualstack[1] : ""
        }
        return Self.isRegionLabel(regionCandidate) ? s3 : nil
    }

    private var virtualHostedBucket: String? {
        guard let s3 = virtualHostedS3Label, s3 > 0 else { return nil }
        return hostLabels.prefix(s3).joined(separator: ".")
    }

    /// The first path segment, else the labels before `s3` in a virtual-hosted S3 address.
    var bucket: String? {
        if let first = parts?.path.split(separator: "/").first.map(String.init), !first.isEmpty {
            let decoded = first.removingPercentEncoding ?? first
            if let vBucket = virtualHostedBucket, decoded.caseInsensitiveCompare(vBucket) == .orderedSame {
                return vBucket
            }
            return decoded
        }
        return virtualHostedBucket
    }

    /// `auto` on R2; the label after `s3.` (or after `s3-`) wherever the host
    /// names one, as Amazon, Backblaze and Wasabi do; else `us-east-1`, which
    /// Amazon's global host, MinIO and most other stores take.
    var signingRegion: String {
        let labels = hostLabels.filter { $0 != "dualstack" }
        if parts?.host?.lowercased().hasSuffix(".r2.cloudflarestorage.com") == true { return "auto" }
        // Only a label shaped like a region counts, so a MinIO host such as
        // `s3-proxy.corp.com` or `s3.files.corp.com` keeps `us-east-1`.
        if let s3 = labels.lastIndex(where: { $0 == "s3" || $0.hasPrefix("s3-") }) {
            let next = labels[s3].hasPrefix("s3-") ? String(labels[s3].dropFirst(3)) : (s3 + 1 < labels.count ? labels[s3 + 1] : "")
            if Self.isRegionLabel(next) { return next }
        }
        return "us-east-1"
    }

    /// The address's scheme, host and port, with a virtual-hosted bucket
    /// taken off the host, since the PUT names the bucket in its path;
    /// `https` when no scheme was typed, and no port when it is the scheme's
    /// own, which is not sent as Host.
    var endpointBase: URL? {
        guard let parts, var host = parts.host else { return nil }
        let pathSegments = parts.path.split(separator: "/").map(String.init)
        if let s3 = virtualHostedS3Label, s3 > 0, let vBucket = virtualHostedBucket {
            let firstSegment = pathSegments.first.map { $0.removingPercentEncoding ?? $0 }
            if firstSegment == nil || firstSegment?.caseInsensitiveCompare(vBucket) == .orderedSame {
                host = host.split(separator: ".").dropFirst(s3).joined(separator: ".")
            }
        }
        var base = URLComponents()
        base.scheme = parts.scheme
        // Lowercased, as the request sends it: a signature over the host as
        // typed (`R2.example.com`) failed every upload.
        base.host = host.lowercased()
        let defaultPort = parts.scheme?.lowercased() == "http" ? 80 : 443
        base.port = parts.port == defaultPort ? nil : parts.port
        return base.url
    }

    /// Where an object written under `key` is read from.
    func publicLink(forKey key: String) -> String {
        var base = publicURL.trimmed
        if !base.contains("://") { base = "https://" + base }
        while base.hasSuffix("/") { base.removeLast() }
        return base + "/" + S3Signer.encodePath(key)
    }
}

/// AWS Signature Version 4 for S3, the scheme R2 and the other S3-compatible
/// stores accept.
enum S3Signer {
    static let algorithm = "AWS4-HMAC-SHA256"

    struct Credentials {
        var accessKeyID: String
        var secret: String
        var region: String
        var service = "s3"
    }

    /// Every byte but the RFC 3986 unreserved ones percent-encoded, `/` kept
    /// between segments, as S3 canonicalizes an object path.
    static func encodePath(_ path: String) -> String {
        var allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        allowed.insert("/")
        return path.addingPercentEncoding(withAllowedCharacters: allowed) ?? path
    }

    static func hex(_ bytes: some Sequence<UInt8>) -> String {
        bytes.map { String(format: "%02x", $0) }.joined()
    }

    static func sha256Hex(_ data: Data) -> String {
        hex(SHA256.hash(data: data))
    }

    static func signingKey(secret: String, date: String, region: String, service: String) -> SymmetricKey {
        func hmac(_ key: SymmetricKey, _ text: String) -> SymmetricKey {
            SymmetricKey(data: Data(HMAC<SHA256>.authenticationCode(for: Data(text.utf8), using: key)))
        }
        var key = SymmetricKey(data: Data(("AWS4" + secret).utf8))
        for part in [date, region, service, "aws4_request"] {
            key = hmac(key, part)
        }
        return key
    }

    /// The `Authorization` header for a request with no query string.
    /// `headers` are the ones signed, `host` and `x-amz-date` among them;
    /// `path` is already encoded.
    static func authorization(method: String, path: String, headers: [String: String], payloadHash: String, credentials: Credentials) -> String {
        let lowered = Dictionary(headers.map { ($0.key.lowercased(), $0.value.trimmingCharacters(in: .whitespaces)) }, uniquingKeysWith: { $1 })
        let names = lowered.keys.sorted()
        let canonicalHeaders = names.map { "\($0):\(lowered[$0] ?? "")\n" }.joined()
        let signedHeaders = names.joined(separator: ";")
        let canonicalRequest = [method, path, "", canonicalHeaders, signedHeaders, payloadHash].joined(separator: "\n")
        let amzDate = lowered["x-amz-date"] ?? ""
        let date = String(amzDate.prefix(8))
        let scope = "\(date)/\(credentials.region)/\(credentials.service)/aws4_request"
        let stringToSign = [algorithm, amzDate, scope, sha256Hex(Data(canonicalRequest.utf8))].joined(separator: "\n")
        let key = signingKey(secret: credentials.secret, date: date, region: credentials.region, service: credentials.service)
        let signature = hex(HMAC<SHA256>.authenticationCode(for: Data(stringToSign.utf8), using: key))
        return "\(algorithm) Credential=\(credentials.accessKeyID)/\(scope), SignedHeaders=\(signedHeaders), Signature=\(signature)"
    }

    static func amzDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        return formatter.string(from: date)
    }
}

enum S3Uploader {
    enum UploadError: LocalizedError {
        case incompleteSettings
        /// The S3 error code only (`SignatureDoesNotMatch`): the body can
        /// carry the access key id, and this text reaches the diagnostics log.
        case rejected(status: Int, code: String)
        /// Uploaded, but the public URL does not serve it.
        case notPublic(status: Int)

        /// What the writer is told, for the failures they can act on; nil
        /// for the rest, which keep the plain "Upload failed".
        #if os(macOS)
            @MainActor var toast: String? {
                switch self {
                case .rejected(let status, let code):
                    return String(format: I18n.str("The bucket refused the upload (%@). The local image was kept"), code.isEmpty ? "HTTP \(status)" : code)
                case .notPublic:
                    return I18n.str("The public URL does not show the uploaded image. The local image was kept")
                // Also a secret the Keychain no longer gives, while the row
                // still reads as set up.
                case .incompleteSettings:
                    return I18n.str("The image upload settings are incomplete. The local image was kept")
                }
            }
        #endif

        var errorDescription: String? {
            switch self {
            case .incompleteSettings: return "S3 upload settings are incomplete"
            case .rejected(let status, let code): return "S3 upload failed with HTTP \(status) \(code)"
            case .notPublic(let status): return "The public URL answered HTTP \(status) for the uploaded image"
            }
        }

        static func code(in body: Data?) -> String {
            guard let text = body.flatMap({ String(data: $0, encoding: .utf8) }),
                let start = text.range(of: "<Code>"), let end = text.range(of: "</Code>", range: start.upperBound..<text.endIndex)
            else { return "" }
            return String(text[start.upperBound..<end.lowerBound].prefix(64))
        }
    }

    /// `2026/11/shot-1a2b3c4d.png`: a month per folder keeps a bucket
    /// browsable, and eight hex of the content's SHA-256 keep two different
    /// pictures with one name apart. A dropped file keeps its own name
    /// (`image.png`), and the local folder that kept names unique loses the
    /// file once it is uploaded, so the name alone let the next `image.png`
    /// overwrite the first in the bucket.
    static func objectKey(fileName: String, contentHash: String, date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        let parts = calendar.dateComponents([.year, .month], from: date)
        let name = fileName as NSString
        let ext = name.pathExtension
        let stem = name.deletingPathExtension + "-" + contentHash.prefix(8)
        return String(format: "%04d/%02d/", parts.year ?? 0, parts.month ?? 0) + (ext.isEmpty ? stem : stem + "." + ext)
    }

    static func contentType(forExtension ext: String) -> String {
        switch ext.lowercased() {
        case "png": return "image/png"
        case "jpg", "jpeg": return "image/jpeg"
        case "gif": return "image/gif"
        case "webp": return "image/webp"
        case "heic": return "image/heic"
        case "svg": return "image/svg+xml"
        case "bmp": return "image/bmp"
        case "tif", "tiff": return "image/tiff"
        default: return "application/octet-stream"
        }
    }

    /// The signed PUT that writes `body` under `key`, addressed path-style
    /// (`endpoint/bucket/key`), which R2 and MinIO need and S3 accepts.
    static func putRequest(config: S3UploadConfig, key: String, body: Data, contentType: String, date: Date) throws -> URLRequest {
        // A complete config names a base, a host and a bucket.
        guard config.isComplete, let base = config.endpointBase, let host = base.host, let bucket = config.bucket,
            let url = URL(string: base.absoluteString + S3Signer.encodePath("/" + bucket + "/" + key))
        else { throw UploadError.incompleteSettings }
        let path = S3Signer.encodePath("/" + bucket + "/" + key)
        // An IPv6 host goes out in brackets (`[::1]:9000`) and is signed so.
        let signedHost = host.contains(":") ? "[\(host)]" : host
        let hostHeader = base.port.map { "\(signedHost):\($0)" } ?? signedHost
        let payloadHash = S3Signer.sha256Hex(body)
        let amzDate = S3Signer.amzDate(date)
        let signed = ["host": hostHeader, "x-amz-content-sha256": payloadHash, "x-amz-date": amzDate]

        var request = URLRequest(url: url, timeoutInterval: 60)
        request.httpMethod = "PUT"
        request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        request.setValue(payloadHash, forHTTPHeaderField: "x-amz-content-sha256")
        request.setValue(amzDate, forHTTPHeaderField: "x-amz-date")
        request.setValue(
            S3Signer.authorization(
                method: "PUT", path: path, headers: signed, payloadHash: payloadHash,
                credentials: S3Signer.Credentials(
                    accessKeyID: config.accessKeyID.trimmed,
                    secret: config.secretAccessKey.trimmed,
                    region: config.signingRegion)),
            forHTTPHeaderField: "Authorization")
        return request
    }

    /// Uploads the file with the saved settings and answers its public link,
    /// once that link serves it, or the error. Reading the Keychain and the
    /// file and hashing it run off the main thread.
    static func upload(fileAt fileURL: URL, completion: @escaping @Sendable (Result<String, Error>) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let config = S3UploadSettings.load()
            let key: String
            let request: URLRequest
            let body: Data
            do {
                body = try Data(contentsOf: fileURL)
                key = objectKey(fileName: fileURL.lastPathComponent, contentHash: S3Signer.sha256Hex(body), date: Date())
                request = try putRequest(config: config, key: key, body: body, contentType: contentType(forExtension: fileURL.pathExtension), date: Date())
            } catch {
                completion(.failure(error))
                return
            }
            let configuration = URLSessionConfiguration.ephemeral
            configuration.timeoutIntervalForRequest = 60
            configuration.timeoutIntervalForResource = 120
            let session = URLSession(configuration: configuration)
            session.uploadTask(with: request, from: body) { data, response, error in
                if let error {
                    session.finishTasksAndInvalidate()
                    completion(.failure(error))
                    return
                }
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                guard (200..<300).contains(status) else {
                    session.finishTasksAndInvalidate()
                    completion(.failure(UploadError.rejected(status: status, code: UploadError.code(in: data))))
                    return
                }
                // The local copy is trashed once the note links the upload, so
                // a public URL that does not serve it (a typo, the private API
                // host, a bucket without public access) must fail here first.
                let link = config.publicLink(forKey: key)
                guard let linkURL = URL(string: link) else {
                    session.finishTasksAndInvalidate()
                    completion(.failure(UploadError.notPublic(status: 0)))
                    return
                }
                var head = URLRequest(url: linkURL, timeoutInterval: 30)
                head.httpMethod = "HEAD"
                session.dataTask(with: head) { _, response, _ in
                    session.finishTasksAndInvalidate()
                    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                    completion((200..<300).contains(status) ? .success(link) : .failure(UploadError.notPublic(status: status)))
                }.resume()
            }.resume()
        }
    }
}

/// The saved S3 / R2 settings: the secret in the Keychain, the rest in the
/// app's preferences.
enum S3UploadSettings {
    /// Per bundle id, so a `com.tw93.miaoyan.qa` build or a test run never
    /// reads or replaces the secret of the app in daily use.
    private static var keychainService: String { (Bundle.main.bundleIdentifier ?? "com.tw93.miaoyan") + ".s3-upload" }
    private static let keychainAccount = "secret-access-key"
    private enum Key {
        static let endpoint = "s3UploadEndpoint"
        static let accessKeyID = "s3UploadAccessKeyID"
        static let publicURL = "s3UploadPublicURL"
    }

    #if DEBUG
        nonisolated(unsafe) static var secretOverride: (() -> String?)?
    #endif

    static func load() -> S3UploadConfig {
        let defaults = UserDefaults.standard
        #if DEBUG
            let secret = secretOverride?() ?? (secretOverride == nil ? (readSecret() ?? "") : "")
        #else
            let secret = readSecret() ?? ""
        #endif
        return S3UploadConfig(
            endpoint: defaults.string(forKey: Key.endpoint) ?? "",
            accessKeyID: defaults.string(forKey: Key.accessKeyID) ?? "",
            secretAccessKey: secret,
            publicURL: defaults.string(forKey: Key.publicURL) ?? "")
    }

    /// The secret first: when the Keychain refuses it nothing else is
    /// written, so the saved address and key id never sit beside the secret
    /// of the settings before them.
    static func save(_ config: S3UploadConfig) -> Bool {
        guard writeSecret(config.secretAccessKey.trimmed) else { return false }
        let defaults = UserDefaults.standard
        defaults.set(config.endpoint.trimmed, forKey: Key.endpoint)
        defaults.set(config.accessKeyID.trimmed, forKey: Key.accessKeyID)
        defaults.set(config.publicURL.trimmed, forKey: Key.publicURL)
        return true
    }

    /// The host images are read from, without a read of the Keychain.
    static var publicHost: String? {
        let saved = S3UploadConfig(publicURL: UserDefaults.standard.string(forKey: Key.publicURL) ?? "")
        guard !saved.publicURL.isEmpty else { return nil }
        return URL(string: saved.publicLink(forKey: ""))?.host
    }

    private static var baseQuery: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: keychainService, kSecAttrAccount as String: keychainAccount]
    }

    private static func readSecret() -> String? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Only a complete config is saved, so the secret is never empty.
    private static func writeSecret(_ secret: String) -> Bool {
        let data = Data(secret.utf8)
        let update = SecItemUpdate(baseQuery as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if update == errSecSuccess { return true }
        guard update == errSecItemNotFound else { return false }
        var add = baseQuery
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }
}

extension String {
    /// Spaces and line breaks off both ends: a key pasted with its newline
    /// would otherwise sign wrong or break a header.
    fileprivate var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
