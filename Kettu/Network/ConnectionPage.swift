import KettuKit
import SwiftUI

/// How this device reaches one computer: the route in use and those behind it, which relay it
/// should prefer, and what the computer calls this device and tells it about.
struct ConnectionPage: View {
  let host: HostModel
  @Environment(AppModel.self) private var app

  private var model: String { UIDevice.current.model }
  private var enabled: Bool { !host.isAway && !host.wasRemoved }

  var body: some View {
    Form {
      if host.remote != nil || host.ownRelayName != nil {
        route
        if host.hasMultipleRelays { preference }
      }
      if host.remote != nil { thisDevice }
    }
    .formPage(Text("Connection"), computer: host)
  }

  // MARK: The route

  private var route: some View {
    let active = host.activeRouteInfo
    let chain = host.relayChain
    return Section {
      if active.isFailover, let primary = active.primarySlot {
        Banner(tone: .warn, icon: .alert) {
          Text(
            "Running on backup route because #1 \(name(primary)) is unavailable. Automatically returns after 60s once recovered."
          )
        }
        .formBareRow()
      }
      LabeledContent {
        HStack(spacing: 6) {
          ConnectionMark(signal: host.signal, size: 7)
          Text(verbatim: host.isAway ? host.offlineWords : host.reachName(app) ?? host.statusLabel).lineLimit(1)
        }
      } label: {
        Text("Now")
      }
      if let time = host.reachRoundTrip(app) {
        LabeledContent {
          Text(verbatim: time).monospacedDigit()
        } label: {
          Text("To the relay and back")
        }
      }
      if !chain.slots.isEmpty {
        fact(
          chain.mode == .priority ? Text("Relays, in order") : Text("Relays"),
          chain.slots.map(name).joined(separator: chain.mode == .priority ? " → " : " · "))
      }
      fact(Text("Screen goes over"), screenPath)
      if let address = directAddress {
        LabeledContent {
          Text(verbatim: "\(address.host):\(address.port)")
            .font(Typography.mono(13.5, relativeTo: .subheadline))
            .lineLimit(1)
            .textSelection(.enabled)
        } label: {
          Text("Direct address")
        }
      }
      if host.ownRelayName != nil && !host.usesKettuRelay {
        LabeledContent {
          Text("Not needed")
        } label: {
          Text("Tutti account")
        }
      }
    } footer: {
      FormFootnoteMark {
        Text("On the local network this \(model) switches to a direct connection by itself.")
      }
    }
  }

  private func fact(_ title: Text, _ value: String) -> some View {
    LabeledContent {
      Text(verbatim: value).multilineTextAlignment(.trailing).lineLimit(3)
    } label: {
      title
    }
  }

  private func name(_ slot: RelayUIModel.HostChainSlot) -> String {
    switch slot.kind {
    case .official: String(localized: "Official relay")
    case .community: String(localized: "Community pool")
    case .own: slot.ownLabel ?? slot.origin.map(OwnRelay.name) ?? String(localized: "Own relay")
    }
  }

  /// The computer's picture never goes through the community pool.
  private var screenPath: String {
    let steps = [String(localized: "Local network"), String(localized: "Peer to peer")]
    return (steps + host.remoteDesktopRelayChain.map(name)).joined(separator: " → ")
  }

  private var directAddress: DirectAddress? {
    if case .direct(let address)? = host.reach { return address }
    return host.directAddresses.first
  }

  // MARK: The preferred relay

  private struct Preference: Identifiable {
    let preference: RelayRoutePreference
    let title: Text
    var note: Text?
    var id: String { "\(preference)" }
  }

  private var preference: some View {
    let current = chosen
    return Section {
      ForEach(preferences) { item in
        ChoiceRow(title: item.title, note: item.note, on: current == item.preference) {
          host.setRelayRoutePreference(item.preference)
        }
      }
    } header: {
      Text("Relay for this \(model)")
    } footer: {
      FormFootnoteMark {
        Text("The local network always comes first. When the relay chosen here is down, the next one takes over.")
      }
    }
  }

  private var preferences: [Preference] {
    var items = [
      Preference(
        preference: .follow, title: Text("As \(host.displayName) sets it"), note: Text("Its relays, in its order")),
      Preference(
        preference: .auto, title: Text("The fastest"), note: Text("Measured from this \(model)")),
    ]
    let kinds = host.relayChain.slots.map(\.kind)
    if kinds.contains(.official) || (kinds.isEmpty && host.usesKettuRelay) {
      items.append(Preference(preference: .preferOfficial, title: Text("Official relay")))
    }
    if kinds.contains(.community) || (kinds.isEmpty && host.usesKettuRelay) {
      items.append(Preference(preference: .preferCommunity, title: Text("Community pool")))
    }
    for relay in host.ownRelayEndpoints {
      items.append(
        Preference(
          preference: .preferOwn(origin: relay.url), title: Text(verbatim: relay.name ?? OwnRelay.name(relay.url)),
          note: Text("Your own")))
    }
    return items
  }

  /// The choice in today's terms: an older one names a kind of relay without saying which.
  private var chosen: RelayRoutePreference? {
    switch host.relayRoutePreference {
    case .own: host.ownRelayEndpoints.first.map { .preferOwn(origin: $0.url) }
    case .official: host.relayChain.slots.contains { $0.kind == .official } ? .preferOfficial : .preferCommunity
    default: host.relayRoutePreference
    }
  }

  // MARK: This device there

  private var thisDevice: some View {
    Section {
      NavigationLink {
        DeviceNameView(host: host)
      } label: {
        LabeledContent {
          if let name = host.deviceName { Text(verbatim: name).lineLimit(1) }
        } label: {
          Label("Name", image: UIDevice.current.userInterfaceIdiom == .pad ? .tablet : .phone)
        }
      }
      NavigationLink(value: AppRoute.manage(host.id, .notifications)) {
        LabeledContent {
          if let notifications { notifications }
        } label: {
          Label("Notifications", image: .bell)
        }
      }
    } header: {
      Text("This \(model) on \(host.displayName)")
    } footer: {
      FormFootnoteMark {
        if !enabled { Text("Both are kept on \(host.displayName), so they come back when it does.") }
      }
    }
    .disabled(!enabled)
  }

  /// "All on" when every kind the host sends is on, else how many.
  private var notifications: Text? {
    NotificationsModel.shared.states[host.id].map { state in
      let kinds = NotificationKind.offered(state.choices)
      let on = kinds.count { $0.isOn(in: state.choices) }
      return on == kinds.count ? Text("All on") : on == 0 ? Text("Off") : Text("\(on) of \(kinds.count)")
    }
  }
}
