import CryptoKit
import Foundation
import Synchronization
import os

/// A host's lists as this device saved them while the host was connected.
public struct CachedLists: Codable, Hashable, Sendable {
  public var savedAt: Date
  public var sessions: [SessionSummary]
  public var projects: [Project]
  public var agents: [AgentStatus]
  public var agentOptions: [AgentOptions]
  /// Nil in what a version from before tasks saved.
  public var tasks: [TaskSummary]?
  /// Nil in what a version from before Bots saved.
  public var bots: [BotView]?
  public var botRequests: [BotRequest]?
  public var botChannels: [BotChannelView]?
  /// Nil in what a version from before Bot pins saved.
  public var botPins: [String: BotPin]?
  /// Nil in what a version from before it saved, and for a host that does not keep one.
  public var noProject: NoProject?
  /// The lists it had read; nil in what a version before it saved, which had read them all.
  public var known: Set<HostList>?

  public init(
    savedAt: Date, sessions: [SessionSummary], projects: [Project], agents: [AgentStatus],
    agentOptions: [AgentOptions], tasks: [TaskSummary] = [], bots: [BotView] = [],
    botRequests: [BotRequest] = [], botChannels: [BotChannelView] = [], botPins: [String: BotPin]? = nil,
    noProject: NoProject? = nil, known: Set<HostList>? = nil
  ) {
    self.savedAt = savedAt
    self.sessions = sessions
    self.projects = projects
    self.agents = agents
    self.agentOptions = agentOptions
    self.tasks = tasks
    self.bots = bots
    self.botRequests = botRequests
    self.botChannels = botChannels
    self.botPins = botPins
    self.noProject = noProject
    self.known = known
  }
}

/// The latest entries of a session's thread as this device saved them while the host was
/// connected, enough to draw its last pages without the host.
public struct CachedThread: Codable, Hashable, Sendable {
  public var savedAt: Date
  public var session: JSONObject
  public var entries: [JSONObject]
}

extension ThreadState {
  /// The thread as it was saved, to draw until the host's snapshot replaces it.
  public init(cached: CachedThread) throws {
    try self.init(snapshot: SessionSnapshot(session: cached.session, entries: cached.entries, seq: 0))
  }
}

extension HostCache {
  /// The lists as the device cache keeps them.
  public func cached(at date: Date = .now) -> CachedLists {
    CachedLists(
      savedAt: date, sessions: Array(summaries.values), projects: projects, agents: agents,
      agentOptions: agentOptions, tasks: Array(tasks.values), bots: Array(bots.values),
      botRequests: Array(botRequests.values), botChannels: botChannels, botPins: botPins, noProject: noProject,
      known: known)
  }

  /// Starts from the lists this device saved, before the host sends its own.
  public mutating func load(_ cached: CachedLists) {
    load(sessions: cached.sessions, projects: cached.projects, agents: cached.agents, agentOptions: cached.agentOptions)
    load(tasks: cached.tasks ?? [])
    load(
      bots: BotList(
        bots: cached.bots ?? [], requests: cached.botRequests ?? [], channels: cached.botChannels ?? []))
    load(botPins: cached.botPins ?? [:])
    load(noProject: cached.noProject)
    known = cached.known ?? Set(HostList.allCases)
    // Disk cache does not persist the host's live revision, so the first live sync fetches a full baseline (since=0).
    resetSessionsRevision()
  }
}

/// What this device keeps of its hosts on disk, so each launch draws the lists, the Bots' pictures
/// and an offline host's recent conversations before any host answers. Saves are written together once they pause, or a
/// while after the first while they keep coming, off the caller's thread; the files are left out of
/// backups and unreadable while the phone is locked.
public final class DeviceCache: Sendable {
  public struct Limits: Sendable {
    /// The conversations kept per host, the most recently saved: about what someone moves between
    /// on a phone, while ten of the largest stay a few megabytes.
    public var threadsPerHost = 10
    /// The host's own largest page, so a saved thread looks as it did when it was open.
    public var entriesPerThread = 500
    /// Pictures travel inside entries, so a few of them would otherwise fill the cache.
    public var bytesPerThread = 512 * 1024

    public init() {}
  }

