import Foundation

/// Where a pinned session, task, project, No project, or Bot sits on the wire.
///
/// - `.project`: at the top of its project (or No project), for sessions and tasks.
/// - `.global`: on its computer (also the meaning when `pinScope` is absent or unknown).
/// - `.sidebar`: globally, in Home's top Pinned section across every computer.
public enum PinScope: String, Codable, Hashable, Sendable {
  case project
  case global
  case sidebar

  /// Decodes a wire value; unknown or non-string values read as `nil` (absent).
  public static func decodeLenient<K: CodingKey>(
    from container: KeyedDecodingContainer<K>,
    forKey key: K,
    allowed: Set<PinScope> = [.project, .global, .sidebar]
  ) -> PinScope? {
    guard let raw = try? container.decodeIfPresent(String.self, forKey: key),
      let scope = PinScope(rawValue: raw),
      allowed.contains(scope)
    else { return nil }
    return scope
  }
}

/// A Bot's pin record on its host (`BotGroupsState.pins[botId]`), kept beside the Bot's
/// definition so nothing agents or plugins read of a Bot changes when it is pinned.
public struct BotPin: Codable, Hashable, Sendable {
  public var pinnedAt: Double
  public var pinScope: PinScope?

  public init(pinnedAt: Double, pinScope: PinScope? = nil) {
    self.pinnedAt = pinnedAt
    self.pinScope = pinScope == .sidebar ? .sidebar : nil
  }

  private enum CodingKeys: String, CodingKey { case pinnedAt, pinScope }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    pinnedAt = try container.decode(Double.self, forKey: .pinnedAt)
    pinScope = PinScope.decodeLenient(from: container, forKey: .pinScope, allowed: [.sidebar])
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(pinnedAt, forKey: .pinnedAt)
    try container.encodeIfPresent(pinScope, forKey: .pinScope)
  }

  /// Effective place of this pinned Bot: `.sidebar` when globally pinned, else `.global` (on its computer).
  public var effectiveScope: PinScope {
    pinScope == .sidebar ? .sidebar : .global
  }
}

/// The part of a host's `bots.groups` / `bot.groupsChanged` payload that phones use: per-Bot pins.
/// Phones do not show Bot groups, so `groups` and `members` are ignored leniently.
public struct BotGroupsState: Codable, Hashable, Sendable {
  public var pins: [String: BotPin]

  public init(pins: [String: BotPin] = [:]) {
    self.pins = pins
  }

  private enum CodingKeys: String, CodingKey { case pins }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    guard let rawPins = try? container.decodeIfPresent([String: JSONValue].self, forKey: .pins) else {
      pins = [:]
      return
    }
    var parsed: [String: BotPin] = [:]
    for (botId, value) in rawPins where !botId.isEmpty {
      if let pin = try? value.decode(as: BotPin.self), pin.pinnedAt.isFinite {
        parsed[botId] = pin
      }
    }
    pins = parsed
  }
}

/// Pure wire-parameter builder for pin RPCs that enforces the `sidebarPins` capability gate:
/// without `sidebarPins`, a client never sends `'sidebar'`, a project's `scope`, a task's
/// `pinScope`, or `bots.pin`.
public enum PinWireParams {
  public static func sessionPin(
    sessionId: String,
    pinned: Bool,
    scope: PinScope? = nil,
    sidebarPins: Bool = false
  ) throws -> JSONObject {
    var params: JSONObject = ["sessionId": .string(sessionId), "pinned": .bool(pinned)]
    guard pinned, let scope else { return params }
    if scope == .sidebar {
      guard sidebarPins else {
        throw HostRequestError(code: "unsupported", message: "Host does not support global sidebar pins.")
      }
    }
    params["scope"] = .string(scope.rawValue)
    return params
  }

  public static func taskUpdatePin(
    taskId: String,
    title: String? = nil,
    pinned: Bool? = nil,
    pinScope: PinScope? = nil,
    archived: Bool? = nil,
    unread: Bool? = nil,
    sidebarPins: Bool = false
  ) throws -> JSONObject {
    var params: JSONObject = ["taskId": .string(taskId)]
    if let title { params["title"] = .string(title) }
    if let pinned { params["pinned"] = .bool(pinned) }
    if let archived { params["archived"] = .bool(archived) }
    if let unread { params["unread"] = .bool(unread) }
    if pinned == true, let pinScope {
      if sidebarPins {
        params["pinScope"] = .string(pinScope.rawValue)
      } else if pinScope == .sidebar || pinScope == .project {
        throw HostRequestError(code: "unsupported", message: "Host does not support task pin scopes.")
      }
      // Without `sidebarPins`, `.global` omits `pinScope` and pins on the task's computer as before.
    }
    return params
  }

