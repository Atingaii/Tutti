import KettuKit
import SwiftUI
import UIKit

// Every half sheet: a drawer that comes out of the screen's bottom edge, touching the left, right
// and bottom edges and round only at the top. The system's own half sheet floats 8 points off the
// edges from iOS 26 on and cannot be told not to, so the drawer is drawn here and moves the same
// way: drag down, tap outside or escape to put it away, drag up for more when it has more. Beside
// a split layout it is a card hanging from the control that opened it.

/// How tall a drawer is.
enum DrawerHeight: Equatable {
  /// As tall as its content, up to the screen.
  case fit
  /// Its half height, and the height it is pulled up to when it has more.
  case half(CGFloat, tall: CGFloat? = nil)
  /// Everything under the status bar.
  case full
}

extension EnvironmentValues {
  /// Puts the drawer away with its motion. `dismiss` would drop it without any.
  @Entry var putAway: @MainActor () -> Void = {}
  /// True once the drawer is pulled up, or when it has a single height: its lists scroll then.
  @Entry var drawerPulledUp = true
  @Entry fileprivate var drawerStage = DrawerStageSize()
  /// The height a drawer can take at most, for a list in it that scrolls before the buttons leave.
  var drawerRoom: CGFloat { drawerStage.height }
}

private struct DrawerStageSize: Equatable {
  /// The room under the status bar, the Home indicator's part included.
  var height: CGFloat = 700
  /// What the Home indicator needs under the content; 0 while the keyboard is up.
  var bottom: CGFloat = 0
  /// What the screen's sides need, such as a phone on its side or a system column at the edge.
  var leading: CGFloat = 0
  var trailing: CGFloat = 0
  /// A card beside a split layout instead of a drawer.
  var card = false
}

extension View {
  /// Opens `content` as a drawer. Size it with `drawerHeight` inside.
  func drawer<C: View>(isPresented: Binding<Bool>, @ViewBuilder content: @escaping () -> C) -> some View {
    modifier(DrawerPresenter(shown: isPresented, drawer: content))
  }

  /// Opens a drawer for the item set.
  func drawer<Item: Identifiable, C: View>(item: Binding<Item?>, @ViewBuilder content: @escaping (Item) -> C)
    -> some View
  {
    modifier(ItemDrawerPresenter(item: item, drawer: content))
  }

  /// How tall this drawer is and its ground, on the drawer's content. `pulledUp` follows and sets
  /// whether it stands at its tall height; `dragLocked` pauses the sheet's pull gesture while a
  /// row inside it is being dragged to reorder.
  func drawerHeight(
    _ height: DrawerHeight, pulledUp: Binding<Bool>? = nil, dragLocked: Bool = false, fill: Color = Palette.desk
  ) -> some View {
    modifier(DrawerBody(size: height, given: pulledUp, dragLocked: dragLocked, fill: fill))
  }
}

private struct ItemDrawerPresenter<Item: Identifiable, C: View>: ViewModifier {
  @Binding var item: Item?
  let drawer: (Item) -> C

  func body(content: Content) -> some View {
    content.modifier(
      DrawerPresenter(shown: Binding(get: { item != nil }, set: { if !$0 { item = nil } })) {
        if let item { drawer(item) }
      })
  }
}

private struct DrawerPresenter<C: View>: ViewModifier {
  @Binding var shown: Bool
  @ViewBuilder let drawer: () -> C
  @Environment(\.inSplitLayout) private var inSplitLayout
  @State private var source = CGRect.zero

  func body(content: Content) -> some View {
    content
      .onGeometryChange(for: CGRect.self) {
        $0.frame(in: .global)
      } action: { frame in
        if inSplitLayout { source = frame }
      }
      .fullScreenCover(isPresented: $shown) {
        DrawerStage(shown: $shown, source: inSplitLayout ? source : nil, content: drawer)
          .presentationBackground(.clear)
      }
      .transaction(value: shown) { $0.disablesAnimations = true }
  }
}

