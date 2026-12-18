import KettuKit
import SwiftUI

/// Session info's MCP servers: the library servers the session's agent was handed, each with its
/// state, tools and what it takes per turn, the project's own with their held tool changes, then
/// what changed in the library since the agent attached, with Use now. Hidden while there is
/// nothing to show, and on hosts that do not list a session's servers.
struct SessionMcpSection: View {
  let session: SessionModel
  /// Closes Session info, for what opens elsewhere.
  let leave: () -> Void
  @Environment(AppModel.self) private var app
  @State private var servers: [SessionMcpServer]?
  /// How each library server signs in, by id: `device` finishes on this phone.
  @State private var flows: [String: String] = [:]
  @State private var kept: [String: MarketServer] = [:]
  @State private var applying = false
  @State private var failure: String?
  @State private var reviewing: SessionMcpServer?
  @State private var signingIn: MarketServer?

  private var host: HostModel { session.host }
  private var changed: [String] { session.session?.mcpChanged ?? [] }
  private var idle: Bool { !(session.session?.status.isRunning ?? false) }

  var body: some View {
    // A stack, not a Group: an empty Group has no view to run the tasks below, so nothing would
    // ever read the servers of a session whose library has not changed.
    VStack(spacing: 0) {
      if !changed.isEmpty || !(servers ?? []).isEmpty {
        ContextSection(
          icon: AnyView(Image(icon: .mcp)),
          title: Text(
            "\(Text("MCP servers")) \(Text(verbatim: servers.map { String($0.count) } ?? "").fontWeight(.regular).foregroundStyle(Palette.ink3))"
          ),
          trail: AnyView(
            Button {
              leave()
              app.open(.marketplace(hostId: host.id, tab: .mcp))
            } label: {
              Text("Manage").font(.footnote.weight(.medium)).foregroundStyle(Palette.primaryInk)
            }
            .buttonStyle(.plain))
        ) {
          VStack(spacing: 0) {
            ForEach(Array((servers ?? []).enumerated()), id: \.element.id) { index, server in
              SessionMcpRow(
                server: server, computer: host.displayName, signsInHere: flows[server.serverId] == "device",
                first: index == 0, connected: host.state.isConnected
              ) { action in
                act(server, action)
              }
            }
          }
          if !changed.isEmpty { useNow }
          if let failure {
            Text(verbatim: failure)
              .font(.footnote)
              .foregroundStyle(Palette.danger)
              .fixedSize(horizontal: false, vertical: true)
              .padding(.top, 8)
          }
        }
      }
    }
    .task(id: host.state.isConnected) { await read() }
    .task { await follow() }
    .onChange(of: changed) { Task { await readServers() } }
    // After Use now the agent attaches again at the next message, with the library as it is now.
    .onChange(of: idle) { Task { await readServers() } }
    .sheet(item: $reviewing) { server in
      McpToolReviewSheet(host: host, serverId: server.serverId, title: server.title, changes: server.changes)
    }
    .sheet(item: $signingIn) { server in
      SessionMcpSignIn(host: host, server: server)
    }
  }

