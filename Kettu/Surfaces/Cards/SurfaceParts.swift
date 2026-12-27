import AppIntents
import KettuKit
import SwiftUI
import UIKit

// What Kettu draws outside its own window is made of these parts: the widgets, the Live
// Activities and Siri's answers share them, so a Bot, a project and a session look the same
// everywhere. A Bot is its face, a project the blue folder, a session its agent's mark.

/// A card's colors. A tinted or clear Home Screen and the Lock Screen take colors away, so there a
/// card is drawn in white alone and only shape, size and opacity tell its parts apart.
struct CardInks: Equatable {
  enum Kind { case plain, onColor, white }

  var kind = Kind.plain

  var isWhite: Bool { kind == .white }

  private func pick(_ color: Color, white: Double = 1) -> Color { isWhite ? .white.opacity(white) : color }

  var ink: Color { pick(Palette.ink) }
  var second: Color {
    kind == .onColor ? Color(light: 0x1E1832, 0.68, dark: 0xFFFFFF, 0.74) : pick(Palette.ink2, white: 0.82)
  }
  var third: Color {
    kind == .onColor ? Color(light: 0x1E1832, 0.6, dark: 0xFFFFFF, 0.6) : pick(Palette.ink3, white: 0.66)
  }
  var hot: Color { pick(Color(light: 0xC2410C, dark: 0xFF9560)) }
  var dot: Color { pick(Palette.attDot) }
  var running: Color { pick(Palette.fox) }
  var unread: Color { pick(Palette.control) }
  var done: Color { pick(Palette.ok, white: 0.7) }
  var caution: Color { pick(Color(light: 0x8A6000, dark: 0xE0A92E), white: 0.82) }
  var danger: Color { pick(Color(light: 0xC4332E, dark: 0xFF7B72)) }
  var allow: Color { pick(Color(light: 0x22A05A, 0.2, dark: 0x3FBF86, 0.28), white: 0.26) }
  var allowInk: Color { pick(Color(light: 0x12662F, dark: 0x6BD694)) }
  var deny: Color { pick(Color(light: 0xDC3F3A, 0.13, dark: 0xE5534B, 0.24), white: 0.12) }
  var denyInk: Color { danger }
  var plusFill: Color { pick(Palette.primaryBg, white: 0.2) }
  var plusInk: Color { pick(Palette.primaryInk) }
  var quiet: Color { pick(Color(light: 0x000000, 0.07, dark: 0xFFFFFF, 0.14), white: 0.16) }
  var line: Color { pick(Palette.line, white: 0.2) }
  var track: Color { pick(Palette.ringTrack, white: 0.26) }
  var request: Color { pick(Color(light: 0xFA5615, 0.08, dark: 0xFF783C, 0.13), white: 0.1) }
  var tile: Color { pick(Color(light: 0x000000, 0.045, dark: 0xFFFFFF, 0.07), white: 0.11) }
  /// A sheet laid on a Bot's colored card.
  var sheet: Color { pick(Color(light: 0xFFFFFF, 0.62, dark: 0xFFFFFF, 0.09), white: 0.11) }
  var added: Color { pick(Palette.added) }
  var removed: Color { pick(Palette.removed, white: 0.7) }
  var pullRequest: Color { pick(Color(light: 0x1A7F37, dark: 0x57C06E)) }

  func level(_ percent: Int) -> Color {
    percent >= 90
      ? pick(Palette.limitBad) : percent >= 70 ? pick(Color(light: 0x936600, dark: 0xF0B738)) : ink
  }

  func ring(_ percent: Int) -> Color {
    pick(percent >= 90 ? Palette.limitBad : percent >= 70 ? Palette.limitWarn : Palette.limitOk)
  }
}

extension EnvironmentValues {
  @Entry var inks = CardInks()
  @Entry var faces = FaceShelf()
  /// The moment a card is drawn for, which its times count from.
  @Entry var cardDate = Date.now
}

// MARK: Faces

