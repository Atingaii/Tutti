import KettuKit
import SwiftUI

// The kit's controls (`.btn`, `.gbtn`, `.send`, `.cbtn`, `.avatar`): buttons, the bars' glass
// buttons, the composer's send and + buttons and the account's picture. A computer's connection
// dot is `ConnectionMark`.

/// The buttons. One `.primary` per screen, a blue tint; `.secondary` white with a hairline;
/// `.danger` red on its tint for Stop and destructive confirms; `.ghost` and `.quiet` for the
/// least; `.ink` only for the composer's Stop and the first run's Continue.
struct KettuButtonStyle: ButtonStyle {
  /// `allow` and `deny` answer a request: green lets it happen and red stops it. `allowOutline`
  /// allows something destructive.
  enum Kind { case primary, secondary, danger, destructiveOutline, ghost, quiet, ink, allow, allowOutline, deny }
  /// `.sm` 30 points high, the default 36, `.lg` 48.
  enum Size { case small, regular, large }

  var kind: Kind = .secondary
  var size: Size = .regular
  /// Stretches to the width offered, as the buttons of a card's row do.
  var fill = false
  /// A capsule instead of the rounded square.
  var pill = false
  /// An answer in the dock: 50 points high, radius 17.
  var dock = false
  /// An answer on a request card (`.nq-acts`): 42 points high, radius 13.
  var card = false
  @Environment(\.isEnabled) private var isEnabled

  func makeBody(configuration: Configuration) -> some View {
    let shape = RoundedRectangle(cornerRadius: pill ? height / 2 : radius, style: .continuous)
    configuration.label
      .font(font)
      .lineLimit(1)
      .labelStyle(ButtonLabelStyle(gap: size == .small ? 5 : 6))
      .foregroundStyle(ink)
      .padding(.horizontal, padding)
      .frame(maxWidth: fill ? .infinity : nil, minHeight: height)
      .background { ground(shape, pressed: configuration.isPressed) }
      .contentShape(shape)
      .opacity(configuration.isPressed ? (kind == .destructiveOutline ? 1 : 0.72) : isEnabled ? 1 : 0.45)
      .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
  }

  @ViewBuilder private func ground(_ shape: RoundedRectangle, pressed: Bool) -> some View {
    switch kind {
    case .primary: shape.fill(Palette.primaryBg)
    case .secondary: Color.clear.raised(.control, in: shape)
    case .danger: shape.fill(Palette.dangerTint).overlay(shape.strokeBorder(Palette.dangerBorder, lineWidth: 0.5))
    case .destructiveOutline:
      if pressed {
        shape.fill(Palette.dangerTint).overlay(shape.strokeBorder(Palette.dangerBorder, lineWidth: 0.5))
      } else {
        shape.fill(Palette.card).overlay(shape.strokeBorder(Palette.lineStrong, lineWidth: 0.5))
      }
    case .ghost: Color.clear
    case .quiet: shape.fill(Palette.subtle)
    case .ink: shape.fill(Palette.inkFill)
    case .allow: shape.fill(Palette.allowFill)
    case .allowOutline: shape.strokeBorder(Palette.allowEdge, lineWidth: 1.2)
    case .deny: shape.fill(Palette.denyFill)
    }
  }

  private var ink: Color {
    switch kind {
    case .primary: Palette.primaryInk
    case .secondary, .quiet: Palette.ink
    case .danger, .destructiveOutline: Palette.danger
    case .ghost: Palette.ink2
    case .ink: Palette.onFill
    case .allow, .allowOutline: Palette.allowInk
    case .deny: Palette.denyInk
    }
  }

  private var height: CGFloat {
    if dock { return 50 }
    if card { return 42 }
    return switch size {
    case .small: 30
    case .regular: 36
    case .large: 48
    }
  }

  private var radius: CGFloat {
    if dock { return 17 }
    if card { return 13 }
    return switch size {
    case .small: 9
    case .regular: 11
    case .large: 15
    }
  }

