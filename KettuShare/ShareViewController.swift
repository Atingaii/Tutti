import KettuKit
import SwiftUI
import UIKit

/// The share sheet's page, which the extension's Info.plist names as its principal class.
final class ShareViewController: UIViewController {
  override func viewDidLoad() {
    super.viewDidLoad()
    let items = extensionContext?.inputItems as? [NSExtensionItem] ?? []
    let choices = AppGroup.container.flatMap { AppGroupFile.shareChoices(in: $0).read() }
    let model = ShareModel(choices: choices ?? ShareChoices(hosts: [], sessions: []))
    let hosting = UIHostingController(
      rootView: ShareView(model: model) { [weak self] saved in
        model.discard()
        self?.close(saved)
      })
    addChild(hosting)
    hosting.view.frame = view.bounds
    hosting.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    view.addSubview(hosting.view)
    hosting.didMove(toParent: self)
    Task { await model.load(items) }
  }

  private func close(_ saved: Bool) {
    if saved {
      extensionContext?.completeRequest(returningItems: nil)
    } else {
      extensionContext?.cancelRequest(withError: CocoaError(.userCancelled))
    }
  }
}
