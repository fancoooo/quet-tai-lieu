import Foundation

/// Khử bóng và làm trắng nền giấy.
///
/// Ý tưởng: ước lượng màu của tờ giấy trống tại từng vùng (đã gồm cả bóng đổ), rồi chia ảnh cho
/// lớp nền đó. Phần giấy trở thành trắng đều, còn mực và con dấu giữ được màu.
enum PaperCleaner {
    enum Output {
        /// `untouched` chỉ xoá nét bút, phần còn lại của ảnh giữ nguyên.
        case color, grayscale, blackWhite, untouched
    }

    /// Những gì cần xoá khỏi trang.
    struct Erasing {
        /// Giá trị trong `brush`: tô để xoá, và tô để giữ lại.
        static let erased: UInt8 = 255
        static let kept: UInt8 = 128

        var colors: Set<InkColor>
        /// Một byte mỗi điểm ảnh; `nil` nếu không tô tay.
        var brush: [UInt8]?
    }

    /// Xử lý tại chỗ. `pixels` có 4 byte mỗi điểm ảnh, thứ tự R, G, B, X.
    static func process(
        pixels: UnsafeMutablePointer<UInt8>,
        width: Int,
        height: Int,
        bytesPerRow: Int,
        output: Output,
        erasing: Erasing? = nil
    ) {
        guard width > 0, height > 0 else { return }
        let paper = Paper(
            grid: estimateBackground(pixels: pixels, width: width, height: height, bytesPerRow: bytesPerRow),
            width: width
        )
        // 0 là giữ nguyên, 1...255 là độ sáng mới so với giấy trắng.
        let replacements = erasing.map {
            findErased($0, pixels: pixels, width: width, height: height, bytesPerRow: bytesPerRow, paper: paper)
        }
        let tone = output == .blackWhite
            ? toneCurve(black: 0.58, white: 0.76, gamma: 1)
            : toneCurve(black: 0.10, white: 0.88, gamma: 1.15)

        paper.forEachRow(height: height) { y, line in
            let row = pixels + y * bytesPerRow
            for x in 0..<width {
                let pixel = row + x * 4
                let background = paper.color(line, x)
                var red = Float(pixel[0]) / background.red
                var green = Float(pixel[1]) / background.green
                var blue = Float(pixel[2]) / background.blue
                let replacement = replacements?[y * width + x] ?? 0
                if replacement > 0 {
                    red = Float(replacement - 1) / 254
                    green = red
                    blue = red
                }

                switch output {
                case .untouched:
                    guard replacement > 0 else { continue }
                    pixel[0] = UInt8(min(255, red * background.red))
                    pixel[1] = UInt8(min(255, green * background.green))
                    pixel[2] = UInt8(min(255, blue * background.blue))
                case .color:
                    pixel[0] = tone[toneIndex(red)]
                    pixel[1] = tone[toneIndex(green)]
                    pixel[2] = tone[toneIndex(blue)]
                case .grayscale, .blackWhite:
                    let value = tone[toneIndex(0.299 * red + 0.587 * green + 0.114 * blue)]
                    pixel[0] = value
                    pixel[1] = value
                    pixel[2] = value
                }
            }
        }
    }

    /// Gộp phần mực tự nhận ra với phần người dùng tô tay.
    private static func findErased(
        _ erasing: Erasing,
        pixels: UnsafeMutablePointer<UInt8>,
        width: Int,
        height: Int,
        bytesPerRow: Int,
        paper: Paper
    ) -> [UInt8] {
        var result: [UInt8]
        if erasing.colors.isEmpty {
            result = [UInt8](repeating: 0, count: width * height)
        } else {
            var absorbed = [UInt8](repeating: 0, count: width * height * 3)
            absorbed.withUnsafeMutableBufferPointer { buffer in
                let target = buffer.baseAddress!
                paper.forEachRow(height: height) { y, line in
                    let row = pixels + y * bytesPerRow
                    for x in 0..<width {
                        let pixel = row + x * 4
                        let background = paper.color(line, x)
                        let place = target + (y * width + x) * 3
                        place[0] = UInt8(max(0, 1 - Float(pixel[0]) / background.red) * 255)
                        place[1] = UInt8(max(0, 1 - Float(pixel[1]) / background.green) * 255)
                        place[2] = UInt8(max(0, 1 - Float(pixel[2]) / background.blue) * 255)
                    }
                }
            }
            result = InkEraser.replacements(
                absorbed: absorbed, width: width, height: height, colors: erasing.colors
            )
            if erasing.colors.contains(.black) {
                eraseByShape(&result, absorbed: absorbed, width: width, height: height)
            }
        }
        if let brush = erasing.brush, brush.count == result.count {
            for index in result.indices where brush[index] > 0 {
                result[index] = brush[index] == Erasing.erased ? 255 : 0
            }
        }
        return result
    }