  public static func projectPin(
    path: String?,
    pinned: Bool,
    scope: PinScope? = nil,
    sidebarPins: Bool = false
  ) throws -> JSONObject {
    var params: JSONObject = [
      "path": path.map(JSONValue.string) ?? .null,
      "pinned": .bool(pinned),
    ]
    guard pinned, let scope else { return params }
    guard scope != .project else {
      throw HostRequestError(code: "invalid_params", message: "Projects cannot be pinned in a project.")
    }
    if sidebarPins {
      params["scope"] = .string(scope.rawValue)
    } else if scope == .sidebar {
      throw HostRequestError(code: "unsupported", message: "Host does not support global sidebar pins.")
    }
    // Without `sidebarPins`, `.global` omits `scope` so older hosts accept the call.
    return params
  }

  public static func botPin(
    botId: String,
    pinned: Bool,
    scope: PinScope? = nil,
    sidebarPins: Bool
  ) throws -> JSONObject {
    guard sidebarPins else {
      throw HostRequestError(code: "unsupported", message: "Host does not support Bot pinning.")
    }
    var params: JSONObject = ["botId": .string(botId), "pinned": .bool(pinned)]
    guard pinned, let scope else { return params }
    guard scope != .project else {
      throw HostRequestError(code: "invalid_params", message: "Bots cannot be pinned in a project.")
    }
    params["scope"] = .string(scope.rawValue)
    return params
  }
}

// MARK: - Pin menu model

/// What kind of item a pin menu acts on.
public enum PinTargetKind: Equatable, Sendable {
  case session(scratch: Bool)
  case task(scratch: Bool)
  case project
  case bot
}

/// Inputs that completely determine which pin places a menu offers, which row is checked,
/// and whether global pinning is disabled on an older host.
public struct PinMenuInput: Equatable, Sendable {
  public let kind: PinTargetKind
  /// Current effective pin scope (`nil` when unpinned; `.global` for legacy pins without `pinScope`).
  public let current: PinScope?
  /// True when Home is arranged by computer with more than one computer shown.
  public let showsComputerLevel: Bool
  /// True when the item's host advertises `NoProject.sidebarPins == true`.
  public let supportsSidebarPins: Bool
  /// The computer's display name, shown when global pinning requires updating that host.
  public let computerName: String

  public init(
    kind: PinTargetKind,
    current: PinScope?,
    showsComputerLevel: Bool,
    supportsSidebarPins: Bool,
    computerName: String
  ) {
    self.kind = kind
    self.current = current
    self.showsComputerLevel = showsComputerLevel
    self.supportsSidebarPins = supportsSidebarPins
    self.computerName = computerName
  }
}

/// One place choice inside a Pin menu or picker.
public struct PinMenuChoice: Equatable, Hashable, Sendable, Identifiable {
  public let scope: PinScope
  /// Whether this choice carries the tick.
  public let selected: Bool
  /// Whether this choice can be picked.
  public let enabled: Bool
  /// Non-nil when disabled because the host needs an update first; carries the computer's name.
  public let updateComputerName: String?
  /// The scope sent to the host if the user picks this row; `nil` when tapping an already-ticked
  /// row should leave the stored pin untouched (e.g. a computer-pinned item shown ticked under
  /// Pin globally in a flat list).
  public let actionScope: PinScope?

  public var id: PinScope { scope }

  public init(
    scope: PinScope,
    selected: Bool,
    enabled: Bool,
    updateComputerName: String? = nil,
    actionScope: PinScope?
  ) {
    self.scope = scope
    self.selected = selected
    self.enabled = enabled
    self.updateComputerName = updateComputerName
    self.actionScope = actionScope
  }
}

/// Pure model for every Pin menu, submenu, and swipe picker across the app.
public struct PinMenuModel: Equatable, Sendable {
  /// Plain single-row action when only one place exists (e.g. a project or Bot in flat / single-computer mode).
  public enum PlainAction: Equatable, Sendable {
    case pin(PinScope)
    case unpin
    case disabled(updateComputerName: String)
  }

  public enum Style: Equatable, Sendable {
    case submenu(choices: [PinMenuChoice], canUnpin: Bool)
    case plain(PlainAction)
  }

  public let style: Style
  /// The full place list (also used when a swipe or picker opens the choices directly).
  public let choices: [PinMenuChoice]
  public let canUnpin: Bool

