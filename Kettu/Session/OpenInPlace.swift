import SwiftUI

/// Opens or closes a part of the thread where it was tapped: the row stays under the finger, it grows
/// or shrinks at its lower edge, and what is below moves along in the same motion. Everything in the
/// thread that opens goes through here. Outside a thread, as in a sheet, it only animates the change.
struct OpenInPlace: Equatable {
  /// One motion for all of it: quick to start, with no bounce.
  static let motion = Animation.smooth(duration: 0.32)
  /// By when `motion` has come to rest.
  static let rest = 0.5

  fileprivate var row: RowGlide?
  fileprivate var list: ThreadListScroller?
  fileprivate var reduceMotion = false

  func callAsFunction(_ change: () -> Void) {
    list?.holdForOpening(gliding: !reduceMotion)
    if reduceMotion {
      // The tap brings an animation of its own, which would still move the row's line.
      var still = Transaction()
      still.disablesAnimations = true
      return withTransaction(still, change)
    }
    withAnimation(Self.motion) {
      row?.start()
      change()
    }
  }

  static func == (a: Self, b: Self) -> Bool {
    a.row === b.row && a.list === b.list && a.reduceMotion == b.reduceMotion
  }
}

extension EnvironmentValues {
  @Entry var openInPlace = OpenInPlace()
}

/// The way of a row of the thread to a new height.
@Observable
private final class RowGlide {
  /// One further each time the row opens or closes. The animation runs from where it is to here.
  private(set) var goal = 0.0
  @ObservationIgnored let height = RowHeight()

  func start() {
    height.start()
    goal += 1
  }
}

/// What a row shows now, kept by its layout, and where its way to a new height started.
private nonisolated final class RowHeight: @unchecked Sendable {
  var now: (place: Double, height: CGFloat) = (0, 0)
  private var from: (place: Double, height: CGFloat) = (0, 0)

  func start() { from = now }

  /// The height at `place` on the way to `goal`, where the content is `natural` high.
  func at(_ place: Double, goal: Double, natural: CGFloat) -> CGFloat {
    guard place < goal, goal > from.place else { return natural }
    let done = max(0, (place - from.place) / (goal - from.place))
    return max(0, from.height + (natural - from.height) * done)
  }
}

extension View {
  /// Gives a row of the thread's list its `openInPlace`. The list takes a row's new height at once
  /// and never animates it, so the row itself says its height on the way, frame by frame.
  func opensInPlace(in list: ThreadListScroller) -> some View { modifier(OpensInPlace(list: list)) }
}

private struct OpensInPlace: ViewModifier {
  let list: ThreadListScroller
  @State private var row = RowGlide()
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  func body(content: Content) -> some View {
    GlideLayout(place: row.goal, goal: row.goal, height: row.height) {
      // What comes in is where it belongs from its first frame, and not on its own way there.
      content.geometryGroup()
    }
    .clipShape(GlideClip(place: row.goal, goal: row.goal))
    // The list centers what is shorter than its cell.
    .frame(maxHeight: .infinity, alignment: .top)
    .environment(\.openInPlace, OpenInPlace(row: row, list: list, reduceMotion: reduceMotion))
  }
}

/// Lays its content out at its own height from the top, and is itself as high as the row is on its
/// way. At rest that is the content's height.
private nonisolated struct GlideLayout: Layout {
  var place: Double
  let goal: Double
  let height: RowHeight

  var animatableData: Double {
    get { place }
    set { place = newValue }
  }

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    guard let content = subviews.first else { return .zero }
    let size = content.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
    return CGSize(width: size.width, height: height.at(place, goal: goal, natural: size.height))
  }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    height.now = (place, bounds.height)
    subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(width: bounds.width, height: nil))
  }
}

/// Hides what a row has not opened to yet. At rest it leaves room for what a card draws around itself.
private nonisolated struct GlideClip: Shape {
  var place: Double
  let goal: Double

  var animatableData: Double {
    get { place }
    set { place = newValue }
  }

  func path(in rect: CGRect) -> Path {
    Path(rect.insetBy(dx: -40, dy: place < goal ? 0 : -40))
  }
}
