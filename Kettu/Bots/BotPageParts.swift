import KettuKit
import SwiftUI

// What a Bot's pages share: the title with its picture under it, rows that open a page, saving a
// change, and what a Bot is doing in one line.

/// What a Bot is doing in a few words, as its chat's header, About and its pages say it.
struct BotStateLine: Equatable {
  var text = ""
  /// The moving dots of work under way, before the words.
  var working = false
  /// In the attention orange, when it waits for the user.
  var warm = false
}

extension BotDisplay {
  /// Work under way, counted from the Bot and from the requests at hand, whichever knows more.
  @MainActor static func workingCount(_ bot: BotView, on host: HostModel) -> Int {
    let requests = host.requests(forBot: bot.id)
    guard !requests.isEmpty else { return bot.activeCount }
    return requests.count { $0.archivedAt == nil && ($0.status == .running || $0.status == .received) }
  }

  /// What waits for the user: jobs that ask or are ready, replies to send and access asked for.
  @MainActor static func waitingCount(_ bot: BotView, on host: HostModel) -> Int {
    let rows = BotRequest.groupedAttempts(host.requests(forBot: bot.id)).rows.filter {
      $0.archivedAt == nil && ($0.status == .waitingUser || ($0.status == .delivered && $0.awaitsDeliveryAction))
    }
    let listed = rows.count + (bot.channelReplies?.count ?? 0) + looseAsks(bot, waiting: rows).count
    return max(bot.needsYouCount, listed)
  }

  /// A Bot's own words in a line or two, with its code and emphasis drawn.
  static func inline(_ words: String) -> AttributedString {
    (try? AttributedString(markdown: words)) ?? AttributedString(words)
  }

  /// Access a Bot asks for that no waiting job shows already.
  @MainActor static func looseAsks(_ bot: BotView, waiting: [BotRequest]) -> [BotGrantAsk] {
    var asks = bot.grantAsks ?? []
    for request in waiting where request.status == .waitingUser {
      let target = BotWorkApprovalTarget.resolve(bot: bot, request: request)
      // A job that does not name its request shows the first one of its chat.
      if let shown = asks.firstIndex(where: {
        target.entryId == nil ? $0.sessionId == target.chatSessionId : $0.entryId == target.entryId
      }) {
        asks.remove(at: shown)
      }
    }
    return asks
  }

  /// "2 working · MacBook Pro", "Needs you · MacBook Pro", or only the computer when nothing goes
  /// on. The computer's name is left out when there is one computer.
  @MainActor static func stateLine(for bot: BotView, on host: HostModel, computers: Int) -> BotStateLine {
    let name = host.displayName
    guard host.state.isConnected else {
      switch host.signal {
      case .connecting, .reconnecting: return BotStateLine(text: String(localized: "\(name) · connecting"))
      default:
        guard let since = host.offlineSince else { return BotStateLine(text: String(localized: "\(name) · offline")) }
        return BotStateLine(text: String(localized: "\(name) · offline since \(day(since))"))
      }
    }
    func with(_ words: String) -> String { computers > 1 ? "\(words) · \(name)" : words }
    if bot.paused { return BotStateLine(text: with(String(localized: "Paused"))) }
    if bot.status == .needsYou || waitingCount(bot, on: host) > 0 {
      return BotStateLine(text: with(String(localized: "Needs you")), warm: true)
    }
    let working = workingCount(bot, on: host)
    if working > 0 { return BotStateLine(text: with(String(localized: "\(working) working")), working: true) }
    return BotStateLine(text: computers > 1 ? name : "")
  }

  /// "14:20" today, "yesterday", a weekday within a week, else the date.
  private static func day(_ date: Date) -> String {
    let calendar = Calendar.current
    if calendar.isDateInToday(date) { return date.formatted(date: .omitted, time: .shortened) }
    if calendar.isDateInYesterday(date) { return String(localized: "yesterday") }
    if date > .now.addingTimeInterval(-6 * 86_400) { return date.formatted(.dateTime.weekday(.wide)) }
    return date.formatted(.dateTime.month(.abbreviated).day())
  }

  /// A chat's name: its manual title when renamed, its channel's or session's title otherwise,
  /// else what kind of chat it is.
  @MainActor static func chatTitle(_ chat: BotChat, bot: BotView, on host: HostModel) -> String {
    if bot.isExternalMain(chat) { return String(localized: "Main chat") }
    let summaryTitle = chat.sessionId.flatMap { host.summary($0)?.title }
    let isDefault = bot.isDefaultChat(chat)
    if let resolved = chat.resolvedTitle(summaryTitle: summaryTitle, isDefault: isDefault) { return resolved }
    return isDefault ? String(localized: "Main chat") : String(localized: "New chat")
  }
}

extension HostModel {
  /// When this computer was last there, while it is not.
  var offlineSince: Date? {
    guard !state.isConnected else { return nil }
    if case .hostOffline(let date?) = state { return date }
    return cachedAt
  }

