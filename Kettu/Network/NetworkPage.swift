import KettuKit
import SwiftUI

/// How this device reaches every computer: a live picture of the routes, then each computer with
/// the ways it is reached in order, and the relays.
struct NetworkPage: View {
  @Environment(AppModel.self) private var app
  @State private var timing = RouteTiming()

  private var model: String { UIDevice.current.model }

  var body: some View {
    let hosts = app.hosts
    Form {
      if hosts.isEmpty {
        Section {
          Text("Add a computer to see how this \(model) reaches it.").foregroundStyle(Palette.ink3)
        }
      } else {
        Section {
          VStack(alignment: .leading, spacing: 10) {
            NetworkMap(hosts: hosts.filter { !$0.isAway && !$0.wasRemoved }, timing: timing)
              .hairlineCard(radius: 20)
            NetworkLegend()
          }
          .formBareRow()
        }
        Section {
          ForEach(hosts) { host in
            NavigationLink(value: AppRoute.manage(host.id, .connection)) {
              LabeledContent {
                if host.isAway || host.wasRemoved {
                  Text("Offline")
                } else if let time = timing.text(host, app) {
                  Text(verbatim: time).monospacedDigit()
                }
              } label: {
                Label {
                  VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: host.displayName).lineLimit(1)
                    Text(verbatim: host.routesInOrder(app)).font(Typography.facts).foregroundStyle(Palette.ink3)
                      .lineLimit(2)
                  }
                } icon: {
                  HostIcon(host.info, size: 20)
                }
              }
            }
          }
        } header: {
          Text("This \(model) reaches")
        }
      }
      Section {
        NavigationLink(value: AppRoute.you(.connection)) {
          LabeledContent {
            if let relays { relays }
          } label: {
            Label("Relays", image: .relay)
          }
        }
      }
    }
    .formPage(Text("Network"), subtitle: subtitle)
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) {
        Button {
          Task { await timing.measure(hosts) }
        } label: {
          if timing.measuring {
            DotMatrix(phase: .fetch, size: 15, tint: Palette.ink)
          } else {
            Image(icon: .refresh)
          }
        }
        .disabled(timing.measuring || hosts.isEmpty)
        .accessibilityLabel("Measure again")
      }
    }
    .task(id: hosts.filter(\.state.isConnected).map(\.id)) {
      for host in hosts where host.isMine { host.admin.start() }
      await timing.measure(hosts)
    }
  }

  /// "Live · 3 devices, 3 computers"; the devices once a computer said who is paired with it.
  private var subtitle: Text {
    let computers = Inflected.text("^[\(app.hosts.count) computer](inflect: true)")
    let devices = Set(app.hosts.flatMap { $0.adminIfCreated?.remote?.devices.map(\.id) ?? [] }).count
    guard devices > 0 else { return Text("Live · \(computers)") }
    return Text("Live · \(Inflected.text("^[\(devices) device](inflect: true)")), \(computers)")
  }

  /// "Official, 1 of your own"; nil when no relay is in use.
  private var relays: Text? {
    let official = app.account.isSignedIn && app.account.relayOn
    let own = Set(app.hosts.flatMap { $0.ownRelayEndpoints.map(\.url) }).count
    return switch (official, own) {
    case (true, 0): Text("Official")
    case (true, _): Text("Official, \(own) of your own")
    case (false, 0): Text("Off")
    case (false, _): Text("\(own) of your own")
    }
  }
}

/// How long each computer takes to answer this device, measured when the page opens and on asking.
@MainActor @Observable
final class RouteTiming {
  private(set) var measuring = false
  private var times: [String: Int] = [:]

  /// The best of three small requests to each connected computer.
  func measure(_ hosts: [HostModel]) async {
    guard !measuring else { return }
    measuring = true
    defer { measuring = false }
    await withTaskGroup(of: (String, Int?).self) { group in
      for host in hosts where host.state.isConnected {
        let client = host.client
        let id = host.id
        group.addTask {
          var best: Int?
          for _ in 0..<3 {
            let clock = ContinuousClock()
            let start = clock.now
            guard (try? await client.hostDetails()) != nil else { break }
            let took = clock.now - start
            let ms = max(1, Int(took.components.seconds * 1000 + took.components.attoseconds / 1_000_000_000_000_000))
            best = min(best ?? ms, ms)
          }
          return (id, best)
        }
      }
      for await (id, ms) in group { if let ms { times[id] = ms } }
    }
  }

