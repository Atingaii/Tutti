import KettuKit
import SwiftUI

/// One account's plan limits: its windows as large rings around the agent's mark beside each
/// one's share, then a row per window with its bar and when it resets, the rate-limit resets it
/// holds, what happens at 100%, the computers it is used on, and its own usage.
struct UsageAccountPage: View {
  let host: HostModel
  let cardId: String
  @Environment(AppModel.self) private var app
  @AppStorage(PlanLimitDisplayMode.storageKey) private var displayMode = PlanLimitDisplayMode.used
  @State private var refreshing = false
  @State private var failed = false
  @State private var spending: ResetRequest?
  @State private var notice: String?
  /// Today's tokens of the account's agents on the computers it is on; nil until read.
  @State private var today: Int?

  /// The account across every computer, or what is this computer's own.
  private var card: PlanCard? {
    PlanCard.cards(app.hosts, readings: app.planReadings).cards.first {
      $0.id == cardId && ($0.accountKey != nil || $0.hostId == host.id)
    }
  }

  /// This computer's agent signed in to it.
  private func agentId(_ card: PlanCard) -> String {
    card.places.first { $0.hostId == host.id }?.agentId ?? card.agentId
  }

  var body: some View {
    let card = card
    ScrollView {
      if let card {
        TimelineView(.periodic(from: .now, by: 30)) { context in
          content(card, now: context.date.timeIntervalSince1970 * 1000)
        }
        .padding(.bottom, 32)
      } else {
        ContentUnavailableView(
          "No plan limits", image: .speed,
          description: Text("This account no longer reports plan limits on \(host.displayName)."))
      }
    }
    .listGround()
    .navigationTitle(card.map(title) ?? String(localized: "Plan limits"))
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      if let card {
        ToolbarItem(placement: .principal) {
          VStack(spacing: 0) {
            HStack(spacing: 6) {
              AgentMark(card.agentId, size: 16)
              Text(verbatim: title(card)).font(Typography.navTitle).foregroundStyle(Palette.ink).lineLimit(1)
            }
            Text(verbatim: accountLine(card)).font(Typography.facts).foregroundStyle(Palette.ink3).lineLimit(1)
          }
          .accessibilityElement(children: .combine)
        }
        ToolbarItem(placement: .topBarTrailing) {
          Button {
            Task { await refresh(card) }
          } label: {
            if refreshing {
              ProgressView().controlSize(.small)
            } else {
              Image(icon: .refresh).font(Typography.icon(20))
            }
          }
          .disabled(refreshing || !card.places.contains { app.host($0.hostId)?.state.isConnected == true })
          .accessibilityLabel("Read again")
        }
      }
    }
    .toolbarVisibility(.hidden, for: .tabBar)
    .overlay(alignment: .bottom) {
      if let notice {
        ToastPill(icon: .check, text: Text(verbatim: notice))
          .padding(.bottom, 24)
          .transition(.move(edge: .bottom).combined(with: .opacity))
          .task(id: notice) {
            AccessibilityNotification.Announcement(notice).post()
            try? await Task.sleep(for: .seconds(4))
            withAnimation { self.notice = nil }
          }
      }
    }
    .sheet(item: $spending) { request in
      UsageResetSheet(card: request.card, title: request.title) { message in
        withAnimation { notice = message }
      }
    }
    .task(id: card?.places.map { "\($0.hostId)/\(app.host($0.hostId)?.state.isConnected == true)" }) {
      await readToday()
    }
    #if DEBUG
      .task {
        // The gallery's reset frames open the sheet over the page.
        guard UsageGallery.isOn, UsageGallery.stage?.hasPrefix("reset") == true, let card,
          card.resets?.spendable == true
        else { return }
        try? await Task.sleep(for: .seconds(1))
        spending = ResetRequest(card: card, title: title(card))
      }
    #endif
  }

  private func title(_ card: PlanCard) -> String {
    PlanCard.title(card, among: PlanCard.cards(app.hosts, readings: app.planReadings).cards)
  }

  private func content(_ card: PlanCard, now: Double) -> some View {
    let windows = card.limits.cardWindows(now: now)
    let readSubtitle: Text? = card.readAt.map { read in
      if app.hosts.count > 1, let on = card.readOn.flatMap(app.host) {
        return Text("Read \(UsageFormat.readAt(read)) on \(on.displayName)")
      }
      return Text("Read \(UsageFormat.readAt(read))")
    }
    let footnote: LocalizedStringKey =
      if failed || card.state == .failed {
        "The plan usage couldn't be read. The figures above are the last ones read."
      } else if displayMode == .left {
        "At 0% left, sessions on this account wait for the window to reset; you can switch one to another agent and carry on. Routines pause before then and run after it."
      } else {
        "At 100%, sessions on this account wait for the window to reset; you can switch one to another agent and carry on. Routines pause before then and run after it."
      }
    return VStack(alignment: .leading, spacing: 0) {
      if !windows.isEmpty {
        hero(card, windows: windows)
        PlanLimitsHeader(
          title: Text("Windows"),
          count: windows.count,
          subtitle: readSubtitle,
          showSwitch: true)
        VStack(spacing: 0) {
          // A model's window hangs under the plan's window it narrows; one plan of groups alone, as
          // Antigravity's, lists them level.
          let plan = windows.contains { $0.limit.model == nil }
          ForEach(Array(windows.enumerated()), id: \.element.limit.window) { index, window in
            WindowRow(
              window: window, now: now, first: index == 0, nested: plan && window.limit.model != nil,
              displayMode: displayMode)
          }
        }
        .kitCard(padding: nil)
        .padding(.horizontal, 16)
      }
      if let resets = card.resets {
        resetsSection(card, resets: resets, now: now)
      }
      Text(footnote)
        .font(Typography.scaled(13, relativeTo: .footnote))
        .foregroundStyle(Palette.ink3)
        .lineSpacing(2)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 20)
        .padding(.top, 10)
      places(card)
      usageRow(card)
    }
  }

  /// The windows as rings, the longest outermost, around the agent's mark, and each one's share.
  private func hero(_ card: PlanCard, windows: [CardWindow]) -> some View {
    HStack(spacing: 18) {
      PlanRings(
        windows: windows, size: 128, stroke: windows.count > 3 ? 9 : 11, gap: 4,
        showRemaining: displayMode.showsRemaining
      )
      .opacity(card.state == .failed ? 0.45 : 1)
      .overlay { AgentMark(card.agentId, size: 26) }
      VStack(alignment: .leading, spacing: 9) {
        ForEach(windows, id: \.limit.window) { window in
          HStack(spacing: 8) {
            Text(verbatim: window.formattedPercent(in: displayMode))
              .font(Typography.scaled(17, .semibold, relativeTo: .headline))
              .foregroundStyle(Palette.ink)
              .monospacedDigit()
              .frame(width: 46, alignment: .leading)
              .accessibilityLabel(Text(verbatim: displayMode.spokenPercent(window.shownPercent(in: displayMode))))
            Text(window.limit.barName).lineLimit(1)
          }
          .font(Typography.scaled(14, relativeTo: .subheadline))
          .foregroundStyle(Palette.ink2)
          .accessibilityElement(children: .combine)
        }
      }
      Spacer(minLength: 0)
    }
    .padding(.horizontal, 20)
    .padding(.top, 10)
  }

  @ViewBuilder private func resetsSection(_ card: PlanCard, resets: AccountResets, now: Double) -> some View {
    SectionTitle("Rate-limit resets", count: resets.count > 0 ? resets.count : nil)
    HStack(spacing: 10) {
      Image(icon: .repeat).font(Typography.icon(19)).foregroundStyle(Palette.ink3)
      VStack(alignment: .leading, spacing: 1) {
        Text("\(resets.count) resets").font(Typography.scaled(15.5, relativeTo: .callout)).foregroundStyle(Palette.ink)
        Group {
          if let error = resets.error {
            Text(PlanCardView.resetsError(error))
          } else if let soonest = resets.each?.first {
            if let until = soonest.until {
              Text("Soonest expires \(UsageFormat.monthDayTime(until))")
            } else {
              Text("They don't expire")
            }
          }
        }
        .font(Typography.scaled(13, relativeTo: .footnote))
        .foregroundStyle(Palette.ink3)
        .fixedSize(horizontal: false, vertical: true)
      }
      Spacer(minLength: 8)
      if resets.spendable {
        Button("Use a reset") { spending = ResetRequest(card: card, title: title(card)) }
          .buttonStyle(.secondary(.small))
      }
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 12)
    .kitCard(padding: nil)
    .padding(.horizontal, 16)
  }

  /// The computers it is used on, each with the agent it is signed in to there.
  @ViewBuilder private func places(_ card: PlanCard) -> some View {
    SectionTitle("Used on", count: card.places.count)
    OptionListCard {
      ForEach(card.places, id: \.self) { place in
        let placeHost = app.host(place.hostId)
        let canOpenAgent = !card.provider && placeHost != nil && placeHost?.info.sharedBy == nil
        if canOpenAgent {
          Button {
            app.open(.manage(place.hostId, .agent(place.agentId)))
          } label: {
            placeRow(place, host: placeHost, navigable: true)
          }
          .buttonStyle(.plain)
        } else {
          placeRow(place, host: placeHost, navigable: false)
        }
      }
    }
    .padding(.horizontal, 16)
  }

  /// 单条「用在」主机与智能体归属行；可跳转时在行尾展示右箭头并支持整行点击直达智能体详情页。
  private func placeRow(_ place: PlanCard.Place, host: HostModel?, navigable: Bool) -> some View {
    HStack(spacing: 11) {
      if let info = host?.info { HostIcon(info, size: 17) }
      VStack(alignment: .leading, spacing: 1) {
        Text(verbatim: place.hostName).font(Typography.scaled(15.5, relativeTo: .callout)).foregroundStyle(
          Palette.ink)
        Text("as \(agentNaming(place, host: host))")
          .font(Typography.scaled(12.5, relativeTo: .footnote))
          .foregroundStyle(Palette.ink3)
      }
      .lineLimit(1)
      Spacer(minLength: 8)
      if let host { ConnectionMark(signal: host.signal, size: 8) }
      if navigable {
        Image(icon: .chevronRight).font(Typography.icon(16)).foregroundStyle(Palette.faint)
      }
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 8)
    .frame(minHeight: 44)
    .contentShape(Rectangle())
    .accessibilityElement(children: .combine)
    .accessibilityValue(Text(verbatim: host?.signal.name ?? ""))
  }

  /// "Claude Code", or "Claude Code · work" for an agent named apart from its harness.
  private func agentNaming(_ place: PlanCard.Place, host: HostModel?) -> String {
    let id = AgentMark.harness(place.agentId)
    // 优先使用该智能体上报的 harnessName，避免默认智能体改名后丢失原 Harness 名称。
    let candidates = [host].compactMap(\.self) + app.hosts
    let harness =
      host?.agents.first { $0.id == place.agentId }?.harnessName
      ?? candidates.lazy.compactMap { candidate in
        candidate.agents.first { ($0.harnessId ?? AgentMark.harness($0.id)) == id }?.harnessName
      }.first
      ?? candidates.lazy.compactMap { $0.agents.first { $0.id == id }?.name }.first
      ?? place.agentName
    return harness == place.agentName ? harness : "\(harness) · \(place.agentName)"
  }

  private func usageRow(_ card: PlanCard) -> some View {
    Button {
      UsagePageModel.show(agent: agentId(card))
      app.open(.usage(hostId: host.id))
    } label: {
      HStack(spacing: 11) {
        Image(icon: .usage).font(Typography.icon(18)).foregroundStyle(Palette.ink2)
        Text("Usage on this account").font(Typography.scaled(15.5, relativeTo: .callout)).foregroundStyle(Palette.ink)
        Spacer(minLength: 8)
        if let today {
          Text("\(UsageFormat.count(today)) today")
            .font(Typography.scaled(14, relativeTo: .subheadline))
            .foregroundStyle(Palette.ink3)
            .monospacedDigit()
        }
        Image(icon: .chevronRight).font(Typography.icon(16)).foregroundStyle(Palette.faint)
      }
      .padding(.horizontal, 14)
      .frame(minHeight: 44)
      .contentShape(Rectangle())
      .raised(.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
    .buttonStyle(.plain)
    .padding(.horizontal, 16)
    .padding(.top, 16)
  }

  /// "Claude Code · me@example.com".
  private func accountLine(_ card: PlanCard) -> String {
    let harness = card.provider ? nil : host.harnessName(agentId(card))
    return [harness, card.email].compactMap(\.self).filter { !$0.isEmpty }.joined(separator: " · ")
  }

  /// Today's tokens of the account's agents, read from each computer it is on that is online.
  private func readToday() async {
    guard let card else { return }
    let calendar = UsageCalendar()
    let day = calendar.day(of: Date.now.timeIntervalSince1970 * 1000)
    var sum = 0
    var read = false
    for place in card.places {
      guard let host = app.host(place.hostId), host.state.isConnected,
        let total = try? await host.client.usageTotal(from: day, to: calendar.add(days: 1, to: day))
      else { continue }
      read = true
      sum += total.byAgent[place.agentId] ?? 0
    }
    if read { today = sum }
  }

  /// Reads the account again through this computer first, then any other it is on.
  private func refresh(_ card: PlanCard) async {
    refreshing = true
    defer { refreshing = false }
    let ways = card.places.sorted { $0.hostId == host.id && $1.hostId != host.id }.compactMap { place in
      app.host(place.hostId).flatMap { $0.state.isConnected ? ($0.client, place.agentId) : nil }
    }
    for (client, agentId) in ways {
      if (try? await client.refreshLimits(agentId)) != nil {
        failed = false
        return
      }
    }
    failed = true
  }
}

/// A window's row on an account's page: its name and share, its bar, and when it resets; a window
/// that counts only one model hangs under the window it narrows.
private struct WindowRow: View {
  let window: CardWindow
  let now: Double
  let first: Bool
  let nested: Bool
  let displayMode: PlanLimitDisplayMode

  var body: some View {
    VStack(alignment: .leading, spacing: 7) {
      HStack(spacing: 7) {
        Text(window.limit.windowName).font(Typography.scaled(15.5, relativeTo: .callout)).foregroundStyle(Palette.ink)
          .lineLimit(1)
        Spacer(minLength: 8)
        Text(verbatim: window.formattedPercent(in: displayMode))
          .font(Typography.scaled(17, .semibold, relativeTo: .headline))
          .foregroundStyle(window.reached ? Palette.planBadText : Palette.ink)
          .monospacedDigit()
          .accessibilityLabel(Text(verbatim: displayMode.spokenPercent(window.shownPercent(in: displayMode))))
      }
      LimitBar(share: window.shownShare(in: displayMode), level: window.level, height: 6)
      HStack(spacing: 6) {
        if let resetsAt = window.limit.resetsAt, !window.limit.isStale(now: now) {
          Text("Resets \(UsageFormat.reset(resetsAt))")
          Spacer(minLength: 8)
          Text("in \(UsageFormat.left(resetsAt - now))")
        } else if let scope = window.limit.scope {
          Text("Counts only while a session is on \(scope)")
        } else {
          Text("Not started")
        }
      }
      .font(Typography.scaled(13, relativeTo: .footnote))
      .foregroundStyle(Palette.ink3)
      .monospacedDigit()
      .lineLimit(1)
    }
    .padding(.leading, nested ? 34 : 14)
    .padding(.trailing, 14)
    .padding(.vertical, 12)
    .overlay(alignment: .topLeading) {
      if nested {
        UnevenRoundedRectangle(bottomLeadingRadius: 6, style: .continuous)
          .stroke(Palette.lineStrong, lineWidth: 1.2)
          .mask(alignment: .topLeading) { Rectangle().frame(width: 9.6, height: 25.6).offset(x: -0.6) }
          .frame(width: 9 + 1.2, height: 26)
          .offset(x: 20, y: -1)
      } else if !first {
        Rectangle().fill(Palette.line).frame(height: 0.5).padding(.leading, 14)
      }
    }
    .accessibilityElement(children: .combine)
  }
}

/// A card of plain rows with a hairline between them.
private struct OptionListCard<Content: View>: View {
  @ViewBuilder var content: Content

  var body: some View {
    VStack(spacing: 0) {
      Group(subviews: content) { rows in
        ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
          row.overlay(alignment: .top) {
            if index > 0 { Rectangle().fill(Palette.line).frame(height: 0.5).padding(.leading, 44) }
          }
        }
      }
    }
    .raised(.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
  }
}
