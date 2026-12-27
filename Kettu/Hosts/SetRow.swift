import KettuKit
import SwiftUI

// The rows of the settings pages (`.frow`): a mark, a title with a tag and a second line, and at the
// end a value, a menu's value, a switch or a small button. Every page of an agent's, a computer's
// and this device's settings is drawn with these.

/// What leads a row: a line icon, an agent's mark or any drawing of 20 to 30 points.
enum SetLead {
  case none
  case icon(ImageResource)
  case agent(String)
  case art(AnyView)
  /// A picture wider than the icons' column, such as an app's icon.
  case picture(AnyView)

  static func view(_ content: some View) -> SetLead { .art(AnyView(content)) }
}

/// A row's mark and words, for rows whose end is their own.
struct SetLabel: View {
  let title: Text
  var note: Text?
  var tag: Text?
  var lead = SetLead.none
  var mono = false
  /// The note's own color, for a problem.
  var noteTone: Color?
  /// How many lines the note takes at the most; nil for as many as it needs.
  var noteLines: Int? = 2
  var danger = false
  @Environment(\.isEnabled) private var isEnabled
  @Environment(\.dynamicTypeSize) private var typeSize

  var body: some View {
    switch lead {
    case .none: words
    case .icon(let icon):
      Label {
        words
      } icon: {
        Image(icon: icon).foregroundStyle(Palette.iconInk)
      }
    case .agent(let id):
      Label {
        words
      } icon: {
        AgentMark(id, size: 21)
      }
    case .art(let art):
      Label {
        words
      } icon: {
        art
      }
    case .picture(let picture):
      HStack(spacing: 13) {
        picture
        words.alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
      }
    }
  }

  private var words: some View {
    VStack(alignment: .leading, spacing: 2.5) {
      HStack(spacing: 7) {
        title.font(mono ? Typography.mono(13.5, relativeTo: .footnote) : Typography.body)
          .foregroundStyle(danger ? Palette.danger : isEnabled ? Palette.ink : Palette.ink3)
          .lineLimit(mono ? 1 : typeSize.isAccessibilitySize ? nil : 2)
          .fixedSize(horizontal: false, vertical: true)
        if let tag { KindTag(tag) }
      }
      if let note {
        note.font(Typography.facts).foregroundStyle(noteTone ?? Palette.ink3)
          .lineLimit(typeSize.isAccessibilitySize ? nil : noteLines)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
    .padding(.vertical, note == nil ? 0 : 1.5)
    .multilineTextAlignment(.leading)
  }
}

/// The words of a row beside its end: the end takes what it needs while the title keeps its line, and
/// half the row at the most once they cannot both have it. At the accessibility text sizes a wide end
/// goes under the words, in line with them.
private struct SetRowLayout: Layout {
  var large = false
  private let spacing: CGFloat = 12

  private struct Plan {
    var words: CGRect
    var end: CGRect
    /// What the end is offered: a stack offered exactly what it needs still shares it out evenly and
    /// cuts its widest part, so one that fits is offered no width.
    var offer: ProposedViewSize
    var size: CGSize
  }

  private func arrange(_ subviews: Subviews, _ width: CGFloat?) -> Plan {
    let ideal = subviews.map { $0.sizeThatFits(.unspecified).width }
    let total = width.flatMap { $0.isFinite ? $0 : nil } ?? ideal.reduce(spacing, +)
    let end = ideal[1]
    let under = large && end > total / 4
    let room = under ? total : max(total / 2, total - ideal[0] - spacing)
    let taken = min(end, room)
    let offer = end <= room ? ProposedViewSize.unspecified : ProposedViewSize(width: taken, height: nil)
    let left = end == 0 || under ? total : max(0, total - taken - spacing)
    let words = subviews[0].sizeThatFits(ProposedViewSize(width: left, height: nil))
    let tall = end == 0 ? 0 : subviews[1].sizeThatFits(offer).height
    guard under else {
      let height = max(words.height, tall)
      return Plan(
        words: CGRect(x: 0, y: (height - words.height) / 2, width: left, height: words.height),
        end: CGRect(x: total - taken, y: (height - tall) / 2, width: taken, height: tall), offer: offer,
        size: CGSize(width: total, height: height))
    }
    let start =
      subviews[0].dimensions(in: ProposedViewSize(width: left, height: nil))[explicit: .listRowSeparatorLeading] ?? 0
    return Plan(
      words: CGRect(x: 0, y: 0, width: left, height: words.height),
      end: CGRect(x: min(max(0, start), total - taken), y: words.height + 6, width: taken, height: tall), offer: offer,
      size: CGSize(width: total, height: words.height + 6 + tall))
  }

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    guard subviews.count == 2 else { return subviews.first?.sizeThatFits(proposal) ?? .zero }
    return arrange(subviews, proposal.width).size
  }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    guard subviews.count == 2 else {
      subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
      return
    }
    let plan = arrange(subviews, bounds.width)
    subviews[0].place(
      at: CGPoint(x: bounds.minX, y: bounds.minY + plan.words.minY),
      proposal: ProposedViewSize(width: plan.words.width, height: nil))
    guard plan.end.width > 0 else { return }
    subviews[1].place(
      at: CGPoint(x: bounds.minX + plan.end.minX, y: bounds.minY + plan.end.minY), proposal: plan.offer)
  }
}

