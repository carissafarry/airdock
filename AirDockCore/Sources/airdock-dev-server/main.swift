import Foundation
import AirDockCore

// Server pengembangan untuk Mac: menjalankan inti AirDock yang sama dengan aplikasi iPad,
// supaya kompatibilitas Finder dan halaman upload bisa dites tanpa iPad.
//
//   swift run airdock-dev-server <folder> [--port 8080] [--user airdock] [--password rahasia] [--keep-junk]

var args = Array(CommandLine.arguments.dropFirst())
func option(_ name: String) -> String? {
    guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
    let v = args[i + 1]
    args.removeSubrange(i...(i + 1))
    return v
}

let port = UInt16(option("--port") ?? "8080") ?? 8080
let user = option("--user") ?? "airdock"
let password = option("--password") ?? "airdock"
let keepJunk = args.contains("--keep-junk")
args.removeAll { $0 == "--keep-junk" }
setvbuf(stdout, nil, _IOLBF, 0)

guard let folder = args.first(where: { !$0.hasPrefix("--") }) else {
    FileHandle.standardError.write(Data("Pemakaian: airdock-dev-server <folder> [--port N] [--user U] [--password P] [--keep-junk]\n".utf8))
    exit(2)
}
let rootURL = URL(fileURLWithPath: folder).standardizedFileURL
let root = GuardedRoot(url: rootURL, expectedVolume: VolumeFingerprint.of(rootURL), forbiddenVolume: nil)
let handler = WebDAVHandler(rootProvider: root, credentials: Credentials(username: user, password: password),
                            options: .init(filterJunk: !keepJunk))
let timeFormat = Date.FormatStyle(date: .omitted, time: .standard)
handler.onEvent = { e in
    var line = "[\(e.date.formatted(timeFormat))] \(e.success ? "ok " : "ERR") \(e.kind.rawValue) \(e.path)"
    if let d = e.detail { line += " \(d)" }
    if let b = e.bytes { line += " \(b) B" }
    if let t = e.duration, t > 0, let b = e.bytes { line += String(format: " %.1f MB/s", Double(b) / t / 1_000_000) }
    line += " <\(e.remote)>"
    print(line)
}

/// `--verbose`: cetak setiap request (header + body XML kecil) untuk menyelidiki perilaku klien.
final class LoggingHandler: HTTPHandler, @unchecked Sendable {
    let inner: HTTPHandler
    init(_ inner: HTTPHandler) { self.inner = inner }
    func handle(_ request: HTTPRequest, body: HTTPBodyReader) async -> HTTPResponse {
        var line = ">> \(request.method) \(request.target)"
        for f in request.headers where !["host", "authorization", "accept-encoding", "user-agent", "accept-language", "accept", "connection"].contains(f.name.lowercased()) {
            line += "\n     \(f.name): \(f.value)"
        }
        var forward = body
        if ["PROPPATCH", "PROPFIND", "LOCK"].contains(request.method), let data = try? await body.readAll(limit: 64 * 1024) {
            if !data.isEmpty, request.method == "PROPPATCH" { line += "\n     body: " + String(decoding: data, as: UTF8.self) }
            forward = .buffered(data)
        }
        let response = await inner.handle(request, body: forward)
        print(line + "\n   <- \(response.status)")
        return response
    }
}
let verbose = args.contains("--verbose")
let server = HTTPServer(port: port, handler: verbose ? LoggingHandler(handler) : handler)
server.onRejectedConnection = { print("Koneksi ditolak dari \($0)") }

Task {
    do {
        let p = try await server.start()
        print("AirDock dev server: http://127.0.0.1:\(p)/  root=\(rootURL.path)  user=\(user)")
        for a in NetworkInterfaces.current() {
            print("  \(a.kind.rawValue): http://\(a.urlHost):\(p)/  (\(a.interface))")
        }
    } catch {
        print("Gagal: \(error.localizedDescription)")
        exit(1)
    }
}
signal(SIGINT) { _ in exit(0) }
dispatchMain()