  public static func build(_ input: PinMenuInput) -> PinMenuModel {
    let places = allowedPlaces(for: input)
    let hasComputerRow = places.contains(.global)
    let displayedCurrent: PinScope? =
      if let current = input.current {
        (current == .global && !hasComputerRow) ? .sidebar : current
      } else {
        nil
      }

    let choices: [PinMenuChoice] = places.map { scope in
      let selected = displayedCurrent == scope
      let enabled: Bool
      let updateName: String?
      if scope == .sidebar && !input.supportsSidebarPins {
        enabled = false
        updateName = input.computerName
      } else {
        enabled = true
        updateName = nil
      }
      // Choosing an already-ticked row changes nothing so a legacy/computer-pinned item
      // shown ticked under Pin globally in a flat list is never rewritten.
      let actionScope: PinScope? = (enabled && !selected) ? scope : nil
      return PinMenuChoice(
        scope: scope,
        selected: selected,
        enabled: enabled,
        updateComputerName: updateName,
        actionScope: actionScope
      )
    }

    let canUnpin = input.current != nil && (input.kind != .bot || input.supportsSidebarPins)

    // With one possible place left, collapse to a plain Pin / Unpin item (never a 1-row submenu).
    if choices.count == 1, let only = choices.first {
      if canUnpin {
        return PinMenuModel(style: .plain(.unpin), choices: choices, canUnpin: true)
      } else if only.enabled {
        return PinMenuModel(style: .plain(.pin(only.scope)), choices: choices, canUnpin: false)
      } else {
        return PinMenuModel(
          style: .plain(.disabled(updateComputerName: only.updateComputerName ?? input.computerName)),
          choices: choices,
          canUnpin: false
        )
      }
    }

    return PinMenuModel(style: .submenu(choices: choices, canUnpin: canUnpin), choices: choices, canUnpin: canUnpin)
  }

  /// Multi-select session pin menu (used by SelectSessionsPage).
  public static func buildMultiSession(
    sessions: [(scratch: Bool, current: PinScope?, supportsSidebarPins: Bool, computerName: String)],
    showsComputerLevel: Bool
  ) -> PinMenuModel {
    guard !sessions.isEmpty else {
      return PinMenuModel(style: .submenu(choices: [], canUnpin: false), choices: [], canUnpin: false)
    }
    let allSupportSidebar = sessions.allSatisfy(\.supportsSidebarPins)
    let firstMissingSidebar = sessions.first { !$0.supportsSidebarPins }?.computerName
    let allCanProject = sessions.allSatisfy { !$0.scratch || $0.supportsSidebarPins }
    let anyPinned = sessions.contains { $0.current != nil }

    var places: [PinScope] = []
    if allCanProject { places.append(.project) }
    if showsComputerLevel || !allSupportSidebar { places.append(.global) }
    places.append(.sidebar)

    let choices: [PinMenuChoice] = places.map { scope in
      if scope == .sidebar && !allSupportSidebar {
        return PinMenuChoice(
          scope: .sidebar, selected: false, enabled: false, updateComputerName: firstMissingSidebar, actionScope: nil)
      }
      return PinMenuChoice(scope: scope, selected: false, enabled: true, updateComputerName: nil, actionScope: scope)
    }
    return PinMenuModel(style: .submenu(choices: choices, canUnpin: anyPinned), choices: choices, canUnpin: anyPinned)
  }

  /// Places offered for `input`, in fixed order: `.project`, `.global`, `.sidebar`.
  private static func allowedPlaces(for input: PinMenuInput) -> [PinScope] {
    var out: [PinScope] = []
    switch input.kind {
    case .session(let scratch):
      // Older hosts only accept `'project'` for sessions in a project; with `sidebarPins`,
      // scratch sessions can also be pinned at the top of No project.
      if !scratch || input.supportsSidebarPins {
        out.append(.project)
      }
      // Show "Pin on this computer" in by-computer mode with several computers, or when an older
      // host does not support global sidebar pins so the place that host knows still works.
      if input.showsComputerLevel || !input.supportsSidebarPins {
        out.append(.global)
      }
      out.append(.sidebar)
    case .task:
      // Tasks gained `pinScope` together with `sidebarPins`.
      if input.supportsSidebarPins {
        out.append(.project)
      }
      if input.showsComputerLevel || !input.supportsSidebarPins {
        out.append(.global)
      }
      out.append(.sidebar)
    case .project:
      if input.showsComputerLevel || !input.supportsSidebarPins {
        out.append(.global)
      }
      out.append(.sidebar)
    case .bot:
      if !input.supportsSidebarPins {
        // Older hosts have no `bots.pin` method at all; show Pin globally disabled with update note.
        return [.sidebar]
      }
      if input.showsComputerLevel {
        out.append(.global)
      }
      out.append(.sidebar)
    }
    return out
  }
}

