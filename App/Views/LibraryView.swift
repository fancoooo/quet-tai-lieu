import SwiftUI

struct LibraryView: View {
    @EnvironmentObject private var store: DocumentStore

    @State private var path: [UUID] = []
    @State private var query = ""
    @State private var showsCamera = false
    @State private var showsPhotos = false
    @State private var showsSettings = false
    @State private var renaming: ScanDocument?
    @State private var newTitle = ""
    @State private var deleting: ScanDocument?

    /// Tìm theo tên và cả nội dung chữ, không phân biệt hoa thường và dấu.
    private var results: [ScanDocument] {
        let needle = query.trimmingCharacters(in: .whitespaces)
        guard !needle.isEmpty else { return store.documents }
        return store.documents.filter {
            $0.title.localizedStandardContains(needle) || $0.fullText.localizedStandardContains(needle)
        }
    }

    var body: some View {
        NavigationStack(path: $path) {
            content
                .navigationTitle("Tài liệu")
                .navigationDestination(for: UUID.self) { DocumentView(documentID: $0) }
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Cài đặt", systemImage: "gearshape") { showsSettings = true }
                    }
                }
                .safeAreaInset(edge: .bottom) { actionBar }
        }
        .modifier(AddPages(showsCamera: $showsCamera, showsPhotos: $showsPhotos) { path = [$0] })
        .modifier(BusyOverlay(message: store.busyMessage))
        .sheet(isPresented: $showsSettings) { SettingsView() }
        .alert("Đổi tên tài liệu", isPresented: isPresented($renaming), presenting: renaming) { document in
            TextField("Tên tài liệu", text: $newTitle)
            Button("Lưu") { store.rename(document.id, to: newTitle) }
            Button("Huỷ", role: .cancel) {}
        }
        .confirmationDialog(
            "Xoá tài liệu này?", isPresented: isPresented($deleting), titleVisibility: .visible, presenting: deleting
        ) { document in
            Button("Xoá", role: .destructive) { store.delete(document.id) }
            Button("Huỷ", role: .cancel) {}
        } message: { document in
            Text("“\(document.title)” gồm \(document.pages.count) trang sẽ bị xoá vĩnh viễn khỏi máy.")
        }
        .alert("Có lỗi xảy ra", isPresented: isPresented($store.errorMessage), presenting: store.errorMessage) { _ in
            Button("Đóng", role: .cancel) {}
        } message: { message in
            Text(message)
        }
    }

    @ViewBuilder
    private var content: some View {
        if store.documents.isEmpty {
            ContentUnavailableView(
                "Chưa có tài liệu",
                systemImage: "doc.viewfinder",
                description: Text("Bấm Quét để chụp giấy tờ, hoặc Chọn ảnh để gộp ảnh có sẵn thành PDF.")
            )
        } else {
            List(results) { document in
                NavigationLink(value: document.id) { DocumentRow(document: document) }
                    .swipeActions {
                        // Không dùng role .destructive ở đây vì hàng sẽ biến mất trước khi kịp xác nhận.
                        Button("Xoá") { deleting = document }.tint(.red)
                        Button("Đổi tên") { startRenaming(document) }
                    }
                    .contextMenu {
                        Button("Đổi tên", systemImage: "pencil") { startRenaming(document) }
                        Button("Xoá", systemImage: "trash", role: .destructive) { deleting = document }
                    }
            }
            .listStyle(.plain)
            .searchable(text: $query, prompt: "Tìm theo tên hoặc nội dung")
            .overlay {
                if results.isEmpty { ContentUnavailableView.search(text: query) }
            }
        }
    }

    private var actionBar: some View {
        HStack(spacing: 12) {
            Button { showsPhotos = true } label: {
                Label("Chọn ảnh", systemImage: "photo.on.rectangle").frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)

            Button {
                if DocumentCamera.isSupported {
                    showsCamera = true
                } else {
                    store.errorMessage = "Thiết bị này không hỗ trợ quét bằng camera. Hãy dùng Chọn ảnh."
                }
            } label: {
                Label("Quét", systemImage: "camera.viewfinder").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
        }
        .controlSize(.large)
        .padding(.horizontal)
        .padding(.vertical, 10)
        .background(.bar)
    }

    private func startRenaming(_ document: ScanDocument) {
        newTitle = document.title
        renaming = document
    }
}

/// Biến một giá trị tuỳ chọn thành cờ hiện/ẩn cho hộp thoại.
@MainActor
func isPresented<Value>(_ value: Binding<Value?>) -> Binding<Bool> {
    Binding(get: { value.wrappedValue != nil }, set: { if !$0 { value.wrappedValue = nil } })
}

private struct DocumentRow: View {
    let document: ScanDocument

    var body: some View {
        HStack(spacing: 14) {
            Group {
                if let page = document.pages.first {
                    PageImage(documentID: document.id, page: page, maxDimension: 240)
                } else {
                    Image(systemName: "doc").font(.title).foregroundStyle(.secondary)
                }
            }
            .frame(width: 54, height: 72)
            .background(Color(.secondarySystemBackground))
            .clipShape(RoundedRectangle(cornerRadius: 6))

            VStack(alignment: .leading, spacing: 4) {
                Text(document.title).font(.headline).lineLimit(2)
                Text("\(document.pages.count) trang · \(document.updatedAt.formatted(date: .numeric, time: .shortened))")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }
}