/// The faces the app drew, as a card reads them.
struct FaceShelf {
  var index = BotFaces()
  var folder: URL?

  /// The shelf in the App Group's container.
  static func open() -> FaceShelf {
    guard let container = AppGroup.container else { return FaceShelf() }
    return FaceShelf(
      index: AppGroupFile.faces(in: container).read() ?? BotFaces(), folder: BotFaces.folder(in: container))
  }

  func face(_ key: String?) -> BotFace? { key.flatMap { index.faces[$0] } }

  /// The picture no larger than it is shown, since a widget's memory is small.
  func image(_ key: String?, _ mood: BotMood, white: Bool, points: CGFloat) -> UIImage? {
    guard let folder, let file = face(key)?.file(mood, oneColor: white),
      let image = UIImage(contentsOfFile: folder.appending(path: file).path)
    else { return nil }
    let side = min(image.size.width, points * 3)
    return side < image.size.width ? image.preparingThumbnail(of: CGSize(width: side, height: side)) ?? image : image
  }
}

/// A Bot's face, its expression saying how it is. An avatar without expressions stands as a tile,
/// or as its one face, with the state as a badge on its corner.
struct FaceView: View {
  let key: String?
  var mood: BotMood = .idle
  let size: CGFloat
  /// Leaves the badge to whoever draws the state beside it.
  var badge = true
  /// The face's picture for whoever draws it many times and has read it already.
  var picture: UIImage?
  @Environment(\.faces) private var faces
  @Environment(\.inks) private var inks

  var body: some View {
    let face = faces.face(key)
    let shape = face?.shape ?? .tile
    let side = Self.side(size, shape)
    ZStack {
      if let image = picture ?? faces.image(key, mood, white: inks.isWhite, points: side) {
        Image(uiImage: image)
          .resizable()
          .interpolation(.high)
          .frame(width: side, height: side)
          .clipShape(RoundedRectangle(cornerRadius: shape == .picture ? side * 0.27 : 0, style: .continuous))
      } else {
        Image(icon: .bot)
          .font(.system(size: side * 0.6))
          .foregroundStyle(inks.second)
          .frame(width: side, height: side)
          .background(inks.quiet, in: RoundedRectangle(cornerRadius: side * 0.27, style: .continuous))
      }
    }
    .frame(width: side, height: side)
    .overlay(alignment: .topTrailing) {
      if badge, size >= 38, mood != .idle, face?.has(mood) != true {
        let mark = max(14, side * 0.27)
        StateBadge(mood: mood, size: mark)
          .background {
            // Cuts a ring out of the avatar, so the mark stands clear of it.
            Circle().padding(-mark * 0.14).blendMode(.destinationOut)
          }
          .offset(x: shape == .figure ? -mark * 0.5 : mark * 0.36, y: shape == .figure ? mark * 0.5 : -mark * 0.28)
      }
    }
    .compositingGroup()
    .frame(width: size, height: size)
    .accessibilityHidden(true)
  }

  /// The side of the picture in a face of `size`.
  static func side(_ size: CGFloat, _ shape: BotFace.Shape) -> CGFloat {
    shape == .figure ? size : (size * 0.74).rounded()
  }
}

/// How a Bot is, as a mark on the corner of an avatar that has one face only.
struct StateBadge: View {
  let mood: BotMood
  let size: CGFloat
  @Environment(\.inks) private var inks

  var body: some View {
    ZStack {
      Circle().fill(fill)
      Group {
        switch mood {
        case .needs: Image(icon: .chatQuestion).font(.system(size: size * 0.6, weight: .semibold))
        case .working: StillDots(size: size * 0.5)
        case .done: Image(icon: .check).font(.system(size: size * 0.6, weight: .bold))
        case .paused: Image(icon: .pause).font(.system(size: size * 0.56, weight: .bold))
        case .idle: EmptyView()
        }
      }
      .foregroundStyle(inks.isWhite ? .black : .white)
      .blendMode(inks.isWhite ? .destinationOut : .normal)
    }
    .compositingGroup()
    .frame(width: size, height: size)
    .shadow(color: .black.opacity(inks.isWhite ? 0 : 0.16), radius: 1.5, y: 0.5)
  }

