import Accelerate
import Foundation

/// Tìm chữ viết tay cùng màu với chữ in (bút đen, bút chì) bằng hình dáng nét.
///
/// Mạng nơ-ron chấm từng điểm mực, rồi các điểm trong một chữ và các chữ trong một từ bỏ phiếu chung,
/// vì riêng một nét ngắn thì khó phân biệt. Vẫn có thể nhầm nên người dùng luôn xem trước và lấy lại được.
enum HandwritingFinder {
    // Kích thước tính theo trang có cạnh dài 2000 điểm, cỡ mà mạng đã học.

    private static let side = 2000
    /// Độ tối (0...255) từ mức này trở lên mới là mực.
    private static let inkDarkness: UInt8 = 51
    /// Trong mỗi ô vuông cạnh này chỉ chấm điểm tối nhất.
    private static let step = 5
    /// Lớn hơn mức này là khung, hình vẽ hoặc chữ dính vòng khoanh, phải xét từng khúc.
    private static let glyphSize = 70
    private static let strokeReach = 9
    private static let wordReach = (across: 60, down: 14)
    /// Sức kéo của các chữ bên cạnh lên một chữ.
    private static let wordPull: Float = 1
    private static let rounds = 2
    /// Điểm từ mức này trở lên là nét viết tay; dưới 0 một chút để bắt cả nét còn phân vân.
    private static let threshold: Float = -0.3
    /// Khoảng cách từ nét ra tới viền mờ của nó.
    private static let edge = 3

    /// - Parameter darkness: 1 byte mỗi điểm ảnh, 0 là giấy trắng, 255 là đen.
    /// - Returns: những điểm ảnh thuộc nét viết tay; `nil` nếu không chạy được.
    static func find(darkness: [UInt8], width: Int, height: Int) -> [Bool]? {
        guard let network = HandwritingNetwork.shared, width > 0, height > 0, darkness.count == width * height else {
            return nil
        }
        let ratio = Double(side) / Double(max(width, height))
        let smallWidth = max(1, Int((Double(width) * ratio).rounded()))
        let smallHeight = max(1, Int((Double(height) * ratio).rounded()))
        guard let small = resize(darkness, width, height, to: smallWidth, smallHeight) else { return nil }

        let scores = score(small, smallWidth, smallHeight, with: network)
        let erased = decide(small, scores, smallWidth, smallHeight)

        let result = Plane<Bool>(width * height, false)
        let columns = (0..<width).map { min(smallWidth - 1, $0 * smallWidth / width) }
        Windows.forEachStrip(height) { rows in
            for y in rows {
                let line = min(smallHeight - 1, y * smallHeight / height) * smallWidth
                for x in 0..<width where erased[line + columns[x]] { result[y * width + x] = true }
            }
        }
        return result.array
    }

    private static func resize(
        _ source: [UInt8], _ width: Int, _ height: Int, to newWidth: Int, _ newHeight: Int
    ) -> [UInt8]? {
        if width == newWidth, height == newHeight { return source }
        var source = source
        var target = [UInt8](repeating: 0, count: newWidth * newHeight)
        let error = source.withUnsafeMutableBytes { source in
            target.withUnsafeMutableBytes { target in
                var input = vImage_Buffer(
                    data: source.baseAddress, height: vImagePixelCount(height),
                    width: vImagePixelCount(width), rowBytes: width
                )
                var output = vImage_Buffer(
                    data: target.baseAddress, height: vImagePixelCount(newHeight),
                    width: vImagePixelCount(newWidth), rowBytes: newWidth
                )
                return vImageScale_Planar8(&input, &output, nil, vImage_Flags(kvImageNoFlags))
            }
        }
        return error == kvImageNoError ? target : nil
    }

    // MARK: - Chấm điểm

    private struct Scores {
        /// Điểm nhân 64, giới hạn trong ±5; chỉ có nghĩa ở nơi đã chấm.
        let values: Plane<Int16>
        let isScored: Plane<Bool>
    }

