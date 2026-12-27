import KettuKit
import SwiftUI

/// An external Bot's picture until the user picks another: the service's mark, on a ground that
/// tells several accounts of one service apart.
struct ExternalFace: View {
  let provider: ExternalProvider
  var color: ExternalColor?
  let size: CGFloat
  /// Nothing can be sent to the account now.
  var away = false

  var body: some View {
    // Muse's mark is wide and low, so it needs more room to look as large.
    AgentMark(provider, size: size * (provider == .muse ? 0.7 : 0.62))
      .dynamicTypeSize(.large)
      .saturation(away ? 0 : 1)
      .opacity(away ? 0.55 : 1)
      .frame(width: size, height: size)
      .background(color?.ink.opacity(0.24) ?? .clear)
      .background(Palette.raised)
  }
}

/// A service's mark on a tile of its own, where no Bot stands for the account yet.
struct ExternalTile: View {
  let provider: ExternalProvider
  var color: ExternalColor?
  let size: CGFloat

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: size * 0.265, style: .continuous)
    ExternalFace(provider: provider, color: color, size: size)
      .clipShape(shape)
      .overlay { shape.strokeBorder(Palette.line, lineWidth: 0.5) }
      .accessibilityHidden(true)
  }
}

extension ExternalColor {
  var ink: Color { Color(light: hex, dark: hex) }

  var name: LocalizedStringKey {
    switch self {
    case .teal: "Teal"
    case .violet: "Violet"
    case .amber: "Amber"
    case .rose: "Rose"
    case .green: "Green"
    case .slate: "Slate"
    }
  }
}

/// The colors to pick a ground from.
struct ExternalSwatches: View {
  @Binding var color: ExternalColor?
  /// Another tap on the picked one takes the color off.
  var optional = true

  var body: some View {
    HStack(spacing: 11) {
      ForEach(ExternalColor.allCases, id: \.self) { one in
        let on = one == color
        Button {
          color = on && optional ? nil : one
        } label: {
          Circle().fill(one.ink).frame(width: 24, height: 24)
            .overlay {
              if on { Circle().strokeBorder(Palette.control, lineWidth: 2).padding(-4) }
            }
            .contentShape(Rectangle().inset(by: -5))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(one.name))
        .accessibilityAddTraits(on ? .isSelected : [])
      }
    }
  }
}
