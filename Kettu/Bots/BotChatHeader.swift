import KettuKit
import SwiftUI

/// Whether the header over a Bot's chat is drawn in: once a finger moves the thread up, until one
/// moves it down again, and while the user types. A class of its own, so a flip redraws the header
/// and not the thread under it.
@MainActor @Observable
final class BotHeaderState {
  private(set) var tight = false
  /// How much lower the header ends when it is not drawn in.
  var lift: CGFloat = 0
  /// The middle of the bar's buttons on the screen, which the header is level with once drawn in.
  var barMiddle: CGFloat?
  /// How wide the picture and the name are next to each other.
  var rowWidth: CGFloat = 0
  @ObservationIgnored private var movedUp = false
  @ObservationIgnored private var atTop = false
  @ObservationIgnored private var typing = false
  /// Where the finger last turned around, from where it went down.
  @ObservationIgnored private var turn: CGFloat = 0

  /// How far a finger goes one way before the header follows it.
  private static let travel: CGFloat = 16

  /// The finger that moves the thread is `y` below where it went down. Only the finger counts: a
  /// reply being written and earlier messages coming in move the thread too.
  func dragged(_ y: CGFloat, began: Bool) {
    if began { turn = y }
    if movedUp {
      turn = min(turn, y)
      guard y - turn > Self.travel else { return }
    } else {
      turn = max(turn, y)
      guard turn - y > Self.travel else { return }
    }
    movedUp.toggle()
    turn = y
    settle()
  }

  /// `atTop` is where the thread begins: nothing lies under the header there, so it has all its room.
  func setAtTop(_ next: Bool) {
    atTop = next
    settle()
  }

  func setTyping(_ next: Bool) {
    typing = next
    settle()
  }

  /// Another chat of the Bot came on screen, at its end.
  func startOver() {
    movedUp = false
    settle()
  }

  private func settle() {
    let next = (movedUp || typing) && !atTop
    if tight != next { tight = next }
  }

  static func motion(calm: Bool) -> Animation {
    calm ? .easeOut(duration: 0.15) : .spring(duration: 0.38, bounce: 0.24)
  }
}

extension EnvironmentValues {
  /// The header over a Bot's chat, for what floats under it.
  @Entry var botHeader: BotHeaderState?
}

/// Keeps what floats at the top of a Bot's chat right under the header: it moves up when the header
/// is drawn in. The modifier alone reads the header, so the thread is not drawn again for it.
private struct UnderBotHeader: ViewModifier {
  /// Grows up to the header rather than moving there.
  let grows: Bool
  @Environment(\.botHeader) private var header
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  func body(content: Content) -> some View {
    let tight = header?.tight ?? false
    let lift = tight ? header?.lift ?? 0 : 0
    content
      .padding(.top, grows ? -lift : 0)
      .offset(y: grows ? 0 : -lift)
      .animation(BotHeaderState.motion(calm: reduceMotion), value: tight)
  }
}

extension View {
  func underBotHeader(grows: Bool = false) -> some View { modifier(UnderBotHeader(grows: grows)) }
}

/// The top of a Bot's chat (`.bhd`): its picture, moving with what it does, over its name and one
/// line of state, all of which open About. It starts level with the bar's buttons and the thread
/// fades out under it. Drawn in, the small picture stands before the name between the bar's buttons,
/// as on the pages with a shrinking head, and the thread shows about 75 points more. The room it
/// holds over the thread stays the same, so nothing jumps.
struct BotChatHeader: View {
  let bot: BotView
  let host: HostModel
  let line: BotStateLine
  let state: BotHeaderState
  let open: () -> Void

  /// How far the navigation bar reaches below the screen's own safe area.
  @State private var barHeight: CGFloat = 44
  @State private var width: CGFloat = 390
  @State private var nameSize = CGSize.zero
  @ScaledMetric(relativeTo: .headline) private var nameHeight: CGFloat = 23
  @ScaledMetric(relativeTo: .footnote) private var lineHeight: CGFloat = 18
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  private static let picture: CGFloat = 72
  private static let gap: CGFloat = 6
  /// The arrow after the name, with its space.
  private static let arrow: CGFloat = 14

  private var tallHeight: CGFloat { Self.picture + Self.gap + nameHeight + lineHeight }
  private var tightHeight: CGFloat { max(44, rowMiddle + 15) }
  /// The middle of the drawn in header, from the header's top.
  private var rowMiddle: CGFloat {
    guard let bar = state.barMiddle else { return 22 }
    return min(max(bar - Self.screenTop, 15), max(barHeight - 15, 22))
  }

