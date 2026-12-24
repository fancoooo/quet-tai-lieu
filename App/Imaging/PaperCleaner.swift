import Foundation

/// Khử bóng và làm trắng nền giấy.
///
/// Ý tưởng: ước lượng màu của tờ giấy trống tại từng vùng (đã gồm cả bóng đổ), rồi chia ảnh cho
/// lớp nền đó. Phần giấy trở thành trắng đều, còn mực và con dấu giữ được màu.
enum PaperCleaner {
    enum Output {
        case color, grayscale, blackWhite
    }

    /// Xử lý tại chỗ. `pixels` có 4 byte mỗi điểm ảnh, thứ tự R, G, B, X.
    static func process(
        pixels: UnsafeMutablePointer<UInt8>,
        width: Int,
        height: Int,
        bytesPerRow: Int,
        output: Output
    ) {
        guard width > 0, height > 0 else { return }
        let grid = estimateBackground(pixels: pixels, width: width, height: height, bytesPerRow: bytesPerRow)
        let tone = output == .blackWhite
            ? toneCurve(black: 0.58, white: 0.76, gamma: 1)
            : toneCurve(black: 0.10, white: 0.88, gamma: 1.15)

        // Vị trí nội suy theo chiều ngang giống nhau ở mọi hàng nên chỉ tính một lần.
        let samples = (0..<width).map { grid.sample($0, count: grid.columns) }
        let leftColumn = samples.map { $0.low * 3 }
        let rightColumn = samples.map { $0.high * 3 }
        let columnWeight = samples.map { $0.weight }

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

                let row = pixels + y * bytesPerRow
                for x in 0..<width {
                    let pixel = row + x * 4
                    let left = leftColumn[x]
                    let right = rightColumn[x]
                    let weight = columnWeight[x]
                    let red = Float(pixel[0]) / (line[left] * (1 - weight) + line[right] * weight)
                    let green = Float(pixel[1]) / (line[left + 1] * (1 - weight) + line[right + 1] * weight)
                    let blue = Float(pixel[2]) / (line[left + 2] * (1 - weight) + line[right + 2] * weight)

                    if output == .color {
                        pixel[0] = tone[toneIndex(red)]
                        pixel[1] = tone[toneIndex(green)]
                        pixel[2] = tone[toneIndex(blue)]
                    } else {
                        let value = tone[toneIndex(0.299 * red + 0.587 * green + 0.114 * blue)]
                        pixel[0] = value
                        pixel[1] = value
                        pixel[2] = value
                    }
                }
            }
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
        let padding = radius * 2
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
        padded = slide(padded, columns: paddedColumns, rows: paddedRows, radius: radius, pick: max)
        padded = slide(padded, columns: paddedColumns, rows: paddedRows, radius: radius, pick: min)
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
