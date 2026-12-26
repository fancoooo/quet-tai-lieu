import Combine
import Foundation
import UIKit

/// Nguồn dữ liệu chung của ứng dụng: danh sách tài liệu, xử lý ảnh, OCR và xuất file.
@MainActor
final class DocumentStore: ObservableObject {
    @Published private(set) var documents: [ScanDocument] = []
    /// Nội dung hiển thị khi đang bận; `nil` là rảnh.
    @Published private(set) var busyMessage: String?
    @Published var errorMessage: String?

    let files: PageFiles
    private static let exportsFolder = FileManager.default.temporaryDirectory
        .appending(path: "Exports", directoryHint: .isDirectory)
    private var recognitionTask: Task<Void, Never>?

    init(files: PageFiles = .standard) {
        self.files = files
        // File đã xuất ở những lần mở trước không còn cần nữa.
        try? FileManager.default.removeItem(at: Self.exportsFolder)
        load()
    }

    func document(_ id: UUID) -> ScanDocument? {
        documents.first { $0.id == id }
    }

    // MARK: - Đọc và ghi

    private func load() {
        let manager = FileManager.default
        try? manager.createDirectory(at: files.root, withIntermediateDirectories: true)
        let folders = (try? manager.contentsOfDirectory(at: files.root, includingPropertiesForKeys: nil)) ?? []
        let decoder = JSONDecoder()
        documents = folders
            .compactMap { folder in
                guard let data = try? Data(contentsOf: folder.appending(path: "document.json")) else { return nil }
                return try? decoder.decode(ScanDocument.self, from: data)
            }
            .sorted { $0.updatedAt > $1.updatedAt }
    }

    private func save(_ document: ScanDocument) {
        do {
            let data = try JSONEncoder().encode(document)
            try data.write(to: files.index(document.id), options: .atomic)
        } catch {
            errorMessage = "Không lưu được tài liệu: \(error.localizedDescription)"
        }
    }

    /// Sửa một tài liệu rồi ghi xuống máy. `touch` đưa tài liệu lên đầu danh sách.
    private func update(_ id: UUID, touch: Bool = true, _ change: (inout ScanDocument) -> Void) {
        guard let index = documents.firstIndex(where: { $0.id == id }) else { return }
        var document = documents[index]
        change(&document)
        if touch { document.updatedAt = Date() }
        documents[index] = document
        save(document)
        if touch { documents.sort { $0.updatedAt > $1.updatedAt } }
    }

    // MARK: - Thêm trang

    /// Lấy từng ảnh một qua `image` để không giữ mọi ảnh lớn trong bộ nhớ cùng lúc.
    /// - Parameter detectEdges: bật với ảnh từ thư viện; ảnh từ máy quét đã được cắt sẵn.
    /// - Returns: tài liệu chứa các trang vừa thêm, hoặc `nil` nếu không thêm được trang nào.
    func addPages(
        count: Int,
        to existing: UUID?,
        detectEdges: Bool,
        image: @MainActor (Int) async -> CGImage?
    ) async -> UUID? {
        guard count > 0, busyMessage == nil else { return nil }
        let documentID = existing ?? UUID()
        let files = self.files
        let erasure = AppSettings.erasesInkOnScan ? Erasure(colors: [.blue]) : nil
        var pages: [ScanPage] = []

        do {
            try FileManager.default.createDirectory(
                at: files.folder(documentID), withIntermediateDirectories: true
            )
        } catch {
            errorMessage = "Không tạo được tài liệu: \(error.localizedDescription)"
            return nil
        }

        for index in 0..<count {
            busyMessage = "Đang xử lý trang \(index + 1)/\(count)…"
            guard let source = await image(index) else { continue }
            let page = await Task.detached(priority: .userInitiated) {
                Self.makePage(
                    from: source, document: documentID, files: files, detectEdges: detectEdges, erasure: erasure
                )
            }.value
            if let page { pages.append(page) }
        }
        busyMessage = nil

        if pages.count < count {
            errorMessage = "Có \(count - pages.count) ảnh không xử lý được và đã bị bỏ qua."
        }
        guard !pages.isEmpty else {
            if existing == nil { try? FileManager.default.removeItem(at: files.folder(documentID)) }
            return nil
        }

        if existing == nil {
            let document = ScanDocument(id: documentID, title: ScanDocument.defaultTitle(), pages: pages)
            documents.insert(document, at: 0)
            save(document)
        } else {
            update(documentID) { $0.pages.append(contentsOf: pages) }
        }
        recognizePendingPages()
        return documentID
    }