/// Resolves the effective pin place and wire mutations for a workflow task row, accounting for an
/// adopted originating ("Started here") session whose pin keeps the task row pinned on Home.
public struct TaskPinTransition: Equatable, Sendable {
  public enum Change: Equatable, Sendable {
    case unchanged
    case set(PinScope)
    case unpin
  }

  /// Effective pin place where the task row currently sits on Home (matches `HomeTreeNode.effectivePinScope`).
  public let currentScope: PinScope?
  /// Mutation to apply to the task itself.
  public let taskChange: Change
  /// Mutation to apply to the adopted originating session (`startedHereSession`).
  public let originSessionChange: Change
  /// Mutation that restores the task on Undo.
  public let undoTaskChange: Change
  /// Mutation that restores the adopted originating session on Undo.
  public let undoOriginSessionChange: Change

  public var isNoOp: Bool {
    taskChange == .unchanged && originSessionChange == .unchanged
  }

  /// Effective pin place of a task row that may inherit its pin from an adopted originating session.
  public static func effectiveScope(taskScope: PinScope?, originSessionScope: PinScope?) -> PinScope? {
    taskScope ?? originSessionScope
  }

  /// Plans the pin/unpin mutations (and their Undo mutations) for a task and its adopted
  /// originating session. Unpinning clears whichever pins keep the task row pinned; pinning or
  /// moving to a place pins the task directly so it takes precedence over an inherited session pin.
  public static func plan(
    taskScope: PinScope?,
    originSessionScope: PinScope?,
    target: PinScope?
  ) -> TaskPinTransition {
    let current = effectiveScope(taskScope: taskScope, originSessionScope: originSessionScope)
    guard current != target else {
      return TaskPinTransition(
        currentScope: current,
        taskChange: .unchanged,
        originSessionChange: .unchanged,
        undoTaskChange: .unchanged,
        undoOriginSessionChange: .unchanged
      )
    }
    if let target {
      return TaskPinTransition(
        currentScope: current,
        taskChange: .set(target),
        originSessionChange: .unchanged,
        undoTaskChange: taskScope.map(Change.set) ?? .unpin,
        undoOriginSessionChange: .unchanged
      )
    }
    return TaskPinTransition(
      currentScope: current,
      taskChange: taskScope != nil ? .unpin : .unchanged,
      originSessionChange: originSessionScope != nil ? .unpin : .unchanged,
      undoTaskChange: taskScope.map(Change.set) ?? .unchanged,
      undoOriginSessionChange: originSessionScope.map(Change.set) ?? .unchanged
    )
  }
}

// MARK: - Home pin placement

/// Pure section-placement engine for Home's Pinned section, per-computer pins, and remaining rows.
///
/// Guarantees:
/// - Every Bot, project, No project, session, and task appears in at most one place.
/// - In top Pinned: Bots -> projects -> sessions and tasks, each sorted by `pinnedAt` ascending, then id.
/// - Without a computer level (flat, one computer, or filtered to one), computer-pinned items stand
///   in Pinned after the global (`.sidebar`) ones within each of the three sub-groups.
/// - By computer (several computers shown): computer-pinned Bots lead their computer's Bots;
///   computer-pinned projects and sessions/tasks stand under their computer after its Bots and
///   before its unpinned projects.
/// - Sessions and tasks pinned in their project (`.project`) stay inside their project.
public enum HomePinPlacement {
  public struct BotEntry<Item> {
    public let id: String
    public let hostId: String
    public let pin: BotPin?
    /// Optional local drag rank among pinned Bots; nil keeps default `(pinnedAt, id)` order.
    public let orderRank: Int?
    public let item: Item

    public init(id: String, hostId: String, pin: BotPin?, orderRank: Int? = nil, item: Item) {
      self.id = id
      self.hostId = hostId
      self.pin = pin
      self.orderRank = orderRank
      self.item = item
    }
  }

  public struct NodeEntry<Item> {
    public let id: String
    public let hostId: String
    public let pinnedAt: Double?
    public let pinScope: PinScope?
    public let item: Item