/// A row: its words, then what stands at its end.
struct SetRow<End: View>: View {
  let label: SetLabel
  @ViewBuilder var end: End
  @Environment(\.dynamicTypeSize) private var typeSize

  init(
    _ title: Text, note: Text? = nil, tag: Text? = nil, lead: SetLead = .none, mono: Bool = false,
    noteTone: Color? = nil, noteLines: Int? = 2, @ViewBuilder end: () -> End
  ) {
    label = SetLabel(
      title: title, note: note, tag: tag, lead: lead, mono: mono, noteTone: noteTone, noteLines: noteLines)
    self.end = end()
  }

  var body: some View {
    SetRowLayout(large: typeSize.isAccessibilitySize) {
      label
      HStack(spacing: 0) { end }
        .font(Typography.scaled(15, relativeTo: .subheadline))
        .foregroundStyle(Palette.ink2)
        .lineLimit(1)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .contentShape(Rectangle())
  }
}

extension SetRow where End == SetValue {
  init(
    _ title: Text, note: Text? = nil, tag: Text? = nil, lead: SetLead = .none, value: Text? = nil,
    monoValue: Bool = false
  ) {
    self.init(title, note: note, tag: tag, lead: lead) { SetValue(text: value, mono: monoValue) }
  }
}

/// A row's value: 15 points in the secondary gray, or in the code face, cut in the middle.
struct SetValue: View {
  let text: Text?
  var mono = false
  /// Where it is cut when it does not fit: the end, or the middle of a path.
  var cut: Text.TruncationMode?

  var body: some View {
    if let text {
      text
        .font(mono ? Typography.mono(13.5, relativeTo: .footnote) : Typography.scaled(15, relativeTo: .subheadline))
        .foregroundStyle(Palette.ink2)
        .lineLimit(1)
        .truncationMode(cut ?? (mono ? .middle : .tail))
        .monospacedDigit()
    }
  }
}

/// The chevron of a row that leads on.
struct SetChevron: View {
  var body: some View {
    Image(icon: .chevronRight).font(Typography.icon(14, .semibold)).foregroundStyle(Palette.faint)
      .accessibilityHidden(true)
  }
}

/// A row that opens another page of this app by its route.
struct SetLink<End: View>: View {
  let route: AppRoute
  /// Without its chevron, where a button stands at the row's end.
  var chevron = true
  let row: SetRow<End>

  init(_ route: AppRoute, chevron: Bool = true, @ViewBuilder row: () -> SetRow<End>) {
    self.route = route
    self.chevron = chevron
    self.row = row()
  }

  var body: some View {
    RowLink(value: route) {
      HStack(spacing: 6) {
        row
        if chevron { SetChevron() }
      }
    }
  }
}

/// A row that opens a page made here.
struct SetPush<Page: View, Row: View>: View {
  let page: () -> Page
  let row: Row

  init(@ViewBuilder _ page: @escaping () -> Page, @ViewBuilder label row: () -> Row) {
    self.page = page
    self.row = row()
  }

  var body: some View {
    RowLink(destination: page) {
      HStack(spacing: 6) {
        row.frame(maxWidth: .infinity, alignment: .leading)
        SetChevron()
      }
    }
  }
}

/// A row that acts, such as opening a drawer, with the chevron a link has.
struct SetAction<End: View>: View {
  var chevron = true
  let row: SetRow<End>
  let action: () -> Void

