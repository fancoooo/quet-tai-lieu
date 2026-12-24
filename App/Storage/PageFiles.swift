import Foundation

/// Vị trí các file của tài liệu trên máy.
struct PageFiles: Sendable {
    let root: URL

    static let standard = PageFiles(
        root: URL.applicationSupportDirectory.appending(path: "Library", directoryHint: .isDirectory)
    )

    func folder(_ document: UUID) -> URL {
        root.appending(path: document.uuidString, directoryHint: .isDirectory)
    }

    func index(_ document: UUID) -> URL {
        folder(document).appending(path: "document.json")
    }

    /// Ảnh ban đầu, giữ lại để cắt và chỉnh lại bất cứ lúc nào.
    func original(_ document: UUID, _ page: UUID) -> URL {
        folder(document).appending(path: "\(page.uuidString)-original.jpg")
    }

    /// Ảnh đã cắt và chỉnh màu.
    func result(_ document: UUID, _ page: UUID) -> URL {
        folder(document).appending(path: "\(page.uuidString)-result.jpg")
    }
}
