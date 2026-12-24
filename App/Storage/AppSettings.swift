import Foundation

/// Cài đặt lưu trong UserDefaults. Các màn hình đọc/ghi cùng khoá qua `@AppStorage`.
enum AppSettings {
    static let ocrLanguageKey = "ocrLanguage"
    static let pageSizeKey = "pdfPageSize"
    static let qualityKey = "pdfQuality"
    static let defaultLanguage = "vi"

    static var ocrLanguage: String {
        UserDefaults.standard.string(forKey: ocrLanguageKey) ?? defaultLanguage
    }

    static var pageSize: PDFPageSize {
        UserDefaults.standard.string(forKey: pageSizeKey).flatMap(PDFPageSize.init(rawValue:)) ?? .a4
    }

    static var quality: PDFQuality {
        UserDefaults.standard.string(forKey: qualityKey).flatMap(PDFQuality.init(rawValue:)) ?? .high
    }
}
