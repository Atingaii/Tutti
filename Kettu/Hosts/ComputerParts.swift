import KettuKit
import SwiftUI

// What a computer's pages share: the page's head with its state first, the strip of three figures,
// an agent's two-line row with its plan usage in fixed columns, and a section title with a link.

/// A page's head (`.hero`): a large tile, the name with its tags, then a line or two.
struct PageHero<Mark: View, Trail: View>: View {
  let title: Text
  var tags: [Text] = []
  var line: Text?
  var quiet: Text?
  var dim = false
  /// An added agent's color, as a dot on the tile's corner.
  var dot: String?
  @ViewBuilder var mark: Mark
  @ViewBuilder var trail: Trail

  var body: some View {
    HStack(spacing: 14) {
      MarkTile(size: .xlarge, white: true) { mark.opacity(dim ? 0.45 : 1) }
        .agentDot(dot, size: 16)
      VStack(alignment: .leading, spacing: 3) {
        HStack(spacing: 8) {
          title.font(Typography.scaled(22, .semibold, relativeTo: .title2)).foregroundStyle(Palette.ink).lineLimit(1)
            .minimumScaleFactor(0.8)
          ForEach(Array(tags.enumerated()), id: \.offset) { _, tag in KindTag(tag) }
        }
        if let line {
          line.font(Typography.scaled(14.5, relativeTo: .subheadline)).foregroundStyle(Palette.ink2).lineLimit(1)
            .minimumScaleFactor(0.85)
        }
        if let quiet {
          quiet.font(Typography.scaled(13, relativeTo: .footnote)).foregroundStyle(Palette.ink3).lineLimit(1)
        }
      }
      Spacer(minLength: 0)
      trail
    }
    .padding(.horizontal, 4)
    .padding(.top, 4)
    .frame(maxWidth: .infinity, alignment: .leading)
    .formBareRow()
  }
}

extension PageHero where Trail == EmptyView {
  init(
    title: Text, tags: [Text] = [], line: Text? = nil, quiet: Text? = nil, dim: Bool = false, dot: String? = nil,
    @ViewBuilder mark: () -> Mark
  ) {
    self.init(title: title, tags: tags, line: line, quiet: quiet, dim: dim, dot: dot, mark: mark) { EmptyView() }
  }
}

/// Three figures in one card (`.figs`), the numbers on one baseline, each opening what it counts.
struct FigureStrip: View {
  struct Figure {
    let value: Int
    let label: Text
    var attention = false
    var mark: AnyView?
    var action: (() -> Void)?
  }

  let figures: [Figure]

  var body: some View {
    HStack(spacing: 0) {
      ForEach(Array(figures.enumerated()), id: \.offset) { index, figure in
        if index > 0 { Rectangle().fill(Palette.line).frame(width: 0.5).padding(.vertical, 13) }
        Button {
          figure.action?()
        } label: {
          VStack(alignment: .leading, spacing: 1) {
            Text(figure.value, format: .number)
              .font(Typography.scaled(26, .semibold, relativeTo: .title))
              .monospacedDigit()
              .foregroundStyle(figure.attention && figure.value > 0 ? Palette.att : Palette.ink)
            HStack(spacing: 5) {
              if let mark = figure.mark { mark }
              figure.label
            }
            .font(Typography.scaled(12.5, relativeTo: .caption))
            .foregroundStyle(Palette.ink3)
            .lineLimit(1)
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.horizontal, 14)
          .padding(.top, 12)
          .padding(.bottom, 11)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(figure.action == nil)
        .accessibilityElement(children: .combine)
      }
    }
    .hairlineCard()
    .formBareRow()
  }
}

/// A section's title with its count and a link at its end: "Agents  5 ... Manage ›", with what
/// `before` shows left of the link.
struct LinkHeader<Before: View>: View {
  let title: Text
  var count: Int?
  let link: Text
  let action: () -> Void
  @ViewBuilder var before: Before

  var body: some View {
    HStack(spacing: 6) {
      if let count { CountedHeader(title: title, count: count) } else { title }
      Spacer(minLength: 8)
      before
      Button(action: action) {
        HStack(spacing: 1) {
          link
          Image(icon: .chevronRight).font(Typography.icon(12, .semibold))
        }
        .font(Typography.scaled(14, .medium, relativeTo: .footnote))
        .foregroundStyle(Palette.primaryInk)
      }
      .buttonStyle(.plain)
    }
  }
}

extension LinkHeader where Before == EmptyView {
  init(title: Text, count: Int? = nil, link: Text, action: @escaping () -> Void) {
    self.init(title: title, count: count, link: link, action: action) { EmptyView() }
  }
}

/// An agent's plan usage at a row's end (`.ulim`): the window, its bar and the percent, in fixed
/// columns so the bars line up down the list.
struct UsageColumns: View {
  let window: CardWindow
  @AppStorage(PlanLimitDisplayMode.storageKey) private var displayMode = PlanLimitDisplayMode.used

