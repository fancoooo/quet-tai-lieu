import SwiftUI

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss

    @AppStorage(AppSettings.ocrLanguageKey) private var language = AppSettings.defaultLanguage
    @AppStorage(AppSettings.erasesInkKey) private var erasesInk = false
    @AppStorage(AppSettings.pageSizeKey) private var pageSize = PDFPageSize.a4
    @AppStorage(AppSettings.qualityKey) private var quality = PDFQuality.high

    private var otherLanguages: [(code: String, name: String)] {
        TextRecognizer.supportedLanguages
            .filter { !$0.hasPrefix("vi") }
            .map { (code: $0, name: TextRecognizer.displayName(for: $0)) }
            .sorted { $0.name.localizedCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("Tự xoá mực bút xanh", isOn: $erasesInk)
                } header: {
                    Text("Chữ viết tay")
                } footer: {
                    Text("Áp dụng cho trang mới, xoá cả chữ ký và hình in màu xanh. Ảnh gốc vẫn được giữ: "
                        + "mở trang và chọn Xoá viết tay để chỉnh hoặc lấy lại.")
                }

                Section {
                    Picker("Ngôn ngữ", selection: $language) {
                        Text("Tiếng Việt").tag(AppSettings.defaultLanguage)
                        Text("Tự động").tag(TextRecognizer.automatic)
                        ForEach(otherLanguages, id: \.code) { Text($0.name).tag($0.code) }
                    }
                    .pickerStyle(.navigationLink)
                } header: {
                    Text("Nhận dạng chữ")
                } footer: {
                    Text(languageNote)
                }

                Section {
                    Picker("Khổ giấy", selection: $pageSize) {
                        ForEach(PDFPageSize.allCases) { Text($0.title).tag($0) }
                    }
                    Picker("Chất lượng", selection: $quality) {
                        ForEach(PDFQuality.allCases) { Text($0.title).tag($0) }
                    }
                } header: {
                    Text("File PDF")
                } footer: {
                    Text("Chọn Nhỏ gọn nếu email hoặc Zalo báo file quá lớn.")
                }
            }
            .navigationTitle("Cài đặt")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("Xong") { dismiss() } }
            }
        }
    }

    private var languageNote: String {
        if TextRecognizer.resolve("vi") == nil {
            return "Phiên bản iOS này chưa hỗ trợ nhận dạng tiếng Việt. Hãy cập nhật iOS để dùng tính năng này."
        }
        return "Áp dụng cho trang mới. Với tài liệu cũ, mở tài liệu và chọn Nhận dạng chữ lại. "
            + "Ảnh được xử lý ngay trên máy, không gửi lên mạng."
    }
}
