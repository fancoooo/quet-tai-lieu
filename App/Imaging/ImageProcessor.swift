import CoreImage
import CoreImage.CIFilterBuiltins
import ImageIO
import UIKit
import UniformTypeIdentifiers
import Vision

/// Tìm mép giấy, nắn phẳng, xoay và chỉnh màu.
enum ImageProcessor {
    /// Cạnh dài tối đa của ảnh lưu lại, tương đương khoảng 250 dpi trên khổ A4.
    static let maxDimension = 3000

    private static let context = CIContext(options: [.cacheIntermediates: false])

    // MARK: - Đọc và ghi ảnh

    /// Đọc ảnh đã thu nhỏ và xoay đúng chiều, không nạp toàn bộ ảnh gốc vào bộ nhớ.
    static func loadImage(from source: CGImageSource, maxDimension: Int) -> CGImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxDimension,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    static func loadImage(at url: URL, maxDimension: Int = ImageProcessor.maxDimension) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return loadImage(from: source, maxDimension: maxDimension)
    }

    static func loadImage(from data: Data, maxDimension: Int = ImageProcessor.maxDimension) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return loadImage(from: source, maxDimension: maxDimension)
    }

    /// Đưa ảnh UIKit về đúng chiều hiển thị và giới hạn kích thước.
    static func upright(_ image: UIImage) -> CGImage? {
        let pixels = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
        guard pixels.width > 0, pixels.height > 0 else { return nil }
        let ratio = min(1, CGFloat(maxDimension) / max(pixels.width, pixels.height))
        if ratio == 1, image.imageOrientation == .up, let direct = image.cgImage { return direct }

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        format.preferredRange = .standard
        let size = CGSize(width: (pixels.width * ratio).rounded(), height: (pixels.height * ratio).rounded())
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }.cgImage
    }

    static func jpegData(from image: CGImage, quality: Double) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data, UTType.jpeg.identifier as CFString, 1, nil
        ) else { return nil }
        let options = [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary
        CGImageDestinationAddImage(destination, image, options)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    // MARK: - Tìm mép giấy

    static func detectQuad(in image: CGImage) -> Quad? {
        let handler = VNImageRequestHandler(cgImage: image, options: [:])

        let segmentation = VNDetectDocumentSegmentationRequest()
        try? handler.perform([segmentation])
        if let quad = usableQuad(from: segmentation.results?.first) { return quad }

        let rectangles = VNDetectRectanglesRequest()
        rectangles.minimumSize = 0.3
        rectangles.minimumAspectRatio = 0.3
        rectangles.minimumConfidence = 0.6
        rectangles.maximumObservations = 1
        try? handler.perform([rectangles])
        return usableQuad(from: rectangles.results?.first)
    }

    private static func usableQuad(from observation: VNRectangleObservation?) -> Quad? {
        guard let observation, observation.confidence >= 0.5 else { return nil }
        // Vision đặt gốc toạ độ ở góc dưới bên trái.
        func flip(_ point: CGPoint) -> CGPoint {
            CGPoint(x: min(1, max(0, point.x)), y: min(1, max(0, 1 - point.y)))
        }
        let quad = Quad(
            topLeft: flip(observation.topLeft),
            topRight: flip(observation.topRight),
            bottomRight: flip(observation.bottomRight),
            bottomLeft: flip(observation.bottomLeft)
        )
        return quad.isUsable ? quad : nil
    }

    // MARK: - Tạo trang hoàn chỉnh

    static func render(original: CGImage, quad: Quad?, quarterTurns: Int, filter: PageFilter) -> CGImage? {
        var image = CIImage(cgImage: original)
        if let quad, quad != .full, quad.isUsable {
            let size = image.extent.size
            func point(_ corner: CGPoint) -> CGPoint {
                CGPoint(x: corner.x * size.width, y: (1 - corner.y) * size.height)
            }
            let correction = CIFilter.perspectiveCorrection()
            correction.inputImage = image
            correction.topLeft = point(quad.topLeft)
            correction.topRight = point(quad.topRight)
            correction.bottomRight = point(quad.bottomRight)
            correction.bottomLeft = point(quad.bottomLeft)
            if let corrected = correction.outputImage { image = corrected }
        }

        switch ((quarterTurns % 4) + 4) % 4 {
        case 1: image = image.oriented(.right)
        case 2: image = image.oriented(.down)
        case 3: image = image.oriented(.left)
        default: break
        }

        // Sau khi nắn phẳng, kích thước có thể lẻ: bỏ một điểm ảnh ở rìa để không lộ viền trong suốt.
        let extent = image.extent
        let bounds = extent == extent.integral ? extent : extent.insetBy(dx: 1, dy: 1).integral
        guard let flat = context.createCGImage(image, from: bounds) else { return nil }
        return enhance(flat, filter: filter)
    }

    static func enhance(_ image: CGImage, filter: PageFilter) -> CGImage? {
        let output: PaperCleaner.Output
        switch filter {
        case .original: return image
        case .color: output = .color
        case .grayscale: output = .grayscale
        case .blackWhite: output = .blackWhite
        }

        guard
            let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
            let bitmap = CGContext(
                data: nil,
                width: image.width,
                height: image.height,
                bitsPerComponent: 8,
                bytesPerRow: image.width * 4,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            ),
            let data = bitmap.data
        else { return nil }

        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        // Nền trắng cho phần rìa có thể trong suốt sau khi nắn phẳng.
        bitmap.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        bitmap.fill(bounds)
        bitmap.draw(image, in: bounds)
        PaperCleaner.process(
            pixels: data.assumingMemoryBound(to: UInt8.self),
            width: image.width,
            height: image.height,
            bytesPerRow: bitmap.bytesPerRow,
            output: output
        )
        return bitmap.makeImage()
    }
}