private struct DrawerStage<C: View>: View {
  @Binding var shown: Bool
  /// The control a card hangs from; nil for a drawer.
  let source: CGRect?
  @ViewBuilder let content: () -> C
  @State private var out = false
  @State private var leaving = false
  @Environment(\.colorScheme) private var scheme
  @Environment(\.accessibilityReduceMotion) private var still

  var body: some View {
    GeometryReader { proxy in
      let insets = proxy.safeAreaInsets
      let indicator = Self.indicator
      let keyboard = insets.bottom > indicator + 40 ? insets.bottom : 0
      let whole = proxy.size.height + insets.top + insets.bottom
      let width = proxy.size.width + insets.leading + insets.trailing
      ZStack(alignment: source == nil ? .bottom : .topLeading) {
        Color.black.opacity(out ? shade : 0)
          .contentShape(Rectangle())
          .onTapGesture(perform: away)
          .accessibilityLabel("Close")
          .accessibilityAddTraits(.isButton)
        if out {
          if let source {
            let place = Self.place(
              under: source, in: CGSize(width: width, height: whole), top: insets.top, keyboard: keyboard)
            content()
              .environment(
                \.drawerStage, DrawerStageSize(height: whole - place.y - max(keyboard, 24), bottom: 0, card: true)
              )
              .frame(width: Self.cardWidth)
              .offset(x: place.x, y: place.y)
              .transition(.scale(scale: 0.9, anchor: .topLeading).combined(with: .opacity))
          } else {
            content()
              .environment(
                \.drawerStage,
                DrawerStageSize(
                  height: whole - insets.top - 8 - keyboard, bottom: keyboard > 0 ? 0 : indicator,
                  leading: insets.leading, trailing: insets.trailing)
              )
              .padding(.bottom, keyboard)
              .transition(still ? .opacity : .move(edge: .bottom))
          }
        }
      }
      .frame(width: width, height: whole, alignment: source == nil ? .bottom : .topLeading)
      .ignoresSafeArea()
    }
    .revealsFocusedInputOnKeyboardChange()
    .environment(\.putAway, away)
    .popHost()
    .accessibilityAddTraits(.isModal)
    .accessibilityAction(.escape, away)
    .tint(Palette.control)
    .onAppear {
      withAnimation(still ? .easeOut(duration: 0.18) : .spring(duration: 0.42, bounce: 0.12)) { out = true }
    }
  }

  private var shade: Double {
    if source != nil { return 0.04 }
    return scheme == .dark ? 0.44 : 0.2
  }

  private func away() {
    guard !leaving else { return }
    leaving = true
    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    withAnimation(.spring(duration: 0.32, bounce: 0)) {
      out = false
    } completion: {
      var transaction = Transaction()
      transaction.disablesAnimations = true
      withTransaction(transaction) { shown = false }
    }
  }

  private static var cardWidth: CGFloat { 384 }
  /// What a card's title, a few fields and its button take above the keyboard.
  private static var formRoom: CGFloat { 480 }

  /// A card's top left corner: under the control's leading edge, or against its trailing edge when
  /// it would leave the window. The keyboard lifts it until a form in it has room.
  private static func place(under source: CGRect, in window: CGSize, top: CGFloat, keyboard: CGFloat) -> CGPoint {
    var x = source.minX
    if x + cardWidth > window.width - 12 { x = source.maxX - cardWidth }
    x = min(max(12, x), max(12, window.width - cardWidth - 12))
    // A control low in the window opens its card upward from the middle instead of off its edge.
    let y = source.maxY + 8 > window.height * 0.6 ? max(24, window.height * 0.24) : source.maxY + 8
    guard keyboard > 0 else { return CGPoint(x: x, y: y) }
    return CGPoint(x: x, y: min(y, max(top + 8, window.height - keyboard - formRoom)))
  }

