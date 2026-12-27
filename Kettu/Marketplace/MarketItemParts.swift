import KettuKit
import SwiftUI

// What every item's page opens with: its icon, name and kind with the one thing to do at the end,
// a line about it, and which computers have it.

/// The head of an item's page.
struct MarketHero<Action: View>: View {
  let art: MarketTileArt
  let title: String
  let kind: String
  let publisher: String
  var verified = false
  var installs: String?
  var about: String?
  @ViewBuilder var action: Action
  @Environment(\.dynamicTypeSize) private var type

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      let layout =
        type.isAccessibilitySize
        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(spacing: 13))
      layout {
        MarketTile(art: art, size: .large)
        VStack(alignment: .leading, spacing: 3) {
          HStack(spacing: 5) {
            Text(verbatim: title).font(Typography.scaled(21, .semibold, relativeTo: .title3))
              .foregroundStyle(Palette.ink)
              .lineLimit(2).fixedSize(horizontal: false, vertical: true)
              .accessibilityAddTraits(.isHeader)
            if verified { MarketVerified(size: 15) }
          }
          line.font(Typography.scaled(14, relativeTo: .subheadline)).foregroundStyle(Palette.ink3).lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        action.fixedSize()
      }
      if let about, !about.isEmpty {
        Text(verbatim: about).font(Typography.scaled(14.5, relativeTo: .subheadline)).foregroundStyle(Palette.ink3)
          .lineSpacing(3)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
    .padding(.horizontal, 20)
    .padding(.top, 4)
    .marketEdgeRow()
  }

  private var line: Text {
    let who = publisher.isEmpty ? Text(verbatim: kind) : Text("\(kind) · by \(publisher)")
    guard let installs, !installs.isEmpty else { return who }
    return Text(verbatim: "\(String(localized: "\(kind) · by \(publisher)")) · \(installs)")
  }
}

/// The hero's button, such as Install or Update.
struct MarketHeroButton: View {
  let title: Text
  var busy = false
  var disabled = false
  var quiet = false
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      if busy { DotMatrix(phase: .chase, size: 15, tint: Palette.primaryInk).frame(minWidth: 40) } else { title }
    }
    .buttonStyle(quiet ? .secondary : .primary)
    .disabled(busy || disabled)
  }
}

/// How one computer has an item.
struct MarketPlace {
  enum State {
    case absent
    /// Installed: whether it is on, and what to say under the computer's name.
    case here(on: Bool, note: Text?)
    /// It cannot run there, and why.
    case unfit(Text)
  }

  var state = State.absent
  var busy = false
  /// Turns it on or off; nil where it has no switch.
  var set: ((Bool) -> Void)?
  /// Opens what can be done with it there.
  var open: (() -> Void)?
}

/// On your computers: each one with the item's switch, or that it is not there.
struct MarketPlacesSection: View {
  let place: (MarketplaceModel) -> MarketPlace
  @Environment(AppModel.self) private var app

  var body: some View {
    let models = app.hosts.map(MarketplaceModel.of)
    let places = models.map(place)
    if app.hosts.count > 1 || places.contains(where: { if case .absent = $0.state { false } else { true } }) {
      Section {
        ForEach(Array(zip(models, places)), id: \.0.host.id) { model, place in
          MarketPlaceRow(host: model.host, place: place)
        }
      } header: {
        Text("On your computers")
      }
    }
  }
}

private struct MarketPlaceRow: View {
  let host: HostModel
  let place: MarketPlace

  var body: some View {
    let live = host.state.isConnected
    HStack(spacing: 12) {
      if live, let open = place.open {
        Button(action: open) { name(live) }.buttonStyle(.plain)
      } else {
        name(live)
      }
      if live { trail }
    }
    .opacity(faded(live) ? 0.45 : 1)
    .accessibilityElement(children: .contain)
  }