  private var fill: Color {
    guard !inks.isWhite else { return .white }
    switch mood {
    case .needs: return Palette.attDot
    case .working: return .white
    case .done: return Palette.ok
    case .paused, .idle: return Color(hex: 0x8A8A90)
    }
  }
}

// MARK: Marks

/// The running dots holding still, as a widget shows one moment.
struct StillDots: View {
  var size: CGFloat = 13
  /// How strong each dot is, row by row.
  var shades: [Double] = [1, 0.32, 1, 0.32, 1, 0.32, 1, 0.32, 1]
  /// Weaker dots are darker, as on black, and let nothing under them through.
  var isSolid = false
  @Environment(\.inks) private var inks

  var body: some View {
    let color = inks.running
    Canvas { context, canvas in
      let step = canvas.width / 3
      let dot = step * 0.56
      for index in 0..<9 {
        let rect = CGRect(
          x: CGFloat(index % 3) * step + (step - dot) / 2, y: CGFloat(index / 3) * step + (step - dot) / 2,
          width: dot, height: dot)
        let shade =
          isSolid ? Color.black.mix(with: color, by: shades[index], in: .device) : color.opacity(shades[index])
        context.fill(Path(ellipseIn: rect), with: .color(shade))
      }
    }
    .frame(width: size, height: size)
    .accessibilityHidden(true)
  }
}

/// Something waits for the user.
struct WaitMark: View {
  var size: CGFloat = 8
  @Environment(\.inks) private var inks

  var body: some View {
    Circle()
      .fill(inks.dot)
      .frame(width: size, height: size)
      .padding(3)
      .background(inks.dot.opacity(0.24), in: Circle())
      .accessibilityHidden(true)
  }
}

/// Something to read.
struct ReadMark: View {
  var size: CGFloat = 8
  @Environment(\.inks) private var inks

  var body: some View {
    Circle().fill(inks.unread).frame(width: size, height: size).accessibilityHidden(true)
  }
}

/// How many wait, beside the dot.
struct NeedCount: View {
  let count: Int
  @Environment(\.inks) private var inks

  var body: some View {
    HStack(spacing: 5) {
      WaitMark()
      Text(count, format: .number).font(.system(size: 14, weight: .semibold)).monospacedDigit()
        .foregroundStyle(inks.hot)
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text("\(count) need you"))
  }
}

/// The line between two rows.
struct Hairline: View {
  @Environment(\.inks) private var inks
  var body: some View { Rectangle().fill(inks.line).frame(height: 0.5) }
}

struct FolderName: View {
  let name: String
  var repo = false
  var mark: CGFloat = 14
  var font: CGFloat = 12.5
  @Environment(\.inks) private var inks

  var body: some View {
    HStack(spacing: 4) {
      CardFolder(size: mark, repo: repo)
      Text(verbatim: name).lineLimit(1)
    }
    .font(.system(size: font))
    .foregroundStyle(inks.second)
  }
}

/// The blue folder, in white when a card has no colors.
struct CardFolder: View {
  let size: CGFloat
  var repo = false
  @Environment(\.inks) private var inks

  var body: some View {
    ProjectFolderMark(size: size, repo: repo, tint: inks.isWhite ? inks.ink : nil)
  }
}

struct ComputerName: View {
  let name: String
  let platform: String?
  var font: CGFloat = 12.5
  @Environment(\.inks) private var inks

  var body: some View {
    HStack(spacing: 4) {
      PlatformLogo(platform: platform, size: font - 0.5)
      Text(verbatim: name).lineLimit(1)
    }
    .font(.system(size: font))
    .foregroundStyle(inks.second)
  }
}

