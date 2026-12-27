#if DEBUG
  import KettuKit
  import Observation
  import QuartzCore
  import UIKit
  import os

  /// The session benches, which a Debug build runs when launched with `-KettuBench`: the panel
  /// gallery's main session opens on `BenchThread`, is scrolled 40,000 pt up from its end and back
  /// at a fixed step a frame, then follows a turn streamed into it at an agent's pace, while two
  /// other sessions its cards show send their summaries every 500 ms in turn. Each bench's
  /// main thread time, hitches, long frames and 95th percentile frame go to
  /// `Documents/bench/latest.json`, which `tools/bench.sh` prints, with the bytes the device cache
  /// wrote and the code parses started while the turn streamed. `-KettuBench scroll` or `stream`
  /// runs one of them; `memory` reads the app's footprint instead, at Home, with six screenshots'
  /// thumbnails on screen, with six pictures in replies on screen, and back at Home after 20
  /// sessions were opened in turn; `idle` times the main thread for 30 s in a session left idle
  /// with Ultracode on; `code` streams a reply that prints a long module in one code block and counts
  /// its parses; `open` opens sessions this device saved, timing the tap, the push and the Open
  /// session and First frame intervals; `home` keeps Home with a few hundred sessions still, then
  /// scrolls it, while some of them send summaries; `usage` does the same with Usage's statistics
  /// while a computer reads its agents' logs; `hand` times the open thread for 20 s while a finger,
  /// or a UI test, scrolls it, and `live` does while the turn is written; `busy` scrolls it while the
  /// home bench's sessions work.
  @Observable
  final class SessionBench {
    static let shared = SessionBench()

    static var isOn: Bool { which != nil }
    static var isMemory: Bool { which == "memory" }
    static var isIdle: Bool { which == "idle" }
    static var isCode: Bool { which == "code" }
    static var isOpen: Bool { which == "open" }
    static var isHome: Bool { which == "home" }
    static var isUsage: Bool { which == "usage" }
    /// The scroll bench's thread on a computer with the home bench's sessions at work.
    static var isBusy: Bool { which == "busy" }
    /// The thread moved by hand, sent in pages.
    static var isHand: Bool { which == "hand" || which == "live" }
    /// The scroll and stream benches, which run on `BenchThread`'s session.
    static var opensThread: Bool { isOn && !isMemory && !isIdle && !isCode && !isOpen && !isHome && !isUsage }
    private static var which: String? { UserDefaults.standard.string(forKey: "KettuBench") }
    /// The latest draw of a saved thread, and the latest Open session and First frame intervals as
    /// their signposts time them, in ms.
    static var savedThreadMs: Double?
    static var savedReadMs: Double?
    static var openSessionMs: Double?
    static var firstFrameMs: Double?
    /// Code blocks' Tree-sitter parses started so far.
    static var parsesStarted = 0
    /// Code blocks' Tree-sitter parses running now, and the most that ran at once.
    static var parsesRunning = 0 {
      didSet { mostParsesAtOnce = max(mostParsesAtOnce, parsesRunning) }
    }
    static var mostParsesAtOnce = 0
    /// The gallery computer's device cache in the scroll, stream, open and home benches, in a folder
    /// of its own each launch, as a paired computer has one.
    static let cache: DeviceCache? =
      isOn && !isMemory && !isIdle && !isCode && !isUsage
      ? DeviceCache(
        folder: URL.temporaryDirectory.appending(path: "bench-cache-\(UUID().uuidString)", directoryHint: .isDirectory))
      : nil

    /// The bench moves the thread's list, which the session's screen takes for a finger's drag.
    private(set) var driving = false

    private static let distance: CGFloat = 40_000
    private static let step: CGFloat = 30

    /// Opens the session and runs the benches once its live thread is drawn.
    func start(in app: AppModel) {
      guard let host = app.hosts.first else { return }
      if Self.isMemory {
        Task { await memory(app, host) }
        return
      }
      if Self.isIdle {
        Task { await idle(app, host) }
        return
      }
      if Self.isCode {
        Task { await code(app, host) }
        return
      }
      if Self.isOpen {
        Task { await open(app, host) }
        return
      }
      if Self.isHome {
        Task { await home(app, host) }
        return
      }
      if Self.isUsage {
        Task { await usage() }
        return
      }
      Task {
        app.open(SessionRef(hostId: host.id, sessionId: BenchThread.sessionId), regular: false)
        let model = host.session(BenchThread.sessionId)
        // The thread's list is the one many screens tall, once the session's screen has drawn it.
        var found: UIScrollView?
        for _ in 0..<120 {
          if model.thread != nil, model.cachedAt == nil, let list = Self.threadList(),
            list.contentSize.height > list.bounds.height * 3
          {
            found = list
            break
          }
          try? await Task.sleep(for: .milliseconds(500))
        }
        guard let list = found else {
          Logger.bench.error("No thread list on screen")
          return
        }
        // The first rows and the maths in them settle before anything is timed.
        try? await Task.sleep(for: .seconds(3))
        var result = BenchResult(
          device: Self.deviceModel, system: "\(UIDevice.current.systemName) \(UIDevice.current.systemVersion)",
          maximumFramesPerSecond: list.window?.windowScene?.screen.maximumFramesPerSecond ?? 60,
          entries: model.entries.count, rows: model.items.count)
        let which = Self.which ?? "all"
        let others = others(host)
        if Self.isBusy {
          others.cancel()
          let sent = Sent()
          let sending = keepBusy(host, sent)
          result.busy = await scroll(list, by: 15_000, wide: &result.wideViews)
          sending.cancel()
          Self.write(result)
          return
        }
        if Self.isHand {
          let writing = which == "live" ? Task { _ = await stream(host) } : nil
          defer { writing?.cancel() }
          let until = ContinuousClock.now + .seconds(20)
          let hand = HandWatch(list)
          result.hand = await Self.measure {
            hand.look()
            return ContinuousClock.now < until
          }
          result.handMoves = hand.moves
          others.cancel()
          Self.write(result)
          return
        }
        if which != "stream" { result.scroll = await scroll(list, wide: &result.wideViews) }
        if which != "scroll" {
          try? await Task.sleep(for: .seconds(1))
          let written = Self.cache?.bytesWritten ?? 0
          let parses = Self.parsesStarted
          result.stream = await stream(host)
          result.streamCodeParses = Self.parsesStarted - parses
          // The write that follows the turn's last save too.
          try? await Task.sleep(for: .seconds(3))
          result.streamCacheBytes = (Self.cache?.bytesWritten ?? 0) - written
        }
        others.cancel()
        result.contentHeight = Double(list.contentSize.height.rounded())
        Self.write(result)
      }
    }

    /// The footprint at Home once settled; with the screenshots' session on screen; back at Home
    /// after each of the 20 sessions, each opened from Home until its live thread is drawn; and a
    /// few seconds after the last.
    private func memory(_ app: AppModel, _ host: HostModel) async {
      try? await Task.sleep(for: .seconds(3))
      var memory = BenchMemory(home: await Self.settledFootprint())
      var result = BenchResult(
        device: Self.deviceModel, system: "\(UIDevice.current.systemName) \(UIDevice.current.systemVersion)",
        maximumFramesPerSecond: 0, entries: 0, rows: 0)
      guard await show(BenchThread.shotsId, app, host) else {
        Logger.bench.error("The screenshots' session was not drawn")
        return
      }
      // Six pictures decoded by then, at whatever size the thumbnails take them.
      try? await Task.sleep(for: .seconds(2))
      memory.shots = await Self.settledFootprint()
      app.popToRoot()
      try? await Task.sleep(for: .seconds(2))
      memory.homeAfterShots = await Self.settledFootprint()
      guard await show(BenchThread.picturesId, app, host) else {
        Logger.bench.error("The pictures' session was not drawn")
        return
      }
      // The six pictures read and decoded by then.
      try? await Task.sleep(for: .seconds(2))
      memory.pictures = await Self.settledFootprint()
      app.popToRoot()
      try? await Task.sleep(for: .seconds(2))
      memory.homeAfterPictures = await Self.settledFootprint()
      for index in 1...BenchThread.memorySessions {
        let id = BenchThread.memoryId(index)
        guard await show(id, app, host) else {
          Logger.bench.error("Session \(id, privacy: .public) was not drawn")
          return
        }
        if index == 1 {
          result.entries = host.session(id).entries.count
          result.rows = host.session(id).items.count
        }
        try? await Task.sleep(for: .seconds(1.5))
        app.popToRoot()
        try? await Task.sleep(for: .seconds(1))
        memory.series.append(Self.footprint())
      }
      try? await Task.sleep(for: .seconds(3))
      memory.sessions = await Self.settledFootprint()
      let opened = (1...BenchThread.memorySessions).map(BenchThread.memoryId)
      memory.threads = ([BenchThread.shotsId, BenchThread.picturesId] + opened).count { host.loadedThread($0) != nil }
      result.memory = memory
      Self.write(result)
    }

    /// The main thread's time over 30 s in a session left idle with Ultracode on, once it settled.
    private func idle(_ app: AppModel, _ host: HostModel) async {
      try? await Task.sleep(for: .seconds(3))
      guard await show(BenchThread.idleId, app, host) else {
        Logger.bench.error("The idle session was not drawn")
        return
      }
      try? await Task.sleep(for: .seconds(3))
      var result = BenchResult(
        device: Self.deviceModel, system: "\(UIDevice.current.systemName) \(UIDevice.current.systemVersion)",
        maximumFramesPerSecond: 0, entries: host.session(BenchThread.idleId).entries.count,
        rows: host.session(BenchThread.idleId).items.count)
      let cpu = Self.mainThreadTime()
      try? await Task.sleep(for: .seconds(30))
      result.idle = BenchIdle(
        seconds: 30, mainThreadSeconds: Self.rounded(Self.mainThreadTime() - cpu),
        ultracode: ComposerOptions.ultracodeOn(host.session(BenchThread.idleId).session?.config ?? []))
      Self.write(result)
    }

    /// A reply streamed into a session at work, 600 characters every 250 ms, that prints a long module
    /// in one code block: the block's parses started and the most at once, and the main thread's
    /// and the whole app's CPU time, from the reply's start to 3 s after its end.
    private func code(_ app: AppModel, _ host: HostModel) async {
      try? await Task.sleep(for: .seconds(3))
      guard await show(BenchThread.codeId, app, host), let channel = PanelGallery.channel else {
        Logger.bench.error("The code session was not drawn")
        return
      }
      try? await Task.sleep(for: .seconds(2))
      var result = BenchResult(
        device: Self.deviceModel, system: "\(UIDevice.current.systemName) \(UIDevice.current.systemVersion)",
        maximumFramesPerSecond: 0, entries: host.session(BenchThread.codeId).entries.count,
        rows: host.session(BenchThread.codeId).items.count)
      let pieces = BenchThread.codeReply()
      var seq = 0
      func send(_ patch: JSONValue) {
        seq += 1
        channel.emit([
          "type": "session.patches",
          "batch": ["sessionId": .string(BenchThread.codeId), "seq": .int(seq), "patches": [patch]],
        ])
      }
      let parses = Self.parsesStarted
      Self.mostParsesAtOnce = Self.parsesRunning
      let start = ContinuousClock.now
      let cpu = Self.mainThreadTime()
      let appCPU = Self.appTime()
      send([
        "op": "entry.add",
        "entry": [
          "kind": "agent", "id": "code-m", "markdown": "", "attachments": [], "streaming": true,
          "at": .double(Date.now.timeIntervalSince1970 * 1000),
        ],
      ])
      for piece in pieces {
        try? await Task.sleep(for: .milliseconds(250))
        send(["op": "entry.appendText", "id": "code-m", "text": .string(piece)])
      }
      try? await Task.sleep(for: .milliseconds(250))
      send(["op": "entry.update", "id": "code-m", "changes": ["streaming": false]])
      try? await Task.sleep(for: .seconds(3))
      result.code = BenchCode(
        seconds: Self.rounded((ContinuousClock.now - start) / .seconds(1)), batches: pieces.count,
        parses: Self.parsesStarted - parses, mostParsesAtOnce: Self.mostParsesAtOnce,
        mainThreadSeconds: Self.rounded(Self.mainThreadTime() - cpu), cpuSeconds: Self.rounded(Self.appTime() - appCPU))
      Self.write(result)
    }

    /// Opens each of the sessions saved on this device from Home, as a tap does, then again once
    /// their threads were let go: first with no model of the session yet, then with one. The
    /// computer takes 150 ms to answer each call or batch of calls, so the push draws what the
    /// device saved. Then one more saved session whose computer takes 3 s to answer, and one open
    /// session through three reconnects.
    private func open(_ app: AppModel, _ host: HostModel) async {
      guard let cache = Self.cache else { return }
      let now = Date.now.timeIntervalSince1970 * 1000
      for id in (1...BenchThread.openSessions).map(BenchThread.openId) + [BenchThread.slowOpenId] {
        guard let whole = BenchThread.snapshot(id, now: now, saved: true),
          let snapshot: SessionSnapshot = try? whole.decode(), let thread = try? ThreadState(snapshot: snapshot)
        else {
          Logger.bench.error("Could not save the open bench's sessions")
          return
        }
        cache.save(thread, on: host.id)
      }
      cache.flush()
      try? await Task.sleep(for: .seconds(4))
      var result = BenchResult(
        device: Self.deviceModel, system: "\(UIDevice.current.systemName) \(UIDevice.current.systemVersion)",
        maximumFramesPerSecond: 0, entries: 0, rows: 0)
      var runs: [BenchOpenRun] = []
      for round in 1...2 {
        for index in 1...BenchThread.openSessions {
          guard let run = await openOnce(BenchThread.openId(index), round: round, app, host) else { return }
          runs.append(run)
          app.popToRoot()
          try? await Task.sleep(for: .seconds(1.5))
        }
        // Lets the threads go, as leaving enough sessions or a memory warning does, so the second
        // round draws them from the device again.
        host.screens.releaseKept()
        host.releaseThreads(all: true)
        try? await Task.sleep(for: .seconds(1))
      }
      result.slowOpen = await slowOnce(app, host)
      var reopens: [Double] = []
      for _ in 1...3 {
        guard let ms = await reopenOnce(BenchThread.openId(1), app, host) else { return }
        reopens.append(Self.rounded(ms))
      }
      result.entries = host.session(BenchThread.openId(1)).entries.count
      result.open = runs
      result.reopenMs = reopens
      Self.write(result)
    }

    /// A saved session whose computer takes 3 s to answer: the entries drawn at the tap and 2 s on,
    /// before the answer came, and the frames from the tap to 2.5 s on.
    private func slowOnce(_ app: AppModel, _ host: HostModel) async -> BenchSlowOpen? {
      let id = BenchThread.slowOpenId
      guard let saved = Self.cache?.thread(id, on: host.id)?.entries.count else { return nil }
      final class Until { var end: ContinuousClock.Instant? }
      let until = Until()
      let clock = FrameClock()
      let frames = Task { await clock.run { until.end.map { ContinuousClock.now < $0 } ?? true } }
      try? await Task.sleep(for: .milliseconds(100))
      until.end = .now + .milliseconds(2500)
      app.open(SessionRef(hostId: host.id, sessionId: id), regular: false)
      let model = host.session(id)
      let atOnce = model.entries.count
      try? await Task.sleep(for: .seconds(2))
      let beforeLive = model.cachedAt != nil ? model.entries.count : nil
      await frames.value
      for _ in 0..<40 where model.cachedAt != nil { try? await Task.sleep(for: .milliseconds(100)) }
      app.popToRoot()
      try? await Task.sleep(for: .seconds(1.5))
      return BenchSlowOpen(
        saved: saved, drawnAtOnce: atOnce, drawnBeforeLive: beforeLive,
        longestFrameMs: Self.rounded((clock.lengths.max() ?? 0) * 1000),
        framesOver33ms: clock.lengths.count { $0 > 0.033 })
    }

    /// From the connection coming back to the session on screen live again, with what it missed
    /// meanwhile; nil when it never was.
    private func reopenOnce(_ id: String, _ app: AppModel, _ host: HostModel) async -> Double? {
      guard await show(id, app, host), let channel = PanelGallery.channel else { return nil }
      try? await Task.sleep(for: .seconds(1))
      let model = host.session(id)
      channel.change(to: .reconnecting)
      try? await Task.sleep(for: .milliseconds(500))
      let start = ContinuousClock.now
      channel.change(to: .connected)
      var waited = 0
      while model.cachedAt != nil, waited < 1000 {
        try? await Task.sleep(for: .milliseconds(5))
        waited += 1
      }
      let ms = (ContinuousClock.now - start) / .milliseconds(1)
      app.popToRoot()
      try? await Task.sleep(for: .seconds(1.5))
      return model.cachedAt == nil ? ms : nil
    }

    /// One tap: the main thread's time in it, the frames of the second after it, and the Open
    /// session and First frame intervals; nil when the session never came.
    private func openOnce(_ id: String, round: Int, _ app: AppModel, _ host: HostModel) async -> BenchOpenRun? {
      Self.savedThreadMs = nil
      Self.savedReadMs = nil
      Self.openSessionMs = nil
      Self.firstFrameMs = nil
      final class Tap { var at: ContinuousClock.Instant? }
      let tap = Tap()
      let clock = FrameClock()
      let frames = Task { await clock.run { tap.at.map { ContinuousClock.now - $0 < .seconds(1) } ?? true } }
      // The clock's first frames come before the tap, so the frame the tap holds up is timed.
      try? await Task.sleep(for: .milliseconds(100))
      let start = ContinuousClock.now
      tap.at = start
      app.open(SessionRef(hostId: host.id, sessionId: id), regular: false)
      let tapMs = (ContinuousClock.now - start) / .milliseconds(1)
      let model = host.session(id)
      var waited = 0
      while model.thread == nil || model.cachedAt != nil || Self.firstFrameMs == nil, waited < 200 {
        try? await Task.sleep(for: .milliseconds(50))
        waited += 1
      }
      await frames.value
      guard model.thread != nil, model.cachedAt == nil else {
        Logger.bench.error("Session \(id, privacy: .public) was not drawn")
        return nil
      }
      return BenchOpenRun(
        round: round, tapMs: Self.rounded(tapMs), longestFrameMs: Self.rounded((clock.lengths.max() ?? 0) * 1000),
        framesOver33ms: clock.lengths.count { $0 > 0.033 }, savedThreadMs: Self.savedThreadMs.map(Self.rounded),
        savedReadMs: Self.savedReadMs.map(Self.rounded), openSessionMs: Self.openSessionMs.map(Self.rounded),
        firstFrameMs: Self.firstFrameMs.map(Self.rounded))
    }

    /// Home with the home bench's sessions in their six projects: 10 s left still, then its list
    /// scrolled to the end and back at a fixed step a frame, while the sessions at work send their
    /// summaries in turn, one every 100 ms throughout.
    private func home(_ app: AppModel, _ host: HostModel) async {
      var found: UIScrollView?
      for _ in 0..<120 {
        if host.homeTree.count > 200, host.projects.count >= BenchThread.homeProjectNames.count,
          let list = Self.threadList(), list.contentSize.height > 0
        {
          found = list
          break
        }
        try? await Task.sleep(for: .milliseconds(500))
      }
      guard let list = found else {
        Logger.bench.error("Home's list was not drawn")
        return
      }
      try? await Task.sleep(for: .seconds(3))
      var result = BenchResult(
        device: Self.deviceModel, system: "\(UIDevice.current.systemName) \(UIDevice.current.systemVersion)",
        maximumFramesPerSecond: list.window?.windowScene?.screen.maximumFramesPerSecond ?? 60,
        entries: host.summaries.count, rows: host.homeTree.count)
      let sent = Sent()
      let sending = keepBusy(host, sent)
      let before = PanelGallery.channel?.answered ?? [:]
      let cpu = Self.mainThreadTime()
      try? await Task.sleep(for: .seconds(10))
      var calls: [String: Int] = [:]
      for (method, count) in PanelGallery.channel?.answered ?? [:] where count > before[method, default: 0] {
        calls[method] = count - before[method, default: 0]
      }
      result.homeStill = BenchHomeStill(
        seconds: 10, mainThreadSeconds: Self.rounded(Self.mainThreadTime() - cpu), summaries: sent.count,
        calls: calls)
      result.scroll = await Self.downAndUp(list)
      sending.cancel()
      result.contentHeight = Double(list.contentSize.height.rounded())
      Self.write(result)
    }

    /// Usage's statistics of the gallery's computers: 10 s left still, then scrolled to the end and
    /// back three times, while a computer that reads its agents' logs says how far it is every
    /// 100 ms and that its usage changed every 2 s.
    private func usage() async {
      try? await Task.sleep(for: .seconds(6))
      guard let list = Self.tallest(UIScrollView.self), list.contentSize.height > list.bounds.height,
        let channel = UsageGallery.channel, var status = try? await channel.request("usage.status", [:]).objectValue
      else {
        Logger.bench.error("Usage's statistics were not drawn")
        return
      }
      var result = BenchResult(
        device: Self.deviceModel, system: "\(UIDevice.current.systemName) \(UIDevice.current.systemVersion)",
        maximumFramesPerSecond: list.window?.windowScene?.screen.maximumFramesPerSecond ?? 60, entries: 0, rows: 0)
      let sending = Task {
        for index in 1... {
          try? await Task.sleep(for: .milliseconds(100))
          if Task.isCancelled { return }
          status["scanning"] = [
            "files": 5000, "bytes": 5_000_000, "doneFiles": .int(index), "doneBytes": .int(index * 900),
          ]
          channel.emit(["type": "usage.status", "status": .object(status)])
          if index % 20 == 0 { channel.emit(["type": "usage.changed"]) }
        }
      }
      let cpu = Self.mainThreadTime()
      try? await Task.sleep(for: .seconds(10))
      result.usageStill = BenchStill(seconds: 10, mainThreadSeconds: Self.rounded(Self.mainThreadTime() - cpu))
      result.scroll = await Self.downAndUp(list, times: 3)
      sending.cancel()
      result.contentHeight = Double(list.contentSize.height.rounded())
      Self.write(result)
    }

    /// Scrolls a list from its top to its end and back, a fixed step each frame.
    private static func downAndUp(_ list: UIScrollView, times: Int = 1) async -> BenchPass {
      let top = -list.adjustedContentInset.top
      var down = true
      var left = times
      return await measure {
        let end = list.contentSize.height - list.bounds.height + list.adjustedContentInset.bottom
        if down {
          list.contentOffset.y = min(end, list.contentOffset.y + step)
          if list.contentOffset.y >= end { down = false }
          return true
        }
        list.contentOffset.y = max(top, list.contentOffset.y - step)
        guard list.contentOffset.y <= top else { return true }
        down = true
        left -= 1
        return left > 0
      }
    }

    private final class Sent { var count = 0 }

    /// The home bench's sessions at work send their summaries in turn, one every 100 ms, until
    /// cancelled.
    private func keepBusy(_ host: HostModel, _ sent: Sent) -> Task<Void, Never> {
      let summaries = BenchThread.homeRunning.compactMap { id in
        host.summaries[id].flatMap { try? JSONValue(encoding: $0).objectValue }
      }
      // Every tenth is one of a session that waits for a permission, whose request Home shows.
      let waiting = BenchThread.homeWaiting.compactMap { id in
        host.summaries[id].flatMap { try? JSONValue(encoding: $0).objectValue }
      }
      return Task {
        guard let channel = PanelGallery.channel, !summaries.isEmpty, !waiting.isEmpty else { return }
        for index in 0... {
          try? await Task.sleep(for: .milliseconds(100))
          if Task.isCancelled { return }
          var changed = index % 10 == 9 ? waiting[index / 10 % waiting.count] : summaries[index % summaries.count]
          changed["updatedAt"] = .double(Date.now.timeIntervalSince1970 * 1000)
          channel.emit(["type": "session.summary", "summary": .object(changed)])
          sent.count += 1
        }
      }
    }

    /// Opens a session from Home, as a tap does, and waits for its live thread.
    private func show(_ id: String, _ app: AppModel, _ host: HostModel) async -> Bool {
      app.open(SessionRef(hostId: host.id, sessionId: id), regular: false)
      let model = host.session(id)
      for _ in 0..<240 {
        if model.thread != nil, model.cachedAt == nil { return true }
        try? await Task.sleep(for: .milliseconds(250))
      }
      return false
    }

    /// The footprint once it moves less than half a megabyte in a second, or after 20 s.
    private static func settledFootprint() async -> Double {
      var last = footprint()
      for _ in 0..<20 {
        try? await Task.sleep(for: .seconds(1))
        let now = footprint()
        if abs(now - last) < 0.5 { return now }
        last = now
      }
      return last
    }

    /// The app's memory as the system counts it against the app's limit, in megabytes.
    private static func footprint() -> Double {
      var info = task_vm_info_data_t()
      var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
      let read = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
          task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
        }
      }
      guard read == KERN_SUCCESS else { return 0 }
      return rounded(Double(info.phys_footprint) / 1_048_576)
    }

    /// Up the thread from its end by `distance`, then back down to it, a fixed step each frame.
    private func scroll(
      _ list: UIScrollView, by distance: CGFloat = SessionBench.distance, wide: inout [String: Int]
    ) async -> BenchPass {
      driving = true
      defer { driving = false }
      var travelled: CGFloat = 0
      var up = true
      var found: [ObjectIdentifier: String] = [:]
      var frame = 0
      var atTop = 0
      let pass = await Self.measure {
        frame += 1
        // Now and then, so looking costs the frames little.
        if frame % 20 == 0 { Self.wideViews(in: list, into: &found) }
        let top = -list.adjustedContentInset.top
        let end = max(top, list.contentSize.height + list.adjustedContentInset.bottom - list.bounds.height)
        if up {
          if list.contentOffset.y <= top + 0.5 {
            // The screen draws earlier rows above as the top comes near; it turns back once none
            // came for half a second.
            atTop += 1
            if atTop > 30 { up = false }
            return true
          }
          atTop = 0
          let next = max(top, list.contentOffset.y - Self.step)
          travelled += list.contentOffset.y - next
          list.contentOffset.y = next
          if travelled >= distance { up = false }
          return true
        }
        let next = min(end, list.contentOffset.y + Self.step)
        list.contentOffset.y = next
        return next < end
      }
      for name in found.values { wide[name, default: 0] += 1 }
      return pass
    }

    /// The rest of the running turn, played at its pace while the thread follows its end, with the
    /// session's summary sent again each time a step starts or ends, as the host sends it.
    private func stream(_ host: HostModel) async -> BenchPass {
      guard let channel = PanelGallery.channel else { return BenchPass() }
      guard let summary = host.summaries[BenchThread.sessionId],
        case .object(let fields)? = try? JSONValue(encoding: summary)
      else {
        Logger.bench.error("No summary of the bench's session to send")
        return BenchPass()
      }
      let batches = BenchThread.stream(Date.now.timeIntervalSince1970 * 1000)
      final class Played { var all = false }
      let played = Played()
      Task {
        for (index, batch) in batches.enumerated() {
          try? await Task.sleep(for: batch.pause)
          channel.emit([
            "type": "session.patches",
            "batch": [
              "sessionId": .string(BenchThread.sessionId), "seq": .int(index + 1),
              "patches": .array(batch.patches),
            ],
          ])
          if batch.summary {
            var changed = fields
            changed["updatedAt"] = .double(Date.now.timeIntervalSince1970 * 1000)
            channel.emit(["type": "session.summary", "summary": .object(changed)])
          }
        }
        // The last batch drawn too.
        try? await Task.sleep(for: .milliseconds(500))
        played.all = true
      }
      return await Self.measure { !played.all }
    }

    /// Sends the summaries of the other sessions the thread's cards show again in turn, one every
    /// 500 ms until cancelled, as the host does while those sessions work.
    private func others(_ host: HostModel) -> Task<Void, Never> {
      let channel = PanelGallery.channel
      let summaries = BenchThread.busy.compactMap { id in
        host.summaries[id].flatMap { try? JSONValue(encoding: $0).objectValue }
      }
      if summaries.count < BenchThread.busy.count { Logger.bench.error("Other sessions' summaries are missing") }
      return Task {
        guard let channel, !summaries.isEmpty else { return }
        for index in 0... {
          try? await Task.sleep(for: .milliseconds(500))
          if Task.isCancelled { return }
          var changed = summaries[index % summaries.count]
          changed["updatedAt"] = .double(Date.now.timeIntervalSince1970 * 1000)
          channel.emit(["type": "session.summary", "summary": .object(changed)])
        }
      }
    }

    /// Runs `step` every frame until it returns false, timing the frames and the main thread.
    private static func measure(_ step: @escaping () -> Bool) async -> BenchPass {
      let clock = FrameClock()
      let cpu = mainThreadTime()
      await clock.run(step)
      let lengths = clock.lengths.map { $0 * 1000 }
      let sorted = lengths.sorted()
      let seconds = clock.lengths.reduce(0, +)
      let late = zip(clock.lengths, clock.expected).reduce(0.0) { sum, frame in
        // A frame late by less than half a frame is the clock's jitter, not a hitch.
        frame.0 > frame.1 * 1.5 ? sum + (frame.0 - frame.1) * 1000 : sum
      }
      return BenchPass(
        seconds: rounded(seconds), frames: lengths.count, mainThreadSeconds: rounded(mainThreadTime() - cpu),
        hitchMsPerSecond: rounded(seconds > 0 ? late / seconds : 0), framesOver33ms: lengths.count(where: { $0 > 33 }),
        framesOver50ms: lengths.count(where: { $0 > 50 }),
        p95FrameMs: rounded(sorted.isEmpty ? 0 : sorted[min(sorted.count - 1, Int(Double(sorted.count) * 0.95))]),
        workOver8ms: clock.work.count(where: { $0 > 0.0083 }), workOver16ms: clock.work.count(where: { $0 > 0.0167 }),
        longestWorkMs: rounded((clock.work.max() ?? 0) * 1000))
    }

    private static func rounded(_ value: Double) -> Double { (value * 10).rounded() / 10 }

    /// The main thread's CPU time so far, in seconds; asked on the main thread.
    fileprivate static func mainThreadTime() -> Double {
      var info = thread_basic_info()
      var count = mach_msg_type_number_t(MemoryLayout<thread_basic_info>.size / MemoryLayout<natural_t>.size)
      let read = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
          thread_info(pthread_mach_thread_np(pthread_self()), thread_flavor_t(THREAD_BASIC_INFO), $0, &count)
        }
      }
      guard read == KERN_SUCCESS else { return 0 }
      return Double(info.user_time.seconds + info.system_time.seconds)
        + Double(info.user_time.microseconds + info.system_time.microseconds) / 1_000_000
    }

    /// The CPU time of all the app's threads.
    private static func appTime() -> Double {
      var usage = rusage()
      guard getrusage(RUSAGE_SELF, &usage) == 0 else { return 0 }
      return Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec)
        + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1_000_000
    }

    /// The tallest list on screen, which is the thread's.
    private static func threadList() -> UIScrollView? { tallest(UICollectionView.self) }

    private static func tallest<List: UIScrollView>(_ kind: List.Type) -> List? {
      var tallest: List?
      func look(_ view: UIView) {
        if let list = view as? List, !list.isHidden,
          list.contentSize.height > tallest?.contentSize.height ?? 0
        {
          tallest = list
        }
        view.subviews.forEach(look)
      }
      for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
        scene.windows.forEach(look)
      }
      return tallest
    }

    /// Views in the list's rows laid out wider than the list, by their type, skipping what
    /// scrolls sideways inside a row.
    private static func wideViews(in list: UIScrollView, into found: inout [ObjectIdentifier: String]) {
      let width = list.bounds.width
      func look(_ view: UIView) {
        if view.convert(view.bounds, to: list).width > width + 1 {
          found[ObjectIdentifier(view)] = String(describing: type(of: view))
        }
        if view is UIScrollView { return }
        view.subviews.forEach(look)
      }
      (list as? UICollectionView)?.visibleCells.forEach { $0.contentView.subviews.forEach(look) }
    }

    private static func write(_ result: BenchResult) {
      do {
        let folder = URL.documentsDirectory.appending(path: "bench", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(result)
        let stamp = result.date.replacing(":", with: "-")
        try data.write(to: folder.appending(path: "bench-\(stamp).json"), options: .atomic)
        try data.write(to: folder.appending(path: "latest.json"), options: .atomic)
        Logger.bench.notice("Bench written: \(String(decoding: data, as: UTF8.self), privacy: .public)")
      } catch {
        Logger.bench.error("Could not write the bench: \(error.localizedDescription)")
      }
    }

    /// The simulated model on a simulator, the hardware's otherwise, such as `iPhone18,4`.
    private static var deviceModel: String {
      if let simulated = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] {
        return "\(simulated) simulator"
      }
      var system = utsname()
      uname(&system)
      return withUnsafeBytes(of: &system.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }
  }

  /// What a run measured, with the thread and the device it ran on.
  nonisolated struct BenchResult: Encodable {
    var date = ISO8601DateFormatter().string(from: .now)
    var device: String
    var system: String
    var maximumFramesPerSecond: Int
    var entries: Int
    var rows: Int
    var contentHeight: Double = 0
    var scroll: BenchPass?
    /// The thread moved by hand for 20 s.
    var hand: BenchPass?
    /// How the thread moved under the hand.
    var handMoves: BenchMoves?
    /// The thread scrolled while many other sessions work.
    var busy: BenchPass?
    var stream: BenchPass?
    var memory: BenchMemory?
    var idle: BenchIdle?
    var code: BenchCode?
    /// Each tap of the open bench.
    var open: [BenchOpenRun]?
    /// A saved session opened while its computer is slow to answer.
    var slowOpen: BenchSlowOpen?
    /// From the connection coming back to an open session live again, each time.
    var reopenMs: [Double]?
    /// Home left still while summaries come.
    var homeStill: BenchHomeStill?
    /// Usage's statistics left still while a computer reads its agents' logs.
    var usageStill: BenchStill?
    /// The bytes the device cache wrote from the turn's start to 3 s after its end.
    var streamCacheBytes = 0
    /// The code blocks' parses started while the turn streamed.
    var streamCodeParses = 0
    /// Views in rows laid out wider than the list while it scrolled, by type.
    var wideViews: [String: Int] = [:]
  }

  /// One tap of the open bench: round 1 with no model of the session yet, round 2 with one whose
  /// thread was let go.
  nonisolated struct BenchOpenRun: Encodable {
    var round: Int
    /// The main thread's time in the tap itself, before the push can start.
    var tapMs: Double
    /// The longest frame and the frames over 33 ms in the second after the tap.
    var longestFrameMs: Double
    var framesOver33ms: Int
    /// The main thread's time drawing the thread the device saved, at the tap the first time and
    /// once the screen shows after, and of it the time reading its file.
    var savedThreadMs: Double?
    var savedReadMs: Double?
    /// From the Open session and First frame signposts' points: the read of the session, and from
    /// the tap until its live thread is drawn.
    var openSessionMs: Double?
    var firstFrameMs: Double?
  }

  /// A saved session opened while its computer takes 3 s to answer.
  nonisolated struct BenchSlowOpen: Encodable {
    /// The entries saved, those drawn at the tap, and those drawn 2 s on, before the answer came.
    var saved: Int
    var drawnAtOnce: Int
    var drawnBeforeLive: Int?
    /// The longest frame and the frames over 33 ms from the tap to 2.5 s on.
    var longestFrameMs: Double
    var framesOver33ms: Int
  }

  /// Home left still while the sessions at work send summaries.
  nonisolated struct BenchHomeStill: Encodable {
    var seconds: Double
    var mainThreadSeconds: Double
    var summaries: Int
    /// The calls Home made of the computer meanwhile, by method.
    var calls: [String: Int]
  }

  /// A page left still while events come.
  nonisolated struct BenchStill: Encodable {
    var seconds: Double
    var mainThreadSeconds: Double
  }

  /// The main thread's time in a session left idle with Ultracode on.
  nonisolated struct BenchIdle: Encodable {
    var seconds: Double
    var mainThreadSeconds: Double
    /// Whether the session's options had Ultracode on, so its light was on screen.
    var ultracode: Bool
  }

  /// A long code block streamed into a reply.
  nonisolated struct BenchCode: Encodable {
    var seconds: Double
    var batches: Int
    /// The block's Tree-sitter parses started, and the most of them that ran at once.
    var parses: Int
    var mostParsesAtOnce: Int
    var mainThreadSeconds: Double
    /// Every thread's, the parses' included.
    var cpuSeconds: Double
  }

  /// The app's footprint in megabytes at each point of the memory bench.
  nonisolated struct BenchMemory: Encodable {
    var home: Double
    /// With the screenshots' session on screen, its six thumbnails drawn.
    var shots: Double = 0
    var homeAfterShots: Double = 0
    /// With the session whose replies name six pictures on screen, the pictures drawn.
    var pictures: Double = 0
    var homeAfterPictures: Double = 0
    /// Back at Home after each of the 20 sessions.
    var series: [Double] = []
    /// A few seconds after the last.
    var sessions: Double = 0
    /// The bench's sessions whose threads the app still holds by then.
    var threads = 0
  }

  /// One bench's frames: how long the main thread worked, and how late frames came.
  nonisolated struct BenchPass: Encodable {
    var seconds: Double = 0
    var frames = 0
    /// The main thread's CPU time over the pass.
    var mainThreadSeconds: Double = 0
    /// Time frames came late, per second of the pass.
    var hitchMsPerSecond: Double = 0
    var framesOver33ms = 0
    var framesOver50ms = 0
    var p95FrameMs: Double = 0
    /// Frames the main thread worked longer for than a 120 Hz screen gives it, and than a 60 Hz one
    /// does; unlike late frames, these do not count what else the computer was doing.
    var workOver8ms = 0
    var workOver16ms = 0
    var longestWorkMs: Double = 0
  }

  /// How a thread moved under the hand: what the user sees when it is held up.
  nonisolated struct BenchMoves: Encodable {
    /// How far it went, up and down, in points.
    var travelled: Double = 0
    /// The time it stood at the top of what was drawn while the thread has more above.
    var heldAtTopMs: Double = 0
    /// The times it came to rest from one frame to the next with no finger on it.
    var stops = 0
    /// The times a row on screen moved another way than the thread did.
    var jumps = 0
    var rows = 0
  }

  /// Watches a list each frame for the moves a finger did not make.
  private final class HandWatch {
    private(set) var moves = BenchMoves()
    private let list: UIScrollView
    private var before: (at: CFTimeInterval, moved: CGFloat, row: UICollectionViewCell?, y: CGFloat)?

    init(_ list: UIScrollView) { self.list = list }

    func look() {
      let now = CACurrentMediaTime()
      let offset = list.contentOffset.y
      // A row in the middle, which stays the same one while it is on screen.
      let cells = (list as? UICollectionView)?.visibleCells.filter { !$0.isHidden } ?? []
      let middle = offset + list.bounds.height / 2
      var moved: CGFloat = 0
      if let before, let row = before.row, row.window != nil, cells.contains(row) {
        moved = row.frame.minY - offset - before.y
        // Rows go down by what the thread goes up; one that leaps did not follow the finger.
        if abs(moved - before.moved) > 120, !list.isTracking { moves.jumps += 1 }
        if abs(before.moved) > 8, abs(moved) < 0.5, !list.isTracking { moves.stops += 1 }
        moves.travelled += Double(abs(moved))
      }
      let row = cells.min { abs($0.frame.midY - middle) < abs($1.frame.midY - middle) }
      if let before, offset <= -list.adjustedContentInset.top + 1 { moves.heldAtTopMs += (now - before.at) * 1000 }
      moves.rows = (list as? UICollectionView)?.numberOfItems(inSection: 0) ?? 0
      before = (now, moved, row, (row?.frame.minY ?? 0) - offset)
    }
  }

  /// Calls a step on every frame until it returns false, keeping each frame's length and the
  /// length it was due to have.
  private final class FrameClock: NSObject {
    private(set) var lengths: [Double] = []
    private(set) var expected: [Double] = []
    /// The main thread's CPU time over each frame.
    private(set) var work: [Double] = []
    private var worked = 0.0
    private var last: (at: CFTimeInterval, due: CFTimeInterval)?
    private var step: (() -> Bool)?
    private var finished: CheckedContinuation<Void, Never>?

    func run(_ step: @escaping () -> Bool) async {
      self.step = step
      await withCheckedContinuation { continuation in
        finished = continuation
        let link = CADisplayLink(target: self, selector: #selector(frame(_:)))
        // As fast as the screen goes, so a ProMotion phone is measured at its own rate.
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
      }
    }

    @objc private func frame(_ link: CADisplayLink) {
      if let last {
        lengths.append(link.timestamp - last.at)
        expected.append(last.due - last.at)
        work.append(SessionBench.mainThreadTime() - worked)
      }
      worked = SessionBench.mainThreadTime()
      last = (link.timestamp, link.targetTimestamp)
      guard step?() == true else {
        link.invalidate()
        step = nil
        finished?.resume()
        finished = nil
        return
      }
    }
  }

  extension Logger {
    static let bench = Logger(subsystem: "cn.sparkon.tutti.ios", category: "bench")
  }
#endif