  private enum Content: Sendable {
    case lists(CachedLists)
    case thread(ThreadState, savedAt: Date)
    /// A thread to read from where it is kept once the write comes.
    case latest(@MainActor @Sendable () -> ThreadState?, savedAt: Date)

    var savedAt: Date {
      switch self {
      case .lists(let lists): lists.savedAt
      case .thread(_, let savedAt), .latest(_, let savedAt): savedAt
      }
    }

    var isLatest: Bool {
      if case .latest = self { true } else { false }
    }
  }

  private struct Pending: Sendable {
    var hostId: String
    /// The host's generation when it was saved; a removal since makes it void.
    var generation: Int
    /// How many times everything was removed when it was saved; one more since makes it void.
    var cleared: Int
    var content: Content
  }

  private struct State {
    var pending: [URL: Pending] = [:]
    /// Whether a write is on its way.
    var scheduled = false
    /// When the oldest save not yet written came, and the latest.
    var firstSave: DispatchTime?
    var lastSave = DispatchTime.now()
    var generations: [String: Int] = [:]
    var cleared = 0
    /// The size each entry of a thread file took when it was last trimmed, by its version, for the
    /// few threads trimmed last, so a thread saved again measures only its entries that changed.
    var sizes: [URL: [String: (version: Int, size: Int)]] = [:]
    var sized: [URL] = []
    var bytesWritten = 0
  }

  private struct File<Content: Codable>: Codable {
    var version = 1
    var content: Content
  }

  public let folder: URL
  private let limits: Limits
  private let delay: TimeInterval
  private let longestWait: TimeInterval
  private let queue = DispatchQueue(label: "sh.kettu.device-cache", qos: .utility)
  private let state = Mutex(State())
  /// The threads whose entries' sizes are kept.
  private static let sizedThreads = 4

  /// `host-cache` in the app's Application Support folder.
  public static var defaultFolder: URL {
    URL.applicationSupportDirectory.appending(path: "host-cache", directoryHint: .isDirectory)
  }

  /// Saves are written once none came for `delay`, or `longestWait` after the first of them while
  /// they keep coming, so a turn that streams for minutes is written every `longestWait`.
  public init(
    folder: URL = DeviceCache.defaultFolder, limits: Limits = Limits(), delay: TimeInterval = 2,
    longestWait: TimeInterval = 10
  ) {
    self.folder = folder
    self.limits = limits
    self.delay = delay
    self.longestWait = max(delay, longestWait)
  }

  /// The bytes written since it was made, for the benches.
  public var bytesWritten: Int { state.withLock { $0.bytesWritten } }

  // MARK: Reading

  public func lists(_ hostId: String) -> CachedLists? {
    let file = listsFile(hostId)
    if case .lists(let lists)? = state.withLock({ $0.pending[file]?.content }) { return lists }
    return read(CachedLists.self, from: file)
  }

  public func thread(_ sessionId: String, on hostId: String) -> CachedThread? {
    let file = threadFile(sessionId, on: hostId)
    switch state.withLock({ $0.pending[file]?.content }) {
    case .thread(let thread, let savedAt):
      if let cached = trimmed(thread, savedAt: savedAt, file: file) { return cached }
    case .latest(let latest, let savedAt) where Thread.isMainThread:
      if let thread = MainActor.assumeIsolated(latest), let cached = trimmed(thread, savedAt: savedAt, file: file) {
        return cached
      }
    default:
      break
    }
    return read(CachedThread.self, from: file)
  }

  private func read<T: Codable>(_ type: T.Type, from file: URL) -> T? {
    // Missing, or unreadable while the phone is locked.
    guard let data = try? Data(contentsOf: file) else { return nil }
    do {
      let saved = try JSONValue(parsing: data).decode(as: File<T>.self)
      return saved.version == 1 ? saved.content : nil
    } catch {
      Logger.cache.error("\(file.lastPathComponent) is invalid: \(error.localizedDescription)")
      return nil
    }
  }

  // MARK: Saving

  public func save(_ lists: CachedLists, for hostId: String) {
    put(.lists(lists), at: listsFile(hostId), for: hostId)
  }

