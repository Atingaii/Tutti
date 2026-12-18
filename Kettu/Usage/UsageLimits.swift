import KettuKit
import SwiftUI

/// One card under Plan limits: an account's plan windows, an OpenCode provider's, or the money an
/// account or a provider holds when that is all it reports.
struct PlanCard: Identifiable {
  enum State { case ready, reading, notYet, failed }

  /// A computer the card's account is used on, and what its agent there is called.
  struct Place: Hashable {
    var hostId: String
    var hostName: String
    var agentId: String
    var agentName: String
  }

  /// `accountPrefix` and the account's key; for what is one computer's own, the agent's id with an
  /// OpenCode provider's after a colon.
  var id: String
  /// The computer the card opens on: the first shown that it is on.
  var hostId: String
  var agentId: String
  var name: String
  /// The whole plan, such as Claude Max, or an OpenCode provider's name; nil when unknown.
  var plan: String?
  /// The plan without the brand the agent's mark shows, such as Max or Plus; nil when unknown.
  var tier: String? = nil
  var email: String?
  var limits: [PlanLimit]
  /// What it holds beyond its windows, each wallet in its own currency.
  var balances: [ProviderBalance] = []
  /// Its rate-limit reset credits, as read last on any of its computers; nil when it holds none.
  var resets: AccountResets?
  var state: State
  /// When its windows were last read; nil when they never were.
  var readAt: Double?
  /// The computer that read them, which may be one not shown.
  var readOn: String?
  /// The computers shown that it is on, in their order.
  var places: [Place]
  /// An OpenCode provider's, which a computer reports without an account to go by.
  var provider = false

  static let accountPrefix = "account:"

  /// The account's key when the card is an account's, which is one on every computer.
  var accountKey: String? {
    id.hasPrefix(Self.accountPrefix) ? String(id.dropFirst(Self.accountPrefix.count)) : nil
  }

  /// Unique across computers.
  var key: String { accountKey == nil ? "\(hostId)/\(id)" : id }

  /// It reports money and no windows, so it shows the amount alone and opens no page.
  var balanceOnly: Bool { limits.isEmpty && !balances.isEmpty && state != .failed }

  /// How a read of an agent's limits on a host is keyed; an account's read goes by its card's id.
  static func readKey(_ hostId: String, _ agentId: String) -> String { "\(hostId)/\(agentId)" }

  /// The cards of `hosts`, in their order and their agents', and the agents with usage that report
  /// no plan limits, for the line under the cards; an agent turned off has neither, as on the
  /// desktop. An account is one card however many computers and agents it is signed in on, with its
  /// newest reading in `readings`; what cannot be told to be one account stays each computer's own.
  /// An API key or a gateway pays per request, so with nothing read it gets none. `used` gives each
  /// host's agents with usage, by the host's id.
  static func cards(
    _ hosts: [HostModel], readings: PlanReadings, used: [String: [String]] = [:],
    reads: [String: UsagePageModel.LimitRead] = [:]
  ) -> (cards: [PlanCard], unreported: [AgentStatus]) {
    var cards: [PlanCard] = []
    var unreported: [AgentStatus] = []
    for host in hosts {
      let used = used[host.id] ?? []
      for agent in host.agents.listedAgents {
        let place = Place(hostId: host.id, hostName: host.displayName, agentId: agent.id, agentName: agent.name)
        if let providers = agent.providers, (agent.harnessId ?? AgentMark.harness(agent.id)) == "opencode" {
          let found = providerCards(agent, providers, place: place)
          cards += found
          if found.isEmpty, used.contains(agent.id) { unreported.append(agent) }
          continue
        }
        let key = agent.accountKey
        let reading = key.flatMap(readings.reading)
        let limits = reading?.limits ?? agent.limits
        let balances = agent.balances ?? []
        guard !limits.isEmpty || !balances.isEmpty || used.contains(agent.id) else { continue }
        let perRequest = agent.account?.kind == "api_key" || agent.account?.kind == "gateway"
        if limits.isEmpty && balances.isEmpty && (perRequest || agent.capabilities?.reports != true) {
          unreported.append(agent)
          continue
        }
        let id = key.map { accountPrefix + $0 } ?? agent.id
        if key != nil, let index = cards.firstIndex(where: { $0.id == id }) {
          cards[index].places.append(place)
          cards[index].resets = AccountResets.newer(cards[index].resets, AccountResets(agent, hostId: host.id))
          continue
        }
        let read = reads[key == nil ? readKey(host.id, agent.id) : id]
        let state: State =
          read == .failed
          ? .failed : !limits.isEmpty || !balances.isEmpty ? .ready : read == .reading ? .reading : .notYet
        cards.append(
          PlanCard(
            id: id, hostId: host.id, agentId: agent.id, name: agent.name,
            plan: agent.account?.planName, tier: agent.account?.planTier, email: agent.account?.email,
            limits: limits, balances: balances, resets: AccountResets(agent, hostId: host.id), state: state,
            readAt: limits.map(\.observedAt).max(),
            readOn: reading?.hostId ?? host.id, places: [place]))
      }
    }
    return (cards, unreported)
  }

