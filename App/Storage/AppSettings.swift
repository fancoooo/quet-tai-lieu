import Foundation

/// Cài đặt lưu trong UserDefaults. Các màn hình đọc/ghi cùng khoá qua `@AppStorage`.
enum AppSettings {
    static let ocrLanguageKey = "ocrLanguage"
    static let pageSizeKey = "pdfPageSize"
    static let qualityKey = "pdfQuality"
    static let erasesInkKey = "erasesInkOnScan"
    static let defaultLanguage = "vi"

    static var ocrLanguage: String {
        UserDefaults.standard.string(forKey: ocrLanguageKey) ?? defaultLanguage
    }

    /// Tự xoá mực bút xanh ở trang mới. Mực đỏ không tự xoá vì con dấu cũng màu đỏ.
    static var erasesInkOnScan: Bool { UserDefaults.standard.bool(forKey: erasesInkKey) }

    static var pageSize: PDFPageSize {
        UserDefaults.standard.string(forKey: pageSizeKey).flatMap(PDFPageSize.init(rawValue:)) ?? .a4
    }

    static var quality: PDFQuality {
        UserDefaults.standard.string(forKey: qualityKey).flatMap(PDFQuality.init(rawValue:)) ?? .high
    }
}