  private func name(_ live: Bool) -> some View {
    HStack(spacing: 12) {
      HostIcon(host.info, size: 19).frame(width: 22)
      VStack(alignment: .leading, spacing: 1) {
        Text(verbatim: host.displayName).foregroundStyle(Palette.ink).lineLimit(1)
        if let note = note(live) {
          note.font(Typography.scaled(13.5, relativeTo: .footnote)).foregroundStyle(Palette.ink3).lineLimit(2)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .contentShape(Rectangle())
  }

  @ViewBuilder private var trail: some View {
    switch place.state {
    case .absent: Text("Not installed").foregroundStyle(Palette.ink3)
    case .unfit: EmptyView()
    case .here(let on, _):
      if let set = place.set {
        Toggle(host.displayName, isOn: Binding(get: { on }, set: { set($0) })).labelsHidden().toggleStyle(.soft)
          .disabled(place.busy)
      } else if place.open != nil {
        Image(icon: .chevronRight).font(Typography.icon(14)).foregroundStyle(Palette.faint)
      }
    }
  }

  private func note(_ live: Bool) -> Text? {
    guard live else { return Text("Offline") }
    switch place.state {
    case .absent: return nil
    case .unfit(let why): return why
    case .here(_, let note): return note
    }
  }

  private func faded(_ live: Bool) -> Bool {
    if case .unfit = place.state { return true }
    return !live
  }
}

/// Takes an item off a computer, once confirmed.
struct MarketRemoveRow: View {
  let title: Text
  let action: () -> Void

  var body: some View {
    Button(role: .destructive, action: action) {
      HStack(spacing: 12) {
        Image(icon: .trash).font(Typography.icon(20)).foregroundStyle(Palette.iconInk).frame(width: 22)
        title.foregroundStyle(Palette.danger)
        Spacer(minLength: 0)
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
  }
}

/// Says how the last change went, whichever computer it was made on.
struct MarketToasts: ViewModifier {
  var quiet = false
  var bottom: CGFloat = 10
  @Environment(AppModel.self) private var app

  func body(content: Content) -> some View {
    let speaking = quiet ? nil : app.hosts.lazy.map(MarketplaceModel.of).first { $0.toast != nil }
    content
      .overlay(alignment: .bottom) {
        if let model = speaking, let toast = model.toast {
          MarketToastView(toast: toast) { model.toast = nil }
            .padding(.bottom, bottom)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .id(toast.id)
        }
      }
      .animation(.snappy, value: speaking?.toast)
  }
}

extension View {
  /// Says how the Marketplace's last change went at the foot of the page, but not while a sheet is up.
  func marketToasts(quiet: Bool, bottom: CGFloat = 10) -> some View {
    modifier(MarketToasts(quiet: quiet, bottom: bottom))
  }

  /// Keeps what every computer has installed current while an item's page shows.
  func marketPlacesFollowed() -> some View { modifier(MarketPlacesFollowed()) }
}

private struct MarketPlacesFollowed: ViewModifier {
  @Environment(AppModel.self) private var app

  func body(content: Content) -> some View {
    content.task(id: app.hosts.filter { $0.state.isConnected }.map(\.id)) {
      await MarketFleet(app.hosts.filter { $0.state.isConnected }).follow()
    }
  }
}

extension MarketplaceModel {
  /// How a server stands here, for its computer's row.
  func state(of server: MarketServer) -> Text {
    if !server.on { return Text("Off") }
    switch McpLibrary.of(host).state(of: server, connection: connections[server.id]) {
    case .needsSignIn?: return Text("Needs sign-in").foregroundStyle(Palette.att)
    case .error?:
      return Text(verbatim: McpWords.state(McpLibrary.of(host).checks[server.id], spec: server.spec))
        .foregroundStyle(Palette.danger)
    default: break
    }
    if case .connected(let account?)? = connections[server.id] { return Text("Connected as \(account)") }
    return marketAgentWords(server.agents, model: self)
  }

  /// A server's row under On your computers: its switch, and its own page behind it.
  func place(_ server: MarketServer?, open: @escaping (MarketServer) -> Void) -> MarketPlace {
    guard let server else { return MarketPlace() }
    return MarketPlace(
      state: .here(on: server.on, note: state(of: server)),
      set: { on in Task { await self.changeServer(server.id) { $0.on = on } } }, open: { open(server) })
  }

  /// A skill's row: its switch, and who gets it behind it.
  func place(_ skill: MarketSkill?, open: @escaping (MarketSkill) -> Void) -> MarketPlace {
    guard let skill else { return MarketPlace() }
    return MarketPlace(
      state: .here(on: skill.on, note: skill.on ? marketAgentWords(skill.agents, model: self) : Text("Off")),
      set: { on in Task { await self.changeSkill(skill.id) { $0.on = on } } }, open: { open(skill) })
  }

  /// A plugin's row: its switch and what it is doing.
  func place(_ plugin: InstalledKettuPlugin?, open: ((InstalledKettuPlugin) -> Void)? = nil) -> MarketPlace {
    guard let plugin else { return MarketPlace() }
    return MarketPlace(
      state: .here(on: plugin.enabled, note: plugin.status.map { Text(verbatim: $0) } ?? plugin.stateText),
      busy: busy.contains(Self.pluginBusy(plugin.id)),
      set: { on in Task { await self.setPluginOn(plugin, on) } }, open: open.map { open in { open(plugin) } })
  }
}

/// A page of one computer's Marketplace, pushed from an item's page.
struct MarketPagePick: Identifiable, Hashable {
  let hostId: String
  let id: String
}
