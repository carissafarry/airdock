import Foundation
import UniformTypeIdentifiers
#if canImport(Darwin)
import Darwin
#endif

/// Server WebDAV (kelas 1 dan 2) di atas sebuah folder root. Kompatibel dengan Finder (webdavfs)
/// dan menyajikan halaman upload untuk browser di setiap folder.
public final class WebDAVHandler: HTTPHandler, @unchecked Sendable {
    public struct Options: Sendable {
        /// Jangan simpan `._*`, `.DS_Store` dan sejenisnya ke disk (F7).
        public var filterJunk: Bool
        /// Tanggal file foto/video = tanggal diambil (dari EXIF / QuickTime), bukan tanggal upload.
        public var mediaDates: Bool

        public init(filterJunk: Bool = true, mediaDates: Bool = true) {
            self.filterJunk = filterJunk
            self.mediaDates = mediaDates
        }
    }

    let rootProvider: RootProvider
    let authenticator: Authenticator
    let options: Options
    private let locks = LockStore()
    private let fm = FileManager.default
    private let eventLock = NSLock()
    private var _onEvent: (@Sendable (ServerEvent) -> Void)?

    public var onEvent: (@Sendable (ServerEvent) -> Void)? {
        get { eventLock.withLock { _onEvent } }
        set { eventLock.withLock { _onEvent = newValue } }
    }

    public init(rootProvider: RootProvider, credentials: Credentials, options: Options = Options()) {
        self.rootProvider = rootProvider
        self.authenticator = Authenticator(credentials: credentials)
        self.options = options
    }

    func emit(_ event: ServerEvent) {
        onEvent?(event)
    }

    // MARK: - Dispatch

    public func handle(_ req: HTTPRequest, body: HTTPBodyReader) async -> HTTPResponse {
        switch authenticator.check(req) {
        case .authorized:
            break
        case .unauthorized(let stale, let attempted):
            if attempted {
                emit(ServerEvent(kind: .authFailed, path: req.rawPath.removingPercentEncoding ?? req.rawPath,
                                 detail: "Username atau password salah", remote: req.remoteAddress, success: false))
                // Perlambat tebak-tebakan password.
                try? await Task.sleep(nanoseconds: 700_000_000)
            }
            var headers = HTTPHeaders()
            for c in authenticator.challenges(stale: stale) { headers.add("WWW-Authenticate", c) }
            var r = HTTPResponse.text(401, "Login diperlukan untuk mengakses AirDock.\n", headers: headers)
            // Body besar yang belum dikirim/terbaca: tutup koneksi supaya klien mengulang dengan login.
            r.closeConnection = body.hasBody && (body.declaredLength ?? .max) > 256 * 1024
            return r
        }

        let root: URL
        do {
            root = try rootProvider.currentRoot()
        } catch {
            let msg = (error as? LocalizedError)?.errorDescription ?? "SSD tidak tersedia"
            var r = HTTPResponse.text(503, msg + "\n")
            r.headers.set("Retry-After", "10")
            return r
        }

        guard let path = DAVPath.parse(req.rawPath) else {
            return .text(400, "Path tidak valid\n")
        }
        if path.components.contains(where: JunkFiles.isInternal) {
            return .text(404, "Tidak ditemukan\n")
        }

        do {
            switch req.method {
            case "OPTIONS": return options(path: path)
            case "PROPFIND": return try await propfind(req, body: body, path: path, root: root)
            case "PROPPATCH": return try await proppatch(req, body: body, path: path, root: root)
            case "GET", "HEAD": return try get(req, path: path, root: root)
            case "PUT": return try await put(req, body: body, path: path, root: root)
            case "MKCOL": return try await mkcol(req, body: body, path: path, root: root)
            case "DELETE": return try delete(req, path: path, root: root)
            case "COPY", "MOVE": return try copyOrMove(req, path: path, root: root)
            case "LOCK": return try await lock(req, body: body, path: path, root: root)
            case "UNLOCK": return unlock(req, path: path)
            case "POST": return try await post(req, body: body, path: path, root: root)
            default:
                var r = HTTPResponse.text(405, "Metode tidak didukung\n")
                r.headers.set("Allow", Self.allowed)
                return r
            }
        } catch {
            return errorResponse(error, req: req, path: path)
        }
    }

    static let allowed = "OPTIONS, GET, HEAD, POST, PUT, DELETE, MKCOL, COPY, MOVE, PROPFIND, PROPPATCH, LOCK, UNLOCK"

    private func errorResponse(_ error: Error, req: HTTPRequest, path: DAVPath) -> HTTPResponse {
        let status = Self.status(for: error)
        emit(ServerEvent(kind: .error, path: "/" + path.components.joined(separator: "/"),
                         detail: "\(req.method): \(error.localizedDescription)", remote: req.remoteAddress,
                         success: false))
        return .text(status, error.localizedDescription + "\n")
    }

