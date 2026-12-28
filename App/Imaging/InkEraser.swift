import Foundation

/// Xoá nét bút màu mà vẫn giữ chữ in đen, kể cả chỗ hai thứ đè lên nhau.
///
/// Trên ảnh chụp thật, bút bi xanh chỉ hơi ngả xanh, nét mảnh thì gần như xám. Vì vậy không xét từng
/// điểm ảnh mà xét cả nét liền: nét nào tính chung ngả màu mực hơn chữ in của chính trang đó thì xoá.
///
/// Mực màu chỉ hút một phần ánh sáng: nhìn qua kênh xanh dương, nét bút xanh khá sáng còn chữ in
/// thì vẫn đen. Nhờ vậy có thể "nhìn xuyên" lớp mực để giữ lại nét in bên dưới.
/// Bút đen cùng màu với chữ in nên phải nhận bằng hình dáng, xem `HandwritingFinder`.
enum InkEraser {
    // Các ngưỡng dưới đây chọn bằng cách đo trên ảnh chụp thật và trên trang mô phỏng.
    // Kích thước tính theo ảnh có cạnh dài 3000 điểm.

    /// Độ tối (0...255) từ mức này trở lên mới là nét mực.
    private static let inkDarkness: UInt8 = 36
    /// Điểm ảnh ngả màu ít nhất chừng này mới được gom vào nét.
    private static let pointTint: Float = 0.05
    /// Nét ngả màu yếu (so với ngưỡng của màu đó) chỉ bị xoá khi nằm sát một nét rõ màu.
    private static let weakTint: Float = 0.7
    private static let weakReach: Float = 40
    /// Nét phải có ít nhất chừng này điểm ảnh.
    private static let strokeSize: Float = 30
    /// Vùng tô kín như con dấu, hình vẽ tô đậm thì không phải nét bút.
    private static let solidRadius: Float = 10
    private static let solidShare: Float = 0.8
    /// Độ sáng so với mực: dưới mức đầu là có nét in bên dưới, trên mức sau là chỉ có mực.
    private static let printedBelow: Float = 0.6
    private static let clearAbove: Float = 0.8

    /// Cách nhận một màu mực.
    private struct Pen {
        /// Hai kênh màu bị mực hút, và kênh được mực cho đi qua.
        let absorbed: (Int, Int)
        let passed: Int
        /// Độ ngả màu trung bình tối thiểu của cả nét.
        let tint: Float

        init?(_ color: InkColor) {
            switch color {
            case .blue:
                absorbed = (0, 1)
                passed = 2
                tint = 0.1
            case .red:
                absorbed = (1, 2)
                passed = 0
                tint = 0.2
            case .green:
                absorbed = (0, 2)
                passed = 1
                tint = 0.14
            case .black:
                return nil
            }
        }
    }

