import SwiftUI

/// What the jump-to-latest button shows inside: an arrow at rest, the dots while the turn runs,
/// the orange dot while it waits for the user, an orange arrow when a turn ended with new content
/// below and a red ! when it failed.
enum JumpState: Equatable {
  case idle, running, waiting, newBelow, failed
}

/// The round button that returns to the latest entry once the user scrolled up.
struct JumpButton: View {
  let state: JumpState
  let action: () -> Void
  /// Bumped to nudge the arrow or shake the !, once each time the state calls for it.
  @State private var beat = 0
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    Button(action: action) {
      inside
        .allowsHitTesting(false)
        .frame(width: 40, height: 40)
        .raised(.popover, in: Circle())
        .overlay {
          switch state {
          case .waiting: Circle().strokeBorder(Palette.fox.opacity(0.55), lineWidth: 1)
          case .failed: Circle().strokeBorder(Palette.dangerStrong.opacity(0.4), lineWidth: 1)
          default: EmptyView()
          }
        }
        .frame(width: 44, height: 44)
        .contentShape(Circle())
    }
    .buttonStyle(PressScale(scale: 0.92))
    .onAppear { beat += 1 }
    .onChange(of: state) { beat += 1 }
    .accessibilityLabel("Jump to the latest")
  }

  @ViewBuilder private var inside: some View {
    switch state {
    case .idle:
      Image(icon: .chevronDown).font(Typography.icon(14)).foregroundStyle(Palette.ink)
    case .running:
      DotMatrix(phase: .chase).scaleEffect(14 / 16)
    case .waiting:
      WaitDot()
    case .newBelow:
      Image(icon: .chevronDown).font(Typography.icon(14))
        .foregroundStyle(Palette.fox)
        .keyframeAnimator(initialValue: 0.0, trigger: reduceMotion ? 0 : beat) { content, y in
          content.offset(y: y)
        } keyframes: { _ in
          CubicKeyframe(3, duration: 0.14)
          CubicKeyframe(-1, duration: 0.14)
          CubicKeyframe(0, duration: 0.14)
        }
    case .failed:
      Text(verbatim: "!")
        .font(.system(size: 17, weight: .bold))
        .foregroundStyle(Palette.dangerStrong)
        .keyframeAnimator(initialValue: 0.0, trigger: reduceMotion ? 0 : beat) { content, x in
          content.offset(x: x)
        } keyframes: { _ in
          CubicKeyframe(-3, duration: 0.1)
          CubicKeyframe(3, duration: 0.1)
          CubicKeyframe(-2, duration: 0.1)
          CubicKeyframe(0, duration: 0.1)
        }
    }
  }
}

/// Scales a button down while it is pressed.
struct PressScale: ButtonStyle {
  var scale: CGFloat = 0.96
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .scaleEffect(configuration.isPressed && !reduceMotion ? scale : 1)
      .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
  }
}

/// Over the dock while the user reads further up: who waits below, and a tap back to its card.
struct WaitingBelowChip: View {
  let agentName: String
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      HStack(spacing: 8) {
        WaitDot()
        Text("\(agentName) is waiting below").foregroundStyle(Palette.ink).lineLimit(1)
        Image(icon: .arrowDown).font(Typography.icon(14)).foregroundStyle(Palette.ink2)
      }
      .font(.system(size: 15, weight: .medium))
      .padding(.horizontal, 14)
      .frame(height: 36)
      .raised(.popover, in: Capsule())
      .contentShape(Capsule())
    }
    .buttonStyle(PressScale(scale: 0.95))
    .accessibilityHint(Text("Goes to the request"))
  }
}