  /// The time to the computer itself, else to the relay in between.
  func text(_ host: HostModel, _ app: AppModel) -> String? {
    guard host.state.isConnected else { return nil }
    if let ms = times[host.id] { return String(localized: "\(String(ms)) ms") }
    return host.reachRoundTrip(app)
  }
}

extension HostModel {
  /// "Local network, then Tokyo relay", in the order they are tried; for a computer that is off,
  /// when it was last here.
  func routesInOrder(_ app: AppModel) -> String {
    if wasRemoved { return String(localized: "Removed this \(UIDevice.current.model)") }
    if isAway { return lastSeen.map { String(localized: "Last here \($0)") } ?? String(localized: "Never connected") }
    var names: [String] = []
    if case .direct = activeRouteInfo.kind { names.append(String(localized: "Local network")) }
    names += relayStops(app).map(\.name)
    guard let first = names.first else { return reachSentence(app) }
    guard names.count > 1 else { return first }
    return String(localized: "\(first), then \(names.dropFirst().formatted(.list(type: .and)))")
  }

  /// The relays that lead to this computer: the one in use first, then those standing by.
  func relayStops(_ app: AppModel) -> [RelayStop] {
    let main = app.account.services.relay
    let regions = app.account.regionStatus
    var stops: [RelayStop] = []
    switch activeRouteInfo.kind {
    case .officialRelay(let origin, let region, let names), .communityRelay(let origin, let region, let names):
      let label = regions.regionLabel(origin, main: main, fallbackRegion: region, fallbackNames: names)
      let community = if case .communityRelay = activeRouteInfo.kind { true } else { false }
      stops.append(
        RelayStop(
          id: community ? "community" : "official",
          name: label.map { String(localized: "\($0) relay") } ?? String(localized: "Official relay"),
          kind: community ? String(localized: "Community") : String(localized: "Official"),
          time: regions.roundTrip(origin), own: false, used: true))
    case .ownRelay(let origin, let label, _):
      stops.append(
        RelayStop(
          id: "own:\(origin)", name: label, kind: String(localized: "Your own"), time: regions.ownRoundTrip(origin),
          own: true, used: true))
    case .mainRelay(let origin):
      stops.append(
        RelayStop(
          id: "official", name: String(localized: "Main relay"), kind: String(localized: "Official"),
          time: regions.roundTrip(origin), own: false, used: true))
    case .direct, .disconnected: break
    }
    for slot in relayChain.slots {
      let stop =
        switch slot.kind {
        case .official:
          RelayStop(
            id: "official", name: String(localized: "Official relay"), kind: String(localized: "Official"),
            time: slot.rtt.map { String(localized: "\(String($0)) ms") }, own: false, used: false)
        case .community:
          RelayStop(
            id: "community", name: String(localized: "Community pool"), kind: String(localized: "Community"),
            time: slot.rtt.map { String(localized: "\(String($0)) ms") }, own: false, used: false)
        case .own:
          RelayStop(
            id: "own:\(slot.origin ?? slot.slot)",
            name: slot.ownLabel ?? slot.origin.map(OwnRelay.name) ?? String(localized: "Own relay"),
            kind: String(localized: "Your own"),
            time: slot.origin.flatMap(regions.ownRoundTrip) ?? slot.rtt.map { String(localized: "\(String($0)) ms") },
            own: true, used: false)
        }
      if !stops.contains(where: { $0.id == stop.id }) { stops.append(stop) }
    }
    return stops
  }
}

/// A relay on the way to a computer.
struct RelayStop: Identifiable, Hashable {
  let id: String
  let name: String
  let kind: String
  let time: String?
  let own: Bool
  let used: Bool

  /// "Official · 48 ms".
  var note: String { [kind, time].compactMap(\.self).joined(separator: " · ") }
}

// MARK: - The picture

/// What the lines' colors mean.
private struct NetworkLegend: View {
  var body: some View {
    HStack(spacing: 14) {
      mark(NetworkMap.direct, Text("Direct"))
      mark(Palette.control, Text("Relay"))
      mark(Palette.faint, Text("Standing by"))
    }
    .font(Typography.scaled(13, relativeTo: .footnote))
    .foregroundStyle(Palette.ink3)
    .padding(.horizontal, 16)
    .accessibilityHidden(true)
  }

  private func mark(_ color: Color, _ name: Text) -> some View {
    HStack(spacing: 6) {
      Circle().fill(color).frame(width: 8, height: 8)
      name.lineLimit(1)
    }
  }
}

/// This device at the bottom, the computers above it, the relays over them, and the lines
/// between: green for a direct route, blue through a relay, dotted for a relay standing by.
private struct NetworkMap: View {
  static let direct = Color(light: 0x22A06B, dark: 0x3DBB85)

