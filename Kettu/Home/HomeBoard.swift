import KettuKit
import Observation
import SwiftUI

/// What Home's list shows, kept apart from the summaries it is made of. Sessions at work send
/// theirs many times a second, and a list made again for each took the frames of a scroll, a tap
/// or a menu. The list is made again when something it reads changed, a few times a second at
/// most, never while it moves under a finger nor behind the page that covers it.
///
/// What the user changes shows at once: a change of the `Key` in the same draw, and the first
/// change after a quiet moment on the next turn of the run loop.
@Observable
final class HomeBoard {
  /// What the user sets about the list, whose change is drawn with its animation.
  struct Key: Equatable {
    /// The computers themselves: one paired again is another object with the same id.
    let hosts: [ObjectIdentifier]
    let only: HomeOnly
    let layout: HomeProjectLayout
    let sort: HomeProjectSort
    let showEmpty: Bool
    let projectOrder: [String]
    let pinnedProjectOrder: [String]
    let botOrder: String
    let pinnedBotOrder: String

    init(_ app: AppModel, hosts: [HostModel], botOrder: String, pinnedBotOrder: String = "") {
      self.hosts = hosts.map(ObjectIdentifier.init)
      only = app.homeOnly
      layout = app.homeProjectLayout
      sort = app.homeProjectSort
      showEmpty = app.homeShowEmptyProjects
      projectOrder = app.homeFlatProjectOrder
      pinnedProjectOrder = app.homePinnedProjectOrder
      self.botOrder = botOrder
      self.pinnedBotOrder = pinnedBotOrder
    }
  }

  /// The least time between two makings of the list.
  private static let beat = Duration.milliseconds(400)
  @ObservationIgnored private static let boards = NSHashTable<HomeBoard>.weakObjects()

  /// Counts the lists made after the first, for the view that shows them.
  private var version = 0
  @ObservationIgnored private var kept = HomeContent()
  @ObservationIgnored private var key: Key?
  @ObservationIgnored private var make: (() -> HomeContent)?
  /// The reading whose changes count; an older one's are of a list already made again.
  @ObservationIgnored private var reading = 0
  @ObservationIgnored private var madeAt = ContinuousClock.now
  @ObservationIgnored private var stale = false
  @ObservationIgnored private var due: Task<Void, Never>?
  /// The list is dragged or coasting.
  @ObservationIgnored private var moving = false
  /// Another page covers Home.
  @ObservationIgnored private var covered = false

  init() { Self.boards.add(self) }

  /// The list as `make` builds it, from the last reading unless the key changed.
  func content(_ key: Key, make: @escaping () -> HomeContent) -> HomeContent {
    _ = version
    if self.key != key {
      self.key = key
      self.make = make
      kept = read(make)
    }
    return kept
  }

  func setMoving(_ now: Bool) {
    guard moving != now else { return }
    moving = now
    if !now { schedule() }
  }

  func setCovered(_ now: Bool) {
    guard covered != now else { return }
    covered = now
    if now {
      due?.cancel()
      due = nil
      // A fling that the page cut short may never say that it ended.
      moving = false
    } else if stale {
      refresh()
    }
  }

  /// Shows what just changed within the caller's animation, as when a deleted row's place closes or
  /// a project is dragged over another.
  static func refreshNow() {
    for board in boards.allObjects where board.stale && !board.covered { board.refresh() }
  }

  private func read(_ make: () -> HomeContent) -> HomeContent {
    reading += 1
    let reading = reading
    madeAt = .now
    stale = false
    return withObservationTracking(make) { [weak self] in
      // Before the new value is there, on the main actor with everything Home reads.
      MainActor.assumeIsolated { self?.changed(reading) }
    }
  }

  private func changed(_ reading: Int) {
    guard reading == self.reading else { return }
    stale = true
    schedule()
  }

  private func schedule() {
    guard stale, !moving, !covered, due == nil else { return }
    let at = madeAt + Self.beat
    due = Task { [weak self] in
      if at > .now { try? await Task.sleep(until: at, clock: .continuous) }
      guard !Task.isCancelled, let self else { return }
      due = nil
      // Held once the list moves or is covered, whose end asks for it again.
      if stale, !moving, !covered { refresh() }
    }
  }

  private func refresh() {
    guard let make else { return }
    due?.cancel()
    due = nil
    let next = read(make)
    guard next != kept else { return }
    kept = next
    version += 1
  }
}
