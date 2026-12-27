import KettuKit
import SwiftUI

/// The computers this device could still connect to: the account's, and those on its own relays.
@MainActor @Observable
final class ComputerDiscovery {
  /// The account's computers, the ones added here too; nil until read.
  private(set) var account: [AccountComputer]?
  /// What the relay said, for why none shows.
  private(set) var relay: AccountHosts?
  private(set) var failed = false
  private(set) var ownRelay: OwnRelayHosts?
  private(set) var reading = false
  var pairing: AccountHost?
  var group: GroupPairingModel?
  var problem: AccountPairingAlert?

  /// The account's computers that are not on this device yet.
  var others: [AccountComputer] {
    (account ?? []).filter { if case .added = $0.state { false } else { true } }
  }

  /// Those on the owner's relays that the account does not list already.
  var onOwnRelays: [AccountHost] {
    guard case .listed(let hosts) = ownRelay else { return [] }
    let listed = Set(others.compactMap { $0.host?.relayId })
    return hosts.filter { !listed.contains($0.relayId) }
  }

  var connectable: [AccountHost] { others.compactMap(\.host) + onOwnRelays }

  func read(_ app: AppModel) async {
    reading = true
    defer { reading = false }
    async let account: Void = readAccount(app)
    async let own: Void = readOwnRelays(app)
    _ = await (account, own)
  }

  private func readAccount(_ app: AppModel) async {
    guard app.account.isSignedIn else {
      account = nil
      relay = nil
      return
    }
    failed = false
    guard let read = await app.accountComputers() else {
      if account == nil { failed = true }
      return
    }
    account = read.rows
    relay = read.relay
  }

  private func readOwnRelays(_ app: AppModel) async {
    ownRelay = app.ownRelayDiscoveries.isEmpty ? nil : await app.ownRelayHosts()
  }
}

extension View {
  /// Reads what can still be connected while the page shows, and pairs the one picked there.
  func pairsComputers(_ discovery: ComputerDiscovery) -> some View { modifier(PairsComputers(discovery: discovery)) }
}

private struct PairsComputers: ViewModifier {
  @Bindable var discovery: ComputerDiscovery
  @Environment(AppModel.self) private var app

  func body(content: Content) -> some View {
    content
      .task(id: "\(app.account.isSignedIn):\(app.account.relayOn):\(app.ownRelayDiscoveryRevision):\(app.hosts.count)")
    {
      await discovery.read(app)
      #if DEBUG
        if PairingGallery.isOn && PairingGallery.page == "connect" && discovery.group == nil {
          discovery.group = PairingGallery.group(app)
        }
      #endif
    }
      .drawer(item: $discovery.pairing) { host in
        AccountPairSheet(host: host) { failure in
          if let failure {
            discovery.problem = AccountPairingAlert(
              name: host.name, failure: failure, ownRelayOrigin: host.ownRelayOrigin)
          }
        }
      }
      .onChange(of: discovery.pairing == nil) { _, closed in if closed { reread() } }
      .sheet(item: $discovery.group, onDismiss: reread) { GroupPairSheet(model: $0) }
      .accountPairingAlert($discovery.problem) { alert in
        Task {
          await discovery.read(app)
          discovery.pairing = discovery.connectable.first {
            $0.name == alert.name && ($0.ownRelayOrigin != nil) == (alert.ownRelayOrigin != nil)
          }
        }
      }
  }

  private func reread() { Task { await discovery.read(app) } }
}

/// All, on the Computers tab: every computer with how it is reached and loaded and what runs on
/// it, what spans them, and the account's other computers to connect.
struct AllComputersSections: View {
  let discovery: ComputerDiscovery
  @Binding var asking: ComputerAsk?
  let choose: (String) -> Void
  @Environment(AppModel.self) private var app
  @State private var draggingHost: String?

