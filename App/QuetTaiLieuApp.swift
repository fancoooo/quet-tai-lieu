import SwiftUI

@main
struct QuetTaiLieuApp: App {
    @StateObject private var store = DocumentStore()

    var body: some Scene {
        WindowGroup {
            LibraryView()
                .environmentObject(store)
                // Làm nốt những trang chưa nhận dạng xong ở lần mở trước.
                .task { store.recognizePendingPages() }
        }
    }
}
