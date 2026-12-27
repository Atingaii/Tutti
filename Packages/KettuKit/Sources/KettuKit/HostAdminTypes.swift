import Foundation

// What an owner's device reads and changes on a host beyond its sessions: the host's part of the
// settings, remote access and its devices, the host's facts, its updates and problem reports. The
// host's parent checks every call with the rules of its own Settings page.

/// The host's part of its settings: what takes effect on the host for every device.
public struct HostSettings: Codable, Hashable, Sendable {
  public struct General: Codable, Hashable, Sendable {
    /// A small model titles a session its agent leaves untitled.
    public var sessionTitles: Bool
    /// The agent guesses the next message after a turn; nil from hosts that do not report it.
    public var promptSuggestions: Bool?
    /// The model Kettu's own requests ask: titles, branch names, outline titles, commit messages
    /// and report drafts; nil from hosts before 0.1.13.
    public var lightModel: LightModel?
    /// The agent new sessions start with by default; nil asks each time.
    public var defaultAgent: String?
    // Nil from hosts older than each.
    /// A session waiting on a full plan window goes on by itself once it resets.
    public var continueAfterLimit: Bool?
    /// A session whose account ran out goes on with another account of the same agent.
    public var autoSwitchAccountOnLimit: Bool?
    /// Agents ask before anything that is not only reading.
    public var strictPermissions: Bool?
    /// Agents may type passwords and codes, each time after asking.
    public var agentPasswords: Bool?
  }

  /// How many sessions agents start themselves run, report back and stay unarchived at once; nil
  /// for no limit.
  public struct StartedSessions: Codable, Hashable, Sendable {
    public var working: Int?
    public var reports: Int?
    public var unarchived: Int?

    public static let limits = 1...100
  }

  /// How one agent reaches the network, when not as the rest of the host does.
  public struct AgentProxy: Codable, Hashable, Sendable {
    /// `follow`, `direct` or `custom`.
    public var mode: String
    public var url: String?
    public var noProxy: String?

    public init(mode: String, url: String? = nil, noProxy: String? = nil) {
      self.mode = mode
      self.url = url
      self.noProxy = noProxy
    }
  }

  /// `small`: a small model of the task's agent, else the session's; `session`: the session's
  /// agent and model; `pinned`: one agent and model for all, which fails a request rather than
  /// fall back when it cannot answer.
  public enum LightModel: Hashable, Sendable {
    case small
    case session
    case pinned(agentId: String, model: String)
    /// A mode a newer host sets.
    case other(String)

    /// The host refuses a longer model id.
    public static let maxModelChars = 200
  }

  /// When idle Claude Code sessions let their agent go: by the system's memory (`auto`), by these
  /// minutes (`custom`), or never; plus optional idle context auto-compaction settings.
  public struct IdleSessions: Codable, Hashable, Sendable {
    public var release: String
    /// Minutes after a session leaves view: 1, 5, 15, 30 or 60.
    public var outOfView: Int
    /// Minutes idle in view: 5, 15, 30 or 60.
    public var inView: Int
    /// The most idle processes kept: 1, 2, 3 or 5; nil for no limit.
    public var limit: Int?
    /// Compact idle Claude Code sessions before their prompt cache expires; nil from older hosts.
    public var compact: Bool?
    /// Minimum context usage percent before idle compaction runs: 30..90; nil from older hosts.
    public var compactMinPercent: Int?
    /// Minutes before prompt cache expiry to compact while idle: 2, 5, 10 or 15; nil from older hosts.
    public var compactLeadMinutes: Int?
    /// Also compact idle sessions with 5-minute short caches; nil from older hosts.
    public var compactShortCache: Bool?

    public init(
      release: String,
      outOfView: Int,
      inView: Int,
      limit: Int?,
      compact: Bool? = nil,
      compactMinPercent: Int? = nil,
      compactLeadMinutes: Int? = nil,
      compactShortCache: Bool? = nil
    ) {
      self.release = release
      self.outOfView = outOfView
      self.inView = inView
      self.limit = limit
      self.compact = compact
      self.compactMinPercent = compactMinPercent
      self.compactLeadMinutes = compactLeadMinutes
      self.compactShortCache = compactShortCache
    }

    private enum CodingKeys: String, CodingKey {
      case release, outOfView, inView, limit
      case compact, compactMinPercent, compactLeadMinutes, compactShortCache
    }

    public init(from decoder: any Decoder) throws {
      let c = try decoder.container(keyedBy: CodingKeys.self)
      release = try c.decode(String.self, forKey: .release)
      outOfView = try c.decode(Int.self, forKey: .outOfView)
      inView = try c.decode(Int.self, forKey: .inView)
      limit = try c.decodeIfPresent(Int.self, forKey: .limit)
      compact = (try? c.decodeIfPresent(Bool.self, forKey: .compact)) ?? nil
      compactMinPercent = (try? c.decodeIfPresent(Int.self, forKey: .compactMinPercent)) ?? nil
      compactLeadMinutes = (try? c.decodeIfPresent(Int.self, forKey: .compactLeadMinutes)) ?? nil
      compactShortCache = (try? c.decodeIfPresent(Bool.self, forKey: .compactShortCache)) ?? nil
    }

    public static let outOfViewMinutes = [1, 5, 15, 30, 60]
    public static let inViewMinutes = [5, 15, 30, 60]
    public static let limits: [Int?] = [nil, 1, 2, 3, 5]
    public static let compactMinPercents = [30, 40, 50, 60, 70, 80, 90]
    public static let compactLeadMinutesOptions = [2, 5, 10, 15]
  }

  /// A harness's program picked on the host, and its default agent's folder and switches.
  public struct Harness: Codable, Hashable, Sendable {
    /// Post-turn context fullness threshold for Kettu-driven auto-compaction (such as Antigravity):
    /// `false` disables it, an integer `10...100` sets the percent, and `nil`/absent uses the default (85%).
    public enum AutoCompactThreshold: Hashable, Sendable, Codable {
      case off
      case percent(Int)

      public static let defaultPercent = 85
      public static let range = 10...100
      public static let presets = [50, 60, 70, 75, 80, 85, 90, 95]
      public static let minimumHostVersion = "0.1.109"

      /// True when the host already reports a value, or runs a dev build (`0.0.0`) or `0.1.109+`.
      public static func isSupported(
        hostVersion: String?,
        reported: AutoCompactThreshold?
      ) -> Bool {
        if reported != nil { return true }
        guard var raw = hostVersion?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
          return false
        }
        if raw.hasPrefix("v") || raw.hasPrefix("V") { raw.removeFirst() }
        let core = raw.split(separator: "-", maxSplits: 1).first.map(String.init) ?? raw
        if core == "0.0.0" { return true }
        let parts = core.split(separator: ".").compactMap { Int($0) }
        guard parts.count >= 3 else { return false }
        return FleetUpdateCoordinator.compareVersions(core, minimumHostVersion) >= 0
      }

      public init(from decoder: any Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let bool = try? c.decode(Bool.self) {
          if !bool {
            self = .off
            return
          }
          throw DecodingError.dataCorruptedError(
            in: c, debugDescription: "Expected false or integer percent for autoCompactThreshold")
        }
        if let value = try? c.decode(Int.self), Self.range.contains(value) {
          self = .percent(value)
          return
        }
        throw DecodingError.dataCorruptedError(
          in: c, debugDescription: "Invalid autoCompactThreshold value")
      }

