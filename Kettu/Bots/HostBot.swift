import KettuKit
import SwiftUI
import UniformTypeIdentifiers

/// 跨主机场景下将 Bot 与其归属 Home Host 配对的轻量引用模型。
struct HostBot: Identifiable, Equatable {
  let host: HostModel
  let bot: BotView

  var id: String { "\(host.id)/\(bot.id)" }

  static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.host === rhs.host && lhs.bot == rhs.bot
  }

  /// 按优先级排序：待审批 > 正在运行 > 近期活跃 > 暂停。
  @MainActor static func ordered(from hosts: [HostModel]) -> [HostBot] {
    let all = hosts.flatMap { host in host.bots.map { HostBot(host: host, bot: $0) } }
    return all.sorted { a, b in
      if a.bot.homePriority != b.bot.homePriority { return a.bot.homePriority < b.bot.homePriority }
      if a.bot.needsYouCount != b.bot.needsYouCount { return a.bot.needsYouCount > b.bot.needsYouCount }
      if a.bot.sortTimestamp != b.bot.sortTimestamp { return a.bot.sortTimestamp > b.bot.sortTimestamp }
      return a.bot.name.localizedStandardCompare(b.bot.name) == .orderedAscending
    }
  }
}

/// Where each Bot sits in Home's row, kept on this iPhone: the Bots the user moved in that order,
/// then the others, the oldest first. Saved as one `hostId/botId` a line.
enum HomeBotOrder {
  static let key = "homeBotOrder"

  static func ordered(_ bots: [HostBot], saved: String) -> [HostBot] {
    BotOrder.ordered(bots, id: \.id, createdAt: \.bot.createdAt, saved: saved)
  }

  /// What to save once `moving` takes `target`'s place among those `shown`: the Bots of other
  /// computers, not shown while one is chosen, keep their places.
  static func move(_ moving: String, to target: String, shown: [HostBot], saved: String) -> String? {
    BotOrder.move(moving, to: target, shownIds: shown.map(\.id), saved: saved)
  }

  /// Puts a Bot before every other one of its computer and the computers after it.
  @MainActor static func lead(_ item: HostBot, among hosts: [HostModel]) {
    let saved = UserDefaults.standard.string(forKey: key) ?? ""
    let shown = ordered(hosts.flatMap { host in host.bots.map { HostBot(host: host, bot: $0) } }, saved: saved)
    guard let first = shown.first, first.id != item.id,
      let next = move(item.id, to: first.id, shown: shown, saved: saved)
    else { return }
    UserDefaults.standard.set(next, forKey: key)
  }

  /// What to save once the Bot at `sourceIndex` moves to `destinationIndex` among those `shown`.
  static func move(from sourceIndex: Int, to destinationIndex: Int, shown: [HostBot], saved: String) -> String? {
    BotOrder.move(from: sourceIndex, to: destinationIndex, shownIds: shown.map(\.id), saved: saved)
  }

  /// What to save once `botId` shifts by `delta` (`-1` previous, `+1` next) among those `shown`.
  static func shift(_ botId: String, by delta: Int, shown: [HostBot], saved: String) -> String? {
    BotOrder.shift(botId, by: delta, shownIds: shown.map(\.id), saved: saved)
  }
}