  init(chevron: Bool = true, action: @escaping () -> Void, @ViewBuilder row: () -> SetRow<End>) {
    self.chevron = chevron
    self.action = action
    self.row = row()
  }

  var body: some View {
    Button(action: action) {
      HStack(spacing: 6) {
        row
        if chevron { SetChevron() }
      }
      .contentShape(Rectangle())
    }
  }
}

/// A row whose value is chosen from a menu that opens at it.
struct SetMenu: View {
  let title: Text
  var note: Text?
  var lead = SetLead.none
  let value: Text
  var mono = false
  var cut: Text.TruncationMode?
  let items: () -> [PopItem]

  init(
    _ title: Text, note: Text? = nil, lead: SetLead = .none, value: Text, mono: Bool = false,
    cut: Text.TruncationMode? = nil, items: @escaping () -> [PopItem]
  ) {
    self.title = title
    self.note = note
    self.lead = lead
    self.value = value
    self.mono = mono
    self.cut = cut
    self.items = items
  }

  var body: some View {
    PopButton(items: items) {
      SetRow(title, note: note, lead: lead) {
        HStack(spacing: 5) {
          SetValue(text: value, mono: mono, cut: cut)
          Image(icon: .upDown).font(Typography.icon(14)).foregroundStyle(Palette.ink3)
        }
      }
    }
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(.isButton)
  }
}

/// A row with a switch.
struct SetSwitch: View {
  let title: Text
  var note: Text?
  var lead = SetLead.none
  var noteTone: Color?
  @Binding var on: Bool

  init(_ title: Text, note: Text? = nil, lead: SetLead = .none, noteTone: Color? = nil, on: Binding<Bool>) {
    self.title = title
    self.note = note
    self.lead = lead
    self.noteTone = noteTone
    _on = on
  }

  var body: some View {
    Toggle(isOn: $on) {
      SetLabel(title: title, note: note, lead: lead, noteTone: noteTone, noteLines: nil)
    }
    // The switch reads the words of its label twice: say them once. The style is set again, as the
    // form's would draw the words beside the switch it stands for.
    .accessibilityRepresentation {
      Toggle(isOn: $on) {
        title
        if let note { note }
      }
      .toggleStyle(.switch)
    }
  }
}

/// A destructive row that leads with its icon (`.frow.danger`).
struct SetDanger: View {
  let title: Text
  var icon: ImageResource = .trash
  let action: () -> Void

  var body: some View {
    Button(role: .destructive, action: action) {
      SetLabel(title: title, lead: .icon(icon), danger: true)
        .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
    }
  }
}

/// A group's label with how many it holds and a small action at its end.
struct SetHead<End: View>: View {
  let title: Text
  var count: Int?
  @ViewBuilder var end: End

  var body: some View {
    HStack(spacing: 6) {
      title
      if let count {
        Text(count, format: .number).monospacedDigit().fontWeight(.regular).foregroundStyle(Palette.faint)
      }
      Spacer(minLength: 8)
      end.lineLimit(1)
    }
  }
}

extension SetHead where End == EmptyView {
  init(_ title: Text, count: Int? = nil) {
    self.init(title: title, count: count) { EmptyView() }
  }
}

/// A group label's action, in the primary blue (`.linkbtn`).
struct SetHeadButton: View {
  let title: Text
  var busy = false
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      HStack(spacing: 5) {
        if busy { ProgressView().controlSize(.mini) }
        title.font(Typography.section).foregroundStyle(Palette.primaryInk)
      }
      .padding(.vertical, 10)
      .padding(.leading, 12)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .padding(.vertical, -10)
    .disabled(busy)
  }
}

/// What a page is about, at its top (`.heroa`): the mark on a white tile, the name with its tag, one
/// line of facts, and the page's main switch or button at the end.
struct SetHero<Mark: View, End: View>: View {
  let title: Text
  var tag: Text?
  var line: Text?
  var host: HostModel?
  @ViewBuilder var mark: Mark
  @ViewBuilder var end: End

