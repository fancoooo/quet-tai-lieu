import UIKit
import XCTest
@testable import QuetTaiLieu

final class ErasingTests: XCTestCase {
    private let size = CGSize(width: 1500, height: 2100)
    private let bluePen = UIColor(red: 0.15, green: 0.24, blue: 0.64, alpha: 1)
    private let darkBluePen = UIColor(red: 0.11, green: 0.15, blue: 0.36, alpha: 1)
    private let stampRed = UIColor(red: 0.80, green: 0.16, blue: 0.20, alpha: 1)

    /// Tờ khai in sẵn, ngả vàng, có bóng; tuỳ chọn thêm chữ viết tay và con dấu.
    private func form(pens: [UIColor] = [], stamp: Bool = false) -> CGImage {
        TestImages.draw(size) { context in
            context.setFillColor(UIColor(red: 0.94, green: 0.92, blue: 0.87, alpha: 1).cgColor)
            context.fill(CGRect(origin: .zero, size: size))
            for row in 0..<12 {
                let y = 150 + CGFloat(row) * 130
                ("\(row + 1). Họ và tên người khai:" as NSString).draw(
                    at: CGPoint(x: 90, y: y),
                    withAttributes: [.font: UIFont.systemFont(ofSize: 44), .foregroundColor: UIColor.black]
                )
                context.setFillColor(UIColor.black.cgColor)
                context.fill(CGRect(x: 760, y: y + 60, width: 620, height: 3))
            }

            // Mực chồng lên giấy và chữ in như ngoài đời: chỉ làm tối thêm.
            context.setBlendMode(.multiply)
            context.setLineWidth(6)
            context.setLineCap(.round)
            for (index, pen) in pens.enumerated() {
                context.setStrokeColor(pen.cgColor)
                for row in stride(from: index, to: 12, by: 2) {
                    let y = 150 + CGFloat(row) * 130
                    context.move(to: CGPoint(x: 300, y: y + 30))
                    for step in 1...100 {
                        let x = CGFloat(step)
                        context.addLine(to: CGPoint(x: 300 + x * 10, y: y + 30 + 34 * sin(x / 2)))
                    }
                    context.strokePath()
                }
            }
            if stamp {
                context.setStrokeColor(stampRed.cgColor)
                context.setLineWidth(9)
                context.strokeEllipse(in: CGRect(x: 200, y: 1750, width: 260, height: 260))
            }

            // Bóng đổ mờ dần xuống dưới.
            let shade = CGGradient(
                colorsSpace: nil,
                colors: [UIColor.white.cgColor, UIColor(white: 0.55, alpha: 1).cgColor] as CFArray,
                locations: [0.2, 1]
            )!
            context.drawLinearGradient(
                shade, start: .zero, end: CGPoint(x: size.width, y: size.height),
                options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
            )
        }
    }

    private func clean(
        _ image: CGImage, _ erasure: Erasure? = nil, filter: PageFilter = .color
    ) throws -> CGImage {
        // Nén JPEG như khi lưu trong ứng dụng, vì nén làm nhoè màu.
        let data = try XCTUnwrap(ImageProcessor.jpegData(from: image, quality: 0.9))
        let stored = try XCTUnwrap(ImageProcessor.loadImage(from: data))
        return try XCTUnwrap(
            ImageProcessor.render(original: stored, quad: nil, quarterTurns: 0, filter: filter, erasure: erasure)
        )
    }

    /// So với trang chưa hề có chữ viết tay: tỉ lệ vết mực còn lại và tỉ lệ nét in bị mất.
    private func compare(_ result: CGImage, to reference: CGImage, before: CGImage) -> (left: Double, lost: Double) {
        let result = TestImages.pixels(of: result).bytes
        let reference = TestImages.pixels(of: reference).bytes
        let before = TestImages.pixels(of: before).bytes
        var inked = 0, left = 0, printed = 0, lost = 0
        for index in stride(from: 0, to: reference.count, by: 4) {
            // Kênh đỏ và xanh lá đều tối ở nét bút xanh; lấy kênh xanh lá là đủ.
            let wanted = reference[index + 1]
            if wanted > 235 {
                if before[index + 1] < 200 { inked += 1 }
                if result[index + 1] < 200 { left += 1 }
            } else if wanted < 100 {
                printed += 1
                if result[index + 1] > 180 { lost += 1 }
            }
        }
        return (Double(left) / Double(max(1, inked)), Double(lost) / Double(max(1, printed)))
    }