      public func encode(to encoder: any Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .off: try c.encode(false)
        case .percent(let value): try c.encode(value)
        }
      }
    }

    public var binaryPath: String?
    public var configDir: String?
    public var hidden: Bool?
    public var enabled: Bool?
    public var uninstalled: Bool?
    /// False when Kettu's own install no longer updates by itself; nil means it does.
    public var autoUpdate: Bool?
    /// Post-turn auto-compaction threshold (`false` or `10...100`); nil uses the default (85%).
    public var autoCompactThreshold: AutoCompactThreshold?

    public init(
      binaryPath: String? = nil,
      configDir: String? = nil,
      hidden: Bool? = nil,
      enabled: Bool? = nil,
      uninstalled: Bool? = nil,
      autoUpdate: Bool? = nil,
      autoCompactThreshold: AutoCompactThreshold? = nil
    ) {
      self.binaryPath = binaryPath
      self.configDir = configDir
      self.hidden = hidden
      self.enabled = enabled
      self.uninstalled = uninstalled
      self.autoUpdate = autoUpdate
      self.autoCompactThreshold = autoCompactThreshold
    }

    private enum CodingKeys: String, CodingKey {
      case binaryPath, configDir, hidden, enabled, uninstalled, autoUpdate, autoCompactThreshold
    }

    public init(from decoder: any Decoder) throws {
      let c = try decoder.container(keyedBy: CodingKeys.self)
      binaryPath = try c.decodeIfPresent(String.self, forKey: .binaryPath)
      configDir = try c.decodeIfPresent(String.self, forKey: .configDir)
      hidden = try c.decodeIfPresent(Bool.self, forKey: .hidden)
      enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled)
      uninstalled = try c.decodeIfPresent(Bool.self, forKey: .uninstalled)
      autoUpdate = try c.decodeIfPresent(Bool.self, forKey: .autoUpdate)
      autoCompactThreshold =
        (try? c.decodeIfPresent(AutoCompactThreshold.self, forKey: .autoCompactThreshold)) ?? nil
    }
  }

  /// An agent added beside a harness's default one, with a configuration folder of its own.
  public struct AddedAgent: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var configDir: String
    /// Kettu made the folder, so removing the agent may move it to the trash.
    public var created: Bool
    public var color: String?
  }

  public enum Proxy: Hashable, Sendable {
    /// The proxy the environment names, if any.
    case environment
    case custom(url: String, noProxy: String)
  }

  public struct Terminal: Codable, Hashable, Sendable {
    /// The platform's default shell when nil.
    public var shellPath: String?
  }

  public struct Git: Codable, Hashable, Sendable {
    public var backgroundFetch: Bool
    /// Where sessions' worktrees go; nil puts them beside each project.
    public var worktreeRoot: String?
    /// Where new sessions work: `local`, `worktree` or `remember`; nil from older hosts.
    public var newSessionWorkspace: String?
    /// How many failures in a row stop AutoFix; nil from older hosts.
    public var autoFixMaxFailures: Int?

    public static let workspaces = ["local", "worktree", "remember"]
    public static let autoFixFailures = 1...20
  }

  public struct Mcp: Codable, Hashable, Sendable {
    public struct Kettu: Codable, Hashable, Sendable {
      /// The agents whose sessions get no Kettu MCP server.
      public var off: [String]
    }

    public var kettu: Kettu
  }

  public struct Updates: Codable, Hashable, Sendable {
    /// `download`, `restart`, `notify` or `off`.
    public var automatic: String
    /// `stable` or `beta`; nil from hosts with one channel.
    public var channel: String?
  }

  public struct Usage: Codable, Hashable, Sendable {
    /// Usage is read from the agents' own logs on the host.
    public var fromComputer: Bool
  }

  public struct Remote: Codable, Hashable, Sendable {
    public struct Direct: Codable, Hashable, Sendable {
      public var enabled: Bool
      /// Picked the first time direct connections turn on, then kept.
      public var port: Int?
      /// The owner's own addresses, listed before the ones the host finds.
      public var addresses: [DirectAddress]
      /// Whether the host serves the local web client on its direct port; absent from older hosts.
      public var web: Bool?

      /// Effective local web client state, defaulting to false when absent from older hosts.
      public var webEnabled: Bool { web ?? false }

      public init(enabled: Bool, port: Int? = nil, addresses: [DirectAddress] = [], web: Bool? = nil) {
        self.enabled = enabled
        self.port = port
        self.addresses = addresses
        self.web = web
      }

      private enum CodingKeys: String, CodingKey {
        case enabled, port, addresses, web
      }

      public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decode(Bool.self, forKey: .enabled)
        port = try c.decodeIfPresent(Int.self, forKey: .port)
        addresses = try c.decodeIfPresent([DirectAddress].self, forKey: .addresses) ?? []
        web = try c.decodeIfPresent(Bool.self, forKey: .web)
      }
    }

    public var enabled: Bool
    /// The name devices show for the host; nil for the system's.
    public var name: String?
    public var direct: Direct
    /// Devices may use the host's terminals, which run any command.
    public var terminal: Bool
    /// Whether the official Kettu relay is selected (kept synchronized with `officialRelay || communityRelay`).
    public var relay: Bool
    /// Host-level routing mode across configured relays (`priority` or `auto`); absent from older hosts.
    public var relayMode: RelayRoutingMode?
    /// Whether the paid Official Relay (Pro) pool is enabled in the host chain; absent from older hosts.
    public var officialRelay: Bool?
    /// Whether the free Community Sponsored Pool is enabled in the host chain; absent from older hosts.
    public var communityRelay: Bool?
    /// Saved self-hosted relays (up to 8 saved, up to 5 enabled); absent from older hosts.
    public var ownRelays: [OwnRelayConfig]?
    /// Ordered routing slots (`"official"`, `"community"`, `"own:<id>"`); absent from older hosts.
    public var relayOrder: [String]?
    /// Optional explicit self-hosted relay ID bound for Bot webhooks (`nil` = auto).
    public var webhookRelayId: String?
    /// Whether the owner's own relay is enabled independently of `relay`. Absent from older hosts
    /// that encoded both choices exclusively in `relayChoice`.
    public var ownRelayEnabled: Bool?
    /// Devices of the same Kettu account find the host on the relay and ask to be added; absent
    /// from hosts older than it.
    public var discoverable: Bool?
    /// Legacy mutually-exclusive choice from older hosts; mapped transparently when `ownRelayEnabled` is absent.
    public var relayChoice: RelayChoice?
    /// The owner's own relay, kept while turned off; never its access key.
    public var ownRelay: OwnRelaySettings?
    /// Whether paired devices may open loopback port forwards (defaults true on hosts with remoteDataControl).
    public var allowUserForwards: Bool?
    /// Whether paired devices may also forward LAN hosts via this computer (defaults false).
    public var allowLanForwards: Bool?
    /// Built-in streaming file inbox settings on the host; absent from older hosts.
    public var inbox: RemoteInboxSettings?
    /// Whether this computer blocks idle system sleep while remote access is on: `off`, `ac`, or `always`.
    public var preventSleep: String?
    /// Explicit official relay region ids for the host; nil means automatic selection.
    public var relayRegions: [String]?

    /// Whether any cloud relay pool (official or community) is enabled, compatible with multi-, dual-, and legacy hosts.
    public var kettuRelayEnabled: Bool {
      if officialRelay != nil || communityRelay != nil {
        return (officialRelay ?? false) || (communityRelay ?? false)
      }
      if ownRelayEnabled != nil { return relay }
      return relayChoice.map { $0 == .kettu } ?? relay
    }

    /// Whether the paid Official Relay (Pro) tier is enabled on this host.
    public var isOfficialRelayEnabled: Bool {
      officialRelay ?? false
    }

    /// Whether the Community Sponsored Pool tier is enabled on this host.
    public var isCommunityRelayEnabled: Bool {
      communityRelay ?? kettuRelayEnabled
    }

    /// Effective host routing mode (`priority` by default on multi-relay hosts).
    public var effectiveRelayMode: RelayRoutingMode {
      relayMode ?? .priority
    }

    /// Effective saved self-hosted relay entries, synthesizing a legacy single entry if `ownRelays` is absent.
    public var effectiveOwnRelays: [OwnRelayConfig] {
      if let ownRelays { return ownRelays }
      if let ownRelay {
        return [
          OwnRelayConfig(
            id: "own",
            name: nil,
            url: ownRelay.url,
            pin: ownRelay.pin,
            enabled: isOwnRelayEnabled)
        ]
      }
      return []
    }

    /// Effective normalized priority slot order (`"official"`, `"community"`, `"own:<id>"`).
    public var effectiveRelayOrder: [String] {
      RelayUIModel.normalizeRelayOrder(relayOrder ?? [], ownRelays: effectiveOwnRelays)
    }

    /// Whether at least one owner's own relay is active, compatible with multi-, dual-, and legacy hosts.
    public var isOwnRelayEnabled: Bool {
      if let ownRelays { return ownRelays.contains(where: \.enabled) }
      if let ownRelayEnabled { return ownRelayEnabled && ownRelay != nil }
      return relayChoice == .own && ownRelay != nil
    }

    /// Legacy summary choice for compatibility.
    public var choice: RelayChoice { relayChoice ?? (relay ? .kettu : isOwnRelayEnabled ? .own : .off) }
  }

  /// One saved self-hosted relay entry in `settings.remote.ownRelays` (access keys never cross this API).
  public struct OwnRelayConfig: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String?
    public var url: String
    public var pin: String?
    public var enabled: Bool

    public init(id: String, name: String? = nil, url: String, pin: String? = nil, enabled: Bool = true) {
      self.id = id
      self.name = name
      self.url = url
      self.pin = pin
      self.enabled = enabled
    }
  }

  /// The relay a host uses: Kettu's, the owner's own, or none.
  public enum RelayChoice: String, Codable, Hashable, Sendable, CaseIterable {
    case kettu, own, off
  }

  /// A relay the owner runs: its origin, and the pin of its certificate when it is at an address.
  public struct OwnRelaySettings: Codable, Hashable, Sendable {
    public var url: String
    public var pin: String?

    public init(url: String, pin: String?) {
      self.url = url
      self.pin = pin
    }
  }

  public var general: General
  /// By harness id.
  public var agents: [String: Harness]
  public var addedAgents: [AddedAgent]
  /// Turned off: never started, kept with everything they have.
  public var disabledAgents: [String]
  public var proxy: Proxy
  public var terminal: Terminal
  public var git: Git
  public var mcp: Mcp
  /// The permission mode each agent's new sessions start in; an agent with none starts as its own.
  public var startModes: [String: String]
  /// Per-agent quota-exhausted rules; nil from hosts older than per-agent `atLimit` settings.
  public var atLimit: [String: AtLimitRule]?
  public var updates: Updates
  public var usage: Usage
  public var remote: Remote
  /// Nil from hosts before 0.1.4.
  public var idleSessions: IdleSessions?
  /// Nil from hosts without Workflows.
  public var workflow: Workflow?
  // Nil from hosts older than each.
  /// The agents in the order the owner set; the rest follow in the host's own.
  public var agentOrder: [String]?
  /// The agents that reach the network their own way.
  public var agentProxies: [String: AgentProxy]?
  public var startedSessions: StartedSessions?
  /// Read-only cloud availability reported by the host; absent from older hosts, which are treated as on.
  public var cloud: Cloud?
  /// Read-only computer use settings reported by the host; absent from older hosts and from hosts
  /// without computer use (such as the daemon).
  public var computerUse: ComputerUse?
  /// Detailed records window on the host; absent from older hosts, which default to off.
  public var diagnostics: Diagnostics?

  /// Effective host cloud availability, defaulting to `true` when older hosts omit `cloud`.
  public var cloudEnabled: Bool { cloud?.enabled ?? true }

  /// True when the host supports per-agent `atLimit` rules (an empty dictionary counts).
  public var supportsAtLimit: Bool { atLimit != nil }

  /// Effective host computer use settings, defaulting to off when absent from older or headless hosts.
  public var effectiveComputerUse: ComputerUse { computerUse ?? .default }

  public struct Cloud: Codable, Hashable, Sendable {
    /// Whether Kettu's cloud services are turned on for this host; read-only for paired devices.
    public var enabled: Bool

    public init(enabled: Bool) {
      self.enabled = enabled
    }
  }

  /// Read-only computer use settings of the host; changes stay local to the computer.
  public struct ComputerUse: Hashable, Sendable {
    /// An app always allowed for computer use on the host.
    public struct App: Codable, Hashable, Sendable, Identifiable {
      /// Bundle identifier on macOS, or lowercased executable file name on Windows and Linux.
      public var id: String
      public var name: String

      public init(id: String, name: String) {
        self.id = id
        self.name = name
      }
    }

    public var enabled: Bool
    /// Apps the user allowed for every session on the host.
    public var allowedApps: [App]
    /// Whether a click or key in the app an agent uses pauses the agent until handed back.
    public var pauseOnUse: Bool
    /// Global Electron accelerator that stops computer use from anywhere; empty means the platform default.
    public var stopShortcut: String

    public static let `default` = ComputerUse(enabled: false, allowedApps: [], pauseOnUse: true, stopShortcut: "")

    public init(enabled: Bool, allowedApps: [App] = [], pauseOnUse: Bool = true, stopShortcut: String = "") {
      self.enabled = enabled
      self.allowedApps = allowedApps
      self.pauseOnUse = pauseOnUse
      self.stopShortcut = stopShortcut
    }
  }

  public struct Diagnostics: Codable, Hashable, Sendable {
    /// Unix milliseconds until detailed records stay on; nil when off.
    public var verboseUntil: Double?

    /// How long enabling detailed records lasts on the host (24 hours), in milliseconds.
    public static let verboseDurationMs: Double = 24 * 60 * 60 * 1000

    public init(verboseUntil: Double? = nil) {
      self.verboseUntil = verboseUntil
    }

    /// Whether detailed records are currently on at `nowMs` (Unix milliseconds).
    public func isVerboseActive(at nowMs: Double) -> Bool {
      guard let verboseUntil, verboseUntil.isFinite else { return false }
      return verboseUntil > nowMs
    }

    /// Whole hours remaining while detailed records are on, rounded up; nil when off.
    public func verboseHoursLeft(at nowMs: Double) -> Int? {
      guard let verboseUntil, verboseUntil.isFinite, nowMs.isFinite, verboseUntil > nowMs else { return nil }
      let hours = ceil((verboseUntil - nowMs) / (60 * 60 * 1000))
      guard let whole = GeometrySafety.finiteInt(hours) else { return nil }
      return max(1, whole)
    }
  }

  public struct Workflow: Codable, Hashable, Sendable {
    /// How many step sessions work at once across the host's tasks.
    public var maxWorkingSteps: Int
    /// Model ids the owner typed in, by agent, beside the ones each agent lists.
    public var customModels: [String: [String]]?

    public static let workingStepLimits = Array(1...12)
  }
}

extension HostSettings.ComputerUse: Codable {
  private enum Keys: String, CodingKey { case enabled, allowedApps, pauseOnUse, stopShortcut }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: Keys.self)
    guard let enabled = try? container.decode(Bool.self, forKey: .enabled) else {
      self = .default
      return
    }
    self.enabled = enabled
    if let rawApps = try? container.decodeIfPresent([JSONValue].self, forKey: .allowedApps) {
      var seen: Set<String> = []
      var parsed: [App] = []
      for item in rawApps {
        guard let id = item["id"]?.stringValue, !id.isEmpty, id.count <= 512,
          let name = item["name"]?.stringValue, name.count <= 512,
          seen.insert(id).inserted
        else { continue }
        parsed.append(App(id: id, name: name))
      }
      allowedApps = parsed
    } else {
      allowedApps = []
    }
    pauseOnUse = (try? container.decodeIfPresent(Bool.self, forKey: .pauseOnUse)) ?? true
    if let shortcut = try? container.decodeIfPresent(String.self, forKey: .stopShortcut),
      ComputerUseShortcut.isValid(shortcut)
    {
      stopShortcut = shortcut
    } else {
      stopShortcut = ""
    }
  }
}

extension HostSettings.LightModel: Codable {
  private enum Keys: String, CodingKey { case mode, agentId, model }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: Keys.self)
    switch try c.decode(String.self, forKey: .mode) {
    case "small": self = .small
    case "session": self = .session
    case "pinned":
      self = .pinned(
        agentId: try c.decode(String.self, forKey: .agentId), model: try c.decode(String.self, forKey: .model))
    case let mode: self = .other(mode)
    }
  }

  public func encode(to encoder: any Encoder) throws {
    var c = encoder.container(keyedBy: Keys.self)
    switch self {
    case .small: try c.encode("small", forKey: .mode)
    case .session: try c.encode("session", forKey: .mode)
    case .pinned(let agentId, let model):
      try c.encode("pinned", forKey: .mode)
      try c.encode(agentId, forKey: .agentId)
      try c.encode(model, forKey: .model)
    case .other(let mode): try c.encode(mode, forKey: .mode)
    }
  }
}

extension HostSettings.Proxy: Codable {
  private enum Keys: String, CodingKey { case mode, url, noProxy }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: Keys.self)
    if try container.decode(String.self, forKey: .mode) == "custom" {
      self = .custom(
        url: try container.decode(String.self, forKey: .url),
        noProxy: try container.decodeIfPresent(String.self, forKey: .noProxy) ?? "")
    } else {
      self = .environment
    }
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.container(keyedBy: Keys.self)
    switch self {
    case .environment: try container.encode("environment", forKey: .mode)
    case .custom(let url, let noProxy):
      try container.encode("custom", forKey: .mode)
      try container.encode(url, forKey: .url)
      try container.encode(noProxy, forKey: .noProxy)
    }
  }
}

/// A change to the host's settings, as `settings.update` takes it: sections merge key by key, and
/// the lists and the proxy are replaced whole. Only the host's keys may be set.
public struct HostSettingsPatch: Hashable, Sendable {
  public private(set) var json: JSONObject = [:]

  public init() {}

  private func setting(_ section: String, _ value: JSONObject) -> Self {
    var next = self
    next.json[section] = .object((next.json[section]?.objectValue ?? [:]).merging(changes: value))
    return next
  }

  private func replacing(_ section: String, _ value: JSONValue) -> Self {
    var next = self
    next.json[section] = value
    return next
  }