  var body: some View {
    HStack(spacing: 13) {
      let shape = RoundedRectangle(cornerRadius: 15, style: .continuous)
      mark
        .frame(width: 52, height: 52)
        .background { Color.clear.raised(.card, in: shape) }
      VStack(alignment: .leading, spacing: 1) {
        HStack(spacing: 7) {
          title
            .font(Typography.scaled(21, .bold, relativeTo: .title3))
            .tracking(-0.45)
            .foregroundStyle(Palette.ink)
            .lineLimit(2)
            .minimumScaleFactor(0.8)
          if let tag { KindTag(tag) }
        }
        HStack(spacing: 4) {
          if let host {
            HostIcon(host.info, size: 11, relativeTo: .caption)
            if let line {
              Text("\(Text(verbatim: host.displayName)) · \(line)")
            } else {
              Text(verbatim: host.displayName)
            }
          } else {
            line
          }
        }
        .font(Typography.scaled(14, relativeTo: .subheadline))
        .foregroundStyle(Palette.ink2)
        .lineLimit(2)
      }
      .accessibilityElement(children: .combine)
      .accessibilityAddTraits(.isHeader)
      Spacer(minLength: 4)
      end.fixedSize()
    }
    .padding(.horizontal, 4)
    .padding(.bottom, 2)
    .formBareRow()
  }
}

extension SetHero where End == EmptyView {
  init(title: Text, tag: Text? = nil, line: Text? = nil, host: HostModel? = nil, @ViewBuilder mark: () -> Mark) {
    self.init(title: title, tag: tag, line: line, host: host, mark: mark) { EmptyView() }
  }
}

/// A page's one plain sentence under its bar (`.lead`).
struct SetLeadText: View {
  let text: Text

  var body: some View {
    text
      .font(Typography.scaled(14.5, relativeTo: .subheadline))
      .foregroundStyle(Palette.ink3)
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, 16)
      .formBareRow()
  }
}

/// How full something is: a six point bar, with a tick at how far its time has gone (`.tb`).
struct SetPaceBar: View {
  let fraction: Double
  var pace: Double?
  var tone: Color = Palette.limitOk
  var height: CGFloat = 6

  var body: some View {
    GeometryReader { geo in
      Capsule().fill(Palette.ringTrack)
        .overlay(alignment: .leading) {
          Capsule().fill(tone).frame(width: geo.size.width * min(max(fraction, 0), 1))
        }
        .overlay(alignment: .leading) {
          if let pace {
            RoundedRectangle(cornerRadius: 1).fill(Palette.ink)
              .frame(width: 2, height: height * 2)
              .background { RoundedRectangle(cornerRadius: 2).fill(Palette.card).padding(-1.5) }
              .offset(x: geo.size.width * min(max(pace, 0), 1) - 1)
          }
        }
    }
    .frame(height: height)
    .accessibilityHidden(true)
  }
}

/// A row's small meter with its share, such as an agent's week on the agents page.
struct SetMeter: View {
  let fraction: Double
  let share: String
  let tone: Color

  var body: some View {
    HStack(spacing: 7) {
      SetPaceBar(fraction: fraction, tone: tone, height: 5).frame(width: 34)
      Text(verbatim: share).monospacedDigit()
    }
  }
}

/// A labelled field in a drawer or an editor (`.fl2`): the name in an 88 point column, then what is
/// typed.
struct SetField<Trail: View>: View {
  let name: Text
  let prompt: Text
  @Binding var text: String
  var secret = false
  var mono = false
  var keyboard = UIKeyboardType.default
  @ViewBuilder var trail: Trail
  @FocusState private var focused: Bool
  @Environment(\.dynamicTypeSize) private var typeSize

  var body: some View {
    let layout =
      typeSize.isAccessibilitySize
      ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 12))
    layout {
      name.font(Typography.scaled(15, relativeTo: .subheadline)).foregroundStyle(Palette.ink2)
        .frame(width: typeSize.isAccessibilitySize ? nil : 88, alignment: .leading)
      HStack(spacing: 8) {
        Group {
          if secret {
            SecureField(text: $text, prompt: prompt.foregroundStyle(Palette.faint)) { name }
          } else {
            TextField(text: $text, prompt: prompt.foregroundStyle(Palette.faint)) { name }
          }
        }
        .focused($focused)
        .keyboardType(keyboard)
        .font(mono ? Typography.mono(14.5, relativeTo: .callout) : Typography.body)
        .foregroundStyle(Palette.ink)
        .textInputAutocapitalization(mono || secret || keyboard != .default ? .never : .sentences)
        .autocorrectionDisabled(mono || secret || keyboard != .default)
        trail
      }
    }
    .frame(minHeight: 30)
    .contentShape(Rectangle())
    .onTapGesture { focused = true }
  }
}

