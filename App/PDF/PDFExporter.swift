import CoreGraphics
import CoreText
import Foundation

enum PDFPageSize: String, CaseIterable, Identifiable, Sendable {
    case a4, fitImage

    var id: String { rawValue }

    var title: String {
        switch self {
        case .a4: return "A4"
        case .fitImage: return "Vừa khít ảnh"
        }
    }
}

enum PDFQuality: String, CaseIterable, Identifiable, Sendable {
    case high, medium, small

    var id: String { rawValue }

    var title: String {
        switch self {
        case .high: return "Cao"
        case .medium: return "Vừa"
        case .small: return "Nhỏ gọn"
        }
    }

    /// `nil` nghĩa là dùng nguyên ảnh đã lưu.
    var recompression: (maxDimension: Int, quality: Double)? {
        switch self {
        case .high: return nil
        case .medium: return (2200, 0.7)
        case .small: return (1500, 0.55)
        }
    }
}

/// Gộp nhiều trang ảnh thành một file PDF, kèm lớp chữ ẩn để tìm kiếm và sao chép.
enum PDFExporter {
    struct Page: Sendable {
        var imageURL: URL
        var lines: [TextLine]
    }

    enum ExportError: LocalizedError {
        case noPages, cannotCreateFile, cannotReadPage(Int)

        var errorDescription: String? {
            switch self {
            case .noPages: return "Tài liệu chưa có trang nào."
            case .cannotCreateFile: return "Không tạo được file PDF."
            case .cannotReadPage(let number): return "Không đọc được ảnh của trang \(number)."
            }
        }
    }

    private static let a4 = CGSize(width: 595.28, height: 841.89)

    static func export(
        pages: [Page],
        title: String,
        size: PDFPageSize,
        quality: PDFQuality,
        to url: URL
    ) throws {
        guard !pages.isEmpty else { throw ExportError.noPages }
        var defaultBox = CGRect(origin: .zero, size: a4)
        let info = [
            kCGPDFContextTitle: title,
            kCGPDFContextCreator: "Quét Tài Liệu",
        ] as CFDictionary
        guard let context = CGContext(url as CFURL, mediaBox: &defaultBox, info) else {
            throw ExportError.cannotCreateFile
        }
        defer { context.closePDF() }

        for (index, page) in pages.enumerated() {
            try autoreleasepool {
                guard let image = loadJPEG(at: page.imageURL, quality: quality) else {
                    throw ExportError.cannotReadPage(index + 1)
                }
                let paper = paperSize(for: image, option: size)
                var mediaBox = CGRect(origin: .zero, size: paper)
                context.beginPage(mediaBox: &mediaBox)
                let frame = aspectFit(image, in: mediaBox)
                // Vẽ chữ trước rồi phủ ảnh lên: chữ vẫn chọn được nhưng không bao giờ lộ ra.
                drawText(page.lines, in: frame, context: context)
                context.interpolationQuality = .high
                context.draw(image, in: frame)
                context.endPage()
            }
        }
    }

    /// Tạo ảnh trực tiếp từ dữ liệu JPEG để PDF nhúng nguyên bản nén, giữ file nhỏ.
    private static func loadJPEG(at url: URL, quality: PDFQuality) -> CGImage? {
        guard var data = try? Data(contentsOf: url) else { return nil }
        if let setting = quality.recompression {
            guard
                let smaller = ImageProcessor.loadImage(from: data, maxDimension: setting.maxDimension),
                let recompressed = ImageProcessor.jpegData(from: smaller, quality: setting.quality)
            else { return nil }
            data = recompressed
        }
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        return CGImage(
            jpegDataProviderSource: provider,
            decode: nil,
            shouldInterpolate: true,
            intent: .defaultIntent
        )
    }

    private static func paperSize(for image: CGImage, option: PDFPageSize) -> CGSize {
        let width = CGFloat(image.width)
        let height = CGFloat(image.height)
        switch option {
        case .a4:
            return width > height ? CGSize(width: a4.height, height: a4.width) : a4
        case .fitImage:
            let scale = a4.height / max(width, height)
            return CGSize(width: width * scale, height: height * scale)
        }
    }

    private static func aspectFit(_ image: CGImage, in bounds: CGRect) -> CGRect {
        let width = CGFloat(image.width)
        let height = CGFloat(image.height)
        let scale = min(bounds.width / width, bounds.height / height)
        let size = CGSize(width: width * scale, height: height * scale)
        return CGRect(
            x: bounds.midX - size.width / 2,
            y: bounds.midY - size.height / 2,
            width: size.width,
            height: size.height
        )
    }

    private static func drawText(_ lines: [TextLine], in frame: CGRect, context: CGContext) {
        for line in lines where !line.text.isEmpty {
            let boxWidth = line.box.width * frame.width
            let boxHeight = line.box.height * frame.height
            guard boxWidth > 0, boxHeight > 0 else { continue }

            let font = CTFontCreateWithName("Helvetica Neue" as CFString, boxHeight * 0.8, nil)
            let attributes = [NSAttributedString.Key(kCTFontAttributeName as String): font]
            let textLine = CTLineCreateWithAttributedString(
                NSAttributedString(string: line.text, attributes: attributes)
            )
            let naturalWidth = CGFloat(CTLineGetTypographicBounds(textLine, nil, nil, nil))
            guard naturalWidth > 0 else { continue }

            context.saveGState()
            // PDF có gốc toạ độ ở góc dưới bên trái; nâng lên một chút cho phần chân chữ.
            context.translateBy(
                x: frame.minX + line.box.minX * frame.width,
                y: frame.maxY - line.box.maxY * frame.height + boxHeight * 0.2
            )
            context.scaleBy(x: boxWidth / naturalWidth, y: 1)
            context.setTextDrawingMode(.invisible)
            context.textMatrix = .identity
            context.textPosition = .zero
            CTLineDraw(textLine, context)
            context.restoreGState()
        }
    }
}
