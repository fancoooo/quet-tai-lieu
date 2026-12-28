import SwiftUI
import UIKit

/// Xoá chữ viết tay: tự xoá theo loại bút, rồi tô tay để xoá thêm hoặc lấy lại chỗ xoá nhầm.
struct EraseView: View {
    private enum Tool: String, CaseIterable, Identifiable {
        case look, erase, restore

        var id: String { rawValue }

        var title: String {
            switch self {
            case .look: return "Xem"
            case .erase: return "Bút xoá"
            case .restore: return "Lấy lại"
            }
        }
    }

    @Environment(\.dismiss) private var dismiss

    let url: URL
    let page: ScanPage
    let onDone: (Erasure?) -> Void

    @State private var erasure: Erasure
    @State private var original: CGImage?
    @State private var preview: UIImage?
    @State private var isRendering = false
    @State private var failed = false

    @State private var tool = Tool.look
    @State private var brushSize: CGFloat = 26
    /// Nét đang tô, toạ độ 0...1 trên trang.
    @State private var stroke: [CGPoint] = []
    @State private var isPinching = false
    @State private var zoom: CGFloat = 1
    @GestureState private var pinch: CGFloat = 1

    private static let space = "erase"

    init(url: URL, page: ScanPage, onDone: @escaping (Erasure?) -> Void) {
        self.url = url
        self.page = page
        self.onDone = onDone
        // Lần đầu mở thì thử ngay với mực xanh, loại bút hay gặp nhất.
        _erasure = State(initialValue: page.erasure ?? Erasure(colors: [.blue]))
    }

    private var geometry: PageGeometry {
        PageGeometry(quad: page.quad, quarterTurns: page.quarterTurns)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                GeometryReader { proxy in
                    if let preview {
                        board(preview, in: proxy.size)
                    } else {
                        ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .background(Color(.systemGroupedBackground))
                .overlay(alignment: .top) {
                    if isRendering, preview != nil {
                        ProgressView()
                            .padding(10)
                            .background(.regularMaterial, in: Circle())
                            .padding(.top, 8)
                    }
                }
                controls
            }
            .navigationTitle("Xoá viết tay")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Huỷ") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Xong") {
                        dismiss()
                        onDone(erasure.isEmpty ? nil : erasure)
                    }
                    .disabled(preview == nil)
                }
            }
        }
        .task(id: erasure) { await render() }
        .alert("Không mở được trang này", isPresented: $failed) {
            Button("Đóng", role: .cancel) { dismiss() }
        }
    }

    // MARK: - Ảnh trang

    private func board(_ image: UIImage, in area: CGSize) -> some View {
        let fit = min((area.width - 24) / image.size.width, (area.height - 24) / image.size.height)
        let scale = max(0.01, fit) * min(6, max(1, zoom * pinch))
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)

        return ScrollView([.horizontal, .vertical]) {
            canvas(image, size: size)
                .padding(12)
                .frame(minWidth: area.width, minHeight: area.height)
        }
        .scrollIndicators(.hidden)
        .scrollDisabled(tool != .look)
        .simultaneousGesture(
            MagnifyGesture()
                .updating($pinch) { value, state, _ in state = value.magnification }
                .onChanged { _ in
                    // Chụm hai ngón để phóng to thì không phải là đang tô.
                    isPinching = true
                    stroke = []
                }
                .onEnded { value in
                    zoom = min(6, max(1, zoom * value.magnification))
                    isPinching = false
                }
        )
    }

    private func canvas(_ image: UIImage, size: CGSize) -> some View {
        let line = Path { path in
            let points = stroke.map { CGPoint(x: $0.x * size.width, y: $0.y * size.height) }
            guard let first = points.first else { return }
            path.move(to: first)
            path.addLine(to: first)
            path.addLines(points)
        }

        return ZStack {
            Image(uiImage: image).resizable()
            line.stroke(
                tool == .restore ? Color.green.opacity(0.4) : Color.red.opacity(0.4),
                style: StrokeStyle(lineWidth: brushSize, lineCap: .round, lineJoin: .round)
            )
        }
        .frame(width: size.width, height: size.height)
        .contentShape(Rectangle())
        .coordinateSpace(.named(Self.space))
        .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.space))
                .onChanged { value in
                    guard !isPinching else { return }
                    stroke.append(
                        CGPoint(x: value.location.x / size.width, y: value.location.y / size.height)
                    )
                }
                .onEnded { _ in finishStroke(canvasWidth: size.width) },
            including: tool == .look ? .subviews : .all
        )
    }

    private func finishStroke(canvasWidth: CGFloat) {
        defer { stroke = [] }
        guard !stroke.isEmpty, tool != .look, let preview, let original else { return }
        let geometry = self.geometry
        // Một điểm trên trang đã nắn phẳng xấp xỉ một điểm trên ảnh gốc.
        let pagePixels = brushSize / canvasWidth * preview.size.width
        erasure.strokes.append(
            BrushStroke(
                points: stroke.map(geometry.toOriginal),
                width: pagePixels / CGFloat(max(original.width, original.height)),
                restores: tool == .restore
            )
        )
    }

    /// Tạo ảnh xem trước ở cỡ nhỏ hơn bản lưu, để thấy kết quả ngay sau mỗi nét tô.
    private func render() async {
        isRendering = true
        let url = self.url
        let loaded = original
        var edited = page
        edited.erasure = erasure
        let target = edited
        let result = await Task.detached(priority: .userInitiated) { () -> (source: CGImage, image: CGImage)? in
            guard
                let source = loaded ?? ImageProcessor.loadImage(at: url, maxDimension: 2000),
                let image = ImageProcessor.render(
                    original: source, quad: target.quad, quarterTurns: target.quarterTurns,
                    filter: target.filter, erasure: target.erasure
                )
            else { return nil }
            return (source, image)
        }.value
        guard !Task.isCancelled else { return }
        isRendering = false
        guard let result else {
            failed = true
            return
        }
        original = result.source
        preview = UIImage(cgImage: result.image)
    }

    // MARK: - Thanh công cụ

    private var controls: some View {
        VStack(spacing: 14) {
            HStack(spacing: 8) {
                ForEach(InkColor.allCases) { color in
                    Toggle(color.title, isOn: binding(for: color))
                        .toggleStyle(.button)
                        .buttonStyle(.bordered)
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.8)

            Picker("Công cụ", selection: $tool) {
                ForEach(Tool.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)

            HStack(spacing: 12) {
                if tool == .look {
                    Text(hint)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    Image(systemName: "circle.fill").font(.system(size: 8))
                    Slider(value: $brushSize, in: 8...70).accessibilityLabel("Cỡ bút")
                    Image(systemName: "circle.fill").font(.system(size: 18))
                }
                Button("Hoàn tác", systemImage: "arrow.uturn.backward") { erasure.strokes.removeLast() }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.bordered)
                    .disabled(erasure.strokes.isEmpty)
            }
            .frame(minHeight: 44)
        }
        .padding()
        .background(.bar)
    }

    private var hint: String {
        erasure.colors.contains(.black)
            ? "Bút đen giống màu chữ in nên có thể nhầm: xem kỹ, tô Lấy lại chỗ mất, tô Bút xoá chỗ sót."
            : "Chọn loại bút cần xoá. Còn sót thì tô bằng Bút xoá. Chụm hai ngón để phóng to."
    }

    private func binding(for color: InkColor) -> Binding<Bool> {
        Binding(
            get: { erasure.colors.contains(color) },
            set: { isOn in
                if isOn { erasure.colors.insert(color) } else { erasure.colors.remove(color) }
            }
        )
    }
}
