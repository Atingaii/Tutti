import KettuKit
import SwiftUI

/// Usage of every computer, or of the one chosen in the title: the statistics and the plan quota,
/// switched by the two tiles on top. It opens on the quota from Home's ring; a limit's notice
/// opens it on its computer and account.
struct UsageView: View {
  @Environment(AppModel.self) private var app
  @Environment(\.inSplitLayout) private var inSplitLayout
  @AppStorage(PlanLimitDisplayMode.storageKey) private var displayMode = PlanLimitDisplayMode.used
  @AppStorage("quotaSort") private var sort = QuotaSort.risk
  /// The accounts' own order, a key a line.
  @AppStorage("quotaOrder") private var savedOrder = ""
  @State private var model = UsagePageModel()
  @State private var part = UsagePart.quota
  @State private var hostId: String?
  @State private var now = Date.now
  /// The window whose details show.
  @State private var opened: String?
  @State private var spending: QuotaCard?
  @State private var datesShown = false
  @State private var toast: String?
  @State private var position = ScrollPosition(edge: .top)
  /// The agent the page was opened for, until its account was found.
  @State private var wanted: String?

  init(hostId: String? = nil, agent: String? = nil) {
    _hostId = State(initialValue: hostId)
    _wanted = State(initialValue: agent)
  }

  private var hosts: [HostModel] {
    hostId.flatMap(app.host).map { [$0] } ?? app.hosts
  }

  private var order: [String] {
    guard !savedOrder.isEmpty else { return [] }
    return app.planReadings.accounts.current(
      savedOrder.components(separatedBy: "\t"), prefix: PlanCard.accountPrefix)
  }