    /// Xoá nét viết tay cùng màu chữ in, xét trên phần còn lại sau khi đã xoá mực màu.
    private static func eraseByShape(_ result: inout [UInt8], absorbed: [UInt8], width: Int, height: Int) {
        let darkness = result.indices.map { index -> UInt8 in
            if result[index] > 0 { return 255 - result[index] }
            let red = Int(absorbed[index * 3]), green = Int(absorbed[index * 3 + 1]), blue = Int(absorbed[index * 3 + 2])
            return UInt8((red * 299 + green * 587 + blue * 114) / 1000)
        }
        guard let isHandwritten = HandwritingFinder.find(darkness: darkness, width: width, height: height) else {
            return
        }
        for index in result.indices where isHandwritten[index] { result[index] = 255 }
    }

    /// Màu giấy trống tại từng điểm ảnh, nội suy từ lưới nền.
    private struct Paper {
        private let grid: Grid
        private let left: [Int]
        private let right: [Int]
        private let weight: [Float]

        init(grid: Grid, width: Int) {
            self.grid = grid
            // Vị trí nội suy theo chiều ngang giống nhau ở mọi hàng nên chỉ tính một lần.
            let samples = (0..<width).map { grid.sample($0, count: grid.columns) }
            left = samples.map { $0.low * 3 }
            right = samples.map { $0.high * 3 }
            weight = samples.map { $0.weight }
        }

        /// Duyệt song song các hàng; `line` là nền của hàng đó, dùng với `color`.
        func forEachRow(height: Int, _ body: (_ y: Int, _ line: [Float]) -> Void) {
            let rowsPerStrip = 64
            let strips = (height + rowsPerStrip - 1) / rowsPerStrip
            DispatchQueue.concurrentPerform(iterations: strips) { strip in
                var line = [Float](repeating: 0, count: grid.columns * 3)
                for y in (strip * rowsPerStrip)..<min(height, (strip + 1) * rowsPerStrip) {
                    let sample = grid.sample(y, count: grid.rows)
                    let top = sample.low * grid.columns * 3
                    let bottom = sample.high * grid.columns * 3
                    for index in 0..<line.count {
                        line[index] = grid.values[top + index] * (1 - sample.weight)
                            + grid.values[bottom + index] * sample.weight
                    }
                    body(y, line)
                }
            }
        }

        @inline(__always)
        func color(_ line: [Float], _ x: Int) -> (red: Float, green: Float, blue: Float) {
            let left = self.left[x], right = self.right[x], weight = self.weight[x]
            return (
                line[left] * (1 - weight) + line[right] * weight,
                line[left + 1] * (1 - weight) + line[right + 1] * weight,
                line[left + 2] * (1 - weight) + line[right + 2] * weight
            )
        }
    }

    // MARK: - Đường cong sáng tối

    private static let toneSteps = 1024

    private static func toneIndex(_ value: Float) -> Int {
        Int(min(1, max(0, value)) * Float(toneSteps))
    }

    private static func toneCurve(black: Float, white: Float, gamma: Float) -> [UInt8] {
        (0...toneSteps).map { step in
            let value = Float(step) / Float(toneSteps)
            let stretched = min(1, max(0, (value - black) / (white - black)))
            return UInt8(powf(stretched, gamma) * 255)
        }
    }

    // MARK: - Ước lượng nền giấy

    private struct Grid {
        var values: [Float]
        let columns: Int
        let rows: Int
        let cell: Int

        /// Hai ô lưới kề nhau và trọng số nội suy cho một toạ độ điểm ảnh.
        func sample(_ position: Int, count: Int) -> (low: Int, high: Int, weight: Float) {
            let exact = min(Float(count - 1), max(0, (Float(position) + 0.5) / Float(cell) - 0.5))
            let low = Int(exact)
            return (low, min(count - 1, low + 1), exact - Float(low))
        }
    }

