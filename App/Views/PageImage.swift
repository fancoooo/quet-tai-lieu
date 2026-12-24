import SwiftUI
import UIKit

/// Ảnh trang được đọc nền và nhớ tạm, tự làm mới khi trang được chỉnh sửa.
struct PageImage: View {
    @EnvironmentObject private var store: DocumentStore

    let documentID: UUID
    let page: ScanPage
    var maxDimension = 600

    @State private var image: UIImage?

    private static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 120
        return cache
    }()

    private var key: String { "\(page.id)-\(page.revision)-\(maxDimension)" }

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image).resizable().scaledToFit()
            } else {
                Color(.secondarySystemBackground)
            }
        }
        .task(id: key) { await load() }
    }

    private func load() async {
        let key = self.key
        if let cached = Self.cache.object(forKey: key as NSString) {
            image = cached
            return
        }
        let url = store.files.result(documentID, page.id)
        let size = maxDimension
        let loaded = await Task.detached(priority: .userInitiated) {
            ImageProcessor.loadImage(at: url, maxDimension: size).map { UIImage(cgImage: $0) }
        }.value
        guard !Task.isCancelled, let loaded else { return }
        Self.cache.setObject(loaded, forKey: key as NSString)
        image = loaded
    }
}

/// Lớp phủ báo đang bận, chặn thao tác cho đến khi xong.
struct BusyOverlay: ViewModifier {
    let message: String?

    func body(content: Content) -> some View {
        content
            .disabled(message != nil)
            .overlay {
                if let message {
                    ZStack {
                        Color.black.opacity(0.25).ignoresSafeArea()
                        VStack(spacing: 14) {
                            ProgressView().controlSize(.large)
                            Text(message).font(.callout)
                        }
                        .padding(24)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                    }
                }
            }
            .animation(.easeOut(duration: 0.15), value: message)
    }
}
