import UIKit
import XCTest
@testable import QuetTaiLieu

final class ImagingTests: XCTestCase {
    /// Trang ngả vàng, có bóng mờ dần và một mép bóng gắt cắt chéo qua chữ.
    func testShadowIsRemovedWhileInkAndStampSurvive() {
        let width = 700, height = 980
        enum Kind { case paper, ink, stamp }
        func kind(_ x: Int, _ y: Int) -> Kind {
            if (440..<480).contains(x), (700..<740).contains(y) { return .stamp }
            if y > 120, y < 900, x > 60, x < 640, y % 24 < 3, x % 40 < 28 { return .ink }
            return .paper
        }
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                var light = 1 - 0.4 * Double(y) / Double(height)
                let distance = Double(x) * 0.8 + Double(y) * 0.6 - 700
                light *= 1 - 0.42 / (1 + exp(-distance / 7))
                let color: [Double]
                switch kind(x, y) {
                case .paper: color = [238, 232, 216]
                case .ink: color = [45, 45, 58]
                case .stamp: color = [205, 45, 50]
                }
                for channel in 0..<3 {
                    bytes[(y * width + x) * 4 + channel] = UInt8(color[channel] * light)
                }
            }
        }

        bytes.withUnsafeMutableBufferPointer { buffer in
            PaperCleaner.process(
                pixels: buffer.baseAddress!, width: width, height: height,
                bytesPerRow: width * 4, output: .color
            )
        }

        var paper = 0, dirtyPaper = 0, ink = 0, lostInk = 0, stamp = 0, lostStamp = 0
        for y in 0..<height {
            for x in 0..<width {
                let offset = (y * width + x) * 4
                let red = Int(bytes[offset]), green = Int(bytes[offset + 1]), blue = Int(bytes[offset + 2])
                switch kind(x, y) {
                case .paper:
                    paper += 1
                    if min(red, green, blue) < 235 { dirtyPaper += 1 }
                case .ink:
                    ink += 1
                    if max(red, green, blue) > 150 { lostInk += 1 }
                case .stamp:
                    stamp += 1
                    if red < 150 || green > 100 || blue > 100 { lostStamp += 1 }
                }
            }
        }
        XCTAssertLessThan(Double(dirtyPaper) / Double(paper), 0.01, "nền giấy chưa trắng đều")
        XCTAssertLessThan(Double(lostInk) / Double(ink), 0.01, "mất nét chữ")
        XCTAssertLessThan(Double(lostStamp) / Double(stamp), 0.05, "con dấu bị sai màu")
    }

    func testRotationIsClockwise() throws {
        let image = TestImages.draw(CGSize(width: 300, height: 200)) { context in
            context.setFillColor(UIColor.white.cgColor)
            context.fill(CGRect(x: 0, y: 0, width: 300, height: 200))
            context.setFillColor(UIColor.red.cgColor)
            context.fill(CGRect(x: 0, y: 0, width: 100, height: 100))
        }
        let rotated = try XCTUnwrap(
            ImageProcessor.render(original: image, quad: nil, quarterTurns: 1, filter: .original)
        )
        XCTAssertEqual(rotated.width, 200)
        XCTAssertEqual(rotated.height, 300)
        // Góc trên trái phải chuyển sang góc trên phải.
        XCTAssertLessThan(TestImages.color(of: rotated, x: 0.9, y: 0.1).green, 100)
        XCTAssertGreaterThan(TestImages.color(of: rotated, x: 0.1, y: 0.1).green, 200)
    }

    private let tilted = Quad(
        topLeft: CGPoint(x: 0.22, y: 0.15), topRight: CGPoint(x: 0.80, y: 0.20),
        bottomRight: CGPoint(x: 0.84, y: 0.86), bottomLeft: CGPoint(x: 0.16, y: 0.80)
    )

    /// Tờ giấy trắng nằm nghiêng trên mặt bàn tối.
    private func photoOfPaper() -> CGImage {
        let size = CGSize(width: 1200, height: 1600)
        return TestImages.draw(size) { context in
            context.setFillColor(UIColor(red: 0.25, green: 0.18, blue: 0.12, alpha: 1).cgColor)
            context.fill(CGRect(origin: .zero, size: size))
            context.setFillColor(UIColor(white: 0.95, alpha: 1).cgColor)
            context.addLines(between: tilted.corners.map { CGPoint(x: $0.x * size.width, y: $0.y * size.height) })
            context.closePath()
            context.fillPath()
        }
    }

    func testPerspectiveCorrectionKeepsOnlyThePaper() throws {
        let page = try XCTUnwrap(
            ImageProcessor.render(original: photoOfPaper(), quad: tilted, quarterTurns: 0, filter: .original)
        )
        for (x, y) in [(0.03, 0.03), (0.97, 0.03), (0.97, 0.97), (0.03, 0.97), (0.5, 0.5)] {
            XCTAssertGreaterThan(TestImages.color(of: page, x: x, y: y).green, 200, "còn dính nền tại \(x), \(y)")
        }
    }

    /// Mọi kiểu màu đều không được để lộ vệt tối ở rìa trang đã nắn phẳng.
    func testFlattenedPageHasNoDarkBorder() throws {
        let white = TestImages.draw(CGSize(width: 1200, height: 1600)) { context in
            context.setFillColor(UIColor.white.cgColor)
            context.fill(CGRect(x: 0, y: 0, width: 1200, height: 1600))
        }
        for filter in PageFilter.allCases {
            for turns in 0..<4 {
                let page = TestImages.pixels(of: try XCTUnwrap(
                    ImageProcessor.render(original: white, quad: tilted, quarterTurns: turns, filter: filter)
                ))
                let dark = stride(from: 0, to: page.bytes.count, by: 4).filter { page.bytes[$0] < 230 }.count
                XCTAssertEqual(dark, 0, "\(filter), xoay \(turns)")
            }
        }
    }

    func testPaperEdgesAreDetected() throws {
        let found = try XCTUnwrap(ImageProcessor.detectQuad(in: photoOfPaper()))
        for (actual, expected) in zip(found.corners, tilted.corners) {
            XCTAssertEqual(actual.x, expected.x, accuracy: 0.05)
            XCTAssertEqual(actual.y, expected.y, accuracy: 0.05)
        }
    }

    func testCrossedCornersAreRejected() {
        var quad = Quad.full
        XCTAssertTrue(quad.isUsable)
        swap(&quad.topLeft, &quad.topRight)
        XCTAssertFalse(quad.isUsable)
    }
}
