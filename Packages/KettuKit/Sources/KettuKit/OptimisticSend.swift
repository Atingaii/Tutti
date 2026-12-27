import Foundation

/// 一条尚在等待主机回声确认的本地乐观用户消息条目。
public struct PendingOptimisticSend: Hashable, Sendable, Identifiable {
  /// 乐观条目的本地唯一 ID 前缀，用于与主机分配的真实 ID 区分，并确保不被写入磁盘缓存。
  public static let idPrefix = "optimistic:"

  /// 当找不到基准前驱条目且线程原本非空时，用于匹配快照回声的时间容差（60 秒），与桌面端 `ECHO_SKEW_MS` 一致。
  public static let echoSkewMs: Double = 60_000

  public let id: String
  public let entry: UserEntry
  public let entryJSON: JSONObject
  /// 发送当时线程中最后一个非乐观条目的 ID，用于在快照回声时限定搜索范围。
  public let afterEntryId: String?
  /// 发送当时线程是否为空（没有任何非乐观条目）。
  public let wasEmpty: Bool
  /// 发送时间戳（毫秒）。
  public let sentAtMs: Double

  public static func isOptimistic(id: String) -> Bool {
    id.hasPrefix(idPrefix)
  }

  /// 构造一条待确认的乐观发送记录，并生成对应的线程 JSON 对象。
  public static func make(
    id: String = "\(idPrefix)\(UUID().uuidString)",
    content: [UserContent],
    steered: Bool = false,
    afterEntryId: String?,
    wasEmpty: Bool,
    at date: Date = .now
  ) throws -> PendingOptimisticSend {
    let ms = (date.timeIntervalSince1970 * 1000).rounded()
    let entry = UserEntry(id: id, content: content, at: ms, steered: steered ? true : nil)
    var json: JSONObject = [
      "kind": "user",
      "id": .string(id),
      "content": try JSONValue(encoding: content),
      "at": .double(ms),
    ]
    if steered { json["steered"] = .bool(true) }
    return PendingOptimisticSend(
      id: id, entry: entry, entryJSON: json, afterEntryId: afterEntryId, wasEmpty: wasEmpty, sentAtMs: ms)
  }
}

/// 乐观发送气泡的指纹比较、回声匹配与回滚管理（1:1 对齐桌面端 `threads.ts`）。
public struct OptimisticSendQueue: Sendable {
  /// 按发送先后顺序保存挂起中的乐观发送条目。
  public private(set) var pending: [PendingOptimisticSend] = []

  public init() {}

  public var isEmpty: Bool { pending.isEmpty }

  /// 立即在线程末尾插入一条乐观发送气泡，并返回生成的本地记录 ID。
  @discardableResult
  public mutating func enqueue(
    content: [UserContent],
    steered: Bool = false,
    into thread: inout ThreadState,
    id: String = "\(PendingOptimisticSend.idPrefix)\(UUID().uuidString)",
    at date: Date = .now
  ) throws -> PendingOptimisticSend {
    let after = thread.order.last { !PendingOptimisticSend.isOptimistic(id: $0) }
    let item = try PendingOptimisticSend.make(
      id: id, content: content, steered: steered, afterEntryId: after, wasEmpty: after == nil, at: date)
    pending.append(item)
    thread.upsertLocalEntry(item.entryJSON)
    return item
  }

  /// 失败或转入队列时撤回指定乐观条目，并从线程状态中移除。
  @discardableResult
  public mutating func rollback(id: String, from thread: inout ThreadState?) -> Bool {
    guard let index = pending.firstIndex(where: { $0.id == id }) else { return false }
    pending.remove(at: index)
    _ = thread?.removeEntry(id: id)
    return true
  }

  /// 清空全部挂起乐观记录（例如线程被重置、释放或遗忘时）。
  public mutating func clear() {
    pending.removeAll()
  }