  /// An OpenCode agent's providers, each a card: its plan windows with its balances on the last
  /// line, or the money alone for a provider that reports only that.
  private static func providerCards(_ agent: AgentStatus, _ providers: [AgentProvider], place: Place) -> [PlanCard] {
    providers.compactMap { provider in
      guard let usage = provider.usage,
        !usage.limits.isEmpty || !usage.balances.isEmpty || usage.state == "error"
      else { return nil }
      return PlanCard(
        id: "\(agent.id):\(provider.id)", hostId: place.hostId, agentId: agent.id, name: provider.name,
        plan: provider.name, limits: usage.limits, balances: usage.balances,
        state: usage.state == "error" ? .failed : .ready,
        readAt: usage.limits.map(\.observedAt).max() ?? usage.observedAt, readOn: place.hostId, places: [place],
        provider: true)
    }
  }

  /// What the card is called among `cards`: the plan when no other has the same; else the agent's
  /// name when every computer calls it the same; else the account's email, the one thing the
  /// computers agree on.
  static func title(_ card: PlanCard, among cards: [PlanCard]) -> String {
    guard !card.provider else { return card.plan ?? card.name }
    if let plan = card.plan, cards.count(where: { $0.plan == plan }) == 1 { return plan }
    if Set(card.places.map(\.agentName)).count > 1, let email = card.email, !email.isEmpty { return email }
    return card.name
  }

  /// What its card is headed with, its plan beside it: the agent's name on the computer it opens
  /// on; else the account's email where another card has the same name.
  static func heading(_ card: PlanCard, among cards: [PlanCard]) -> String {
    guard !card.provider else { return card.plan ?? card.name }
    if cards.count(where: { !$0.provider && $0.name == card.name }) > 1, let email = card.email, !email.isEmpty {
      return email
    }
    return card.name
  }

  /// The computers it is on, each once.
  var hostNames: [String] {
    var seen: Set<String> = []
    return places.map(\.hostName).filter { seen.insert($0).inserted }
  }

  /// A reading this old says when it was taken.
  static let stale = 3_600_000.0
}

// MARK: The section

/// Segmented switch between Used and Left that every plan limit across the app follows.
struct PlanLimitDisplaySwitch: View {
  @AppStorage(PlanLimitDisplayMode.storageKey) private var displayMode = PlanLimitDisplayMode.used
  @ScaledMetric(relativeTo: .subheadline) private var width: CGFloat = 112

  var body: some View {
    Segmented(selection: $displayMode, options: PlanLimitDisplayMode.allCases, small: true) { mode in
      Text(mode.shortLabel)
    }
    .frame(width: min(width, 152))
    .accessibilityLabel(Text("Plan limit display"))
  }
}

/// Section header for plan-limit lists: title with optional count and last-read subtitle on the
/// leading side, paired with the Used / Left segmented switch at the trailing edge.
struct PlanLimitsHeader: View {
  let title: Text
  let count: Int?
  let subtitle: Text?
  let showSwitch: Bool

  var body: some View {
    HStack(alignment: .center, spacing: 8) {
      VStack(alignment: .leading, spacing: 1) {
        Group {
          if let count {
            Text("\(title)  \(Text(count, format: .number).foregroundStyle(Palette.faint).fontWeight(.regular))")
          } else {
            title
          }
        }
        .accessibilityAddTraits(.isHeader)
        .padding(.vertical, 1.25)
        if let subtitle {
          subtitle
            .font(Typography.scaled(12, relativeTo: .caption))
            .fontWeight(.regular)
            .foregroundStyle(Palette.ink3)
            .lineLimit(1)
            .truncationMode(.tail)
        }
      }
      Spacer(minLength: 0)
      if showSwitch {
        PlanLimitDisplaySwitch()
      }
    }
    .font(Typography.section)
    .foregroundStyle(Palette.ink3)
    .padding(.horizontal, 20)
    .padding(.top, 22)
    .padding(.bottom, showSwitch ? 8 : 6)
  }
}

