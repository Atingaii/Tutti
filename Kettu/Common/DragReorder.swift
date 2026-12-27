import SwiftUI
import UIKit

/// Shared payload carried by an in-app drag session so drops only land among matching peers and
/// rapid boundary crossings do not ping-pong during the reorder spring animation.
@MainActor
private final class DragReorderPayload {
  let scope: String
  let id: String
  private var lastTarget: String?
  private var lastSwap: ContinuousClock.Instant?

  init(scope: String, id: String) {
    self.scope = scope
    self.id = id
  }

  /// Guards against oscillating back across the same pair while the list animates the swap.
  func shouldSwap(with target: String) -> Bool {
    guard target != id else { return false }
    let now = ContinuousClock.now
    if lastTarget == target, let lastSwap, now - lastSwap < .milliseconds(180) {
      return false
    }
    lastTarget = target
    lastSwap = now
    return true
  }
}

/// Attaches UIKit drag-and-drop (and an optional native context menu) to the enclosing `List` or
/// `Form` `UICollectionReusableView` (cell or section header).
///
/// SwiftUI's `.onDrag`/`.onDrop` inside `List` fails to deliver drops reliably on iOS and leaves
/// drag state stuck when a long press opens a context menu or cancels; `List` section headers also
/// ignore SwiftUI `.contextMenu`. Putting the UIKit interactions on the reusable view lets UIKit
/// coordinate taps, context menus, swipes, and live drag reordering cleanly, and guarantees
/// `didEndWith` clears state even if the cell scrolls away or is recycled mid-drag.
struct ListDragReorder: UIViewRepresentable {
  let scope: String
  let id: String
  let enabled: Bool
  var onDragging: (Bool) -> Void = { _ in }
  var contextMenu: (() -> UIMenu?)? = nil
  let onReorder: (String) -> Void

  func makeCoordinator() -> Coordinator { Coordinator(self) }

  func makeUIView(context: Context) -> Anchor {
    let view = Anchor()
    view.isUserInteractionEnabled = false
    context.coordinator.syncInteractions(on: view)
    return view
  }

  func updateUIView(_ view: Anchor, context: Context) {
    context.coordinator.parent = self
    context.coordinator.drag.isEnabled = enabled
    context.coordinator.syncInteractions(on: view)
  }

  static func dismantleUIView(_ view: Anchor, coordinator: Coordinator) { view.detach() }

  final class Anchor: UIView {
    var interactionsToAttach: [any UIInteraction] = [] {
      didSet { syncHost() }
    }
    private weak var host: UIView?
    private var attached: [any UIInteraction] = []

    override func didMoveToSuperview() {
      super.didMoveToSuperview()
      attach()
    }

    override func didMoveToWindow() {
      super.didMoveToWindow()
      attach()
    }

    private func attach() {
      guard window != nil else { return detach() }
      var next = superview
      while let view = next, !(view is UICollectionReusableView) { next = view.superview }
      guard next !== host else {
        syncHost()
        return
      }
      detach()
      host = next
      syncHost()
    }

    private func syncHost() {
      guard let host else { return }
      let desired = interactionsToAttach
      if attached.count == desired.count, zip(attached, desired).allSatisfy({ $0 === $1 }) {
        return
      }
      attached.forEach { host.removeInteraction($0) }
      attached = desired
      desired.forEach { host.addInteraction($0) }
    }

    func detach() {
      attached.forEach { host?.removeInteraction($0) }
      attached = []
      host = nil
    }
  }

