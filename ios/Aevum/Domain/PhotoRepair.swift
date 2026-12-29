import CoreImage
import CoreImage.CIFilterBuiltins
import UIKit

/// Brings a faded, dusty or soft photo back, on this device. It only strengthens what
/// is in the picture. It never adds a color or a face that isn't there, and the original
/// stays as it is: the result is a second file.
struct PhotoRepair: Hashable, Sendable {
    /// Light, contrast and color that faded over the years.
    var restoresFading = true
    /// The yellow of old paper. Off at first, because sepia is meant to be brown.
    var removesYellow = false
    /// From 0 to 1: small dust and grain. Too much takes the detail out of faces.
    var dust = 0.3
    var sharpens = true

    private static let context = CIContext(options: [.cacheIntermediates: false])

    /// Nil when the file isn't a picture that can be read.
    func image(from data: Data, maximumPixels: CGFloat? = nil) async -> UIImage? {
        guard let image = render(data, maximumPixels) else { return nil }
        return UIImage(cgImage: image)
    }

    func file(from data: Data) async throws -> PreparedImage {
        guard let image = render(data, nil), let jpeg = UIImage(cgImage: image).jpegData(compressionQuality: 0.92)
        else { throw AevumError.unreadableImage }
        return try PreparedImage(data: jpeg)
    }

    private func render(_ data: Data, _ maximumPixels: CGFloat?) -> CGImage? {
        guard var image = CIImage(data: data, options: [.applyOrientationProperty: true]) else { return nil }
        let size = max(image.extent.width, image.extent.height)
        guard size > 0 else { return nil }
        if let maximumPixels, size > maximumPixels {
            image = image.transformed(by: CGAffineTransform(scaleX: maximumPixels / size, y: maximumPixels / size))
        }
        let frame = image.extent.integral
        image = repaired(image.clampedToExtent(), in: frame).cropped(to: frame)
        return Self.context.createCGImage(image, from: frame)
    }

    private func repaired(_ original: CIImage, in frame: CGRect) -> CIImage {
        var image = original
        if dust > 0 {
            // A speck is brighter or darker than everything around it.
            let median = CIFilter.median()
            median.inputImage = image
            let noise = CIFilter.noiseReduction()
            noise.inputImage = median.outputImage
            noise.noiseLevel = 0.02
            noise.sharpness = 0.4
            if let clean = noise.outputImage {
                let mix = CIFilter.dissolveTransition()
                mix.inputImage = image
                mix.targetImage = clean
                mix.time = Float(min(dust, 1))
                image = mix.outputImage ?? image
            }
        }
        if removesYellow { image = Self.neutral(image, in: frame) }
        if restoresFading {
            for filter in image.cropped(to: frame).autoAdjustmentFilters(options: [.redEye: false]) {
                filter.setValue(image, forKey: kCIInputImageKey)
                image = filter.outputImage ?? image
            }
        }
        if sharpens {
            let sharpen = CIFilter.sharpenLuminance()
            sharpen.inputImage = image
            sharpen.sharpness = 0.5
            sharpen.radius = 1.6
            image = sharpen.outputImage ?? image
        }
        return image
    }

    /// Evens out the three colors, so that what should be gray is gray.
    private static func neutral(_ image: CIImage, in frame: CGRect) -> CIImage {
        let average = CIFilter.areaAverage()
        average.inputImage = image
        average.extent = frame
        var pixel = [Float](repeating: 0, count: 4)
        guard let output = average.outputImage else { return image }
        context.render(
            output, toBitmap: &pixel, rowBytes: 16, bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
            format: .RGBAf, colorSpace: CGColorSpace(name: CGColorSpace.extendedLinearSRGB)
        )
        let gray = (pixel[0] + pixel[1] + pixel[2]) / 3
        func scale(_ value: Float) -> CGFloat { CGFloat(min(max(gray / max(value, 0.01), 0.5), 2)) }
        let matrix = CIFilter.colorMatrix()
        matrix.inputImage = image
        matrix.rVector = CIVector(x: scale(pixel[0]), y: 0, z: 0, w: 0)
        matrix.gVector = CIVector(x: 0, y: scale(pixel[1]), z: 0, w: 0)
        matrix.bVector = CIVector(x: 0, y: 0, z: scale(pixel[2]), w: 0)
        return matrix.outputImage ?? image
    }
}
