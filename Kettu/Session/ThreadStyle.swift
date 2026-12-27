import KettuKit
import SwiftUI

// What the thread's entries share: the drafts' point sizes kept scaled with Dynamic Type, the
// blur-rise that new blocks enter with, and the small white buttons on cards.

extension View {
  /// The system font at a draft's point size, scaled as `style` is.
  func threadFont(_ size: CGFloat, _ weight: Font.Weight = .regular, relativeTo style: Font.TextStyle = .body)
    -> some View
  {
    modifier(ScaledSystemFont(size: size, weight: weight, style: style))
  }
}

private struct ScaledSystemFont: ViewModifier {
  let weight: Font.Weight
  @ScaledMetric private var size: CGFloat

  init(size: CGFloat, weight: Font.Weight, style: Font.TextStyle) {
    self.weight = weight
    _size = ScaledMetric(wrappedValue: size, relativeTo: style)
  }

  func body(content: Content) -> some View {
    content.font(.system(size: size, weight: weight))
  }
}

/// Rising out of a 4-point blur from 4 points down, as steps and sections enter.
struct BlurRise: ViewModifier {
  let hidden: Bool

  func body(content: Content) -> some View {
    content
      .opacity(hidden ? 0 : 1)
      .blur(radius: hidden ? 4 : 0)
      .offset(y: hidden ? 4 : 0)
  }
}

extension AnyTransition {
  /// The blur-rise in, `index` steps of 20 ms after the first; a 120 ms fade out. Reduce Motion
  /// keeps the fade alone.
  static func blurRise(_ index: Int = 0, reduceMotion: Bool) -> AnyTransition {
    if reduceMotion { return .opacity }
    return .asymmetric(
      insertion: .modifier(active: BlurRise(hidden: true), identity: BlurRise(hidden: false))
        .animation(.spring(response: 0.32, dampingFraction: 0.86).delay(Double(index) * 0.02)),
      removal: .opacity.animation(.easeOut(duration: 0.12)))
  }
}

extension Animation {
  /// The drafts' ease-out-quint, for a step lifting into its card.
  static func easeOutQuint(_ duration: Double) -> Animation { .timingCurve(0.22, 1, 0.36, 1, duration: duration) }
}

/// A row's 4 % ground on touch-down, so the finger sees its target before lifting.
struct PressedGroundStyle: ButtonStyle {
  var radius: CGFloat = 8

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .background {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
          .fill(configuration.isPressed ? Palette.hover : .clear)
          .padding(.horizontal, -6)
      }
      .animation(.easeOut(duration: 0.06), value: configuration.isPressed)
  }
}

/// A small quiet button under a notice: a gray capsule, or the blue one that does the thing.
struct QuietCapsuleStyle: ButtonStyle {
  var primary = false

  func makeBody(configuration: Configuration) -> some View {
    KettuButtonStyle(kind: primary ? .primary : .quiet, size: .small, pill: true)
      .makeBody(configuration: configuration)
      .contentShape(Capsule().inset(by: -6))
  }
}

/// A section's small button on the right of its label, such as Copy.
struct SectionButtonStyle: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
    configuration.label
      .threadFont(12, .medium, relativeTo: .caption)
      .foregroundStyle(Palette.ink2)
      .padding(.horizontal, 8)
      .frame(minWidth: 24, minHeight: 24)
      .raised(.control, in: shape, fill: configuration.isPressed ? Palette.codeBlock : Palette.card)
      .contentShape(shape.inset(by: -10))
  }
}

/// "52s", "1m 12s", "1h 4m": a turn's or a wait's length.
enum Elapsed {
  static func text(_ seconds: Double) -> String {
    Duration.seconds(max(0, seconds.rounded(.down))).formatted(
      .units(allowed: [.hours, .minutes, .seconds], width: .narrow, maximumUnitCount: 2))
  }
}

/// "8.2k tokens".
enum TokenCount {
  static func text(_ count: Int) -> String {
    let number = TokenUnitStore.shared.unit.text(Double(count)) { _ in count.formatted(.number.notation(.compactName)) }
    return String(localized: "\(number) tokens")
  }
}