  var body: some View {
    let hosts = hosts
    let quota = QuotaBoard(
      hosts: hosts, readings: app.planReadings, used: model.used, reads: model.limitReads, sort: sort, saved: order,
      now: now.timeIntervalSince1970 * 1000)
    ScrollView {
      LazyVStack(alignment: .leading, spacing: 0, pinnedViews: .sectionHeaders) {
        if app.hosts.isEmpty {
          UsageNothing(
            icon: .computer, title: Text("No computer yet"), note: Text("Usage shows here once a computer is added.")
          )
          .padding(.top, 40)
        } else {
          UsageTiles(
            part: Binding(get: { part }, set: { show($0) }), tile: model.tile,
            reading: model.isImporting || model.board == nil && hosts.contains(where: \.mayAnswer),
            quota: quota, displayMode: displayMode)
          switch part {
          case .stats: stats(hosts, quota)
          case .quota:
            QuotaView(
              board: quota, hosts: hosts, oneHost: hosts.count == 1, sort: $sort, opened: $opened,
              open: { card in open(card) }, retry: { card in Task { await model.retry(card.card) } },
              spend: { spending = $0 }, reorder: { savedOrder = $0.joined(separator: "\t") })
          }
        }
      }
      .padding(.horizontal, 16)
      .frame(maxWidth: 900)
      .frame(maxWidth: .infinity)
    }
    .contentMargins(.bottom, 32, for: .scrollContent)
    .scrollPosition($position)
    .listGround()
    .modifier(UsageBar(model: model, hosts: hosts, hostId: $hostId, now: now))
    .overlay(alignment: .bottom) { toastView }
    .ignoresSafeArea(.keyboard, edges: .bottom)
    .task(id: hosts.map { "\($0.id)/\($0.state.isConnected)" }) { await model.open(hosts) }
    .task(id: hosts.filter { $0.state.isConnected && $0.known.contains(.agents) }.map(\.id)) {
      await model.openLimits(hosts)
    }
    .task { await tick() }
    .task(id: ExpiredRead(foreground: app.foreground, cards: expired(quota))) {
      guard app.foreground else { return }
      let (cards, board) = (expired(quota), quota.cards)
      // Its own task: the answer changes the id, which would cancel the read that brought it.
      Task { await model.readExpired(cards, of: board) }
    }
    .onDisappear { model.leftPage() }
    #if DEBUG
      .frame(maxWidth: UsageGallery.width ?? .infinity)
      .task { await stage() }
    #endif
    .onChange(of: app.foreground) { _, front in
      if front { now = .now }
    }
    .onChange(of: quota.cards.map(\.id), initial: true) { find(quota) }
    .onChange(of: hostId) { opened = nil }
    .onChange(of: sort) { old, new in
      // The own order starts as the one that showed.
      guard new == .custom, order.isEmpty else { return }
      savedOrder = quota.cards.map(\.id).joined(separator: "\t")
    }
    .onChange(of: model.refusal) { _, text in
      guard let text else { return }
      say(text)
      model.refusal = nil
    }
    .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
      // Today, and the activity that ends on it, move on.
      now = .now
      model.load()
    }
    .drawer(isPresented: $datesShown) { dates }
    .drawer(item: $spending) { card in UsageResetDrawer(card: card) { say($0) } }
  }

  // MARK: Statistics

  @ViewBuilder private func stats(_ hosts: [HostModel], _ quota: QuotaBoard) -> some View {
    if let board = model.board, !model.isImporting, !(board.first == nil && board.ask.plain) {
      Section {
        UsageTools(model: model, hosts: hosts, windows: windows(quota)) { export($0) }
        StatsView(model: model, hosts: hosts)
      } header: {
        UsageRangeBar(model: model) { datesShown = true }
          .padding(.horizontal, 16)
          .background(Palette.app)
          .padding(.horizontal, -16)
      }
    } else {
      StatsView(model: model, hosts: hosts)
    }
  }

  private var dates: some View {
    let calendar = UsageCalendar()
    return UsageDatesDrawer(
      calendar: calendar, today: calendar.day(of: Date.now.timeIntervalSince1970 * 1000), first: model.board?.first,
      range: model.board?.range
    ) { model.choose(range: .custom(from: $0.from, to: $0.to)) }
  }

  /// The windows under way of the account the statistics keep to.
  private func windows(_ quota: QuotaBoard) -> [UsageWindow] {
    guard let card = account(quota) else { return [] }
    return card.groups.flatMap { group in
      group.windows.compactMap { window in
        guard let span = window.limit.span(now: quota.now) else { return nil }
        let name = Self.windowName(window.limit)
        let full = if case .models(let models) = group.kind { "\(models) · \(name)" } else { name }
        return UsageWindow(id: window.id, name: full, span: span)
      }
    }
  }

  private static func windowName(_ limit: PlanLimit) -> String {
    switch limit.length.map({ Int($0 / 3_600_000) }) {
    case 24: String(localized: "Daily window")
    case 7 * 24: String(localized: "Weekly window")
    case 30 * 24: String(localized: "Monthly window")
    case 365 * 24: String(localized: "Annual window")
    case let hours? where hours > 0 && hours < 24: String(localized: "\(hours)h window")
    default: String(localized: "\(limit.lengthName) window")
    }
  }

  private func account(_ quota: QuotaBoard) -> QuotaCard? {
    guard let focus = model.focus else { return nil }
    if let key = focus.card { return quota.cards.first { $0.id == key } }
    let found = quota.cards.filter { card in
      card.card.places.contains { focus.places[$0.hostId]?.contains($0.agentId) == true }
    }
    return found.count == 1 ? found[0] : nil
  }

  private func export(_ format: UsageExport.Format) {
    guard let page = model.page, let board = model.board else { return }
    let place = hosts.count == 1 ? hosts[0].displayName : String(localized: "All computers")
    let file = UsageExport(
      page: page, board: board, window: model.window, focus: model.focus, metric: model.metric, place: place,
      names: UsageNames(hosts: hosts))
    do { UsageExport.share(try file.write(format)) } catch { say(error.localizedDescription) }
  }

  // MARK: Moves

  private func show(_ next: UsagePart) {
    guard next != part else { return }
    opened = nil
    part = next
    position.scrollTo(edge: .top)
    if next == .quota { Task { await model.readAgain() } }
  }

  /// An account's card opens its statistics.
  private func open(_ card: QuotaCard) {
    model.choose(focus: .account(card.card, name: card.name))
    show(.stats)
  }

  /// Opens the page on the account it was opened for: its fullest window shows its details, and
  /// the statistics keep to it.
  private func find(_ quota: QuotaBoard) {
    guard let agent = wanted, let hostId,
      let card = quota.cards.first(where: { card in
        card.card.places.contains { $0.hostId == hostId && $0.agentId == agent }
      })
    else { return }
    wanted = nil
    model.choose(focus: .account(card.card, name: card.name))
    let first = card.windows.filter { $0.tone != .idle }.max { a, b in
      a.reached == b.reached ? a.percent < b.percent : !a.reached
    }
    if let first { opened = "\(card.id)/\(first.id)" }
  }

  private struct ExpiredRead: Hashable {
    var foreground: Bool
    var cards: [ExpiredPlanReads.Card]
  }

  private func expired(_ quota: QuotaBoard) -> [ExpiredPlanReads.Card] {
    quota.cards.compactMap { card in
      ExpiredPlanReads.Card(
        key: card.id, limits: card.card.limits,
        reachable: card.card.places.contains { place in
          app.host(place.hostId).map { $0.state.isConnected && $0.known.contains(.agents) } == true
        }, now: quota.now)
    }
  }

  /// The times left move on while the page shows.
  private func tick() async {
    while !Task.isCancelled {
      try? await Task.sleep(for: .seconds(30))
      now = .now
    }
  }

  // MARK: Toast

  private func say(_ text: String) {
    withAnimation(.snappy) { toast = text }
  }

  @ViewBuilder private var toastView: some View {
    if let toast {
      ToastPill(icon: .checkCircle, text: Text(verbatim: toast))
        .padding(.bottom, 26)
        .transition(.move(edge: .bottom).combined(with: .opacity))
        .task(id: toast) {
          AccessibilityNotification.Announcement(toast).post()
          try? await Task.sleep(for: .seconds(4))
          guard !Task.isCancelled else { return }
          withAnimation(.snappy) { self.toast = nil }
        }
    }
  }

  #if DEBUG
    /// Sets the gallery's page up as a frame shows it, once its computers have answered.
    private func stage() async {
      guard let stage = UsageGallery.stage else { return }
      if stage.hasPrefix("stats") { part = .stats }
      try? await Task.sleep(for: .seconds(2))
      switch stage {
      case "stats-dates": datesShown = true
      case "limit":
        hostId = "gallery-macbook"
        wanted = "codex"
      default: break
      }
    }
  #endif
}

