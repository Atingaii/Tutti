import KettuKit
import SwiftUI

// The parts the start pages share: a page with its buttons on the bottom edge, its heading, a
// point led by a round mark, a computer's mark, and the text button. Their main buttons are the
// kit's `.primary(.large, fill: true)` and `.secondary(.large, fill: true)`.

/// A full-width text button in the tint, under a start page's other buttons.
struct StartTextButtonStyle: ButtonStyle {
  @Environment(\.isEnabled) private var isEnabled

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .font(.system(size: 17, weight: .medium))
      .foregroundStyle(Palette.primaryInk)
      .lineLimit(1)
      .frame(maxWidth: .infinity, minHeight: 40)
      .contentShape(Rectangle())
      .opacity(configuration.isPressed ? 0.6 : isEnabled ? 1 : 0.45)
  }
}

extension ButtonStyle where Self == StartTextButtonStyle {
  static var startText: StartTextButtonStyle { StartTextButtonStyle() }
}

/// A start page: its content, scrolling when it must, and its buttons on the bottom edge over a
/// fade into the page.
struct StartPage<Content: View, Actions: View>: View {
  /// Floats the content a third of the way down the height left above the buttons, as the pages
  /// with one message do.
  var floating = false
  @ViewBuilder let content: () -> Content
  @ViewBuilder let actions: () -> Actions

  var body: some View {
    GeometryReader { proxy in
      ScrollView {
        VStack(spacing: 0) {
          if floating { Spacer(minLength: 0) }
          content()
          if floating {
            Spacer(minLength: 0)
            Spacer(minLength: 0)
          }
        }
        .padding(.bottom, 24)
        .frame(maxWidth: 560)
        .frame(maxWidth: .infinity, minHeight: floating ? proxy.size.height : nil)
      }
      .scrollBounceBehavior(.basedOnSize)
    }
    .safeAreaInset(edge: .bottom, spacing: 0) {
      VStack(spacing: 10) { actions() }
        .padding(.horizontal, 20)
        .padding(.top, 14)
        .padding(.bottom, 8)
        .frame(maxWidth: 560)
        .frame(maxWidth: .infinity)
        .background {
          let ground = Palette.app
          LinearGradient(
            stops: [.init(color: ground.opacity(0), location: 0), .init(color: ground, location: 0.3)],
            startPoint: .top, endPoint: .bottom
          )
          .ignoresSafeArea()
        }
    }
    .listGround()
  }
}

/// A start page's heading and the line under it, 24 pt in.
struct StartHead: View {
  let title: Text
  var detail: Text?

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      title
        .font(.system(size: 30, weight: .bold))
        .accessibilityAddTraits(.isHeader)
      if let detail {
        detail
          .foregroundStyle(.secondary)
          .lineSpacing(2)
      }
    }
    .fixedSize(horizontal: false, vertical: true)
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.horizontal, 24)
    .padding(.top, 10)
  }
}

/// A centered heading under a round mark: the title and a small line, as the pairing pages open.
struct StartCenterHead<Mark: View>: View {
  let title: Text
  var detail: Text?
  @ViewBuilder var mark: Mark

  var body: some View {
    VStack(spacing: 0) {
      mark.accessibilityHidden(true)
      title
        .font(.title2.weight(.bold))
        .multilineTextAlignment(.center)
        .padding(.top, 16)
        .accessibilityAddTraits(.isHeader)
      if let detail {
        detail
          .font(.subheadline)
          .foregroundStyle(.secondary)
          .multilineTextAlignment(.center)
          .padding(.top, 4)
      }
    }
    .fixedSize(horizontal: false, vertical: true)
    .frame(maxWidth: .infinity)
    .padding(.horizontal, 24)
  }
}

/// A point led by an icon on a round mark: what it is, and a line on it.
struct StartPoint: View {
  let icon: ImageResource
  let title: Text
  let detail: Text

  var body: some View {
    HStack(alignment: .top, spacing: 12) {
      Bubble { Image(icon: icon).font(.system(size: 16)).foregroundStyle(Palette.ink) }
        .padding(.top, 1)
        .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 2) {
        title.fontWeight(.medium)
        detail.foregroundStyle(.secondary)
      }
      .fixedSize(horizontal: false, vertical: true)
      Spacer(minLength: 0)
    }
    .accessibilityElement(children: .combine)
  }
}

/// A fact of a pairing: its icon and name, and its value at the row's end.
struct StartFact: View {
  let icon: ImageResource
  let name: Text
  let value: Text

  var body: some View {
    HStack(spacing: 10) {
      Image(icon: icon).font(.system(size: 17)).foregroundStyle(.secondary).frame(width: 22)
        .accessibilityHidden(true)
      name.foregroundStyle(.secondary)
      Spacer(minLength: 8)
      value.multilineTextAlignment(.trailing)
    }
    .font(.subheadline)
    .accessibilityElement(children: .combine)
  }
}

/// A computer's system on a row's disc, with the green dot while it is online.
struct ComputerMark: View {
  let info: HostInfo
  var online = true
  var size: CGFloat = 28
  /// The state of a paired computer, drawn in place of the plain online dot.
  var signal: HostSignal?

  var body: some View {
    let dot = (size * 0.28).rounded()
    let lit = signal.map { $0 != .offline } ?? online
    Bubble(size: size) {
      HostIcon(info, size: size * 0.54).foregroundStyle(lit ? AnyShapeStyle(.primary) : AnyShapeStyle(.tertiary))
    }
    .overlay(alignment: .bottomTrailing) {
      if let signal {
        ConnectionMark(signal: signal, size: dot - 1)
          .padding(1.5)
          .background(Palette.app, in: Circle())
          .offset(x: 2, y: 2)
      } else if online {
        Circle().fill(Palette.online).frame(width: dot, height: dot)
          .overlay(Circle().stroke(Palette.app, lineWidth: size > 40 ? 2 : 1.5))
      }
    }
    .accessibilityHidden(true)
  }
}

/// The round glass button in a corner of a page that has no bar.
struct StartCornerButton: View {
  let icon: ImageResource
  let label: LocalizedStringKey
  let action: () -> Void

  var body: some View {
    GlassButton(icon, label: label, action: action)
  }
}