    func testBlueInkIsErasedWhilePrintAndStampStay() throws {
        for (name, pen) in [("xanh", bluePen), ("xanh đen", darkBluePen)] {
            let page = form(pens: [pen, pen], stamp: true)
            let score = compare(
                try clean(page, Erasure(colors: [.blue])),
                to: try clean(form(stamp: true)),
                before: try clean(page)
            )
            print("Xoá mực \(name): vết còn \(score.left), nét in mất \(score.lost)")
            XCTAssertLessThan(score.left, 0.03, "mực \(name) còn sót")
            XCTAssertLessThan(score.lost, 0.02, "xoá mực \(name) làm mất nét in hoặc con dấu")
        }
    }

    func testRedInkIsErasedOnlyWhenChosen() throws {
        let page = form(stamp: true)
        let before = try clean(page)
        let kept = compare(try clean(page, Erasure(colors: [.blue, .green])), to: before, before: before)
        XCTAssertLessThan(kept.lost, 0.002, "con dấu phải còn nguyên")
        let erased = compare(try clean(page, Erasure(colors: [.red])), to: try clean(form()), before: before)
        XCTAssertLessThan(erased.left, 0.03)
        XCTAssertLessThan(erased.lost, 0.01)
    }

    func testPageWithoutHandwritingIsUntouched() throws {
        let before = try clean(form())
        let colored = try clean(form(), Erasure(colors: [.blue, .red, .green]))
        XCTAssertLessThan(compare(colored, to: before, before: before).lost, 0.002)
        // Bút đen nhận theo hình dáng nên cho phép nhầm một chút.
        let lost = compare(try clean(form(), Erasure(colors: [.black])), to: before, before: before).lost
        print("Xoá mực đen trên trang không có chữ viết tay: nét in mất \(lost)")
        XCTAssertLessThan(lost, 0.02)
    }

    // MARK: - Bút đen

    /// Trang đề thi khổ A4 in chữ có chân; tuỳ chọn thêm bài làm viết tay bằng bút đen.
    private func exam(answered: Bool) -> CGImage {
        let size = CGSize(width: 2120, height: 3000)
        return TestImages.draw(size) { context in
            context.setFillColor(UIColor(red: 0.93, green: 0.92, blue: 0.89, alpha: 1).cgColor)
            context.fill(CGRect(origin: .zero, size: size))
            func write(_ text: String, _ font: String, _ height: CGFloat, _ x: CGFloat, _ y: CGFloat, _ gray: CGFloat) {
                (text as NSString).draw(
                    at: CGPoint(x: x, y: y),
                    withAttributes: [
                        .font: UIFont(name: font, size: height) ?? UIFont.italicSystemFont(ofSize: height),
                        .foregroundColor: UIColor(white: gray, alpha: 1),
                    ]
                )
            }
            write("ĐỀ KIỂM TRA CUỐI HỌC KÌ I", "TimesNewRomanPS-BoldMT", 54, 640, 200, 0.12)
            for row in 0..<8 {
                let y = 420 + CGFloat(row) * 300
                write("Câu \(row + 1). Tính chu vi và diện tích của mảnh vườn hình chữ nhật có chiều",
                      "TimesNewRomanPSMT", 48, 220, y, 0.12)
                write("dài 25 m, chiều rộng 12 m. Hỏi phần đất còn lại trồng được bao nhiêu cây?",
                      "TimesNewRomanPSMT", 48, 220, y + 70, 0.12)
                if answered {
                    let hands = ["BradleyHandITCTT-Bold", "Noteworthy-Light", "SnellRoundhand", "ChalkboardSE-Light"]
                    write("Dap so: \(row * 137 + 246) met vuong", hands[row % hands.count], 84, 420, y + 150, 0.2)
                }
            }
        }
    }

    func testBlackHandwritingIsErasedByShape() throws {
        let page = exam(answered: true)
        let start = Date()
        let result = try clean(page, Erasure(colors: [.black]))
        let seconds = Date().timeIntervalSince(start)
        let score = compare(result, to: try clean(exam(answered: false)), before: try clean(page))
        print("Xoá mực đen: vết còn \(score.left), nét in mất \(score.lost), \(seconds) giây")
        XCTAssertLessThan(score.left, 0.25)
        XCTAssertLessThan(score.lost, 0.02)
    }

    /// Mạng trên iPhone phải cho cùng kết quả với bản dùng lúc huấn luyện.
    func testNetworkMatchesTraining() throws {
        let network = try XCTUnwrap(HandwritingNetwork.shared, "thiếu Handwriting.bin")
        let space = HandwritingNetwork.Workspace(network)
        for index in space.input.indices { space.input[index] = Float((index * 37 + index / 64 * 11) % 256) / 255 }
        XCTAssertEqual(network.score(space), network.expectedCheck, accuracy: 0.01)
    }