    private nonisolated static func makePage(
        from source: CGImage,
        document: UUID,
        files: PageFiles,
        detectEdges: Bool,
        erasure: Erasure?
    ) -> ScanPage? {
        autoreleasepool {
            var page = ScanPage()
            page.erasure = erasure
            guard let original = ImageProcessor.jpegData(from: source, quality: 0.9) else { return nil }
            do {
                try original.write(to: files.original(document, page.id), options: .atomic)
            } catch {
                return nil
            }
            page.quad = detectEdges ? ImageProcessor.detectQuad(in: source) : nil
            guard writeResult(of: page, source: source, document: document, files: files) else {
                try? FileManager.default.removeItem(at: files.original(document, page.id))
                return nil
            }
            return page
        }
    }

    private nonisolated static func writeResult(
        of page: ScanPage,
        source: CGImage,
        document: UUID,
        files: PageFiles
    ) -> Bool {
        guard
            let image = ImageProcessor.render(
                original: source, quad: page.quad, quarterTurns: page.quarterTurns, filter: page.filter,
                erasure: page.erasure
            ),
            let data = ImageProcessor.jpegData(from: image, quality: 0.8)
        else { return false }
        return (try? data.write(to: files.result(document, page.id), options: .atomic)) != nil
    }

    // MARK: - Chỉnh sửa trang

    /// Thay đổi cách cắt, xoay, chỉnh màu hoặc xoá chữ viết tay rồi tạo lại ảnh từ bản gốc.
    /// - Returns: `false` nếu không tạo được ảnh mới; trang khi đó giữ nguyên như cũ.
    @discardableResult
    func editPage(_ pageID: UUID, in documentID: UUID, _ change: (inout ScanPage) -> Void) async -> Bool {
        guard busyMessage == nil else { return true }
        busyMessage = "Đang chỉnh trang…"
        defer { busyMessage = nil }
        return await rebuildPage(pageID, in: documentID, change)
    }

    /// Xoá mực các màu này ở mọi trang; `nil` là lấy lại toàn bộ chữ viết tay.
    func eraseInk(_ colors: Set<InkColor>?, in documentID: UUID) async {
        guard busyMessage == nil, let pages = document(documentID)?.pages else { return }
        defer { busyMessage = nil }
        var failures = 0
        for (index, page) in pages.enumerated() {
            busyMessage = "Đang xử lý trang \(index + 1)/\(pages.count)…"
            let succeeded = await rebuildPage(page.id, in: documentID) { page in
                guard let colors else {
                    page.erasure = nil
                    return
                }
                // Giữ lại những chỗ đã tô tay.
                var erasure = page.erasure ?? Erasure()
                erasure.colors = colors
                page.erasure = erasure
            }
            if !succeeded { failures += 1 }
        }
        if failures > 0 {
            errorMessage = "Có \(failures) trang không xử lý được và vẫn giữ nguyên như trước."
        }
    }

    private func rebuildPage(
        _ pageID: UUID,
        in documentID: UUID,
        _ change: (inout ScanPage) -> Void
    ) async -> Bool {
        guard let current = document(documentID)?.pages.first(where: { $0.id == pageID }) else { return true }
        var page = current
        change(&page)
        guard page != current else { return true }
        page.revision += 1
        // Chỉ đổi màu thì chữ và vị trí chữ không đổi, khỏi nhận dạng lại.
        if !page.hasSameText(as: current) { page.lines = nil }

        let files = self.files
        let edited = page
        let succeeded = await Task.detached(priority: .userInitiated) {
            autoreleasepool {
                guard let source = ImageProcessor.loadImage(at: files.original(documentID, pageID)) else {
                    return false
                }
                return Self.writeResult(of: edited, source: source, document: documentID, files: files)
            }
        }.value
        guard succeeded else { return false }
        update(documentID) { document in
            guard let index = document.pages.firstIndex(where: { $0.id == pageID }) else { return }
            var result = edited
            // OCR có thể vừa xong trong lúc đổi màu; đừng làm mất kết quả đó.
            if result.hasSameText(as: current) { result.lines = document.pages[index].lines }
            document.pages[index] = result
        }
        recognizePendingPages()
        return true
    }

    func movePage(_ pageID: UUID, in documentID: UUID, to target: Int) {
        update(documentID) { document in
            guard let index = document.pages.firstIndex(where: { $0.id == pageID }) else { return }
            let page = document.pages.remove(at: index)
            document.pages.insert(page, at: min(max(0, target), document.pages.count))
        }
    }

    func deletePage(_ pageID: UUID, in documentID: UUID) {
        update(documentID) { $0.pages.removeAll { $0.id == pageID } }
        try? FileManager.default.removeItem(at: files.original(documentID, pageID))
        try? FileManager.default.removeItem(at: files.result(documentID, pageID))
    }