    /// - Parameter absorbed: 3 byte mỗi điểm ảnh (R, G, B), 0 là giấy trắng, 255 là đen.
    /// - Returns: 1 byte mỗi điểm ảnh: 0 là giữ nguyên, 1...255 là độ sáng mới (255 là giấy trắng).
    static func replacements(absorbed: [UInt8], width: Int, height: Int, colors: Set<InkColor>) -> [UInt8] {
        let count = width * height
        let pens = colors.compactMap(Pen.init)
        guard !pens.isEmpty, width > 0, height > 0, absorbed.count == count * 3 else {
            return [UInt8](repeating: 0, count: count)
        }
        let scale = Float(max(width, height)) / 3000
        func radius(_ size: Float, atLeast least: Int) -> Int { max(least, Int((size * scale).rounded())) }

        // Lượng ánh sáng bị hút ở kênh tối nhất và kênh sáng nhất.
        let darkness = Plane<UInt8>(count, 0)
        let lightness = Plane<UInt8>(count, 255)
        Windows.forEachStrip(height) { rows in
            for index in rows.lowerBound * width..<rows.upperBound * width {
                let red = absorbed[index * 3], green = absorbed[index * 3 + 1], blue = absorbed[index * 3 + 2]
                darkness[index] = max(red, max(green, blue))
                lightness[index] = 255 - min(red, min(green, blue))
            }
        }

        // Điểm có thể thuộc một nét bút: đủ tối và không nằm trong mảng tô kín.
        let isStroke = Plane<Bool>(count, false)
        let solidRadius = radius(Self.solidRadius, atLeast: 4)
        let solidCount = Float((2 * solidRadius + 1) * (2 * solidRadius + 1)) * solidShare
        Windows.forEachStrip(height) { rows in
            let first = rows.lowerBound * width
            let dark = Windows.sums(rows, width: width, height: height, radius: solidRadius) {
                darkness[$0] > 51 ? 1 : 0
            }
            for offset in dark.indices {
                isStroke[first + offset] = darkness[first + offset] > inkDarkness && Float(dark[offset]) < solidCount
            }
        }

        // 1. Tìm lõi các nét ngả màu.
        let tint = Plane<Int8>(count, -127)
        let core = Plane<Bool>(count, false)
        let strength = Plane<UInt8>(count, 0)
        for pen in pens {
            let own = Plane<Int8>(count, 0)
            measureTint(
                of: pen, absorbed: absorbed, darkness: darkness, width: width, height: height,
                radius: radius(1.4, atLeast: 1), into: own
            )
            let strokes = Blobs(width: width, height: height) {
                isStroke[$0] && Float(own[$0]) > pointTint * 127
            }
            var sizes = [Int](repeating: 0, count: strokes.count)
            var tints = sizes
            var weights = sizes
            for run in strokes.runs {
                sizes[run.blob] += run.end - run.start
                for index in run.start..<run.end {
                    let weight = Int(darkness[index])
                    tints[run.blob] += Int(own[index]) * weight
                    weights[run.blob] += weight
                }
            }
            let average = strokes.indices.map { Float(tints[$0]) / Float(max(1, weights[$0])) / 127 }
            let least = strokeSize * scale * scale
            var accepted = strokes.indices.map { blob -> Bool in
                // Nét càng ngắn càng dễ nhầm nên phải rõ màu hơn.
                let needed = Float(sizes[blob]) < 4 * least ? pen.tint * 1.15 : pen.tint
                return Float(sizes[blob]) >= least && average[blob] >= needed
            }

            let clear = Plane<Bool>(count, false)
            for run in strokes.runs where accepted[run.blob] {
                for index in run.start..<run.end { clear[index] = true }
            }
            let isClose = Plane<Bool>(count, false)
            Windows.forEachStrip(height) { rows in
                let first = rows.lowerBound * width
                let near = Windows.sums(
                    rows, width: width, height: height, radius: radius(weakReach, atLeast: 8)
                ) { clear[$0] ? 1 : 0 }
                for offset in near.indices where near[offset] > 0 { isClose[first + offset] = true }
            }
            for run in strokes.runs where !accepted[run.blob] {
                guard Float(sizes[run.blob]) >= least / 2, average[run.blob] >= pen.tint * weakTint else { continue }
                if (run.start..<run.end).contains(where: { isClose[$0] }) { accepted[run.blob] = true }
            }

            for run in strokes.runs where accepted[run.blob] {
                let level = UInt8(min(255, average[run.blob] * 255))
                for index in run.start..<run.end {
                    core[index] = true
                    strength[index] = level
                }
            }
            for index in 0..<count { tint[index] = max(tint[index], own[index]) }
        }

        // 2. Độ sáng của riêng lớp mực: chỉ tính trên phần sáng của nét, vì phần tối có chữ in bên dưới.
        let isClear = Plane<Bool>(count, false)
        let levelRadius = radius(14, atLeast: 5)
        func weight(_ index: Int) -> Int32 { (Int32(darkness[index]) * Int32(darkness[index])) >> 8 }
        Windows.forEachStrip(height) { rows in
            let first = rows.lowerBound * width
            let weights = Windows.sums(rows, width: width, height: height, radius: levelRadius) {
                core[$0] ? weight($0) : 0
            }
            let lights = Windows.sums(rows, width: width, height: height, radius: levelRadius) {
                core[$0] ? weight($0) * Int32(lightness[$0]) : 0
            }
            for offset in weights.indices where core[first + offset] {
                isClear[first + offset] = Int32(lightness[first + offset]) * weights[offset] >= lights[offset]
            }
        }
        var totalWeight = 0, totalLight = 0
        for index in 0..<count where isClear[index] {
            totalWeight += Int(weight(index))
            totalLight += Int(weight(index)) * Int(lightness[index])
        }
        guard totalWeight > 0 else { return [UInt8](repeating: 0, count: count) }
        let usualLight = 0.95 * Float(totalLight) / Float(totalWeight)

        // 3. Chia độ sáng từng điểm cho độ sáng của mực: gần 1 là chỉ có mực, thấp hẳn là có nét in bên dưới.
        let result = Plane<UInt8>(count, 0)
        let isTouched = Plane<Bool>(count, false)
        Windows.forEachStrip(height) { rows in
            func sums(_ radius: Int, _ value: (Int) -> Int32) -> [Int32] {
                Windows.sums(rows, width: width, height: height, radius: radius, value: value)
            }
            let first = rows.lowerBound * width
            let grow = radius(5, atLeast: 2)
            let near = sums(grow) { core[$0] ? 1 : 0 }
            let strengths = sums(grow) { Int32(strength[$0]) }
            let touching = sums(radius(3, atLeast: 2)) { core[$0] ? 1 : 0 }
            let weights = sums(levelRadius) { isClear[$0] ? weight($0) : 0 }
            let lights = sums(levelRadius) { isClear[$0] ? weight($0) * Int32(lightness[$0]) : 0 }
            for offset in near.indices {
                let index = first + offset
                isTouched[index] = touching[offset] > 0
                guard near[offset] > 0 else { continue }
                // Chữ in nằm sát nét bút: tối mà không ngả màu.
                let nearTint = Float(strengths[offset]) / Float(near[offset]) / 255
                if !core[index], darkness[index] > 89, Float(tint[index]) / 127 < 0.4 * nearTint { continue }

                let localLight = weights[offset] > 0 ? Float(lights[offset]) / Float(weights[offset]) : 255
                let value = Float(lightness[index]) / max(38, max(usualLight, localLight))
                let clear = min(1, max(0, (value - printedBelow) / (clearAbove - printedBelow)))
                result[index] = UInt8(1 + 254 * min(1, value + (1 - value) * clear))
            }
        }

        removeTails(
            result, touching: isTouched, darkness: darkness, tint: tint,
            width: width, height: height, area: scale * scale
        )
        return result.array
    }

