import Foundation

/// Các đám điểm ảnh liền nhau (kể cả chạm chéo), lưu bằng những đoạn ngang nên nhẹ hơn nhiều
/// so với đánh số từng điểm ảnh.
struct Blobs {
    struct Run {
        /// Vị trí trên cả trang (hàng × bề rộng + cột); không gồm `end`.
        let start: Int
        let end: Int
        fileprivate(set) var blob: Int
    }

    let runs: [Run]
    let count: Int

    init(width: Int, height: Int, contains: (Int) -> Bool) {
        var runs: [Run] = []
        var parents: [Int] = []
        func root(_ label: Int) -> Int {
            var label = label
            while parents[label] != label {
                parents[label] = parents[parents[label]]
                label = parents[label]
            }
            return label
        }

        var above = 0..<0
        for y in 0..<height {
            let lineStart = y * width, lineEnd = lineStart + width
            let firstRun = runs.count
            var candidate = above.lowerBound
            var index = lineStart
            while index < lineEnd {
                guard contains(index) else {
                    index += 1
                    continue
                }
                let start = index
                while index < lineEnd, contains(index) { index += 1 }

                // Nối với các đoạn của hàng trên mà đoạn này chạm tới.
                var label = -1
                while candidate < above.upperBound, runs[candidate].end + width < start { candidate += 1 }
                var touching = candidate
                while touching < above.upperBound, runs[touching].start + width <= index {
                    let other = root(runs[touching].blob)
                    if label < 0 {
                        label = other
                    } else if other != label {
                        let smaller = min(label, other)
                        parents[max(label, other)] = smaller
                        label = smaller
                    }
                    touching += 1
                }
                if label < 0 {
                    label = parents.count
                    parents.append(label)
                }
                runs.append(Run(start: start, end: index, blob: label))
            }
            above = firstRun..<runs.count
        }

        // Đánh số lại liên tục từ 0.
        var numbers = [Int](repeating: -1, count: parents.count)
        var count = 0
        for index in runs.indices {
            let label = root(runs[index].blob)
            if numbers[label] < 0 {
                numbers[label] = count
                count += 1
            }
            runs[index].blob = numbers[label]
        }
        self.runs = runs
        self.count = count
    }
}

/// Một giá trị cho mỗi điểm ảnh. Nhiều luồng ghi cùng lúc được, miễn là mỗi luồng ghi một dải riêng.
final class Plane<Value> {
    private let values: UnsafeMutablePointer<Value>
    let count: Int

    init(_ count: Int, _ initial: Value) {
        self.count = count
        values = .allocate(capacity: count)
        values.initialize(repeating: initial, count: count)
    }

    deinit {
        values.deinitialize(count: count)
        values.deallocate()
    }

    subscript(index: Int) -> Value {
        @inline(__always) get { values[index] }
        @inline(__always) set { values[index] = newValue }
    }

    var array: [Value] { Array(UnsafeBufferPointer(start: values, count: count)) }
}

/// Tổng trong cửa sổ vuông quanh từng điểm, và chia trang thành dải để xử lý song song.
enum Windows {
    static func forEachStrip(_ height: Int, _ body: (_ rows: Range<Int>) -> Void) {
        let size = 128
        DispatchQueue.concurrentPerform(iterations: (height + size - 1) / size) { strip in
            body(strip * size..<min(height, (strip + 1) * size))
        }
    }

    /// Tổng cho các điểm thuộc `rows`; phần tử đầu ứng với cột 0 của hàng `rows.lowerBound`.
    /// `value` nhận vị trí điểm ảnh trên cả trang.
    static func sums(
        _ rows: Range<Int>, width: Int, height: Int, radius: Int, value: (Int) -> Int32
    ) -> [Int32] {
        sums(rows, width: width, height: height, across: radius, down: radius, value: value)
    }

    /// Như trên với cửa sổ chữ nhật: `across` điểm mỗi bên trái phải, `down` điểm mỗi phía trên dưới.
    static func sums(
        _ rows: Range<Int>, width: Int, height: Int, across reach: Int, down radius: Int, value: (Int) -> Int32
    ) -> [Int32] {
        let top = max(0, rows.lowerBound - radius)
        let bottom = min(height, rows.upperBound + radius)
        var across = [Int32](repeating: 0, count: (bottom - top) * width)
        across.withUnsafeMutableBufferPointer { across in
            var line = [Int32](repeating: 0, count: width)
            for y in top..<bottom {
                for x in 0..<width { line[x] = value(y * width + x) }
                let target = (y - top) * width
                var sum: Int32 = 0
                for x in 0..<min(reach, width) { sum += line[x] }
                for x in 0..<width {
                    if x + reach < width { sum += line[x + reach] }
                    if x > reach { sum -= line[x - reach - 1] }
                    across[target + x] = sum
                }
            }
        }

        // Cộng dồn cả hàng một lúc để đọc bộ nhớ tuần tự.
        var result = [Int32](repeating: 0, count: rows.count * width)
        var column = [Int32](repeating: 0, count: width)
        across.withUnsafeBufferPointer { across in
            result.withUnsafeMutableBufferPointer { result in
                for y in top..<min(bottom, rows.lowerBound + radius) {
                    let line = (y - top) * width
                    for x in 0..<width { column[x] += across[line + x] }
                }
                for y in rows {
                    if y + radius < bottom {
                        let entering = (y + radius - top) * width
                        for x in 0..<width { column[x] += across[entering + x] }
                    }
                    if y - radius - 1 >= top {
                        let leaving = (y - radius - 1 - top) * width
                        for x in 0..<width { column[x] -= across[leaving + x] }
                    }
                    let line = (y - rows.lowerBound) * width
                    for x in 0..<width { result[line + x] = column[x] }
                }
            }
        }
        return result
    }
}