  var body: some View {
    let hosts = app.hosts
    if hosts.isEmpty {
      Section { none.formBareRow() }
    } else {
      Section {
        ForEach(hosts) { host in
          Button {
            choose(host.id)
          } label: {
            ComputerOverviewRow(host: host)
          }
          .buttonStyle(.plain)
          .opacity(draggingHost == host.id ? 0.5 : 1)
          .formRowInsets(EdgeInsets(top: 13, leading: 14, bottom: 13, trailing: 12))
          .background {
            ListDragReorder(
              scope: "computers.all",
              id: host.id,
              enabled: hosts.count > 1,
              onDragging: { active in
                withAnimation(.snappy(duration: 0.2)) {
                  if active {
                    draggingHost = host.id
                  } else if draggingHost == host.id {
                    draggingHost = nil
                  }
                }
              }
            ) { source in
              withAnimation(.snappy(duration: 0.2)) {
                app.moveHost(source, to: host.id)
              }
            }
          }
          .contextMenu {
            if hosts.count > 1, let index = hosts.firstIndex(where: { $0.id == host.id }) {
              Section {
                if index > 0 {
                  Button {
                    withAnimation(.snappy) { app.moveHosts(from: IndexSet(integer: index), to: index - 1) }
                  } label: {
                    Label("Move up", image: .arrowUp)
                  }
                }
                if index < hosts.count - 1 {
                  Button {
                    withAnimation(.snappy) { app.moveHosts(from: IndexSet(integer: index), to: index + 2) }
                  } label: {
                    Label("Move down", image: .arrowDown)
                  }
                }
              }
            }
            ComputerMenu(host: host, asking: $asking)
          }
        }
      } footer: {
        if hosts.count > 1 {
          FormFootnoteMark { Text("Hold and drag to set the order they appear in.") }
        }
      }
      across(hosts)
    }
    connect
    let folded = app.otherAccountHosts.count
    if folded > 0 {
      Section {
        RouteRow(route: .otherAccountHosts) {
          Label {
            Text("^[\(folded) computer](inflect: true) of another account")
          } icon: {
            Image(icon: .users)
          }
        }
      } footer: {
        FormFootnoteMark {
          Text(
            "They belong to another Tutti account than the one signed in here. Sign in with that account to bring them back."
          )
        }
      }
    }
  }

  private var none: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("Tutti runs on your computer. Add one to see it here.")
        .font(Typography.scaled(15, relativeTo: .subheadline))
        .foregroundStyle(Palette.ink2)
      Button {
        app.open(.addComputer)
      } label: {
        Label("Add a computer", image: .plus)
      }
      .buttonStyle(.primary(.large, fill: true))
    }
    .padding(14)
    .frame(maxWidth: .infinity, alignment: .leading)
    .hairlineCard(radius: 20)
  }

  @ViewBuilder private func across(_ hosts: [HostModel]) -> some View {
    let updates = UpdatesDigest(hosts)
    Section {
      RouteRow(route: .updates) {
        LabeledContent {
          if updates.count > 0 { Pill(Text(updates.count, format: .number), tone: .blue) }
        } label: {
          TwoLineLabel(title: Text("Updates"), note: updates.summary, icon: .download)
        }
      }
      RouteRow(route: .usage(hostId: nil)) {
        // No figure: one number cannot stand for limits of separate accounts.
        TwoLineLabel(title: Text("Usage"), note: Text("Every account and its limits"), icon: .usage)
      }
      RouteRow(route: .network) {
        LabeledContent {
          let routes = hosts.count { $0.state.isConnected }
          if routes > 0 { Text("^[\(routes) route](inflect: true)") }
        } label: {
          TwoLineLabel(title: Text("Network"), note: Text("Who reaches what, and how fast"), icon: .relay)
        }
      }
    } header: {
      Text("Across all of them")
    }
  }

  /// The computers to connect; nothing while there are none, and Add a computer says why.
  @ViewBuilder private var connect: some View {
    let others = discovery.others
    if !others.isEmpty {
      Section {
        ForEach(others) { computer in
          AccountComputerRow(
            computer: computer, waiting: false, connect: { discovery.pairing = computer.host }, answer: {})
        }
        if discovery.connectable.count >= 2 { ConnectAllRow(discovery: discovery) }
      } header: {
        Text("Also on your account")
      }
    }
    let own = discovery.onOwnRelays
    if !own.isEmpty {
      Section {
        ForEach(own, id: \.relayId) { host in
          AccountComputerRow(
            computer: AccountComputer(
              id: host.relayId, name: host.name, platform: host.platform, client: nil, state: .connect(host)),
            waiting: false, connect: { discovery.pairing = host }, answer: {})
        }
        if others.isEmpty && own.count >= 2 { ConnectAllRow(discovery: discovery) }
      } header: {
        Text("On your own relay")
      }
    }
  }
}