  /// The window's own bottom inset, which stays the same while the keyboard is up.
  private static var indicator: CGFloat {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    return scenes.first { $0.activationState == .foregroundActive }?.keyWindow?.safeAreaInsets.bottom ?? 0
  }
}

private struct DrawerBody: ViewModifier {
  let size: DrawerHeight
  let given: Binding<Bool>?
  let dragLocked: Bool
  let fill: Color
  @Environment(\.putAway) private var putAway
  @Environment(\.drawerStage) private var stage
  @Environment(\.colorScheme) private var scheme
  @State private var own = false
  @State private var pull: CGFloat = 0
  @State private var natural: CGFloat = 320

  private var up: Bool { given?.wrappedValue ?? own }
  private var tall: CGFloat? { if case .half(_, let tall?) = size { tall } else { nil } }
  private var hasMore: Bool { tall != nil && !stage.card }

  /// The height at rest, the Home indicator's part included.
  private var resting: CGFloat {
    let wanted: CGFloat =
      switch size {
      case .fit: natural + stage.bottom
      case .full: stage.height
      case .half(let half, let tall): (up || stage.card ? tall ?? half : half)
      }
    return min(wanted, stage.height)
  }

  private var height: CGFloat {
    guard pull < 0 else { return resting }
    return min(resting - (hasMore && !up ? pull : pull / 8), stage.height + 24)
  }

  func body(content: Content) -> some View {
    let radius: CGFloat = stage.card ? 30 : 38
    let shape = UnevenRoundedRectangle(
      topLeadingRadius: radius, bottomLeadingRadius: stage.card ? radius : 0,
      bottomTrailingRadius: stage.card ? radius : 0, topTrailingRadius: radius, style: .continuous)
    sized(content)
      .padding(.leading, stage.leading)
      .padding(.trailing, stage.trailing)
      .background(fill)
      .overlay(alignment: .top) {
        if !stage.card {
          Capsule().fill(Palette.ink.opacity(0.22)).frame(width: 36, height: 5).padding(.top, 5)
            .allowsHitTesting(false)
        }
      }
      .clipShape(shape)
      .overlay { shape.strokeBorder(Color.primary.opacity(scheme == .dark || stage.card ? 0.1 : 0), lineWidth: 0.5) }
      .shadow(color: .black.opacity(scheme == .dark ? 0 : stage.card ? 0.2 : 0.1), radius: 20, y: stage.card ? 8 : -4)
      .background {
        DrawerDragBridge(
          disabled: stage.card || dragLocked,
          hasMore: hasMore,
          up: up,
          onChanged: { pull = $0 },
          onEnded: { throwTo in finishDrag(throwTo: throwTo) },
          onCancelled: {
            withAnimation(.spring(duration: 0.36, bounce: 0.1)) { pull = 0 }
          }
        )
      }
      .offset(y: max(0, pull))
      .contentShape(shape)
      .onChange(of: dragLocked) { _, locked in if locked { pull = 0 } }
      .environment(\.drawerPulledUp, !hasMore || up)
  }

  @ViewBuilder private func sized(_ content: Content) -> some View {
    if case .fit = size {
      ScrollView {
        content.frame(maxWidth: .infinity)
          .onGeometryChange(for: CGFloat.self) {
            $0.size.height
          } action: {
            natural = $0
          }
      }
      .scrollBounceBehavior(.basedOnSize)
      .scrollIndicators(.hidden)
      .safeAreaPadding(.bottom, stage.bottom)
      .frame(height: max(80, height))
    } else {
      content
        .safeAreaPadding(.bottom, stage.bottom)
        .frame(maxWidth: .infinity)
        .frame(height: max(120, height), alignment: .top)
    }
  }

