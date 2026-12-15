import XCTest
@testable import AirDockCore

/// Menjalankan server sungguhan di port acak dengan root folder sementara.
final class ServerIntegrationTests: XCTestCase {
    var rootDir: URL!
    var server: HTTPServer!
    var handler: WebDAVHandler!
    var base: URL!
    let session = URLSession(configuration: .ephemeral)
    let events = EventBox()

    final class EventBox: @unchecked Sendable {
        private let lock = NSLock()
        private var items: [ServerEvent] = []
        func add(_ e: ServerEvent) { lock.withLock { items.append(e) } }
        var all: [ServerEvent] { lock.withLock { items } }
    }

    override func setUp() async throws {
        rootDir = FileManager.default.temporaryDirectory.appendingPathComponent("airdock-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: rootDir, withIntermediateDirectories: true)
        let root = GuardedRoot(url: rootDir, expectedVolume: VolumeFingerprint.of(rootDir), forbiddenVolume: nil,
                               cacheDuration: 0)
        handler = WebDAVHandler(rootProvider: root, credentials: Credentials(username: "u", password: "p"))
        let box = events
        handler.onEvent = { box.add($0) }
        server = HTTPServer(port: 0, handler: handler)
        let port = try await server.start()
        base = URL(string: "http://127.0.0.1:\(port)")!
    }

    override func tearDown() async throws {
        server.stop()
        try? FileManager.default.removeItem(at: rootDir)
    }

    let basic = "Basic " + Data("u:p".utf8).base64EncodedString()

    @discardableResult
    func send(_ method: String, _ path: String, body: Data? = nil, headers: [String: String] = [:],
              auth: Bool = true, stream: Bool = false) async throws -> (Int, Data, HTTPURLResponse) {
        var req = URLRequest(url: URL(string: path, relativeTo: base)!)
        req.httpMethod = method
        if auth { req.setValue(basic, forHTTPHeaderField: "Authorization") }
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        if let body {
            if stream { req.httpBodyStream = InputStream(data: body) } else { req.httpBody = body }
        }
        let (data, resp) = try await session.data(for: req)
        let http = resp as! HTTPURLResponse
        return (http.statusCode, data, http)
    }

    func file(_ rel: String) -> URL { rootDir.appendingPathComponent(rel) }

    func testRejectsWithoutPassword() async throws {
        let (status, _, resp) = try await send("PROPFIND", "/", headers: ["Depth": "1"], auth: false)
        XCTAssertEqual(status, 401)
        XCTAssertTrue((resp.value(forHTTPHeaderField: "WWW-Authenticate") ?? "").contains("Digest"))
        let bad = "Basic " + Data("u:salah".utf8).base64EncodedString()
        let (s2, _, _) = try await send("GET", "/", headers: ["Authorization": bad], auth: false)
        XCTAssertEqual(s2, 401)
    }

    func testOptionsAdvertisesClass2() async throws {
        let (status, _, resp) = try await send("OPTIONS", "/")
        XCTAssertEqual(status, 200)
        XCTAssertEqual(resp.value(forHTTPHeaderField: "DAV"), "1, 2")
    }

    func testPutGetRangeDelete() async throws {
        let content = Data((0..<300_000).map { UInt8($0 % 251) })
        var (status, _, _) = try await send("PUT", "/video%20saya.mov", body: content)
        XCTAssertEqual(status, 201)
        XCTAssertEqual(try Data(contentsOf: file("video saya.mov")), content)

        let (s2, got, _) = try await send("GET", "/video%20saya.mov")
        XCTAssertEqual(s2, 200)
        XCTAssertEqual(got, content)

        let (s3, part, resp) = try await send("GET", "/video%20saya.mov", headers: ["Range": "bytes=100-199"])
        XCTAssertEqual(s3, 206)
        XCTAssertEqual(part, content[100..<200])
        XCTAssertEqual(resp.value(forHTTPHeaderField: "Content-Range"), "bytes 100-199/300000")

        (status, _, _) = try await send("PUT", "/video%20saya.mov", body: Data("baru".utf8))
        XCTAssertEqual(status, 204)
        XCTAssertEqual(try String(contentsOf: file("video saya.mov"), encoding: .utf8), "baru")

        (status, _, _) = try await send("DELETE", "/video%20saya.mov")
        XCTAssertEqual(status, 204)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file("video saya.mov").path))
        XCTAssertTrue(events.all.contains { $0.kind == .upload && $0.success })
    }

    func testChunkedPut() async throws {
        let content = Data((0..<2_500_000).map { UInt8($0 % 13) })
        let (status, _, _) = try await send("PUT", "/chunked.bin", body: content, stream: true)
        XCTAssertEqual(status, 201)
        XCTAssertEqual(try Data(contentsOf: file("chunked.bin")), content)
        // Tidak ada file sementara tertinggal.
        let names = try FileManager.default.contentsOfDirectory(atPath: rootDir.path)
        XCTAssertEqual(names, ["chunked.bin"])
    }

    func testPutIntoMissingFolderIs409() async throws {
        let (status, _, _) = try await send("PUT", "/tidak-ada/a.txt", body: Data("x".utf8))
        XCTAssertEqual(status, 409)
    }

    func testIfNoneMatchStarPreventsOverwrite() async throws {
        try await send("PUT", "/a.jpg", body: Data("1".utf8))
        let (status, _, _) = try await send("PUT", "/a.jpg", body: Data("2".utf8), headers: ["If-None-Match": "*"])
        XCTAssertEqual(status, 412)
        XCTAssertEqual(try String(contentsOf: file("a.jpg"), encoding: .utf8), "1")
    }

    func testRenameQueryKeepsExistingFiles() async throws {
        try await send("PUT", "/image.jpg", body: Data("1".utf8))
        var (status, body, resp) = try await send("PUT", "/image.jpg?rename=1", body: Data("2".utf8))
        XCTAssertEqual(status, 201)
        XCTAssertEqual(resp.value(forHTTPHeaderField: "Location"), "/image%20%282%29.jpg")
        XCTAssertTrue(String(decoding: body, as: UTF8.self).contains("image (2).jpg"))
        (status, _, _) = try await send("PUT", "/image.jpg?rename=1", body: Data("3".utf8))
        XCTAssertEqual(status, 201)
        (status, _, _) = try await send("PUT", "/baru.txt?rename=1", body: Data("4".utf8))
        XCTAssertEqual(status, 201)
        XCTAssertEqual(try String(contentsOf: file("image.jpg"), encoding: .utf8), "1")
        XCTAssertEqual(try String(contentsOf: file("image (2).jpg"), encoding: .utf8), "2")
        XCTAssertEqual(try String(contentsOf: file("image (3).jpg"), encoding: .utf8), "3")
        XCTAssertEqual(try String(contentsOf: file("baru.txt"), encoding: .utf8), "4")
    }

    func testConcurrentRenameUploadsNeverOverwrite() async throws {
        try await send("PUT", "/sama.bin", body: Data("0".utf8))
        try await withThrowingTaskGroup(of: Int.self) { group in
            for i in 1...6 {
                group.addTask {
                    let (s, _, _) = try await self.send("PUT", "/sama.bin?rename=1", body: Data(repeating: UInt8(i), count: 200_000))
                    return s
                }
            }
            for try await s in group { XCTAssertEqual(s, 201) }
        }
        let names = try FileManager.default.contentsOfDirectory(atPath: rootDir.path)
        XCTAssertEqual(names.count, 7)
    }

    func modDate(_ rel: String) throws -> Date {
        try FileManager.default.attributesOfItem(atPath: file(rel).path)[.modificationDate] as! Date
    }

    func testUploadedPhotoGetsCaptureDate() async throws {
        let jpg = MediaDatesTests.jpeg(taken: "2024:07:17 08:30:00", offset: "+07:00")
        let (status, _, _) = try await send("PUT", "/IMG_0001.JPG", body: jpg)
        XCTAssertEqual(status, 201)
        XCTAssertEqual(try modDate("IMG_0001.JPG"), ISO8601DateFormatter().date(from: "2024-07-17T01:30:00Z"))
    }

    func testMtimeHeaderForOtherFiles() async throws {
        try await send("PUT", "/catatan.txt", body: Data("x".utf8), headers: ["X-OC-Mtime": "1600000000"])
        XCTAssertEqual(try modDate("catatan.txt").timeIntervalSince1970, 1_600_000_000, accuracy: 1)
    }

    func testTidyPreviewAndApply() async throws {
        try await send("MKCOL", "/iphone/")
        let names = ["IMG_1905.JPG", "IMG_1905.MOV", "IMG_1905.AAE", "IMG_O1905.AAE", "IMG_E1905.JPG", "IMG_E1905.MOV",
                     "IMG_2000.JPG", "IMG_E2000.JPG", "IMG_2000.AAE"]
        for name in names { try await send("PUT", "/iphone/\(name)", body: Data(name.utf8)) }
        var (status, _, _) = try await send("POST", "/iphone/?tidy=apply")
        XCTAssertEqual(status, 403, "tanpa header X-AirDock harus ditolak")

        let (s1, preview, _) = try await send("POST", "/iphone/?tidy=preview", headers: ["X-AirDock": "1"])
        XCTAssertEqual(s1, 200)
        let p = try JSONSerialization.jsonObject(with: preview) as! [String: Any]
        XCTAssertEqual((p["actions"] as! [Any]).count, 6)
        XCTAssertEqual(p["livePhotos"] as? Int, 1)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: file("iphone").path).count, 9, "preview tidak mengubah apa pun")

        (status, _, _) = try await send("POST", "/iphone/?tidy=apply", headers: ["X-AirDock": "1"])
        XCTAssertEqual(status, 200)
        // Bawaan: Live Photo disimpan sebagai pasangan E, foto biasa disimpan versi aslinya.
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: file("iphone").path).sorted(),
                       ["IMG_2000.JPG", "IMG_E1905.JPG", "IMG_E1905.MOV"])
        XCTAssertEqual(try String(contentsOf: file("iphone/IMG_E1905.JPG"), encoding: .utf8), "IMG_E1905.JPG")

        // Pilih versi asli 4:3.
        try await send("MKCOL", "/iphone2/")
        for name in names { try await send("PUT", "/iphone2/\(name)", body: Data(name.utf8)) }
        let (s2, applied, _) = try await send("POST", "/iphone2/?tidy=apply&prefer=original", headers: ["X-AirDock": "1"])
        XCTAssertEqual(s2, 200)
        let r = try JSONSerialization.jsonObject(with: applied) as! [String: Any]
        XCTAssertEqual(r["deleted"] as? Int, 6)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: file("iphone2").path).sorted(),
                       ["IMG_1905.JPG", "IMG_1905.MOV", "IMG_2000.JPG"])
    }

    func testDeleteLivePhotoVideos() async throws {
        try await send("MKCOL", "/foto/")
        for name in ["IMG_1.JPG", "IMG_1.MOV", "IMG_2.MOV", "IMG_3.HEIC"] { try await send("PUT", "/foto/\(name)", body: Data(name.utf8)) }
        let (s1, preview, _) = try await send("POST", "/foto/?tidy=preview&target=mov", headers: ["X-AirDock": "1"])
        XCTAssertEqual(s1, 200)
        XCTAssertEqual(((try JSONSerialization.jsonObject(with: preview) as! [String: Any])["actions"] as! [Any]).count, 1)
        let (s2, _, _) = try await send("POST", "/foto/?tidy=apply&target=mov", headers: ["X-AirDock": "1"])
        XCTAssertEqual(s2, 200)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: file("foto").path).sorted(), ["IMG_1.JPG", "IMG_2.MOV", "IMG_3.HEIC"])
    }

    func testMkcolPropfindMoveCopy() async throws {
        var (status, _, _) = try await send("MKCOL", "/Foto/")
        XCTAssertEqual(status, 201)
        (status, _, _) = try await send("MKCOL", "/Foto/")
        XCTAssertEqual(status, 405)
        (status, _, _) = try await send("MKCOL", "/a/b/")
        XCTAssertEqual(status, 409)

        try await send("PUT", "/Foto/IMG_1.jpg", body: Data("img".utf8))

        let (s, body, _) = try await send("PROPFIND", "/Foto/", body: Data(), headers: ["Depth": "1"])
        XCTAssertEqual(s, 207)
        let xml = String(decoding: body, as: UTF8.self)
        XCTAssertTrue(xml.contains("<D:href>/Foto/</D:href>"))
        XCTAssertTrue(xml.contains("<D:href>/Foto/IMG_1.jpg</D:href>"))
        XCTAssertTrue(xml.contains("<D:getcontentlength>3</D:getcontentlength>"))
        XCTAssertTrue(xml.contains("<D:collection/>"))

        // Properti spesifik + quota (dipakai Finder untuk sisa ruang).
        let propBody = """
        <?xml version="1.0"?><D:propfind xmlns:D="DAV:"><D:prop><D:quota-available-bytes/><D:quota-used-bytes/><D:bogus/></D:prop></D:propfind>
        """
        let (s2, b2, _) = try await send("PROPFIND", "/", body: Data(propBody.utf8), headers: ["Depth": "0"])
        XCTAssertEqual(s2, 207)
        let x2 = String(decoding: b2, as: UTF8.self)
        XCTAssertTrue(x2.contains("<D:quota-available-bytes>"))
        XCTAssertTrue(x2.contains("<D:bogus/>"))
        XCTAssertTrue(x2.contains("404 Not Found"))

        (status, _, _) = try await send("COPY", "/Foto/", headers: ["Destination": base.absoluteString + "/Salinan/"])
        XCTAssertEqual(status, 201)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file("Salinan/IMG_1.jpg").path))

        (status, _, _) = try await send("MOVE", "/Foto/IMG_1.jpg", headers: ["Destination": "/Foto/Liburan%201.jpg"])
        XCTAssertEqual(status, 201)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file("Foto/Liburan 1.jpg").path))

        (status, _, _) = try await send("MOVE", "/Salinan/IMG_1.jpg",
                                        headers: ["Destination": "/Foto/Liburan%201.jpg", "Overwrite": "F"])
        XCTAssertEqual(status, 412)

        (status, _, _) = try await send("MOVE", "/Foto/", headers: ["Destination": "/Foto/sub/"])
        XCTAssertEqual(status, 403)

        (status, _, _) = try await send("DELETE", "/Salinan/")
        XCTAssertEqual(status, 204)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file("Salinan").path))
    }

    func testCaseOnlyRenameKeepsFile() async throws {
        try await send("PUT", "/foto.jpg", body: Data("isi".utf8))
        let (status, _, _) = try await send("MOVE", "/foto.jpg", headers: ["Destination": "/FOTO.jpg"])
        XCTAssertTrue(status == 201 || status == 204)
        let names = try FileManager.default.contentsOfDirectory(atPath: rootDir.path)
        XCTAssertEqual(names, ["FOTO.jpg"])
        XCTAssertEqual(try String(contentsOf: file("FOTO.jpg"), encoding: .utf8), "isi")
    }

    func testJunkFilesAreDiscardedAndHidden() async throws {
        var (status, _, _) = try await send("PUT", "/._foto.jpg", body: Data("xattr".utf8))
        XCTAssertEqual(status, 201)
        (status, _, _) = try await send("PUT", "/.DS_Store", body: Data("ds".utf8))
        XCTAssertEqual(status, 201)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: rootDir.path), [])
        (status, _, _) = try await send("PROPFIND", "/._foto.jpg", headers: ["Depth": "0"])
        XCTAssertEqual(status, 404)
        (status, _, _) = try await send("DELETE", "/._foto.jpg")
        XCTAssertEqual(status, 204)

        // File sampah yang sudah ada di disk tidak ikut tampil.
        try Data().write(to: file(".DS_Store"))
        let (_, body, _) = try await send("PROPFIND", "/", headers: ["Depth": "1"])
        XCTAssertFalse(String(decoding: body, as: UTF8.self).contains("DS_Store"))
    }

    func testLockUnlockCreatesEmptyFile() async throws {
        let lockBody = """
        <?xml version="1.0" encoding="utf-8"?><D:lockinfo xmlns:D="DAV:"><D:lockscope><D:exclusive/></D:lockscope><D:locktype><D:write/></D:locktype><D:owner><D:href>http://www.apple.com/webdav_fs/</D:href></D:owner></D:lockinfo>
        """
        let (status, body, resp) = try await send("LOCK", "/baru.txt", body: Data(lockBody.utf8),
                                                  headers: ["Depth": "0", "Timeout": "Second-600"])
        XCTAssertEqual(status, 201)
        let token = resp.value(forHTTPHeaderField: "Lock-Token") ?? ""
        XCTAssertTrue(token.hasPrefix("<opaquelocktoken:"))
        XCTAssertTrue(String(decoding: body, as: UTF8.self).contains("Second-600"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: file("baru.txt").path))

        let (s2, _, _) = try await send("LOCK", "/baru.txt", headers: ["If": "(\(token))", "Timeout": "Second-900"])
        XCTAssertEqual(s2, 200)
        let (s3, _, _) = try await send("UNLOCK", "/baru.txt", headers: ["Lock-Token": token])
        XCTAssertEqual(s3, 204)
    }

    func testWebUIAndJSON() async throws {
        try await send("MKCOL", "/Dokumen/")
        try await send("PUT", "/Dokumen/a.pdf", body: Data("%PDF".utf8))
        let (s, html, resp) = try await send("GET", "/Dokumen/")
        XCTAssertEqual(s, 200)
        XCTAssertTrue(resp.value(forHTTPHeaderField: "Content-Type")!.hasPrefix("text/html"))
        XCTAssertTrue(String(decoding: html, as: UTF8.self).contains("AirDock"))

        let (s2, json, _) = try await send("GET", "/Dokumen/?format=json")
        XCTAssertEqual(s2, 200)
        let obj = try JSONSerialization.jsonObject(with: json) as! [String: Any]
        let items = obj["items"] as! [[String: Any]]
        XCTAssertEqual(items.first?["name"] as? String, "a.pdf")
        XCTAssertEqual(items.first?["size"] as? Int, 4)
    }

    func testRootUnavailableReturns503AndWritesNothing() async throws {
        try FileManager.default.removeItem(at: rootDir)
        let (status, _, _) = try await send("PUT", "/a.txt", body: Data("x".utf8))
        XCTAssertEqual(status, 503)
        let (s2, _, _) = try await send("MKCOL", "/a/")
        XCTAssertEqual(s2, 503)
        XCTAssertFalse(FileManager.default.fileExists(atPath: rootDir.path))
    }

    func testPathTraversalRejected() async throws {
        // URLSession menormalkan "..", jadi kirim lewat Destination yang tidak dinormalkan.
        let (status, _, _) = try await send("MOVE", "/x", headers: ["Destination": "/../luar.txt"])
        XCTAssertEqual(status, 400)
    }

    func testKeepAliveManyRequests() async throws {
        for i in 0..<30 {
            let (status, _, _) = try await send("PUT", "/f\(i).txt", body: Data("\(i)".utf8))
            XCTAssertEqual(status, 201)
        }
        let (_, body, _) = try await send("PROPFIND", "/", headers: ["Depth": "1"])
        XCTAssertEqual(String(decoding: body, as: UTF8.self).components(separatedBy: "<D:response>").count - 1, 31)
    }
}