  /// 将一批增量 `PatchBatch` 应用到线程并结算匹配的乐观发送气泡：
  /// 1. 识别本批次中来自当前设备的真实 `entry.add(.user)` 回声，按先发先匹配配对；
  /// 2. 在应用补丁前对可原位替换的乐观条目执行原位替换，避免先删后增导致的界面闪烁，并绝不产生重复气泡；
  /// 3. 将尚未收到回声的其余乐观条目保持在线程末尾。
  /// 返回值：`(lastSeq: 最新序号, touchedIds: 发生变化的条目 ID, structural: 是否发生结构变更需要重读轮次)`。
  public mutating func apply(
    _ batches: [PatchBatch],
    after seq: Int,
    partial: Bool = false,
    ownDeviceId: @autoclosure () -> String?,
    to thread: inout ThreadState
  ) throws -> (lastSeq: Int, touchedIds: Set<String>, structural: Bool, settledUserEntryIds: Set<String>) {
    let relevant = batches.filter { $0.seq > seq }
    guard !relevant.isEmpty else { return (seq, [], false, []) }

    // 收集本批次新增条目中匹配挂起乐观发送的映射关系（按发送先后顺序，oldest first）
    var remaining = pending
    var settled: [(optimisticId: String, hostEntry: JSONObject)] = []
    var touchedIds: Set<String> = []
    var hasStructuralPatch = false

    for batch in relevant {
      for patch in batch.patches {
        switch patch {
        case .entryAdd(let entryJSON):
          if let id = entryJSON["id"]?.stringValue { touchedIds.insert(id) }
          guard !remaining.isEmpty, case .user(let user) = ThreadEntry(json: entryJSON),
            Self.isOwnEcho(user, ownDeviceId: ownDeviceId()),
            let matchIndex = remaining.firstIndex(where: { Self.sameContent($0.entry.content, user.content) })
          else { continue }
          let matched = remaining.remove(at: matchIndex)
          settled.append((matched.id, entryJSON))
        case .entryAppendText(let id, _), .entryAppendOutput(let id, _), .entryUpdate(let id, _):
          touchedIds.insert(id)
        case .sessionUpdate:
          continue
        case .threadReset, .threadTruncate:
          hasStructuralPatch = true
        }
      }
    }

    // 先对未确认的乐观条目暂时移出线程尾部，使真实补丁按主机顺序落在真实历史末尾；
    // 已结算且线程顺序未被打乱的条目将在下方直接原位替换或随补丁落地，避免重复与错位。
    let hadPending = !pending.isEmpty
    guard hadPending else {
      // Nothing to move aside. In place, so a long thread is not copied for each batch; one that does
      // not apply leaves the thread as it was.
      let lastSeq = try thread.apply(batches, after: seq, partial: partial)
      return (lastSeq, touchedIds, hasStructuralPatch, [])
    }
    var snapshotBeforeApply = thread
    var nextPending = remaining

    // 若本次包含 thread.reset，清空所有乐观条目
    let resets = relevant.contains { batch in
      batch.patches.contains { if case .threadReset = $0 { true } else { false } }
    }
    if resets { nextPending.removeAll() }

    if hadPending {
      // 尝试在应用补丁前对已结算条目原位替换；未结算条目先暂离，待补丁应用后重新附于末尾
      var inPlaceReplaced: Set<String> = []
      if !hasStructuralPatch {
        for pair in settled {
          if let hostId = pair.hostEntry["id"]?.stringValue,
            snapshotBeforeApply.replaceEntry(id: pair.optimisticId, with: pair.hostEntry)
          {
            inPlaceReplaced.insert(pair.optimisticId)
            touchedIds.insert(hostId)
          }
        }
      }
      for item in pending where !inPlaceReplaced.contains(item.id) {
        snapshotBeforeApply.removeEntry(id: item.id)
      }
    }

    // 原子应用所有真实补丁；若抛错（如 PatchGap），不修改原 thread 与 pending
    let lastSeq = try snapshotBeforeApply.apply(batches, after: seq, partial: partial)

    // 将尚未结算的乐观条目按原发送顺序重新挂载到线程末尾
    for item in nextPending {
      snapshotBeforeApply.upsertLocalEntry(item.entryJSON)
      touchedIds.insert(item.id)
    }

    thread = snapshotBeforeApply
    pending = nextPending
    let settledUserEntryIds = Set(settled.compactMap { $0.hostEntry["id"]?.stringValue })
    return (lastSeq, touchedIds, hasStructuralPatch || hadPending, settledUserEntryIds)
  }

  /// 收到 `sessions.open` / `sessions.snapshot` 全量快照后，核对挂起中的乐观条目：
  /// 已在快照中出现的本设备同指纹消息结算移除；尚未出现的继续保留在快照末尾。
  @discardableResult
  public mutating func reconcileSnapshot(_ thread: inout ThreadState, ownDeviceId: String?) -> Set<String> {
    guard !pending.isEmpty else { return [] }
    var taken: Set<String> = []
    var kept: [PendingOptimisticSend] = []

    for item in pending {
      let startIndex: Int
      if let after = item.afterEntryId, let found = thread.order.firstIndex(of: after) {
        startIndex = found
      } else {
        startIndex = -1
      }

      var matched = false
      // 从末尾向前扫描到 `startIndex` 之后，寻找尚未被占用的同设备同内容回声
      var cursor = thread.order.count - 1
      while cursor > startIndex {
        let entryId = thread.order[cursor]
        cursor -= 1
        guard !taken.contains(entryId), case .user(let user)? = thread.byId[entryId],
          Self.isOwnEcho(user, ownDeviceId: ownDeviceId),
          Self.sameContent(item.entry.content, user.content)
        else { continue }
        // 若前驱条目不在本页且原线程非空，只匹配发送时间容差内的条目，防止误匹配历史同名消息
        if startIndex < 0 && !item.wasEmpty && (user.at ?? 0) < item.sentAtMs - PendingOptimisticSend.echoSkewMs {
          continue
        }
        taken.insert(entryId)
        matched = true
        break
      }

      if !matched {
        kept.append(item)
      }
    }

    pending = kept
    for item in pending {
      thread.upsertLocalEntry(item.entryJSON)
    }
    return taken
  }