  @ScaledMetric(relativeTo: .footnote) private var name: CGFloat = 24
  @ScaledMetric(relativeTo: .footnote) private var percent: CGFloat = 32

  var body: some View {
    HStack(spacing: 6) {
      Text(verbatim: window.limit.barName)
        .foregroundStyle(Palette.ink3)
        .minimumScaleFactor(0.85)
        .frame(width: name, alignment: .trailing)
      LimitBar(share: window.shownShare(in: displayMode), level: window.level, height: 5).frame(width: 38)
      Text(verbatim: window.formattedPercent(in: displayMode)).fontWeight(.medium).foregroundStyle(Palette.ink)
        .frame(width: percent, alignment: .trailing)
    }
    .font(Typography.scaled(13, relativeTo: .footnote))
    .monospacedDigit()
    .lineLimit(1)
    .fixedSize()
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(
      Text(
        verbatim: displayMode.accessibilityLabel(
          windowName: window.limit.windowName, percent: window.shownPercent(in: displayMode))))
  }
}

/// An agent in a list (`.erow`): its mark with its color, its name with Default or Turned off, its
/// account and plan or why it cannot start, and its plan usage or Sign in at the end.
struct AgentListRow: View {
  let host: HostModel
  let agent: AgentStatus

  var body: some View {
    let off = agent.isOff
    let needsSignIn = host.requiresOfficialSignIn(agent)
    let officialDisabled = host.isOfficialDisabled(for: agent.id)
    HStack(spacing: 12) {
      Bubble(size: 30) { AgentMark(agent.id, size: 17) }
        .agentDot(host.agentColor(agent), size: 10)
        .opacity(off ? 0.45 : 1)
      VStack(alignment: .leading, spacing: 1) {
        HStack(spacing: 6) {
          Text(verbatim: agent.name)
            .font(Typography.scaled(16, .medium, relativeTo: .callout))
            .foregroundStyle(off ? Palette.faint : Palette.ink)
            .lineLimit(1)
          ForEach(Array(agent.tags.enumerated()), id: \.offset) { _, tag in KindTag(Text(tag)) }
          if !off && !needsSignIn && !officialDisabled {
            Spacer(minLength: 8)
            trail
          }
        }
        second(needsSignIn: needsSignIn, officialDisabled: officialDisabled)
          .font(Typography.scaled(13, relativeTo: .footnote))
          .lineLimit(1)
          .opacity(off ? 0.45 : 1)
      }
      if needsSignIn {
        Spacer(minLength: 8)
        Pill("Sign in", tone: .fox)
      } else {
        Spacer(minLength: 0)
      }
    }
    // `.erow`: 9 points of padding and the kit's line heights, 21 and 18.
    .padding(.vertical, 4)
    .contentShape(Rectangle())
  }

  /// "account · plan", the account giving way to keep the plan whole.
  @ViewBuilder private func second(needsSignIn: Bool, officialDisabled: Bool) -> some View {
    if needsSignIn {
      Text("Needs sign-in").foregroundStyle(Palette.att)
    } else if officialDisabled {
      let bound = host.boundProviders(for: agent.id)
      if bound.isEmpty {
        Text("No model sources").foregroundStyle(Palette.att)
      } else {
        Text(verbatim: bound.map(\.provider.name).joined(separator: " · "))
          .foregroundStyle(Palette.ink3)
      }
    } else if agent.signIn == "required", !host.boundProviders(for: agent.id).isEmpty {
      Text(verbatim: host.boundProviders(for: agent.id).map(\.provider.name).joined(separator: " · "))
        .foregroundStyle(Palette.ink3)
    } else if let account = agent.account, let email = account.email {
      HStack(spacing: 0) {
        Text(verbatim: email).truncationMode(.tail)
        if let plan = account.plan { Text(verbatim: " · \(plan)").fixedSize() }
      }
      .foregroundStyle(Palette.ink3)
    } else if let line = agent.accountLines.first ?? agent.providerLine {
      Text(verbatim: line).foregroundStyle(Palette.ink3)
    }
  }

  private var trail: some View {
    TimelineView(.periodic(from: .now, by: 60)) { context in
      if let window = host.planLimits(of: agent).tightest(now: context.date.timeIntervalSince1970 * 1000) {
        UsageColumns(window: window)
      } else if let balance = agent.balances?.first ?? agent.balance {
        Text(balance.amount, format: .currency(code: balance.currency))
          .font(Typography.scaled(13, .medium, relativeTo: .footnote))
          .foregroundStyle(Palette.ink2)
      }
    }
  }
}

extension AgentStatus {
  /// It waits for a sign-in, which is done on the computer.
  var needsSignIn: Bool { signIn == "required" && !isOff }

  /// The providers a harness that signs in to each one itself reaches: "anthropic · openai".
  var providerLine: String? {
    if let providers, !providers.isEmpty { return providers.map(\.name).joined(separator: " · ") }
    guard let modelProviders, !modelProviders.isEmpty else { return nil }
    return modelProviders.map(\.id).joined(separator: " · ")
  }
}
