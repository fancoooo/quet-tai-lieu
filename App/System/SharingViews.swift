import MessageUI
import SwiftUI
import UIKit

/// Bảng chia sẻ của iOS: Zalo, Mail, Messenger, AirDrop, Lưu vào Tệp…
struct ShareSheet: UIViewControllerRepresentable {
    let items: [URL]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

/// Màn hình soạn thư với file PDF đính kèm sẵn.
struct MailComposer: UIViewControllerRepresentable {
    static var isAvailable: Bool { MFMailComposeViewController.canSendMail() }

    let subject: String
    let attachment: URL
    let onFinish: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onFinish: onFinish) }

    func makeUIViewController(context: Context) -> MFMailComposeViewController {
        let controller = MFMailComposeViewController()
        controller.mailComposeDelegate = context.coordinator
        controller.setSubject(subject)
        if let data = try? Data(contentsOf: attachment) {
            controller.addAttachmentData(
                data, mimeType: "application/pdf", fileName: attachment.lastPathComponent
            )
        }
        return controller
    }

    func updateUIViewController(_ controller: MFMailComposeViewController, context: Context) {}

    final class Coordinator: NSObject, MFMailComposeViewControllerDelegate {
        private let onFinish: () -> Void

        init(onFinish: @escaping () -> Void) { self.onFinish = onFinish }

        func mailComposeController(
            _ controller: MFMailComposeViewController,
            didFinishWith result: MFMailComposeResult,
            error: Error?
        ) {
            onFinish()
        }
    }
}