  /// Saves the thread's session and its latest entries, as many as the limits allow.
  public func save(_ thread: ThreadState, on hostId: String, at date: Date = .now) {
    put(.thread(thread, savedAt: date), at: threadFile(thread.session.id, on: hostId), for: hostId)
  }

  /// Saves a session's thread as `latest` gives it when the write comes, a moment later, so a
  /// thread that changes with every batch is not kept here, and copied by its next change, at each
  /// one. Nil from `latest` then leaves the copy saved before.
  public func save(
    threadOf sessionId: String, on hostId: String, at date: Date = .now,
    latest: @escaping @MainActor @Sendable () -> ThreadState?
  ) {
    put(.latest(latest, savedAt: date), at: threadFile(sessionId, on: hostId), for: hostId)
  }

  private func put(_ content: Content, at file: URL, for hostId: String) {
    let schedule = state.withLock { state in
      state.pending[file] = Pending(
        hostId: hostId, generation: state.generations[hostId, default: 0], cleared: state.cleared, content: content)
      state.lastSave = .now()
      if state.firstSave == nil { state.firstSave = state.lastSave }
      guard !state.scheduled else { return false }
      state.scheduled = true
      return true
    }
    if schedule { queue.asyncAfter(deadline: .now() + delay) { self.writeWhenDue() } }
  }

  /// Writes what is waiting now, as before the app is suspended, and tries again what could not be
  /// written while the phone was locked.
  public func flush() {
    queue.async { self.writeLatest(then: false) }
  }

  /// Writes once no save came for `delay` or the oldest waiting came `longestWait` ago, else waits
  /// until then; and once written, waits for what was saved meanwhile.
  private func writeWhenDue() {
    enum Next {
      case idle, wait(DispatchTime), write
    }
    let next = state.withLock { state -> Next in
      guard let first = state.firstSave else {
        state.scheduled = false
        return .idle
      }
      let due = min(state.lastSave + delay, first + longestWait)
      return due > .now() ? .wait(due) : .write
    }
    switch next {
    case .idle: return
    case .wait(let due): queue.asyncAfter(deadline: due) { self.writeWhenDue() }
    case .write: writeLatest(then: true)
    }
  }

  /// Writes what is waiting, the threads saved by where they are kept read first on the main actor;
  /// `then` goes on to what is saved after.
  private func writeLatest(then next: Bool) {
    guard state.withLock({ $0.pending.values.contains { $0.content.isLatest } }) else {
      write(then: next)
      return
    }
    Task { @MainActor in
      self.readLatest()
      self.queue.async { self.write(then: next) }
    }
  }

  /// Takes now the thread a waiting save would read later from where it is kept, which is about to
  /// let it go, so the save still writes it as it is now.
  @MainActor public func settle(threadOf sessionId: String, on hostId: String) {
    let file = threadFile(sessionId, on: hostId)
    guard case .latest(let latest, let savedAt)? = state.withLock({ $0.pending[file]?.content }),
      let thread = latest()
    else { return }
    state.withLock { state in
      // Unless removed or saved again meanwhile.
      guard state.pending[file]?.content.isLatest == true else { return }
      state.pending[file]?.content = .thread(thread, savedAt: savedAt)
    }
  }

  /// Reads each thread waiting to be read from where it is kept; one no longer there is not written.
  @MainActor private func readLatest() {
    let waiting = state.withLock { $0.pending.filter { $0.value.content.isLatest } }
    // Outside the lock, since `latest` reads the session's model.
    let read = waiting.mapValues { item -> Pending? in
      guard case .latest(let latest, let savedAt) = item.content, let thread = latest() else { return nil }
      var next = item
      next.content = .thread(thread, savedAt: savedAt)
      return next
    }
    state.withLock { state in
      // Unless removed or saved as a thread meanwhile.
      for (file, item) in read where state.pending[file]?.content.isLatest == true { state.pending[file] = item }
    }
  }

  // MARK: Bots' pictures

  /// A Bot's avatar file as this device last read it from the host.
  public func avatar(_ file: String, of botId: String, on hostId: String) -> Data? {
    try? Data(contentsOf: avatarFile(file, of: botId, on: hostId))
  }