/// The mark of the system a computer runs.
struct PlatformLogo: View {
  let platform: String?
  let size: CGFloat

  var body: some View {
    if let system = HostSystem(platform) {
      HostIcon(HostInfo(id: "", name: "", kind: .desktop, system: system.name), size: size)
    }
  }
}

struct AgentIcon: View {
  let agentId: String?
  var size: CGFloat = 19
  @Environment(\.inks) private var inks

  var body: some View {
    if let agentId {
      AgentMark(agentId, size: size, mono: inks.isWhite).foregroundStyle(inks.ink)
    } else {
      Image(icon: .sessions).font(.system(size: size * 0.9)).foregroundStyle(inks.second).frame(
        width: size, height: size
      )
      .accessibilityHidden(true)
    }
  }
}

/// A Workflow's ring, in white opacities when a card has no colors.
struct StepsRing: View {
  let states: [StepState]
  var size: CGFloat = 19
  @Environment(\.inks) private var inks

  var body: some View {
    let count = max(1, states.count)
    let line = max(2, size / 7.6)
    let gap = count == 1 ? 0 : (2.2 + line) / (Double.pi * Double(size - line))
    ZStack {
      ForEach(Array(states.enumerated()), id: \.offset) { index, state in
        Circle()
          .trim(from: (Double(index)) / Double(count) + gap / 2, to: Double(index + 1) / Double(count) - gap / 2)
          .stroke(color(state), style: StrokeStyle(lineWidth: line, lineCap: .round))
          .rotationEffect(.degrees(-90))
      }
    }
    .padding(line / 2)
    .frame(width: size, height: size)
    .accessibilityHidden(true)
  }

  private func color(_ state: StepState) -> Color {
    guard inks.isWhite else { return state.ringColor }
    switch state {
    case .done: return .white.opacity(0.7)
    case .running, .needsYou, .error: return .white
    default: return inks.track
    }
  }
}

/// A plan's share done.
struct PlanRing: View {
  let done: Int
  let total: Int
  var size: CGFloat = 15
  @Environment(\.inks) private var inks

  var body: some View {
    ShareRing(share: Double(done) / Double(max(1, total)), color: inks.unread, size: size, width: 2.4)
  }
}

struct ShareRing: View {
  let share: Double
  let color: Color
  let size: CGFloat
  let width: CGFloat
  @Environment(\.inks) private var inks

  var body: some View {
    ZStack {
      Circle().stroke(inks.track, lineWidth: width)
      Circle()
        .trim(from: 0, to: min(max(share, 0), 1))
        .stroke(color, style: StrokeStyle(lineWidth: width, lineCap: .round))
        .rotationEffect(.degrees(-90))
    }
    .padding(width / 2)
    .frame(width: size, height: size)
    .accessibilityHidden(true)
  }
}

struct PullRequestMark: View {
  let number: Int
  var font: CGFloat = 13
  @Environment(\.inks) private var inks

  var body: some View {
    HStack(spacing: 2) {
      Image(icon: .pr).font(.system(size: font + 1, weight: .medium))
      Text(verbatim: "\(number)").monospacedDigit()
    }
    .font(.system(size: font, weight: .medium))
    .foregroundStyle(inks.pullRequest)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text("Pull request \(number)"))
  }
}

// MARK: Text

enum CardText {
  case name, title, state, small, faint, code, caution, huge, big

  fileprivate var font: Font {
    switch self {
    case .name: .system(size: 17, weight: .semibold)
    case .title: .system(size: 16, weight: .semibold)
    case .state: .system(size: 14, weight: .medium)
    case .small: .system(size: 13)
    case .faint: .system(size: 12.5)
    case .code: .system(size: 12.5, design: .monospaced)
    case .caution: .system(size: 12.5, weight: .medium)
    case .huge: .system(size: 46, weight: .semibold)
    case .big: .system(size: 34, weight: .semibold)
    }
  }

