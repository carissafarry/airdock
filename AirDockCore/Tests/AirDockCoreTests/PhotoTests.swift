import XCTest
import ImageIO
import UniformTypeIdentifiers
@testable import AirDockCore

final class PhotoTidyTests: XCTestCase {
    let livePhoto = ["IMG_1905.JPG", "IMG_1905.MOV", "IMG_1905.AAE", "IMG_O1905.AAE", "IMG_E1905.JPG", "IMG_E1905.MOV"]

    func testLivePhotoTidiesPhotoButKeepsVideosByDefault() {
        let plan = PhotoTidy.plan(names: livePhoto, includeLive: false)
        XCTAssertEqual(plan.actions, [
            TidyAction(op: .delete, name: "IMG_1905.AAE"),
            TidyAction(op: .delete, name: "IMG_E1905.JPG"),
            TidyAction(op: .delete, name: "IMG_O1905.AAE"),
        ])
        XCTAssertEqual(plan.skippedLive, 1)
    }

    func testLivePhotoKeepsOriginalPairWhenIncluded() {
        let plan = PhotoTidy.plan(names: livePhoto, includeLive: true)
        XCTAssertEqual(plan.actions, [
            TidyAction(op: .delete, name: "IMG_1905.AAE"),
            TidyAction(op: .delete, name: "IMG_E1905.JPG"),
            TidyAction(op: .delete, name: "IMG_E1905.MOV"),
            TidyAction(op: .delete, name: "IMG_O1905.AAE"),
        ])
    }

    func testStillPhotoKeepsOriginal() {
        let plan = PhotoTidy.plan(names: ["IMG_0002.JPG", "IMG_E0002.JPG", "IMG_0002.AAE", "IMG_0003.HEIC", "catatan.txt"],
                                  includeLive: false)
        XCTAssertEqual(plan.actions, [
            TidyAction(op: .delete, name: "IMG_0002.AAE"),
            TidyAction(op: .delete, name: "IMG_E0002.JPG"),
        ])
    }

    func testLivePhotoVideosOnlyWithMatchingPhoto() {
        let names = ["IMG_1905.JPG", "IMG_1905.MOV", "IMG_2000.heic", "IMG_2000.mov", "IMG_3000.MOV", "liburan.mov", "liburan.txt"]
        XCTAssertEqual(PhotoTidy.livePhotoVideos(names: names), [
            TidyAction(op: .delete, name: "IMG_1905.MOV"),
            TidyAction(op: .delete, name: "IMG_2000.mov"),
        ])
    }

    func testEditedVersionKeptWhenOriginalMissing() {
        // Hanya versi E yang ter-import: jangan dihapus, nanti fotonya hilang.
        let plan = PhotoTidy.plan(names: ["IMG_0004.AAE", "IMG_E0004.JPG"], includeLive: false)
        XCTAssertEqual(plan.actions, [TidyAction(op: .delete, name: "IMG_0004.AAE")])
        // Asli HEIC + E JPG: jenisnya sama-sama gambar, jadi E boleh dibuang.
        XCTAssertEqual(PhotoTidy.plan(names: ["IMG_0005.HEIC", "IMG_E0005.JPG"], includeLive: false).actions,
                       [TidyAction(op: .delete, name: "IMG_E0005.JPG")])
    }
}

final class MediaDatesTests: XCTestCase {
    func testExifParsingWithAndWithoutOffset() {
        let withOffset = MediaDates.parseExif("2024:07:17 08:30:00", offset: "+07:00")
        XCTAssertEqual(withOffset, ISO8601DateFormatter().date(from: "2024-07-17T01:30:00Z"))
        XCTAssertNotNil(MediaDates.parseExif("2024:07:17 08:30:00", offset: nil))
        XCTAssertNil(MediaDates.parseExif("bukan tanggal", offset: nil))
    }

    /// JPEG kecil dengan EXIF DateTimeOriginal.
    static func jpeg(taken: String, offset: String) -> Data {
        let ctx = CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        let image = ctx.makeImage()!
        let data = NSMutableData()
        let dest = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)!
        let props: [String: Any] = [kCGImagePropertyExifDictionary as String: [
            kCGImagePropertyExifDateTimeOriginal as String: taken,
            "OffsetTimeOriginal": offset,
        ]]
        CGImageDestinationAddImage(dest, image, props as CFDictionary)
        CGImageDestinationFinalize(dest)
        return data as Data
    }
}