    public init(id: String, hostId: String, pinnedAt: Double?, pinScope: PinScope?, item: Item) {
      self.id = id
      self.hostId = hostId
      self.pinnedAt = pinnedAt
      self.pinScope = pinScope
      self.item = item
    }

    public var effectiveScope: PinScope? {
      guard pinnedAt != nil else { return nil }
      return pinScope ?? .global
    }
  }

  public struct ProjectEntry<Item> {
    public let id: String
    public let hostId: String
    public let pinnedAt: Double?
    public let pinScope: PinScope?
    /// Optional saved rank among projects shown in top Pinned; nil keeps default `(pinnedAt, id)` order.
    public let topPinRank: Int?
    /// Optional host-saved rank among computer-pinned projects (`NoProject.pinnedProjectOrder`).
    public let computerPinRank: Int?
    public let item: Item

    public init(
      id: String,
      hostId: String,
      pinnedAt: Double?,
      pinScope: PinScope?,
      topPinRank: Int? = nil,
      computerPinRank: Int? = nil,
      item: Item
    ) {
      self.id = id
      self.hostId = hostId
      self.pinnedAt = pinnedAt
      self.pinScope = pinScope
      self.topPinRank = topPinRank
      self.computerPinRank = computerPinRank
      self.item = item
    }

    public var effectiveScope: PinScope? {
      guard pinnedAt != nil else { return nil }
      return pinScope == .sidebar ? .sidebar : .global
    }
  }

  public struct BotPartition<Item> {
    /// Globally pinned Bots shown first in top Pinned.
    public let topGlobal: [Item]
    /// Computer-pinned Bots shown in top Pinned after global ones when `!byComputer`.
    public let topComputer: [Item]
    /// Bots shown in top Pinned (global first, then computer-pinned when `!byComputer`).
    public var topPinned: [Item] { topGlobal + topComputer }
    /// Computer-pinned Bots keyed by `hostId` (only populated when `byComputer == true`).
    public let computerPinnedByHost: [String: [Item]]
    /// Remaining unpinned Bots in their original order.
    public let unpinned: [Item]
    /// Hosts that have at least one Bot in top Pinned.
    public let hostsWithTopPinned: Set<String>
  }

  public struct ProjectPartition<Item> {
    /// Globally pinned projects and No project shown first in top Pinned.
    public let topGlobal: [Item]
    /// Computer-pinned projects and No project shown in top Pinned after global ones when `!byComputer`.
    public let topComputer: [Item]
    /// Projects and No project shown in top Pinned (global first, then computer-pinned when `!byComputer`).
    public var topPinned: [Item] { topGlobal + topComputer }
    /// Computer-pinned projects keyed by `hostId` (only populated when `byComputer == true`), preserving computer pin order.
    public let computerPinnedByHost: [String: [Item]]
    /// Remaining unpinned projects in their original order.
    public let unpinned: [Item]
    /// Hosts that have at least one project in top Pinned.
    public let hostsWithTopPinned: Set<String>
  }

  public struct NodePartition<Item> {
    /// Sessions and tasks shown in top Pinned (global first, then computer-pinned when `!byComputer`).
    public let topPinned: [Item]
    /// Computer-pinned sessions and tasks keyed by `hostId` (only populated when `byComputer == true`), sorted by `pinnedAt` asc, then id.
    public let computerPinnedByHost: [String: [Item]]
    /// Sessions and tasks that stay inside their project (unpinned or `.project`-pinned).
    public let inProject: [Item]
    /// Hosts that have at least one session/task in top Pinned.
    public let hostsWithTopPinned: Set<String>
  }

  public static func partitionBots<Item>(_ entries: [BotEntry<Item>], byComputer: Bool) -> BotPartition<Item> {
    var global: [(rank: Int?, pinnedAt: Double, id: String, item: Item)] = []
    var computerTop: [(rank: Int?, pinnedAt: Double, id: String, item: Item)] = []
    var computerByHost: [String: [(rank: Int?, pinnedAt: Double, id: String, item: Item)]] = [:]
    var unpinned: [Item] = []
    var topHosts: Set<String> = []

    for entry in entries {
      guard let pin = entry.pin else {
        unpinned.append(entry.item)
        continue
      }
      if pin.effectiveScope == .sidebar {
        global.append((entry.orderRank, pin.pinnedAt, entry.id, entry.item))
        topHosts.insert(entry.hostId)
      } else if byComputer {
        computerByHost[entry.hostId, default: []].append((entry.orderRank, pin.pinnedAt, entry.id, entry.item))
      } else {
        computerTop.append((entry.orderRank, pin.pinnedAt, entry.id, entry.item))
        topHosts.insert(entry.hostId)
      }
    }

    let topGlobal = sortByRankOrPin(global).map(\.item)
    let topComputer = sortByRankOrPin(computerTop).map(\.item)
    let byHost = computerByHost.mapValues { sortByRankOrPin($0).map(\.item) }
    return BotPartition(
      topGlobal: topGlobal, topComputer: topComputer, computerPinnedByHost: byHost, unpinned: unpinned,
      hostsWithTopPinned: topHosts)
  }

