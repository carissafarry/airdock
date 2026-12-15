import XCTest
@testable import AirDockCore

final class DAVPathTests: XCTestCase {
    func testParseDecodesAndRejectsTraversal() {
        XCTAssertEqual(DAVPath.parse("/Foto%20Liburan/a.jpg")?.components, ["Foto Liburan", "a.jpg"])
        XCTAssertEqual(DAVPath.parse("/")?.isRoot, true)
        XCTAssertEqual(DAVPath.parse("/a/./b/")?.components, ["a", "b"])
        XCTAssertNil(DAVPath.parse("/a/../../etc"))
        XCTAssertNil(DAVPath.parse("/a/%2e%2e/x"))
        XCTAssertNil(DAVPath.parse("/a%2Fb"))
    }

    func testHrefEncoding() {
        let p = DAVPath(components: ["Foto Liburan", "café & co.jpg"])
        XCTAssertEqual(p.href(isCollection: false), "/Foto%20Liburan/caf%C3%A9%20%26%20co.jpg")
        XCTAssertEqual(DAVPath(components: ["a"]).href(isCollection: true), "/a/")
        XCTAssertEqual(DAVPath.root.href(isCollection: true), "/")
    }

    func testWithin() {
        let a = DAVPath(components: ["a"])
        XCTAssertTrue(DAVPath(components: ["a", "b"]).isWithin(a))
        XCTAssertFalse(DAVPath(components: ["ab"]).isWithin(a))
    }

    func testJunk() {
        XCTAssertTrue(JunkFiles.isJunk("._IMG_0001.JPG"))
        XCTAssertTrue(JunkFiles.isJunk(".DS_Store"))
        XCTAssertFalse(JunkFiles.isJunk("IMG_0001.JPG"))
        XCTAssertFalse(JunkFiles.isJunk(".gitignore"))
    }
}

final class AddressFilterTests: XCTestCase {
    func testAllowed() {
        for a in ["127.0.0.1", "10.1.2.3", "172.20.10.2", "192.168.1.9", "100.101.102.103",
                  "169.254.1.1", "::1", "fe80::1%en0", "fd7a:115c:a1e0::1", "::ffff:192.168.0.2"] {
            XCTAssertTrue(AddressFilter.isAllowed(a), a)
        }
    }

    func testRejected() {
        for a in ["8.8.8.8", "172.32.0.1", "100.128.0.1", "2001:4860::8888", "::ffff:1.1.1.1", "bukan-ip"] {
            XCTAssertFalse(AddressFilter.isAllowed(a), a)
        }
    }

    func testTailscaleDetection() {
        XCTAssertTrue(NetworkInterfaces.isTailscale("100.64.0.1"))
        XCTAssertTrue(NetworkInterfaces.isTailscale("fd7a:115c:a1e0:ab12::1"))
        XCTAssertFalse(NetworkInterfaces.isTailscale("172.20.10.2"))
    }
}

final class AuthTests: XCTestCase {
    let creds = Credentials(username: "user", password: "rahasia")

    func request(auth: String?) -> HTTPRequest {
        var h = HTTPHeaders()
        if let auth { h.add("Authorization", auth) }
        return HTTPRequest(method: "PROPFIND", target: "/Foto/", headers: h)
    }

    func testNoHeaderIsUnauthorized() {
        let a = Authenticator(credentials: creds)
        XCTAssertEqual(a.check(request(auth: nil)), .unauthorized(stale: false, attempted: false))
    }

    func testBasic() {
        let a = Authenticator(credentials: creds)
        let good = "Basic " + Data("user:rahasia".utf8).base64EncodedString()
        let bad = "Basic " + Data("user:salah".utf8).base64EncodedString()
        XCTAssertEqual(a.check(request(auth: good)), .authorized)
        XCTAssertEqual(a.check(request(auth: bad)), .unauthorized(stale: false, attempted: true))
    }

    func digestHeader(_ a: Authenticator, password: String, now: Date = Date()) -> String {
        let challenge = a.challenges(now: now)[0]
        let p = Authenticator.parseParams(String(challenge.dropFirst(7)))
        let nonce = p["nonce"]!
        let ha1 = Digest.md5Hex("user:AirDock:\(password)")
        let ha2 = Digest.md5Hex("PROPFIND:/Foto/")
        let resp = Digest.md5Hex("\(ha1):\(nonce):00000001:abc:auth:\(ha2)")
        return "Digest username=\"user\", realm=\"AirDock\", nonce=\"\(nonce)\", uri=\"/Foto/\", qop=auth, nc=00000001, cnonce=\"abc\", response=\"\(resp)\", opaque=\"\(p["opaque"]!)\", algorithm=MD5"
    }

