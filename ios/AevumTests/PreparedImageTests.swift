import ImageIO
import UIKit
import UniformTypeIdentifiers
import XCTest
@testable import Aevum

final class PreparedImageTests: XCTestCase {
    /// A real image file. Noise keeps it from compressing to nothing.
    private func file(_ type: UTType, side: Int, noisy: Bool = false, taken: String? = nil) throws -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width: side, height: side / 2)
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            guard noisy else { return }
            for x in stride(from: 0, to: side, by: 4) {
                for y in stride(from: 0, to: side / 2, by: 4) {
                    UIColor(hue: .random(in: 0...1), saturation: 1, brightness: .random(in: 0...1), alpha: 1).setFill()
                    context.fill(CGRect(x: x, y: y, width: 4, height: 4))
                }
            }
        }
        let output = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(output, type.identifier as CFString, 1, nil))
        var properties: [CFString: Any] = [:]
        if let taken { properties[kCGImagePropertyExifDictionary] = [kCGImagePropertyExifDateTimeOriginal: taken] }
        CGImageDestinationAddImage(destination, try XCTUnwrap(image.cgImage), properties as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return output as Data
    }

    func testAnAcceptedFileIsKeptByteForByte() throws {
        for (type, contentType) in [(UTType.jpeg, "image/jpeg"), (.png, "image/png"), (.heic, "image/heic")] {
            let data = try file(type, side: 64)
            let image = try PreparedImage(data: data)
            XCTAssertEqual(image.data, data)
            XCTAssertEqual(image.contentType, contentType)
            XCTAssertTrue(image.isOriginal)
            XCTAssertEqual([image.width, image.height], [64, 32])
        }
    }

    func testReadsWhenItWasTaken() throws {
        let image = try PreparedImage(data: file(.jpeg, side: 64, taken: "1998:07:04 15:30:00"))
        let parts = Calendar.current.dateComponents([.year, .month, .day, .hour], from: try XCTUnwrap(image.takenAt))
        XCTAssertEqual([parts.year, parts.month, parts.day, parts.hour], [1998, 7, 4, 15])
        XCTAssertNil(try PreparedImage(data: file(.png, side: 64)).takenAt)
    }

    func testATypeTheArchiveRefusesIsConverted() throws {
        let image = try PreparedImage(data: file(.gif, side: 64))
        XCTAssertEqual(image.contentType, "image/jpeg")
        XCTAssertFalse(image.isOriginal)
    }

    func testAFileOverTheLimitIsMadeSmallerAndKeepsItsDate() throws {
        let data = try file(.png, side: 1200, noisy: true, taken: "1998:07:04 15:30:00")
        let limit = data.count / 2
        let image = try PreparedImage(data: data, maximumBytes: limit)
        XCTAssertLessThanOrEqual(image.data.count, limit)
        XCTAssertFalse(image.isOriginal)
        XCTAssertNotNil(try PreparedImage(data: image.data).takenAt)
    }

    func testRejectsWhatIsNotAPhoto() {
        for data in [Data(), Data("not a photo".utf8)] {
            XCTAssertThrowsError(try PreparedImage(data: data)) { XCTAssertEqual($0 as? AevumError, .unreadableImage) }
        }
    }
}
