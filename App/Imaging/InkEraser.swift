import Foundation

/// Xoá nét bút màu mà vẫn giữ chữ in đen, kể cả chỗ hai thứ đè lên nhau.
///
/// Mực màu chỉ hút một phần ánh sáng: nhìn qua kênh xanh dương, nét bút xanh khá sáng còn chữ in
/// thì vẫn đen. Nhờ vậy có thể "nhìn xuyên" lớp mực để giữ lại nét in bên dưới.
/// Bút đen và bút chì cùng màu với chữ in nên không nhận ra được bằng cách này.
enum InkEraser {
    /// - Parameter absorbed: 3 byte mỗi điểm ảnh (R, G, B), 0 là giấy trắng, 255 là đen.
    /// - Returns: 1 byte mỗi điểm ảnh: 0 là giữ nguyên, 1...255 là độ sáng mới (255 là giấy trắng).
    static func replacements(absorbed: [UInt8], width: Int, height: Int, colors: Set<InkColor>) -> [UInt8] {
        var result = [UInt8](repeating: 0, count: width * height)
        guard !colors.isEmpty, width > 0, height > 0, absorbed.count == width * height * 3 else { return result }

        // Các bán kính tính theo ảnh có cạnh dài 3000 điểm.
        let scale = Float(max(width, height)) / 3000
        let page = Page(
            width: width,
            height: height,
            grow: max(2, Int((4 * scale).rounded())),
            window: max(2, Int((4 * scale).rounded())),
            level: max(4, Int((12 * scale).rounded())),
            blue: colors.contains(.blue),
            red: colors.contains(.red),
            green: colors.contains(.green)
        )
        let rowsPerStrip = 128
        let strips = (height + rowsPerStrip - 1) / rowsPerStrip
        absorbed.withUnsafeBufferPointer { source in
            result.withUnsafeMutableBufferPointer { target in
                let input = source.baseAddress!
                let output = target.baseAddress!
                DispatchQueue.concurrentPerform(iterations: strips) { strip in
                    let first = strip * rowsPerStrip
                    erase(input, output, page, rows: first..<min(height, first + rowsPerStrip))
                }
            }
        }
        return result
    }

    private struct Page {
        let width: Int
        let height: Int
        /// Khoảng cách từ lõi nét bút ra tới viền mờ của nó.
        let grow: Int
        /// Vùng xét màu chung quanh, để viền màu mảnh do ống kính quanh chữ đen tự triệt tiêu.
        let window: Int
        /// Vùng ước lượng độ sáng của mực.
        let level: Int
        let blue: Bool
        let red: Bool
        let green: Bool

        func wants(_ color: InkColor?) -> Bool {
            switch color {
            case .blue: return blue
            case .red: return red
            case .green: return green
            case nil: return false
            }
        }
    }

    // Các ngưỡng dưới đây chọn bằng cách đo trên ảnh mô phỏng có bóng, nhiễu và nén JPEG.
    private static let coreSaturation: Float = 0.15
    private static let vividSaturation: Float = 0.4
    private static let surroundingSaturation: Float = 0.14
    private static let edgeSaturation: Float = 0.05
    private static let coreDarkness: Int32 = 31
    private static let lightPixel: Int32 = 115