  private func finishDrag(throwTo: CGFloat) {
    if throwTo > 120, !(hasMore && up) {
      putAway()
      return
    }
    withAnimation(.spring(duration: 0.36, bounce: 0.1)) {
      if hasMore {
        if throwTo > 80 { setUp(false) } else if throwTo < -60 { setUp(true) }
      }
      pull = 0
    }
  }

  private func setUp(_ next: Bool) {
    if let given { given.wrappedValue = next } else { own = next }
  }
}

/// Coordinates a drawer's vertical pull-to-dismiss / expand gesture with nested `UIScrollView`s
/// (`ScrollView` and `List`). When a vertical scroll view is at the top (or cannot scroll), pulling
/// down moves the whole drawer instead of bouncing the inner content; dragging continuously down
/// past the top of a scrolled list hands off cleanly into pulling the drawer.
private struct DrawerDragBridge: UIViewRepresentable {
  let disabled: Bool
  let hasMore: Bool
  let up: Bool
  let onChanged: (CGFloat) -> Void
  let onEnded: (CGFloat) -> Void
  let onCancelled: () -> Void

  func makeCoordinator() -> Coordinator { Coordinator() }

  func makeUIView(context: Context) -> AnchorView {
    let view = AnchorView()
    view.backgroundColor = .clear
    view.isUserInteractionEnabled = false
    let coordinator = context.coordinator
    view.onWindowChange = { [weak coordinator] anchor in
      coordinator?.attach(anchor: anchor)
    }
    update(coordinator)
    return view
  }

  func updateUIView(_ view: AnchorView, context: Context) {
    update(context.coordinator)
    context.coordinator.attach(anchor: view.window == nil ? nil : view)
  }

  static func dismantleUIView(_ view: AnchorView, coordinator: Coordinator) {
    view.onWindowChange = nil
    coordinator.detach()
  }

  private func update(_ coordinator: Coordinator) {
    coordinator.disabled = disabled
    coordinator.hasMore = hasMore
    coordinator.up = up
    coordinator.onChanged = onChanged
    coordinator.onEnded = onEnded
    coordinator.onCancelled = onCancelled
    let shouldEnable = !disabled
    if coordinator.pan.isEnabled != shouldEnable {
      coordinator.pan.isEnabled = shouldEnable
    }
  }

  final class AnchorView: UIView {
    var onWindowChange: ((AnchorView?) -> Void)?

    override func didMoveToWindow() {
      super.didMoveToWindow()
      onWindowChange?(window == nil ? nil : self)
    }
  }

  @MainActor
  final class Coordinator: NSObject, UIGestureRecognizerDelegate {
    var disabled = false
    var hasMore = false
    var up = false
    var onChanged: (CGFloat) -> Void = { _ in }
    var onEnded: (CGFloat) -> Void = { _ in }
    var onCancelled: () -> Void = {}

    lazy var pan: UIPanGestureRecognizer = {
      let recognizer = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
      recognizer.delegate = self
      recognizer.maximumNumberOfTouches = 1
      return recognizer
    }()

    private weak var anchorView: UIView?
    private weak var hostView: UIView?
    private weak var trackedScrollView: UIScrollView?
    private var ownsDrag = false
    private var originY: CGFloat = 0

    func attach(anchor: UIView?) {
      anchorView = anchor
      guard let anchor, anchor.window != nil, let target = Self.hostView(for: anchor) else {
        detach()
        return
      }
      if hostView !== target {
        hostView?.removeGestureRecognizer(pan)
        target.addGestureRecognizer(pan)
        hostView = target
      }
      pan.isEnabled = !disabled
    }

    func detach() {
      hostView?.removeGestureRecognizer(pan)
      hostView = nil
      anchorView = nil
      trackedScrollView = nil
      ownsDrag = false
      originY = 0
    }