  public func continueAfterLimit(_ on: Bool) -> Self { setting("general", ["continueAfterLimit": .bool(on)]) }
  public func autoSwitchAccountOnLimit(_ on: Bool) -> Self {
    setting("general", ["autoSwitchAccountOnLimit": .bool(on)])
  }
  public func strictPermissions(_ on: Bool) -> Self { setting("general", ["strictPermissions": .bool(on)]) }
  public func agentPasswords(_ on: Bool) -> Self { setting("general", ["agentPasswords": .bool(on)]) }
  /// The order the agents show in, replaced whole; the rest follow in the host's own.
  public func agentOrder(_ ids: [String]) -> Self {
    replacing("agentOrder", .array(ids.map(JSONValue.string)))
  }
  /// Nil has the agent follow the host's proxy again.
  public func agentProxy(_ agentId: String, _ proxy: HostSettings.AgentProxy?) -> Self {
    setting("agentProxies", [agentId: proxy.flatMap { try? JSONValue(encoding: $0) } ?? .null])
  }
  /// How many sessions agents start themselves work at once; nil for no limit.
  public func startedWorking(_ count: Int?) -> Self {
    setting("startedSessions", ["working": count.map(JSONValue.int) ?? .null])
  }
  /// Every agent's typed-in model ids, replaced whole.
  public func customModels(_ ids: [String: [String]]) -> Self {
    setting("workflow", ["customModels": .object(ids.mapValues { .array($0.map(JSONValue.string)) })])
  }
  public func newSessionWorkspace(_ mode: String) -> Self {
    setting("git", ["newSessionWorkspace": .string(mode)])
  }
  public func autoFixMaxFailures(_ count: Int) -> Self { setting("git", ["autoFixMaxFailures": .int(count)]) }
  public func computerUse(_ on: Bool) -> Self { setting("computerUse", ["enabled": .bool(on)]) }
  public func computerPauseOnUse(_ on: Bool) -> Self { setting("computerUse", ["pauseOnUse": .bool(on)]) }
  /// The apps agents may use without asking, replaced whole.
  public func computerApps(_ apps: [HostSettings.ComputerUse.App]) -> Self {
    setting("computerUse", ["allowedApps": (try? JSONValue(encoding: apps)) ?? .array([])])
  }
  public func sessionTitles(_ on: Bool) -> Self { setting("general", ["sessionTitles": .bool(on)]) }
  public func promptSuggestions(_ on: Bool) -> Self { setting("general", ["promptSuggestions": .bool(on)]) }
  /// Replaced whole. Hosts before 0.1.13 refuse the key.
  public func lightModel(_ model: HostSettings.LightModel) -> Self {
    setting("general", ["lightModel": (try? JSONValue(encoding: model)) ?? .null])
  }
  /// The default agent for new sessions; nil asks each time.
  public func defaultAgent(_ agentId: String?) -> Self {
    setting("general", ["defaultAgent": agentId.map(JSONValue.string) ?? .null])
  }
  /// Whether Kettu's own install of the harness updates by itself; from 0.1.9.
  public func autoUpdate(_ harnessId: String, _ on: Bool) -> Self {
    let current = json["agents"]?[harnessId]?.objectValue ?? [:]
    return setting("agents", [harnessId: .object(current.merging(changes: ["autoUpdate": .bool(on)]))])
  }
  /// Post-turn auto-compaction threshold for Kettu-driven harnesses (such as Antigravity); from 0.1.109.
  /// `nil` restores the default (85%).
  public func autoCompactThreshold(
    _ harnessId: String, _ value: HostSettings.Harness.AutoCompactThreshold?
  ) -> Self {
    let encoded: JSONValue =
      switch value {
      case .off: .bool(false)
      case .percent(let percent): .int(percent)
      case nil: .null
      }
    let current = json["agents"]?[harnessId]?.objectValue ?? [:]
    return setting("agents", [harnessId: .object(current.merging(changes: ["autoCompactThreshold": encoded]))])
  }
  /// From 0.1.4; idle compaction fields are included only when non-nil so older hosts never reject them.
  public func idleSessions(_ idle: HostSettings.IdleSessions) -> Self {
    var fields: JSONObject = [
      "release": .string(idle.release), "outOfView": .int(idle.outOfView), "inView": .int(idle.inView),
      "limit": idle.limit.map(JSONValue.int) ?? .null,
    ]
    if let compact = idle.compact { fields["compact"] = .bool(compact) }
    if let compactMinPercent = idle.compactMinPercent { fields["compactMinPercent"] = .int(compactMinPercent) }
    if let compactLeadMinutes = idle.compactLeadMinutes { fields["compactLeadMinutes"] = .int(compactLeadMinutes) }
    if let compactShortCache = idle.compactShortCache { fields["compactShortCache"] = .bool(compactShortCache) }
    return setting("idleSessions", fields)
  }
  public func idleCompact(_ on: Bool) -> Self { setting("idleSessions", ["compact": .bool(on)]) }
  public func idleCompactMinPercent(_ percent: Int) -> Self {
    setting("idleSessions", ["compactMinPercent": .int(percent)])
  }
  public func idleCompactLeadMinutes(_ minutes: Int) -> Self {
    setting("idleSessions", ["compactLeadMinutes": .int(minutes)])
  }
  public func idleCompactShortCache(_ on: Bool) -> Self {
    setting("idleSessions", ["compactShortCache": .bool(on)])
  }
  /// One of `HostSettings.Workflow.workingStepLimits`.
  public func maxWorkingSteps(_ count: Int) -> Self { setting("workflow", ["maxWorkingSteps": .int(count)]) }
  public func backgroundFetch(_ on: Bool) -> Self { setting("git", ["backgroundFetch": .bool(on)]) }
  /// An absolute folder on the host, or nil for beside each project.
  public func worktreeRoot(_ path: String?) -> Self {
    setting("git", ["worktreeRoot": path.map(JSONValue.string) ?? .null])
  }
  public func usageFromComputer(_ on: Bool) -> Self { setting("usage", ["fromComputer": .bool(on)]) }
  public func automaticUpdates(_ mode: String) -> Self { setting("updates", ["automatic": .string(mode)]) }
  public func updateChannel(_ channel: String) -> Self { setting("updates", ["channel": .string(channel)]) }
  public func allowUserForwards(_ on: Bool) -> Self { setting("remote", ["allowUserForwards": .bool(on)]) }
  public func allowLanForwards(_ on: Bool) -> Self { setting("remote", ["allowLanForwards": .bool(on)]) }
  public func inboxRequireConfirm(_ on: Bool) -> Self { setting("remote", ["inbox": ["requireConfirm": .bool(on)]]) }
  /// Turns detailed records on until `until` (Unix milliseconds), or off when nil.
  public func verboseUntil(_ until: Double?) -> Self {
    let value: JSONValue
    if let until, until.isFinite {
      let rounded = until.rounded()
      value = Int(exactly: rounded).map(JSONValue.int) ?? .double(rounded)
    } else {
      value = .null
    }
    return setting("diagnostics", ["verboseUntil": value])
  }

  public func disabledAgents(_ ids: [String]) -> Self {
    replacing("disabledAgents", .array(ids.map(JSONValue.string)))
  }

  /// The agents whose sessions get no Kettu MCP server.
  public func kettuServerOff(_ ids: [String]) -> Self {
    replacing("mcp", ["kettu": ["off": .array(ids.map(JSONValue.string))]])
  }

  /// A nil mode has the agent's new sessions start in its own.
  public func startMode(_ agentId: String, _ mode: String?) -> Self {
    setting("startModes", [agentId: mode.map(JSONValue.string) ?? .null])
  }

  /// Sets or clears one agent's `atLimit` rule; sends only that agent's entry, never the whole map.
  public func atLimit(_ agentId: String, _ rule: AtLimitRule?) -> Self {
    setting("atLimit", [agentId: rule.flatMap { try? JSONValue(encoding: $0) } ?? .null])
  }

  public func proxy(_ proxy: HostSettings.Proxy) -> Self {
    switch proxy {
    case .environment: replacing("proxy", ["mode": "environment"])
    case .custom(let url, let noProxy):
      replacing("proxy", ["mode": "custom", "url": .string(url), "noProxy": .string(noProxy)])
    }
  }

  /// Back to the platform's default shell; a shell is set with `setShellPath`.
  public func defaultShell() -> Self { setting("terminal", ["shellPath": .null]) }

  /// Back to the program found on the host's PATH; a program is set with `setAgentBinary`.
  public func foundProgram(_ harnessId: String) -> Self {
    setting("agents", [harnessId: ["binaryPath": .null]])
  }

  /// Adds the default agent of each harness, as a host does for a program it found.
  public func addAgents(_ harnessIds: [String]) -> Self {
    setting("agents", JSONObject(uniqueKeysWithValues: harnessIds.map { ($0, ["enabled": true]) }))
  }

  /// Takes back a harness Kettu removed, before it installs again.
  public func reinstall(_ harnessId: String) -> Self {
    setting("agents", [harnessId: ["uninstalled": false]])
  }

  /// Marks a harness removed from Kettu after `agents.uninstall`, its default agent off with it.
  public func uninstalled(_ harnessId: String) -> Self {
    setting("agents", [harnessId: ["uninstalled": true, "enabled": false]])
  }

  public func remoteAccess(_ on: Bool) -> Self { remote(["enabled": .bool(on)]) }
  /// Nil goes back to the system's name for the computer.
  public func hostName(_ name: String?) -> Self { remote(["name": name.map(JSONValue.string) ?? .null]) }
  public func terminal(_ on: Bool) -> Self { remote(["terminal": .bool(on)]) }
  public func relay(_ on: Bool) -> Self { remote(["relay": .bool(on)]) }
  /// Sets the host routing mode (`priority` or `auto`).
  public func relayMode(_ mode: RelayRoutingMode) -> Self { remote(["relayMode": .string(mode.rawValue)]) }
  /// Enables or disables the paid Official Relay (Pro) cloud tier on multi-relay hosts.
  public func officialRelay(_ on: Bool) -> Self { remote(["officialRelay": .bool(on)]) }
  /// Enables or disables the Community Sponsored Pool cloud tier on multi-relay hosts.
  public func communityRelay(_ on: Bool) -> Self { remote(["communityRelay": .bool(on)]) }
  /// Sets the host's ordered relay priority slots (`"official"`, `"community"`, `"own:<id>"`).
  public func relayOrder(_ order: [String]) -> Self {
    remote(["relayOrder": .array(order.map(JSONValue.string))])
  }
  /// Binds a specific self-hosted relay ID for Bot webhooks, or nil for automatic selection.
  public func webhookRelayId(_ id: String?) -> Self {
    remote(["webhookRelayId": id.map(JSONValue.string) ?? .null])
  }
  /// Enables or disables the host's configured own relay without affecting the official relay.
  public func ownRelayEnabled(_ on: Bool) -> Self { remote(["ownRelayEnabled": .bool(on)]) }
  /// The relay by name, for legacy hosts that accept only a single exclusive choice.
  public func relay(_ choice: HostSettings.RelayChoice) -> Self { remote(["relay": .string(choice.rawValue)]) }
  public func discoverable(_ on: Bool) -> Self { remote(["discoverable": .bool(on)]) }
  /// The host holds direct connections on while devices have no relay to use, whatever this says.
  public func directEnabled(_ on: Bool) -> Self { direct(["enabled": .bool(on)]) }
  /// Serves the local web client over HTTP on the direct port.
  public func directWeb(_ on: Bool) -> Self { direct(["web": .bool(on)]) }
  /// From 1024: below it a port may need privileges.
  public func directPort(_ port: Int) -> Self { direct(["port": .int(port)]) }
  public func directAddresses(_ addresses: [DirectAddress]) -> Self {
    direct(["addresses": .array(addresses.map { ["host": .string($0.host), "port": .int($0.port)] })])
  }
  /// Prevents idle system sleep while remote access is on (`off`, `ac`, or `always`).
  public func preventSleep(_ mode: String) -> Self { remote(["preventSleep": .string(mode)]) }
  /// Explicit official relay region ids for the host, or nil for automatic selection.
  public func relayRegions(_ ids: [String]?) -> Self {
    remote(["relayRegions": ids.map { .array($0.map(JSONValue.string)) } ?? .null])
  }

  private func remote(_ value: JSONObject) -> Self { setting("remote", value) }

  private func direct(_ value: JSONObject) -> Self {
    let current = json["remote"]?["direct"]?.objectValue ?? [:]
    return setting("remote", ["direct": .object(current.merging(changes: value))])
  }
}

// MARK: Remote access

/// A device that may connect to the host.
public struct PairedDevice: Codable, Hashable, Sendable, Identifiable {
  public var id: String
  public var name: String
  /// `ios`, `android`, `web`, or `desktop`.
  public var kind: String
  /// Human-readable OS name with version when known (e.g. `"macOS 27.0.1"`, `"iOS 26.1"`, `"Android 15"`).
  public var platform: String
  /// The device's model, as "iPhone 17 Pro"; empty when it named none.
  public var model: String
  /// Unix milliseconds.
  public var addedAt: Double
  /// When a session last opened or ended; while one is open, when it opened.
  public var lastConnectedAt: Double?
  /// The Kettu account its last hello named; nil when it named none, and from hosts before it.
  public var account: String?

