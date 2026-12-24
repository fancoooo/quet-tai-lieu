import SwiftUI
import UIKit

/// Chữ đã nhận dạng của cả tài liệu; bôi đen được từng đoạn để sao chép.
struct RecognizedTextView: View {
    @EnvironmentObject private var store: DocumentStore
    @Environment(\.dismiss) private var dismiss

    let documentID: UUID
    @State private var copied = false

    var body: some View {
        let document = store.document(documentID)
        let text = document?.fullText ?? ""
        let hasText = document?.pages.contains { !$0.text.isEmpty } ?? false

        NavigationStack {
            Group {
                if document?.isTextReady == false {
                    ProgressView("Đang nhận dạng chữ…")
                } else if hasText {
                    SelectableText(text: text)
                } else {
                    ContentUnavailableView(
                        "Không thấy chữ nào",
                        systemImage: "text.magnifyingglass",
                        description: Text("Thử chụp lại rõ hơn hoặc đổi ngôn ngữ trong Cài đặt.")
                    )
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle("Chữ trong tài liệu")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Đóng") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(copied ? "Đã chép" : "Chép tất cả") {
                        UIPasteboard.general.string = text
                        copied = true
                    }
                    .disabled(!hasText)
                }
            }
        }
    }
}

private struct SelectableText: UIViewRepresentable {
    let text: String

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.isEditable = false
        view.font = .preferredFont(forTextStyle: .body)
        view.adjustsFontForContentSizeCategory = true
        view.textContainerInset = UIEdgeInsets(top: 16, left: 12, bottom: 16, right: 12)
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        if view.text != text { view.text = text }
    }
}