  // MARK: 指纹匹配纯函数

  /// 判断主机回推的用户条目是否可能是当前设备发出的消息回声。
  /// 排除 Agent 间转发（`from`）、卡片确认（`approval`）与 Kettu 系统消息（`kettu`），
  /// 并兼容 `steered` 插队回声；若已知本设备 ID 且回声携带了其他设备 ID，则绝不误匹配跨设备消息。
  public static func isOwnEcho(_ entry: UserEntry, ownDeviceId: String?) -> Bool {
    guard entry.from == nil, entry.approval != true, entry.kettu != true else { return false }
    if let ownDeviceId, let device = entry.device {
      return device.id == ownDeviceId
    }
    // 当已知本设备 ID 且主机未标注 `device`（说明来自主机桌面端本地窗口而非配对设备），也不视为本手机的回声
    if ownDeviceId != nil && entry.device == nil {
      return false
    }
    return true
  }

  /// 比较两条用户消息的内容指纹是否一致：
  /// 1. 归一化正文文本（提取 `.text` 与展开后的 `.command` 原始文本，统一换行符与首尾空白）；
  /// 2. 附件与引用列表顺序与关键指纹一致（兼容主机补全后的图片 blob hash / 附件元数据）。
  public static func sameContent(_ lhs: [UserContent], _ rhs: [UserContent]) -> Bool {
    guard normalizedText(of: lhs) == normalizedText(of: rhs) else { return false }
    let refsA = refs(of: lhs)
    let refsB = refs(of: rhs)
    guard refsA.count == refsB.count else { return false }
    return zip(refsA, refsB).allSatisfy(sameRef)
  }

  /// Extracts a normalized plain-text fingerprint for matching echoed user messages,
  /// stripping any leading legacy Bot context preamble first.
  public static func normalizedText(of content: [UserContent]) -> String {
    let joined = content.displayContent.compactMap { part -> String? in
      switch part {
      case .text(let text), .command(let text, _): text
      case .ref: nil
      }
    }.joined()
    return
      joined
      .replacingOccurrences(of: "\r\n", with: "\n")
      .replacingOccurrences(of: "\r", with: "\n")
      .trimmingCharacters(in: .whitespacesAndNewlines)
  }

  /// 提取用户消息中的引用/附件列表。
  public static func refs(of content: [UserContent]) -> [ContentRef] {
    content.compactMap { part in
      if case .ref(let ref) = part { ref } else { nil }
    }
  }

  /// 比较两个 `ContentRef` 是否指向同一份附件或引用，允许主机补全存储元数据（如图片转 blob hash）。
  public static func sameRef(_ a: ContentRef, _ b: ContentRef) -> Bool {
    switch (a, b) {
    case (.attachment(let attA), .attachment(let attB)):
      if !attA.id.isEmpty && !attB.id.isEmpty {
        return attA.id == attB.id
      }
      return attA.type == attB.type && attA.name == attB.name
    case (.image(let mimeA, let dataA, let blobA), .image(let mimeB, let dataB, let blobB)):
      guard mimeA == mimeB else { return false }
      if let blobA, let blobB { return blobA == blobB }
      if let dataA, let dataB { return dataA == dataB }
      // 一侧带内联 data，另一侧被主机落盘替换为 blob hash 时仍视为同一图片
      return true
    case (.audio(let mimeA, _, let sizeA, let nameA), .audio(let mimeB, _, let sizeB, let nameB)):
      return mimeA == mimeB && sizeA == sizeB && nameA == nameB
    case (.video(let mimeA, _, let sizeA, let nameA), .video(let mimeB, _, let sizeB, let nameB)):
      return mimeA == mimeB && sizeA == sizeB && nameA == nameB
    case (.link(let uriA, let nameA), .link(let uriB, let nameB)):
      return uriA == uriB && nameA == nameB
    case (.terminal(let idA, _), .terminal(let idB, _)):
      return idA == idB
    case (.page(let tabA, _), .page(let tabB, _)):
      return tabA == tabB
    case (.device(let idA, _), .device(let idB, _)):
      return idA == idB
    case (.plugin(let pluginA), .plugin(let pluginB)):
      return pluginA.pluginId == pluginB.pluginId && pluginA.source == pluginB.source && pluginA.item == pluginB.item
    case (.unsupported(let labelA), .unsupported(let labelB)):
      return labelA == labelB
    default:
      return false
    }
  }
}