    // MARK: UIGestureRecognizerDelegate

    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
      guard recognizer === pan, !disabled, let anchor = anchorView, let hostView, anchor.window != nil else {
        return false
      }
      guard anchor.bounds.contains(touch.location(in: anchor)) else { return false }
      guard !Self.hasInteractiveDragControl(from: touch.view, upTo: hostView) else { return false }
      trackedScrollView = Self.enclosingVerticalScrollView(from: touch.view, upTo: hostView)
      ownsDrag = false
      originY = 0
      return true
    }

    func gestureRecognizer(
      _ recognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer
    ) -> Bool {
      guard recognizer === pan, !disabled, let anchor = anchorView, let hostView else { return false }
      guard let scrollView = other.view as? UIScrollView, other === scrollView.panGestureRecognizer else {
        return false
      }
      guard scrollView.isDescendant(of: hostView), !Self.isHorizontalOnly(scrollView) else { return false }
      let drawerFrame = anchor.convert(anchor.bounds, to: hostView)
      let scrollFrame = scrollView.convert(scrollView.bounds, to: hostView)
      guard drawerFrame.intersects(scrollFrame) else { return false }
      return !Self.canScrollVertically(scrollView) || Self.isAtTop(scrollView) || (hasMore && !up)
    }

    func gestureRecognizer(
      _ recognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
    ) -> Bool {
      guard recognizer === pan, !disabled, let hostView else { return false }
      guard let scrollView = other.view as? UIScrollView, other === scrollView.panGestureRecognizer else {
        return false
      }
      guard scrollView.isDescendant(of: hostView), !Self.isHorizontalOnly(scrollView) else { return false }
      return Self.canScrollVertically(scrollView) && !Self.isAtTop(scrollView) && !(hasMore && !up)
    }

    func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
      guard recognizer === pan, !disabled, let hostView else { return false }
      let velocity = pan.velocity(in: hostView)
      guard abs(velocity.y) > abs(velocity.x) else { return false }

      if trackedScrollView == nil, let hit = hostView.hitTest(pan.location(in: hostView), with: nil) {
        trackedScrollView = Self.enclosingVerticalScrollView(from: hit, upTo: hostView)
      }

      guard let scrollView = trackedScrollView, Self.canScrollVertically(scrollView) else {
        ownsDrag = true
        originY = 0
        return true
      }

      let atTop = Self.isAtTop(scrollView)
      if hasMore && !up {
        if velocity.y < 0 || atTop {
          ownsDrag = true
          originY = 0
          return true
        }
        return false
      }

      if velocity.y < 0 {
        return false
      }