    func rename(_ documentID: UUID, to title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        update(documentID) { $0.title = trimmed }
    }

    func delete(_ documentID: UUID) {
        documents.removeAll { $0.id == documentID }
        try? FileManager.default.removeItem(at: files.folder(documentID))
    }

    // MARK: - Nhận dạng chữ

    /// Chạy nền, lần lượt từng trang chưa có chữ.
    func recognizePendingPages() {
        guard recognitionTask == nil else { return }
        recognitionTask = Task {
            var failed: Set<UUID> = []
            while let (documentID, page) = nextPendingPage(excluding: failed) {
                let url = files.result(documentID, page.id)
                let language = AppSettings.ocrLanguage
                let lines = await Task.detached(priority: .utility) { () -> [TextLine]? in
                    autoreleasepool {
                        guard let image = ImageProcessor.loadImage(at: url) else { return nil }
                        return try? TextRecognizer.recognize(in: image, language: language)
                    }
                }.value
                guard let lines else {
                    failed.insert(page.id)
                    continue
                }
                store(lines, for: page, in: documentID)
            }
            recognitionTask = nil
        }
    }

    private func nextPendingPage(excluding failed: Set<UUID>) -> (UUID, ScanPage)? {
        for document in documents {
            if let page = document.pages.first(where: { $0.lines == nil && !failed.contains($0.id) }) {
                return (document.id, page)
            }
        }
        return nil
    }

    private func store(_ lines: [TextLine], for page: ScanPage, in documentID: UUID) {
        update(documentID, touch: false) { document in
            guard
                let index = document.pages.firstIndex(where: { $0.id == page.id }),
                // Trang đã bị cắt, xoay hoặc xoá chữ trong lúc nhận dạng thì kết quả này không còn đúng.
                document.pages[index].hasSameText(as: page)
            else { return }
            document.pages[index].lines = lines
        }
    }

    /// Nhận dạng lại, ví dụ sau khi đổi ngôn ngữ.
    func recognizeAgain(_ documentID: UUID) {
        update(documentID, touch: false) { document in
            for index in document.pages.indices { document.pages[index].lines = nil }
        }
        recognizePendingPages()
    }

    // MARK: - Xuất file

    func exportPDF(_ documentID: UUID) async -> URL? {
        guard busyMessage == nil, let document = self.document(documentID) else { return nil }
        busyMessage = "Đang tạo PDF…"
        defer { busyMessage = nil }
        // Chờ OCR xong để PDF có đủ lớp chữ.
        await recognitionTask?.value

        guard let latest = self.document(documentID) else { return nil }
        let pages = latest.pages.map {
            PDFExporter.Page(imageURL: files.result(documentID, $0.id), lines: $0.lines ?? [])
        }
        let size = AppSettings.pageSize
        let quality = AppSettings.quality
        do {
            let url = try exportURL(named: document.title, extension: "pdf")
            try await Task.detached(priority: .userInitiated) {
                try PDFExporter.export(
                    pages: pages, title: latest.title, size: size, quality: quality, to: url
                )
            }.value
            return url
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }

    func exportText(_ documentID: UUID) -> URL? {
        guard let document = self.document(documentID) else { return nil }
        do {
            let url = try exportURL(named: document.title, extension: "txt")
            try document.fullText.write(to: url, atomically: true, encoding: .utf8)
            return url
        } catch {
            errorMessage = "Không tạo được file văn bản: \(error.localizedDescription)"
            return nil
        }
    }

    func exportImages(_ documentID: UUID) -> [URL] {
        guard let document = self.document(documentID) else { return [] }
        do {
            return try document.pages.enumerated().map { offset, page in
                let url = try exportURL(named: "\(document.title) - trang \(offset + 1)", extension: "jpg")
                try FileManager.default.copyItem(at: files.result(documentID, page.id), to: url)
                return url
            }
        } catch {
            errorMessage = "Không xuất được ảnh: \(error.localizedDescription)"
            return []
        }
    }

    /// Mỗi lần xuất dùng một thư mục tạm riêng, nhờ vậy tên file người nhận thấy luôn gọn gàng.
    private func exportURL(named title: String, extension fileExtension: String) throws -> URL {
        let folder = Self.exportsFolder
            .appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let forbidden = CharacterSet(charactersIn: "/\\:?%*|\"<>").union(.newlines)
        let name = title.components(separatedBy: forbidden).joined(separator: "-")
        return folder.appending(path: "\(name.prefix(80)).\(fileExtension)")
    }
}