    static func status(for error: Error) -> Int {
        if let e = error as? CocoaError {
            switch e.code {
            case .fileNoSuchFile, .fileReadNoSuchFile: return 404
            case .fileWriteOutOfSpace, .fileWriteVolumeReadOnly: return e.code == .fileWriteOutOfSpace ? 507 : 403
            case .fileWriteNoPermission, .fileReadNoPermission: return 403
            case .fileWriteFileExists: return 412
            default: break
            }
            if let posix = e.userInfo[NSUnderlyingErrorKey] as? NSError, posix.domain == NSPOSIXErrorDomain {
                return status(posix: Int32(posix.code))
            }
        }
        let ns = error as NSError
        if ns.domain == NSPOSIXErrorDomain { return status(posix: Int32(ns.code)) }
        if error is HTTPError { return 400 }
        return 500
    }

    private static func status(posix: Int32) -> Int {
        switch posix {
        case ENOSPC, EDQUOT: return 507
        case ENOENT: return 404
        case EACCES, EPERM, EROFS: return 403
        case EEXIST, ENOTEMPTY: return 412
        default: return 500
        }
    }

    // MARK: - Info file

    struct ItemInfo {
        let path: DAVPath
        let isDirectory: Bool
        let size: UInt64
        let modified: Date
        let created: Date

        var etag: String {
            "\"\(String(size, radix: 16))-\(String(UInt64(max(0, modified.timeIntervalSince1970 * 1000)), radix: 16))\""
        }

        var contentType: String {
            if isDirectory { return "httpd/unix-directory" }
            return WebDAVHandler.mimeType(for: path.name)
        }
    }

    static let infoKeys: [URLResourceKey] = [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey, .creationDateKey]

    func info(_ url: URL, path: DAVPath) -> ItemInfo? {
        var u = url
        u.removeAllCachedResourceValues()
        guard let v = try? u.resourceValues(forKeys: Set(Self.infoKeys)) else { return nil }
        let isDir = v.isDirectory ?? false
        return ItemInfo(path: path, isDirectory: isDir, size: UInt64(v.fileSize ?? 0),
                        modified: v.contentModificationDate ?? Date(timeIntervalSince1970: 0),
                        created: v.creationDate ?? v.contentModificationDate ?? Date(timeIntervalSince1970: 0))
    }

    /// `nil` kalau tidak ada; selain itu `true` untuk folder.
    func exists(_ url: URL) -> Bool? {
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { return nil }
        return isDir.boolValue
    }

    func isHidden(_ name: String) -> Bool {
        JunkFiles.isInternal(name) || (options.filterJunk && JunkFiles.isJunk(name))
    }

    func children(of url: URL, path: DAVPath) throws -> [ItemInfo] {
        let urls = try fm.contentsOfDirectory(at: url, includingPropertiesForKeys: Self.infoKeys, options: [])
        return urls.compactMap { child in
            let name = child.lastPathComponent
            if isHidden(name) { return nil }
            return info(child, path: path.appending(name))
        }
    }

    static func mimeType(for name: String) -> String {
        let ext = (name as NSString).pathExtension
        if !ext.isEmpty, let t = UTType(filenameExtension: ext), let mime = t.preferredMIMEType {
            return mime
        }
        return "application/octet-stream"
    }

    func displayPath(_ path: DAVPath) -> String {
        "/" + path.components.joined(separator: "/")
    }

    // MARK: - OPTIONS

    private func options(path: DAVPath) -> HTTPResponse {
        var h = HTTPHeaders()
        h.set("DAV", "1, 2")
        h.set("MS-Author-Via", "DAV")
        h.set("Allow", Self.allowed)
        h.set("Accept-Ranges", "bytes")
        return HTTPResponse(status: 200, headers: h)
    }

    // MARK: - PROPFIND / PROPPATCH