  private var padding: CGFloat {
    // The kit's stretched buttons (`.flex1`, `.dock-acts .btn`) keep their room for the words.
    if dock { return 12 }
    if fill { return 6 }
    return switch size {
    case .small: 11
    case .regular: 14
    case .large: 18
    }
  }

  private var font: Font {
    if dock { return Typography.body.weight(.medium) }
    if card { return Typography.scaled(15.5, .medium, relativeTo: .subheadline) }
    return switch size {
    case .small: Typography.buttonSmall
    case .regular: Typography.button
    case .large: Typography.buttonLarge
    }
  }
}

/// A button's icon and title side by side, the icon a little smaller than the words.
private struct ButtonLabelStyle: LabelStyle {
  let gap: CGFloat

  func makeBody(configuration: Configuration) -> some View {
    HStack(spacing: gap) {
      configuration.icon.imageScale(.small)
      configuration.title
    }
  }
}

extension ButtonStyle where Self == KettuButtonStyle {
  /// The one primary action of a screen: the blue tint.
  static var primary: KettuButtonStyle { KettuButtonStyle(kind: .primary) }
  /// A white button with a hairline.
  static var secondary: KettuButtonStyle { KettuButtonStyle(kind: .secondary) }
  /// Stop and destructive confirms: red on the danger tint.
  static var danger: KettuButtonStyle { KettuButtonStyle(kind: .danger) }

  static func primary(_ size: KettuButtonStyle.Size = .regular, fill: Bool = false, pill: Bool = false)
    -> KettuButtonStyle
  {
    KettuButtonStyle(kind: .primary, size: size, fill: fill, pill: pill)
  }

  static func secondary(_ size: KettuButtonStyle.Size = .regular, fill: Bool = false, pill: Bool = false)
    -> KettuButtonStyle
  {
    KettuButtonStyle(kind: .secondary, size: size, fill: fill, pill: pill)
  }

  static func danger(_ size: KettuButtonStyle.Size = .regular, fill: Bool = false, pill: Bool = false)
    -> KettuButtonStyle
  {
    KettuButtonStyle(kind: .danger, size: size, fill: fill, pill: pill)
  }

  /// Words alone, in the secondary ink.
  static func ghost(_ size: KettuButtonStyle.Size = .regular, fill: Bool = false) -> KettuButtonStyle {
    KettuButtonStyle(kind: .ghost, size: size, fill: fill)
  }

  /// On the sunk gray, for the least of a row of buttons.
  static func quiet(_ size: KettuButtonStyle.Size = .regular, fill: Bool = false, pill: Bool = false)
    -> KettuButtonStyle
  {
    KettuButtonStyle(kind: .quiet, size: size, fill: fill, pill: pill)
  }

  /// The ink fill: the first run's Continue, nothing else.
  static func ink(_ size: KettuButtonStyle.Size = .regular, fill: Bool = false, pill: Bool = false)
    -> KettuButtonStyle
  {
    KettuButtonStyle(kind: .ink, size: size, fill: fill, pill: pill)
  }
}

/// The kit's round glass button in a bar (`.gbtn`), 42 points: an icon, or a short word.
struct GlassButton<Label: View>: View {
  var prominent = false
  let action: () -> Void
  @ViewBuilder var label: Label

  var body: some View {
    let button = Button(action: action) {
      label
        .font(.system(size: 17, weight: .medium))
        .foregroundStyle(prominent ? Palette.primaryInk : Palette.ink)
        .frame(minWidth: 42, minHeight: 42)
        .contentShape(Capsule())
    }
    if #available(iOS 26.0, *) {
      button
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: Capsule())
    } else {
      // iOS 18 无原生玻璃按压光泽，使用轻缩放提供触控反馈。
      button
        .buttonStyle(PressScale(scale: 0.93))
        .kettuGlass(in: Capsule(), interactive: true)
    }
  }
}

