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

    static func render(
        original: CGImage,
        quad: Quad?,
        quarterTurns: Int,
        filter: PageFilter,
        erasure: Erasure? = nil
    ) -> CGImage? {
        var image = CIImage(cgImage: original)
        var isFlattened = false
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
            if let corrected = correction.outputImage {
                image = corrected
                isFlattened = true
            }
        }

        switch ((quarterTurns % 4) + 4) % 4 {
        case 1: image = image.oriented(.right)
        case 2: image = image.oriented(.down)
        case 3: image = image.oriented(.left)
        default: break
        }

        // Nắn phẳng để lại viền trong suốt ở rìa, lưu ra sẽ thành vệt đen: bỏ một điểm ảnh mỗi phía.
        let bounds = isFlattened ? image.extent.insetBy(dx: 1, dy: 1).integral : image.extent
        guard let flat = context.createCGImage(image, from: bounds) else { return nil }

        guard let erasure, !erasure.isEmpty else { return enhance(flat, filter: filter) }
        var erasing = PaperCleaner.Erasing(colors: erasure.colors)
        if !erasure.strokes.isEmpty {
            guard let brush = brushMask(
                erasure.strokes,
                geometry: PageGeometry(quad: quad, quarterTurns: quarterTurns),
                originalSide: CGFloat(max(original.width, original.height)),
                width: flat.width,
                height: flat.height
            ) else { return nil }
            erasing.brush = brush
        }
        return enhance(flat, filter: filter, erasing: erasing)
    }

    /// Vẽ các nét tô tay thành mặt nạ khớp từng điểm ảnh của trang.
    private static func brushMask(
        _ strokes: [BrushStroke],
        geometry: PageGeometry,
        originalSide: CGFloat,
        width: Int,
        height: Int
    ) -> [UInt8]? {
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
        ), let data = context.data else { return nil }

        context.setFillColor(gray: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setShouldAntialias(false)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        // CoreGraphics đặt gốc ở góc dưới bên trái.
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        for stroke in strokes {
            let points = stroke.points.map { point -> CGPoint in
                let place = geometry.toPage(point)
                return CGPoint(x: place.x * CGFloat(width), y: place.y * CGFloat(height))
            }
            guard let first = points.first else { continue }
            let size = max(1, stroke.width * originalSide)
            let gray: CGFloat = stroke.restores ? 0.5 : 1
            context.setFillColor(gray: gray, alpha: 1)
            context.setStrokeColor(gray: gray, alpha: 1)
            // Chấm tròn ở đầu nét, để chạm một cái cũng có tác dụng.
            context.fillEllipse(in: CGRect(x: first.x - size / 2, y: first.y - size / 2, width: size, height: size))
            if points.count > 1 {
                context.setLineWidth(size)
                context.addLines(between: points)
                context.strokePath()
            }
        }

        // Đổi sang hai mức cố định, không phụ thuộc cách CoreGraphics làm tròn mức xám.
        let bytes = data.assumingMemoryBound(to: UInt8.self)
        return (0..<width * height).map { index in
            let value = bytes[index]
            if value > 200 { return PaperCleaner.Erasing.erased }
            return value > 50 ? PaperCleaner.Erasing.kept : 0
        }
    }

    static func enhance(
        _ image: CGImage,
        filter: PageFilter,
        erasing: PaperCleaner.Erasing? = nil
    ) -> CGImage? {
        let output: PaperCleaner.Output
        switch filter {
        case .original:
            guard erasing != nil else { return image }
            output = .untouched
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
            output: output,
            erasing: erasing
        )
        return bitmap.makeImage()
    }
}
