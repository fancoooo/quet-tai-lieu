import CoreGraphics
import Foundation

/// Kiểu chỉnh màu áp lên trang đã cắt.
enum PageFilter: String, Codable, CaseIterable, Identifiable, Sendable {
    case color, grayscale, blackWhite, original

    var id: String { rawValue }

    var title: String {
        switch self {
        case .color: return "Màu rõ nét"
        case .grayscale: return "Xám"
        case .blackWhite: return "Đen trắng"
        case .original: return "Ảnh gốc"
        }
    }
}

/// Bốn góc tờ giấy, toạ độ 0...1, gốc ở góc trên bên trái.
struct Quad: Codable, Equatable, Sendable {
    var topLeft: CGPoint
    var topRight: CGPoint
    var bottomRight: CGPoint
    var bottomLeft: CGPoint

    static let full = Quad(
        topLeft: CGPoint(x: 0, y: 0),
        topRight: CGPoint(x: 1, y: 0),
        bottomRight: CGPoint(x: 1, y: 1),
        bottomLeft: CGPoint(x: 0, y: 1)
    )

    var corners: [CGPoint] { [topLeft, topRight, bottomRight, bottomLeft] }

    /// Tứ giác lồi và không quá nhỏ thì mới nắn phẳng được.
    var isUsable: Bool {
        let points = corners
        var area: CGFloat = 0
        for index in 0..<4 {
            let a = points[index]
            let b = points[(index + 1) % 4]
            let c = points[(index + 2) % 4]
            let cross = (b.x - a.x) * (c.y - b.y) - (b.y - a.y) * (c.x - b.x)
            if cross <= 0 { return false }
            area += a.x * b.y - b.x * a.y
        }
        return area / 2 > 0.01
    }
}

/// Loại mực bút có thể tự nhận ra để xoá: mực màu nhận theo màu, bút đen và bút chì nhận theo hình dáng nét.
enum InkColor: String, Codable, CaseIterable, Identifiable, Sendable {
    case blue, black, red, green

    var id: String { rawValue }

    var title: String {
        switch self {
        case .blue: return "Bút xanh"
        case .black: return "Bút đen"
        case .red: return "Bút đỏ"
        case .green: return "Xanh lá"
        }
    }
}

/// Một nét tô tay để xoá, hoặc để lấy lại chỗ đã xoá.
struct BrushStroke: Codable, Equatable, Sendable {
    /// Toạ độ 0...1 trên ảnh gốc, để vẫn đúng chỗ khi trang bị cắt lại hoặc xoay.
    var points: [CGPoint]
    /// Bề rộng nét so với cạnh dài của ảnh gốc.
    var width: CGFloat
    var restores = false
}

/// Phần chữ viết tay cần xoá khỏi trang. Ảnh gốc không đổi nên lúc nào cũng lấy lại được.
struct Erasure: Codable, Equatable, Sendable {
    var colors: Set<InkColor> = []
    /// Theo thứ tự đã tô; nét sau đè lên nét trước.
    var strokes: [BrushStroke] = []

    var isEmpty: Bool { colors.isEmpty && strokes.isEmpty }
}

/// Một dòng chữ nhận dạng được. `box` có toạ độ 0...1, gốc ở góc trên bên trái.
struct TextLine: Codable, Equatable, Sendable {
    var text: String
    var box: CGRect
}

struct ScanPage: Codable, Identifiable, Equatable, Sendable {
    var id = UUID()
    /// `nil` nghĩa là dùng trọn ảnh, không cắt.
    var quad: Quad?
    /// Số lần xoay 90° theo chiều kim đồng hồ (0...3).
    var quarterTurns = 0
    var filter: PageFilter = .color
    /// `nil` nghĩa là giữ nguyên chữ viết tay.
    var erasure: Erasure?
    /// `nil` nghĩa là chưa nhận dạng chữ.
    var lines: [TextLine]?
    /// Tăng mỗi lần ảnh thay đổi, để bỏ kết quả OCR đã cũ và làm mới ảnh trên màn hình.
    var revision = 0

    /// Hai phiên bản của trang có cùng chữ ở cùng vị trí, nên dùng chung được kết quả nhận dạng.
    func hasSameText(as other: ScanPage) -> Bool {
        quad == other.quad && quarterTurns == other.quarterTurns && erasure == other.erasure
    }

    var text: String {
        (lines ?? []).map(\.text).joined(separator: "\n")
    }
}

struct ScanDocument: Codable, Identifiable, Equatable, Sendable {
    var id = UUID()
    var title: String
    var createdAt = Date()
    var updatedAt = Date()
    var pages: [ScanPage] = []

    var isTextReady: Bool { pages.allSatisfy { $0.lines != nil } }

    var fullText: String {
        guard pages.count > 1 else { return pages.first?.text ?? "" }
        return pages.enumerated()
            .map { "--- Trang \($0.offset + 1) ---\n\($0.element.text)" }
            .joined(separator: "\n\n")
    }

    static func defaultTitle(for date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "vi_VN")
        formatter.dateFormat = "dd-MM-yyyy HH.mm"
        return "Tài liệu \(formatter.string(from: date))"
    }
}
