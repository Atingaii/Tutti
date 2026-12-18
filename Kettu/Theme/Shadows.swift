import SwiftUI

/// The kit's three raised looks (`--card-ring`, `--control-shadow`, `--float-shadow`): a card, a control and a popover. Each is a hairline ring
/// around the shape and a soft shadow under it, light and dark.
enum Raise {
  case card, control, popover
}

extension View {
  /// Draws `shape` filled with `fill`, raised as `raise`, behind the view. The shadow belongs to
  /// the shape alone, so text on it casts none.
  func raised<S: InsettableShape>(_ raise: Raise, in shape: S, fill: Color = Palette.card) -> some View {
    background { RaisedShape(raise: raise, shape: shape, fill: fill) }
  }
}

private struct RaisedShape<S: InsettableShape>: View {
  let raise: Raise
  let shape: S
  let fill: Color
  @Environment(\.colorScheme) private var scheme

  var body: some View {
    let dark = scheme == .dark
    let base = shape.fill(fill)
      .shadow(color: .black.opacity(dark ? 0.3 : 0.05), radius: 1, y: 1)
    Group {
      if raise == .popover {
        if dark {
          base.shadow(color: .black.opacity(0.7), radius: 12, y: 10)
        } else {
          base
            .shadow(color: .black.opacity(0.16), radius: 12, y: 10)
            .shadow(color: .black.opacity(0.06), radius: 3, y: 2)
        }
      } else {
        base
      }
    }
    .overlay(shape.strokeBorder(ring(dark), lineWidth: 0.5))
  }

  private func ring(_ dark: Bool) -> Color {
    switch raise {
    case .card: dark ? .white.opacity(0.11) : .black.opacity(0.08)
    case .control: dark ? .white.opacity(0.16) : .black.opacity(0.14)
    case .popover: dark ? .white.opacity(0.12) : .black.opacity(0.08)
    }
  }
}