  final class Coordinator: NSObject, UIDragInteractionDelegate, UIDropInteractionDelegate,
    UIContextMenuInteractionDelegate
  {
    var parent: ListDragReorder
    private(set) lazy var drag = UIDragInteraction(delegate: self)
    private(set) lazy var drop = UIDropInteraction(delegate: self)
    private lazy var menu = UIContextMenuInteraction(delegate: self)

    init(_ parent: ListDragReorder) { self.parent = parent }

    func syncInteractions(on anchor: Anchor) {
      var list: [any UIInteraction] = [drag, drop]
      if parent.contextMenu != nil { list.append(menu) }
      anchor.interactionsToAttach = list
    }

    // MARK: Drag

    func dragInteraction(_ interaction: UIDragInteraction, itemsForBeginning session: any UIDragSession) -> [UIDragItem]
    {
      guard parent.enabled else { return [] }
      let item = UIDragItem(itemProvider: NSItemProvider())
      item.localObject = DragReorderPayload(scope: parent.scope, id: parent.id)
      return [item]
    }

    func dragInteraction(_ interaction: UIDragInteraction, sessionWillBegin session: any UIDragSession) {
      // Retain self on the session so `didEndWith` always runs even if the cell is recycled or
      // scrolled off-screen mid-drag.
      session.localContext = self
      parent.onDragging(true)
    }

    func dragInteraction(
      _ interaction: UIDragInteraction, session: any UIDragSession, didEndWith operation: UIDropOperation
    ) {
      parent.onDragging(false)
    }

    func dragInteraction(
      _ interaction: UIDragInteraction, sessionIsRestrictedToDraggingApplication session: any UIDragSession
    ) -> Bool { true }

    // MARK: Drop

    func dropInteraction(_ interaction: UIDropInteraction, canHandle session: any UIDropSession) -> Bool {
      guard parent.enabled, let payload = payload(session) else { return false }
      return payload.scope == parent.scope
    }

    func dropInteraction(_ interaction: UIDropInteraction, sessionDidEnter session: any UIDropSession) {
      guard parent.enabled, let payload = payload(session), payload.scope == parent.scope,
        payload.shouldSwap(with: parent.id)
      else { return }
      parent.onReorder(payload.id)
    }

    func dropInteraction(
      _ interaction: UIDropInteraction, sessionDidUpdate session: any UIDropSession
    ) -> UIDropProposal { UIDropProposal(operation: .move) }

    private func payload(_ session: any UIDropSession) -> DragReorderPayload? {
      session.localDragSession?.items.first?.localObject as? DragReorderPayload
    }

    // MARK: Context menu (for List section headers)

    func contextMenuInteraction(
      _ interaction: UIContextMenuInteraction, configurationForMenuAtLocation location: CGPoint
    ) -> UIContextMenuConfiguration? {
      guard let build = parent.contextMenu, let built = build() else { return nil }
      return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in built }
    }
  }
}

/// Transparent overlay for non-`List` items (`VStack` / `HStack`, such as the computer switcher
/// drawer and horizontal computer chips) that coordinates tap, native context menu, and UIKit
/// drag-to-reorder on the same view with a pixel-accurate rounded lift preview.
struct DirectDragReorder: UIViewRepresentable {
  let scope: String
  let id: String
  let enabled: Bool
  var cornerRadius: CGFloat = 14
  var onPressChange: (Bool) -> Void = { _ in }
  var onDragging: (Bool) -> Void = { _ in }
  let onTap: () -> Void
  var contextMenu: (() -> UIMenu?)? = nil
  let onReorder: (String) -> Void

  func makeCoordinator() -> Coordinator { Coordinator(self) }

  func makeUIView(context: Context) -> Surface {
    let view = Surface()
    view.backgroundColor = .clear
    view.isAccessibilityElement = false
    view.onPressChange = { [weak coordinator = context.coordinator] pressed in
      coordinator?.parent.onPressChange(pressed)
    }
    view.addGestureRecognizer(context.coordinator.tap)
    view.addInteraction(context.coordinator.drag)
    view.addInteraction(context.coordinator.drop)
    if contextMenu != nil { view.addInteraction(context.coordinator.menu) }
    context.coordinator.drag.isEnabled = enabled
    return view
  }

  func updateUIView(_ view: Surface, context: Context) {
    context.coordinator.parent = self
    context.coordinator.drag.isEnabled = enabled
    let hasMenu = contextMenu != nil
    let attached = view.interactions.contains { $0 === context.coordinator.menu }
    if hasMenu, !attached {
      view.addInteraction(context.coordinator.menu)
    } else if !hasMenu, attached {
      view.removeInteraction(context.coordinator.menu)
    }
  }

