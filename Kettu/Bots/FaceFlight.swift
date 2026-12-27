import KettuKit
import SwiftUI
import UIKit

/// Carries a Bot's face between its row on Home and the top of its chat: opening the chat, the face
/// flies up from the row and grows, and going back it flies down into the row again, under the
/// finger when the page is swiped away. Both pages leave their own face out while it is in the air.
@MainActor @Observable
final class FaceFlight {
  static let shared = FaceFlight()

  /// Whose face is in the air.
  private(set) var flying: String?
  @ObservationIgnored private var rows: [String: Weak] = [:]
  @ObservationIgnored private var flyer: UIHostingController<BotAvatarView>?
  @ObservationIgnored private var flight = 0

  private struct Weak {
    weak var view: UIView?
  }

  static func key(_ host: HostModel, _ botId: String) -> String { "\(host.id)/\(botId)" }

  fileprivate func setRow(_ view: UIView, _ key: String) { rows[key] = Weak(view: view) }

  fileprivate func dropRow(_ view: UIView, _ key: String) {
    if rows[key]?.view === view { rows[key] = nil }
  }

  /// The row's face on `page`, in the page's own space. Nil when it is scrolled away.
  private func row(_ key: String, on page: UIViewController?) -> CGRect? {
    guard let page = page?.viewIfLoaded, let view = rows[key]?.view, view.isDescendant(of: page) else { return nil }
    let frame = view.convert(view.bounds, to: page)
    let shown = page.bounds.inset(by: UIEdgeInsets(top: 90, left: 0, bottom: 84, right: 0))
    return frame.width > 0 && shown.contains(CGPoint(x: frame.midX, y: frame.midY)) ? frame : nil
  }

  /// The chat comes in over Home.
  fileprivate func open(_ key: String, _ face: BotAvatarView, to view: UIView, on nav: UINavigationController) {
    guard let coordinator = nav.transitionCoordinator, !UIAccessibility.isReduceMotionEnabled,
      let start = row(key, on: coordinator.viewController(forKey: .from))
    else { return }
    let end = view.convert(view.bounds, to: nav.view)
    let id = take(off: key, face, on: nav, at: start)
    // SwiftUI adds the page with animations off, so the flight starts a turn later.
    DispatchQueue.main.async {
      guard self.flight == id, self.flying != nil else { return }
      UIView.animate(
        withDuration: 0.46, delay: 0, usingSpringWithDamping: 0.8, initialSpringVelocity: 0,
        options: .allowUserInteraction
      ) {
        self.place(end)
      }
    }
    if !coordinator.animate(alongsideTransition: nil, completion: { _ in self.land(id) }) {
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { self.land(id) }
    }
  }

  /// The chat goes away and Home is under it.
  fileprivate func close(_ key: String, _ face: BotAvatarView, from view: UIView, on nav: UINavigationController) {
    guard let coordinator = nav.transitionCoordinator, !UIAccessibility.isReduceMotionEnabled,
      let end = row(key, on: coordinator.viewController(forKey: .to))
    else { return }
    let id = take(off: key, face, on: nav, at: view.convert(view.bounds, to: nav.view))
    coordinator.animateAlongsideTransition(in: nav.view) { _ in
      self.place(end)
    } completion: { _ in
      self.land(id)
    }
  }

  private func take(off key: String, _ face: BotAvatarView, on nav: UINavigationController, at start: CGRect) -> Int {
    let now = flyer.flatMap { flying == key ? $0.view.layer.presentation()?.frame : nil }
    flyer?.view.removeFromSuperview()
    let next = UIHostingController(rootView: face)
    next.safeAreaRegions = []
    next.view.backgroundColor = .clear
    next.view.isUserInteractionEnabled = false
    next.view.accessibilityElementsHidden = true
    next.view.bounds = CGRect(x: 0, y: 0, width: face.size, height: face.size)
    nav.view.addSubview(next.view)
    flyer = next
    place(now ?? start)
    next.view.layoutIfNeeded()
    flight += 1
    flying = key
    return flight
  }

  private func place(_ frame: CGRect) {
    guard let view = flyer?.view else { return }
    let scale = frame.width / max(view.bounds.width, 1)
    view.transform = CGAffineTransform(scaleX: scale, y: scale)
    view.center = CGPoint(x: frame.midX, y: frame.midY)
  }

  private func land(_ id: Int) {
    guard id == flight, flying != nil else { return }
    flying = nil
    let view = flyer?.view
    flyer = nil
    // The pages draw their own face again first.
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { view?.removeFromSuperview() }
  }
}

/// A face that is left out while it is in the air.
private struct LeftOut: ViewModifier {
  let key: String

  func body(content: Content) -> some View {
    content.opacity(FaceFlight.shared.flying == key ? 0 : 1)
  }
}

extension View {
  /// The face in a Bot's row, from where it takes off.
  func faceRow(_ key: String) -> some View {
    modifier(LeftOut(key: key)).background { FaceRowSpot(key: key) }
  }

  /// The face at the top of a Bot's chat, where it lands.
  func faceHead(_ key: String, _ face: BotAvatarView) -> some View {
    modifier(LeftOut(key: key)).background { FaceHeadSpot(key: key, face: face) }
  }
}

private struct FaceRowSpot: UIViewRepresentable {
  let key: String

  final class Spot: UIView {
    var key = ""
  }

  func makeUIView(context: Context) -> Spot {
    let view = Spot()
    view.isUserInteractionEnabled = false
    return view
  }

  func updateUIView(_ view: Spot, context: Context) {
    if view.key != key { FaceFlight.shared.dropRow(view, view.key) }
    view.key = key
    FaceFlight.shared.setRow(view, key)
  }

  static func dismantleUIView(_ view: Spot, coordinator: ()) {
    FaceFlight.shared.dropRow(view, view.key)
  }
}

private struct FaceHeadSpot: UIViewControllerRepresentable {
  let key: String
  let face: BotAvatarView

  final class Spot: UIViewController {
    var key = ""
    var face: BotAvatarView?

    /// SwiftUI adds this once the page is already on its way in, so `animated` says nothing here.
    override func viewIsAppearing(_ animated: Bool) {
      super.viewIsAppearing(animated)
      guard let face, let nav = navigationController else { return }
      FaceFlight.shared.open(key, face, to: view, on: nav)
    }

    override func viewWillDisappear(_ animated: Bool) {
      super.viewWillDisappear(animated)
      guard animated, let face, let nav = navigationController ?? pages else { return }
      FaceFlight.shared.close(key, face, from: view, on: nav)
    }

    /// The stack the page was in, which it no longer names once it is on its way out.
    private weak var pages: UINavigationController?

    override func viewDidAppear(_ animated: Bool) {
      super.viewDidAppear(animated)
      pages = navigationController
    }
  }

  func makeUIViewController(context: Context) -> Spot {
    let spot = Spot()
    spot.view.isUserInteractionEnabled = false
    spot.view.backgroundColor = .clear
    return spot
  }

  func updateUIViewController(_ spot: Spot, context: Context) {
    spot.key = key
    spot.face = face
  }
}