/// The page's bar: its name over the computer shown, which opens the computers' menu where there
/// are several, and when the figures were read; the button reads them again.
private struct UsageBar: ViewModifier {
  let model: UsagePageModel
  let hosts: [HostModel]
  @Binding var hostId: String?
  let now: Date
  @Environment(AppModel.self) private var app
  @Environment(\.accessibilityReduceMotion) private var still

  func body(content: Content) -> some View {
    content
      .navigationBarTitleDisplayMode(.inline)
      .kettuNavigationTitle(Text("Usage")) { subtitle }
      .toolbar {
        ToolbarItem(placement: .topBarTrailing) {
          Button {
            Task { await model.refresh() }
          } label: {
            Image(icon: .refresh).font(Typography.icon(20))
              .modifier(UsageSpin(on: model.busy && !still))
          }
          .disabled(model.busy || !hosts.contains { $0.state.isConnected })
          .accessibilityLabel(Text("Read again"))
        }
      }
  }

  @ViewBuilder private var subtitle: some View {
    if app.hosts.count > 1 {
      PopButton {
        [.row(String(localized: "All computers"), icon: .layers, on: hostId == nil) { hostId = nil }, .line]
          + app.hosts.map { host in
            .row(
              host.displayName, art: HostIcon(host.info, size: 18),
              value: host.state.isConnected ? nil : String(localized: "Offline"), on: hostId == host.id
            ) { hostId = host.id }
          }
      } label: {
        line(chevron: true).contentShape(Rectangle().inset(by: -14))
      }
      .buttonStyle(.plain)
      .accessibilityIdentifier("usage-host")
    } else {
      line(chevron: false)
    }
  }

  private func line(chevron: Bool) -> some View {
    HStack(spacing: 3) {
      Text(
        verbatim: hosts.count == 1 && hostId != nil || app.hosts.count == 1
          ? hosts.first?.displayName ?? "" : String(localized: "All computers")
      )
      .lineLimit(1).truncationMode(.middle)
      if chevron {
        Image(icon: .chevronDown).font(.system(size: 11, weight: .semibold)).foregroundStyle(Palette.faint)
      }
      if model.busy {
        Text("· \(String(localized: "Reading…"))").fixedSize()
      } else if let at = model.readAt {
        Text(verbatim: "· \(UsageFormat.agoShort(at.timeIntervalSince1970 * 1000, now: max(now, at)))").fixedSize()
      }
    }
    .font(Typography.scaled(12.5, relativeTo: .caption)).foregroundStyle(Palette.ink3).monospacedDigit()
  }
}

/// Turns the read button while the page reads.
private struct UsageSpin: ViewModifier {
  let on: Bool

  func body(content: Content) -> some View {
    if on {
      content.phaseAnimator([0.0, 360.0]) {
        $0.rotationEffect(.degrees($1))
      } animation: { angle in
        angle == 0 ? nil : .linear(duration: 0.9)
      }
    } else {
      content
    }
  }
}
