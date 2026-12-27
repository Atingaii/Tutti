import KettuKit
import SwiftUI

/// The pieces the thread's request cards share: the card itself, its heading, its buttons and its
/// choices.
extension View {
  /// A clean interactive card in the thread (`.req`): flat surface with a soft hairline border.
  func requestCard() -> some View {
    let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
    return
      clipShape(shape)
      .background(Palette.card, in: shape)
      .overlay(shape.strokeBorder(Palette.line, lineWidth: 0.5))
  }
}

/// A request card's heading: the agent's mark, then who asks for what, such as
/// "Claude Code wants to run a command".
struct RequestHeading<Trail: View>: View {
  let agentId: String
  let text: Text
  @ViewBuilder var trail: Trail

  var body: some View {
    HStack(spacing: 8) {
      AgentMark(agentId, size: 18)
      text.lineLimit(2).fixedSize(horizontal: false, vertical: true)
      Spacer(minLength: 4)
      trail
    }
    .threadFont(15, relativeTo: .callout)
    .foregroundStyle(Palette.ink)
  }
}

extension RequestHeading where Trail == EmptyView {
  init(agentId: String, text: Text) {
    self.init(agentId: agentId, text: text) { EmptyView() }
  }
}

/// The hairline over a card's answers.
struct CardRule: View {
  var body: some View { Rectangle().fill(Palette.line).frame(height: 0.5) }
}

/// A card's answer, on the kit's buttons: white with a hairline and its icon in color, or the
/// blue-tint primary that does the thing; 36 points tall, 48 from a height of 44.
struct RequestButtonStyle: ButtonStyle {
  var primary = false
  var kind: KettuButtonStyle.Kind?
  var height: CGFloat = 36
  var fill = false

  func makeBody(configuration: Configuration) -> some View {
    KettuButtonStyle(
      kind: kind ?? (primary ? .primary : .secondary), size: height >= 44 ? .large : .regular, fill: fill
    )
    .makeBody(configuration: configuration)
  }
}

/// An answer's label: its icon in its color, then the words.
struct AnswerLabel: View {
  let title: Text
  let icon: ImageResource
  var color: Color?

  var body: some View {
    HStack(spacing: 6) {
      let mark = Image(icon: icon).font(Typography.icon(17))
      if let color { mark.foregroundStyle(color) } else { mark }
      title
        .lineLimit(1)
        .minimumScaleFactor(0.85)
    }
  }
}

/// One choice of a card, which only selects: a hairline tile, or a gray one with an ink edge once
/// chosen; Something else is dashed until it holds words.
struct ChoiceStyle: ButtonStyle {
  var selected = false
  var dashed = false

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, 10)
      .padding(.vertical, 9)
      .choiceGround(selected: selected, dashed: dashed, pressed: configuration.isPressed)
      .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
  }
}

extension View {
  /// Frameless choice row ground: clear at rest, subtle hover when pressed, soft blue tint when
  /// chosen; only custom free-text rows keep a subtle dashed outline.
  func choiceGround(selected: Bool, dashed: Bool = false, pressed: Bool = false) -> some View {
    let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
    return background(selected ? Palette.controlTint : pressed ? Palette.hover : .clear, in: shape)
      .overlay {
        if dashed && !selected {
          shape.strokeBorder(Palette.lineStrong, style: StrokeStyle(lineWidth: 0.75, dash: [4, 3]))
        }
      }
  }
}

/// A choice's radio circle (`.radio`), or the checkbox (`.cbx`) where several can be chosen.
struct ChoiceMark: View {
  var multi = false
  let on: Bool

  var body: some View {
    Group {
      if multi {
        RoundedRectangle(cornerRadius: 5, style: .continuous)
          .strokeBorder(on ? Palette.control : Palette.lineStrong, lineWidth: 1.5)
          .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(on ? Palette.control : .clear))
          .overlay {
            if on {
              Image(icon: .check).font(Typography.icon(14)).foregroundStyle(.white)
            }
          }
      } else {
        Circle().fill(on ? Palette.control : .clear)
          .overlay { if on { Circle().fill(.white).frame(width: 7, height: 7) } }
          .overlay { if !on { Circle().strokeBorder(Palette.lineStrong, lineWidth: 1.5) } }
      }
    }
    .frame(width: 18, height: 18)
    .animation(.snappy(duration: 0.15), value: on)
    .accessibilityHidden(true)
  }
}

/// A quiet line in the thread for a request already answered or answered elsewhere.
struct QuietRequestLine: View {
  let icon: ImageResource
  let text: Text
  var answer: String?

