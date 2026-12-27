import SwiftUI

/// What the pairing page opens with: the scanner, or the code of a pasted or opened link.
struct PairingStart: Identifiable {
  let id = UUID()
  var link: String?
}

/// Adding a host: the scanner, then waiting for the computer to confirm, then the page that says
/// it was added, or why it was not. The welcome pages and the tabs open it full screen, as does a
/// pairing link another app opens.
struct PairingView: View {
  @State private var model: PairingModel
  /// A pairing link, or its code, pasted or opened before the scanner opened.
  private let link: String?
  /// The onboarding's way, which draws the added page as its step.
  private let onboarding: OnboardingWay?
  /// Right as the page that says the computer was added is done with, before `close`.
  private let added: () -> Void
  let close: () -> Void

  init(
    app: AppModel, link: String? = nil, onboarding: OnboardingWay? = nil, added: @escaping () -> Void = {},
    close: @escaping () -> Void
  ) {
    _model = State(initialValue: PairingModel(app: app))
    self.link = link
    self.onboarding = onboarding
    self.added = added
    self.close = close
  }

  var body: some View {
    Group {
      switch model.step {
      case .scanning:
        ScannerView(model: model) {
          model.cancel()
          close()
        }
      case .connecting, .confirming:
        ConfirmOnComputerView(model: model) {
          model.cancel()
          close()
        }
      case .failed(let error):
        PairingFailureView(model: model, error: error, close: close)
      case .added(let host):
        AddedHostView(host: host, onboarding: onboarding) {
          added()
          close()
        }
      }
    }
    .kettuProtectedSurface()
    .onDisappear { model.cancel() }
    .task {
      #if DEBUG
        if PairingGallery.isOn && PairingGallery.page == "scan" {
          return model.showGallery(.failed(.closing(.otherAccount)))
        }
      #endif
      if let link { model.read(link) }
    }
  }
}
