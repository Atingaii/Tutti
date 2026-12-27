import Foundation

// External Bots: Bots whose assistant lives in an account of the user's at another service. The
// computer passes the user's words on and brings back what the assistant says; its role, memory and
// tools stay at the service.

/// The services an external Bot's account can lie at.
public enum ExternalProvider: String, Codable, Hashable, Sendable, CaseIterable {
  case muse, cue, dots

  /// The provider an external Bot's agent id names, such as `external~dots-0123456789ab`.
  public init?(agentId: String?) {
    guard let agentId, agentId.hasPrefix("external~") else { return nil }
    self.init(rawValue: String(agentId.dropFirst("external~".count).prefix { $0 != "-" }))
  }

  /// What the service is called, which no language translates.
  public var name: String {
    switch self {
    case .muse: "Muse"
    case .cue: "cue"
    case .dots: "dots"
    }
  }

  /// The app the account's conversations also show in.
  public var appName: String {
    switch self {
    case .muse: "Muse"
    case .cue: "Manus"
    case .dots: "ChatGPT"
    }
  }

  /// Where the user goes on in the service's own app.
  public var link: URL {
    switch self {
    case .muse: URL(string: "https://muse.ai")!
    case .cue: URL(string: "https://manus.im/app")!
    case .dots: URL(string: "https://chatgpt.com/dots")!
    }
  }

  public var abilities: ExternalAbilities {
    switch self {
    case .muse:
      ExternalAbilities(conversations: true, newConversation: true, images: true, approvals: true, cancel: true)
    case .cue:
      ExternalAbilities(conversations: true, newConversation: false, images: true, approvals: true, cancel: true)
    case .dots:
      ExternalAbilities(conversations: false, newConversation: false, images: false, approvals: false, cancel: false)
    }
  }

  /// The letter that stands in for the service's mark in a Bot's avatar.
  var monogram: String { name.prefix(1).uppercased() }
}

/// What a service lets another program do in an account.
public struct ExternalAbilities: Hashable, Sendable {
  /// The account has conversations besides its main one.
  public var conversations: Bool
  /// A new conversation can be started.
  public var newConversation: Bool
  public var images: Bool
  /// What the assistant asks the user to approve can be answered here.
  public var approvals: Bool
  /// An answer under way can be stopped, rather than only waited for no longer.
  public var cancel: Bool
}

/// The colors that tell several accounts of one service apart.
public enum ExternalColor: String, Codable, Hashable, Sendable, CaseIterable {
  case teal, violet, amber, rose, green, slate

  public var hex: UInt32 {
    switch self {
    case .teal: 0x0F8A8A
    case .violet: 0x7A5CC0
    case .amber: 0xC98A12
    case .rose: 0xC04470
    case .green: 0x3F8F4F
    case .slate: 0x64748B
    }
  }

  var palette: BotAvatarPalette {
    switch self {
    case .teal: .cyan
    case .violet: .plum
    case .amber: .amber
    case .rose: .rose
    case .green: .sage
    case .slate: .slate
    }
  }
}

/// The account behind a Bot, as `BotView.external` carries it.
public struct ExternalBotAccount: Codable, Hashable, Sendable {
  /// A Bot that may hand work to this one without asking each time.
  public struct Allowed: Codable, Hashable, Sendable {
    public var botId: String
    public var at: Double

    public init(botId: String, at: Double = 0) {
      self.botId = botId
      self.at = at
    }
  }

  public var provider: ExternalProvider
  /// The avatar's ground; nil for the only account of a service.
  public var color: ExternalColor?
  /// Leaves out what the assistant sends on its own while nobody asked.
  public var receiveOff: Bool?
  public var handoffAllowed: [Allowed]?