  var body: some View {
    HStack(spacing: 8) {
      Image(icon: icon).font(Typography.icon(15)).accessibilityHidden(true).frame(width: Typography.iconSpace(20))
      (answer.map { text + Text(verbatim: " · ") + Text($0) } ?? text).lineLimit(1)
      Spacer(minLength: 0)
    }
    .threadFont(14, relativeTo: .subheadline)
    .foregroundStyle(.secondary)
    .padding(.leading, 18)
    .frame(minHeight: 30, alignment: .leading)
    .accessibilityElement(children: .combine)
  }
}

/// The answers a request takes on its card: Deny in red, Allow once in green, outlined for
/// something destructive, and Always allow with a green double check, side by side while they fit
/// and stacked when they do not. A quiet answer, such as Edit… or Not now, has its icon in gray.
struct AnswerButtons: View {
  struct Answer: Identifiable {
    enum Look { case deny, allow, destructiveAllow, always, quiet }
    let id: String
    let title: String
    let look: Look
    /// In place of the look's own icon.
    var icon: ImageResource?
  }

  let answers: [Answer]
  /// The answer on its way, which shows a spinner while every button waits.
  var busy: String?
  let answer: (Answer) -> Void

  var body: some View {
    ViewThatFits(in: .horizontal) {
      HStack(spacing: 7) { buttons }
      VStack(spacing: 7) { buttons }
    }
    .holdsNewAnswers()
    .disabled(busy != nil)
  }

  private var buttons: some View {
    ForEach(answers) { item in
      Button {
        answer(item)
      } label: {
        if item.id == busy {
          HStack(spacing: 5) {
            ProgressView().controlSize(.mini)
            Text(item.title).fixedSize()
          }
        } else {
          switch item.look {
          case .deny: AnswerLabel(title: Text(item.title), icon: item.icon ?? .close)
          case .always:
            AnswerLabel(title: Text(item.title), icon: item.icon ?? .checkDouble, color: Palette.ok)
          case .allow, .destructiveAllow: AnswerLabel(title: Text(item.title), icon: item.icon ?? .check)
          case .quiet: AnswerLabel(title: Text(item.title), icon: item.icon ?? .more, color: .secondary)
          }
        }
      }
      .buttonStyle(RequestButtonStyle(kind: kind(item.look), fill: true))
    }
  }

  private func kind(_ look: Answer.Look) -> KettuButtonStyle.Kind {
    switch look {
    case .deny: .deny
    case .allow: .allow
    case .destructiveAllow: .allowOutline
    case .always, .quiet: .secondary
    }
  }
}

/// The subject under a request card's heading: a small icon, then the command, file, site or
/// app, and the computer it is on when that matters.
struct RequestSubject: View {
  let icon: ImageResource
  let text: String
  var mono = false
  /// The computer the subject is on, as "on MacBook Pro".
  var on: String?

  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: 7) {
      Image(icon: icon).font(Typography.icon(15)).foregroundStyle(.secondary)
        .accessibilityHidden(true)
      Text(verbatim: text)
        .font(mono ? Typography.mono(13.5, relativeTo: .footnote).weight(.medium) : .system(size: 14, weight: .medium))
        .foregroundStyle(Palette.ink)
        .lineLimit(3)
      if let on {
        Text("on \(on)").threadFont(13.5, relativeTo: .footnote).foregroundStyle(.secondary).fixedSize()
      }
    }
    .padding(.leading, 26)
  }
}

/// The reason under a request card's subject, beside a bar, as the permission card shows the
/// agent's words.
struct RequestReason<Content: View>: View {
  @ViewBuilder var content: Content

  var body: some View {
    content
      .threadFont(13.5, relativeTo: .footnote)
      .foregroundStyle(.secondary)
      .fixedSize(horizontal: false, vertical: true)
      .padding(.leading, 10)
      .overlay(alignment: .leading) { Rectangle().fill(Palette.line).frame(width: 2) }
      .padding(.leading, 26)
  }
}

extension RequestReason where Content == Text {
  init(_ text: Text) { self.init { text } }
}

/// A small line at a card's foot: where something happens, or how long it may wait.
struct RequestNote: View {
  var icon: ImageResource?
  let text: Text

  var body: some View {
    HStack(spacing: 6) {
      if let icon {
        Image(icon: icon).font(Typography.icon(14)).accessibilityHidden(true)
      }
      text
    }
    .threadFont(12.5, relativeTo: .caption)
    .foregroundStyle(.tertiary)
    .padding(.leading, 26)
  }
}

