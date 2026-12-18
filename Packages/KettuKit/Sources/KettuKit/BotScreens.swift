import Foundation

/// 单个前台页面对 Bot 可见性的声明目标（Bot 主页仅含 `botId`，单对话页同时携带 `chatSessionId`）。
public struct BotScreenTarget: Equatable, Sendable {
  public let botId: String
  public let chatSessionId: String?

  public init(botId: String, chatSessionId: String? = nil) {
    self.botId = botId
    self.chatSessionId = chatSessionId
  }
}

/// 纯值状态机：按页面 token（UUID）维护前台可见 Bot 栈，防止导航推入/返回时旧页面的
/// `onDisappear` 将新页面的 `bots.show` 覆写为 `nil`。
public struct BotScreenClaims: Sendable {
  private struct Entry: Equatable, Sendable {
    let screen: UUID
    let target: BotScreenTarget
  }

  /// 按声明先后排列的页面栈，栈顶（末尾）即为当前最前台的页面目标。
  private var entries: [Entry] = []

  public init() {}

  /// 当前最前台的 Bot 目标；没有任何 Bot 页面在屏时为 `nil`。
  public var active: BotScreenTarget? { entries.last?.target }

  /// 当前所有在屏页面涉及到的 Bot ID 集合。
  public var shownBotIds: Set<String> { Set(entries.map(\.target.botId)) }

  /// 是否存在任一前台页面正在查看指定的 Bot。
  public func isShowing(_ botId: String) -> Bool {
    entries.contains { $0.target.botId == botId }
  }

  /// 登记或原地更新 `screen` 对应的前台 Bot 目标，并将其提升至栈顶，返回更新后的当前前台目标。
  @discardableResult
  public mutating func appear(_ screen: UUID, botId: String, chatSessionId: String? = nil) -> BotScreenTarget? {
    let target = BotScreenTarget(botId: botId, chatSessionId: chatSessionId)
    entries.removeAll { $0.screen == screen }
    entries.append(Entry(screen: screen, target: target))
    return active
  }

  /// 撤销 `screen` 的前台声明，返回剩余栈顶目标（若栈已空则为 `nil`）。
  @discardableResult
  public mutating func disappear(_ screen: UUID) -> BotScreenTarget? {
    entries.removeAll { $0.screen == screen }
    return active
  }
}

/// 协调多个前台页面的 Bot 可见性声明与主机 `bots.show` RPC 同步：
/// - 借助 `BotScreenClaims` 按页面 token 维护栈，彻底消除 `BotPage` 与 `BotChatView` 切换时的 `showBot(nil)` 竞态；
/// - 将所有 `bots.show` 请求串行排队，防止并发 `Task` 乱序覆盖主机端状态；
/// - 追踪连接态与同步快照，在断线重连或会话恢复后自动补发当前前台目标。
@MainActor
public final class BotScreens {
  /// 最近一次尝试同步到当前连接的目标快照。
  private enum Synced: Equatable {
    case unknown
    case sent(BotScreenTarget?)
  }

  private let client: HostClient
  private var claims = BotScreenClaims()
  private var connected = false
  private var synced: Synced = .unknown
  private var generation = 0
  private var showTail: Task<Void, Never>?

  public init(client: HostClient) {
    self.client = client
  }

  /// 当前位于最前台的 Bot 目标；无 Bot 页面在屏时为 `nil`。
  public var active: BotScreenTarget? { claims.active }

  /// 当前所有在屏页面涉及到的 Bot ID 集合。
  public var shownBotIds: Set<String> { claims.shownBotIds }

  /// 是否存在任一前台页面正在查看指定的 Bot。
  public func isShowing(_ botId: String) -> Bool { claims.isShowing(botId) }

  /// 页面出现或目标变更时登记/更新其前台声明；若已连接且栈顶目标变化则立即同步给主机。
  public func appear(_ screen: UUID, botId: String, chatSessionId: String? = nil) {
    _ = claims.appear(screen, botId: botId, chatSessionId: chatSessionId)
    syncIfNeeded()
  }

  /// 页面离开时撤销其前台声明；若已连接且栈顶目标变化则同步给主机。
  public func disappear(_ screen: UUID) {
    _ = claims.disappear(screen)
    syncIfNeeded()
  }

  /// 连接断开时暂停发送，等待后续重连或恢复。
  public func disconnected() {
    connected = false
  }

  /// 建立全新连接（主机已清空旧端口的 `shownBots` 状态）：
  /// 重置同步快照，若当前仍有 Bot 页面在前台则立即补发 `bots.show`。
  public func reconnected() {
    connected = true
    // 新连接下主机端初始状态即为空，因此无 Bot 在屏时无需额外发送 `bots.show(nil)`。
    synced = .sent(nil)
    syncIfNeeded()
  }

  /// 连接通过 `resumed` 恢复：
  /// 若当前有 Bot 页面在前台、或断线期间发生了页面切换、或前次同步失败，则补发最新状态；
  /// 若始终不在 Bot 页面则不产生额外 RPC。
  public func resumed() {
    connected = true
    if claims.active != nil || synced != .sent(nil) {
      synced = .unknown
    }
    syncIfNeeded()
  }

  /// 等待当前排队的 `bots.show` 请求全部执行完成（供测试验证发送顺序与内容）。
  func flush() async {
    while let tail = showTail {
      await tail.value
      if showTail == tail { break }
    }
  }

  private func syncIfNeeded() {
    guard connected else { return }
    let target = claims.active
    guard synced != .sent(target) else { return }
    synced = .sent(target)
    generation += 1
    let currentGen = generation
    let previous = showTail
    let client = client
    showTail = Task { @MainActor [weak self] in
      _ = await previous?.value
      do {
        try await client.showBot(target?.botId, chatSessionId: target?.chatSessionId)
      } catch {
        // 若发送失败且期间没有更新的目标覆盖，则标记为待重试，供后续重连或恢复补发。
        if let self, self.generation == currentGen {
          self.synced = .unknown
        }
      }
    }
  }
}