  public init(
    provider: ExternalProvider, color: ExternalColor? = nil, receiveOff: Bool? = nil,
    handoffAllowed: [Allowed]? = nil
  ) {
    self.provider = provider
    self.color = color
    self.receiveOff = receiveOff
    self.handoffAllowed = handoffAllowed
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    provider = try c.decode(ExternalProvider.self, forKey: .provider)
    color = try? c.decodeIfPresent(ExternalColor.self, forKey: .color)
    receiveOff = try? c.decodeIfPresent(Bool.self, forKey: .receiveOff)
    handoffAllowed = try? c.decodeIfPresent([Allowed].self, forKey: .handoffAllowed)
  }
}

/// How an account does.
public struct ExternalBotState: Codable, Hashable, Sendable {
  public enum State: String, Codable, Hashable, Sendable {
    /// Signed in and answering.
    case ready
    /// The sign-in ran out or was taken back, so nothing can be sent.
    case signedOut = "signed_out"
    /// The service does not answer now.
    case unreachable

    public init(from decoder: any Decoder) throws {
      try self.init(lenient: decoder, or: .ready)
    }
  }

  public var state: State
  /// What the service said, for a state other than `ready`.
  public var detail: String?
  /// Who is signed in, as the service calls them.
  public var accountName: String?
  /// When the service last answered.
  public var syncedAt: Double?

  public init(state: State, detail: String? = nil, accountName: String? = nil, syncedAt: Double? = nil) {
    self.state = state
    self.detail = detail
    self.accountName = accountName
    self.syncedAt = syncedAt
  }
}

/// Which conversation of the account a chat stands for.
public struct ExternalChatRef: Codable, Hashable, Sendable {
  /// The account's own conversation, by the id every client of a service gives it.
  public static let main = "main"

  /// Nil for a new one, which its first message makes.
  public var id: String?

  public init(id: String?) {
    self.id = id
  }
}

/// One conversation of the account, as `bots.externalConversations` lists it.
public struct ExternalConversation: Codable, Hashable, Sendable, Identifiable {
  public var id: String
  public var title: String
  public var updatedAt: Double?
  /// The chat it is open in here; nil while it is not.
  public var chatId: String?

  public init(id: String, title: String, updatedAt: Double? = nil, chatId: String? = nil) {
    self.id = id
    self.title = title
    self.updatedAt = updatedAt
    self.chatId = chatId
  }
}

/// What opening a conversation of the account as a chat gives (`bots.externalOpen`).
public struct ExternalOpenedChat: Codable, Sendable {
  public var chatId: String
  public var bot: BotView
}

// MARK: - In the thread

/// Shown on a message that was written in the service's own app.
public struct FromExternalApp: Codable, Hashable, Sendable {
  public var provider: ExternalProvider

  public init(provider: ExternalProvider) {
    self.provider = provider
  }
}

/// On a message that is a job handed to an external Bot: who handed it over.
public struct FromExternalJob: Codable, Hashable, Sendable {
  public var id: String
  /// The Bot that did; nil for the agent of one of the user's own sessions.
  public var botId: String?
  public var name: String
  public var avatar: BotAvatar?
  public var agentId: String?
  /// The user's own `@handle`, whose words these are.
  public var own: Bool?

  public init(
    id: String, botId: String? = nil, name: String, avatar: BotAvatar? = nil, agentId: String? = nil,
    own: Bool? = nil
  ) {
    self.id = id
    self.botId = botId
    self.name = name
    self.avatar = avatar
    self.agentId = agentId
    self.own = own
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decode(String.self, forKey: .id)
    let bot = try? c.decodeIfPresent(String.self, forKey: .botId)
    botId = bot?.isEmpty == false ? bot : nil
    name = try c.decode(String.self, forKey: .name)
    avatar = try? c.decodeIfPresent(BotAvatar.self, forKey: .avatar)
    agentId = try? c.decodeIfPresent(String.self, forKey: .agentId)
    own = try? c.decodeIfPresent(Bool.self, forKey: .own)
  }
}

/// Work an assistant set going beside its conversation, as far as the service tells of it.
public struct ExternalSubtask: Codable, Hashable, Sendable {
  public struct Step: Codable, Hashable, Sendable {
    public var at: Double?
    public var text: String