/// "Auto-deny in 1:52", counted down each second from when the host stops waiting.
struct AutoDenyNote: View {
  /// The host's milliseconds since 1970.
  let expiresAt: Double
  let clock: HostClock

  var body: some View {
    TimelineView(.periodic(from: .now, by: 1)) { context in
      let left = Int(clock.secondsLeft(until: expiresAt, at: context.date).rounded(.up))
      RequestNote(
        icon: .timer,
        text: Text("Auto-deny in \(Text(verbatim: String(format: "%d:%02d", left / 60, left % 60)).monospacedDigit())"))
    }
  }
}

/// A form-like card's heading: its icon, then the question and a line under it.
struct AskHeading: View {
  let icon: ImageResource
  let title: Text
  let note: Text

  var body: some View {
    HStack(alignment: .top, spacing: 9) {
      Image(icon: icon).font(Typography.icon(19)).foregroundStyle(Palette.ink)
        .frame(width: Typography.iconSpace(20)).padding(.top, 1).accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 2) {
        title.fontWeight(.semibold).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
        note.threadFont(13.5, relativeTo: .footnote).foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
    .threadFont(15, relativeTo: .callout)
  }
}

/// How an answered request's line starts: a green check, a red cross, a gray icon, or a spinner
/// while what was answered is still on its way.
enum AnsweredMark { case ok, no, quiet(ImageResource), busy }

/// A request once answered, folded to one line: a green check or a red cross, the answer in ink,
/// what it was about in gray, and the paired device that gave it at the end unless it was this one.
struct AnsweredRequestLine<Trail: View>: View {
  typealias Mark = AnsweredMark

  let mark: Mark
  let answer: String
  var subject: String?
  var mono = false
  /// The name of the paired device that answered, when it was another one.
  var device: String?
  @ViewBuilder var trail: Trail

  var body: some View {
    DoneLine(mark: mark, answer: answer, subject: subject, mono: mono, device: device) { trail }
  }
}

/// The folded line every answered request draws: its mark, the answer in ink, a faint dot and
/// what it was about in gray, then what ends it, the device that answered or an action.
struct DoneLine<End: View>: View {
  let mark: AnsweredMark
  let answer: String
  var subject: String?
  var mono = false
  var device: String?
  /// What it was about when part of it is code, in place of `subject`.
  var subjectText: Text?
  @ViewBuilder var end: End

  private var about: Text? {
    if let subjectText { return subjectText }
    guard let subject, !subject.isEmpty else { return nil }
    return mono ? Text(verbatim: subject).font(Typography.mono(12.5, relativeTo: .footnote)) : Text(verbatim: subject)
  }

  var body: some View {
    Group {
      if about != nil {
        HStack(spacing: 7) {
          markIcon
          Text(verbatim: answer)
            .fontWeight(.medium)
            .foregroundStyle(Palette.threadInk)
            .lineLimit(1)
            .layoutPriority(2)
          if let about {
            Text(verbatim: "·").foregroundStyle(Palette.threadFaint).padding(.horizontal, -2)
            about
              .foregroundStyle(Palette.threadMuted)
              .lineLimit(1)
              .truncationMode(.tail)
              .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
          }
          if let device {
            Text(verbatim: device)
              .threadFont(13, relativeTo: .footnote)
              .foregroundStyle(Palette.threadMuted)
              .lineLimit(1)
              .layoutPriority(1)
          }
          end.layoutPriority(2)
        }
      } else {
        AdaptiveHeaderRow(spacing: 8, stackedSpacing: 4, trailingIndent: Typography.iconSpace(16) + 7) {
          HStack(spacing: 7) {
            markIcon
            Text(verbatim: answer)
              .fontWeight(.medium)
              .foregroundStyle(Palette.threadInk)
              .lineLimit(2)
              .fixedSize(horizontal: false, vertical: true)
            if let device {
              Text(verbatim: "·").foregroundStyle(Palette.threadFaint).padding(.horizontal, -2)
              Text(verbatim: device)
                .threadFont(13, relativeTo: .footnote)
                .foregroundStyle(Palette.threadMuted)
                .lineLimit(1)
            }
          }
        } trailing: {
          end
        }
      }
    }
    .threadFont(14, relativeTo: .subheadline)
    .foregroundStyle(Palette.threadText)
    .frame(minWidth: 0, maxWidth: .infinity, minHeight: 26, alignment: .leading)
    .accessibilityElement(children: .combine)
  }