    /// Xử lý một dải ngang. Dải được nới thêm hai phía để kết quả không phụ thuộc cách chia dải.
    private static func erase(
        _ absorbed: UnsafePointer<UInt8>,
        _ output: UnsafeMutablePointer<UInt8>,
        _ page: Page,
        rows: Range<Int>
    ) {
        let width = page.width
        let margin = page.level + page.window + 1
        let top = max(0, rows.lowerBound - margin)
        let height = min(page.height, rows.upperBound + margin) - top
        let count = width * height
        let pixels = absorbed + top * width * 3

        var red = [Int32](repeating: 0, count: count)
        var green = red
        var blue = red
        for index in 0..<count {
            red[index] = Int32(pixels[index * 3])
            green[index] = Int32(pixels[index * 3 + 1])
            blue[index] = Int32(pixels[index * 3 + 2])
        }
        let nearRed = boxSum(red, width, height, radius: 1)
        let nearGreen = boxSum(green, width, height, radius: 1)
        let nearBlue = boxSum(blue, width, height, radius: 1)
        red = boxSum(red, width, height, radius: page.window)
        green = boxSum(green, width, height, radius: page.window)
        blue = boxSum(blue, width, height, radius: page.window)

        // 1. Điểm có màu mực rõ rệt, và cả vùng chung quanh cũng ngả màu đó.
        var colored = [Int32](repeating: 0, count: count)
        for index in 0..<count {
            let r = nearRed[index], g = nearGreen[index], b = nearBlue[index]
            guard max(r, max(g, b)) >= coreDarkness * 9 else { continue }
            let color = inkColor(r, g, b)
            guard page.wants(color) else { continue }
            let needed = color == .blue ? coreSaturation : vividSaturation
            guard
                saturation(r, g, b) > needed,
                saturation(red[index], green[index], blue[index]) > surroundingSaturation,
                page.wants(inkColor(red[index], green[index], blue[index]))
            else { continue }
            colored[index] = 1
        }

        // 2. Lõi nét bút: điểm màu đứng thành đám, không phải nhiễu hay viền mảnh.
        let neighbours = boxSum(colored, width, height, radius: 1)
        var core = [Int32](repeating: 0, count: count)
        var weights = core
        var brightness = core
        for index in 0..<count where colored[index] == 1 && neighbours[index] >= 5 {
            let r = Int32(pixels[index * 3]), g = Int32(pixels[index * 3 + 1]), b = Int32(pixels[index * 3 + 2])
            let darkness = max(r, max(g, b))
            // Điểm đậm có trọng số lớn hơn, để viền nhạt không làm lệch độ sáng của mực.
            let weight = (darkness * darkness) >> 8
            core[index] = 1
            weights[index] = weight
            brightness[index] = weight * (255 - min(r, min(g, b)))
        }
        core = boxSum(core, width, height, radius: page.grow)
        weights = boxSum(weights, width, height, radius: page.level)
        brightness = boxSum(brightness, width, height, radius: page.level)

        // 3. Chia độ sáng từng điểm cho độ sáng của mực: gần 1 là chỉ có mực, thấp hẳn là có nét in bên dưới.
        for y in rows {
            for x in 0..<width {
                let index = (y - top) * width + x
                guard core[index] > 0 else { continue }
                let r = Int32(pixels[index * 3]), g = Int32(pixels[index * 3 + 1]), b = Int32(pixels[index * 3 + 2])
                let isInk = saturation(nearRed[index], nearGreen[index], nearBlue[index]) > edgeSaturation
                    && page.wants(inkColor(nearRed[index], nearGreen[index], nearBlue[index]))
                guard isInk || max(r, max(g, b)) <= lightPixel else { continue }

                let ink = weights[index] > 0 ? Float(brightness[index]) / Float(weights[index]) : 255
                let value = Float(255 - min(r, min(g, b))) / max(38, ink)
                let clear = min(1, max(0, (value - 0.55) / 0.2))
                let brightened = min(1, value + (1 - value) * clear)
                output[y * width + x] = UInt8(1 + brightened * 254)
            }
        }
    }

    // MARK: - Màu mực

    /// Độ đậm màu tính trên lượng ánh sáng bị hút nên không phụ thuộc nét dày hay mảnh.
    @inline(__always)
    private static func saturation(_ red: Int32, _ green: Int32, _ blue: Int32) -> Float {
        let high = max(red, max(green, blue))
        guard high > 0 else { return 0 }
        return Float(high - min(red, min(green, blue))) / Float(high)
    }

    /// Màu mực suy từ lượng ánh sáng bị hút ở ba kênh; `nil` nếu là màu xám hoặc vàng.
    @inline(__always)
    private static func inkColor(_ red: Int32, _ green: Int32, _ blue: Int32) -> InkColor? {
        let low = min(red, min(green, blue))
        let range = Float(max(red, max(green, blue)) - low)
        guard range > 0 else { return nil }
        var hue: Float
        if low == red {
            hue = Float(blue - green) / range
        } else if low == green {
            hue = Float(red - blue) / range + 2
        } else {
            hue = Float(green - red) / range + 4
        }
        hue *= 60
        if hue < 0 { hue += 360 }
        switch hue {
        case 70..<170: return .green
        case 170..<300: return .blue
        case 300...: return .red
        case ..<50: return .red
        default: return nil
        }
    }

    // MARK: - Tổng trong cửa sổ vuông

    private static func boxSum(_ values: [Int32], _ width: Int, _ height: Int, radius: Int) -> [Int32] {
        let count = width * height
        var rows = [Int32](repeating: 0, count: count)
        var result = rows
        values.withUnsafeBufferPointer { input in
            rows.withUnsafeMutableBufferPointer { output in
                for y in 0..<height {
                    let line = y * width
                    var sum: Int32 = 0
                    for x in 0..<min(radius, width) { sum += input[line + x] }
                    for x in 0..<width {
                        if x + radius < width { sum += input[line + x + radius] }
                        if x > radius { sum -= input[line + x - radius - 1] }
                        output[line + x] = sum
                    }
                }
            }
        }
        // Cộng dồn cả hàng một lúc để đọc bộ nhớ tuần tự.
        var sums = [Int32](repeating: 0, count: width)
        rows.withUnsafeBufferPointer { input in
            result.withUnsafeMutableBufferPointer { output in
                sums.withUnsafeMutableBufferPointer { sum in
                    for y in 0..<min(radius, height) {
                        for x in 0..<width { sum[x] += input[y * width + x] }
                    }
                    for y in 0..<height {
                        if y + radius < height {
                            let entering = (y + radius) * width
                            for x in 0..<width { sum[x] += input[entering + x] }
                        }
                        if y > radius {
                            let leaving = (y - radius - 1) * width
                            for x in 0..<width { sum[x] -= input[leaving + x] }
                        }
                        let line = y * width
                        for x in 0..<width { output[line + x] = sum[x] }
                    }
                }
            }
        }
        return result
    }
}