extension SetField where Trail == EmptyView {
  init(
    _ name: Text, prompt: Text = Text("Optional"), text: Binding<String>, secret: Bool = false, mono: Bool = false,
    keyboard: UIKeyboardType = .default
  ) {
    self.init(name: name, prompt: prompt, text: text, secret: secret, mono: mono, keyboard: keyboard) { EmptyView() }
  }
}

/// A round pick at a row's start or end: filled with a check once chosen.
struct SetPick: View {
  let on: Bool

  var body: some View {
    Circle()
      .fill(on ? Palette.control : .clear)
      .overlay {
        if on {
          Image(icon: .check).font(Typography.icon(13, .bold)).foregroundStyle(.white)
        } else {
          Circle().strokeBorder(Palette.lineStrong, lineWidth: 1.5)
        }
      }
      .frame(width: 22, height: 22)
      .accessibilityHidden(true)
  }
}

/// A radio at a row's end, one of a few that exclude each other.
struct SetRadio: View {
  let on: Bool

  var body: some View {
    Circle()
      .fill(on ? Palette.control : .clear)
      .overlay {
        if on {
          Circle().fill(.white).frame(width: 8, height: 8)
        } else {
          Circle().strokeBorder(Palette.lineStrong, lineWidth: 1.5)
        }
      }
      .frame(width: 21, height: 21)
      .accessibilityHidden(true)
  }
}

/// What is chosen in a list and the one thing done with it, on glass over the list's end.
struct SetPickBar: View {
  let chosen: Text
  let action: Text
  var busy = false
  var off = false
  let run: () -> Void

  var body: some View {
    HStack(spacing: 8) {
      chosen.font(Typography.scaled(15, relativeTo: .subheadline)).foregroundStyle(Palette.ink2)
        .padding(.leading, 12)
      Spacer(minLength: 8)
      Button(action: run) {
        HStack(spacing: 7) {
          if busy { ProgressView().controlSize(.small) }
          action
        }
      }
      .buttonStyle(.primary(.regular, pill: true))
      .disabled(busy || off)
    }
    .padding(8)
    .frame(minHeight: 56)
    .kettuGlass(in: Capsule())
    .padding(.horizontal, 16)
    .padding(.bottom, 10)
  }
}

/// A round button in a page's bar that opens a menu.
struct SetMore: View {
  let items: () -> [PopItem]

  var body: some View {
    PopButton(items: items) {
      Image(icon: .more).font(Typography.icon(19)).frame(width: 30, height: 30).contentShape(Rectangle())
    }
    .accessibilityLabel("More")
  }
}

extension View {
  /// Two answers side by side: no in red on the left, yes in green on the right.
  func setAnswer(yes: Bool, quiet: Bool = false) -> some View {
    buttonStyle(SetAnswerStyle(yes: yes, quiet: quiet))
  }
}

/// A big answer (`.prm-n`, `.prm-y`): red to refuse, green to agree, each on its tint; `quiet` draws the
/// agreement as an outline where refusing is the safer choice.
struct SetAnswerStyle: ButtonStyle {
  let yes: Bool
  var quiet = false
  @Environment(\.isEnabled) private var isEnabled

  func makeBody(configuration: Configuration) -> some View {
    let shape = Capsule()
    let ink =
      yes ? Color(light: 0x12662F, dark: 0x6BD694) : Color(light: 0xC4332E, dark: 0xFF7B72)
    configuration.label
      .font(Typography.scaled(17, .semibold, relativeTo: .headline))
      .foregroundStyle(ink)
      .lineLimit(1)
      .minimumScaleFactor(0.8)
      .frame(maxWidth: .infinity, minHeight: 50)
      .background {
        if yes && !quiet {
          shape.fill(Color(light: 0x22A05A, 0.2, dark: 0x3FBF86, 0.28))
        } else if yes {
          shape.strokeBorder(ink.opacity(0.55), lineWidth: 1.2)
        } else {
          shape.fill(Color(light: 0xDC3F3A, 0.13, dark: 0xE5534B, 0.24))
        }
      }
      .contentShape(shape)
      .opacity(configuration.isPressed ? 0.7 : isEnabled ? 1 : 0.45)
      .sensoryFeedback(.impact(weight: .light), trigger: configuration.isPressed) { _, now in now }
  }
}