extension GlassButton where Label == AnyView {
  init(_ icon: ImageResource, label: LocalizedStringKey, action: @escaping () -> Void) {
    self.action = action
    self.label = AnyView(Image(icon: icon).font(Typography.icon(20)).accessibilityLabel(Text(label)))
  }
}

/// The account's round picture: its own, else its initial on the kit's slate gradient, or a
/// person while no one is signed in.
struct AccountAvatar: View {
  var name: String?
  var url: URL?
  var size: CGFloat = 36

  var body: some View {
    initial
      .overlay {
        if let url {
          AsyncImage(url: url) { image in
            image.resizable().scaledToFill()
          } placeholder: {
            Color.clear
          }
          .clipShape(Circle())
        }
      }
      .frame(width: size, height: size)
      .accessibilityHidden(true)
  }

  private var initial: some View {
    Circle()
      .fill(
        LinearGradient(
          colors: [Color(light: 0x3B4552, dark: 0x3B4552), Color(light: 0x1A212A, dark: 0x1A212A)], startPoint: .top,
          endPoint: .bottom)
      )
      .overlay {
        if let initial = name?.trimmingCharacters(in: .whitespaces).first {
          Text(String(initial).uppercased())
            .font(.system(size: size * 0.42, weight: .semibold))
            .foregroundStyle(.white)
        } else {
          Image(icon: .user).font(.system(size: size * 0.46)).foregroundStyle(.white)
        }
      }
  }
}

/// Send: gray while there is nothing to send, the blue tint once there is, and the ink Stop while
/// a turn runs with nothing typed.
struct SendButton: View {
  enum Mode { case send, stop }

  var mode: Mode = .send
  var ready = false
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      SendFace(face: mode == .stop ? .stop : ready ? .send : .idle)
    }
    .buttonStyle(.plain)
    .disabled(mode == .send && !ready)
    .accessibilityLabel(mode == .stop ? Text("Stop") : Text("Send"))
  }
}

/// What the send button draws (`.send`): the gray arrow, the blue one, the blue queue mark beside
/// a running turn's Stop, or the ink square of Stop. A change cross-fades in 160 ms with the icon
/// growing from 0.8.
struct SendFace: View {
  enum Face { case idle, send, queue, stop }

  let face: Face
  /// 并排展示独立停止按钮与主发送按钮时收窄外扩点击热区，避免相邻按钮重叠误触。
  var compactHitArea = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    ZStack {
      Circle().fill(ground)
      Group {
        switch face {
        case .stop: RoundedRectangle(cornerRadius: 3, style: .continuous).frame(width: 11, height: 11)
        case .queue: Image(icon: .queue).font(Typography.icon(16, .semibold))
        case .send, .idle: Image(icon: .send).font(Typography.icon(17, .semibold))
        }
      }
      .foregroundStyle(ink)
      .id(face == .stop)
      .transition(reduceMotion ? .opacity : .scale(scale: 0.8).combined(with: .opacity))
    }
    .frame(width: 34, height: 34)
    .contentShape(Circle().inset(by: compactHitArea ? -2 : -5))
    .animation(.easeOut(duration: 0.16), value: face)
  }

  private var ground: Color {
    switch face {
    case .idle: Palette.selected
    case .send, .queue: Palette.primaryBg
    case .stop: Palette.inkFill
    }
  }

  private var ink: Color {
    switch face {
    case .idle: Palette.threadFaint
    case .send, .queue: Palette.primaryInk
    case .stop: Palette.onFill
    }
  }
}

/// The composer's + button (`.cbtn`): the icon alone, in the composer's muted ink.
struct PlusLabel: View {
  var body: some View {
    Image(icon: .plus)
      .font(Typography.icon(20))
      .foregroundStyle(Palette.threadMuted)
      .frame(width: 34, height: 34)
      .contentShape(Rectangle().inset(by: -4))
  }
}

extension View {
  /// Gives a destructive item of a system menu the red of its title. A system menu draws every
  /// icon in the tint, else the foreground style, whatever the item's role.
  func destructiveMenuIcon() -> some View { tint(.red) }
}
