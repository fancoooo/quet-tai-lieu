import CoreGraphics

/// Đổi toạ độ giữa trang đã nắn phẳng, đã xoay và ảnh gốc. Mọi toạ độ đều 0...1, gốc ở góc trên bên trái.
///
/// Nét bút xoá được lưu theo ảnh gốc, nhờ vậy vẫn nằm đúng chỗ khi trang bị cắt lại hoặc xoay.
struct PageGeometry {
    private let quarterTurns: Int
    /// Ma trận 3×3 đưa trang phẳng về ảnh gốc, và ma trận nghịch đảo của nó.
    private let forward: [CGFloat]
    private let backward: [CGFloat]

    init(quad: Quad?, quarterTurns: Int) {
        self.quarterTurns = ((quarterTurns % 4) + 4) % 4

        let used = quad.flatMap { $0.isUsable ? $0 : nil } ?? .full
        let p0 = used.topLeft, p1 = used.topRight, p2 = used.bottomRight, p3 = used.bottomLeft
        let dx1 = p1.x - p2.x, dx2 = p3.x - p2.x, sx = p0.x - p1.x + p2.x - p3.x
        let dy1 = p1.y - p2.y, dy2 = p3.y - p2.y, sy = p0.y - p1.y + p2.y - p3.y
        let scale = dx1 * dy2 - dx2 * dy1
        let g = (sx * dy2 - dx2 * sy) / scale
        let h = (dx1 * sy - sx * dy1) / scale
        let a = p1.x - p0.x + g * p1.x, b = p3.x - p0.x + h * p3.x, c = p0.x
        let d = p1.y - p0.y + g * p1.y, e = p3.y - p0.y + h * p3.y, f = p0.y
        forward = [a, b, c, d, e, f, g, h, 1]
        backward = [
            e - f * h, c * h - b, b * f - c * e,
            f * g - d, a - c * g, c * d - a * f,
            d * h - e * g, b * g - a * h, a * e - b * d,
        ]
    }

    func toOriginal(_ point: CGPoint) -> CGPoint {
        let flat: CGPoint
        switch quarterTurns {
        case 1: flat = CGPoint(x: point.y, y: 1 - point.x)
        case 2: flat = CGPoint(x: 1 - point.x, y: 1 - point.y)
        case 3: flat = CGPoint(x: 1 - point.y, y: point.x)
        default: flat = point
        }
        return Self.apply(forward, to: flat)
    }

    func toPage(_ point: CGPoint) -> CGPoint {
        let flat = Self.apply(backward, to: point)
        switch quarterTurns {
        case 1: return CGPoint(x: 1 - flat.y, y: flat.x)
        case 2: return CGPoint(x: 1 - flat.x, y: 1 - flat.y)
        case 3: return CGPoint(x: flat.y, y: 1 - flat.x)
        default: return flat
        }
    }

    private static func apply(_ m: [CGFloat], to point: CGPoint) -> CGPoint {
        let w = m[6] * point.x + m[7] * point.y + m[8]
        guard abs(w) > 1e-9 else { return CGPoint(x: -1, y: -1) }
        return CGPoint(
            x: (m[0] * point.x + m[1] * point.y + m[2]) / w,
            y: (m[3] * point.x + m[4] * point.y + m[5]) / w
        )
    }
}
