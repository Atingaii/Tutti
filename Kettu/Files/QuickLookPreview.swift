import QuickLook
import SwiftUI
import UIKit

/// Native iOS QuickLook preview for downloaded remote documents (PDF, Office, iWork, RTF, audio, etc.).
struct QuickLookPreview: UIViewControllerRepresentable {
  let url: URL

  func makeCoordinator() -> Coordinator { Coordinator(url: url) }

  func makeUIViewController(context: Context) -> QLPreviewController {
    let controller = QLPreviewController()
    controller.dataSource = context.coordinator
    return controller
  }

  func updateUIViewController(_ controller: QLPreviewController, context: Context) {
    if context.coordinator.url != url {
      context.coordinator.url = url
      controller.reloadData()
    }
  }

  final class Coordinator: NSObject, QLPreviewControllerDataSource {
    var url: URL

    init(url: URL) { self.url = url }

    func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }

    func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> any QLPreviewItem {
      url as NSURL
    }
  }
}

/// Presents the native iOS share/export sheet (`UIActivityViewController`) for a downloaded local file URL.
struct ActivityShareSheet: UIViewControllerRepresentable {
  let url: URL
  /// Held until the share sheet goes, for a file that has to last as long as the share does.
  var keeping: AnyObject?

  func makeUIViewController(context: Context) -> UIActivityViewController {
    let sheet = UIActivityViewController(activityItems: [url], applicationActivities: nil)
    if let keeping {
      sheet.completionWithItemsHandler = { _, _, _, _ in withExtendedLifetime(keeping) {} }
    }
    return sheet
  }

  func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

/// Identifiable wrapper so a downloaded temp URL can drive `.sheet(item:)`.
struct SharedFileItem: Identifiable, Hashable {
  let id = UUID()
  let url: URL
  let name: String
}