    func testDigest() {
        let a = Authenticator(credentials: creds)
        XCTAssertEqual(a.check(request(auth: digestHeader(a, password: "rahasia"))), .authorized)
        XCTAssertEqual(a.check(request(auth: digestHeader(a, password: "salah"))), .unauthorized(stale: false, attempted: true))
    }

    func testDigestStaleNonce() {
        let a = Authenticator(credentials: creds, nonceLifetime: 60)
        let old = Date().addingTimeInterval(-120)
        XCTAssertEqual(a.check(request(auth: digestHeader(a, password: "rahasia", now: old))),
                       .unauthorized(stale: true, attempted: false))
    }

    func testNonceFromOtherServerIsStale() {
        let a = Authenticator(credentials: creds)
        let b = Authenticator(credentials: creds)
        XCTAssertEqual(b.check(request(auth: digestHeader(a, password: "rahasia"))),
                       .unauthorized(stale: true, attempted: false))
    }

    func testEmptyCredentialsNeverAuthorize() {
        let a = Authenticator(credentials: Credentials(username: "", ha1: ""))
        let basic = "Basic " + Data(":".utf8).base64EncodedString()
        XCTAssertNotEqual(a.check(request(auth: basic)), .authorized)
    }
}

final class ParsingTests: XCTestCase {
    func testRange() {
        typealias R = WebDAVHandler.RangeResult
        XCTAssertEqual(WebDAVHandler.parseRange(nil, size: 100), R.full)
        XCTAssertEqual(WebDAVHandler.parseRange("bytes=0-9", size: 100), R.range(start: 0, length: 10))
        XCTAssertEqual(WebDAVHandler.parseRange("bytes=90-", size: 100), R.range(start: 90, length: 10))
        XCTAssertEqual(WebDAVHandler.parseRange("bytes=-5", size: 100), R.range(start: 95, length: 5))
        XCTAssertEqual(WebDAVHandler.parseRange("bytes=50-500", size: 100), R.range(start: 50, length: 50))
        XCTAssertEqual(WebDAVHandler.parseRange("bytes=100-", size: 100), R.unsatisfiable)
        XCTAssertEqual(WebDAVHandler.parseRange("bytes=0-1,5-6", size: 100), R.full)
    }

    func testPropfindBody() {
        let xml = """
        <?xml version="1.0" encoding="utf-8"?>
        <D:propfind xmlns:D="DAV:"><D:prop><D:getlastmodified/><D:getcontentlength/>
        <D:quota-available-bytes/><x:foo xmlns:x="urn:x"/></D:prop></D:propfind>
        """
        XCTAssertEqual(DAVXML.parsePropfind(Data(xml.utf8)),
                       .props([.dav("getlastmodified"), .dav("getcontentlength"), .dav("quota-available-bytes"), QName("urn:x", "foo")]))
        XCTAssertEqual(DAVXML.parsePropfind(Data()), .allprop)
        XCTAssertEqual(DAVXML.parsePropfind(Data("<propfind xmlns=\"DAV:\"><allprop/></propfind>".utf8)), .allprop)
        XCTAssertNil(DAVXML.parsePropfind(Data("<bukan xml".utf8)))
    }

    func testLockOwnerAndIfHeader() {
        let xml = """
        <?xml version="1.0" encoding="utf-8"?>
        <D:lockinfo xmlns:D="DAV:"><D:lockscope><D:exclusive/></D:lockscope><D:locktype><D:write/></D:locktype>
        <D:owner><D:href>http://www.apple.com/webdav_fs/</D:href></D:owner></D:lockinfo>
        """
        XCTAssertEqual(DAVXML.parseLockOwner(Data(xml.utf8)), "http://www.apple.com/webdav_fs/")
        XCTAssertEqual(WebDAVHandler.tokenFromIf("(<opaquelocktoken:abc-123>)"), "opaquelocktoken:abc-123")
        XCTAssertEqual(WebDAVHandler.parseTimeout("Second-600"), 600)
        XCTAssertEqual(WebDAVHandler.parseTimeout("Infinite, Second-4100000000"), 86400)
    }

    func testDestination() {
        XCTAssertEqual(WebDAVHandler.destinationPath("http://172.20.10.2:8080/a/b%20c.txt")?.components, ["a", "b c.txt"])
        XCTAssertEqual(WebDAVHandler.destinationPath("/x/y")?.components, ["x", "y"])
        XCTAssertNil(WebDAVHandler.destinationPath("http://h/../etc"))
    }
}