/// Connects every computer that can connect at once, confirmed with a single code.
struct ConnectAllRow: View {
  let discovery: ComputerDiscovery
  @Environment(AppModel.self) private var app

  var body: some View {
    Button {
      discovery.group = GroupPairingModel(hosts: discovery.connectable, app: app)
    } label: {
      Label("Connect all \(discovery.connectable.count) with one code", image: .link)
    }
    .labelStyle(TintedLabelStyle())
    .fontWeight(.medium)
  }
}

/// A computer among the others: its name and route, its load, and how many sessions wait and run.
private struct ComputerOverviewRow: View {
  let host: HostModel
  @Environment(AppModel.self) private var app

  var body: some View {
    let away = host.isAway || host.wasRemoved
    HStack(spacing: 13) {
      HostIcon(host.info, size: 26).frame(width: 24).foregroundStyle(Palette.ink).opacity(away ? 0.45 : 1)
      VStack(alignment: .leading, spacing: 0) {
        Text(verbatim: host.displayName)
          .font(Typography.scaled(16.5, .semibold, relativeTo: .callout))
          .foregroundStyle(Palette.ink)
          .opacity(away ? 0.45 : 1)
          .lineLimit(1)
        HStack(spacing: 6) {
          ConnectionMark(signal: host.signal, size: 7)
          Text(verbatim: route).lineLimit(1)
        }
        .font(Typography.scaled(13.5, relativeTo: .footnote))
        .foregroundStyle(Palette.ink3)
        if let load = host.load.shownLive?.load {
          ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) {
              meter(Text("CPU"), load.cpu.percent, .ok)
              meter(
                Text(LocalizedStringResource("Computer memory", defaultValue: "Memory")), load.memory.percent,
                load.memory.level)
            }
            meter(Text("CPU"), load.cpu.percent, .ok)
          }
          .padding(.top, 7)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
      if !away { counts }
      Image(icon: .chevronRight).font(Typography.icon(14, .semibold)).foregroundStyle(Palette.faint)
    }
    .contentShape(Rectangle())
    .followsLoad(host)
    .accessibilityElement(children: .combine)
  }

  private var route: String {
    if host.wasRemoved { return String(localized: "Removed this \(UIDevice.current.model)") }
    if host.isAway { return host.offlineWords }
    return host.signal == .online ? host.reachName(app) ?? String(localized: "Online") : host.reachSentence(app)
  }

  private func meter(_ name: Text, _ percent: Double, _ level: LoadLevel) -> some View {
    HStack(spacing: 6) {
      name
      LimitBar(share: percent / 100, fill: level.fill(Palette.limitOk), height: 5).frame(width: 30)
      Text(verbatim: LoadText.percent(percent)).monospacedDigit()
    }
    .font(Typography.scaled(12.5, relativeTo: .caption))
    .foregroundStyle(Palette.ink3)
    .fixedSize()
  }

  private var counts: some View {
    let counts = host.homeCounts
    return VStack(alignment: .trailing, spacing: 5) {
      if counts.needs > 0 {
        HStack(spacing: 6) {
          WaitDot(size: 8, still: true)
          Text(counts.needs, format: .number)
        }
        .foregroundStyle(Palette.att)
        .accessibilityLabel(Text("\(counts.needs) needs you"))
      }
      if counts.running > 0 {
        HStack(spacing: 6) {
          DotMatrix(size: 11).foregroundStyle(Palette.fox)
          Text(counts.running, format: .number)
        }
        .foregroundStyle(Palette.ink2)
        .accessibilityLabel(Text("\(counts.running) running"))
      }
    }
    .font(Typography.scaled(13.5, relativeTo: .footnote))
    .monospacedDigit()
  }
}