/// Plan limits as they stand now, which the range and filters leave alone: a card per account in
/// two columns, a row's cards as tall as each other, and first across the row each card that has
/// a half per model. A card's windows are concentric rings beside a line each with its reset, in
/// columns every card shares. A card opens its account; Use one… on a card spends a rate-limit
/// reset after its confirmation.
struct PlanLimitsSection: View {
  let cards: [PlanCard]
  let unreported: [AgentStatus]
  /// The sheet that spends a reset, which the page presents.
  let spend: (PlanCard) -> Void
  @Environment(AppModel.self) private var app
  @AppStorage(PlanLimitDisplayMode.storageKey) private var displayMode = PlanLimitDisplayMode.used
  /// How far every card's windows give way, the furthest any card needs, so the cards stay alike.
  @State private var fit = 0

  /// Every agent that reports no limits, each name once.
  private var unreportedNames: [AgentStatus] {
    var seen: Set<String> = []
    return unreported.filter { seen.insert($0.name).inserted }
  }

  var body: some View {
    let read = cards.compactMap(\.readAt).max()
    PlanLimitsHeader(
      title: Text("Plan limits"),
      count: cards.isEmpty ? nil : cards.count,
      subtitle: read.map { Text("Read \(UsageFormat.readAt($0))") },
      showSwitch: !cards.isEmpty)
    if cards.isEmpty {
      Text("No agent has reported plan limits yet. Accounts signed in with a Claude or ChatGPT subscription show here.")
        .font(Typography.scaled(14, relativeTo: .subheadline))
        .foregroundStyle(Palette.ink2)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 20)
    } else {
      TimelineView(.periodic(from: .now, by: 30)) { context in
        let now = context.date.timeIntervalSince1970 * 1000
        let columns = WindowColumns(cards: cards, now: now, displayMode: displayMode)
        let wide = cards.filter { $0.limits.spansRow(now: now) }
        let narrow = cards.filter { !$0.limits.spansRow(now: now) }
        Grid(horizontalSpacing: 10, verticalSpacing: 10) {
          ForEach(wide, id: \.key) { card in
            GridRow { cardView(card, now: now, columns: columns).gridCellColumns(2) }
          }
          ForEach(Array(stride(from: 0, to: narrow.count, by: 2)), id: \.self) { start in
            GridRow {
              ForEach(narrow[start..<min(start + 2, narrow.count)], id: \.key) { card in
                cardView(card, now: now, columns: columns)
              }
              if start + 1 == narrow.count { Color.clear.gridCellUnsizedAxes([.horizontal, .vertical]) }
            }
          }
        }
        .onPreferenceChange(ResetsFit.self) { fit = $0 }
      }
      .padding(.horizontal, 16)
    }
    if !unreportedNames.isEmpty {
      let names = unreportedNames.map(\.name).formatted(.list(type: .and))
      Text(
        unreportedNames.count == 1
          ? String(localized: "\(names) does not report limits.")
          : String(localized: "\(names) do not report limits.")
      )
      .font(Typography.scaled(13, relativeTo: .footnote))
      .foregroundStyle(Palette.ink3)
      .padding(.horizontal, 20)
      .padding(.top, 8)
    }
  }

  private func cardView(_ card: PlanCard, now: Double, columns: WindowColumns) -> some View {
    PlanCardView(
      card: card, heading: PlanCard.heading(card, among: cards), now: now, fit: fit, columns: columns,
      displayMode: displayMode
    ) { spend(card) }
    .frame(maxHeight: .infinity, alignment: .top)
    .onTapGesture {
      guard !card.balanceOnly else { return }
      app.open(.planLimits(hostId: card.hostId, card: card.id))
    }
    .accessibilityAddTraits(card.balanceOnly ? [] : .isButton)
  }
}

/// How far a card's windows must give way to fit beside its rings: 0 with their resets, 1 with
/// them smaller, 2 without.
private nonisolated struct ResetsFit: PreferenceKey {
  static let defaultValue = 0
  static func reduce(value: inout Int, nextValue: () -> Int) { value = max(value, nextValue()) }
}

/// A card's windows as it lists them: the whole plan's by their lengths, and a model's only window
/// on a line named by the model, as its vendor calls that limit, "Fable". Where a model or a group
/// of models has several windows of its own, as Google's plans do, the card spans the row and each
/// has a half under its name, with its own rings and every window by its length.
struct PlanCardSection {
  struct Line {
    var name: String
    var window: CardWindow
  }

  var heading: String?
  var lines: [Line]
}