    public init(at: Double? = nil, text: String) {
      self.at = at
      self.text = text
    }
  }

  public var title: String
  /// When it last did something; for one that is over, when it ended.
  public var at: Double?
  /// What it said on the way, the oldest first.
  public var steps: [Step]

  public init(title: String, at: Double? = nil, steps: [Step] = []) {
    self.title = title
    self.at = at
    self.steps = steps
  }
}

/// The Bot a job would go to and all of what it would be given, when the user is asked before a Bot
/// hands work to it.
public struct BotHandoffAsk: Codable, Hashable, Sendable {
  public struct Outside: Codable, Hashable, Sendable {
    public var provider: ExternalProvider
    /// The user may allow it for good.
    public var always: Bool

    public init(provider: ExternalProvider, always: Bool) {
      self.provider = provider
      self.always = always
    }
  }

  public var botId: String
  public var name: String
  public var handle: String
  public var text: String
  /// The job leaves for an account at this service.
  public var external: Outside?

  public init(botId: String, name: String, handle: String, text: String, external: Outside? = nil) {
    self.botId = botId
    self.name = name
    self.handle = handle
    self.text = text
    self.external = external
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    botId = try c.decode(String.self, forKey: .botId)
    name = try c.decode(String.self, forKey: .name)
    handle = try c.decode(String.self, forKey: .handle)
    text = try c.decode(String.self, forKey: .text)
    external = try? c.decodeIfPresent(Outside.self, forKey: .external)
  }
}

// MARK: - Connecting an account

/// What the page that connects an account shows before the user starts.
public struct ExternalConnectOptions: Codable, Hashable, Sendable {
  public struct Muse: Codable, Hashable, Sendable {
    /// There is a program for this computer, and it was not withdrawn.
    public var available: Bool
    public var installed: Bool
    public var version: String?
  }

  public struct Dots: Codable, Hashable, Sendable {
    /// The Codex sign-in of the computer, which an account at dots goes by.
    public enum Codex: String, Codable, Hashable, Sendable {
      case signedIn = "signed_in"
      case signedOut = "signed_out"
      case missing

      public init(from decoder: any Decoder) throws {
        try self.init(lenient: decoder, or: .missing)
      }
    }

    public var codex: Codex
    public var email: String?
  }

  public var muse: Muse?
  public var dots: Dots?

  public init(muse: Muse? = nil, dots: Dots? = nil) {
    self.muse = muse
    self.dots = dots
  }
}

public enum ExternalConnectFailure: String, Hashable, Sendable {
  case signedOut = "signed_out"
  case wrongKey = "wrong_key"
  case otherAccount = "other_account"
  case noBrowser = "no_browser"
  case noCodex = "no_codex"
  case noDot = "no_dot"
  case notForComputer = "not_for_computer"
  case unreachable
  case failed
}

/// How a sign-in the computer runs goes.
public struct ExternalConnectState: Decodable, Hashable, Sendable {
  public enum Phase: Hashable, Sendable {
    /// What the sign-in runs on is being fetched, `percent` of it.
    case preparing(percent: Double?)
    /// The user signs in, in the window the service opened on the computer.
    case waiting
    /// The service is asked who signed in.
    case checking
    /// The Bot made for the account, or signed in again.
    case connected(botId: String)
    /// The Bot that already is that account's; none was made.
    case duplicate(botId: String)
    case failed(ExternalConnectFailure, message: String)
    case cancelled

    /// It goes no further.
    public var isOver: Bool {
      switch self {
      case .preparing, .waiting, .checking: false
      case .connected, .duplicate, .failed, .cancelled: true
      }
    }
  }

  public var connectId: String
  public var phase: Phase

  public init(connectId: String, phase: Phase) {
    self.connectId = connectId
    self.phase = phase
  }

