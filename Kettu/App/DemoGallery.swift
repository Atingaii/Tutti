#if DEBUG
  import KettuKit
  import SwiftUI

  /// The whole app on made-up data: `-KettuGallery demo` joins what the pages' own galleries
  /// answer into one MacBook Pro, with build-box and an offline Studio PC beside it, so a walk
  /// through the app meets no empty page. `-KettuDemoOne YES` leaves the MacBook Pro alone.
  enum DemoGallery {
    nonisolated static var isOn: Bool { UserDefaults.standard.string(forKey: "KettuGallery") == "demo" }
    private static var one: Bool { UserDefaults.standard.bool(forKey: "KettuDemoOne") }

    @MainActor static func hosts() -> [HostModel] {
      func channel(_ hosts: [HostModel], _ index: Int = 0) -> (any HostChannel)? {
        hosts.indices.contains(index) ? hosts[index].client.channel : nil
      }
      let home = HomeGallery.hosts()
      let usage = UsageGallery.hosts()
      let market = MarketplaceGallery.hosts()
      let routines = RoutinesGallery.demo()
      let tasks = LibraryGallery.tasks()
      let bots = BotsGallery.hosts()
      let panel = PanelGallery.hosts()
      let agents = AgentsGallery.hosts()
      // What each computer says of itself, by the methods it answers.
      func itself(_ kind: ComputerFixture.Kind, like settings: (any HostChannel)?) -> [String: any HostChannel] {
        let fixture = ComputerFixture(kind, like: settings)
        return Dictionary(uniqueKeysWithValues: ComputerFixture.prefixes.map { ($0, fixture) })
      }
      let mac = DemoChannel(
        first: home[0].client.channel,
        owners: [
          "usage.": channel(usage), "artifacts.": channel(ArtifactsGallery.hosts()),
          "routines.": routines.mac, "sessions.requests#s-": routines.mac, "bots.": channel(bots),
          "sessions.requests#s-dev": channel(bots), "sessions.requests#s-muse": channel(bots),
          "market.": channel(market), "plugins.": channel(market), "mcp.": channel(market),
          "skills.": channel(market), "workflows.": channel(market), "tasks.": tasks.mac, "git.": channel(panel),
          "git.tools": channel(agents), "providers.": channel(agents), "agentProviders.": channel(agents),
          "sshVault.": channel(agents), "ssh.": channel(agents), "roles.listEditable": channel(agents),
        ].compactMapValues { $0 }.merging(itself(.macbook, like: channel(market))) { $1 },
        // The Bots' own chats and work are sessions of theirs, and what made an artifact is one too.
        joined: [
          "sessions.list": ["bots.", "artifacts.", "tasks."], "tasks.list": ["tasks."],
          "terminals.list": ["terminals.", "git."], "devices.list": ["git.", "devices."],
        ], reach: .direct(DirectAddress(host: "192.168.1.20", port: 4400)))
      let macbook = HostModel(
        info: HostInfo(
          id: "gallery-macbook", name: UserDefaults.standard.string(forKey: "KettuHomeHostName") ?? "MacBook Pro",
          kind: .laptop, system: "macOS", version: "0.2.4"),
        channel: mac)
      guard !one, home.count > 1 else { return [macbook] }
      let box = DemoChannel(
        first: home[1].client.channel,
        owners: [
          "usage.": channel(usage, 1), "routines.": routines.box, "tasks.": tasks.box, "bots.": channel(bots, 1),
          "market.": MarketplaceGallery.box, "mcp.": MarketplaceGallery.box, "skills.": MarketplaceGallery.box,
          "plugins.": MarketplaceGallery.box,
        ].compactMapValues { $0 }.merging(itself(.box, like: MarketplaceGallery.box)) { $1 },
        joined: ["sessions.list": ["bots.", "tasks."], "tasks.list": ["tasks."]],
        reach: .relay(origin: CloudServices.current.relay, region: "Tokyo"))
      let studio = ComputersGallery.answers()
      return [
        macbook,
        HostModel(
          info: HostInfo(id: "gallery-box", name: "build-box", kind: .server, system: "Linux", version: "0.2.4"),
          channel: box),
        HostModel(
          info: HostInfo(id: "gallery-studio", name: "Studio PC", kind: .desktop, system: "Windows", version: "0.2.3"),
          channel: FixtureChannel(
            answers: studio.filter { !$0.key.hasPrefix("sessions.") }.merging(BotsGallery.studio) { $1 }, offline: true)
        ),
      ]
    }

    @MainActor static func stage(_ app: AppModel) {
      app.account.showGallery(YouGallery.account(), clients: YouGallery.clients(.now))
    }
  }

  /// One computer that answers from several: a method goes to the channel that owns its prefix, or
  /// that of the method and its session, "sessions.requests#s-", else to the first, and to the
  /// others in turn when that one does not know it.
  private final class DemoChannel: HostChannel {
    private let first: any HostChannel
    private let owners: [String: any HostChannel]
    /// Lists whose answers are joined from the first channel and those of some prefixes.
    private let joined: [String: [String]]
    private let stream: AsyncStream<ChannelMessage>
    private let events: AsyncStream<ChannelMessage>.Continuation

    init(
      first: any HostChannel, owners: [String: any HostChannel], joined: [String: [String]], reach: HostReach
    ) {
      self.first = first
      self.owners = owners
      self.joined = joined
      (stream, events) = AsyncStream.makeStream(of: ChannelMessage.self)
      events.yield(.features([HostLoadProtocol.feature]))
      events.yield(.reach(reach))
      events.yield(.state(.connected))
      // A channel that owns several prefixes is heard once.
      var heard: Set<ObjectIdentifier> = []
      for channel in [first] + owners.sorted(by: { $0.key < $1.key }).map(\.value)
      where heard.insert(ObjectIdentifier(channel as AnyObject)).inserted {
        Task { [events] in
          for await message in channel.messages() {
            switch message {
            case .state, .reach: continue
            case .features(let features): events.yield(.features(features.union([HostLoadProtocol.feature])))
            default: events.yield(message)
            }
          }
        }
      }
    }

    func messages() -> AsyncStream<ChannelMessage> { stream }

    func request(_ method: String, _ params: JSONValue) async throws -> JSONValue {
      if let prefixes = joined[method] {
        var rows: [JSONValue] = []
        if case .array(let own)? = try? await first.request(method, params) { rows = own }
        for other in prefixes.compactMap({ owners[$0] }) {
          guard case .array(let more)? = try? await other.request(method, params) else { continue }
          let known = Set(rows.compactMap { $0["id"]?.stringValue })
          rows += more.filter { !known.contains($0["id"]?.stringValue ?? "") }
        }
        return .array(rows)
      }
      // What is installed is a part of the settings, which the Marketplace's own channel keeps.
      if let market = owners["market."] {
        if method == "settings.update", params["patch"]?["marketplace"] != nil {
          return try await market.request(method, params)
        }
        if method == "settings.get", let own = owners["settings."],
          case .object(let settings) = try await own.request(method, params),
          case .object(let kept) = try await market.request(method, params)
        {
          return .object(kept.merging(settings) { $1 }.merging(kept.filter { $0.key == "marketplace" }) { $1 })
        }
      }
      let call = "\(method)#\(params["sessionId"]?.stringValue ?? "")"
      let owner = owners.filter { call.hasPrefix($0.key) }.max { $0.key.count < $1.key.count }?.value
      var refusal: (any Error)?
      for channel in [owner, first].compactMap({ $0 }) + owners.sorted(by: { $0.key < $1.key }).map(\.value) {
        do {
          return try await channel.request(method, params)
        } catch let error as HostRequestError where error.code == "unknown_method" {
          refusal = refusal ?? error
        }
      }
      if let made = await made(method, params) { return made }
      throw refusal ?? HostRequestError(code: "unknown_method", message: method)
    }

    /// A thread for a session the galleries only list, and what a search finds in them.
    private func made(_ method: String, _ params: JSONValue) async -> JSONValue? {
      guard ["sessions.open", "sessions.snapshot", "sessions.watch", "sessions.search"].contains(method),
        case .array(let rows)? = try? await request("sessions.list", .null)
      else { return nil }
      if method == "sessions.watch" { return .null }
      if method == "sessions.search" {
        return await SessionGallery.search(params["query"]?.stringValue ?? "", in: rows)
      }
      guard let id = params["sessionId"], let row = rows.first(where: { $0["id"] == id }),
        let snapshot = await PanelGallery.snapshot()
      else { return nil }
      var waiting: [JSONValue] = []
      if case .array(let entries)? = (try? await request("sessions.requests", params))?["entries"] { waiting = entries }
      return await SessionGallery.open(
        row, like: snapshot, waiting: waiting, now: Date.now.timeIntervalSince1970 * 1000)
    }
  }
#endif