    private func propfind(_ req: HTTPRequest, body: HTTPBodyReader, path: DAVPath, root: URL) async throws -> HTTPResponse {
        let xml = try await body.readAll()
        guard let request = DAVXML.parsePropfind(xml) else {
            return .text(400, "XML PROPFIND tidak valid\n")
        }
        if !path.isRoot && isHidden(path.name) { return .text(404, "Tidak ditemukan\n") }
        let url = path.url(in: root)
        guard let item = info(url, path: path) else { return .text(404, "Tidak ditemukan\n") }

        let depth = (req.headers["Depth"] ?? "infinity").lowercased()
        var items = [item]
        if item.isDirectory && depth != "0" {
            // Depth infinity diperlakukan seperti 1 supaya folder besar tidak membebani server.
            items += try children(of: url, path: path).sorted { $0.path.name < $1.path.name }
        }

        let quota = volumeQuota(root)
        var out = "<?xml version=\"1.0\" encoding=\"utf-8\"?>\n<D:multistatus xmlns:D=\"DAV:\">\n"
        for it in items {
            out += "<D:response><D:href>\(DAVXML.escape(it.path.href(isCollection: it.isDirectory)))</D:href>"
            switch request {
            case .propname:
                let names = Self.liveProps(for: it, includeQuota: false)
                out += propstat(names.map { DAVXML.element($0, value: nil) }.joined(), status: 200)
            case .allprop:
                let names = Self.liveProps(for: it, includeQuota: false)
                out += propstat(names.map { DAVXML.element($0, value: value(of: $0, for: it, quota: quota)) }.joined(),
                                status: 200)
            case .props(let names):
                var found = "", missing = ""
                for q in names {
                    if let v = value(of: q, for: it, quota: quota) {
                        found += DAVXML.element(q, value: v)
                    } else {
                        missing += DAVXML.element(q, value: nil)
                    }
                }
                if !found.isEmpty { out += propstat(found, status: 200) }
                if !missing.isEmpty { out += propstat(missing, status: 404) }
            }
            out += "</D:response>\n"
        }
        out += "</D:multistatus>\n"
        return .xml(207, out)
    }

    private func propstat(_ props: String, status: Int) -> String {
        "<D:propstat><D:prop>\(props)</D:prop><D:status>HTTP/1.1 \(status) \(HTTPStatus.reason(status))</D:status></D:propstat>"
    }

    static func liveProps(for item: ItemInfo, includeQuota: Bool) -> [QName] {
        var names: [QName] = [.dav("creationdate"), .dav("displayname"), .dav("getlastmodified"),
                              .dav("resourcetype"), .dav("getetag"), .dav("supportedlock"), .dav("lockdiscovery")]
        if item.isDirectory {
            if includeQuota { names += [.dav("quota-available-bytes"), .dav("quota-used-bytes")] }
        } else {
            names += [.dav("getcontentlength"), .dav("getcontenttype")]
        }
        return names
    }

    static let supportedLockXML =
        "<D:lockentry><D:lockscope><D:exclusive/></D:lockscope><D:locktype><D:write/></D:locktype></D:lockentry>" +
        "<D:lockentry><D:lockscope><D:shared/></D:lockscope><D:locktype><D:write/></D:locktype></D:lockentry>"

    /// Nilai XML properti, `nil` kalau tidak didukung untuk item ini.
    private func value(of q: QName, for it: ItemInfo, quota: (available: Int64, used: Int64)?) -> String? {
        guard q.namespace == "DAV:" else { return nil }
        switch q.name {
        case "creationdate": return HTTPDate.iso8601(it.created)
        case "displayname": return DAVXML.escape(it.path.isRoot ? "AirDock" : it.path.name)
        case "getlastmodified": return HTTPDate.rfc1123(it.modified)
        case "resourcetype": return it.isDirectory ? "<D:collection/>" : ""
        case "getetag": return DAVXML.escape(it.etag)
        case "supportedlock": return Self.supportedLockXML
        case "lockdiscovery": return ""
        case "getcontentlength": return it.isDirectory ? nil : String(it.size)
        case "getcontenttype": return it.isDirectory ? nil : DAVXML.escape(it.contentType)
        case "quota-available-bytes": return quota.map { String($0.available) }
        case "quota-used-bytes": return quota.map { String($0.used) }
        default: return nil
        }
    }

    func volumeQuota(_ root: URL) -> (available: Int64, used: Int64)? {
        var u = root
        u.removeAllCachedResourceValues()
        guard let v = try? u.resourceValues(forKeys: [.volumeAvailableCapacityKey, .volumeTotalCapacityKey]),
              let avail = v.volumeAvailableCapacity, let total = v.volumeTotalCapacity else { return nil }
        return (Int64(avail), Int64(max(0, total - avail)))
    }

    private func proppatch(_ req: HTTPRequest, body: HTTPBodyReader, path: DAVPath, root: URL) async throws -> HTTPResponse {
        let xml = try await body.readAll()
        let names = DAVXML.parseProppatch(xml)
        let url = path.url(in: root)
        let junk = options.filterJunk && !path.isRoot && JunkFiles.isJunk(path.name)
        guard junk || exists(url) != nil else { return .text(404, "Tidak ditemukan\n") }
        // Properti mati tidak disimpan; laporkan sukses supaya Finder tidak gagal menyalin.
        var out = "<?xml version=\"1.0\" encoding=\"utf-8\"?>\n<D:multistatus xmlns:D=\"DAV:\">\n"
        out += "<D:response><D:href>\(DAVXML.escape(path.href(isCollection: exists(url) ?? false)))</D:href>"
        out += propstat(names.map { DAVXML.element($0, value: nil) }.joined(), status: 200)
        out += "</D:response>\n</D:multistatus>\n"
        return .xml(207, out)
    }

