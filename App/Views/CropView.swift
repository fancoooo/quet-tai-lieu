import SwiftUI
import UIKit

/// Kéo bốn góc trên ảnh gốc để chọn lại vùng giấy.
struct CropView: View {
    @Environment(\.dismiss) private var dismiss

    let url: URL
    let onDone: (Quad) -> Void

    @State private var quad: Quad
    @State private var image: UIImage?
    @State private var notice: String?

    private static let space = "crop"
    private static let corners: [(path: WritableKeyPath<Quad, CGPoint>, name: String)] = [
        (\.topLeft, "Góc trên trái"), (\.topRight, "Góc trên phải"),
        (\.bottomRight, "Góc dưới phải"), (\.bottomLeft, "Góc dưới trái"),
    ]

    init(url: URL, initial: Quad, onDone: @escaping (Quad) -> Void) {
        self.url = url
        self.onDone = onDone
        _quad = State(initialValue: initial)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                GeometryReader { proxy in
                    if let image {
                        canvas(image, in: proxy.size)
                    } else {
                        ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .padding(28)

                VStack(spacing: 12) {
                    Text(notice ?? "Kéo bốn góc cho khớp với mép giấy.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    HStack(spacing: 12) {
                        Button("Tự tìm mép giấy", systemImage: "viewfinder") { detect() }
                        Button("Lấy cả ảnh", systemImage: "arrow.up.left.and.arrow.down.right") {
                            quad = .full
                            notice = nil
                        }
                    }
                    .buttonStyle(.bordered)
                    .disabled(image == nil)
                }
                .padding()
            }
            .navigationTitle("Cắt lại")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Huỷ") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Xong") {
                        dismiss()
                        onDone(quad)
                    }
                    .disabled(!quad.isUsable)
                }
            }
        }
        .task {
            let url = self.url
            image = await Task.detached(priority: .userInitiated) {
                ImageProcessor.loadImage(at: url, maxDimension: 2000).map { UIImage(cgImage: $0) }
            }.value
        }
    }

    private func canvas(_ image: UIImage, in area: CGSize) -> some View {
        let scale = min(area.width / image.size.width, area.height / image.size.height)
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let points = quad.corners.map { CGPoint(x: $0.x * size.width, y: $0.y * size.height) }
        let outline = Path { path in
            path.addLines(points)
            path.closeSubpath()
        }

        return ZStack {
            Image(uiImage: image).resizable()
            outline.fill(Color.accentColor.opacity(0.15))
            outline.stroke(quad.isUsable ? Color.accentColor : Color.red, lineWidth: 2)
            ForEach(0..<Self.corners.count, id: \.self) { index in
                handle(Self.corners[index].name)
                    .position(points[index])
                    .gesture(
                        DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.space))
                            .onChanged { value in
                                notice = nil
                                quad[keyPath: Self.corners[index].path] = CGPoint(
                                    x: min(1, max(0, value.location.x / size.width)),
                                    y: min(1, max(0, value.location.y / size.height))
                                )
                            }
                    )
            }
        }
        .frame(width: size.width, height: size.height)
        .coordinateSpace(.named(Self.space))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func handle(_ name: String) -> some View {
        Circle()
            .fill(.white)
            .overlay(Circle().stroke(Color.accentColor, lineWidth: 3))
            .frame(width: 24, height: 24)
            .frame(width: 56, height: 56)
            .contentShape(Circle())
            .accessibilityLabel(name)
    }

    private func detect() {
        guard let source = image?.cgImage else { return }
        Task {
            let found = await Task.detached(priority: .userInitiated) {
                ImageProcessor.detectQuad(in: source)
            }.value
            if let found {
                withAnimation { quad = found }
                notice = nil
            } else {
                notice = "Không tìm thấy mép giấy. Bạn hãy kéo bốn góc bằng tay."
            }
        }
    }
}
