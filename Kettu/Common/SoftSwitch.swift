import SwiftUI

/// The kit's switch (`.sw`), the blue soft square, made for a finger: the thumb widens the moment it is touched and turns
/// into a lens of the system's glass, follows the drag with the track's color blending as it goes,
/// and springs to its side on release. A tap flips it the same way. `.controlSize(.small)` draws
/// it a size down, for a dense menu.
struct SoftSwitch: View {
  @Binding var on: Bool
  @Environment(\.isEnabled) private var isEnabled
  @Environment(\.controlSize) private var controlSize
  @State private var pressed = false
  @State private var dragX: CGFloat?
  @State private var flips = 0
  /// False again when the system takes the touch away, as a scroll does, without `onEnded`.
  @GestureState private var touching = false

  private var small: Bool { controlSize == .small || controlSize == .mini }
  private var width: CGFloat { small ? 36 : 42 }
  private var height: CGFloat { small ? 22 : 26 }
  private let inset: CGFloat = 2
  private var held: CGFloat { small ? 25 : 29 }
  private var thumb: CGFloat { pressed ? held : small ? 18 : 22 }
  private var travel: CGFloat { width - inset * 2 - thumb }
  private var x: CGFloat { dragX.map { min(max($0, 0), travel) } ?? (on ? travel : 0) }
  private var progress: Double { travel > 0 ? x / travel : 0 }

  var body: some View {
    let track = RoundedRectangle(cornerRadius: small ? 7.5 : 9, style: .continuous)
    let knob = RoundedRectangle(cornerRadius: pressed ? (small ? 7.5 : 9) : (small ? 5.5 : 7), style: .continuous)
    track
      .fill(Palette.track)
      .overlay(track.fill(Palette.switchOn).opacity(progress))
      .frame(width: width, height: height)
      .overlay(alignment: .leading) {
        if #available(iOS 26.0, *) {
          knob.fill(.white.opacity(pressed ? 0.12 : 1))
            .frame(width: thumb, height: pressed ? height + 4 : height - inset * 2)
            .glassEffect(pressed ? .clear : .identity, in: knob)
            .shadow(color: .black.opacity(pressed ? 0.14 : 0.22), radius: pressed ? 5 : 1.5, y: pressed ? 2 : 1)
            .offset(x: inset + x)
        } else {
          // iOS 18 无玻璃透镜效果，按住时保持实体白块并略微拉宽，避免滑块变透明消失。
          knob.fill(.white)
            .frame(width: thumb, height: pressed ? height + 2 : height - inset * 2)
            .shadow(color: .black.opacity(pressed ? 0.2 : 0.22), radius: pressed ? 5 : 1.5, y: pressed ? 2 : 1)
            .offset(x: inset + x)
        }
      }
      .opacity(isEnabled ? 1 : 0.45)
      .contentShape(Rectangle().inset(by: -10))
      .gesture(
        DragGesture(minimumDistance: 0)
          .updating($touching) { _, touching, _ in touching = true }
          .onChanged { value in
            if !pressed { withAnimation(.spring(response: 0.22, dampingFraction: 0.8)) { pressed = true } }
            guard abs(value.translation.width) > 3 else { return }
            let start: CGFloat = on ? width - inset * 2 - held : 0
            dragX = start + value.translation.width
          }
          .onEnded { _ in release() }
      )
      .onChange(of: touching) {
        if !touching && pressed { settle(on) }
      }
      .sensoryFeedback(.selection, trigger: flips)
  }

  private func release() {
    let next = dragX == nil ? !on : progress > 0.5
    if next != on { flips += 1 }
    settle(next)
  }

  private func settle(_ next: Bool) {
    withAnimation(.spring(response: 0.3, dampingFraction: 0.68)) {
      on = next
      pressed = false
      dragX = nil
    }
  }
}

/// `SoftSwitch` for every `Toggle`: the label, then the switch at the end of the row. With
/// `labelsHidden()` it is the switch alone, its label left for VoiceOver.
struct SoftToggleStyle: ToggleStyle {
  @Environment(\.labelsVisibility) private var labelsVisibility

  func makeBody(configuration: Configuration) -> some View {
    if labelsVisibility == .hidden {
      control(configuration)
    } else {
      // Not LabeledContent: in a form it stacks the switch under a label that is wide.
      HStack(spacing: 12) {
        configuration.label
        Spacer(minLength: 0)
        control(configuration)
      }
    }
  }

  private func control(_ configuration: Configuration) -> some View {
    SoftSwitch(on: configuration.$isOn)
      .accessibilityRepresentation {
        Toggle(isOn: configuration.$isOn) { configuration.label }.toggleStyle(.switch)
      }
  }
}

extension ToggleStyle where Self == SoftToggleStyle {
  static var soft: SoftToggleStyle { SoftToggleStyle() }
}