    // MARK: - GET / HEAD

    private func get(_ req: HTTPRequest, path: DAVPath, root: URL) throws -> HTTPResponse {
        if !path.isRoot && isHidden(path.name) { return .text(404, "Tidak ditemukan\n") }
        let url = path.url(in: root)
        guard let item = info(url, path: path) else { return .text(404, "Tidak ditemukan\n") }

        if item.isDirectory {
            if req.queryValue("format") == "json" {
                return try listingJSON(url: url, path: path, root: root)
            }
            var h = HTTPHeaders()
            h.set("Content-Type", "text/html; charset=utf-8")
            h.set("Cache-Control", "no-store")
            return HTTPResponse(status: 200, headers: h, body: .data(Data(WebUI.html.utf8)))
        }

        var h = HTTPHeaders()
        h.set("Content-Type", item.contentType)
        h.set("ETag", item.etag)
        h.set("Last-Modified", HTTPDate.rfc1123(item.modified))
        h.set("Accept-Ranges", "bytes")
        if req.queryValue("download") != nil {
            h.set("Content-Disposition", "attachment; filename*=UTF-8''\(DAVPath.encode(path.name))")
        }

        if let inm = req.headers["If-None-Match"], inm == item.etag {
            return HTTPResponse(status: 304, headers: h)
        }

        switch Self.parseRange(req.headers["Range"], size: item.size) {
        case .full:
            if req.method == "GET" {
                emit(ServerEvent(kind: .download, path: displayPath(path), bytes: item.size,
                                 remote: req.remoteAddress, success: true))
            }
            return HTTPResponse(status: 200, headers: h, body: .file(url, offset: 0, length: item.size))
        case .unsatisfiable:
            h.set("Content-Range", "bytes */\(item.size)")
            return HTTPResponse(status: 416, headers: h)
        case .range(let start, let length):
            h.set("Content-Range", "bytes \(start)-\(start + length - 1)/\(item.size)")
            return HTTPResponse(status: 206, headers: h, body: .file(url, offset: start, length: length))
        }
    }

    enum RangeResult: Equatable {
        case full
        case unsatisfiable
        case range(start: UInt64, length: UInt64)
    }