  fileprivate var tracking: CGFloat {
    switch self {
    case .name, .title: -0.33
    case .state, .small, .faint, .caution: -0.1
    case .code: -0.25
    case .huge: -1.8
    case .big: -1.2
    }
  }

  fileprivate func color(_ inks: CardInks) -> Color {
    switch self {
    case .name, .title, .huge, .big: inks.ink
    case .state, .small, .code: inks.second
    case .faint: inks.third
    case .caution: inks.caution
    }
  }
}

private struct CardTextStyle: ViewModifier {
  let style: CardText
  var size: CGFloat?
  var ink: Color?
  @Environment(\.inks) private var inks

  func body(content: Content) -> some View {
    let font = size.map { Font.system(size: $0, weight: weight, design: style == .code ? .monospaced : .default) }
    content.font(font ?? style.font).tracking(style.tracking).foregroundStyle(ink ?? style.color(inks))
  }

  private var weight: Font.Weight {
    switch style {
    case .name, .title, .huge, .big: .semibold
    case .state, .caution: .medium
    case .small, .faint, .code: .regular
    }
  }
}

extension View {
  func cardText(_ style: CardText, size: CGFloat? = nil, ink: Color? = nil) -> some View {
    modifier(CardTextStyle(style: style, size: size, ink: ink))
  }
}

enum CardTime {
  /// How long ago: "now", "4 min", "3h", then the weekday and the date.
  static func ago(_ ms: Double, now: Date) -> String {
    let date = Date(timeIntervalSince1970: ms / 1000)
    let seconds = now.timeIntervalSince(date)
    if seconds < 60 { return String(localized: "Now") }
    if seconds < 3600 { return String(localized: "\(Int(seconds / 60)) min") }
    if seconds < 86400 { return String(localized: "\(Int(seconds / 3600))h") }
    return day(date, now: now)
  }

  /// When it was: the time today, then the weekday, then the date.
  static func clock(_ ms: Double, now: Date) -> String {
    let date = Date(timeIntervalSince1970: ms / 1000)
    if Calendar.current.isDate(date, inSameDayAs: now) {
      return date.formatted(.dateTime.hour(.defaultDigits(amPM: .omitted)).minute())
    }
    return day(date, now: now)
  }

  private static func day(_ date: Date, now: Date) -> String {
    now.timeIntervalSince(date) < 6 * 86400
      ? date.formatted(.dateTime.weekday(.abbreviated)) : date.formatted(.dateTime.month(.abbreviated).day())
  }

  static func since(_ ms: Double, now: Date) -> String {
    let date = Date(timeIntervalSince1970: ms / 1000)
    if Calendar.current.isDate(date, inSameDayAs: now) { return clock(ms, now: now) }
    return now.timeIntervalSince(date) < 6 * 86400
      ? date.formatted(.dateTime.weekday(.wide)) : date.formatted(.dateTime.month(.abbreviated).day())
  }
}

// MARK: Canvas

enum CardSize {
  case small, medium, large

  /// The size the cards are designed at, which every phone's own size is scaled from.
  var design: CGSize {
    switch self {
    case .small: CGSize(width: 170, height: 170)
    case .medium: CGSize(width: 364, height: 170)
    case .large: CGSize(width: 364, height: 382)
    }
  }
}

/// Lays a card out at its design size and scales it to the room it gets, so its parts keep their
/// proportions on every phone and iPad.
struct CardCanvas<Content: View>: View {
  let size: CardSize
  @ViewBuilder var content: Content

  var body: some View {
    GeometryReader { room in
      let base = size.design
      let scale = max(0.1, min(room.size.width / base.width, room.size.height / base.height))
      content
        .frame(width: room.size.width / scale, height: room.size.height / scale, alignment: .topLeading)
        .scaleEffect(scale, anchor: .topLeading)
    }
    .dynamicTypeSize(.large)
  }
}

// MARK: Buttons