extension [PlanLimit] {
  func cardSections(now: Double) -> [PlanCardSection] {
    let groups = cardGroups(now: now)
    let wide = groups.contains { $0.scope != nil && $0.windows.count > 1 }
    return groups.map { group in
      let byLength = group.windows.map { PlanCardSection.Line(name: $0.limit.lengthName, window: $0) }
      if wide { return PlanCardSection(heading: group.scope ?? String(localized: "All models"), lines: byLength) }
      guard let scope = group.scope else { return PlanCardSection(lines: byLength) }
      return PlanCardSection(lines: group.windows.map { .init(name: scope, window: $0) })
    }
  }

  /// Its card spans the row, a half for each model.
  func spansRow(now: Double) -> Bool {
    cardGroups(now: now).contains { $0.scope != nil && $0.windows.count > 1 }
  }
}

/// Every name and the longest share any card writes, which every card's columns are as wide as,
/// so the windows of cards side by side and one above another line up.
struct WindowColumns: Equatable {
  var names = ["7d"]
  var share = "100%"

  init() {}

  init(cards: [PlanCard], now: Double, displayMode: PlanLimitDisplayMode = .used) {
    let lines = cards.flatMap { $0.limits.cardSections(now: now).flatMap(\.lines) }
    var seen: Set<String> = []
    names = lines.map(\.name).filter { seen.insert($0).inserted }
    share = lines.map { $0.window.formattedPercent(in: displayMode) }.max { $0.count < $1.count } ?? share
  }
}

/// One account's card: its mark and name with its plan at the right, then the rings, outer the
/// first window, beside each window's share and when it resets, or a half like that for each model
/// on a card that spans the row; or the money it holds, alone. A strip along its foot holds what
/// the account has beyond its windows: its balances, and its reset credits with Use one….
struct PlanCardView: View {
  let card: PlanCard
  let heading: String
  let now: Double
  /// How far its windows give way, as `ResetsFit` counts.
  var fit = 0
  /// How wide its windows' columns are, the same on every card.
  var columns = WindowColumns()
  /// Whether percentages and rings show the share used or the share left.
  var displayMode = PlanLimitDisplayMode.used
  let spend: () -> Void

  private static let radius: CGFloat = 16

