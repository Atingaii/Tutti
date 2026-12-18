import Foundation
import Synchronization

/// 支持候选路径回退并缓存命中路径的分片媒体读取器。
/// 视频流与大文件导出会连续发起多次字节范围 `media.read`，缓存首次成功命中的候选路径可避免每个分片重复试探失败候选。
public final class MediaRangeReader: Sendable {
  private let client: HostClient
  private let projectPath: String
  private let path: String
  private let sessionId: String?
  private let candidateCount: Int
  private let resolved = Mutex<String?>(nil)

  public init(client: HostClient, projectPath: String, path: String, sessionId: String? = nil) {
    self.client = client
    self.projectPath = projectPath
    self.path = path
    self.sessionId = sessionId
    self.candidateCount = MediaReferences.readCandidates(for: path).count
  }

  /// 当前已缓存的命中路径，便于测试校验缓存行为。
  public var resolvedPath: String? {
    resolved.withLock { $0 }
  }

  /// 读取指定字节范围；若已命中缓存路径则直接请求，失败时（存在其他候选时）清缓存并回退完整探测。
  public func read(offset: Int? = nil, length: Int? = nil) async throws -> MediaRead {
    if let cached = resolved.withLock({ $0 }) {
      let read = try await client.readMedia(
        projectPath: projectPath, path: cached, sessionId: sessionId, offset: offset, length: length)
      if case .granted = read { return read }
      resolved.withLock { if $0 == cached { $0 = nil } }
      // 仅有一个候选路径时无需重复请求同一路径。
      if candidateCount <= 1 { return read }
    }
    let outcome = try await client.readMediaResolvingFallback(
      projectPath: projectPath, path: path, sessionId: sessionId, offset: offset, length: length)
    if let hit = outcome.resolvedPath {
      resolved.withLock { $0 = hit }
    }
    return outcome.read
  }
}

/// 轻量级媒体可用性探测结果。
public enum MediaAvailability: Equatable, Sendable {
  /// 主机已授权并确认文件存在且类型有效。
  case available
  /// 文件不存在、无权访问或不是媒体，可从会话查看器的非当前页中过滤。
  case gone
  /// 遇到网络波动或主机流配额繁忙等暂时性错误，不误判为不存在。
  case unknown

  public init(_ read: MediaRead) {
    switch read {
    case .granted: self = .available
    case .notFound, .forbidden, .notMedia: self = .gone
    case .unsupported: self = .unknown
    }
  }
}

/// 全屏媒体查看器的去重、过滤与探测调度纯逻辑。
public enum MediaViewerOrder {
  /// 按等价键去重媒体列表；保留首次出现顺序。
  public static func deduplicate<Item, Key: Hashable>(
    _ items: [Item], key: (Item) -> Key
  ) -> [Item] {
    var seen = Set<Key>()
    return items.filter { seen.insert(key($0)).inserted }
  }

  /// 构造全屏查看器的初始列表与起始下标：
  /// 按规范化键定位点击项并替换为点击源（确保缩放转场 ID 与点击缩略图一致），同时剔除已确认不可用的非点击项。
  public static func targetList<Item, Key: Hashable>(
    conversationItems: [Item],
    selected: Item,
    key: (Item) -> Key,
    knownGoneKeys: Set<Key> = []
  ) -> (items: [Item], index: Int) {
    var deduped = deduplicate(conversationItems, key: key)
    let selectedKey = key(selected)
    if let match = deduped.firstIndex(where: { key($0) == selectedKey }) {
      deduped[match] = selected
    } else {
      deduped = [selected]
    }
    let filtered = deduped.filter { item in
      let itemKey = key(item)
      return itemKey == selectedKey || !knownGoneKeys.contains(itemKey)
    }
    let index = filtered.firstIndex(where: { key($0) == selectedKey }) ?? 0
    return (filtered, index)
  }

  /// 过滤后台探测确认不可用的条目，始终保留最初打开的条目与当前正在查看的条目。
  public static func visibleItems<Item, ID: Hashable>(
    from items: [Item],
    id: (Item) -> ID,
    initial: ID?,
    current: ID?,
    gone: Set<ID>
  ) -> [Item] {
    items.filter { item in
      let itemID = id(item)
      return itemID == initial || itemID == current || !gone.contains(itemID)
    }
  }

  /// Clamps a symmetric window around `center` to valid indices in `0..<count`.
  public static func windowRange(count: Int, center: Int, radius: Int) -> ClosedRange<Int>? {
    guard count > 0 else { return nil }
    let pivot = min(max(center, 0), count - 1)
    let span = max(0, radius)
    let lower = max(0, pivot - span)
    let upper = min(count - 1, pivot + span)
    return lower...upper
  }