    /// Kiểu Ảnh gốc: chỗ có mực thành màu giấy, phần còn lại không đổi.
    func testOriginalFilterKeepsPaperColor() throws {
        let page = form(pens: [bluePen])
        let result = try clean(page, Erasure(colors: [.blue]), filter: .original)
        let expected = TestImages.pixels(of: try clean(form(), filter: .original)).bytes
        let actual = TestImages.pixels(of: result).bytes
        var different = 0
        for index in stride(from: 0, to: actual.count, by: 4)
        where abs(Int(actual[index]) - Int(expected[index])) > 45 { different += 1 }
        XCTAssertLessThan(Double(different) / Double(actual.count / 4), 0.004)
    }

    func testRecognizedTextNoLongerContainsHandwriting() throws {
        try XCTSkipIf(TextRecognizer.resolve("vi") == nil, "Bản iOS này không có tiếng Việt")
        let page = TestImages.draw(size) { context in
            context.setFillColor(UIColor.white.cgColor)
            context.fill(CGRect(origin: .zero, size: size))
            for (text, y, color) in [("Họ và tên người khai", 200, UIColor.black), ("Nguyễn Văn An", 340, bluePen)] {
                (text as NSString).draw(
                    at: CGPoint(x: 150, y: y),
                    withAttributes: [.font: UIFont.systemFont(ofSize: 64), .foregroundColor: color]
                )
            }
        }
        func text(_ image: CGImage) throws -> String {
            try TextRecognizer.recognize(in: image, language: "vi").map(\.text).joined(separator: "\n")
        }
        XCTAssertTrue(try text(try clean(page)).contains("Nguyễn"))
        let erased = try text(try clean(page, Erasure(colors: [.blue])))
        XCTAssertTrue(erased.contains("Họ và tên"), erased)
        XCTAssertFalse(erased.contains("Nguyễn"), erased)
    }

    // MARK: - Tô tay

    private let tilted = Quad(
        topLeft: CGPoint(x: 0.22, y: 0.15), topRight: CGPoint(x: 0.80, y: 0.20),
        bottomRight: CGPoint(x: 0.84, y: 0.86), bottomLeft: CGPoint(x: 0.16, y: 0.80)
    )

    /// Đánh dấu một điểm trên ảnh gốc rồi xem nó hiện ở đâu sau khi nắn phẳng và xoay thật.
    func testGeometryMatchesRenderedPage() throws {
        let mark = CGPoint(x: 0.35, y: 0.33)
        let photo = TestImages.draw(CGSize(width: 1200, height: 1600)) { context in
            context.setFillColor(UIColor.white.cgColor)
            context.fill(CGRect(x: 0, y: 0, width: 1200, height: 1600))
            context.setFillColor(UIColor.black.cgColor)
            context.fillEllipse(in: CGRect(x: mark.x * 1200 - 12, y: mark.y * 1600 - 12, width: 24, height: 24))
        }
        for quad in [nil, tilted] {
            for turns in 0..<4 {
                let page = try XCTUnwrap(
                    ImageProcessor.render(original: photo, quad: quad, quarterTurns: turns, filter: .original)
                )
                let data = TestImages.pixels(of: page)
                var sum = CGPoint.zero, count: CGFloat = 0
                for y in 0..<data.height {
                    for x in 0..<data.width where data.bytes[(y * data.width + x) * 4] < 100 {
                        sum.x += CGFloat(x)
                        sum.y += CGFloat(y)
                        count += 1
                    }
                }
                XCTAssertGreaterThan(count, 0)
                let geometry = PageGeometry(quad: quad, quarterTurns: turns)
                let expected = geometry.toPage(mark)
                XCTAssertEqual(sum.x / count / CGFloat(data.width), expected.x, accuracy: 0.006, "xoay \(turns)")
                XCTAssertEqual(sum.y / count / CGFloat(data.height), expected.y, accuracy: 0.006, "xoay \(turns)")
                let back = geometry.toOriginal(expected)
                XCTAssertEqual(back.x, mark.x, accuracy: 1e-6)
                XCTAssertEqual(back.y, mark.y, accuracy: 1e-6)
            }
        }
    }