  var body: some View {
    let sections = card.limits.cardSections(now: now)
    let windows = sections.flatMap { $0.lines.map(\.window) }
    let credits = card.resets.flatMap { $0.count > 0 ? $0 : nil }
    let balances = windows.isEmpty ? [] : card.balances
    VStack(alignment: .leading, spacing: 0) {
      VStack(alignment: .leading, spacing: 0) {
        header
        Group {
          if card.state == .reading && windows.isEmpty {
            reading
          } else if sections.contains(where: { $0.heading != nil }) {
            halves(sections)
          } else if !windows.isEmpty {
            rings(sections)
          } else if card.balanceOnly, let total = card.balances.total {
            amount(total)
          } else {
            empty
          }
        }
        .padding(.top, 9)
        if let error = card.resets?.error {
          Text(Self.resetsError(error))
            .font(Typography.scaled(11.5, relativeTo: .caption2))
            .foregroundStyle(Palette.ink3)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 7)
        }
      }
      .padding(.horizontal, 10)
      .padding(.top, 11)
      .padding(.bottom, 10)
      Spacer(minLength: 0)
      if !balances.isEmpty || credits != nil {
        strip(balances, credits: credits)
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .background(Palette.subtle, in: RoundedRectangle(cornerRadius: Self.radius, style: .continuous))
    .contentShape(RoundedRectangle(cornerRadius: Self.radius, style: .continuous))
    .accessibilityElement(children: .combine)
  }

  @ViewBuilder private var header: some View {
    if let tier = card.tier {
      PlanHeaderLayout {
        AgentMark(card.agentId, size: 15)
        headingText
        tierBadge(tier)
        headerStatus
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    } else {
      HStack(spacing: 4) {
        AgentMark(card.agentId, size: 15)
        headingText
          .frame(maxWidth: .infinity, alignment: .leading)
        headerStatus
      }
    }
  }

  private var headingText: some View {
    // An email is told apart by both its ends.
    Text(heading)
      .font(Typography.scaled(13.5, .semibold, relativeTo: .footnote))
      .foregroundStyle(Palette.ink)
      .lineLimit(1)
      .truncationMode(heading == card.email ? .middle : .tail)
      .minimumScaleFactor(0.84)
  }

  @ViewBuilder private var headerStatus: some View {
    if card.state == .failed {
      // The name keeps the room; the account's page says what went wrong.
      Image(icon: .alertCircle)
        .font(Typography.icon(13.5))
        .foregroundStyle(Palette.dangerStrong)
        .accessibilityLabel(Text("Couldn't read"))
    } else {
      age
    }
  }

  private func tierBadge(_ tier: String) -> some View {
    Text(verbatim: tier)
      .font(Typography.scaled(11.5, .medium, relativeTo: .caption2))
      .foregroundStyle(Palette.ink2)
      .lineLimit(1)
      .truncationMode(.tail)
      .padding(.horizontal, 6)
      .padding(.vertical, 1.5)
      .raised(.card, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
  }

  /// How long ago a reading over an hour old was taken, as "15h" after a clock.
  @ViewBuilder private var age: some View {
    if let readAt = card.readAt, now - readAt > PlanCard.stale {
      let read = Date(timeIntervalSince1970: readAt / 1000)
      HStack(spacing: 2) {
        Image(icon: .clock).font(Typography.icon(12))
        Text(
          Duration.seconds((now - readAt) / 1000).formatted(
            .units(allowed: [.days, .hours, .minutes], width: .narrow, maximumUnitCount: 1)))
      }
      .font(Typography.scaled(12, .medium, relativeTo: .caption))
      .foregroundStyle(Palette.warning)
      .fixedSize()
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(String(localized: "read \(read.formatted(.relative(presentation: .named)))"))
    }
  }

  private func rings(_ sections: [PlanCardSection]) -> some View {
    let windows = sections.flatMap { $0.lines.map(\.window) }
    let many = windows.count > 3
    return HStack(alignment: .top, spacing: 8) {
      PlanRings(
        windows: windows, size: 44, stroke: many ? 3.5 : 4.5, gap: many ? 2 : 2.5,
        showRemaining: displayMode.showsRemaining
      )
      .opacity(card.state == .failed ? 0.45 : 1)
      // Where the lengths' names are long, as in Chinese, the resets are written smaller, and
      // where that is not enough they give way to the account's page, on every card alike. A
      // hidden copy says how far this card must give way, apart from how far the others make it.
      ViewThatFits(in: .horizontal) {
        if fit <= 0 { windowGrid(sections, resets: 11.5) }
        if fit <= 1 { windowGrid(sections, resets: 10) }
        windowGrid(sections, resets: nil)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .background {
        ViewThatFits(in: .horizontal) {
          windowGrid(sections, resets: 11.5).preference(key: ResetsFit.self, value: 0)
          windowGrid(sections, resets: 10).preference(key: ResetsFit.self, value: 1)
          windowGrid(sections, resets: nil).preference(key: ResetsFit.self, value: 2)
        }
        .hidden()
        .accessibilityHidden(true)
      }
      .font(Typography.scaled(12.5, relativeTo: .footnote))
      .monospacedDigit()
    }
  }

  /// A card that spans the row: each model a half under its name, two to a row, a hairline
  /// between them.
  private func halves(_ sections: [PlanCardSection]) -> some View {
    Grid(alignment: .topLeading, horizontalSpacing: 0, verticalSpacing: 12) {
      ForEach(Array(stride(from: 0, to: sections.count, by: 2)), id: \.self) { start in
        GridRow {
          ForEach(start..<min(start + 2, sections.count), id: \.self) { index in
            let section = sections[index]
            VStack(alignment: .leading, spacing: 5) {
              if let heading = section.heading {
                Text(verbatim: heading)
                  .font(Typography.scaled(12.5, .medium, relativeTo: .footnote))
                  .foregroundStyle(Palette.ink2)
                  .lineLimit(1)
              }
              rings([PlanCardSection(lines: section.lines)])
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(index.isMultiple(of: 2) ? .trailing : .leading, 10)
            .overlay(alignment: .leading) {
              if !index.isMultiple(of: 2) { Rectangle().fill(Palette.line).frame(width: 0.5) }
            }
          }
          if start + 1 == sections.count { Color.clear.gridCellUnsizedAxes([.horizontal, .vertical]) }
        }
      }
    }
  }

  private var reading: some View {
    HStack(spacing: 10) {
      Circle().stroke(Palette.ringTrack, lineWidth: 4.5).padding(2.25).frame(width: 44, height: 44)
      VStack(alignment: .leading, spacing: 7) {
        Capsule().fill(Palette.ringTrack).frame(width: 70, height: 8)
        Capsule().fill(Palette.ringTrack).frame(width: 52, height: 8)
      }
    }
    .accessibilityElement()
    .accessibilityLabel(Text("Reading the plan usage…"))
  }

  /// The money alone: its wallets of one currency summed, the others under it.
  private func amount(_ total: BalanceTotal) -> some View {
    let others = total.wallets.filter { $0.currency != total.currency }
    return VStack(alignment: .leading, spacing: 2) {
      Text(UsageFormat.balance(total.amount, total.currency))
        .font(Typography.scaled(22, .semibold, relativeTo: .title2))
        .foregroundStyle(Palette.ink)
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.6)
      ForEach(others, id: \.self) { wallet in
        Text(UsageFormat.balance(wallet.amount, wallet.currency))
          .font(Typography.scaled(12, relativeTo: .caption))
          .foregroundStyle(Palette.ink3)
          .lineLimit(1)
      }
    }
  }

  private var empty: some View {
    HStack(spacing: 10) {
      Circle().stroke(Palette.ringTrack, lineWidth: 4.5).padding(2.25).frame(width: 44, height: 44)
      Text(card.state == .failed ? "Couldn't read the plan usage." : "Not read yet")
        .font(Typography.scaled(12.5, relativeTo: .footnote))
        .foregroundStyle(Palette.ink3)
        .fixedSize(horizontal: false, vertical: true)
    }
  }

  /// A grid, so the names' column is as wide as the longest on any card. `resets` is the size the
  /// resets are written in, nil for none.
  private func windowGrid(_ sections: [PlanCardSection], resets: CGFloat?) -> some View {
    Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 4, verticalSpacing: 4) {
      ForEach(sections.flatMap(\.lines), id: \.window.limit.window) { line in
        WindowLine(
          name: line.name, window: line.window, now: now, resets: resets, columns: columns, displayMode: displayMode)
      }
    }
  }

  /// The card's foot, across its whole width: its balances and its reset credits on the left, and
  /// Use one… on the right once a credit can be named; where that is too wide, the credits as a
  /// count alone.
  private func strip(_ balances: [ProviderBalance], credits: AccountResets?) -> some View {
    ViewThatFits(in: .horizontal) {
      stripLine(balances, credits: credits, words: true)
      stripLine(balances, credits: credits, words: false)
    }
    .lineLimit(1)
    .font(Typography.scaled(12.5, relativeTo: .caption))
    .foregroundStyle(Palette.ink2)
    .monospacedDigit()
    .padding(.leading, 11)
    .padding(.trailing, 7)
    .frame(minHeight: 34)
    .background(
      Palette.hover,
      in: UnevenRoundedRectangle(
        bottomLeadingRadius: Self.radius, bottomTrailingRadius: Self.radius, style: .continuous)
    )
    .overlay(alignment: .top) { Rectangle().fill(Palette.line).frame(height: 0.5) }
  }

  private func stripLine(_ balances: [ProviderBalance], credits: AccountResets?, words: Bool) -> some View {
    HStack(spacing: 4) {
      if !balances.isEmpty {
        Image(icon: .wallet).font(Typography.icon(13)).foregroundStyle(Palette.ink3)
        ForEach(balances, id: \.self) { balance in
          Text(UsageFormat.balance(balance.amount, balance.currency))
            .fixedSize(horizontal: true, vertical: false)
        }
      }
      if let credits {
        Image(icon: .repeat).font(Typography.icon(13)).foregroundStyle(Palette.ink3)
          .padding(.leading, balances.isEmpty ? 0 : 4)
        Group {
          if words { Text("\(credits.count) resets") } else { Text(credits.count, format: .number) }
        }
        .lineLimit(1)
        .fixedSize(horizontal: true, vertical: false)
        .accessibilityLabel(Text("\(credits.count) rate-limit resets"))
      }
      Spacer(minLength: 4)
      if let credits, credits.spendable {
        Button(action: spend) {
          Text("Use a reset")
            .font(Typography.scaled(12, .semibold, relativeTo: .caption))
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .foregroundStyle(Palette.primaryInk)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Palette.primaryBg, in: Capsule())
            .contentShape(Rectangle().inset(by: -6))
        }
        .buttonStyle(.plain)
        .fixedSize(horizontal: true, vertical: false)
        .layoutPriority(1)
      }
    }
  }

  /// Why the reset credits could not be read in full, as the host words it.
  static func resetsError(_ code: String) -> String {
    switch code {
    case "sign-in-expired": String(localized: "The sign-in has expired. Run Codex once so it renews it.")
    case "details": String(localized: "Couldn't read when the resets run out.")
    default: String(localized: "Couldn't read the resets; these are from the last read.")
    }
  }
}

/// Lays out a plan card's header: mark, name, optional status, and tier badge on one row while the
/// name still fits without truncating (allowing a slight shrink), otherwise drops the tier onto a
/// second line so a long tier or larger text never squeezes the name.
private struct PlanHeaderLayout: Layout {
  private static let spacing: CGFloat = 6
  private static let rowSpacing: CGFloat = 4
  /// Slightly above the title's `minimumScaleFactor(0.9)` so glyph rounding never triggers an
  /// ellipsis on the single-row path.
  private static let minTitleScale: CGFloat = 0.92

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    guard subviews.count >= 3 else { return .zero }
    let mark = subviews[0].sizeThatFits(.unspecified)
    let titleIdeal = subviews[1].sizeThatFits(.unspecified)
    let tierIdeal = subviews[2].sizeThatFits(.unspecified)
    let status = subviews.count > 3 ? subviews[3].sizeThatFits(.unspecified) : .zero
    let hasStatus = subviews.count > 3 && status.width > 0

    guard let width = proposal.width, width.isFinite else {
      let row1 = mark.width + Self.spacing + titleIdeal.width + (hasStatus ? Self.spacing + status.width : 0)
      let height = max(mark.height, titleIdeal.height, status.height, tierIdeal.height)
      return CGSize(width: max(row1, tierIdeal.width), height: height)
    }
    if width <= 0 {
      let minWidth = mark.width + (hasStatus ? Self.spacing + status.width : 0)
      let row1Height = max(mark.height, titleIdeal.height, status.height)
      return CGSize(width: minWidth, height: row1Height + Self.rowSpacing + tierIdeal.height)
    }

    let trailing = tierIdeal.width + (hasStatus ? status.width + Self.spacing : 0)
    let singleRoom = width - mark.width - Self.spacing * 2 - trailing
    if singleRoom >= titleIdeal.width * Self.minTitleScale {
      let titleSize = subviews[1].sizeThatFits(ProposedViewSize(width: max(0, singleRoom), height: nil))
      let height = max(mark.height, titleSize.height, status.height, tierIdeal.height)
      return CGSize(width: width, height: height)
    }

    let row1Room = max(0, width - mark.width - Self.spacing - (hasStatus ? Self.spacing + status.width : 0))
    let titleSize = subviews[1].sizeThatFits(ProposedViewSize(width: row1Room, height: nil))
    let tierSize = subviews[2].sizeThatFits(ProposedViewSize(width: width, height: nil))
    let row1Height = max(mark.height, titleSize.height, status.height)
    return CGSize(width: width, height: row1Height + Self.rowSpacing + tierSize.height)
  }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    guard subviews.count >= 3 else { return }
    let mark = subviews[0].sizeThatFits(.unspecified)
    let titleIdeal = subviews[1].sizeThatFits(.unspecified)
    let tierIdeal = subviews[2].sizeThatFits(.unspecified)
    let status = subviews.count > 3 ? subviews[3].sizeThatFits(.unspecified) : .zero
    let hasStatus = subviews.count > 3 && status.width > 0

    let width = GeometrySafety.nonNegativeFinite(bounds.width)
    let trailing = tierIdeal.width + (hasStatus ? status.width + Self.spacing : 0)
    let singleRoom = width - mark.width - Self.spacing * 2 - trailing

    if singleRoom >= titleIdeal.width * Self.minTitleScale {
      let titleProposal = ProposedViewSize(width: max(0, singleRoom), height: nil)
      let titleSize = subviews[1].sizeThatFits(titleProposal)
      let rowHeight = max(mark.height, titleSize.height, status.height, tierIdeal.height)
      let midY = bounds.minY + rowHeight / 2

      subviews[0].place(at: CGPoint(x: bounds.minX, y: midY), anchor: .leading, proposal: .unspecified)
      subviews[1].place(
        at: CGPoint(x: bounds.minX + mark.width + Self.spacing, y: midY),
        anchor: .leading,
        proposal: titleProposal)
      subviews[2].place(at: CGPoint(x: bounds.maxX, y: midY), anchor: .trailing, proposal: .unspecified)
      if hasStatus {
        subviews[3].place(
          at: CGPoint(x: bounds.maxX - tierIdeal.width - Self.spacing, y: midY),
          anchor: .trailing,
          proposal: .unspecified)
      } else if subviews.count > 3 {
        subviews[3].place(at: bounds.origin, proposal: .zero)
      }
    } else {
      let row1Room = max(0, width - mark.width - Self.spacing - (hasStatus ? Self.spacing + status.width : 0))
      let titleProposal = ProposedViewSize(width: row1Room, height: nil)
      let titleSize = subviews[1].sizeThatFits(titleProposal)
      let tierProposal = ProposedViewSize(width: width, height: nil)
      let tierSize = subviews[2].sizeThatFits(tierProposal)
      let row1Height = max(mark.height, titleSize.height, status.height)
      let row1MidY = bounds.minY + row1Height / 2

      subviews[0].place(at: CGPoint(x: bounds.minX, y: row1MidY), anchor: .leading, proposal: .unspecified)
      subviews[1].place(
        at: CGPoint(x: bounds.minX + mark.width + Self.spacing, y: row1MidY),
        anchor: .leading,
        proposal: titleProposal)
      if hasStatus {
        subviews[3].place(at: CGPoint(x: bounds.maxX, y: row1MidY), anchor: .trailing, proposal: .unspecified)
      } else if subviews.count > 3 {
        subviews[3].place(at: bounds.origin, proposal: .zero)
      }
      let tierY = bounds.minY + row1Height + Self.rowSpacing + tierSize.height / 2
      subviews[2].place(at: CGPoint(x: bounds.minX, y: tierY), anchor: .leading, proposal: tierProposal)
    }
  }
}