  /// Resolves the active page identifier and index after the visible list changes, keeping `current`
  /// anchored to its new slot whenever it remains in the list.
  public static func reconcileSelection<Item, ID: Hashable>(
    in items: [Item],
    id: (Item) -> ID,
    current: ID?,
    initial: ID?
  ) -> (id: ID, index: Int)? {
    guard !items.isEmpty else { return nil }
    if let current, let index = items.firstIndex(where: { id($0) == current }) {
      return (current, index)
    }
    if let initial, let index = items.firstIndex(where: { id($0) == initial }) {
      return (initial, index)
    }
    return (id(items[0]), 0)
  }

  /// Decides whether an off-screen neighbor page should be preloaded eagerly.
  /// Unprobed session-file mentions wait until availability probing confirms them (or completes),
  /// avoiding full-file downloads for phantom text mentions while the list is still settling.
  public static func shouldPreloadNeighbor(
    isSessionFile: Bool,
    cachedAvailability: MediaAvailability?,
    probeFinished: Bool
  ) -> Bool {
    guard isSessionFile else { return true }
    switch cachedAvailability {
    case .available: return true
    case .gone: return false
    case .unknown, nil: return probeFinished
    }
  }

  /// 按距离当前页由近及远（+1, -1, +2, -2, ...）排布后台探测顺序，确保相邻幽灵项在滑到前即被滤除。
  public static func probeOrder<Item>(in items: [Item], around center: Int) -> [Item] {
    guard !items.isEmpty else { return [] }
    let pivot = min(max(center, 0), items.count - 1)
    var ordered: [Item] = []
    ordered.reserveCapacity(max(0, items.count - 1))
    var distance = 1
    while pivot + distance < items.count || pivot - distance >= 0 {
      if pivot + distance < items.count { ordered.append(items[pivot + distance]) }
      if pivot - distance >= 0 { ordered.append(items[pivot - distance]) }
      distance += 1
    }
    return ordered
  }

  /// 并发限流探测非当前会话文件的可用性，避免一次性打爆主机的 `MAX_MEDIA_STREAMS` 并发上限。
  public static func probeAvailability<Item: Sendable>(
    items: [Item],
    maxConcurrency: Int = 4,
    probe: @escaping @Sendable (Item) async -> MediaAvailability,
    onResult: @escaping @Sendable (Item, MediaAvailability) async -> Void
  ) async {
    guard !items.isEmpty else { return }
    let limit = max(1, min(maxConcurrency, items.count))
    await withTaskGroup(of: Void.self) { group in
      var nextIndex = 0
      func startNext() {
        guard !Task.isCancelled, nextIndex < items.count else { return }
        let item = items[nextIndex]
        nextIndex += 1
        group.addTask {
          guard !Task.isCancelled else { return }
          let result = await probe(item)
          guard !Task.isCancelled else { return }
          await onResult(item, result)
        }
      }
      for _ in 0..<limit { startNext() }
      while await group.next() != nil {
        if Task.isCancelled {
          group.cancelAll()
          return
        }
        startNext()
      }
    }
  }
}

/// 单个视频资源加载请求的不可变规格（在 AVFoundation 代理队列同步提取，避免跨线程读取请求对象）。
public struct VideoRangeRequest: Equatable, Sendable {
  public var offset: Int
  /// 请求结束偏移（开区间）；`nil` 表示读取到文件末尾。
  public var end: Int?
  public var wantsInformation: Bool
  public var hasDataRequest: Bool

  public init(offset: Int, end: Int?, wantsInformation: Bool, hasDataRequest: Bool) {
    self.offset = max(0, offset)
    self.end = end
    self.wantsInformation = wantsInformation
    self.hasDataRequest = hasDataRequest
  }

  /// 根据 AVFoundation 请求的偏移、长度与是否读到结尾，溢安全地构造请求规格。
  public static func make(
    requestedOffset: Int64?,
    requestedLength: Int?,
    requestsAllDataToEnd: Bool,
    wantsInformation: Bool
  ) -> VideoRangeRequest {
    guard let requestedOffset, let requestedLength else {
      return VideoRangeRequest(offset: 0, end: 0, wantsInformation: wantsInformation, hasDataRequest: false)
    }
    let safeOffset = max(0, Int(clamping: requestedOffset))
    let safeLength = max(0, requestedLength)
    let end: Int?
    if requestsAllDataToEnd {
      end = nil
    } else {
      let (sum, overflow) = safeOffset.addingReportingOverflow(safeLength)
      end = overflow ? nil : sum
    }
    return VideoRangeRequest(offset: safeOffset, end: end, wantsInformation: wantsInformation, hasDataRequest: true)
  }

  /// 计算下一次 `media.read` 需要请求的字节长度；返回 `nil` 表示本次加载请求已满足。
  public func nextChunkLength(at currentOffset: Int, informed: Bool, partSize: Int) -> Int? {
    if !hasDataRequest {
      return informed ? nil : 0
    }
    let remaining = (end ?? Int.max) - currentOffset
    if remaining <= 0 {
      return informed ? nil : 0
    }
    return min(max(1, partSize), remaining)
  }
}