  /// The library changed since the agent attached: which servers, and Use now once the turn ends.
  private var useNow: some View {
    HStack(spacing: 9) {
      Image(icon: .info).font(Typography.icon(16))
      VStack(alignment: .leading, spacing: 2) {
        Text("\(changed.count) \(changed.formatted(.list(type: .and))) added or changed since this session started.")
          .fixedSize(horizontal: false, vertical: true)
        if !idle {
          Text("Available once the turn ends").font(.footnote).foregroundStyle(Palette.primaryInk.opacity(0.8))
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      Button {
        Task { await apply() }
      } label: {
        if applying {
          ProgressView().controlSize(.small)
        } else {
          Text("Use now").foregroundStyle(Palette.primaryInk)
        }
      }
      .buttonStyle(KettuButtonStyle(kind: .secondary, size: .small))
      .tint(Palette.primaryInk)
      .foregroundStyle(Palette.primaryInk)
      .disabled(applying || !idle || !host.state.isConnected)
    }
    .font(Typography.scaled(13.5, relativeTo: .subheadline))
    .foregroundStyle(Palette.primaryInk)
    .padding(EdgeInsets(top: 9, leading: 12, bottom: 9, trailing: 9))
    .background(Palette.primaryBg, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    .padding(.top, 8)
  }

  private func read() async {
    guard host.state.isConnected else { return }
    async let list: Void = readServers()
    async let library: Void = readLibrary()
    _ = await (list, library)
  }

  private func readServers() async {
    servers = (try? await host.client.sessionMcpServers(session.id)) ?? servers ?? []
  }

  /// The library's servers, for how each signs in: GitHub's code finishes on the phone, a browser
  /// sign-in only on the computer.
  private func readLibrary() async {
    guard let library = try? await host.client.marketplace() else { return }
    kept = Dictionary(library.mcp.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    flows = kept.compactMapValues(\.spec.oauthFlow)
  }

  /// A server's tools or sign-in changed elsewhere: the list is read again.
  private func follow() async {
    for await event in host.events() {
      let type = event["type"]?.stringValue
      if McpToolsChange(event: event) != nil || type == "market.connectionChanged" {
        await readServers()
      }
    }
  }

  private func act(_ server: SessionMcpServer, _ action: SessionMcpRow.Action) {
    switch action {
    case .review: reviewing = server
    case .signIn: signingIn = kept[server.serverId]
    case .open:
      leave()
      app.open(.mcpServer(hostId: host.id, serverId: server.serverId))
    case .reconnect, .turnOff, .turnOn:
      let call: SessionMcpAction = action == .reconnect ? .reconnect : action == .turnOff ? .off : .on
      Task {
        do {
          try await host.client.sessionMcpServer(session.id, serverId: server.serverId, action: call)
          failure = nil
        } catch {
          failure = "\(server.name): \(host.words(for: error) ?? error.localizedDescription)"
        }
        await readServers()
      }
    }
  }

  private func apply() async {
    applying = true
    defer { applying = false }
    do {
      try await host.client.applyMcp(session.id)
      failure = nil
    } catch {
      failure = String(
        localized: "Could not use the servers now: \(host.words(for: error) ?? error.localizedDescription)")
    }
  }
}

/// One of the session's servers (`.msrv`): its tile, its name with This project's, its state,
/// tools and tokens per turn, and what it needs at the end: Turn on, Review, Sign in or a menu.
private struct SessionMcpRow: View {
  enum Action { case review, signIn, open, reconnect, turnOff, turnOn }

  let server: SessionMcpServer
  let computer: String
  /// It signs in with a code, which finishes on this phone.
  let signsInHere: Bool
  let first: Bool
  let connected: Bool
  let act: (Action) -> Void

  var body: some View {
    HStack(spacing: 10) {
      HStack(spacing: 10) {
        McpServerTile(server: server)
        VStack(alignment: .leading, spacing: 1) {
          HStack(spacing: 6) {
            // The name the agent sees, as the desktop shows it; the title is only its label.
            Text(verbatim: server.name)
              .font(Typography.scaled(15, .medium, relativeTo: .subheadline))
              .foregroundStyle(Palette.ink)
              .lineLimit(1)
            if server.project {
              Text("This project’s")
                .font(Typography.scaled(11, .medium, relativeTo: .caption2))
                .foregroundStyle(Palette.ink3)
                .padding(.horizontal, 5)
                .frame(minHeight: 18)
                .overlay(
                  RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(Palette.lineStrong, lineWidth: 0.5)
                )
                .fixedSize()
            }
          }
          facts
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      .opacity(server.off ? 0.45 : 1)
      trail.disabled(!connected)
    }
    .frame(minHeight: 48)
    .overlay(alignment: .top) {
      if !first { Rectangle().fill(Palette.line).frame(height: 0.5) }
    }
    .accessibilityElement(children: .contain)
  }

  /// The line under the name: Off for this session, the held changes, or the state with the tools
  /// and what they take per turn.
  @ViewBuilder private var facts: some View {
    if server.off {
      Text("Off for this session").font(Typography.scaled(12.5, relativeTo: .caption)).foregroundStyle(Palette.ink3)
    } else if let held = server.heldChanges {
      Text("\(held.count) tools changed, held back")
        .font(Typography.scaled(11.5, .medium, relativeTo: .caption))
        .foregroundStyle(Palette.warning)
        .lineLimit(1)
        .padding(.horizontal, 7)
        .frame(minHeight: 18)
        .background(Palette.warningTint, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    } else {
      HStack(spacing: 5) {
        if let state {
          Circle().fill(state.dot).frame(width: 7, height: 7)
          Text(verbatim: state.text).foregroundStyle(state.ink).layoutPriority(1)
        }
        Text(verbatim: rest).foregroundStyle(Palette.ink3)
      }
      .font(Typography.scaled(12.5, relativeTo: .caption))
      .lineLimit(1)
    }
  }

  /// The state in a few words, the reason itself for one that failed.
  private var state: (text: String, ink: Color, dot: Color)? {
    switch server.state {
    case .running: (String(localized: "Connected"), Palette.success, Palette.ok)
    case .idle: (String(localized: "Idle"), Palette.ink3, Palette.faint)
    case .starting: (String(localized: "Starting…"), Palette.primaryInk, Palette.control)
    case .needsSignIn: (String(localized: "Needs sign-in"), Palette.warning, Palette.limitWarn)
    case .byAgent: (String(localized: "Run by the agent"), Palette.ink3, Palette.faint)
    case .error(let reason): (reason, Palette.danger, Palette.limitBad)
    case .other: nil
    }
  }

  /// "· 41 tools · ~312 tokens / turn", or where a browser sign-in finishes.
  private var rest: String {
    var parts: [String] = []
    if server.state == .needsSignIn && !signsInHere && !server.project {
      parts.append(String(localized: "Sign in on \(computer)"))
    }
    if let tools = server.tools { parts.append(String(localized: "\(tools) tools")) }
    if let tokens = server.tokens {
      parts.append(String(localized: "~\(Self.tokens(tokens)) tokens / turn"))
    }
    return parts.map { "· \($0)" }.joined(separator: " ")
  }

  /// A token count in thousands with one decimal: "0.3k", "1.2k".
  static func tokens(_ count: Int) -> String {
    (Double(count) / 1000).formatted(.number.precision(.fractionLength(1))) + "k"
  }

  @ViewBuilder private var trail: some View {
    if server.off {
      button(Text("Turn on")) { act(.turnOn) }
    } else if server.heldChanges != nil {
      button(Text("Review")) { act(.review) }
    } else if server.state == .needsSignIn && signsInHere && !server.project {
      button(Text("Sign in")) { act(.signIn) }
    } else {
      Menu {
        Button {
          act(.reconnect)
        } label: {
          Label("Reconnect", image: .refresh)
        }
        .disabled(!server.routed)
        Button {
          act(.turnOff)
        } label: {
          Label("Turn off for this session", image: .power)
        }
        .disabled(!server.routed)
        if !server.project {
          Button {
            act(.open)
          } label: {
            Label("Open server page", image: .external)
          }
        }
      } label: {
        Image(icon: .more)
          .font(Typography.icon(18))
          .foregroundStyle(Palette.ink3)
          .frame(width: 30, height: 30)
          .contentShape(Rectangle())
      }
      .menuOrder(.fixed)
      .accessibilityLabel(Text("More for \(server.name)"))
    }
  }

  private func button(_ title: Text, _ action: @escaping () -> Void) -> some View {
    Button(action: action) { title }
      .buttonStyle(KettuButtonStyle(kind: .secondary, size: .small))
  }
}

/// A server's tile (`.tile.xs`, 22 points), as the Marketplace draws a kept server: its service's
/// mark, else a remote server's site icon, else the MCP mark in a hue of its own.
private struct McpServerTile: View {
  let server: SessionMcpServer

  var body: some View {
    MarketTile(art: art, size: .tiny)
      .scaleEffect(22 / MarketTileSize.tiny.side)
      .frame(width: 22, height: 22)
      .task(id: server.site) {
        if let url = siteURL { await SiteIcons.shared.load([url]) }
      }
  }

  private var siteURL: URL? { server.site.flatMap(URL.init(string:)) }

  private var art: MarketTileArt {
    if let mark = BrandMark.named(server.name) { return .mark(mark) }
    if let url = siteURL, let icon = SiteIcons.shared.icon(for: url) { return .site(icon) }
    return .tinted(MarketTileArt.server, MarketHue.of(server.serverId))
  }
}

/// Sign in to a server that finishes with a code on this phone, GitHub's, in the Marketplace's own
/// connect sheet on a Marketplace of the session's computer.
private struct SessionMcpSignIn: View {
  let host: HostModel
  let server: MarketServer
  @State private var model: MarketplaceModel

  init(host: HostModel, server: MarketServer) {
    self.host = host
    self.server = server
    _model = State(initialValue: MarketplaceModel(host: host))
  }

  var body: some View {
    MarketSheetView(model: model, sheet: .connect(nil, server))
      // The Marketplace follows the sign-in's end through the host's events.
      .task { await model.open() }
  }
}