  public static func partitionProjects<Item>(
    _ entries: [ProjectEntry<Item>],
    byComputer: Bool
  ) -> ProjectPartition<Item> {
    var global: [(rank: Int?, pinnedAt: Double, id: String, item: Item)] = []
    var computerTop: [(rank: Int?, pinnedAt: Double, id: String, item: Item)] = []
    var computerByHost: [String: [(rank: Int?, pinnedAt: Double, id: String, item: Item)]] = [:]
    var unpinned: [Item] = []
    var topHosts: Set<String> = []

    for entry in entries {
      guard let scope = entry.effectiveScope, let pinnedAt = entry.pinnedAt else {
        unpinned.append(entry.item)
        continue
      }
      if scope == .sidebar {
        global.append((entry.topPinRank, pinnedAt, entry.id, entry.item))
        topHosts.insert(entry.hostId)
      } else if byComputer {
        computerByHost[entry.hostId, default: []].append((entry.computerPinRank, pinnedAt, entry.id, entry.item))
      } else {
        computerTop.append((entry.topPinRank, pinnedAt, entry.id, entry.item))
        topHosts.insert(entry.hostId)
      }
    }

    let topGlobal = sortByRankOrPin(global).map(\.item)
    let topComputer = sortByRankOrPin(computerTop).map(\.item)
    let byHost = computerByHost.mapValues { sortByRankOrPin($0).map(\.item) }
    return ProjectPartition(
      topGlobal: topGlobal, topComputer: topComputer, computerPinnedByHost: byHost, unpinned: unpinned,
      hostsWithTopPinned: topHosts)
  }

  public static func partitionNodes<Item>(_ entries: [NodeEntry<Item>], byComputer: Bool) -> NodePartition<Item> {
    var global: [(pinnedAt: Double, id: String, item: Item)] = []
    var computerTop: [(pinnedAt: Double, id: String, item: Item)] = []
    var computerByHost: [String: [(pinnedAt: Double, id: String, item: Item)]] = [:]
    var inProject: [Item] = []
    var topHosts: Set<String> = []

    for entry in entries {
      guard let scope = entry.effectiveScope, let pinnedAt = entry.pinnedAt else {
        inProject.append(entry.item)
        continue
      }
      switch scope {
      case .project:
        inProject.append(entry.item)
      case .sidebar:
        global.append((pinnedAt, entry.id, entry.item))
        topHosts.insert(entry.hostId)
      case .global:
        if byComputer {
          computerByHost[entry.hostId, default: []].append((pinnedAt, entry.id, entry.item))
        } else {
          computerTop.append((pinnedAt, entry.id, entry.item))
          topHosts.insert(entry.hostId)
        }
      }
    }

    let top = (sortByPin(global) + sortByPin(computerTop)).map(\.item)
    let byHost = computerByHost.mapValues { sortByPin($0).map(\.item) }
    return NodePartition(
      topPinned: top, computerPinnedByHost: byHost, inProject: inProject, hostsWithTopPinned: topHosts)
  }

  private static func sortByRankOrPin<Item>(_ items: [(rank: Int?, pinnedAt: Double, id: String, item: Item)])
    -> [(rank: Int?, pinnedAt: Double, id: String, item: Item)]
  {
    items.sorted { a, b in
      switch (a.rank, b.rank) {
      case (let x?, let y?): return x != y ? x < y : a.id < b.id
      case (_?, nil): return true
      case (nil, _?): return false
      case (nil, nil): return a.pinnedAt != b.pinnedAt ? a.pinnedAt < b.pinnedAt : a.id < b.id
      }
    }
  }

  private static func sortByPin<Item>(_ items: [(pinnedAt: Double, id: String, item: Item)])
    -> [(pinnedAt: Double, id: String, item: Item)]
  {
    items.sorted { a, b in
      a.pinnedAt != b.pinnedAt ? a.pinnedAt < b.pinnedAt : a.id < b.id
    }
  }
}