  /// Saves a change to a Bot that builds on nothing; what went wrong shows as the computer's error.
  func saveBot(_ botId: String, _ changes: BotChanges) {
    editBot(botId) { _ in changes }
  }

  /// Saves a change built on the Bot as the saves before it left it.
  func editBot(_ botId: String, _ change: @escaping @MainActor (BotView) -> BotChanges) {
    Task {
      do {
        try await editBotInTurn(botId, change)
      } catch {
        actionError = words(for: error)
      }
    }
  }

  func editBotInTurn(_ botId: String, _ change: @escaping @MainActor (BotView) -> BotChanges) async throws {
    try await saves.run("bot/\(botId)") { [self] in
      guard let bot = bots.first(where: { $0.id == botId }) else { return }
      _ = try await updateBot(botId, changes: change(bot))
    }
  }
}

extension EnvironmentValues {
  /// Opens a page from one of a Bot's pages where they are not on the main stack, such as in the
  /// column beside its chat; nil for the stack in front.
  @Entry var openBotPage: ((AppRoute) -> Void)?
}

/// The Bot's picture and name, shown under the title of a page that belongs to it.
struct BotNavSubtitle: View {
  let bot: BotView
  let host: HostModel
  var ground: Color = Palette.desk

  var body: some View {
    HStack(spacing: 4) {
      BotAvatarView(
        avatar: bot.avatar, size: 15, host: host, botId: bot.id, fallbackName: bot.name, ground: ground,
        showStatusDot: false, quiet: true)
      Text(verbatim: bot.name).lineLimit(1)
    }
    .font(Typography.scaled(12.5, relativeTo: .caption))
    .foregroundStyle(Palette.ink3)
  }
}

extension View {
  /// One of a Bot's settings pages: the title with the Bot's picture and name under it.
  func botPage(_ title: Text, bot: BotView, on host: HostModel) -> some View {
    formPage(title) {
      BotNavSubtitle(bot: bot, host: host, ground: Palette.desk)
    }
    .toggleStyle(.soft)
  }
}

/// The sentence a page opens on (`.lead`).
struct BotLead: View {
  let text: Text

  var body: some View {
    text
      .font(Typography.scaled(14.5, relativeTo: .subheadline))
      .foregroundStyle(Palette.ink3)
      .lineSpacing(2)
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, 16)
      .padding(.bottom, 4)
      .formBareRow()
  }
}

/// A title with a note under it (`.lbl` with `small`).
struct BotRowText: View {
  let title: Text
  var note: Text?

  init(_ title: Text, note: Text? = nil) {
    self.title = title
    self.note = note
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 1) {
      title.foregroundStyle(Palette.ink)
      if let note {
        note.font(Typography.facts).foregroundStyle(Palette.ink3).fixedSize(horizontal: false, vertical: true)
      }
    }
    .multilineTextAlignment(.leading)
  }
}

/// A row whose value opens a menu of choices.
struct BotChoiceRow: View {
  let title: Text
  var note: Text?
  var icon: ImageResource?
  /// Drawn in place of `icon`, such as an agent's mark.
  var art: AnyView?
  let value: String
  let items: () -> [PopItem]

  var body: some View {
    HStack(spacing: 12) {
      if let art {
        art.frame(width: 20, height: 20).padding(.horizontal, 1)
      } else if let icon {
        Image(icon: icon).font(Typography.icon(19)).foregroundStyle(Palette.iconInk).frame(width: 20, height: 20)
          .padding(.horizontal, 1)
      }
      BotRowText(title, note: note).frame(minWidth: 88, maxWidth: .infinity, alignment: .leading)
      PopButton(items: items) {
        MenuValue(text: Text(verbatim: value))
          .font(Typography.scaled(15, relativeTo: .subheadline))
          .frame(minHeight: 32)
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .fixedSize(horizontal: false, vertical: true)
      .layoutPriority(1)
      .accessibilityLabel(title)
      .accessibilityValue(Text(verbatim: value))
    }
  }
}

/// Read or Write, the two words of what a Bot may do in a place (`.rw`).
struct BotAccessSwitch: View {
  let level: BotGrantLevel
  let pick: (BotGrantLevel) -> Void

  private var writes: Bool { level != .read }

  var body: some View {
    HStack(spacing: 0) {
      half(Text("Read"), on: !writes) { if writes { pick(.read) } }
      // Full access says so in place of Write, so it is never mistaken for less.
      half(level == .full ? Text("Full") : Text("Write"), on: writes) { if !writes { pick(.commands) } }
    }
    .padding(2)
    .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    .fixedSize()
  }

  private func half(_ name: Text, on: Bool, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      name
        .font(Typography.scaled(13.5, .medium, relativeTo: .footnote))
        .foregroundStyle(on ? Palette.ink : Palette.ink3)
        .padding(.horizontal, 10)
        .frame(minHeight: 27)
        .background {
          if on {
            RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Palette.raised)
              .shadow(color: .black.opacity(0.1), radius: 1.5, y: 1)
          }
        }
        .padding(.vertical, 7)
        .contentShape(Rectangle())
        .padding(.vertical, -7)
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(on ? .isSelected : [])
  }
}