  public init(
    id: String, name: String, kind: String, platform: String, model: String, addedAt: Double,
    lastConnectedAt: Double?, account: String? = nil
  ) {
    self.id = id
    self.name = name
    self.kind = kind
    self.platform = platform
    self.model = model
    self.addedAt = addedAt
    self.lastConnectedAt = lastConnectedAt
    self.account = account
  }
}

/// Direct connections, as the host runs them.
public enum DirectStatus: Hashable, Sendable {
  case off
  /// `addresses` are what devices are told, the owner's first.
  case listening(port: Int, addresses: [DirectAddress])
  /// The port could not be opened: `port_in_use`, `not_permitted` or `other`.
  case failed(port: Int, reason: String)
}

/// How one relay is doing, by the host's account.
public struct RelayLink: Hashable, Sendable {
  /// `connecting`, `connected`, `retrying`, `conflict` or `refused`.
  public var state: String
  /// Why the last try ended, for `retrying` and `refused`.
  public var error: String?
}

/// One relay the host signs in to, by its region's id, such as `hk`.
public struct RelayRegionStatus: Hashable, Sendable, Identifiable {
  public var id: String
  public var url: String
  /// Fallback display name reported by the host's signed region list, if available.
  public var name: String?
  /// Optional localized display names keyed by BCP 47 language tag (e.g. `en`, `zh-CN`).
  public var names: [String: String]
  /// Host-measured round-trip latency in milliseconds, if measured.
  public var rtt: Int?
  /// Optional cloud relay tier group (`"official"` or `"community"`).
  public var group: RelayGroup?
  public var connection: RelayLink

  public init(
    id: String, url: String, name: String? = nil, names: [String: String] = [:], rtt: Int? = nil,
    group: RelayGroup? = nil, connection: RelayLink
  ) {
    self.id = id
    self.url = url
    self.name = name
    self.names = names
    self.rtt = rtt
    self.group = group
    self.connection = connection
  }

  /// Effective relay pool tier (`main` for `"main"`, `.official` when declared, else `.community`).
  public var effectiveGroup: RelayPoolTier {
    if id == "main" { return .main }
    return group == .official ? .official : .community
  }

  /// Localized display name using host-provided localized names when available, falling back to
  /// `name`; nil when the host omitted display labels.
  public func localizedName(for language: String? = nil) -> String? {
    guard let fallback = name, !fallback.isEmpty else { return nil }
    return RelayRegions.localizedName(fallback: fallback, names: names, language: language)
  }

  static func parseList(_ value: JSONValue?) -> [RelayRegionStatus]? {
    guard case .array(let relays)? = value else { return nil }
    return relays.compactMap { item in
      guard let id = item["id"]?.stringValue else { return nil }
      let connObj = item["connection"]
      let state = connObj?["state"]?.stringValue ?? (item["connected"]?.boolValue == true ? "connected" : "idle")
      var localizedNames: [String: String] = [:]
      if case .object(let rawNames)? = item["names"] {
        for (locale, val) in rawNames {
          if let label = val.stringValue, !label.isEmpty { localizedNames[locale] = label }
        }
      }
      let rtt = item["rtt"]?.numberValue.flatMap { GeometrySafety.finiteInt($0, rounding: .toNearestOrAwayFromZero) }
      let group = item["group"]?.stringValue.flatMap(RelayGroup.init(rawValue:))
      return RelayRegionStatus(
        id: id,
        url: item["url"]?.stringValue ?? "",
        name: item["name"]?.stringValue,
        names: localizedNames,
        rtt: rtt,
        group: group,
        connection: RelayLink(state: state, error: connObj?["error"]?.stringValue))
    }
  }
}

/// The Kettu relay as the host reports it.
public enum RelayReport: Hashable, Sendable {
  case off
  /// The host is signed in to no Kettu account.
  case signedOut
  case on([RelayRegionStatus])

  /// One state for the whole relay: connected once any relay is, else how the others do.
  public var summary: String {
    switch self {
    case .off: return "off"
    case .signedOut: return "signed_out"
    case .on(let relays):
      let states = relays.map(\.connection.state)
      if states.contains("connected") { return "connected" }
      if states.contains("conflict") { return "conflict" }
      if states.contains(where: { $0 == "retrying" || $0 == "refused" }) { return "failed" }
      return "connecting"
    }
  }
}

/// One self-hosted relay entry as the host's Settings show it.
public struct OwnRelayReport: Hashable, Sendable {
  /// Stable self-hosted relay ID on multi-relay hosts (`nil` on legacy single-own hosts).
  public var id: String?
  /// Optional user-assigned friendly display name (`nil` when unnamed).
  public var name: String?
  public var url: String
  /// Whether this saved self-hosted relay is enabled in the host chain (defaults to true).
  public var enabled: Bool
  /// Its certificate is trusted by its pin alone.
  public var pinned: Bool
  /// The relay program's version, nil until it says.
  public var version: String?
  /// The host's round trip to it in milliseconds, nil before the first.
  public var rtt: Int?
  /// It serves the web client.
  public var web: Bool
  /// The access key's last four characters; never the key.
  public var keyEnd: String?
  /// The host's own-relay control connection status when reported independently of Kettu's relays.
  public var connection: RelayLink?
  /// Optional advertised features reported by the relay's `GET /v1` (e.g., `["webhooks", "web"]`).
  public var features: [String]?

  init?(json: JSONValue?) {
    guard let json, let url = json["url"]?.stringValue else { return nil }
    id = json["id"]?.stringValue
    name = json["name"]?.stringValue
    self.url = url
    enabled = json["enabled"]?.boolValue ?? true
    pinned = json["pinned"]?.boolValue ?? false
    version = json["version"]?.stringValue
    rtt = json["rtt"]?.numberValue.flatMap { GeometrySafety.finiteInt($0, rounding: .toNearestOrAwayFromZero) }
    web = json["web"]?.boolValue ?? false
    keyEnd = json["keyEnd"]?.stringValue
    if let conn = json["connection"], let state = conn["state"]?.stringValue {
      connection = RelayLink(state: state, error: conn["error"]?.stringValue)
    }
    if case .array(let list)? = json["features"] {
      features = list.compactMap(\.stringValue)
    }
  }

  public init(
    url: String,
    pinned: Bool,
    version: String?,
    rtt: Int?,
    web: Bool,
    keyEnd: String?,
    connection: RelayLink? = nil,
    id: String? = nil,
    name: String? = nil,
    enabled: Bool = true,
    features: [String]? = nil
  ) {
    self.id = id
    self.name = name
    self.url = url
    self.enabled = enabled
    self.pinned = pinned
    self.version = version
    self.rtt = rtt
    self.web = web
    self.keyEnd = keyEnd
    self.connection = connection
    self.features = features
  }
}

/// How checking the owner's own relay ended, before the host adds or switches to it.
public enum OwnRelayCheck: Hashable, Sendable {
  case ok(url: String, pin: String?, version: String?, id: String? = nil, features: [String]? = nil)
  case failed(OwnRelayProblem)
}

/// Why the owner's own relay did not pass its check.
public enum OwnRelayProblem: String, Hashable, Sendable {
  /// Not an origin the owner's relay may be at.
  case address
  /// Under Kettu's own domains.
  case kettu
  /// Plain http to a relay not on the host.
  case http
  /// No access key given, or not one.
  case key
  /// Nothing answered at the address.
  case unreachable
  /// Its certificate is not valid, or not the pinned one.
  case certificate
  /// It answered, but not as a Kettu relay.
  case notKettu = "not_kettu"
  /// A Kettu relay of another protocol.
  case `protocol`
  /// A Kettu relay that takes no access key, as Kettu's own.
  case noAccessKey = "no_access_key"
  /// It refused the key.
  case keyRefused = "key_refused"
  /// A self-hosted relay with this URL is already configured on the host.
  case duplicate
  /// Maximum saved (8) or enabled (5) self-hosted relays reached.
  case limitReached = "limit_reached"
  /// Referenced self-hosted relay ID does not exist.
  case notFound = "not_found"
  /// Display name exceeds bounds or contains control characters.
  case invalidName = "invalid_name"
  /// A reason this side does not know.
  case other
}

/// Remote access as the host's Settings show it.
public struct RemoteAccessStatus: Hashable, Sendable {
  /// `off`, `starting`, `on` or `failed`.
  public var state: String
  /// The name devices show for the host: the owner's, or the system's.
  public var hostName: String
  public var systemName: String
  public var devices: [PairedDevice]
  /// The devices with a session open now.
  public var online: [String]
  /// The key is kept in a file only the user can read, without the system's encryption.
  public var plainTextKey: Bool
  /// A service that starts with the computer, as the daemon.
  public var service: Bool
  public var direct: DirectStatus
  /// Nil from older daemons.
  public var relay: RelayReport?
  /// The owner's primary own relay while in use; its connection is reported independently when present.
  public var ownRelay: OwnRelayReport?
  /// Multi-relay: all saved self-hosted relay reports in host order (nil on legacy hosts).
  public var ownRelays: [OwnRelayReport]?
  /// Multi-relay: active host routing mode (`priority` or `auto`).
  public var relayMode: RelayRoutingMode?
  /// Multi-relay: host slot order (`"official"`, `"community"`, `"own:<id>"`).
  public var relayOrder: [String]?
  /// Multi-relay: whether the paid Official Relay (Pro) pool is enabled.
  public var officialRelayEnabled: Bool?
  /// Multi-relay: whether the Community Sponsored Pool is enabled.
  public var communityRelayEnabled: Bool?
  /// Multi-relay: paid Official Relay (Pro) region connections.
  public var officialRelays: [RelayRegionStatus]?
  /// Multi-relay: Community Sponsored Pool and fallback main relay connections.
  public var communityRelays: [RelayRegionStatus]?
  /// Multi-relay: every usable cloud region from the signed list with connection state and RTT.
  public var availableRelays: [RelayRegionStatus]?
  /// The Kettu account the host is signed in to; nil for none, and from hosts before it.
  public var account: String?

  /// Effective summary across both cloud relays and enabled self-hosted relays.
  public var relaySummary: String? {
    guard let relay else { return nil }
    var states: [String] = []
    if case .on(let relays) = relay {
      states.append(contentsOf: relays.map(\.connection.state))
    }
    let activeOwn: [OwnRelayReport]
    if let ownRelays, !ownRelays.isEmpty {
      activeOwn = ownRelays.filter(\.enabled)
    } else if let ownRelay {
      activeOwn = [ownRelay]
    } else {
      activeOwn = []
    }
    for own in activeOwn {
      if let state = own.connection?.state { states.append(state) }
    }
    if states.isEmpty && !activeOwn.isEmpty {
      return activeOwn.contains(where: { $0.rtt != nil }) ? "connected" : "connecting"
    }
    if states.contains("connected") { return "connected" }
    if states.contains("conflict") { return "conflict" }
    if states.contains(where: { $0 == "retrying" || $0 == "refused" }) { return "failed" }
    if !states.isEmpty { return "connecting" }
    return relay.summary
  }

  /// Whether a device belongs to another account than the host's: both set, and not the same. It
  /// cannot connect until the host signs in to that account again.
  public func isOtherAccount(_ device: PairedDevice) -> Bool {
    guard let mine = account, let theirs = device.account else { return false }
    return mine != theirs
  }

  /// Paired devices on this account that are currently offline, excluding `excludingDeviceId` when provided.
  public func offlinePairedDevices(excluding excludingDeviceId: String? = nil) -> [PairedDevice] {
    let onlineIds = Set(online)
    return devices.filter { device in
      device.id != excludingDeviceId && !isOtherAccount(device) && !onlineIds.contains(device.id)
    }
  }
}

/// Evaluates whether disabling one relay on a dual-relay host risks stranding offline paired devices.
public struct RelayDisableWarning: Hashable, Sendable {
  /// Which relay is about to be turned off on a dual-relay host.
  public enum Target: Hashable, Sendable {
    case official
    case own
  }

  public var target: Target
  public var offlineDevices: [PairedDevice]

  public init(target: Target, offlineDevices: [PairedDevice]) {
    self.target = target
    self.offlineDevices = offlineDevices
  }

  /// Returns a warning when both official and own relays are currently enabled and at least one
  /// paired device (excluding `currentDeviceId`) is offline.
  public static func evaluate(
    target: Target,
    officialEnabled: Bool,
    ownEnabled: Bool,
    status: RemoteAccessStatus,
    excluding currentDeviceId: String? = nil
  ) -> RelayDisableWarning? {
    guard officialEnabled && ownEnabled else { return nil }
    let offline = status.offlinePairedDevices(excluding: currentDeviceId)
    guard !offline.isEmpty else { return nil }
    return RelayDisableWarning(target: target, offlineDevices: offline)
  }
}