/// Allow and Deny, the options of a question, or Open for what cannot be answered from a card.
struct InlineAnswers: View {
  let row: SessionsSnapshot.Row
  var allowsInline = true
  var height: CGFloat = 38
  var gap: CGFloat = 8
  var font: CGFloat = 15

  var body: some View {
    if allowsInline, let notice = row.inlineNotice {
      HStack(spacing: gap) {
        if notice.deny != nil {
          Button(intent: DenyRequestIntent(notice)) {
            CardButtonLabel("Deny", icon: .close, role: .deny, height: height, font: font)
          }
        }
        Button(intent: AllowRequestIntent(notice)) {
          CardButtonLabel("Allow once", icon: .check, role: .allow, height: height, font: font)
        }
      }
      .buttonStyle(.plain)
    } else if let notice = row.questionNotice, let options = row.options {
      OptionButtons(
        options: options, more: max(0, (row.optionsCount ?? 0) - options.count), notice: notice, url: row.url)
    } else {
      Link(destination: row.url) {
        CardButtonLabel(
          row.isQuestion == true ? "Answer" : "Open", role: row.destructive == true ? .plain : .open, height: height,
          font: font)
      }
    }
  }
}

/// A question's answers in two columns; the last cell opens the app when there are more.
struct OptionButtons: View {
  let options: [SessionsSnapshot.Row.Option]
  let more: Int
  let notice: PushNotice
  let url: URL
  var height: CGFloat = 34
  /// In the island: one row when every answer can be read in it, else two lower ones.
  var inIsland = false

  var body: some View {
    if inIsland {
      ViewThatFits(in: .horizontal) {
        EqualRow(spacing: 7) {
          ForEach(0..<count, id: \.self) { button($0, height: height) }
        }
        rows(height: 28)
      }
    } else {
      rows(height: height)
    }
  }

  private var shown: [SessionsSnapshot.Row.Option] { more > 0 ? Array(options.prefix(3)) : options }
  private var left: Int { more + options.count - shown.count }
  private var count: Int { shown.count + (left > 0 ? 1 : 0) }

  private func rows(height: CGFloat) -> some View {
    Grid(horizontalSpacing: 7, verticalSpacing: 6) {
      ForEach(0..<((count + 1) / 2), id: \.self) { line in
        GridRow {
          ForEach(0..<2, id: \.self) { column in
            if line * 2 + column < count { button(line * 2 + column, height: height) }
          }
        }
      }
    }
  }

  @ViewBuilder private func button(_ index: Int, height: CGFloat) -> some View {
    if index < shown.count {
      Button(intent: AnswerQuestionOptionIntent(notice, optionId: shown[index].id)) {
        CardButtonLabel(verbatim: shown[index].name, role: .plain, height: height, font: 14.5)
      }
      .buttonStyle(.plain)
    } else {
      Link(destination: url) {
        CardButtonLabel("\(left) more", role: .outline, height: height, font: 14.5)
      }
    }
  }
}

/// A row whose parts are all as wide as the widest wants to be, or share the width there is.
private struct EqualRow: Layout {
  var spacing: CGFloat

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
    let gaps = spacing * CGFloat(max(0, subviews.count - 1))
    let width = (sizes.map(\.width).max() ?? 0) * CGFloat(subviews.count) + gaps
    return CGSize(width: proposal.width ?? width, height: sizes.map(\.height).max() ?? 0)
  }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    guard !subviews.isEmpty else { return }
    let width = (bounds.width - spacing * CGFloat(subviews.count - 1)) / CGFloat(subviews.count)
    for (index, subview) in subviews.enumerated() {
      subview.place(
        at: CGPoint(x: bounds.minX + CGFloat(index) * (width + spacing), y: bounds.minY),
        proposal: ProposedViewSize(width: width, height: bounds.height))
    }
  }
}

struct CardButtonLabel: View {
  enum Role { case allow, deny, plain, open, outline }

  private let text: Text
  private let icon: ImageResource?
  private let role: Role
  private let height: CGFloat
  private let font: CGFloat
  @Environment(\.inks) private var inks