  var body: some View {
    let tight = state.tight
    Color.clear
      .frame(height: max(0, tallHeight + 13 - barHeight))
      .frame(maxWidth: .infinity)
      .onGeometryChange(for: CGRect.self) {
        $0.frame(in: .global)
      } action: { frame in
        guard GeometrySafety.isValidRect(frame) else { return }
        let next = GeometrySafety.clamped(frame.minY - Self.screenTop, min: 0, max: 80)
        if abs(next - barHeight) > 0.5 { barHeight = next }
        let safeWidth = GeometrySafety.nonNegativeFinite(frame.width)
        if abs(safeWidth - width) > 0.5 { width = safeWidth }
      }
      .overlay(alignment: .top) {
        ZStack(alignment: .top) {
          ground(tight ? tightHeight + 20 : tallHeight + 31)
          face(tight)
        }
        .offset(y: -barHeight)
        .animation(BotHeaderState.motion(calm: reduceMotion), value: tight)
      }
      .onChange(of: tallHeight - tightHeight, initial: true) { _, less in state.lift = less - 1 }
      .onChange(of: nameSize.width, initial: true) { _, name in
        state.rowWidth = ShrinkingHeadLook.small + ShrinkingHeadLook.smallGap + name + Self.arrow
      }
  }

  /// The page's own colour behind the header, up over the status bar, thinning out at its end.
  private func ground(_ height: CGFloat) -> some View {
    VStack(spacing: 0) {
      Palette.app
      LinearGradient(colors: [Palette.app, Palette.app.opacity(0)], startPoint: .top, endPoint: .bottom)
        .frame(height: 24)
    }
    .frame(height: height + 200)
    .padding(.top, -200)
    .frame(height: height, alignment: .top)
    .allowsHitTesting(false)
  }

  private func face(_ tight: Bool) -> some View {
    let picture = BotAvatarView(
      avatar: bot.avatar, size: Self.picture, status: bot.status, unread: bot.unread, isPrivate: bot.isPrivate,
      offline: !host.state.isConnected, host: host, botId: bot.id, fallbackName: bot.name, ground: Palette.app,
      showStatusDot: false)
    let small = ShrinkingHeadLook.small
    let smallGap = ShrinkingHeadLook.smallGap
    // A name in large type still fits the bar.
    let nameScale = min(1, 27 / max(nameSize.height, 1))
    // Between the bar's buttons there is less room for a long name.
    let widest = tight ? min(260, width - 184 - small - smallGap - Self.arrow) : 260
    return Button(action: open) {
      ZStack(alignment: .top) {
        picture
          .faceHead(FaceFlight.key(host, bot.id), picture)
          .modifier(
            BotPictureMove(
              drawnIn: tight ? 1 : 0, scale: small / Self.picture, top: rowMiddle - small / 2,
              aside: -(nameSize.width * nameScale + smallGap + Self.arrow) / 2))
        HStack(spacing: 1) {
          Text(verbatim: bot.name)
            .font(Typography.scaled(17.5, .semibold, relativeTo: .headline))
            .tracking(-0.35)
            .foregroundStyle(Palette.ink)
            .onGeometryChange(for: CGSize.self) {
              $0.size
            } action: {
              guard GeometrySafety.isValidSize($0) else { return }
              nameSize = $0
            }
          Image(icon: .chevronRight).font(Typography.icon(14, .semibold)).foregroundStyle(Palette.faint)
            .frame(width: Self.arrow - 1)
        }
        .lineLimit(1)
        .padding(.leading, Self.arrow)
        .frame(maxWidth: max(80, widest) + 2 * Self.arrow)
        .frame(height: nameHeight)
        .modifier(
          BotNameMove(
            drawnIn: tight ? 1 : 0, from: Self.picture + Self.gap, to: rowMiddle - nameHeight / 2,
            aside: (small + smallGap - Self.arrow) / 2, scale: nameScale))
        BotStateText(line: line)
          .frame(height: lineHeight)
          .frame(maxWidth: 260)
          .opacity(tight ? 0 : 1)
          .offset(y: Self.picture + Self.gap + nameHeight)
      }
      .frame(height: tight ? tightHeight : tallHeight, alignment: .top)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(line.text.isEmpty ? Text(verbatim: bot.name) : Text(verbatim: "\(bot.name), \(line.text)"))
    .accessibilityHint("Opens what this Bot is and can do")
    .accessibilityAddTraits(.isButton)
  }

  /// The status bar's height, or the cutout's.
  private static var screenTop: CGFloat {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    let window = scenes.first { $0.activationState == .foregroundActive }?.keyWindow ?? scenes.first?.keyWindow
    return window?.safeAreaInsets.top ?? 0
  }
}

/// The way of the header's picture as it is drawn in. It is small before it moves aside, so it and
/// the rising name do not cross.
private struct BotPictureMove: ViewModifier, Animatable {
  var drawnIn: CGFloat
  /// Its size, top and place aside once drawn in.
  let scale: CGFloat
  let top: CGFloat
  let aside: CGFloat