extension RemoteAccessStatus: Decodable {
  private enum Keys: String, CodingKey {
    case state, hostName, systemName, devices, online, plainTextKey, service, direct, relay, account
  }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: Keys.self)
    state = try container.decode(String.self, forKey: .state)
    hostName = try container.decode(String.self, forKey: .hostName)
    systemName = try container.decodeIfPresent(String.self, forKey: .systemName) ?? hostName
    devices = try container.decode([PairedDevice].self, forKey: .devices)
    online = try container.decode([String].self, forKey: .online)
    plainTextKey = try container.decodeIfPresent(Bool.self, forKey: .plainTextKey) ?? false
    service = try container.decodeIfPresent(Bool.self, forKey: .service) ?? false
    account = try? container.decodeIfPresent(String.self, forKey: .account)
    let direct = try container.decode(JSONValue.self, forKey: .direct)
    switch direct["state"]?.stringValue {
    case "listening":
      self.direct = .listening(
        port: direct["port"]?.intValue ?? 0,
        addresses: (try? (direct["addresses"] ?? []).decode(as: [DirectAddress].self)) ?? [])
    case "failed":
      self.direct = .failed(port: direct["port"]?.intValue ?? 0, reason: direct["reason"]?.stringValue ?? "other")
    default: self.direct = .off
    }
    let relay = try container.decodeIfPresent(JSONValue.self, forKey: .relay)
    ownRelay = OwnRelayReport(json: relay?["own"])
    if case .array(let rawOwnList)? = relay?["ownRelays"] {
      ownRelays = rawOwnList.compactMap(OwnRelayReport.init(json:))
    } else {
      ownRelays = nil
    }
    relayMode = relay?["mode"]?.stringValue.flatMap(RelayRoutingMode.init(rawValue:))
    if case .array(let rawOrder)? = relay?["order"] {
      relayOrder = rawOrder.compactMap(\.stringValue)
    } else {
      relayOrder = nil
    }
    officialRelayEnabled = relay?["officialEnabled"]?.boolValue
    communityRelayEnabled = relay?["communityEnabled"]?.boolValue
    officialRelays = RelayRegionStatus.parseList(relay?["officialRelays"])
    communityRelays = RelayRegionStatus.parseList(relay?["communityRelays"])
    availableRelays = RelayRegionStatus.parseList(relay?["available"])
    switch relay?["state"]?.stringValue {
    case "off": self.relay = .off
    case "signed_out": self.relay = .signedOut
    case "on":
      self.relay = .on(RelayRegionStatus.parseList(relay?["relays"]) ?? [])
    default: self.relay = nil
    }
  }
}

/// What a device did on the host: when, what, and which session or project, never content.
public struct DeviceActivity: Codable, Hashable, Sendable {
  /// Unix milliseconds.
  public var at: Double
  /// `paired`, `connected`, `renamed`, `removed`, `session-created`, `session-archived`,
  /// `session-deleted`, `terminal-opened` or `terminal-closed`.
  public var kind: String
  /// A rename's names, and who renamed: `owner` or `device`.
  public var from: String?
  public var to: String?
  /// For a rename, `owner` or `device`; for a removal, `owner`, `unseen` or `reset`.
  public var by: String?
  /// A session's title then, nil while it had none.
  public var title: String?
  public var sessionId: String?
  public var projectPath: String?
}

/// The device whose secret checked out, as its hello describes it, for the owner to add or not.
public struct PairingRequest: Codable, Hashable, Sendable {
  public var name: String
  public var model: String
  public var kind: String
  public var platform: String
  /// Its key is a paired device's already, which adding replaces.
  public var known: Bool
}

/// A pairing code's progress, for the device that opened it.
public enum HostPairing: Hashable, Sendable {
  case waiting(link: String, expiresAt: Double)
  case confirm(PairingRequest, code: String? = nil)
  case added(PairedDevice)
  /// `expired`, `attempts`, `rejected`, `closed`, `replaced` or `stopped`.
  case void(reason: String)

  public init?(json: JSONValue) {
    switch json["state"]?.stringValue {
    case "waiting":
      guard let link = json["link"]?.stringValue, let expiresAt = json["expiresAt"]?.numberValue else { return nil }
      self = .waiting(link: link, expiresAt: expiresAt)
    case "confirm":
      guard let device = try? (json["device"] ?? .null).decode(as: PairingRequest.self) else { return nil }
      let code = json["code"]?.stringValue.flatMap { value in
        value.count == 6 && value.allSatisfy(\.isASCII) && value.allSatisfy(\.isNumber) ? value : nil
      }
      self = .confirm(device, code: code)
    case "added":
      guard let device = try? (json["device"] ?? .null).decode(as: PairedDevice.self) else { return nil }
      self = .added(device)
    case "void":
      guard let reason = json["reason"]?.stringValue else { return nil }
      self = .void(reason: reason)
    default: return nil
    }
  }
}

/// A device of the owner's account asking to join a host, as every welcomed device of the host
/// hears of it, so any of them can answer.
public struct DiscoveryRequest: Hashable, Sendable, Identifiable {
  public enum State: Hashable, Sendable {
    case confirm(DiscoveryConfirm)
    /// `added`, `rejected`, `cancelled`, `expired` or `stopped`; `answeredOn` names the paired
    /// device whose answer counted, nil when the host's own window answered.
    case closed(reason: String, answeredOn: String?)
  }

  public var requestId: Int
  public var state: State

  public var id: Int { requestId }

  public init(requestId: Int, state: State) {
    self.requestId = requestId
    self.state = state
  }

  /// The event a host's message carries, nil when it is not one.
  public init?(json: JSONValue) {
    guard let requestId = json["requestId"]?.intValue, requestId >= 1, let request = json["request"] else {
      return nil
    }
    switch request["state"]?.stringValue {
    case "closed":
      guard let reason = request["reason"]?.stringValue, !reason.isEmpty else { return nil }
      self.init(
        requestId: requestId,
        state: .closed(reason: reason, answeredOn: request["answeredOn"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 })
      )
    case "confirm":
      guard let confirm = DiscoveryConfirm(json: request) else { return nil }
      self.init(requestId: requestId, state: .confirm(confirm))
    default: return nil
    }
  }

  public var confirm: DiscoveryConfirm? {
    if case .confirm(let confirm) = state { confirm } else { nil }
  }
}

/// What a waiting request shows: the asking device, the code both its screen and the host's show,
/// and when it ends.
public struct DiscoveryConfirm: Hashable, Sendable {
  public var device: PairingRequest
  public var code: String
  /// Unix milliseconds.
  public var startedAt: Double
  public var expiresAt: Double
  /// How long it had left when the host sent it, for a reader whose clock is not the host's; nil
  /// from a host that does not say.
  public var remainingMs: Double?
  /// The asking device's user confirmed the code; Add waits for it.
  public var deviceConfirmed: Bool
  /// The exchange's hash and nonces, from which a group's code is worked out; nil from a host
  /// that sends none.
  public var transcript: DiscoveryTranscript?
  /// The computers the asking device connects at once, this one among them.
  public var group: PairGroup?

  public init(
    device: PairingRequest, code: String, startedAt: Double, expiresAt: Double, remainingMs: Double? = nil,
    deviceConfirmed: Bool, transcript: DiscoveryTranscript? = nil, group: PairGroup? = nil
  ) {
    self.device = device
    self.code = code
    self.startedAt = startedAt
    self.expiresAt = expiresAt
    self.remainingMs = remainingMs
    self.deviceConfirmed = deviceConfirmed
    self.transcript = transcript
    self.group = group
  }

  /// When it ends on this device's clock, in milliseconds, for a request that came at `arrived`:
  /// from the time it had left, or by the host's own time when the host does not say.
  public func endsAt(arrived: Date) -> Double {
    guard let remainingMs else { return expiresAt }
    return arrived.timeIntervalSince1970 * 1000 + min(remainingMs, max(0, expiresAt - startedAt))
  }

  init?(json: JSONValue) {
    guard let device = try? (json["device"] ?? .null).decode(as: PairingRequest.self),
      let code = json["code"]?.stringValue, code.count == 6, code.allSatisfy(\.isASCII), code.allSatisfy(\.isNumber),
      let startedAt = json["startedAt"]?.numberValue, let expiresAt = json["expiresAt"]?.numberValue
    else { return nil }
    self.init(
      device: device, code: code, startedAt: startedAt, expiresAt: expiresAt,
      remainingMs: json["remainingMs"]?.numberValue.flatMap { $0 >= 0 ? $0 : nil },
      deviceConfirmed: json["deviceConfirmed"]?.boolValue ?? false,
      transcript: DiscoveryTranscript(json: json["transcript"]),
      group: json["group"].flatMap { PairGroup(json: $0) })
  }
}

/// How a device joined a host.
public enum JoinedVia: String, Hashable, Sendable {
  case code, account, ssh, reverse
}

/// A device that joined a host, as the host tells its other devices.
public struct JoinedDevice: Hashable, Sendable {
  public var id: String
  public var name: String
  public var platform: String?
  public var via: JoinedVia?

  public init(id: String, name: String, platform: String? = nil, via: JoinedVia? = nil) {
    self.id = id
    self.name = name
    self.platform = platform
    self.via = via
  }

  init?(json: JSONValue) {
    guard let id = json["device"]?["id"]?.stringValue, !id.isEmpty, let name = json["device"]?["name"]?.stringValue,
      !name.isEmpty
    else { return nil }
    self.init(
      id: id, name: name, platform: json["device"]?["platform"]?.stringValue,
      via: json["via"]?.stringValue.flatMap(JoinedVia.init(rawValue:)))
  }
}

// MARK: The host itself

/// The host's facts, and what it can do beyond its sessions.
public struct HostDetails: Codable, Hashable, Sendable {
  public var name: String
  public var version: String
  /// The system and its version, then the architecture, as "macOS 27.1 (arm64)".
  public var system: String
  /// Publishing artifacts, which the desktop app has and the daemon does not.
  public var sharing: Bool
  /// Updating Kettu from Settings, which the desktop app has and the daemon does not.
  public var updates: Bool
  /// 支持完整的远程更新生命周期状态与时机确认协议（`updates.confirm`）；旧版主机缺省。
  public var remoteUpdateFlow: Bool?
  /// Turning remote access off, which the desktop app allows and the daemon does not.
  public var remoteSwitch: Bool
  /// Resetting remote access to a new identity.
  public var remoteReset: Bool
  /// Choosing the owner's own relay; absent from hosts before it.
  public var ownRelay: Bool?
  /// Supporting independent official and own relay switches; absent from older hosts.
  public var dualRelay: Bool?
  /// Supporting multi-relay combinations (Official/Community pools + up to 5 own relays); absent from older hosts.
  public var multiRelay: Bool?
  /// Supporting host-side official relay speed testing (`remote.measureRelays`); absent from older hosts.
  public var relayMeasure: Bool?
  /// Listing a Windows host's drives with `paths.drives`; absent from hosts before it.
  public var drives: Bool?
  /// Reading the host's computer use state (`computer.status` and read-only `computerUse` in
  /// `settings.get`), which the desktop app has and the daemon does not; absent from older hosts.
  public var computerUse: Bool?
  /// The host's log folder path; absent from older hosts or hosts without file logs.
  public var logsPath: String?
  /// Reaching the host's diagnostics (`diagnostics.*` RPCs, `diagnostics.verboseUntil` and
  /// `diagnostics.changed` events); absent from hosts before it.
  public var diagnostics: Bool?
  /// Supports remote control of port forwards & file inbox (`forwards.*`, `inbox.status`, writable `allowUserForwards`/`inbox`).
  public var remoteDataControl: Bool?
  /// Supports remote E2EE Cloud Sync management (`sync.*`, `sync.changed`).
  public var configSync: Bool?
  /// Supports managed SSH Vault (`sshVault.*`, `ssh.*`); absent from older hosts.
  public var sshVault: Bool?
  /// Measuring and clearing Kettu's own files (`storage.*`); absent from older hosts.
  public var storage: Bool?
  /// Finding and bringing in sessions across the whole host (`sessions.discoverImportable`,
  /// `sessions.importBatch`); absent from older hosts.
  public var sessionImportV2: Bool?

  public init(
    name: String, version: String, system: String, sharing: Bool, updates: Bool, remoteUpdateFlow: Bool? = nil,
    remoteSwitch: Bool, remoteReset: Bool, ownRelay: Bool? = nil, dualRelay: Bool? = nil,
    multiRelay: Bool? = nil, relayMeasure: Bool? = nil, drives: Bool? = nil, computerUse: Bool? = nil,
    logsPath: String? = nil, diagnostics: Bool? = nil, remoteDataControl: Bool? = nil,
    configSync: Bool? = nil, sshVault: Bool? = nil, storage: Bool? = nil, sessionImportV2: Bool? = nil
  ) {
    self.name = name
    self.version = version
    self.system = system
    self.sharing = sharing
    self.updates = updates
    self.remoteUpdateFlow = remoteUpdateFlow
    self.remoteSwitch = remoteSwitch
    self.remoteReset = remoteReset
    self.ownRelay = ownRelay
    self.dualRelay = dualRelay
    self.multiRelay = multiRelay
    self.relayMeasure = relayMeasure
    self.drives = drives
    self.computerUse = computerUse
    self.logsPath = logsPath
    self.diagnostics = diagnostics
    self.remoteDataControl = remoteDataControl
    self.configSync = configSync
    self.sshVault = sshVault
    self.storage = storage
    self.sessionImportV2 = sessionImportV2
  }

