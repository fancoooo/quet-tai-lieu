import PhotosUI
import SwiftUI
import VisionKit

/// Luồng thêm trang dùng chung: quét bằng camera hoặc chọn nhiều ảnh trong thư viện.
struct AddPages: ViewModifier {
    @EnvironmentObject private var store: DocumentStore

    @Binding var showsCamera: Bool
    @Binding var showsPhotos: Bool
    /// Tài liệu nhận thêm trang; `nil` thì tạo tài liệu mới.
    var documentID: UUID?
    var onAdded: (UUID) -> Void = { _ in }

    @State private var selection: [PhotosPickerItem] = []
    @State private var cameraError: String?

    func body(content: Content) -> some View {
        content
            .fullScreenCover(isPresented: $showsCamera, onDismiss: reportCameraError) {
                DocumentCamera(
                    onFinish: { scan in
                        showsCamera = false
                        if let scan { add(scan) }
                    },
                    onError: { error in
                        cameraError = "Không mở được camera: \(error.localizedDescription) "
                            + "Kiểm tra quyền Camera trong Cài đặt › Quét Tài Liệu."
                        showsCamera = false
                    }
                )
                .ignoresSafeArea()
            }
            .photosPicker(
                isPresented: $showsPhotos,
                selection: $selection,
                maxSelectionCount: 50,
                selectionBehavior: .ordered,
                matching: .images
            )
            .onChange(of: selection) { _, items in
                guard !items.isEmpty else { return }
                selection = []
                add(items)
            }
    }

    /// Chờ màn hình camera đóng hẳn rồi mới báo lỗi, nếu không hộp thoại sẽ không hiện được.
    private func reportCameraError() {
        guard let cameraError else { return }
        store.errorMessage = cameraError
        self.cameraError = nil
    }

    private func add(_ scan: VNDocumentCameraScan) {
        Task {
            let id = await store.addPages(count: scan.pageCount, to: documentID, detectEdges: false) { index in
                ImageProcessor.upright(scan.imageOfPage(at: index))
            }
            if let id { onAdded(id) }
        }
    }

    private func add(_ items: [PhotosPickerItem]) {
        Task {
            let id = await store.addPages(count: items.count, to: documentID, detectEdges: true) { index in
                guard let data = try? await items[index].loadTransferable(type: Data.self) else { return nil }
                return await Task.detached(priority: .userInitiated) {
                    ImageProcessor.loadImage(from: data)
                }.value
            }
            if let id { onAdded(id) }
        }
    }
}