  init(_ text: LocalizedStringKey, icon: ImageResource? = nil, role: Role, height: CGFloat = 38, font: CGFloat = 15) {
    self.text = Text(text)
    self.icon = icon
    self.role = role
    self.height = height
    self.font = font
  }

  init(verbatim: String, icon: ImageResource? = nil, role: Role, height: CGFloat = 38, font: CGFloat = 15) {
    text = Text(verbatim: verbatim)
    self.icon = icon
    self.role = role
    self.height = height
    self.font = font
  }

  var body: some View {
    let (fill, ink) = colors
    HStack(spacing: 6) {
      if let icon { Image(icon: icon).font(.system(size: font, weight: .semibold)) }
      text.font(.system(size: font, weight: .semibold)).tracking(-0.2).lineLimit(1).minimumScaleFactor(0.8)
    }
    .foregroundStyle(ink)
    .padding(.horizontal, 8)
    .frame(maxWidth: .infinity)
    .frame(height: height)
    .background(fill, in: Capsule())
    .overlay { if role == .outline { Capsule().strokeBorder(inks.line, lineWidth: 1) } }
    .contentShape(Capsule())
  }

  private var colors: (Color, Color) {
    switch role {
    case .allow: (inks.allow, inks.allowInk)
    case .deny: (inks.deny, inks.denyInk)
    case .plain: (inks.quiet, inks.ink)
    case .open: (inks.plusFill, inks.plusInk)
    case .outline: (.clear, inks.second)
    }
  }
}

/// The round button that starts a session.
struct PlusLink: View {
  let url: URL
  @Environment(\.inks) private var inks

  var body: some View {
    Link(destination: url) {
      Image(icon: .plus)
        .font(.system(size: 16, weight: .semibold))
        .foregroundStyle(inks.plusInk)
        .frame(width: 30, height: 30)
        .background(inks.plusFill, in: Circle())
        .padding(5)
        .contentShape(Circle())
    }
    .padding(-10)
    .accessibilityLabel(Text("New session"))
  }
}

// MARK: Links

nonisolated enum CardLink {
  static func make(_ host: String, _ query: [String: String] = [:]) -> URL {
    var link = URLComponents()
    link.scheme = "kettu"
    link.host = host
    if !query.isEmpty {
      link.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
    }
    return link.url!
  }

  static let home = make("home")
  static let newSession = make("new-session")

  static func newSession(hostId: String, path: String) -> URL {
    make("new-session", ["host": hostId, "path": path])
  }

  static func bot(hostId: String, botId: String, write: Bool = false) -> URL {
    make("bot", ["host": hostId, "id": botId].merging(write ? ["write": "1"] : [:]) { a, _ in a })
  }

  /// The chat of the Bot `BotCard.key` names, ready to write in.
  static func write(toBot key: String) -> URL? {
    let place = key.split(separator: "/", maxSplits: 1).map(String.init)
    return place.count == 2 ? bot(hostId: place[0], botId: place[1], write: true) : nil
  }

  static func project(hostId: String, path: String) -> URL { make("project", ["host": hostId, "path": path]) }

  static func usage(hostId: String?) -> URL { make("usage", hostId.map { ["host": $0] } ?? [:]) }
}

nonisolated extension SessionsSnapshot.Row {
  /// Where a tap on it goes.
  var url: URL { CardLink.make(isTask ? "task" : "session", ["host": hostId, "id": itemId]) }
}

nonisolated extension BotCard {
  /// Its request when it waits with one, else its chat.
  var url: URL {
    if let request { return request.url }
    return CardLink.bot(hostId: hostId, botId: botId)
  }

  var writeURL: URL { CardLink.bot(hostId: hostId, botId: botId, write: true) }
}

nonisolated extension ProjectCard {
  var url: URL { CardLink.project(hostId: hostId, path: path) }
  var newSessionURL: URL { CardLink.newSession(hostId: hostId, path: path) }
}