    /// Độ ngả màu mực (-127...127) của từng điểm, lấy chữ in của chính trang này làm mốc 0: giấy vàng
    /// hay đèn vàng làm cả mực đen cũng ngả vàng.
    private static func measureTint(
        of pen: Pen, absorbed: [UInt8], darkness: Plane<UInt8>, width: Int, height: Int, radius: Int,
        into target: Plane<Int8>
    ) {
        Windows.forEachStrip(height) { rows in
            let first = rows.lowerBound * width
            func channel(_ number: Int) -> [Int32] {
                Windows.sums(rows, width: width, height: height, radius: radius) { Int32(absorbed[$0 * 3 + number]) }
            }
            let one = channel(pen.absorbed.0), two = channel(pen.absorbed.1), passed = channel(pen.passed)
            for offset in one.indices {
                let highest = max(one[offset], max(two[offset], passed[offset]))
                guard highest > 0 else { continue }
                let difference = Float(one[offset] + two[offset]) / 2 - Float(passed[offset])
                target[first + offset] = Int8((127 * difference / Float(highest)).rounded())
            }
        }

        var histogram = [Int](repeating: 0, count: 256)
        for index in 0..<target.count where darkness[index] > 100 { histogram[Int(target[index]) + 128] += 1 }
        let total = histogram.reduce(0, +)
        guard total > 0 else { return }
        var middle = 0, passed = histogram[0]
        while middle < 255, passed * 2 < total {
            middle += 1
            passed += histogram[middle]
        }
        let usual = min(0, max(-8, middle - 128))
        guard usual < 0 else { return }
        for index in 0..<target.count { target[index] = Int8(min(127, Int(target[index]) - usual)) }
    }

    /// Dọn đuôi nét: phần còn thừa dính vào nét đã xoá mà nhạt hơn hẳn chữ in, hoặc vẫn ngả màu mực.
    private static func removeTails(
        _ result: Plane<UInt8>, touching: Plane<Bool>, darkness: Plane<UInt8>, tint: Plane<Int8>,
        width: Int, height: Int, area: Float
    ) {
        func remaining(_ index: Int) -> UInt8 { result[index] > 0 ? 255 - result[index] : darkness[index] }

        // Độ tối thường gặp của chữ in trên trang.
        var histogram = [Int](repeating: 0, count: 256)
        for index in 0..<result.count where darkness[index] > 64 { histogram[Int(darkness[index])] += 1 }
        let total = Float(histogram.reduce(0, +))
        var printed = 0, passed = 0
        while printed < 255, Float(passed) < total * 0.6 {
            passed += histogram[printed]
            printed += 1
        }

        let pieces = Blobs(width: width, height: height) { remaining($0) > 31 }
        var touches = [Bool](repeating: false, count: pieces.count)
        var sizes = [Int](repeating: 0, count: pieces.count)
        var darks = sizes, tints = sizes, weights = sizes
        for run in pieces.runs {
            sizes[run.blob] += run.end - run.start
            for index in run.start..<run.end {
                if touching[index] { touches[run.blob] = true }
                darks[run.blob] += Int(remaining(index))
                if result[index] == 0 {
                    let weight = Int(darkness[index])
                    tints[run.blob] += Int(tint[index]) * weight
                    weights[run.blob] += weight
                }
            }
        }
        for run in pieces.runs where touches[run.blob] {
            let size = Float(sizes[run.blob])
            let isFaint = Float(darks[run.blob]) / size < 0.62 * Float(printed) && size < 900 * area
            let isTinted = weights[run.blob] > 0 && size < 250 * area
                && Float(tints[run.blob]) / Float(weights[run.blob]) > 0.03 * 127
            guard isFaint || isTinted else { continue }
            for index in run.start..<run.end { result[index] = 255 }
        }
    }
}

private extension Blobs {
    var indices: Range<Int> { 0..<count }
}