  var animatableData: CGFloat {
    get { drawnIn }
    set { drawnIn = newValue }
  }

  func body(content: Content) -> some View {
    content
      .scaleEffect(1 + (scale - 1) * BotHeadPath.ease(drawnIn / 0.7), anchor: .top)
      .offset(x: aside * BotHeadPath.aside(drawnIn), y: top * drawnIn)
  }
}

/// The way of the header's name: up to the bar's buttons and after the picture.
private struct BotNameMove: ViewModifier, Animatable {
  var drawnIn: CGFloat
  let from: CGFloat
  let to: CGFloat
  let aside: CGFloat
  let scale: CGFloat

  var animatableData: CGFloat {
    get { drawnIn }
    set { drawnIn = newValue }
  }

  func body(content: Content) -> some View {
    content
      .scaleEffect(1 + (scale - 1) * BotHeadPath.aside(drawnIn))
      .offset(x: aside * BotHeadPath.aside(drawnIn), y: from + (to - from) * drawnIn)
  }
}

private enum BotHeadPath {
  static func ease(_ t: CGFloat) -> CGFloat {
    let t = min(max(t, 0), 1)
    return t * t * (3 - 2 * t)
  }

  /// The picture is over the name for as long as it is big.
  static func aside(_ drawnIn: CGFloat) -> CGFloat { ease((drawnIn - 0.35) / 0.65) }
}

/// A Bot's line of state (`.bhd-s`): moving dots before work under way, orange when it waits.
struct BotStateText: View {
  let line: BotStateLine
  var size: CGFloat = 13.5

  var body: some View {
    HStack(spacing: 6) {
      if line.working { DotMatrix(phase: .chase, size: 12, tint: Palette.fox) }
      Text(verbatim: line.text)
        .font(Typography.scaled(size, relativeTo: .footnote))
        .foregroundStyle(line.warm ? Palette.att : Palette.ink3)
        .lineLimit(1)
    }
  }
}

// MARK: - What SessionScreen puts in its bar

/// The part of the header that lies under the navigation bar, which takes the touches there: a
/// clear button over the picture, and over the name too once that is level with the bar's buttons.
struct BotNavTitleView: View {
  let context: BotChatHeaderContext

  var body: some View {
    let head = context.head
    Button(action: context.onOpenAbout) {
      Color.clear.frame(width: head.tight ? max(120, head.rowWidth) : 120, height: 44).contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .onGeometryChange(for: CGFloat.self) {
      $0.frame(in: .global).midY
    } action: {
      if $0 > 0 { head.barMiddle = $0 }
    }
    .accessibilityHidden(true)
  }
}

/// The chats button at the bar's end, a blue dot on it while another chat has something new. An
/// external Bot whose account has one conversation has none.
struct BotNavTrailingActions: ToolbarContent {
  let context: BotChatHeaderContext

  var body: some ToolbarContent {
    if context.bot.external?.provider.abilities.conversations != false {
      ToolbarItem(placement: .topBarTrailing) { BotChatsButton(context: context) }
    }
  }
}

private struct BotChatsButton: View {
  let context: BotChatHeaderContext

  var body: some View {
    PopButton(items: context.chats) {
      Image(icon: .chat)
        .overlay(alignment: .topTrailing) {
          if context.hasNewElsewhere {
            Circle().fill(Palette.control).frame(width: 9, height: 9)
              .overlay(Circle().strokeBorder(Palette.app, lineWidth: 1.5).padding(-1.5))
              .offset(x: 4, y: -3)
          }
        }
    }
    .accessibilityLabel("Chats")
    .accessibilityValue(context.hasNewElsewhere ? Text("Something new") : Text(verbatim: ""))
  }
}