  private enum CodingKeys: String, CodingKey {
    case name, version, system, sharing, updates, remoteUpdateFlow, remoteSwitch, remoteReset
    case ownRelay, dualRelay, multiRelay, relayMeasure, drives, computerUse, logsPath, diagnostics
    case remoteDataControl, configSync, sshVault, storage, sessionImportV2
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    name = try c.decode(String.self, forKey: .name)
    version = try c.decode(String.self, forKey: .version)
    system = try c.decode(String.self, forKey: .system)
    sharing = try c.decodeIfPresent(Bool.self, forKey: .sharing) ?? false
    updates = try c.decodeIfPresent(Bool.self, forKey: .updates) ?? false
    remoteUpdateFlow = try c.decodeIfPresent(Bool.self, forKey: .remoteUpdateFlow)
    remoteSwitch = try c.decodeIfPresent(Bool.self, forKey: .remoteSwitch) ?? false
    remoteReset = try c.decodeIfPresent(Bool.self, forKey: .remoteReset) ?? false
    ownRelay = try c.decodeIfPresent(Bool.self, forKey: .ownRelay)
    dualRelay = try c.decodeIfPresent(Bool.self, forKey: .dualRelay)
    multiRelay = try c.decodeIfPresent(Bool.self, forKey: .multiRelay)
    relayMeasure = try c.decodeIfPresent(Bool.self, forKey: .relayMeasure)
    drives = try c.decodeIfPresent(Bool.self, forKey: .drives)
    computerUse = try c.decodeIfPresent(Bool.self, forKey: .computerUse)
    logsPath = try c.decodeIfPresent(String.self, forKey: .logsPath)
    diagnostics = try c.decodeIfPresent(Bool.self, forKey: .diagnostics)
    remoteDataControl = try c.decodeIfPresent(Bool.self, forKey: .remoteDataControl)
    configSync = try c.decodeIfPresent(Bool.self, forKey: .configSync)
    sshVault = try c.decodeIfPresent(Bool.self, forKey: .sshVault)
    storage = try c.decodeIfPresent(Bool.self, forKey: .storage)
    sessionImportV2 = try c.decodeIfPresent(Bool.self, forKey: .sessionImportV2)
  }
}

/// 远程更新时机确认可选动作，与主机 `UpdateConfirmationAction` 协议严格一致。
public enum UpdateConfirmationAction: String, Codable, Hashable, Sendable, CaseIterable {
  /// 立即重启以安装更新。
  case now
  /// 等待正在运行的会话与终端命令完成后再重启。
  case whenIdle
  /// 取消本次更新或重启。
  case cancel
}

/// 主机更新器状态，覆盖旧版主机的基础状态以及新版主机的完整远程更新生命周期。
public struct HostUpdateStatus: Hashable, Sendable {
  public enum State: Hashable, Sendable {
    /// `development` or `unsupported`.
    case off(reason: String)
    /// Up to date, or not checked yet.
    case idle(checkedAt: Double?)
    case checking
    /// Found, not downloading; `install` updates in place, `link` points to a download.
    case available(version: String, mode: String, downloadURL: String?)
    case moving(version: String)
    case downloading(version: String, percent: Double)
    /// Downloaded and verified; `notes` are the release's highlights by language.
    case ready(version: String, notes: [String: [String]])
    case error(message: String)
  }

  /// 主机端统一的更新生命周期阶段；对未来新增的阶段值以 `.unknown` 兜底容错。
  public enum Phase: Hashable, Sendable {
    case off
    case idle
    case checking
    case available
    case moving
    case accepted
    case downloading
    case ready
    case awaitingConfirmation
    case waitingForIdle
    case awaitingHostConfirmation
    case restarting
    case cancelled
    case failed
    case unknown(String)

    public init(rawValue: String) {
      switch rawValue {
      case "off": self = .off
      case "idle": self = .idle
      case "checking": self = .checking
      case "available": self = .available
      case "moving": self = .moving
      case "accepted": self = .accepted
      case "downloading": self = .downloading
      case "ready": self = .ready
      case "awaiting_confirmation": self = .awaitingConfirmation
      case "waiting_for_idle": self = .waitingForIdle
      case "awaiting_host_confirmation": self = .awaitingHostConfirmation
      case "restarting": self = .restarting
      case "cancelled": self = .cancelled
      case "failed": self = .failed
      default: self = .unknown(rawValue)
      }
    }

    public var rawValue: String {
      switch self {
      case .off: "off"
      case .idle: "idle"
      case .checking: "checking"
      case .available: "available"
      case .moving: "moving"
      case .accepted: "accepted"
      case .downloading: "downloading"
      case .ready: "ready"
      case .awaitingConfirmation: "awaiting_confirmation"
      case .waitingForIdle: "waiting_for_idle"
      case .awaitingHostConfirmation: "awaiting_host_confirmation"
      case .restarting: "restarting"
      case .cancelled: "cancelled"
      case .failed: "failed"
      case .unknown(let value): value
      }
    }
  }

  /// 发起当前或最近一次更新操作的来源信息。
  public struct Initiator: Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
      case local
      case remote
      case unknown(String)

      public init(rawValue: String) {
        switch rawValue {
        case "local": self = .local
        case "remote": self = .remote
        default: self = .unknown(rawValue)
        }
      }

      public var rawValue: String {
        switch self {
        case .local: "local"
        case .remote: "remote"
        case .unknown(let value): value
        }
      }
    }

    public var kind: Kind
    /// 远程发起时对应的配对设备 ID；本地桌面发起时为 `nil`。
    public var deviceId: String?
    /// 远程发起时对应的设备显示名称；本地桌面发起时为 `nil`。
    public var deviceName: String?

    public init(kind: Kind, deviceId: String? = nil, deviceName: String? = nil) {
      self.kind = kind
      self.deviceId = deviceId
      self.deviceName = deviceName
    }

    /// 判断是否由当前设备发起。
    public func isThisDevice(_ currentDeviceId: String?) -> Bool {
      guard kind == .remote, let deviceId, let currentDeviceId else { return false }
      return deviceId == currentDeviceId
    }
  }

  /// 阻碍立即无感重启的运行中任务摘要。
  public struct BusySummary: Hashable, Sendable {
    /// 运行中的总会话数（包含活跃轮次、子代理及后台任务）。
    public var sessions: Int
    /// 可由 `whenIdle` 等待自然结束的工作会话数（活跃轮次与子代理）。
    public var waitableSessions: Int
    /// 正在运行前台命令的终端数。
    public var terminals: Int
    /// 桌面端编辑器中存在未保存修改的文件数。
    public var unsavedFiles: Int

    public init(sessions: Int = 0, waitableSessions: Int = 0, terminals: Int = 0, unsavedFiles: Int = 0) {
      self.sessions = sessions
      self.waitableSessions = waitableSessions
      self.terminals = terminals
      self.unsavedFiles = unsavedFiles
    }
  }

  /// 主机处于 `awaiting_confirmation` 时等待用户决策的确认请求。
  public struct ConfirmationRequest: Hashable, Sendable {
    public var requestId: String
    public var version: String?
    public var initiator: Initiator
    public var busy: BusySummary
    /// 主机允许本次请求执行的操作列表（仅在可等待且无未保存文件时包含 `whenIdle`）。
    public var choices: [UpdateConfirmationAction]
    /// 请求发出的 Unix 毫秒时间戳。
    public var requestedAt: Double

    public init(
      requestId: String, version: String? = nil, initiator: Initiator, busy: BusySummary,
      choices: [UpdateConfirmationAction], requestedAt: Double = 0
    ) {
      self.requestId = requestId
      self.version = version
      self.initiator = initiator
      self.busy = busy
      self.choices = choices
      self.requestedAt = requestedAt
    }

    /// 是否允许选择“等待空闲后重启”。
    public var allowsWhenIdle: Bool { choices.contains(.whenIdle) }
    /// 是否允许选择“立即重启”。
    public var allowsNow: Bool { choices.contains(.now) }
    /// 是否允许选择“取消”。
    public var allowsCancel: Bool { choices.contains(.cancel) }

    /// 只有发起本次远程更新的设备（或电脑桌面本地）可回答该确认请求。
    public func canAnswer(deviceId: String?) -> Bool {
      initiator.isThisDevice(deviceId)
    }
  }

  /// 主机处于 `awaiting_host_confirmation` 时等待本机操作系统原生弹窗确认的信息。
  public struct HostConfirmation: Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
      /// Windows 系统提权或安全确认（UAC / SmartScreen）。
      case windowsSystem
      /// macOS 将应用移入“应用程序”文件夹的管理员授权。
      case macosAuthorization
      case unknown(String)

      public init(rawValue: String) {
        switch rawValue {
        case "windows_system": self = .windowsSystem
        case "macos_authorization": self = .macosAuthorization
        default: self = .unknown(rawValue)
        }
      }

      public var rawValue: String {
        switch self {
        case .windowsSystem: "windows_system"
        case .macosAuthorization: "macos_authorization"
        case .unknown(let value): value
        }
      }
    }

    /// 主机平台标识（如 `win32`、`darwin`）。
    public var platform: String
    public var kind: Kind
    public var version: String?
    public var initiator: Initiator
    /// 进入系统确认等待的 Unix 毫秒时间戳。
    public var startedAt: Double

    public init(
      platform: String, kind: Kind, version: String? = nil, initiator: Initiator, startedAt: Double = 0
    ) {
      self.platform = platform
      self.kind = kind
      self.version = version
      self.initiator = initiator
      self.startedAt = startedAt
    }
  }

  /// 主机处于空闲等待重启阶段时剩余的活跃工作计数。
  public struct RestartWhenIdle: Hashable, Sendable {
    public var sessions: Int
    public var terminals: Int

    public init(sessions: Int, terminals: Int = 0) {
      self.sessions = sessions
      self.terminals = terminals
    }

    public var total: Int { sessions + terminals }
  }

  /// 更新或重启流程以取消或失败结束时的终态结果。
  public struct Outcome: Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
      case cancelled
      case failed
      case unknown(String)

      public init(rawValue: String) {
        switch rawValue {
        case "cancelled": self = .cancelled
        case "failed": self = .failed
        default: self = .unknown(rawValue)
        }
      }

      public var rawValue: String {
        switch self {
        case .cancelled: "cancelled"
        case .failed: "failed"
        case .unknown(let value): value
        }
      }
    }

    public enum Code: Hashable, Sendable {
      case userCancelled
      case initiatorDisconnected
      case permissionRevoked
      case downloadFailed
      case checkFailed
      case moveFailed
      case hostConfirmationCancelled
      case hostConfirmationFailed
      case installFailed
      case restartFailed
      case unsupported
      case unknown(String)

      public init(rawValue: String) {
        switch rawValue {
        case "user_cancelled": self = .userCancelled
        case "initiator_disconnected": self = .initiatorDisconnected
        case "permission_revoked": self = .permissionRevoked
        case "download_failed": self = .downloadFailed
        case "check_failed": self = .checkFailed
        case "move_failed": self = .moveFailed
        case "host_confirmation_cancelled": self = .hostConfirmationCancelled
        case "host_confirmation_failed": self = .hostConfirmationFailed
        case "install_failed": self = .installFailed
        case "restart_failed": self = .restartFailed
        case "unsupported": self = .unsupported
        default: self = .unknown(rawValue)
        }
      }

      public var rawValue: String {
        switch self {
        case .userCancelled: "user_cancelled"
        case .initiatorDisconnected: "initiator_disconnected"
        case .permissionRevoked: "permission_revoked"
        case .downloadFailed: "download_failed"
        case .checkFailed: "check_failed"
        case .moveFailed: "move_failed"
        case .hostConfirmationCancelled: "host_confirmation_cancelled"
        case .hostConfirmationFailed: "host_confirmation_failed"
        case .installFailed: "install_failed"
        case .restartFailed: "restart_failed"
        case .unsupported: "unsupported"
        case .unknown(let value): value
        }
      }
    }

    public enum Source: Hashable, Sendable {
      case local
      case remote
      case host
      case system
      case unknown(String)

      public init(rawValue: String) {
        switch rawValue {
        case "local": self = .local
        case "remote": self = .remote
        case "host": self = .host
        case "system": self = .system
        default: self = .unknown(rawValue)
        }
      }

      public var rawValue: String {
        switch self {
        case .local: "local"
        case .remote: "remote"
        case .host: "host"
        case .system: "system"
        case .unknown(let value): value
        }
      }
    }

    public var kind: Kind
    public var code: Code
    public var message: String?
    public var requestId: String?
    public var by: Source?
    public var at: Double

    public init(
      kind: Kind, code: Code, message: String? = nil, requestId: String? = nil, by: Source? = nil, at: Double = 0
    ) {
      self.kind = kind
      self.code = code
      self.message = message
      self.requestId = requestId
      self.by = by
      self.at = at
    }
  }

  public var state: State
  /// The running version.
  public var current: String
  /// `install` or `link`.
  public var mode: String
  /// 应用是否运行在只读卷上（仅 macOS install 模式需要先移动应用）。
  public var readOnly = false
  /// 更新后首次启动时记录的旧版本号。
  public var updatedFrom: String? = nil
  /// The version whose notice the owner put off with Not now; nil from older hosts.
  public var dismissed: String? = nil
  /// The download runs for Update, which restarts once it is ready.
  public var manual = false
  /// 等待任务空闲后自动重启时的剩余工作计数。
  public var restartWhenIdle: RestartWhenIdle? = nil
  /// 新版主机上报的统一生命周期阶段；旧版主机缺省。
  public var phase: Phase? = nil
  /// 当前活跃或最近结束的更新请求 ID。
  public var requestId: String? = nil
  /// 当前或最近一次更新操作的发起者。
  public var initiator: Initiator? = nil
  /// 等待用户选择更新时机时的确认详情。
  public var confirmation: ConfirmationRequest? = nil
  /// 等待主机端系统确认弹窗时的详情。
  public var hostConfirmation: HostConfirmation? = nil
  /// 取消或失败结束时的原因详情。
  public var outcome: Outcome? = nil
  /// 下载进度百分比（0-100），非下载阶段为 `nil`。
  public var progress: Double? = nil
  /// 错误是否源于移动应用到应用程序文件夹失败。
  public var moveFailed = false
  /// 错误是否源于仅用 GitHub 源且无法连接 GitHub。
  public var githubUnreachable = false
  /// 正在下载的新版本所替换的已就绪旧版本号。
  public var replaces: String? = nil

  public init(
    state: State, current: String, mode: String, readOnly: Bool = false, updatedFrom: String? = nil,
    dismissed: String? = nil, manual: Bool = false, restartWhenIdle: RestartWhenIdle? = nil, phase: Phase? = nil,
    requestId: String? = nil, initiator: Initiator? = nil, confirmation: ConfirmationRequest? = nil,
    hostConfirmation: HostConfirmation? = nil, outcome: Outcome? = nil, progress: Double? = nil,
    moveFailed: Bool = false, githubUnreachable: Bool = false, replaces: String? = nil
  ) {
    self.state = state
    self.current = current
    self.mode = mode
    self.readOnly = readOnly
    self.updatedFrom = updatedFrom
    self.dismissed = dismissed
    self.manual = manual
    self.restartWhenIdle = restartWhenIdle
    self.phase = phase
    self.requestId = requestId
    self.initiator = initiator
    self.confirmation = confirmation
    self.hostConfirmation = hostConfirmation
    self.outcome = outcome
    self.progress = progress
    self.moveFailed = moveFailed
    self.githubUnreachable = githubUnreachable
    self.replaces = replaces
  }

  /// 结合主机显式上报的 `phase` 与底层状态推导出的生效阶段，兼容旧版主机和未来未知阶段。
  public var effectivePhase: Phase {
    if let phase {
      if case .unknown = phase {
        // 遇到未来新增的未知阶段时，优先识别已知的结构化状态，否则保留 `.unknown` 供调用方安全回退。
        if hostConfirmation != nil { return .awaitingHostConfirmation }
        if confirmation != nil { return .awaitingConfirmation }
        if restartWhenIdle != nil { return .waitingForIdle }
        return phase
      }
      return phase
    }
    if case .off = state { return .off }
    if hostConfirmation != nil { return .awaitingHostConfirmation }
    if confirmation != nil { return .awaitingConfirmation }
    if restartWhenIdle != nil { return .waitingForIdle }
    if let outcome { return outcome.kind == .failed ? .failed : .cancelled }
    switch state {
    case .off: return .off
    case .idle: return .idle
    case .checking: return .checking
    case .available: return .available
    case .moving: return .moving
    case .downloading: return .downloading
    case .ready: return .ready
    case .error: return .failed
    }
  }

  /// 目标更新版本号（若当前存在可用、下载中、就绪、移动中或待确认的版本）。
  public var targetVersion: String? {
    if let version = confirmation?.version, !version.isEmpty { return version }
    if let version = hostConfirmation?.version, !version.isEmpty { return version }
    switch state {
    case .available(let version, _, _), .moving(let version), .downloading(let version, _), .ready(let version, _):
      return version.isEmpty ? nil : version
    default:
      return nil
    }
  }

  /// 当前下载进度（0-100），非下载状态时返回 `nil`。
  public var downloadPercent: Double? {
    if let progress { return min(max(progress, 0), 100) }
    if case .downloading(_, let percent) = state { return min(max(percent, 0), 100) }
    return nil
  }

  /// 当前设备是否有权取消进行中的下载、确认请求或空闲等待，校验规则与主机端 `host-admin.ts` 一致。
  public func canCancel(deviceId: String?) -> Bool {
    if case .downloading = state { return true }
    if let confirmation {
      return confirmation.canAnswer(deviceId: deviceId)
    }
    if restartWhenIdle != nil {
      if let initiator, initiator.kind == .remote {
        return initiator.isThisDevice(deviceId)
      }
      return true
    }
    return false
  }
}