/// A drawer's bar whose title says a whole thing, over the address or name it is about.
struct SetDrawerBar: View {
  let title: Text
  var subtitle: Text?
  @Environment(\.putAway) private var putAway

  var body: some View {
    ZStack(alignment: .top) {
      VStack(spacing: 2) {
        title.font(Typography.scaled(17, .semibold, relativeTo: .headline)).foregroundStyle(Palette.ink)
          .fixedSize(horizontal: false, vertical: true)
        if let subtitle {
          subtitle.font(Typography.facts).foregroundStyle(Palette.ink3).lineLimit(1).truncationMode(.middle)
        }
      }
      .multilineTextAlignment(.center)
      .padding(.horizontal, 48)
      .frame(maxWidth: .infinity, minHeight: 44)
      .accessibilityElement(children: .combine)
      .accessibilityAddTraits(.isHeader)
      GlassButton(.close, label: "Close", action: putAway).frame(maxWidth: .infinity, alignment: .leading)
    }
    .padding(.horizontal, 16)
    .padding(.top, 18)
    .padding(.bottom, 12)
  }
}

/// Labelled fields on one card, a hairline between them, for a drawer (`.fld`).
struct SetFieldCard<Content: View>: View {
  @ViewBuilder var content: Content

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
    VStack(spacing: 0) {
      Group(subviews: content) { rows in
        ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
          if index > 0 { Rectangle().fill(Palette.line).frame(height: 0.5).padding(.leading, 14) }
          row.padding(.horizontal, 14).padding(.vertical, 9).frame(minHeight: 48)
        }
      }
    }
    .background { Color.clear.raised(.card, in: shape) }
    .padding(.horizontal, 16)
  }
}

/// A gray footnote under a card in a drawer (`.group-f`).
struct SetNote: View {
  let text: Text

  init(_ text: Text) { self.text = text }

  var body: some View {
    text.font(Typography.facts).foregroundStyle(Palette.ink3).lineSpacing(2)
      .fixedSize(horizontal: false, vertical: true)
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, 32)
      .padding(.top, 8)
  }
}

/// A small group label in a drawer (`.group-h`).
struct SetGroupTitle: View {
  let text: Text

  init(_ text: Text) { self.text = text }

  var body: some View {
    text.font(Typography.section).foregroundStyle(Palette.ink3)
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, 32)
      .padding(.top, 20)
      .padding(.bottom, 8)
      .accessibilityAddTraits(.isHeader)
  }
}

/// One line typed in a drawer, such as a new name.
struct TextDrawer: View {
  let title: Text
  let prompt: String
  let initial: String
  let note: Text?
  var limit = 200
  var mono = false
  let save: (String) async throws -> Void
  @Environment(\.putAway) private var putAway
  @State private var text = ""
  @State private var saving = false
  @State private var failure: String?
  @FocusState private var focused: Bool

  private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
  private var valid: Bool { !trimmed.isEmpty && trimmed.count <= limit && trimmed != initial }

  var body: some View {
    VStack(spacing: 0) {
      DrawerBar(title: title)
      SetFieldCard {
        TextField(text: $text, prompt: Text(verbatim: prompt).foregroundStyle(Palette.faint)) { title }
          .font(mono ? Typography.mono(14.5, relativeTo: .callout) : Typography.body)
          .foregroundStyle(Palette.ink)
          .textInputAutocapitalization(mono ? .never : .sentences)
          .autocorrectionDisabled(mono)
          .focused($focused)
          .submitLabel(.done)
          .onSubmit(commit)
      }
      if trimmed.count > limit {
        SetNote(Text("At most \(limit) characters."))
      } else if let note {
        SetNote(note)
      }
      Button(action: commit) {
        if saving { ProgressView().controlSize(.small) } else { Text("Save") }
      }
      .buttonStyle(.primary(.large, fill: true))
      .disabled(!valid || saving)
      .padding(16)
    }
    .drawerHeight(.fit)
    .failureAlert($failure)
    .onAppear {
      text = initial
      focused = true
    }
  }

  private func commit() {
    guard valid, !saving else { return }
    saving = true
    Task {
      defer { saving = false }
      do {
        try await save(trimmed)
        putAway()
      } catch {
        failure = error.localizedDescription
      }
    }
  }
}