  final class Surface: UIView {
    var onPressChange: ((Bool) -> Void)?

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
      super.touchesBegan(touches, with: event)
      onPressChange?(true)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
      super.touchesEnded(touches, with: event)
      onPressChange?(false)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
      super.touchesCancelled(touches, with: event)
      onPressChange?(false)
    }
  }

  final class Coordinator: NSObject, UIDragInteractionDelegate, UIDropInteractionDelegate,
    UIContextMenuInteractionDelegate
  {
    var parent: DirectDragReorder
    private(set) lazy var drag = UIDragInteraction(delegate: self)
    private(set) lazy var drop = UIDropInteraction(delegate: self)
    private(set) lazy var menu = UIContextMenuInteraction(delegate: self)
    private(set) lazy var tap: UITapGestureRecognizer = {
      let recognizer = UITapGestureRecognizer(target: self, action: #selector(handleTap))
      recognizer.cancelsTouchesInView = false
      return recognizer
    }()

    init(_ parent: DirectDragReorder) { self.parent = parent }

    @objc private func handleTap() {
      parent.onPressChange(false)
      parent.onTap()
    }

    // MARK: Drag

    func dragInteraction(_ interaction: UIDragInteraction, itemsForBeginning session: any UIDragSession) -> [UIDragItem]
    {
      guard parent.enabled else { return [] }
      let item = UIDragItem(itemProvider: NSItemProvider())
      item.localObject = DragReorderPayload(scope: parent.scope, id: parent.id)
      return [item]
    }

    func dragInteraction(
      _ interaction: UIDragInteraction, previewForLifting item: UIDragItem, session: any UIDragSession
    ) -> UITargetedDragPreview? {
      guard let view = interaction.view, let snapshot = snapshot(of: view) else { return nil }
      let params = UIDragPreviewParameters()
      params.backgroundColor = .clear
      params.visiblePath = UIBezierPath(roundedRect: snapshot.bounds, cornerRadius: parent.cornerRadius)
      let target = UIDragPreviewTarget(container: view, center: CGPoint(x: view.bounds.midX, y: view.bounds.midY))
      return UITargetedDragPreview(view: snapshot, parameters: params, target: target)
    }

    func dragInteraction(_ interaction: UIDragInteraction, sessionWillBegin session: any UIDragSession) {
      session.localContext = self
      parent.onPressChange(false)
      parent.onDragging(true)
    }

    func dragInteraction(
      _ interaction: UIDragInteraction, session: any UIDragSession, didEndWith operation: UIDropOperation
    ) {
      parent.onDragging(false)
    }

    func dragInteraction(
      _ interaction: UIDragInteraction, sessionIsRestrictedToDraggingApplication session: any UIDragSession
    ) -> Bool { true }

    // MARK: Drop

    func dropInteraction(_ interaction: UIDropInteraction, canHandle session: any UIDropSession) -> Bool {
      guard parent.enabled, let payload = payload(session) else { return false }
      return payload.scope == parent.scope
    }

    func dropInteraction(_ interaction: UIDropInteraction, sessionDidEnter session: any UIDropSession) {
      guard parent.enabled, let payload = payload(session), payload.scope == parent.scope,
        payload.shouldSwap(with: parent.id)
      else { return }
      parent.onReorder(payload.id)
    }

    func dropInteraction(
      _ interaction: UIDropInteraction, sessionDidUpdate session: any UIDropSession
    ) -> UIDropProposal { UIDropProposal(operation: .move) }

    private func payload(_ session: any UIDropSession) -> DragReorderPayload? {
      session.localDragSession?.items.first?.localObject as? DragReorderPayload
    }

    // MARK: Context menu

    func contextMenuInteraction(
      _ interaction: UIContextMenuInteraction, configurationForMenuAtLocation location: CGPoint
    ) -> UIContextMenuConfiguration? {
      guard let build = parent.contextMenu, let built = build() else { return nil }
      return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in built }
    }

    func contextMenuInteraction(
      _ interaction: UIContextMenuInteraction,
      previewForHighlightingMenuWithConfiguration configuration: UIContextMenuConfiguration
    ) -> UITargetedPreview? {
      guard let view = interaction.view, let snapshot = snapshot(of: view) else { return nil }
      let params = UIPreviewParameters()
      params.backgroundColor = .clear
      params.visiblePath = UIBezierPath(roundedRect: snapshot.bounds, cornerRadius: parent.cornerRadius)
      let target = UIPreviewTarget(container: view, center: CGPoint(x: view.bounds.midX, y: view.bounds.midY))
      return UITargetedPreview(view: snapshot, parameters: params, target: target)
    }

    private func snapshot(of view: UIView) -> UIView? {
      guard let window = view.window, view.bounds.width > 1, view.bounds.height > 1 else { return nil }
      let rect = view.convert(view.bounds, to: window)
      return window.resizableSnapshotView(from: rect, afterScreenUpdates: false, withCapInsets: .zero)
    }
  }
}
