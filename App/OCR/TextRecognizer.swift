import CoreGraphics
import Foundation
import Vision

/// Nhận dạng chữ ngay trên máy bằng Vision, không gửi ảnh đi đâu.
enum TextRecognizer {
    /// Giá trị cài đặt nghĩa là để Vision tự đoán ngôn ngữ.
    static let automatic = "auto"

    /// Các mã ngôn ngữ mà phiên bản iOS đang chạy thực sự hỗ trợ.
    static let supportedLanguages: [String] = {
        let request = makeRequest()
        return (try? request.supportedRecognitionLanguages()) ?? []
    }()

    private static func makeRequest() -> VNRecognizeTextRequest {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        return request
    }

    /// Tìm mã đầy đủ theo phần ngôn ngữ, ví dụ "vi" khớp với mã tiếng Việt mà Vision trả về.
    static func resolve(_ language: String) -> String? {
        if supportedLanguages.contains(language) { return language }
        let prefix = language.split(separator: "-").first.map(String.init) ?? language
        return supportedLanguages.first { $0 == prefix || $0.hasPrefix(prefix + "-") }
    }

    static func displayName(for language: String) -> String {
        if language.hasPrefix("vi") { return "Tiếng Việt" }
        let name = Locale(identifier: "vi_VN").localizedString(forIdentifier: language)
        guard let name, let first = name.first else { return language }
        return first.uppercased() + name.dropFirst()
    }

    static func recognize(in image: CGImage, language: String) throws -> [TextLine] {
        let request = makeRequest()
        if language != automatic, let primary = resolve(language) {
            // Kèm tiếng Anh vì tài liệu thường lẫn tên riêng và thuật ngữ.
            let english = resolve("en")
            request.recognitionLanguages = [primary] + (english == primary ? [] : [english].compactMap { $0 })
        } else {
            request.automaticallyDetectsLanguage = true
        }

        try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        return (request.results ?? []).compactMap { observation in
            guard let candidate = observation.topCandidates(1).first else { return nil }
            let box = observation.boundingBox
            return TextLine(
                text: candidate.string.precomposedStringWithCanonicalMapping,
                box: CGRect(x: box.minX, y: 1 - box.maxY, width: box.width, height: box.height)
            )
        }
    }
}
