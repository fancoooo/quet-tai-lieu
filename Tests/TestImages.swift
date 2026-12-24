import UIKit

enum TestImages {
    static func draw(_ size: CGSize, _ body: (CGContext) -> Void) -> CGImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        format.preferredRange = .standard
        return UIGraphicsImageRenderer(size: size, format: format).image { body($0.cgContext) }.cgImage!
    }

    /// Trang giấy trắng có các dòng chữ in.
    static func page(_ lines: [String], size: CGSize = CGSize(width: 1240, height: 1754)) -> CGImage {
        draw(size) { context in
            context.setFillColor(UIColor.white.cgColor)
            context.fill(CGRect(origin: .zero, size: size))
            for (index, line) in lines.enumerated() {
                (line as NSString).draw(
                    at: CGPoint(x: 100, y: 160 + CGFloat(index) * 110),
                    withAttributes: [.font: UIFont.systemFont(ofSize: 48), .foregroundColor: UIColor.black]
                )
            }
        }
    }

    static func pixels(of image: CGImage) -> (bytes: [UInt8], width: Int, height: Int) {
        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        bytes.withUnsafeMutableBytes { buffer in
            let context = CGContext(
                data: buffer.baseAddress, width: image.width, height: image.height,
                bitsPerComponent: 8, bytesPerRow: image.width * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            )!
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        return (bytes, image.width, image.height)
    }

    static func color(of image: CGImage, x: Double, y: Double) -> (red: Int, green: Int, blue: Int) {
        let data = pixels(of: image)
        let column = min(data.width - 1, Int(x * Double(data.width)))
        let row = min(data.height - 1, Int(y * Double(data.height)))
        let offset = (row * data.width + column) * 4
        return (Int(data.bytes[offset]), Int(data.bytes[offset + 1]), Int(data.bytes[offset + 2]))
    }
}