    static func parseRange(_ header: String?, size: UInt64) -> RangeResult {
        guard let header, header.lowercased().hasPrefix("bytes=") else { return .full }
        let spec = header.dropFirst(6).trimmingCharacters(in: .whitespaces)
        if spec.contains(",") { return .full } // multi-range: kirim utuh
        let parts = spec.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false).map {
            $0.trimmingCharacters(in: .whitespaces)
        }
        guard parts.count == 2 else { return .full }
        if parts[0].isEmpty {
            // Suffix: n byte terakhir.
            guard let n = UInt64(parts[1]), n > 0 else { return .unsatisfiable }
            if size == 0 { return .unsatisfiable }
            let len = min(n, size)
            return .range(start: size - len, length: len)
        }
        guard let start = UInt64(parts[0]) else { return .full }
        guard start < size else { return .unsatisfiable }
        var end = size - 1
        if !parts[1].isEmpty {
            guard let e = UInt64(parts[1]), e >= start else { return .full }
            end = min(e, size - 1)
        }
        return .range(start: start, length: end - start + 1)
    }

    private func listingJSON(url: URL, path: DAVPath, root: URL) throws -> HTTPResponse {
        let items = try children(of: url, path: path)
        var list: [[String: Any]] = []
        for it in items {
            list.append([
                "name": it.path.name,
                "dir": it.isDirectory,
                "size": it.size,
                "mtime": Int(it.modified.timeIntervalSince1970),
                "href": it.path.href(isCollection: it.isDirectory),
            ])
        }
        var obj: [String: Any] = ["path": path.href(isCollection: true), "items": list]
        if let q = volumeQuota(root) {
            obj["free"] = q.available
            obj["used"] = q.used
        }
        let data = try JSONSerialization.data(withJSONObject: obj, options: [])
        var h = HTTPHeaders()
        h.set("Content-Type", "application/json; charset=utf-8")
        h.set("Cache-Control", "no-store")
        return HTTPResponse(status: 200, headers: h, body: .data(data))
    }

    // MARK: - PUT

    private func put(_ req: HTTPRequest, body: HTTPBodyReader, path requested: DAVPath, root: URL) async throws -> HTTPResponse {
        var path = requested
        guard !path.isRoot else { return .text(405, "Tidak bisa menulis ke root\n") }
        if options.filterJunk && JunkFiles.isJunk(path.name) {
            // F7: terima lalu buang, supaya Finder tidak menganggap penyalinan gagal.
            _ = try await body.drain()
            return .status(201)
        }
        var url = path.url(in: root)
        let parentURL = url.deletingLastPathComponent()
        guard exists(parentURL) == true else {
            return .text(409, "Folder induk tidak ada\n")
        }
        // `?rename=1` (Shortcut "Kirim ke SSD"): jangan timpa, simpan sebagai "nama (2).ext".
        let autoRename = req.queryValue("rename") != nil
        if autoRename, exists(url) != nil {
            guard let free = freeName(for: path, root: root) else { return .text(409, "Terlalu banyak file bernama sama\n") }
            path = free
            url = path.url(in: root)
        }
        let existing = exists(url)
        if existing == true { return .text(405, "Sudah ada folder dengan nama ini\n") }
        if existing != nil, req.headers["If-None-Match"]?.trimmingCharacters(in: .whitespaces) == "*" {
            // Dipakai halaman upload supaya file dengan nama sama tidak tertimpa.
            return .text(412, "File sudah ada\n")
        }

        let started = Date()
        let tmp = parentURL.appendingPathComponent(JunkFiles.tempPrefix + UUID().uuidString, isDirectory: false)
        guard fm.createFile(atPath: tmp.path, contents: nil) else {
            let s = rootStillValid() ? 403 : 503
            emit(ServerEvent(kind: .upload, path: displayPath(path), detail: "Tidak bisa membuat file",
                             remote: req.remoteAddress, success: false))
            return .text(s, "Tidak bisa membuat file\n")
        }
        var written: UInt64 = 0
        do {
            let handle = try FileHandle(forWritingTo: tmp)
            do {
                while let chunk = try await body.next() {
                    try handle.write(contentsOf: chunk)
                    written += UInt64(chunk.count)
                }
                try handle.synchronize()
                try handle.close()
            } catch {
                try? handle.close()
                throw error
            }
        } catch {
            try? fm.removeItem(at: tmp)
            let isNetwork = !(error is CocoaError) && (error as NSError).domain != NSPOSIXErrorDomain
            emit(ServerEvent(kind: .upload, path: displayPath(path),
                             detail: isNetwork ? "Koneksi terputus" : error.localizedDescription,
                             bytes: written, duration: Date().timeIntervalSince(started),
                             remote: req.remoteAddress, success: false))
            if isNetwork {
                return HTTPResponse(status: 400, body: .data(Data("Upload terputus\n".utf8)), closeConnection: true)
            }
            var r = HTTPResponse.text(Self.status(for: error), error.localizedDescription + "\n")
            r.closeConnection = true
            return r
        }

        let expected = body.declaredLength ?? req.headers["X-Expected-Entity-Length"].flatMap { UInt64($0) }
        if let expected, expected != written {
            try? fm.removeItem(at: tmp)
            emit(ServerEvent(kind: .upload, path: displayPath(path), detail: "Ukuran tidak cocok",
                             bytes: written, remote: req.remoteAddress, success: false))
            return .text(400, "Ukuran upload tidak cocok\n")
        }

        if autoRename {
            // Upload lain bisa saja mengambil nama yang sama selama transfer: pindahkan hanya kalau
            // tujuan belum ada (RENAME_EXCL), kalau bentrok cari nama berikutnya.
            while renamex_np(tmp.path, url.path, UInt32(RENAME_EXCL)) != 0 {
                let err = errno
                guard err == EEXIST, let free = freeName(for: path, root: root) else {
                    try? fm.removeItem(at: tmp)
                    throw NSError(domain: NSPOSIXErrorDomain, code: Int(err))
                }
                path = free
                url = path.url(in: root)
            }
        } else if rename(tmp.path, url.path) != 0 {
            // rename(2) mengganti file lama secara atomik.
            let err = errno
            try? fm.removeItem(at: tmp)
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(err))
        }
        await applyDates(to: url, request: req)
        emit(ServerEvent(kind: .upload, path: displayPath(path), bytes: written,
                         duration: Date().timeIntervalSince(started), remote: req.remoteAddress, success: true))
        if autoRename {
            var h = HTTPHeaders()
            h.set("Location", path.href(isCollection: false))
            return .text(201, "Tersimpan: \(displayPath(path))\n", headers: h)
        }
        return .status(existing == nil ? 201 : 204)
    }

    /// Tanggal file setelah upload: tanggal foto/video diambil kalau ada, kalau tidak pakai
    /// `X-OC-Mtime` (detik Unix) yang dikirim halaman upload.
    func applyDates(to url: URL, request: HTTPRequest) async {
        if options.mediaDates, MediaDates.isMedia(url.lastPathComponent),
           let date = await MediaDates.captureDate(of: url) {
            MediaDates.setDates(date, on: url)
            return
        }
        if let raw = request.headers["X-OC-Mtime"], let secs = TimeInterval(raw.trimmingCharacters(in: .whitespaces)),
           secs > 0 {
            try? fm.setAttributes([.modificationDate: Date(timeIntervalSince1970: secs)], ofItemAtPath: url.path)
        }
    }

    // MARK: - POST (aksi halaman web)

    /// `POST /folder/?tidy=preview` → rencana perapian foto iPhone (JSON), `?tidy=apply` → jalankan.
    /// `&prefer=original` menyimpan versi asli 4:3 Live Photo (bawaan: pasangan E yang bisa jadi Live lagi).
    /// `&target=mov` hanya menghapus video Live Photo.
    private func post(_ req: HTTPRequest, body: HTTPBodyReader, path: DAVPath, root: URL) async throws -> HTTPResponse {
        _ = try await body.drain(limit: 1 << 20)
        // Form dari situs lain tidak bisa memasang header khusus, jadi aksi ini tidak bisa dipicu lintas situs.
        guard req.headers["X-AirDock"] == "1" else { return .text(403, "Header X-AirDock diperlukan\n") }
        guard let mode = req.queryValue("tidy") else { return .text(400, "Aksi tidak dikenal\n") }
        let dir = path.url(in: root)
        guard exists(dir) == true else { return .text(404, "Folder tidak ditemukan\n") }
        let names = try fm.contentsOfDirectory(atPath: dir.path).filter { !isHidden($0) }
        // `target=mov`: hanya hapus video Live Photo (.MOV yang punya foto bernama sama).
        let onlyLiveVideos = req.queryValue("target") == "mov"
        let preference: LivePreference = req.queryValue("prefer") == "original" ? .original : .live
        let plan = onlyLiveVideos
            ? TidyPlan(actions: PhotoTidy.livePhotoVideos(names: names))
            : PhotoTidy.plan(names: names, live: preference)
        let actions = plan.actions

        var obj: [String: Any] = [
            "livePhotos": plan.livePhotos,
            "actions": actions.map { a -> [String: Any] in
                var d: [String: Any] = ["op": a.op.rawValue, "name": a.name]
                if let to = a.to { d["to"] = to }
                return d
            },
        ]
        switch mode {
        case "preview":
            break
        case "apply":
            let result = PhotoTidy.apply(actions, in: dir)
            obj["deleted"] = result.deleted
            obj["renamed"] = result.renamed
            obj["errors"] = result.errors
            emit(ServerEvent(kind: .info, path: displayPath(path),
                             detail: (onlyLiveVideos ? "Hapus video Live Photo: " : "Rapikan foto: ") + "\(result.deleted) dihapus" +
                                 (result.errors.isEmpty ? "" : ", \(result.errors.count) gagal"),
                             remote: req.remoteAddress, success: result.errors.isEmpty))
        default:
            return .text(400, "Mode tidak dikenal\n")
        }
        let data = try JSONSerialization.data(withJSONObject: obj, options: [])
        var h = HTTPHeaders()
        h.set("Content-Type", "application/json; charset=utf-8")
        h.set("Cache-Control", "no-store")
        return HTTPResponse(status: 200, headers: h, body: .data(data))
    }

    /// Nama bebas berikutnya: "foto.jpg" → "foto (2).jpg", "foto (3).jpg", …
    func freeName(for path: DAVPath, root: URL) -> DAVPath? {
        guard let parent = path.parent else { return nil }
        let name = path.name as NSString
        let ext = name.pathExtension
        let base = ext.isEmpty ? path.name : name.deletingPathExtension
        for n in 2...999 {
            let candidate = ext.isEmpty ? "\(base) (\(n))" : "\(base) (\(n)).\(ext)"
            let p = parent.appending(candidate)
            if exists(p.url(in: root)) == nil { return p }
        }
        return nil
    }

    private func rootStillValid() -> Bool {
        (rootProvider as? GuardedRoot)?.invalidate()
        return (try? rootProvider.currentRoot()) != nil
    }

    // MARK: - MKCOL

    private func mkcol(_ req: HTTPRequest, body: HTTPBodyReader, path: DAVPath, root: URL) async throws -> HTTPResponse {
        if body.hasBody {
            _ = try await body.drain(limit: 1 << 20)
            return .text(415, "MKCOL dengan body tidak didukung\n")
        }
        guard !path.isRoot else { return .text(405, "Sudah ada\n") }
        if options.filterJunk && JunkFiles.isJunk(path.name) { return .text(403, "Nama dilarang\n") }
        let url = path.url(in: root)
        if exists(url) != nil { return .text(405, "Sudah ada\n") }
        guard exists(url.deletingLastPathComponent()) == true else {
            return .text(409, "Folder induk tidak ada\n")
        }
        try fm.createDirectory(at: url, withIntermediateDirectories: false)
        emit(ServerEvent(kind: .createFolder, path: displayPath(path), remote: req.remoteAddress, success: true))
        return .status(201)
    }

    // MARK: - DELETE

    private func delete(_ req: HTTPRequest, path: DAVPath, root: URL) throws -> HTTPResponse {
        guard !path.isRoot else { return .text(403, "Root tidak bisa dihapus\n") }
        let url = path.url(in: root)
        let junk = options.filterJunk && JunkFiles.isJunk(path.name)
        guard exists(url) != nil else {
            return junk ? .status(204) : .text(404, "Tidak ditemukan\n")
        }
        try fm.removeItem(at: url)
        locks.removeAll(under: path)
        if !junk {
            emit(ServerEvent(kind: .delete, path: displayPath(path), remote: req.remoteAddress, success: true))
        }
        return .status(204)
    }

    // MARK: - COPY / MOVE

    private func copyOrMove(_ req: HTTPRequest, path: DAVPath, root: URL) throws -> HTTPResponse {
        let isMove = req.method == "MOVE"
        guard let destHeader = req.headers["Destination"], let dest = Self.destinationPath(destHeader) else {
            return .text(400, "Header Destination tidak valid\n")
        }
        guard !path.isRoot, !dest.isRoot else { return .text(403, "Root tidak bisa dipindah\n") }
        guard !dest.components.contains(where: JunkFiles.isInternal) else { return .text(403, "Nama dilarang\n") }
        if dest == path { return .text(403, "Sumber dan tujuan sama\n") }

        let src = path.url(in: root)
        let dst = dest.url(in: root)
        guard let srcInfo = exists(src) else {
            if options.filterJunk && JunkFiles.isJunk(path.name) { return .status(201) }
            return .text(404, "Tidak ditemukan\n")
        }
        if srcInfo && dest.isWithin(path) {
            return .text(403, "Tidak bisa memindah folder ke dalam dirinya sendiri\n")
        }
        guard exists(dst.deletingLastPathComponent()) == true else {
            return .text(409, "Folder tujuan tidak ada\n")
        }
        let overwrite = (req.headers["Overwrite"] ?? "T").uppercased() != "F"
        let destExisted = exists(dst) != nil
        // Rename yang hanya mengubah huruf besar/kecil menunjuk ke file yang sama di APFS
        // case-insensitive. Jangan hapus "tujuan" karena itu adalah sumbernya.
        let sameFile = destExisted && Self.isSameFile(src, dst)
        if destExisted && !sameFile {
            guard overwrite else { return .text(412, "Tujuan sudah ada\n") }
            try fm.removeItem(at: dst)
            locks.removeAll(under: dest)
        }

        if isMove {
            if rename(src.path, dst.path) != 0 {
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
            }
            locks.removeAll(under: path)
        } else {
            let depth = (req.headers["Depth"] ?? "infinity").lowercased()
            if srcInfo && depth == "0" {
                try fm.createDirectory(at: dst, withIntermediateDirectories: false)
            } else {
                try fm.copyItem(at: src, to: dst)
            }
        }
        emit(ServerEvent(kind: isMove ? .move : .copy, path: displayPath(path),
                         detail: "→ " + displayPath(dest), remote: req.remoteAddress, success: true))
        return .status(destExisted && !sameFile ? 204 : 201)
    }

    static func isSameFile(_ a: URL, _ b: URL) -> Bool {
        var sa = stat(), sb = stat()
        guard lstat(a.path, &sa) == 0, lstat(b.path, &sb) == 0 else { return false }
        return sa.st_dev == sb.st_dev && sa.st_ino == sb.st_ino
    }

    /// Ambil path dari header Destination (URL absolut atau path).
    static func destinationPath(_ header: String) -> DAVPath? {
        let request = HTTPRequest(method: "GET", target: header.trimmingCharacters(in: .whitespaces))
        return DAVPath.parse(request.rawPath)
    }

    // MARK: - LOCK / UNLOCK

    private func lock(_ req: HTTPRequest, body: HTTPBodyReader, path: DAVPath, root: URL) async throws -> HTTPResponse {
        let xml = try await body.readAll()
        let timeout = Self.parseTimeout(req.headers["Timeout"])
        let isEmptyBody = xml.allSatisfy { $0 == 32 || $0 == 9 || $0 == 10 || $0 == 13 }

        var status = 200
        let lock: LockStore.Lock
        if isEmptyBody {
            // Perpanjang kunci yang ada.
            guard let token = Self.tokenFromIf(req.headers["If"]), let existing = locks.refresh(token, timeout: timeout) else {
                return .text(412, "Kunci tidak ditemukan\n")
            }
            lock = existing
        } else {
            let url = path.url(in: root)
            let junk = options.filterJunk && !path.isRoot && JunkFiles.isJunk(path.name)
            if exists(url) == nil && !junk {
                // Lock pada path yang belum ada membuat file kosong (RFC 4918 §9.10.4).
                guard exists(url.deletingLastPathComponent()) == true else {
                    return .text(409, "Folder induk tidak ada\n")
                }
                guard fm.createFile(atPath: url.path, contents: nil) else {
                    return .text(403, "Tidak bisa membuat file\n")
                }
                status = 201
            }
            let depth = (req.headers["Depth"] ?? "infinity").lowercased() == "0" ? "0" : "infinity"
            lock = locks.create(path: path, owner: DAVXML.parseLockOwner(xml), depth: depth, timeout: timeout)
        }

        var out = "<?xml version=\"1.0\" encoding=\"utf-8\"?>\n<D:prop xmlns:D=\"DAV:\"><D:lockdiscovery><D:activelock>"
        out += "<D:locktype><D:write/></D:locktype><D:lockscope><D:exclusive/></D:lockscope>"
        out += "<D:depth>\(lock.depth)</D:depth>"
        if let owner = lock.owner, !owner.isEmpty {
            out += "<D:owner><D:href>\(DAVXML.escape(owner))</D:href></D:owner>"
        }
        out += "<D:timeout>Second-\(Int(lock.timeout))</D:timeout>"
        out += "<D:locktoken><D:href>\(lock.token)</D:href></D:locktoken>"
        out += "<D:lockroot><D:href>\(DAVXML.escape(lock.path.href(isCollection: false)))</D:href></D:lockroot>"
        out += "</D:activelock></D:lockdiscovery></D:prop>\n"
        var h = HTTPHeaders()
        h.set("Lock-Token", "<\(lock.token)>")
        return .xml(status, out, headers: h)
    }

    private func unlock(_ req: HTTPRequest, path: DAVPath) -> HTTPResponse {
        if let raw = req.headers["Lock-Token"] {
            let token = raw.trimmingCharacters(in: CharacterSet(charactersIn: "<> "))
            locks.remove(token)
        }
        return .status(204)
    }

    static func parseTimeout(_ header: String?) -> TimeInterval {
        guard let header else { return 3600 }
        for part in header.split(separator: ",") {
            let p = part.trimmingCharacters(in: .whitespaces).lowercased()
            if p.hasPrefix("second-"), let n = TimeInterval(p.dropFirst(7)) {
                return min(max(n, 60), 86400)
            }
        }
        return 3600
    }

    static func tokenFromIf(_ header: String?) -> String? {
        guard let header, let start = header.range(of: "<opaquelocktoken:") else { return nil }
        let rest = header[header.index(after: start.lowerBound)...]
        guard let end = rest.firstIndex(of: ">") else { return nil }
        return String(rest[..<end])
    }
}

