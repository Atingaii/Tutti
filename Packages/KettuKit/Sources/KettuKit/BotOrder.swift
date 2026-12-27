import Foundation

/// Pure ordering, reordering, and persistence helpers for the Home horizontal Bots strip.
///
/// Order is persisted locally as newline-separated `hostId/botId` identifiers. Reordering while
/// filtered to a single computer preserves the relative positions of hidden Bots on other
/// computers.
public enum BotOrder {
  /// Minimal identity + creation timestamp entry for pure ordering calculations.
  public struct Entry: Equatable, Sendable {
    public let id: String
    public let createdAt: Double

    public init(id: String, createdAt: Double) {
      self.id = id
      self.createdAt = createdAt
    }
  }

  /// Parses persisted newline-separated Bot IDs, ignoring empty lines and deduplicating while
  /// keeping the first occurrence of each ID.
  public static func parse(_ saved: String) -> [String] {
    deduplicated(saved.split(separator: "\n").map(String.init))
  }

  /// Serializes Bot IDs to the newline-separated persistence format (ignoring empty strings and
  /// deduplicating while preserving first-seen order).
  public static func serialize(_ ids: [String]) -> String {
    deduplicated(ids).joined(separator: "\n")
  }

  /// Orders `entries` by persisted rank first, then ascending `createdAt`, then ascending `id`.
  public static func ordered(_ entries: [Entry], saved: String) -> [Entry] {
    ordered(entries, id: \.id, createdAt: \.createdAt, saved: saved)
  }

  /// Orders arbitrary items by persisted Bot rank first, then ascending `createdAt`, then
  /// ascending `id`.
  public static func ordered<Item>(
    _ items: [Item],
    id: (Item) -> String,
    createdAt: (Item) -> Double,
    saved: String
  ) -> [Item] {
    let ids = parse(saved)
    let rank = Dictionary(uniqueKeysWithValues: ids.enumerated().map { ($1, $0) })
    return items.sorted { a, b in
      let idA = id(a)
      let idB = id(b)
      switch (rank[idA], rank[idB]) {
      case (let x?, let y?):
        return x < y
      case (_?, nil):
        return true
      case (nil, _?):
        return false
      case (nil, nil):
        let createdA = createdAt(a)
        let createdB = createdAt(b)
        return createdA != createdB ? createdA < createdB : idA < idB
      }
    }
  }

  /// Computes the updated persisted order string after moving `movingId` to `targetId`'s slot
  /// among `shownIds`. Bots present in `saved` but not in `shownIds` keep their existing slots.
  ///
  /// Returns `nil` if `shownIds.count < 2`, `movingId == targetId`, or either ID is not in
  /// `shownIds`.
  public static func move(
    _ movingId: String,
    to targetId: String,
    shownIds: [String],
    saved: String
  ) -> String? {
    let uniqueShown = deduplicated(shownIds)
    guard uniqueShown.count > 1,
      let from = uniqueShown.firstIndex(of: movingId),
      let to = uniqueShown.firstIndex(of: targetId),
      from != to
    else {
      return nil
    }
    return move(from: from, to: to, uniqueShownIds: uniqueShown, saved: saved)
  }

  /// Computes the updated persisted order string after moving the Bot at `sourceIndex` to
  /// `destinationIndex` within `shownIds`.
  ///
  /// Returns `nil` when `shownIds.count < 2`, either index is out of bounds, or
  /// `sourceIndex == destinationIndex`.
  public static func move(
    from sourceIndex: Int,
    to destinationIndex: Int,
    shownIds: [String],
    saved: String
  ) -> String? {
    let uniqueShown = deduplicated(shownIds)
    guard uniqueShown.count > 1,
      uniqueShown.indices.contains(sourceIndex),
      uniqueShown.indices.contains(destinationIndex),
      sourceIndex != destinationIndex
    else {
      return nil
    }
    return move(from: sourceIndex, to: destinationIndex, uniqueShownIds: uniqueShown, saved: saved)
  }

  /// Computes the updated persisted order string after shifting `botId` by `delta` (`-1` for
  /// previous slot, `+1` for next slot) within `shownIds`.
  ///
  /// Returns `nil` when `delta == 0`, `botId` is not in `shownIds`, or the shift would move past
  /// either end of `shownIds`.
  public static func shift(
    _ botId: String,
    by delta: Int,
    shownIds: [String],
    saved: String
  ) -> String? {
    let uniqueShown = deduplicated(shownIds)
    guard delta != 0,
      uniqueShown.count > 1,
      let from = uniqueShown.firstIndex(of: botId)
    else {
      return nil
    }
    let to = from + delta
    guard uniqueShown.indices.contains(to) else {
      return nil
    }
    return move(from: from, to: to, uniqueShownIds: uniqueShown, saved: saved)
  }

  private static func move(
    from sourceIndex: Int,
    to destinationIndex: Int,
    uniqueShownIds: [String],
    saved: String
  ) -> String {
    var reordered = uniqueShownIds
    let moved = reordered.remove(at: sourceIndex)
    reordered.insert(moved, at: destinationIndex)

    var all = parse(saved)
    var existing = Set(all)
    for id in uniqueShownIds where existing.insert(id).inserted {
      all.append(id)
    }

    let shownSet = Set(reordered)
    var next = reordered.makeIterator()
    for index in all.indices where shownSet.contains(all[index]) {
      if let id = next.next() {
        all[index] = id
      }
    }
    return all.joined(separator: "\n")
  }

  private static func deduplicated(_ ids: [String]) -> [String] {
    var seen = Set<String>()
    var result: [String] = []
    result.reserveCapacity(ids.count)
    for id in ids where !id.isEmpty && seen.insert(id).inserted {
      result.append(id)
    }
    return result
  }
}