extension HostUpdateStatus: Decodable {
  private enum Keys: String, CodingKey {
    case state, current, mode, readOnly, updatedFrom, dismissed, restartWhenIdle
    case phase, requestId, initiator, confirmation, hostConfirmation, outcome, progress
  }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: Keys.self)
    current = try container.decode(String.self, forKey: .current)
    mode = try container.decodeIfPresent(String.self, forKey: .mode) ?? "install"
    readOnly = (try? container.decodeIfPresent(Bool.self, forKey: .readOnly)) ?? false
    updatedFrom = try? container.decodeIfPresent(String.self, forKey: .updatedFrom)
    dismissed = try? container.decodeIfPresent(String.self, forKey: .dismissed)
    if let idleJSON = try? container.decodeIfPresent(JSONValue.self, forKey: .restartWhenIdle),
      idleJSON != .null, let sessions = idleJSON["sessions"]?.intValue
    {
      restartWhenIdle = RestartWhenIdle(sessions: sessions, terminals: idleJSON["terminals"]?.intValue ?? 0)
    }
    if let phaseName = try? container.decodeIfPresent(String.self, forKey: .phase) {
      phase = Phase(rawValue: phaseName)
    }
    requestId = try? container.decodeIfPresent(String.self, forKey: .requestId)
    if let initiatorJSON = try? container.decodeIfPresent(JSONValue.self, forKey: .initiator) {
      initiator = Self.decodeInitiator(initiatorJSON)
    }
    if let confirmationJSON = try? container.decodeIfPresent(JSONValue.self, forKey: .confirmation) {
      confirmation = Self.decodeConfirmation(confirmationJSON)
    }
    if let hostConfirmationJSON = try? container.decodeIfPresent(JSONValue.self, forKey: .hostConfirmation) {
      hostConfirmation = Self.decodeHostConfirmation(hostConfirmationJSON)
    }
    if let outcomeJSON = try? container.decodeIfPresent(JSONValue.self, forKey: .outcome) {
      outcome = Self.decodeOutcome(outcomeJSON)
    }
    progress = try? container.decodeIfPresent(Double.self, forKey: .progress)

    let state = try container.decode(JSONValue.self, forKey: .state)
    manual = state["manual"] == .bool(true)
    moveFailed = state["move"] == .bool(true)
    githubUnreachable = state["githubUnreachable"] == .bool(true)
    replaces = state["replaces"]?.stringValue
    let version = state["version"]?.stringValue ?? ""
    switch state["kind"]?.stringValue {
    case "off": self.state = .off(reason: state["reason"]?.stringValue ?? "unsupported")
    case "checking": self.state = .checking
    case "available":
      self.state = .available(
        version: version, mode: state["mode"]?.stringValue ?? "install", downloadURL: state["downloadUrl"]?.stringValue)
    case "moving": self.state = .moving(version: version)
    case "downloading": self.state = .downloading(version: version, percent: state["percent"]?.numberValue ?? 0)
    case "ready":
      self.state = .ready(
        version: version, notes: (try? (state["notes"] ?? [:]).decode(as: [String: [String]].self)) ?? [:])
    case "error": self.state = .error(message: state["message"]?.stringValue ?? "")
    default: self.state = .idle(checkedAt: state["checkedAt"]?.numberValue)
    }
  }

  private static func decodeInitiator(_ json: JSONValue) -> Initiator? {
    guard json != .null, let kindName = json["kind"]?.stringValue else { return nil }
    return Initiator(
      kind: Initiator.Kind(rawValue: kindName),
      deviceId: json["deviceId"]?.stringValue,
      deviceName: json["deviceName"]?.stringValue)
  }

  private static func decodeBusy(_ json: JSONValue?) -> BusySummary {
    guard let json, json != .null else { return BusySummary() }
    return BusySummary(
      sessions: json["sessions"]?.intValue ?? 0,
      waitableSessions: json["waitableSessions"]?.intValue ?? 0,
      terminals: json["terminals"]?.intValue ?? 0,
      unsavedFiles: json["unsavedFiles"]?.intValue ?? 0)
  }

  private static func decodeConfirmation(_ json: JSONValue) -> ConfirmationRequest? {
    guard json != .null, let requestId = json["requestId"]?.stringValue, !requestId.isEmpty,
      let initiator = json["initiator"].flatMap(decodeInitiator)
    else { return nil }
    let choices: [UpdateConfirmationAction] =
      if case .array(let items) = json["choices"] {
        items.compactMap { $0.stringValue.flatMap(UpdateConfirmationAction.init(rawValue:)) }
      } else {
        []
      }
    return ConfirmationRequest(
      requestId: requestId,
      version: json["version"]?.stringValue,
      initiator: initiator,
      busy: decodeBusy(json["busy"]),
      choices: choices,
      requestedAt: json["requestedAt"]?.numberValue ?? 0)
  }

  private static func decodeHostConfirmation(_ json: JSONValue) -> HostConfirmation? {
    guard json != .null, let platform = json["platform"]?.stringValue, let kindName = json["kind"]?.stringValue,
      let initiator = json["initiator"].flatMap(decodeInitiator)
    else { return nil }
    return HostConfirmation(
      platform: platform,
      kind: HostConfirmation.Kind(rawValue: kindName),
      version: json["version"]?.stringValue,
      initiator: initiator,
      startedAt: json["startedAt"]?.numberValue ?? 0)
  }

  private static func decodeOutcome(_ json: JSONValue) -> Outcome? {
    guard json != .null, let kindName = json["kind"]?.stringValue, let codeName = json["code"]?.stringValue else {
      return nil
    }
    return Outcome(
      kind: Outcome.Kind(rawValue: kindName),
      code: Outcome.Code(rawValue: codeName),
      message: json["message"]?.stringValue,
      requestId: json["requestId"]?.stringValue,
      by: json["by"]?.stringValue.map(Outcome.Source.init(rawValue:)),
      at: json["at"]?.numberValue ?? 0)
  }
}

/// What `paths.complete` lists: the entries of a folder on the host that start as typed.
public struct PathCompletion: Codable, Hashable, Sendable {
  public struct Entry: Codable, Hashable, Sendable {
    public var name: String
    /// `folder` or `file`.
    public var kind: String
    public var executable: Bool
    /// A folder that holds a Git repository; hosts before it was added leave it out.
    public var repo: Bool?
  }

  public struct Exact: Codable, Hashable, Sendable {
    public var kind: String
    public var executable: Bool
  }

  /// The folder the typed path's last part is looked up in, absolute and normalized.
  public var folder: String
  public var entries: [Entry]
  /// Whether the typed path itself exists, and what it is.
  public var exact: Exact?
}

// MARK: Diagnostics

/// Steps to reproduce being recorded on the host, in Unix milliseconds.
public struct ReportRecording: Codable, Hashable, Sendable {
  public var startedAt: Double
  public var endsAt: Double

  public init(startedAt: Double, endsAt: Double) {
    self.startedAt = startedAt
    self.endsAt = endsAt
  }

  /// Formats elapsed recording time as `m:ss`, clamped to `0:00` if clocks differ.
  public func elapsedText(at nowMs: Double) -> String {
    let elapsedMs = nowMs - startedAt
    let totalSeconds = elapsedMs.isFinite ? max(0, Int(floor(elapsedMs / 1000))) : 0
    let minutes = totalSeconds / 60
    let seconds = totalSeconds % 60
    return "\(minutes):\(seconds < 10 ? "0" : "")\(seconds)"
  }
}

/// A finished recording's time span in Unix milliseconds, matching a `span` report range.
public struct RecordedSpan: Codable, Hashable, Sendable {
  public var from: Double
  public var to: Double

  public init(from: Double, to: Double) {
    self.from = from
    self.to = to
  }
}