  /// Keeps a Bot's avatar file, so the next launch draws it before the host answers.
  public func save(avatar data: Data, as file: String, of botId: String, on hostId: String) {
    let target = avatarFile(file, of: botId, on: hostId)
    let (generation, cleared) = state.withLock { ($0.generations[hostId, default: 0], $0.cleared) }
    queue.async {
      guard self.state.withLock({ $0.generations[hostId, default: 0] == generation && $0.cleared == cleared }) else {
        return
      }
      do {
        try self.write(data, to: target)
      } catch {
        Logger.cache.error("Could not write a Bot's picture: \(error.localizedDescription)")
      }
    }
  }

  /// Deletes a Bot's avatar files but `kept`, the ones its avatar still uses.
  public func removeAvatars(of botId: String, on hostId: String, except kept: Set<String> = []) {
    let target = avatarFolder(of: botId, on: hostId)
    let names = Set(kept.map(Self.fileName))
    queue.async {
      let files = try? FileManager.default.contentsOfDirectory(at: target, includingPropertiesForKeys: nil)
      for file in files ?? [] where !names.contains(file.lastPathComponent) {
        try? FileManager.default.removeItem(at: file)
      }
    }
  }

  // MARK: Removing

  /// Deletes all this device saved of the host, and what was still waiting to be written.
  public func remove(_ hostId: String) {
    state.withLock { state in
      state.generations[hostId, default: 0] += 1
      state.pending = state.pending.filter { $0.value.hostId != hostId }
    }
    // On the queue, so a write already under way cannot leave a file behind.
    let target = hostFolder(hostId)
    queue.sync {
      guard FileManager.default.fileExists(atPath: target.path) else { return }
      do {
        try FileManager.default.removeItem(at: target)
      } catch {
        Logger.cache.error("Could not delete a host's cache: \(error.localizedDescription)")
      }
    }
  }

  /// Deletes all this device saved of every host, and what was still waiting to be written, as when
  /// the user clears it; each host's lists and threads are saved again as they change.
  public func removeAll() {
    state.withLock { state in
      state.cleared += 1
      state.pending = [:]
    }
    let target = folder
    queue.sync {
      guard FileManager.default.fileExists(atPath: target.path) else { return }
      do {
        try FileManager.default.removeItem(at: target)
      } catch {
        Logger.cache.error("Could not delete the cache: \(error.localizedDescription)")
      }
    }
  }

  /// The bytes the saved lists, threads and pictures take on disk.
  public func size() -> Int64 {
    KeptCopies(folders: [folder]).size()
  }

  /// Writes what is waiting and returns once it is written, for tests.
  func flushNow() {
    queue.sync { write(then: false) }
  }

  /// Reads the threads waiting to be read, then writes what is waiting, for tests.
  @MainActor func flushLatestNow() {
    readLatest()
    queue.sync { write(then: false) }
  }

  private func write(then next: Bool) {
    let work = state.withLock { state in
      // A thread saved after the main actor read the others is read on the next pass.
      let work = state.pending.filter { !$0.value.content.isLatest }
      state.pending = state.pending.filter { $0.value.content.isLatest }
      state.firstSave = state.pending.isEmpty ? nil : state.lastSave
      return work
    }
    defer { if next { writeWhenDue() } }
    // Oldest first, so the files' dates order the threads as they were saved.
    for (file, item) in work.sorted(by: { $0.value.content.savedAt < $1.value.content.savedAt }) {
      do {
        try write(item.content, to: file)
      } catch {
        Logger.cache.error("Could not write \(file.lastPathComponent): \(error.localizedDescription)")
        state.withLock { state in
          // Kept for the next write unless a newer save replaced it or the host was removed since.
          guard state.pending[file] == nil, state.generations[item.hostId, default: 0] == item.generation,
            state.cleared == item.cleared
          else {
            return
          }
          state.pending[file] = item
        }
      }
    }
  }

  private func write(_ content: Content, to file: URL) throws {
    let data: Data
    switch content {
    case .lists(let lists):
      data = try JSONEncoder().encode(File(content: lists))
    case .thread(let thread, let savedAt):
      // Nothing fits: the copy saved before stays.
      guard let cached = trimmed(thread, savedAt: savedAt, file: file) else { return }
      data = try JSONEncoder().encode(File(content: cached))
    case .latest:
      // Read on the main actor first; `write()` leaves it waiting until then.
      return
    }
    try write(data, to: file)
    guard case .thread = content else { return }
    try? FileManager.default.setAttributes([.modificationDate: content.savedAt], ofItemAtPath: file.path)
    evictThreads(in: file.deletingLastPathComponent())
  }