    private static func score(
        _ darkness: [UInt8], _ width: Int, _ height: Int, with network: HandwritingNetwork
    ) -> Scores {
        // Ảnh mờ 3×3 để lấy bối cảnh thu nhỏ ba lần mà không bị răng cưa.
        let blurred = Plane<UInt8>(width * height, 0)
        Windows.forEachStrip(height) { rows in
            let sums = Windows.sums(rows, width: width, height: height, radius: 1) { Int32(darkness[$0]) }
            for offset in sums.indices { blurred[rows.lowerBound * width + offset] = UInt8(sums[offset] / 9) }
        }

        let scores = Scores(values: Plane(width * height, 0), isScored: Plane(width * height, false))
        let cellRows = (height + step - 1) / step
        // Chia nhỏ để các luồng làm đều việc: mực thường dồn vào một số hàng.
        let chunk = 4
        DispatchQueue.concurrentPerform(iterations: (cellRows + chunk - 1) / chunk) { part in
            let space = HandwritingNetwork.Workspace(network)
            for cellRow in part * chunk..<min(cellRows, (part + 1) * chunk) {
                for left in stride(from: 0, to: width, by: step) {
                    var darkest = inkDarkness, place: (x: Int, y: Int)?
                    for y in cellRow * step..<min(height, (cellRow + 1) * step) {
                        for x in left..<min(width, left + step) where darkness[y * width + x] > darkest {
                            darkest = darkness[y * width + x]
                            place = (x, y)
                        }
                    }
                    guard let place else { continue }
                    look(at: place, darkness, blurred, width, height, into: &space.input)
                    let value = min(5, max(-5, network.score(space)))
                    scores.values[place.y * width + place.x] = Int16(value * 64)
                    scores.isScored[place.y * width + place.x] = true
                }
            }
        }
        return scores
    }

    /// Lấy vùng quanh một điểm ở hai cỡ làm đầu vào cho mạng.
    private static func look(
        at place: (x: Int, y: Int), _ darkness: [UInt8], _ blurred: Plane<UInt8>, _ width: Int, _ height: Int,
        into input: inout [Float]
    ) {
        let side = HandwritingNetwork.side, half = side / 2
        var target = 0
        for row in -half..<half {
            let nearY = place.y + row, farY = place.y + row * 3 + 1
            for column in -half..<half {
                let nearX = place.x + column, farX = place.x + column * 3 + 1
                let isNearInside = nearX >= 0 && nearY >= 0 && nearX < width && nearY < height
                let isFarInside = farX >= 0 && farY >= 0 && farX < width && farY < height
                input[target] = isNearInside ? Float(darkness[nearY * width + nearX]) / 255 : 0
                input[target + 1] = isFarInside ? Float(blurred[farY * width + farX]) / 255 : 0
                target += 2
            }
        }
    }

    // MARK: - Bỏ phiếu