    private static func estimateBackground(
        pixels: UnsafeMutablePointer<UInt8>,
        width: Int,
        height: Int,
        bytesPerRow: Int
    ) -> Grid {
        let cell = max(8, Int((Float(max(width, height)) / 128).rounded()))
        let columns = (width + cell - 1) / cell
        let rows = (height + cell - 1) / cell
        var values = [Float](repeating: 0, count: columns * rows * 3)
        var histogram = [Int](repeating: 0, count: 256 * 3)

        // Trong mỗi ô, lấy mức sáng cao (bỏ qua nét chữ) làm màu giấy.
        for row in 0..<rows {
            for column in 0..<columns {
                for index in histogram.indices { histogram[index] = 0 }
                var count = 0
                for y in stride(from: row * cell, to: min(height, (row + 1) * cell), by: 2) {
                    let line = pixels + y * bytesPerRow
                    for x in stride(from: column * cell, to: min(width, (column + 1) * cell), by: 2) {
                        let pixel = line + x * 4
                        histogram[Int(pixel[0])] += 1
                        histogram[256 + Int(pixel[1])] += 1
                        histogram[512 + Int(pixel[2])] += 1
                        count += 1
                    }
                }
                for channel in 0..<3 {
                    var remaining = max(1, count * 15 / 100)
                    var level = 255
                    while level > 0 {
                        remaining -= histogram[channel * 256 + level]
                        if remaining <= 0 { break }
                        level -= 1
                    }
                    values[(row * columns + column) * 3 + channel] = Float(level)
                }
            }
        }

        // Phép đóng (giãn rồi co) lấp chữ đậm, con dấu nhưng giữ nguyên ranh giới của bóng.
        // Lưới được nới rộng trước để vùng sát mép giấy cũng được xử lý đúng.
        let radius = 3
        // Cửa sổ rộng để nhận ra hình in tô đậm lớn hơn cửa sổ trên.
        let wideRadius = 10
        let padding = wideRadius * 2
        let paddedColumns = columns + padding * 2
        let paddedRows = rows + padding * 2
        var padded = [Float](repeating: 0, count: paddedColumns * paddedRows * 3)
        for row in 0..<paddedRows {
            let sourceRow = min(rows - 1, max(0, row - padding))
            for column in 0..<paddedColumns {
                let sourceColumn = min(columns - 1, max(0, column - padding))
                for channel in 0..<3 {
                    padded[(row * paddedColumns + column) * 3 + channel]
                        = values[(sourceRow * columns + sourceColumn) * 3 + channel]
                }
            }
        }
        func close(_ radius: Int) -> [Float] {
            let grown = slide(padded, columns: paddedColumns, rows: paddedRows, radius: radius, pick: max)
            return slide(grown, columns: paddedColumns, rows: paddedRows, radius: radius, pick: min)
        }
        let wide = close(wideRadius)
        padded = close(radius)
        // Bóng đổ hiếm khi tối hơn hẳn giấy chung quanh; tối hẳn là hình tô đậm, nền lấy theo chung quanh.
        for index in stride(from: 0, to: padded.count, by: 3) {
            let here = padded[index] + padded[index + 1] + padded[index + 2]
            let around = wide[index] + wide[index + 1] + wide[index + 2]
            guard here < 0.6 * around else { continue }
            for channel in 0..<3 { padded[index + channel] = wide[index + channel] }
        }
        for row in 0..<rows {
            for column in 0..<columns {
                for channel in 0..<3 {
                    values[(row * columns + column) * 3 + channel]
                        = padded[((row + padding) * paddedColumns + column + padding) * 3 + channel]
                }
            }
        }

        // Không cho nền tối quá mức, để mảng đen lớn không bị đẩy thành trắng.
        for channel in 0..<3 {
            let sorted = stride(from: channel, to: values.count, by: 3).map { values[$0] }.sorted()
            let floor = max(1, sorted[(sorted.count - 1) * 9 / 10] * 0.25)
            for index in stride(from: channel, to: values.count, by: 3) {
                values[index] = max(values[index], floor)
            }
        }

        // Làm mượt nhẹ để không lộ ranh giới giữa các ô.
        var smooth = values
        for row in 0..<rows {
            for column in 0..<columns {
                for channel in 0..<3 {
                    var sum: Float = 0
                    var count: Float = 0
                    for nearRow in max(0, row - 1)...min(rows - 1, row + 1) {
                        for nearColumn in max(0, column - 1)...min(columns - 1, column + 1) {
                            sum += values[(nearRow * columns + nearColumn) * 3 + channel]
                            count += 1
                        }
                    }
                    smooth[(row * columns + column) * 3 + channel] = sum / count
                }
            }
        }
        return Grid(values: smooth, columns: columns, rows: rows, cell: cell)
    }

    /// Lọc lớn nhất/nhỏ nhất theo cửa sổ vuông, làm lần lượt theo hàng rồi theo cột.
    private static func slide(
        _ input: [Float],
        columns: Int,
        rows: Int,
        radius: Int,
        pick: (Float, Float) -> Float
    ) -> [Float] {
        var horizontal = input
        for row in 0..<rows {
            for column in 0..<columns {
                for channel in 0..<3 {
                    var value = input[(row * columns + column) * 3 + channel]
                    for near in max(0, column - radius)...min(columns - 1, column + radius) {
                        value = pick(value, input[(row * columns + near) * 3 + channel])
                    }
                    horizontal[(row * columns + column) * 3 + channel] = value
                }
            }
        }
        var result = horizontal
        for row in 0..<rows {
            for column in 0..<columns {
                for channel in 0..<3 {
                    var value = horizontal[(row * columns + column) * 3 + channel]
                    for near in max(0, row - radius)...min(rows - 1, row + radius) {
                        value = pick(value, horizontal[(near * columns + column) * 3 + channel])
                    }
                    result[(row * columns + column) * 3 + channel] = value
                }
            }
        }
        return result
    }
}