  private enum CodingKeys: String, CodingKey {
    case connectId, phase, percent, botId, reason, message
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    connectId = try c.decode(String.self, forKey: .connectId)
    switch try c.decode(String.self, forKey: .phase) {
    case "preparing": phase = .preparing(percent: try? c.decodeIfPresent(Double.self, forKey: .percent))
    case "waiting": phase = .waiting
    case "connected": phase = .connected(botId: try c.decode(String.self, forKey: .botId))
    case "duplicate": phase = .duplicate(botId: try c.decode(String.self, forKey: .botId))
    case "failed":
      let reason = (try? c.decode(String.self, forKey: .reason)).flatMap(ExternalConnectFailure.init(rawValue:))
      phase = .failed(reason ?? .failed, message: (try? c.decode(String.self, forKey: .message)) ?? "")
    case "cancelled": phase = .cancelled
    // A step of a newer host's, on the way to one of the ends above.
    default: phase = .checking
    }
  }
}

/// Asks the computer to sign in at a service (`bots.externalConnect`).
public struct ExternalConnectRequest: Encodable, Hashable, Sendable {
  public var provider: ExternalProvider
  /// Signs in again for this Bot instead of making one.
  public var botId: String?
  public var name: String?
  public var color: ExternalColor?
  /// The key the user made at the service, where that is how one signs in.
  public var apiKey: String?

  public init(
    provider: ExternalProvider, botId: String? = nil, name: String? = nil, color: ExternalColor? = nil,
    apiKey: String? = nil
  ) {
    self.provider = provider
    self.botId = botId
    self.name = name
    self.color = color
    self.apiKey = apiKey
  }
}

// MARK: - A Bot's account

extension ExternalProvider {
  /// Whether a Bot with `avatar` still shows the service's mark: until the user picks another
  /// picture, it stands where the avatar's letter would.
  public func showsMark(for avatar: BotAvatar) -> Bool {
    if case .monogram(let text, _) = avatar { text == monogram } else { false }
  }
}

extension BotView {
  /// The Bot's assistant lives in an account at a service, so it has no agent, model, role or
  /// projects here.
  public var isExternal: Bool { external != nil }

  /// The service whose mark the Bot shows as its picture.
  public var externalMark: ExternalProvider? {
    external.flatMap { $0.provider.showsMark(for: avatar) ? $0.provider : nil }
  }

  /// What keeps the account from taking messages; nil while nothing does.
  public var externalTrouble: ExternalBotState.State? {
    guard isExternal, let state = externalState?.state, state != .ready else { return nil }
    return state
  }

  /// Whether the user can start another conversation with it.
  public var canStartChat: Bool { external?.provider.abilities.newConversation ?? true }

  /// The conversation of the account a chat stands for, nil for a new one. A chat that names none is
  /// the one a Bot always has: the account's main conversation, unless another open chat is that.
  public func externalConversation(of chat: BotChat) -> String? {
    guard let external else { return nil }
    if let ref = chat.external { return ref.id }
    let taken = (chats ?? []).contains {
      $0.id != chat.id && !$0.archived && $0.external?.id == ExternalChatRef.main
    }
    return taken && external.provider.abilities.newConversation ? nil : ExternalChatRef.main
  }

  /// Whether a chat is the account's main conversation.
  public func isExternalMain(_ chat: BotChat) -> Bool {
    externalConversation(of: chat) == ExternalChatRef.main
  }

  /// The avatar the Bot gets back with the service's mark, on `color`'s ground.
  public static func externalAvatar(_ provider: ExternalProvider, color: ExternalColor?) -> BotAvatar {
    .monogram(text: provider.monogram, palette: color?.palette ?? .slate)
  }
}

extension ExternalProvider {
  /// The name a new Bot of the service gets, numbered from the second one on.
  public func botName(taken: some Sequence<String>) -> String {
    let used = Set(taken.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() })
    guard used.contains(name.lowercased()) else { return name }
    var number = 2
    while used.contains("\(name) \(number)".lowercased()) { number += 1 }
    return "\(name) \(number)"
  }
}