/// A debug run's open local ports on the host, as reported in diagnostics status.
public struct HostDebugStatus: Hashable, Sendable {
  /// The renderer's Chrome DevTools Protocol port, pipe, failure, or nil until known.
  public enum CDP: Hashable, Sendable {
    case port(Int)
    case pipe
    case failed
  }

  /// One process's Node.js inspector listening on 127.0.0.1.
  public struct Inspector: Codable, Hashable, Sendable, Identifiable {
    public var name: String
    public var url: String

    public var id: String { name }

    public init(name: String, url: String) {
      self.name = name
      self.url = url
    }
  }

  public var on: Bool
  public var cdp: CDP?
  public var inspectors: [Inspector]
  public var file: String?

  public init(on: Bool = false, cdp: CDP? = nil, inspectors: [Inspector] = [], file: String? = nil) {
    self.on = on
    self.cdp = cdp
    self.inspectors = inspectors
    self.file = file
  }

  public static let off = HostDebugStatus()

  /// Loopback address when `cdp` is a numeric port; nil otherwise.
  public var cdpAddress: String? {
    if case .port(let port) = cdp { "127.0.0.1:\(port)" } else { nil }
  }
}

extension HostDebugStatus: Codable {
  private enum Keys: String, CodingKey { case on, cdp, inspectors, file }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: Keys.self)
    on = try container.decode(Bool.self, forKey: .on)
    if let rawCDP = try container.decodeIfPresent(JSONValue.self, forKey: .cdp) {
      switch rawCDP {
      case .int(let port): cdp = .port(port)
      case .double(let value): cdp = Int(exactly: value).map(CDP.port)
      case .string("pipe"): cdp = .pipe
      case .string("failed"): cdp = .failed
      default: cdp = nil
      }
    } else {
      cdp = nil
    }
    inspectors = (try? container.decodeIfPresent([Inspector].self, forKey: .inspectors)) ?? []
    file = try? container.decodeIfPresent(String.self, forKey: .file)
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.container(keyedBy: Keys.self)
    try container.encode(on, forKey: .on)
    switch cdp {
    case .port(let port): try container.encode(port, forKey: .cdp)
    case .pipe: try container.encode("pipe", forKey: .cdp)
    case .failed: try container.encode("failed", forKey: .cdp)
    case nil: try container.encodeNil(forKey: .cdp)
    }
    try container.encode(inspectors, forKey: .inspectors)
    try container.encode(file, forKey: .file)
  }
}

/// The host's live diagnostics state and which diagnostics actions this host supports. Turning
/// debug mode on stays strictly local on the host computer itself and is never exposed remotely.
public struct HostDiagnosticsStatus: Codable, Hashable, Sendable {
  public var recording: ReportRecording?
  public var debug: HostDebugStatus
  public var canRecord: Bool
  public var canClearVerbose: Bool
  public var canRestartNormally: Bool

  public init(
    recording: ReportRecording? = nil, debug: HostDebugStatus = .off, canRecord: Bool = false,
    canClearVerbose: Bool = false, canRestartNormally: Bool = false
  ) {
    self.recording = recording
    self.debug = debug
    self.canRecord = canRecord
    self.canClearVerbose = canClearVerbose
    self.canRestartNormally = canRestartNormally
  }

  /// Whether the DevTools Protocol row should appear when debug mode is on.
  public var showsCDP: Bool { debug.cdp != nil || canRestartNormally }

  /// Whether the debug ports list has any rows to show.
  public var showsDebugPorts: Bool { debug.on && (showsCDP || !debug.inspectors.isEmpty) }
}

/// Answer to `diagnostics.stopRecording`: updated diagnostics state and the recorded span, if any.
public struct DiagnosticsStopRecordingResult: Codable, Hashable, Sendable {
  public var status: HostDiagnosticsStatus
  public var span: RecordedSpan?

  public init(status: HostDiagnosticsStatus, span: RecordedSpan? = nil) {
    self.status = status
    self.span = span
  }
}

// MARK: Problem reports

/// What a problem report covers: a named range ending now, or the span of a recording.
public enum ReportRange: Hashable, Sendable {
  case hour
  case today
  case twoDays
  case span(from: Double, to: Double)

  /// Named ranges offered in the problem report form.
  public static let namedCases: [ReportRange] = [.hour, .today, .twoDays]

  var json: JSONValue {
    switch self {
    case .hour: ["kind": "hour"]
    case .today: ["kind": "today"]
    case .twoDays: ["kind": "twoDays"]
    case .span(let from, let to):
      ["kind": "span", "from": Self.wholeMilliseconds(from), "to": Self.wholeMilliseconds(to)]
    }
  }

  private static func wholeMilliseconds(_ ms: Double) -> JSONValue {
    let rounded = ms.rounded()
    return Int(exactly: rounded).map(JSONValue.int) ?? .double(rounded)
  }
}

/// What a report may add to the host's logs, each off unless chosen.
public enum ReportExtra: String, Sendable, CaseIterable {
  case titles, messages, verbose, dumps
}

/// A bundle the host built with its own logs, kept there a while for `submitReport`.
public struct DeviceReport: Hashable, Sendable {
  public struct File: Codable, Hashable, Sendable {
    public var path: String
    public var size: Int
  }

  public var files: [File]
  /// The zip's size in bytes.
  public var size: Int
  public var ref: String
  public var zip: Data
}

/// Why the host built no bundle: `too_large` or `failed`.
public struct ReportNotBuilt: Error, Hashable, Sendable {
  public var reason: String
}

/// A submitted report's id, as `KR-` and six characters, to put in an issue.
public struct SubmittedReport: Hashable, Sendable {
  public var id: String
  public var version: String
  public var system: String
}

/// Why the host could not submit a report: `too_large`, `rate_limited`, `unauthorized`,
/// `signed_out`, `network` or `failed`.
public struct ReportNotSubmitted: Error, Hashable, Sendable {
  public var reason: String
}

// MARK: Events

/// What the host tells its owner's devices as it changes.
public enum HostAdminEvent: Hashable, Sendable {
  case settingsChanged(HostSettings)
  case remoteChanged(RemoteAccessStatus)
  /// Only to the device that opened the code.
  case pairing(codeId: Int, HostPairing)
  case sharingChanged(SharingStatus)
  case updatesChanged(HostUpdateStatus)
  case diagnosticsChanged(HostDiagnosticsStatus)
  case forwardsChanged(UserForwardsStatus)
  case inboxChanged(HostInboxStatus)
  case syncChanged(HostConfigSyncState)
  case themesChanged(HostThemes)
  /// A device of the account asks to join the host, or its request ended.
  case discovery(DiscoveryRequest)
  /// A device joined the host, by any path; not to the device that joined.
  case deviceJoined(JoinedDevice)

  /// The event in a host's message, or nil for another kind or one this version cannot read.
  public init?(json: JSONValue) {
    switch json["type"]?.stringValue {
    case "settings.changed":
      guard let settings = try? (json["settings"] ?? .null).decode(as: HostSettings.self) else { return nil }
      self = .settingsChanged(settings)
    case "remote.changed":
      guard let status = try? (json["status"] ?? .null).decode(as: RemoteAccessStatus.self) else { return nil }
      self = .remoteChanged(status)
    case "remote.pairing":
      guard let event = json["event"], let codeId = event["codeId"]?.intValue,
        let pairing = HostPairing(json: event["pairing"] ?? .null)
      else { return nil }
      self = .pairing(codeId: codeId, pairing)
    case "sharing.changed":
      guard let status = try? (json["status"] ?? .null).decode(as: SharingStatus.self) else { return nil }
      self = .sharingChanged(status)
    case "updates.changed":
      guard let status = try? (json["status"] ?? .null).decode(as: HostUpdateStatus.self) else { return nil }
      self = .updatesChanged(status)
    case "diagnostics.changed":
      guard let status = try? (json["status"] ?? .null).decode(as: HostDiagnosticsStatus.self) else { return nil }
      self = .diagnosticsChanged(status)
    case "forwards.changed":
      guard let status = try? (json["status"] ?? .null).decode(as: UserForwardsStatus.self) else { return nil }
      self = .forwardsChanged(status)
    case "inbox.changed":
      guard let status = try? (json["status"] ?? .null).decode(as: HostInboxStatus.self) else { return nil }
      self = .inboxChanged(status)
    case "sync.changed":
      guard let state = try? (json["state"] ?? .null).decode(as: HostConfigSyncState.self) else { return nil }
      self = .syncChanged(state)
    case "themes.changed":
      guard let themes = try? (json["themes"] ?? .null).decode(as: HostThemes.self) else { return nil }
      self = .themesChanged(themes)
    case "remote.discovery":
      guard let request = DiscoveryRequest(json: json["event"] ?? .null) else { return nil }
      self = .discovery(request)
    case "remote.deviceJoined":
      guard let device = JoinedDevice(json: json) else { return nil }
      self = .deviceJoined(device)
    default: return nil
    }
  }
}

// MARK: A Claude Code agent's own settings

/// The settings a Claude Code agent's page edits in its user settings file: the auto-compact
/// window, for every model and per model, and the prompt cache duration.
public struct ClaudeSettings: Codable, Hashable, Sendable {
  /// One model's window; nil when the file saves none, so Claude Code picks.
  public struct CompactRow: Codable, Hashable, Sendable {
    public var model: String
    /// The name the agent lists it by; nil for a model only the file names.
    public var name: String?
    public var window: Int?
  }

  /// The window for every model without a row of its own; nil when the file has none.
  public var defaultWindow: Int?
  public var compact: [CompactRow]
  /// `5m` or `1h`; nil when the file has none.
  public var promptCacheTtl: String?

  /// The windows the desktop offers beside Auto, in tokens.
  public static let windowSteps = [100_000, 200_000, 300_000, 400_000, 500_000, 750_000, 1_000_000]
  public static let cacheDurations = ["5m", "1h"]
}

/// One change to a Claude Code agent's settings file; a nil value removes the key.
public enum ClaudeSettingChange: Hashable, Sendable {
  /// A nil model sets the window for every model.
  case autoCompactWindow(model: String?, tokens: Int?)
  case promptCacheTtl(String?)

  var json: JSONValue {
    switch self {
    case .autoCompactWindow(let model, let tokens):
      [
        "setting": "autoCompactWindow", "model": model.map(JSONValue.string) ?? .null,
        "value": tokens.map(JSONValue.int) ?? .null,
      ]
    case .promptCacheTtl(let ttl):
      ["setting": "promptCacheTtl", "value": ttl.map(JSONValue.string) ?? .null]
    }
  }
}

// MARK: Auto-compact, reset credits, the lightweight tasks' model and report drafts

/// When an agent's harness compacts on its own, as its configuration holds it, in the harness's
/// own unit, never converted: `window` (the context size it works within, in tokens), `trigger`
/// (the token count it compacts at), `percent` (of the context window) or `reserve` (tokens kept
/// free).
public struct AutoCompactSettings: Codable, Hashable, Sendable {
  /// One model's row, for a harness that sets one per model.
  public struct Row: Codable, Hashable, Sendable {
    /// The model as the harness's file keys it.
    public var model: String
    /// The name the agent lists it by; nil for a model only the file names.
    public var name: String?
    /// In the unit; nil when the file holds none, so the harness picks.
    public var value: Int?
    /// What the file holds when it is no number of the unit, shown as written.
    public var other: String?
  }

  public var unit: String
  /// The range a value is written in: tokens, or a whole percent for `percent`.
  public var min: Int
  public var max: Int
  /// The value for every model without a row of its own; nil when none is set.
  public var all: Int?
  public var allOther: String?
  /// Nil for a harness that sets one value for all models.
  public var models: [Row]?
  /// The file the value is kept in; nil when the harness writes its own configuration.
  public var file: String?

  /// Whether `value` can be written.
  public func takes(_ value: Int) -> Bool { value >= min && value <= max }
}

/// The vendor's answer to spending a reset credit; only `reset` started the windows again.
public enum ResetSpendCode: String, Codable, Hashable, Sendable {
  case reset
  case nothingToReset = "nothing_to_reset"
  case noCredit = "no_credit"
  case alreadyRedeemed = "already_redeemed"
  /// One a newer host reports, taken as not reset.
  case other

  public init(from decoder: any Decoder) throws { try self.init(lenient: decoder, or: .other) }
}

/// An agent the lightweight tasks' model may be pinned to: one that can ask in a hidden session.
public struct LightAgent: Codable, Hashable, Sendable, Identifiable {
  public var agentId: String
  public var name: String

  public var id: String { agentId }
}

/// A problem report description the agent drafted, and the agent's name; a nil draft when there
/// was nothing to write from.
public struct ReportDraft: Codable, Hashable, Sendable {
  public var draft: String?
  public var agent: String?
}

/// Where Report a problem was opened from, which a draft of its description starts from.
public enum ReportOrigin: String, Hashable, Sendable, CaseIterable {
  case turn, error, artifact, usage, host, crash, recording
}
