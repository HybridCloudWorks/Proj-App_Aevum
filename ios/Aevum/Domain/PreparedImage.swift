import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A photo ready to upload. The original file is kept byte for byte whenever the
/// archive accepts it, because that file is what the family wants to preserve.
struct PreparedImage: Sendable {
    let data: Data
    let contentType: String
    let fileExtension: String
    let width: Int
    let height: Int
    let takenAt: Date?
    /// False when the file had to be converted or made smaller.
    let isOriginal: Bool

    static let maximumBytes = 10 * 1024 * 1024

    private static let accepted: [(type: UTType, contentType: String, fileExtension: String)] = [
        (.jpeg, "image/jpeg", "jpg"),
        (.png, "image/png", "png"),
        (.heic, "image/heic", "heic"),
        (.heif, "image/heif", "heif"),
        (.tiff, "image/tiff", "tiff"),
        (.webP, "image/webp", "webp"),
    ]

    init(data: Data, maximumBytes: Int = Self.maximumBytes) throws {
        guard
            let source = CGImageSourceCreateWithData(data as CFData, nil),
            CGImageSourceGetCount(source) > 0,
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let width = properties[kCGImagePropertyPixelWidth] as? Int,
            let height = properties[kCGImagePropertyPixelHeight] as? Int
        else { throw AevumError.unreadableImage }

        takenAt = Self.dateTaken(properties)

        let type = CGImageSourceGetType(source).flatMap { UTType($0 as String) }
        if data.count <= maximumBytes, let match = Self.accepted.first(where: { $0.type == type }) {
            self.data = data
            contentType = match.contentType
            fileExtension = match.fileExtension
            self.width = width
            self.height = height
            isOriginal = true
            return
        }

        for (pixels, quality) in [(max(width, height), 0.92), (6000, 0.9), (4500, 0.85), (3000, 0.8)] {
            guard let smaller = Self.jpeg(source, properties, maximumPixels: pixels, quality: quality) else { continue }
            if smaller.data.count <= maximumBytes {
                self.data = smaller.data
                contentType = "image/jpeg"
                fileExtension = "jpg"
                self.width = smaller.width
                self.height = smaller.height
                isOriginal = false
                return
            }
        }
        throw AevumError.unreadableImage
    }

    private static func jpeg(
        _ source: CGImageSource,
        _ properties: [CFString: Any],
        maximumPixels: Int,
        quality: Double
    ) -> (data: Data, width: Int, height: Int)? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maximumPixels,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil) else {
            return nil
        }
        // Keep when and where it was taken. The picture is already turned upright.
        var kept: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: quality,
            kCGImagePropertyOrientation: 1,
        ]
        for key in [kCGImagePropertyExifDictionary, kCGImagePropertyGPSDictionary] {
            kept[key] = properties[key]
        }
        CGImageDestinationAddImage(destination, image, kept as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return (output as Data, image.width, image.height)
    }

    /// Camera dates have no time zone, so they are read in the phone's own.
    static func dateTaken(_ properties: [CFString: Any]) -> Date? {
        guard
            let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any],
            let text = exif[kCGImagePropertyExifDateTimeOriginal] as? String
        else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return formatter.date(from: text)
    }
}