/// A Bot that is no longer there, or whose computer has not said yet.
struct BotMissing: View {
  var body: some View {
    ContentUnavailableView(
      "Bot not found", image: .bot,
      description: Text("This Bot was removed or its computer is not available.")
    )
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(Palette.desk.ignoresSafeArea())
  }
}

extension BotDisplay {
  /// The first project or folder a Bot may touch, by name.
  static func firstPlace(of bot: BotView) -> String? {
    for grant in bot.effectiveGrants {
      switch grant {
      case .project, .folder: return grant.displayName
      default: continue
      }
    }
    return nil
  }
}

/// Copies a short text, and says so for a moment.
struct BotCopyButton: View {
  let text: String
  var sensitive = false
  var onCopied: (() -> Void)? = nil
  @State private var copied = false

  var body: some View {
    Button {
      if sensitive {
        SensitiveClipboard.copy(text)
      } else {
        UIPasteboard.general.string = text
      }
      onCopied?()
      copied = true
      Task {
        try? await Task.sleep(for: .seconds(sensitive ? 4.0 : 1.6))
        copied = false
      }
    } label: {
      Label(copied ? "Copied" : "Copy", image: copied ? .check : .copy)
    }
    .buttonStyle(.secondary(.small))
  }
}

/// Tells the computer which of a Bot's pages is in front, so what is on it counts as read.
private struct BotVisibilityModifier: ViewModifier {
  let host: HostModel
  let botId: String
  let chatSessionId: String?

  @State private var screen = UUID()
  @State private var isVisible = false
  @State private var claimedHost: HostModel?

  private struct ClaimKey: Equatable {
    let hostIdentity: ObjectIdentifier
    let botId: String
    let chatSessionId: String?
  }

  private var claimKey: ClaimKey {
    ClaimKey(hostIdentity: ObjectIdentifier(host), botId: botId, chatSessionId: chatSessionId)
  }

  func body(content: Content) -> some View {
    content
      .onAppear {
        isVisible = true
        applyClaim()
      }
      .onChange(of: claimKey) { _, _ in
        guard isVisible else { return }
        applyClaim()
      }
      .onDisappear {
        isVisible = false
        claimedHost?.botDisappear(screen)
        claimedHost = nil
      }
  }

  private func applyClaim() {
    if let previous = claimedHost, previous !== host {
      previous.botDisappear(screen)
    }
    claimedHost = host
    host.botAppear(screen, botId: botId, chatSessionId: chatSessionId)
  }
}

extension View {
  func trackBotVisibility(host: HostModel, botId: String, chatSessionId: String? = nil) -> some View {
    modifier(BotVisibilityModifier(host: host, botId: botId, chatSessionId: chatSessionId))
  }
}

/// Lays short things in lines, as many to a line as fit.
struct BotChipFlow: Layout {
  var spacing: CGFloat = 6

  /// One that is wider than the row wraps its own words instead of running out of it.
  private func size(of view: LayoutSubview, within width: CGFloat) -> CGSize {
    var size = view.sizeThatFits(.unspecified)
    if width.isFinite, size.width > width { size = view.sizeThatFits(ProposedViewSize(width: width, height: nil)) }
    return CGSize(
      width: min(GeometrySafety.nonNegativeFinite(size.width), width),
      height: GeometrySafety.nonNegativeFinite(size.height))
  }

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    let proposedWidth = GeometrySafety.proposalWidth(proposal.width)
    let maxWidth = proposedWidth ?? .infinity
    let gap = GeometrySafety.nonNegativeFinite(spacing)
    var x: CGFloat = 0
    var y: CGFloat = 0
    var rowHeight: CGFloat = 0
    var widest: CGFloat = 0
    for view in subviews {
      let size = size(of: view, within: maxWidth)
      let (width, height) = (size.width, size.height)
      if x > 0 && x + width > maxWidth {
        x = 0
        y += rowHeight + gap
        rowHeight = 0
      }
      rowHeight = max(rowHeight, height)
      x += width + gap
      widest = max(widest, x - gap)
    }
    return CGSize(width: proposedWidth ?? widest, height: y + rowHeight)
  }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    let gap = GeometrySafety.nonNegativeFinite(spacing)
    var x = bounds.minX
    var y = bounds.minY
    var rowHeight: CGFloat = 0
    for view in subviews {
      let size = size(of: view, within: bounds.width)
      if x > bounds.minX && x + size.width > bounds.maxX {
        x = bounds.minX
        y += rowHeight + gap
        rowHeight = 0
      }
      view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
      rowHeight = max(rowHeight, size.height)
      x += size.width + gap
    }
  }
}

extension String {
  /// Words with a number whose plural follows it.
  init(counted words: LocalizedStringResource) {
    self = String(AttributedString(localized: words).characters)
  }
}