      ownsDrag = atTop
      originY = 0
      return true
    }

    // MARK: Action

    @objc private func handlePan(_ recognizer: UIPanGestureRecognizer) {
      guard let hostView else { return }
      let translationY = recognizer.translation(in: hostView).y
      let velocityY = recognizer.velocity(in: hostView).y

      switch recognizer.state {
      case .began, .changed:
        if !ownsDrag {
          guard let scrollView = trackedScrollView, Self.isAtTop(scrollView), velocityY > 0 else { return }
          ownsDrag = true
          originY = translationY
          Self.pinToTop(scrollView)
          // Cancel the scroll view's pan once the drawer takes over so it neither bounces nor flashes its indicator.
          scrollView.panGestureRecognizer.isEnabled = false
          scrollView.panGestureRecognizer.isEnabled = true
        }
        if let scrollView = trackedScrollView {
          Self.pinToTop(scrollView)
        }
        onChanged(translationY - originY)
      case .ended:
        if ownsDrag {
          let dy = translationY - originY
          onEnded(dy + velocityY * 0.22)
        }
        reset()
      case .cancelled, .failed:
        if ownsDrag { onCancelled() }
        reset()
      default:
        break
      }
    }

    private func reset() {
      ownsDrag = false
      trackedScrollView = nil
      originY = 0
    }

    // MARK: Scroll view helpers

    private static func hostView(for view: UIView) -> UIView? {
      var responder: UIResponder? = view.next
      while let current = responder {
        if let controller = current as? UIViewController { return controller.view }
        responder = current.next
      }
      return view.window
    }

    private static func hasInteractiveDragControl(from start: UIView?, upTo stop: UIView) -> Bool {
      var current = start
      while let view = current, view !== stop {
        if view is UISlider || view is UIPickerView || view is UIDatePicker
          || view is UISwitch || view is UISegmentedControl || view is UIPageControl
        {
          return true
        }
        current = view.superview
      }
      return false
    }

    private static func enclosingVerticalScrollView(from start: UIView?, upTo stop: UIView) -> UIScrollView? {
      var current = start
      while let view = current, view !== stop {
        if let scrollView = view as? UIScrollView, !isHorizontalOnly(scrollView), canScrollVertically(scrollView) {
          return scrollView
        }
        current = view.superview
      }
      return nil
    }

    private static func isHorizontalOnly(_ scrollView: UIScrollView) -> Bool {
      let visibleWidth =
        scrollView.bounds.width - scrollView.adjustedContentInset.left - scrollView.adjustedContentInset.right
      let visibleHeight =
        scrollView.bounds.height - scrollView.adjustedContentInset.top - scrollView.adjustedContentInset.bottom
      return scrollView.contentSize.width > visibleWidth + 1 && scrollView.contentSize.height <= visibleHeight + 1
    }

    private static func canScrollVertically(_ scrollView: UIScrollView) -> Bool {
      let visibleHeight =
        scrollView.bounds.height - scrollView.adjustedContentInset.top - scrollView.adjustedContentInset.bottom
      return scrollView.isScrollEnabled && scrollView.contentSize.height > visibleHeight + 1
    }

    private static func isAtTop(_ scrollView: UIScrollView) -> Bool {
      scrollView.contentOffset.y <= -scrollView.adjustedContentInset.top + 1
    }

    private static func pinToTop(_ scrollView: UIScrollView) {
      let topY = -scrollView.adjustedContentInset.top
      if scrollView.contentOffset.y < topY {
        scrollView.setContentOffset(CGPoint(x: scrollView.contentOffset.x, y: topY), animated: false)
      }
    }
  }
}

/// A drawer's title bar: a round close button, the title in the middle and what goes at the end,
/// usually a `DrawerBarGroup`.
struct DrawerBar<Trail: View>: View {
  let title: Text
  @ViewBuilder var trail: Trail
  @Environment(\.putAway) private var putAway

  var body: some View {
    ZStack {
      title.font(Typography.scaled(17, .semibold, relativeTo: .headline)).foregroundStyle(Palette.ink)
        .lineLimit(1).padding(.horizontal, 96)
        .accessibilityAddTraits(.isHeader)
      HStack(spacing: 8) {
        GlassButton(.close, label: "Close", action: putAway)
        Spacer(minLength: 0)
        trail
      }
    }
    .padding(.horizontal, 16)
    .padding(.top, 18)
    .padding(.bottom, 10)
  }
}

extension DrawerBar where Trail == EmptyView {
  init(title: Text) {
    self.init(title: title) { EmptyView() }
  }
}

/// Icon buttons that share one glass capsule, such as the top bar's usage and search.
struct GlassGroup<Content: View>: View {
  @ViewBuilder var content: Content

  var body: some View {
    HStack(spacing: 0) { content }
      .foregroundStyle(Palette.ink)
      .buttonStyle(.plain)
      .kettuGlass(in: Capsule(), interactive: true)
  }
}

/// One icon of a `GlassGroup`, 44 points each way.
struct GlassGroupIcon: View {
  let icon: ImageResource
  var size: CGFloat = 19

  init(_ icon: ImageResource, size: CGFloat = 19) {
    self.icon = icon
    self.size = size
  }

  var body: some View {
    Image(icon: icon).font(Typography.icon(size)).frame(width: 44, height: 44).contentShape(Rectangle())
  }
}