  private func write(_ data: Data, to file: URL) throws {
    try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    var root = folder
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    try root.setResourceValues(values)
    // Unless open, so a write in the background after the phone locks still lands.
    try data.write(to: file, options: [.atomic, .completeFileProtectionUnlessOpen])
    state.withLock { $0.bytesWritten += data.count }
  }

  /// The thread's latest entries within the limits, or nil when it has entries and none fits. An
  /// entry measured when `file` was trimmed before is not encoded again while its version holds.
  private func trimmed(_ thread: ThreadState, savedAt: Date, file: URL) -> CachedThread? {
    let encoder = JSONEncoder()
    let known = state.withLock { $0.sizes[file] } ?? [:]
    var measured: [String: (version: Int, size: Int)] = [:]
    var entries: [JSONObject] = []
    var bytes = 0
    for id in thread.order.reversed() {
      // 本地乐观发送占位气泡不持久化到磁盘缓存，防止重开应用残留未确认消息
      if PendingOptimisticSend.isOptimistic(id: id) { continue }
      guard entries.count < limits.entriesPerThread else { break }
      guard let entry = thread.raw[id] else { continue }
      let version = thread.versions[id]
      let size: Int
      if let version, let was = known[id], was.version == version {
        size = was.size
      } else {
        guard let encoded = try? encoder.encode(JSONValue.object(entry)).count else { break }
        size = encoded
      }
      // Entries in a row from the end, so a saved thread has no hole in it.
      guard bytes + size <= limits.bytesPerThread else { break }
      if let version { measured[id] = (version, size) }
      bytes += size
      entries.append(entry)
    }
    state.withLock { state in
      state.sizes[file] = measured
      state.sized.removeAll { $0 == file }
      state.sized.append(file)
      while state.sized.count > Self.sizedThreads { state.sizes[state.sized.removeFirst()] = nil }
    }
    if entries.isEmpty && !thread.order.isEmpty { return nil }
    return CachedThread(savedAt: savedAt, session: thread.sessionJSON, entries: entries.reversed())
  }

  private func evictThreads(in folder: URL) {
    let fileManager = FileManager.default
    let key = URLResourceKey.contentModificationDateKey
    guard let files = try? fileManager.contentsOfDirectory(at: folder, includingPropertiesForKeys: [key]) else {
      return
    }
    let threads = files.filter { $0.pathExtension == "json" }
    guard threads.count > limits.threadsPerHost else { return }
    let dated: [(file: URL, date: Date)] = threads.map { file in
      (file, (try? file.resourceValues(forKeys: [key]).contentModificationDate) ?? .distantPast)
    }
    let newestFirst = dated.sorted { $0.date > $1.date }
    for old in newestFirst.dropFirst(limits.threadsPerHost) { try? fileManager.removeItem(at: old.file) }
  }

  // MARK: Files

  private func hostFolder(_ hostId: String) -> URL {
    folder.appending(path: Self.fileName(hostId), directoryHint: .isDirectory)
  }

  private func listsFile(_ hostId: String) -> URL {
    hostFolder(hostId).appending(path: "lists.json")
  }

  private func threadFile(_ sessionId: String, on hostId: String) -> URL {
    hostFolder(hostId).appending(path: "threads/\(Self.fileName(sessionId)).json")
  }

  private func avatarFolder(of botId: String, on hostId: String) -> URL {
    hostFolder(hostId).appending(path: "avatars/\(Self.fileName(botId))", directoryHint: .isDirectory)
  }

  private func avatarFile(_ file: String, of botId: String, on hostId: String) -> URL {
    avatarFolder(of: botId, on: hostId).appending(path: Self.fileName(file))
  }

  /// Ids come from the host, so they name no file directly.
  private static func fileName(_ id: String) -> String {
    SHA256.hash(data: Data(id.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
  }
}

extension Logger {
  static let cache = Logger(subsystem: "sh.kettu.ios", category: "cache")
}