    private static func decide(_ darkness: [UInt8], _ scores: Scores, _ width: Int, _ height: Int) -> Plane<Bool> {
        let count = width * height
        let glyphs = Blobs(width: width, height: height) { darkness[$0] > inkDarkness }

        struct Glyph {
            var size = 0
            var total = 0
            var scored = 0
            var left = Int.max, right = 0, top = Int.max, bottom = 0
            /// Điểm của riêng chữ, và điểm sau khi hỏi các chữ bên cạnh.
            var own: Float = 0
            var verdict: Float = 0

            var average: Float { scored > 0 ? Float(total) / Float(scored) / 64 : 0 }
            /// Lá phiếu gửi cho các chữ bên cạnh, từ -256 (chữ in) tới 256 (viết tay).
            var vote: Int32 { Int32(256 * min(1, max(-1, verdict))) }
        }
        var all = [Glyph](repeating: Glyph(), count: glyphs.count)
        for run in glyphs.runs {
            let y = run.start / width, x = run.start % width
            all[run.blob].size += run.end - run.start
            all[run.blob].left = min(all[run.blob].left, x)
            all[run.blob].right = max(all[run.blob].right, x + run.end - run.start)
            all[run.blob].top = min(all[run.blob].top, y)
            all[run.blob].bottom = max(all[run.blob].bottom, y + 1)
            for index in run.start..<run.end where scores.isScored[index] {
                all[run.blob].total += Int(scores.values[index])
                all[run.blob].scored += 1
            }
        }
        let isLarge = all.map { max($0.right - $0.left, $0.bottom - $0.top) > glyphSize }

        // Điểm trung bình quanh từng điểm mực.
        let local = Plane<Float>(count, .nan)
        Windows.forEachStrip(height) { rows in
            let totals = Windows.sums(rows, width: width, height: height, radius: strokeReach) {
                Int32(scores.values[$0])
            }
            let counts = Windows.sums(rows, width: width, height: height, radius: strokeReach) {
                scores.isScored[$0] ? 1 : 0
            }
            for offset in totals.indices where counts[offset] > 0 {
                local[rows.lowerBound * width + offset] = Float(totals[offset]) / Float(counts[offset]) / 64
            }
        }
        for run in glyphs.runs {
            let average = all[run.blob].average
            for index in run.start..<run.end {
                all[run.blob].own += local[index].isNaN ? average : local[index]
            }
        }
        for index in all.indices {
            all[index].own = 0.6 * all[index].average + 0.4 * all[index].own / Float(max(1, all[index].size))
            all[index].verdict = all[index].own
        }

        // Các chữ trong cùng một từ kéo nhau về một phía.
        let votes = Plane<Int32>(count, 0)
        let isVoting = Plane<Bool>(count, false)
        for run in glyphs.runs where !isLarge[run.blob] {
            for index in run.start..<run.end { isVoting[index] = true }
        }
        for _ in 0..<rounds {
            for run in glyphs.runs where !isLarge[run.blob] {
                let vote = all[run.blob].vote
                for index in run.start..<run.end { votes[index] = vote }
            }
            let voteTotals = Plane<Int32>(count, 0)
            let voteCounts = Plane<Int32>(count, 0)
            Windows.forEachStrip(height) { rows in
                let first = rows.lowerBound * width
                let totals = Windows.sums(
                    rows, width: width, height: height, across: wordReach.across, down: wordReach.down
                ) { votes[$0] }
                let counts = Windows.sums(
                    rows, width: width, height: height, across: wordReach.across, down: wordReach.down
                ) { isVoting[$0] ? 1 : 0 }
                for offset in totals.indices {
                    voteTotals[first + offset] = totals[offset]
                    voteCounts[first + offset] = counts[offset]
                }
            }
            var pulls = [Float](repeating: 0, count: all.count)
            for run in glyphs.runs where !isLarge[run.blob] {
                let own = all[run.blob].vote
                for index in run.start..<run.end {
                    // Bỏ phần phiếu của chính chữ này.
                    let mine = min(voteCounts[index], Int32(all[run.blob].size))
                    let others = voteCounts[index] - mine
                    guard others > 4 else { continue }
                    pulls[run.blob] += Float(voteTotals[index] - own * mine) / Float(others) / 256
                }
            }
            for index in all.indices where !isLarge[index] {
                let pull = min(1, max(-1, pulls[index] / Float(max(1, all[index].size))))
                all[index].verdict = all[index].own + wordPull * pull
            }
        }

        let isHandwritten = Plane<Bool>(count, false)
        for run in glyphs.runs {
            let glyph = all[run.blob]
            for index in run.start..<run.end {
                let value: Float
                if isLarge[run.blob] {
                    value = 0.75 * (local[index].isNaN ? glyph.average : local[index]) + 0.25 * glyph.average
                } else {
                    value = glyph.verdict
                }
                isHandwritten[index] = value > threshold
            }
        }

        // Lan ra viền mờ quanh nét viết tay, trừ chỗ gần chữ in hơn.
        let erased = Plane<Bool>(count, false)
        Windows.forEachStrip(height) { rows in
            let first = rows.lowerBound * width
            let written = Windows.sums(rows, width: width, height: height, radius: edge) { isHandwritten[$0] ? 1 : 0 }
            let printed = Windows.sums(rows, width: width, height: height, radius: edge) {
                darkness[$0] > inkDarkness && !isHandwritten[$0] ? 1 : 0
            }
            for offset in written.indices {
                let index = first + offset
                erased[index] = darkness[index] > inkDarkness
                    ? isHandwritten[index]
                    : written[offset] > printed[offset]
            }
        }
        return erased
    }
}
