import PDFKit
import XCTest
@testable import QuetTaiLieu

final class DocumentTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "Test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: folder)
    }

    func testVietnameseIsRecognized() throws {
        print("Ngôn ngữ OCR hỗ trợ: \(TextRecognizer.supportedLanguages)")
        try XCTSkipIf(TextRecognizer.resolve("vi") == nil, "Bản iOS này không có tiếng Việt")
        let image = TestImages.page(["Hợp đồng thuê nhà", "Địa chỉ: đường Nguyễn Huệ"])
        let lines = try TextRecognizer.recognize(in: image, language: "vi")
        let text = lines.map(\.text).joined(separator: "\n")
        XCTAssertTrue(text.contains("Hợp đồng thuê nhà"), text)
        XCTAssertTrue(text.contains("Nguyễn Huệ"), text)
        // Toạ độ phải tính từ trên xuống: dòng đầu nằm cao hơn dòng sau.
        XCTAssertLessThan(try XCTUnwrap(lines.first).box.minY, try XCTUnwrap(lines.last).box.minY)
    }

    func testPDFMergesPagesWithSearchableVietnamese() throws {
        let phrases = ["Cộng hoà xã hội chủ nghĩa Việt Nam", "Độc lập - Tự do - Hạnh phúc"]
        let pages = try phrases.enumerated().map { index, phrase in
            let url = folder.appending(path: "\(index).jpg")
            let image = TestImages.page([phrase])
            try XCTUnwrap(ImageProcessor.jpegData(from: image, quality: 0.8)).write(to: url)
            let line = TextLine(text: phrase, box: CGRect(x: 0.08, y: 0.09, width: 0.7, height: 0.03))
            return PDFExporter.Page(imageURL: url, lines: [line])
        }

        for quality in PDFQuality.allCases {
            let output = folder.appending(path: "\(quality.rawValue).pdf")
            try PDFExporter.export(pages: pages, title: "Thử", size: .a4, quality: quality, to: output)
            let pdf = try XCTUnwrap(PDFDocument(url: output))
            XCTAssertEqual(pdf.pageCount, 2)
            for (index, phrase) in phrases.enumerated() {
                let page = try XCTUnwrap(pdf.page(at: index))
                XCTAssertEqual(page.bounds(for: .mediaBox).width, 595, accuracy: 1)
                let text = (page.string ?? "").precomposedStringWithCanonicalMapping
                XCTAssertTrue(text.contains(phrase), "\(quality): \(text)")
            }
        }
    }

    func testEmptyDocumentIsNotExported() {
        XCTAssertThrowsError(
            try PDFExporter.export(
                pages: [], title: "", size: .a4, quality: .high, to: folder.appending(path: "x.pdf")
            )
        )
    }

    /// Đi trọn luồng của người dùng: thêm ảnh, chỉnh, đổi thứ tự, mở lại ứng dụng, xuất PDF, xoá.
    @MainActor
    func testDocumentLifecycle() async throws {
        let files = PageFiles(root: folder.appending(path: "Library"))
        let store = DocumentStore(files: files)
        let added = await store.addPages(count: 3, to: nil, detectEdges: false) { index in
            index == 1 ? nil : TestImages.page(["Trang số \(index)"])
        }
        let id = try XCTUnwrap(added)
        XCTAssertEqual(store.document(id)?.pages.count, 2, "ảnh hỏng phải bị bỏ qua, ảnh tốt vẫn giữ")
        XCTAssertNotNil(store.errorMessage)
        XCTAssertNil(store.busyMessage)

        let first = try XCTUnwrap(store.document(id)?.pages.first)
        let edited = await store.editPage(first.id, in: id) {
            $0.quarterTurns = 1
            $0.filter = .blackWhite
        }
        XCTAssertTrue(edited)
        let turned = try XCTUnwrap(ImageProcessor.loadImage(at: files.result(id, first.id)))
        XCTAssertGreaterThan(turned.width, turned.height)

        store.movePage(first.id, in: id, to: 1)
        store.rename(id, to: "Hoá đơn 12/2026")

        let exported = await store.exportPDF(id)
        let url = try XCTUnwrap(exported)
        XCTAssertEqual(url.lastPathComponent, "Hoá đơn 12-2026.pdf")
        XCTAssertEqual(PDFDocument(url: url)?.pageCount, 2)
        XCTAssertEqual(store.exportImages(id).count, 2)

        let reopened = DocumentStore(files: files)
        XCTAssertEqual(reopened.document(id)?.title, "Hoá đơn 12/2026")
        XCTAssertEqual(reopened.document(id)?.pages.last?.id, first.id)
        XCTAssertEqual(reopened.document(id)?.pages.last?.filter, .blackWhite)

        store.delete(id)
        XCTAssertFalse(FileManager.default.fileExists(atPath: files.folder(id).path()))
    }
}