  private var markIcon: some View {
    Group {
      switch mark {
      case .ok: Image(icon: .checkCircle).foregroundStyle(Palette.ok)
      case .no: Image(icon: .xCircle).foregroundStyle(Palette.dangerStrong)
      case .quiet(let icon): Image(icon: icon).foregroundStyle(Palette.threadFaint)
      case .busy: ProgressView().controlSize(.mini)
      }
    }
    .font(Typography.icon(16))
    .frame(width: Typography.iconSpace(16))
    .accessibilityHidden(true)
  }
}

/// "Hide answers ⌃" or "Show plan ⌄" at a done line's end.
struct DoneLineToggle: View {
  let title: Text
  let open: Bool

  var body: some View {
    HStack(spacing: 3) {
      title.lineLimit(1)
      Image(icon: open ? .chevronUp : .chevronDown).font(Typography.icon(12))
    }
    .threadFont(13, relativeTo: .footnote)
    .foregroundStyle(Palette.threadMuted)
  }
}

/// The answers or values a done line opens, as label and value rows on a gray box.
struct DoneLineBox<Content: View>: View {
  @ViewBuilder var content: Content

  var body: some View {
    VStack(alignment: .leading, spacing: 5) { content }
      .threadFont(13.5, relativeTo: .footnote)
      .padding(.horizontal, 12)
      .padding(.top, 9)
      .padding(.bottom, 10)
      .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
      .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
      .padding(.leading, 23)
      .padding(.top, -2)
      .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
  }
}

/// 展开盒中的单组键值行：短值左右排布，长文本或大字号下自动折为上下堆叠并完整换行，避免横向溢出。
struct DoneLineRow<Value: View>: View {
  let label: Text
  @ViewBuilder var value: Value

  var body: some View {
    AdaptiveKeyValueRow(spacing: 10, stackedSpacing: 3) {
      label.foregroundStyle(Palette.threadMuted)
    } value: {
      value
    }
  }
}

extension AnsweredRequestLine where Trail == EmptyView {
  init(_ mark: Mark, _ answer: String, subject: String? = nil, mono: Bool = false, device: String? = nil) {
    self.init(mark: mark, answer: answer, subject: subject, mono: mono, device: device) { EmptyView() }
  }
}

/// A small button at a folded line's end, such as Undo or Revoke.
struct LineButton: View {
  let title: Text
  var icon: ImageResource?
  var busy = false
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      HStack(spacing: 4) {
        if busy {
          ProgressView().controlSize(.mini)
        } else if let icon {
          Image(icon: icon).font(Typography.icon(14))
        }
        title.threadFont(13, .medium, relativeTo: .footnote)
      }
      .foregroundStyle(Palette.ink)
      .padding(.horizontal, 10)
      .frame(height: 26)
      .background(Palette.subtle, in: Capsule())
      .contentShape(Capsule())
    }
    .buttonStyle(.plain)
    .disabled(busy)
    .fixedSize()
  }
}

/// A note across the thread on a small gray pill, its rules fading out towards the column's edges.
struct ThreadDivider<Label: View>: View {
  @ViewBuilder var label: Label

  var body: some View {
    HStack(spacing: 10) {
      rule(.leading)
      HStack(spacing: 5) { label }
        .lineLimit(1)
        .padding(.horizontal, 10)
        .frame(height: 24)
        .background(Palette.subtle, in: Capsule())
        .layoutPriority(1)
      rule(.trailing)
    }
    .threadFont(12.5, relativeTo: .caption)
    .foregroundStyle(Palette.threadMuted)
    .accessibilityElement(children: .combine)
  }

  private func rule(_ edge: HorizontalEdge) -> some View {
    LinearGradient(
      colors: [Palette.lineStrong.opacity(0), Palette.lineStrong],
      startPoint: edge == .leading ? .leading : .trailing,
      endPoint: edge == .leading ? .trailing : .leading
    )
    .frame(height: 0.5)
  }
}

extension ThreadDivider {
  init(icon: ImageResource, text: Text) where Label == TupleView<(DividerIcon, Text)> {
    self.init {
      DividerIcon(icon: icon); text
    }
  }
}

/// The 13 pt icon a divider's pill leads with.
struct DividerIcon: View {
  let icon: ImageResource

  var body: some View {
    Image(icon: icon).font(Typography.icon(13)).accessibilityHidden(true)
  }
}

extension SessionModel {
  /// The name the host knows a paired device by, unless it is this one, whose answers need none.
  func otherDevice(_ device: FromDevice?) -> String? {
    guard let device, device.name != host.deviceName else { return nil }
    return device.name
  }
}