/// A window's row on a card: its name, its share and when it resets, each column as wide as on
/// every other card.
private struct WindowLine: View {
  let name: String
  let window: CardWindow
  let now: Double
  let resets: CGFloat?
  let columns: WindowColumns
  let displayMode: PlanLimitDisplayMode

  var body: some View {
    GridRow {
      // As wide as the longest name on any card while the card has room; where it has not, the
      // column gives way and a long name wraps, so no card grows past its half of the row.
      ZStack(alignment: .leading) {
        ForEach(columns.names, id: \.self) { Text(verbatim: $0).lineLimit(1).hidden() }
        Text(verbatim: name)
          .foregroundStyle(Palette.ink3)
          .lineLimit(2)
          .fixedSize(horizontal: false, vertical: true)
      }
      .accessibilityHidden(true)
      ZStack(alignment: .trailing) {
        Text(verbatim: columns.share).hidden()
        Text(verbatim: window.formattedPercent(in: displayMode))
          .foregroundStyle(window.reached ? Palette.planBadText : Palette.ink)
      }
      .fontWeight(.semibold)
      .fixedSize()
      .gridColumnAlignment(.trailing)
      .accessibilityLabel(label)
      if let resets, let resetsAt = window.limit.resetsAt, !window.limit.isStale(now: now) {
        Text(window.reached ? UsageFormat.left(resetsAt - now) : UsageFormat.resetShort(resetsAt))
          .font(Typography.scaled(resets, relativeTo: .caption2))
          .foregroundStyle(Palette.ink3)
          .lineLimit(1)
          .fixedSize()
          // The last column takes the card's room, so a model's name above can use it too.
          .frame(maxWidth: .infinity, alignment: .leading)
          .accessibilityHidden(true)
      }
    }
  }

