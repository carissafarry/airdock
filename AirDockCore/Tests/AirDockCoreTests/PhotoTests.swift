import XCTest
import ImageIO
import UniformTypeIdentifiers
@testable import AirDockCore

final class PhotoTidyTests: XCTestCase {
    func testEditedLivePhotoKeepsEditedVersionUnderOriginalName() {
        let names = ["IMG_1905.JPG", "IMG_1905.MOV", "IMG_1905.AAE", "IMG_O1905.AAE", "IMG_E1905.JPG", "IMG_E1905.MOV"]
        let plan = PhotoTidy.plan(names: names)
        XCTAssertEqual(plan, [
            TidyAction(op: .delete, name: "IMG_1905.AAE"),
            TidyAction(op: .delete, name: "IMG_O1905.AAE"),
            TidyAction(op: .delete, name: "IMG_1905.JPG"),
            TidyAction(op: .delete, name: "IMG_1905.MOV"),
            TidyAction(op: .rename, name: "IMG_E1905.JPG", to: "IMG_1905.JPG"),
            TidyAction(op: .rename, name: "IMG_E1905.MOV", to: "IMG_1905.MOV"),
        ])
    }

    func testUneditedPhotosOnlyLoseAAE() {
        let plan = PhotoTidy.plan(names: ["IMG_0001.HEIC", "IMG_0001.MOV", "IMG_0002.JPG", "IMG_0002.AAE", "catatan.txt"])
        XCTAssertEqual(plan, [TidyAction(op: .delete, name: "IMG_0002.AAE")])
    }

    func testEditedPhotoWithoutEditedVideoKeepsOriginalVideo() {
        // Hanya fotonya yang punya versi edit: video asli jangan dihapus.
        let plan = PhotoTidy.plan(names: ["IMG_0003.HEIC", "IMG_0003.MOV", "IMG_E0003.JPG"])
        XCTAssertEqual(plan, [
            TidyAction(op: .delete, name: "IMG_0003.HEIC"),
            TidyAction(op: .rename, name: "IMG_E0003.JPG", to: "IMG_0003.JPG"),
        ])
    }

    func testNeverOverwritesUnrelatedFile() {
        // IMG_0004.JPG adalah gambar asli dan ikut dihapus; tapi kalau target bukan bagian rencana, lewati.
        let plan = PhotoTidy.plan(names: ["IMG_E0005.PNG", "img_0005.png"])
        XCTAssertEqual(plan, [
            TidyAction(op: .delete, name: "img_0005.png"),
            TidyAction(op: .rename, name: "IMG_E0005.PNG", to: "IMG_0005.PNG"),
        ])
        XCTAssertEqual(PhotoTidy.plan(names: ["Foto.jpg", "IMG_E12.txt", "IMG_12.txt"]),
                       [TidyAction(op: .delete, name: "IMG_12.txt"),
                        TidyAction(op: .rename, name: "IMG_E12.txt", to: "IMG_12.txt")])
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
