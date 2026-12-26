import SwiftUI

/// Xem lớn một trang, đổi kiểu màu, xoay, cắt lại, xoá chữ viết tay.
struct PageEditor: View {
    @EnvironmentObject private var store: DocumentStore
    @Environment(\.dismiss) private var dismiss

    let documentID: UUID
    let pageID: UUID

    @State private var showsCrop = false
    @State private var showsErase = false
    @State private var confirmsDelete = false
    @State private var editFailed = false
    @State private var zoom: CGFloat = 1
    @GestureState private var pinch: CGFloat = 1

    private var page: ScanPage? {
        store.document(documentID)?.pages.first { $0.id == pageID }
    }

    var body: some View {
        NavigationStack {
            Group {
                if let page { editor(page) } else { Color.clear }
            }
            .navigationTitle("Chỉnh trang")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Xoá", systemImage: "trash", role: .destructive) { confirmsDelete = true }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Xong") { dismiss() }
                }
            }
        }
        .modifier(BusyOverlay(message: store.busyMessage))
        .alert("Không chỉnh được trang này", isPresented: $editFailed) {
            Button("Đóng", role: .cancel) {}
        } message: {
            Text("Trang vẫn giữ nguyên như trước. Bạn hãy thử lại.")
        }
        .confirmationDialog("Xoá trang này?", isPresented: $confirmsDelete, titleVisibility: .visible) {
            Button("Xoá trang", role: .destructive) {
                dismiss()
                store.deletePage(pageID, in: documentID)
            }
            Button("Huỷ", role: .cancel) {}
        }
    }

    private func editor(_ page: ScanPage) -> some View {
        VStack(spacing: 0) {
            GeometryReader { proxy in
                let scale = min(5, max(1, zoom * pinch))
                ScrollView([.horizontal, .vertical]) {
                    PageImage(documentID: documentID, page: page, maxDimension: 2400)
                        .padding(12)
                        .frame(width: proxy.size.width * scale, height: proxy.size.height * scale)
                }
                .scrollIndicators(.hidden)
                .simultaneousGesture(
                    MagnifyGesture()
                        .updating($pinch) { value, state, _ in state = value.magnification }
                        .onEnded { value in zoom = min(5, max(1, zoom * value.magnification)) }
                )
                .onTapGesture(count: 2) {
                    withAnimation { zoom = zoom > 1 ? 1 : 2.5 }
                }
            }
            .background(Color(.systemGroupedBackground))

            VStack(spacing: 16) {
                Picker("Kiểu màu", selection: filterBinding(page)) {
                    ForEach(PageFilter.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)

                HStack {
                    tool("Xoay trái", "rotate.left") { rotate(by: 3) }
                    tool("Xoay phải", "rotate.right") { rotate(by: 1) }
                    tool("Cắt lại", "crop") { showsCrop = true }
                    tool("Xoá viết tay", "eraser") { showsErase = true }
                }
            }
            .padding()
            .background(.bar)
        }
        .fullScreenCover(isPresented: $showsCrop) {
            CropView(url: store.files.original(documentID, pageID), initial: page.quad ?? .full) { quad in
                edit { $0.quad = quad == .full ? nil : quad }
            }
        }
        .fullScreenCover(isPresented: $showsErase) { eraser(page) }
    }

    private func eraser(_ page: ScanPage) -> some View {
        EraseView(url: store.files.original(documentID, pageID), page: page) { erasure in
            edit { $0.erasure = erasure }
        }
    }

    private func tool(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: symbol).font(.title3)
                Text(title).font(.caption)
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
        }
    }

    private func filterBinding(_ page: ScanPage) -> Binding<PageFilter> {
        Binding(get: { page.filter }, set: { filter in edit { $0.filter = filter } })
    }

    private func rotate(by turns: Int) {
        edit { $0.quarterTurns = ($0.quarterTurns + turns) % 4 }
    }

    private func edit(_ change: @escaping (inout ScanPage) -> Void) {
        Task {
            if await !store.editPage(pageID, in: documentID, change) { editFailed = true }
        }
    }
}