  private var label: Text {
    let percent = window.shownPercent(in: displayMode)
    let resetsAt = window.limit.resetsAt.flatMap { window.limit.isStale(now: now) ? nil : $0 }
    return Text(
      verbatim: displayMode.accessibilityLabel(
        windowName: window.limit.windowName, percent: percent, resetsAt: resetsAt))
  }
}

// MARK: The parts every limit is drawn with

/// A window's bar, filled to its share in its level's color, or in a color of its own.
struct LimitBar: View {
  let share: Double
  let fill: Color
  var height: CGFloat = 4

  init(share: Double, level: PlanLimit.Level, height: CGFloat = 4) {
    self.init(share: share, fill: Palette.limit(level), height: height)
  }

  init(share: Double, fill: Color, height: CGFloat = 4) {
    self.share = share
    self.fill = fill
    self.height = height
  }

  var body: some View {
    GeometryReader { proxy in
      let width = GeometrySafety.nonNegativeFinite(proxy.size.width)
      let clampedShare = GeometrySafety.clamped(share, min: 0, max: 1)
      Capsule().fill(Palette.ringTrack)
        .overlay(alignment: .leading) {
          Capsule().fill(fill).frame(width: width * CGFloat(clampedShare))
        }
    }
    .frame(height: height)
    .accessibilityHidden(true)
  }
}

extension HostModel {
  /// The agent's plan limits as last read of its account on any computer.
  func planLimits(of agent: AgentStatus) -> [PlanLimit] {
    app?.planReadings.limits(of: agent) ?? agent.limits
  }
}

extension AppModel {
  /// The newest reading of every account on any computer.
  var planReadings: PlanReadings { PlanReadings(hosts: hosts.map { ($0.id, $0.agents) }) }
}