  let hosts: [HostModel]
  let timing: RouteTiming
  @Environment(AppModel.self) private var app
  @ScaledMetric(relativeTo: .caption) private var boxHeight: CGFloat = 52
  @State private var width: CGFloat = 370

  private struct Line: Identifiable {
    let id: String
    let from: CGPoint
    let to: CGPoint
    let color: Color
    var dash: [CGFloat] = []
    var label: String?
    /// How far along the line its label sits.
    var at: CGFloat = 0.5
  }

  var body: some View {
    let plan = plan()
    ZStack(alignment: .topLeading) {
      ForEach(plan.lines) { line in
        Self.curve(line.from, line.to)
          .stroke(
            line.color,
            style: StrokeStyle(lineWidth: line.color == Self.direct ? 2.6 : 2, lineCap: .round, dash: line.dash))
      }
      ForEach(plan.lines.filter { $0.label != nil }) { line in
        label(line)
      }
      ForEach(plan.relays) { box(relay: $0.stop).frame(width: $0.width).position($0.center) }
      ForEach(plan.computers) { box(host: $0.host).frame(width: $0.width).position($0.center) }
      device.frame(width: plan.deviceWidth).position(plan.device)
    }
    .frame(height: plan.height)
    .frame(maxWidth: .infinity)
    .onGeometryChange(for: CGFloat.self) {
      $0.size.width
    } action: {
      width = $0
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(
      Text(verbatim: hosts.map { "\($0.displayName): \($0.routesInOrder(app))" }.formatted(.list(type: .and))))
  }

  // MARK: Where everything sits

  private struct RelayBox: Identifiable {
    let stop: RelayStop
    let center: CGPoint
    let width: CGFloat
    var id: String { stop.id }
  }

  private struct ComputerBox: Identifiable {
    let host: HostModel
    let center: CGPoint
    let width: CGFloat
    var id: String { host.id }
  }

  private struct Plan {
    var relays: [RelayBox] = []
    var computers: [ComputerBox] = []
    var lines: [Line] = []
    var device = CGPoint.zero
    var deviceWidth: CGFloat = 0
    var height: CGFloat = 0
  }

  private func plan() -> Plan {
    var plan = Plan()
    let edge: CGFloat = 12
    let columns = min(width >= 600 ? 4 : 2, max(2, hosts.count))
    let box = min(168, (width - edge * 2 - CGFloat(columns - 1) * 34) / CGFloat(columns))

    // The relays in use, then those standing by, two at most.
    let stops = hosts.map { ($0, $0.relayStops(app)) }
    var relays: [RelayStop] = []
    for stop in stops.flatMap(\.1).sorted(by: { $0.used && !$1.used })
    where !relays.contains(where: { $0.id == stop.id }) {
      relays.append(stop)
    }
    relays = Array(relays.prefix(2))
    var top: CGFloat = 24
    for (index, stop) in relays.enumerated() {
      let x = relays.count == 1 ? width / 2 : width * (index == 0 ? 0.27 : 0.73)
      plan.relays.append(
        RelayBox(stop: stop, center: CGPoint(x: x, y: top + boxHeight / 2), width: min(168, width / 2 - 18)))
    }
    if !relays.isEmpty { top += boxHeight + 114 }

    let rows = max(1, (hosts.count + columns - 1) / columns)
    for (index, host) in hosts.enumerated() {
      let row = index / columns
      let inRow = min(columns, hosts.count - row * columns)
      let column = index % columns
      // A computer alone in its row keeps to the side, so a relay's line passes it.
      let slots = max(2, inRow)
      let x = slots == 1 ? width / 2 : edge + box / 2 + CGFloat(column) * (width - edge * 2 - box) / CGFloat(slots - 1)
      plan.computers.append(
        ComputerBox(
          host: host, center: CGPoint(x: x, y: top + boxHeight / 2 + CGFloat(row) * (boxHeight + 34)), width: box))
    }
    let bottom = hosts.isEmpty ? top - 40 : top + CGFloat(rows) * boxHeight + CGFloat(rows - 1) * 34
    plan.deviceWidth = min(190, width - 60)
    plan.device = CGPoint(x: width / 2, y: bottom + 66 + boxHeight / 2)
    plan.height = plan.device.y + boxHeight / 2 + 22

    let up = CGPoint(x: plan.device.x, y: plan.device.y - boxHeight / 2)
    for item in plan.relays {
      let foot = CGPoint(x: item.center.x, y: item.center.y + boxHeight / 2)
      if item.stop.used {
        plan.lines.append(
          Line(
            id: "me>\(item.id)", from: up, to: foot, color: Palette.control, label: item.stop.time, at: 0.78))
      }
      for computer in plan.computers {
        guard let stop = stops.first(where: { $0.0.id == computer.id })?.1.first(where: { $0.id == item.id })
        else { continue }
        let head = CGPoint(x: computer.center.x, y: computer.center.y - boxHeight / 2)
        plan.lines.append(
          Line(
            id: "\(item.id)>\(computer.id)", from: foot, to: head, color: stop.used ? Palette.control : Palette.faint,
            dash: stop.used ? [] : [1, 6]))
      }
    }
    for computer in plan.computers {
      guard case .direct = computer.host.activeRouteInfo.kind else { continue }
      let foot = CGPoint(x: computer.center.x, y: computer.center.y + boxHeight / 2)
      plan.lines.append(
        Line(
          id: "me>\(computer.id)", from: up, to: foot, color: Self.direct, label: timing.text(computer.host, app),
          at: 0.62))
    }
    return plan
  }

  /// Leaves one box straight up or down and arrives at the other the same way.
  private static func curve(_ from: CGPoint, _ to: CGPoint) -> Path {
    let bend = (to.y - from.y) * 0.55
    return Path { path in
      path.move(to: from)
      path.addCurve(
        to: to, control1: CGPoint(x: from.x, y: from.y + bend), control2: CGPoint(x: to.x, y: to.y - bend))
    }
  }

  private static func point(_ line: Line) -> CGPoint {
    let bend = (line.to.y - line.from.y) * 0.55
    let a = line.from
    let b = CGPoint(x: line.from.x, y: line.from.y + bend)
    let c = CGPoint(x: line.to.x, y: line.to.y - bend)
    let d = line.to
    let t = line.at
    let u = 1 - t
    let x = u * u * u * a.x + 3 * u * u * t * b.x + 3 * u * t * t * c.x + t * t * t * d.x
    let y = u * u * u * a.y + 3 * u * u * t * b.y + 3 * u * t * t * c.y + t * t * t * d.y
    return CGPoint(x: x, y: y)
  }

  // MARK: Boxes

  private func label(_ line: Line) -> some View {
    Text(verbatim: line.label ?? "")
      .font(Typography.scaled(12.5, .semibold, relativeTo: .caption))
      .monospacedDigit()
      .foregroundStyle(line.color == Self.direct ? Palette.success : Palette.primaryInk)
      .padding(.horizontal, 7)
      .padding(.vertical, 1)
      .background(Palette.card, in: Capsule())
      .overlay { Capsule().strokeBorder(Palette.line, lineWidth: 0.5) }
      .fixedSize()
      .position(Self.point(line))
  }

  private func box(relay: RelayStop) -> some View {
    NetworkBox(name: relay.name, note: relay.note) {
      Image(icon: relay.own ? .server : .cloud).font(Typography.icon(17)).foregroundStyle(Palette.primaryInk)
    }
  }

  private func box(host: HostModel) -> some View {
    NetworkBox(
      name: host.displayName,
      note: host.adminIfCreated?.details.map { SystemText.split($0.system).system } ?? host.info.system ?? ""
    ) {
      HostIcon(host.info, size: 17)
    }
  }

  private var device: some View {
    let pad = UIDevice.current.userInterfaceIdiom == .pad
    return NetworkBox(
      name: app.deviceName, note: String(localized: "This \(UIDevice.current.model)"), mine: true
    ) {
      Image(icon: pad ? .tablet : .phone).font(Typography.icon(18)).foregroundStyle(Palette.primaryInk)
    }
  }
}

/// One end of a route on the picture: an icon, a name and what it is.
private struct NetworkBox<Icon: View>: View {
  let name: String
  let note: String
  var mine = false
  @ViewBuilder let icon: Icon
  @ScaledMetric(relativeTo: .caption) private var height: CGFloat = 52

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
    HStack(spacing: 9) {
      icon
      VStack(alignment: .leading, spacing: 0) {
        Text(verbatim: name).font(Typography.scaled(13.5, .semibold, relativeTo: .caption)).foregroundStyle(Palette.ink)
        if !note.isEmpty {
          Text(verbatim: note).font(Typography.scaled(12, relativeTo: .caption2)).foregroundStyle(Palette.ink3)
        }
      }
      .lineLimit(1)
      Spacer(minLength: 0)
    }
    .padding(.horizontal, 11)
    .frame(height: height)
    .raised(.card, in: shape)
    .overlay { if mine { shape.strokeBorder(Palette.control, lineWidth: 1.5) } }
  }
}