    /// Tô lên một nét bút đen, sau đó xoay và cắt lại: chỗ đã tô vẫn phải trúng nét đó.
    func testBrushFollowsThePageWhenTurnedOrCropped() throws {
        let photo = TestImages.draw(CGSize(width: 1200, height: 1600)) { context in
            context.setFillColor(UIColor.white.cgColor)
            context.fill(CGRect(x: 0, y: 0, width: 1200, height: 1600))
            context.setFillColor(UIColor.black.cgColor)
            context.fill(CGRect(x: 400, y: 600, width: 300, height: 10))
            context.fill(CGRect(x: 400, y: 900, width: 300, height: 10))
        }
        func darkness(_ stroke: BrushStroke?, _ quad: Quad?, _ turns: Int, restoring: Bool = false) throws -> Int {
            var erasure = Erasure()
            if let stroke { erasure.strokes = [stroke] }
            if restoring, var back = stroke {
                back.restores = true
                erasure.strokes.append(back)
            }
            let page = try XCTUnwrap(
                ImageProcessor.render(
                    original: photo, quad: quad, quarterTurns: turns, filter: .color, erasure: erasure
                )
            )
            let bytes = TestImages.pixels(of: page).bytes
            return stride(from: 0, to: bytes.count, by: 4).filter { bytes[$0] < 128 }.count
        }

        let stroke = BrushStroke(
            points: [CGPoint(x: 390.0 / 1200, y: 605.0 / 1600), CGPoint(x: 710.0 / 1200, y: 605.0 / 1600)],
            width: 40.0 / 1600
        )
        for quad in [nil, tilted] {
            for turns in 0..<4 {
                let all = try darkness(nil, quad, turns)
                XCTAssertGreaterThan(all, 1000)
                let left = try darkness(stroke, quad, turns)
                // Hai nét đen gần bằng nhau (nắn phẳng làm lệch đôi chút), chỉ một nét bị tô.
                XCTAssertEqual(Double(left) / Double(all), 0.5, accuracy: 0.08, "xoay \(turns)")
                XCTAssertEqual(try darkness(stroke, quad, turns, restoring: true), all, "xoay \(turns)")
            }
        }
    }

    func testBrushCanProtectBlueInk() throws {
        let page = form(pens: [bluePen])
        let everything = BrushStroke(points: [CGPoint(x: 0.5, y: 0.5)], width: 3, restores: true)
        let before = TestImages.pixels(of: try clean(page)).bytes
        let after = TestImages.pixels(of: try clean(page, Erasure(colors: [.blue], strokes: [everything]))).bytes
        XCTAssertTrue(before == after, "mực xanh trong vùng Lấy lại phải còn nguyên")
    }

    // MARK: - Lưu trữ

    /// Tài liệu tạo từ bản 1.0 chưa có mục xoá chữ viết tay.
    func testPagesFromFirstVersionStillOpen() throws {
        let json = #"{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","quarterTurns":1,"filter":"color","revision":2}"#
        let page = try JSONDecoder().decode(ScanPage.self, from: Data(json.utf8))
        XCTAssertNil(page.erasure)
        XCTAssertEqual(page.quarterTurns, 1)

        var edited = page
        edited.erasure = Erasure(
            colors: [.blue, .red], strokes: [BrushStroke(points: [.zero], width: 0.01, restores: true)]
        )
        XCTAssertEqual(try JSONDecoder().decode(ScanPage.self, from: JSONEncoder().encode(edited)), edited)
        XCTAssertFalse(edited.hasSameText(as: page))
    }

    @MainActor
    func testErasingWholeDocumentCanBeUndone() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "Test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let files = PageFiles(root: folder)
        let store = DocumentStore(files: files)
        let page = form(pens: [bluePen])
        let added = await store.addPages(count: 2, to: nil, detectEdges: false) { _ in page }
        let id = try XCTUnwrap(added)

        /// Số điểm xanh rõ trên ảnh kết quả của từng trang.
        func bluePixels() throws -> [Int] {
            try XCTUnwrap(store.document(id)).pages.map { page in
                let image = try XCTUnwrap(ImageProcessor.loadImage(at: files.result(id, page.id)))
                let bytes = TestImages.pixels(of: image).bytes
                return stride(from: 0, to: bytes.count, by: 4)
                    .filter { Int(bytes[$0 + 2]) - Int(bytes[$0]) > 60 }.count
            }
        }

        let before = try bluePixels()
        XCTAssertTrue(before.allSatisfy { $0 > 5000 }, "\(before)")
        await store.eraseInk([.blue], in: id)
        let erased = try bluePixels()
        XCTAssertTrue(erased.allSatisfy { $0 < 100 }, "\(erased)")
        await store.eraseInk(nil, in: id)
        // Ảnh tạo lại từ bản gốc đã nén nên lệch đôi chút so với lúc vừa quét.
        for (restored, original) in zip(try bluePixels(), before) {
            XCTAssertEqual(Double(restored) / Double(original), 1, accuracy: 0.1)
        }
        XCTAssertNil(store.busyMessage)
        XCTAssertNil(store.errorMessage)
    }
}
