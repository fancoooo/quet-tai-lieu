import SwiftUI

struct DocumentView: View {
    @EnvironmentObject private var store: DocumentStore

    let documentID: UUID

    private enum Sheet: Identifiable {
        case share([URL]), mail(URL), text

        var id: String {
            switch self {
            case .share(let urls): return "share-\(urls.first?.absoluteString ?? "")"
            case .mail(let url): return "mail-\(url.absoluteString)"
            case .text: return "text"
            }
        }
    }

    @State private var sheet: Sheet?
    @State private var showsCamera = false
    @State private var showsPhotos = false
    @State private var showsRename = false
    @State private var showsErase = false
    @State private var newTitle = ""
    @State private var openedPage: ScanPage?

    private let columns = [GridItem(.flexible(), spacing: 16), GridItem(.flexible(), spacing: 16)]

    var body: some View {
        if let document = store.document(documentID) {
            pages(of: document)
        } else {
            ContentUnavailableView("Không tìm thấy tài liệu", systemImage: "doc.questionmark")
        }
    }

    private func pages(of document: ScanDocument) -> some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: 20) {
                ForEach(Array(document.pages.enumerated()), id: \.element.id) { index, page in
                    cell(page, at: index, count: document.pages.count)
                }
            }
            .padding()

            if !document.isTextReady {
                Label("Đang nhận dạng chữ…", systemImage: "text.viewfinder")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.bottom)
            }
        }
        .overlay {
            if document.pages.isEmpty {
                ContentUnavailableView("Tài liệu trống", systemImage: "doc", description: Text("Bấm dấu + để thêm trang."))
            }
        }
        .navigationTitle(document.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { documentToolbar(document) }
        .safeAreaInset(edge: .bottom) { shareBar(document) }
        .modifier(AddPages(showsCamera: $showsCamera, showsPhotos: $showsPhotos, documentID: documentID))
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .share(let urls):
                ShareSheet(items: urls).presentationDetents([.medium, .large]).ignoresSafeArea()
            case .mail(let url):
                MailComposer(subject: document.title, attachment: url) { self.sheet = nil }.ignoresSafeArea()
            case .text:
                RecognizedTextView(documentID: documentID)
            }
        }
        .fullScreenCover(item: $openedPage) { PageEditor(documentID: documentID, pageID: $0.id) }
        .confirmationDialog(
            "Xoá chữ viết tay ở mọi trang", isPresented: $showsErase, titleVisibility: .visible
        ) {
            Button("Xoá bút xanh") { eraseInk([.blue]) }
            Button("Xoá bút xanh và bút đen") { eraseInk([.blue, .black]) }
            Button("Xoá bút xanh, đen và đỏ") { eraseInk([.blue, .black, .red]) }
            Button("Lấy lại chữ viết tay") { eraseInk(nil) }
            Button("Huỷ", role: .cancel) {}
        } message: {
            Text("Bút đen giống màu chữ in nên có thể nhầm: hãy xem lại từng trang, chỗ nào sai thì mở "
                + "Xoá viết tay để sửa. Xoá bút đỏ sẽ xoá cả con dấu đỏ.")
        }
        .alert("Đổi tên tài liệu", isPresented: $showsRename) {
            TextField("Tên tài liệu", text: $newTitle)
            Button("Lưu") { store.rename(documentID, to: newTitle) }
            Button("Huỷ", role: .cancel) {}
        }
    }

    private func cell(_ page: ScanPage, at index: Int, count: Int) -> some View {
        Button { openedPage = page } label: {
            VStack(spacing: 8) {
                PageImage(documentID: documentID, page: page)
                    .frame(height: 220)
                    .shadow(color: .black.opacity(0.18), radius: 4, y: 2)
                Text("Trang \(index + 1)").font(.footnote).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // Kéo thả trang này lên trang khác để đổi thứ tự.
        .draggable(page.id.uuidString)
        .dropDestination(for: String.self) { items, _ in
            guard let dragged = items.first.flatMap(UUID.init(uuidString:)), dragged != page.id else { return false }
            withAnimation { store.movePage(dragged, in: documentID, to: index) }
            return true
        }
        .contextMenu {
            if index > 0 {
                Button("Chuyển lên trước", systemImage: "arrow.left") {
                    withAnimation { store.movePage(page.id, in: documentID, to: index - 1) }
                }
            }
            if index < count - 1 {
                Button("Chuyển ra sau", systemImage: "arrow.right") {
                    withAnimation { store.movePage(page.id, in: documentID, to: index + 1) }
                }
            }
            Button("Xoá trang", systemImage: "trash", role: .destructive) {
                withAnimation { store.deletePage(page.id, in: documentID) }
            }
        }
    }

    @ToolbarContentBuilder
    private func documentToolbar(_ document: ScanDocument) -> some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            Menu("Thêm trang", systemImage: "plus") {
                Button("Quét bằng camera", systemImage: "camera.viewfinder") { showsCamera = true }
                    .disabled(!DocumentCamera.isSupported)
                Button("Chọn từ thư viện ảnh", systemImage: "photo.on.rectangle") { showsPhotos = true }
            }
            Menu("Tuỳ chọn", systemImage: "ellipsis.circle") {
                Button("Đổi tên", systemImage: "pencil") {
                    newTitle = document.title
                    showsRename = true
                }
                Button("Xoá chữ viết tay", systemImage: "eraser") { showsErase = true }
                    .disabled(document.pages.isEmpty)
                Button("Nhận dạng chữ lại", systemImage: "arrow.clockwise") { store.recognizeAgain(documentID) }
                Divider()
                Button("Gửi file văn bản (.txt)", systemImage: "doc.plaintext") {
                    if let url = store.exportText(documentID) { sheet = .share([url]) }
                }
                .disabled(!document.isTextReady)
                Button("Gửi ảnh (.jpg)", systemImage: "photo") {
                    let urls = store.exportImages(documentID)
                    if !urls.isEmpty { sheet = .share(urls) }
                }
            }
        }
    }

    private func shareBar(_ document: ScanDocument) -> some View {
        HStack(spacing: 12) {
            Button { sheet = .text } label: {
                Label("Chữ", systemImage: "text.viewfinder").frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)

            Button { export(byMail: true) } label: {
                Label("Email", systemImage: "envelope").frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)

            Button { export(byMail: false) } label: {
                Label("Gửi PDF", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
        }
        .lineLimit(1)
        .controlSize(.large)
        .padding(.horizontal)
        .padding(.vertical, 10)
        .background(.bar)
        .disabled(document.pages.isEmpty)
    }

    private func eraseInk(_ colors: Set<InkColor>?) {
        Task { await store.eraseInk(colors, in: documentID) }
    }

    private func export(byMail: Bool) {
        if byMail, !MailComposer.isAvailable {
            store.errorMessage = "iPhone chưa có tài khoản trong ứng dụng Mail. Hãy thêm tài khoản, "
                + "hoặc bấm Gửi PDF rồi chọn Gmail hay ứng dụng thư bạn dùng."
            return
        }
        Task {
            guard let url = await store.exportPDF(documentID) else { return }
            sheet = byMail ? .mail(url) : .share([url])
        }
    }
}