/// Kunci WebDAV. Tidak ditegakkan (satu pengguna), hanya dicatat supaya Finder bisa
/// me-mount dalam mode baca-tulis.
final class LockStore: @unchecked Sendable {
    struct Lock {
        let token: String
        let path: DAVPath
        let owner: String?
        let depth: String
        var timeout: TimeInterval
        var expires: Date
    }

    private let lock = NSLock()
    private var locks: [String: Lock] = [:]

    func create(path: DAVPath, owner: String?, depth: String, timeout: TimeInterval) -> Lock {
        lock.withLock {
            purge()
            let l = Lock(token: "opaquelocktoken:" + UUID().uuidString.lowercased(), path: path, owner: owner,
                         depth: depth, timeout: timeout, expires: Date().addingTimeInterval(timeout))
            locks[l.token] = l
            return l
        }
    }

    func refresh(_ token: String, timeout: TimeInterval) -> Lock? {
        lock.withLock {
            guard var l = locks[token] else { return nil }
            l.timeout = timeout
            l.expires = Date().addingTimeInterval(timeout)
            locks[token] = l
            return l
        }
    }

    func remove(_ token: String) {
        _ = lock.withLock { locks.removeValue(forKey: token) }
    }

    func removeAll(under path: DAVPath) {
        lock.withLock {
            locks = locks.filter { !$0.value.path.isWithin(path) }
        }
    }

    private func purge() {
        let now = Date()
        locks = locks.filter { $0.value.expires > now }
    }
}
