import KettuKit
import SwiftUI

/// The clients that have the session in front right now, opened from the eye under the title:
/// this phone first, then the computer's own window or other paired devices with what each runs.
/// Nothing while the computer is away.
struct ViewersMenu: View {
  let host: HostModel
  let viewers: [SessionViewer]
  /// The session's worktree branch and its changed files, a row that opens the changes.
  var worktree: (branch: String, files: Int?)?
  /// Optional pull request associated with the session branch.
  var pr: PullRequestRef? = nil
  var maxHeight: CGFloat? = nil
  var width: CGFloat = 276
  var openChanges: () -> Void = {}
  var openPR: ((PullRequestRef) -> Void)? = nil
  @State private var kinds: [String: String] = [:]

  init(
    host: HostModel,
    viewers: [SessionViewer],
    worktree: (branch: String, files: Int?)? = nil,
    pr: PullRequestRef? = nil,
    maxHeight: CGFloat? = nil,
    width: CGFloat = 276,
    openChanges: @escaping () -> Void = {},
    openPR: ((PullRequestRef) -> Void)? = nil
  ) {
    self.host = host
    self.viewers = viewers
    self.worktree = worktree
    self.pr = pr
    self.maxHeight = maxHeight
    self.width = width
    self.openChanges = openChanges
    self.openPR = openPR
  }

  private func name(_ viewer: SessionViewer) -> String {
    viewer.kind == "host" ? host.displayName : viewer.name ?? String(localized: "A device")
  }

  var body: some View {
    MenuCard(maxHeight: maxHeight) {
      row(icon: .phone, name: String(localized: "This iPhone"), note: Text("Tutti on iPhone"))
      ForEach(Array(viewers.enumerated()), id: \.offset) { _, viewer in
        row(icon: icon(viewer), name: name(viewer), note: note(viewer))
      }
      if worktree != nil || pr != nil {
        MenuRule()
      }
      if let worktree {
        Button(action: openChanges) {
          HStack(spacing: 0) {
            row(icon: .branch, name: worktree.branch, note: worktreeNote(worktree.files))
            Image(icon: .chevronRight).font(Typography.icon(14)).foregroundStyle(Palette.ink3).padding(.trailing, 12)
          }
          .contentShape(Rectangle())
        }
        .buttonStyle(MenuCardRowStyle())
      }
      if let pr {
        Button {
          openPR?(pr)
        } label: {
          HStack(spacing: 0) {
            prRow(pr)
            Image(icon: .chevronRight).font(Typography.icon(14)).foregroundStyle(Palette.ink3).padding(.trailing, 12)
          }
          .contentShape(Rectangle())
        }
        .buttonStyle(MenuCardRowStyle())
        .disabled(openPR == nil)
      }
    } header: {
      Text("Open on \(viewers.count + 1) devices")
        .font(.system(size: 13, weight: .medium))
        .foregroundStyle(Palette.ink3)
        .padding(.horizontal, 12)
        .padding(.top, 6)
        .padding(.bottom, 4)
    }
    .frame(width: width)
    .task { await readKinds() }
  }

  private func worktreeNote(_ files: Int?) -> Text {
    guard let files else { return Text("Worktree") }
    return files == 0 ? Text("Worktree · no changes") : Text("Worktree · \(files) files changed")
  }

  private func row(icon: ImageResource, name: String, note: Text?) -> some View {
    HStack(spacing: 11) {
      Image(icon: icon).font(Typography.icon(19)).foregroundStyle(.secondary).frame(width: Typography.iconSpace(22))
      VStack(alignment: .leading, spacing: 1) {
        Text(verbatim: name).font(.system(size: 15)).foregroundStyle(Palette.ink)
        if let note { note.font(.system(size: 12)).foregroundStyle(Palette.ink3) }
      }
      .lineLimit(1)
      Spacer(minLength: 0)
    }
    .padding(.horizontal, 12)
    .frame(minHeight: 44)
    .accessibilityElement(children: .combine)
  }

  private func prRow(_ pr: PullRequestRef) -> some View {
    let prLabel = String(localized: "Pull request #\(pr.number)")
    let stateNote: Text =
      switch pr.state {
      case "merged": Text("Merged pull request")
      case "closed": Text("Closed pull request")
      case "draft": Text("Draft pull request")
      default: Text("Open pull request")
      }
    return HStack(spacing: 11) {
      Image(icon: PullRequestLook.icon(pr.state))
        .font(Typography.icon(19))
        .foregroundStyle(PullRequestLook.color(pr.state))
        .frame(width: Typography.iconSpace(22))
      VStack(alignment: .leading, spacing: 1) {
        Text(verbatim: prLabel).font(.system(size: 15)).foregroundStyle(Palette.ink)
        stateNote.font(.system(size: 12)).foregroundStyle(Palette.ink3)
      }
      .lineLimit(1)
      Spacer(minLength: 0)
    }
    .padding(.horizontal, 12)
    .frame(minHeight: 44)
    .accessibilityElement(children: .combine)
  }

  private func icon(_ viewer: SessionViewer) -> ImageResource {
    if viewer.kind == "host" { return .laptop }
    switch viewer.id.flatMap({ kinds[$0] }) {
    case "web": return .browser
    case "ios": return .phone
    case "desktop": return .laptop
    default: return .computer
    }
  }

  /// What the client is: Kettu, the app, or the web client in a browser.
  private func note(_ viewer: SessionViewer) -> Text? {
    if viewer.kind == "host" { return Text("Tutti on the computer itself") }
    switch viewer.id.flatMap({ kinds[$0] }) {
    case "web": return Text("Web client")
    case "ios": return Text(verbatim: "Tutti")
    case "desktop": return Text(verbatim: "Tutti")
    default: return nil
    }
  }

  /// The paired devices' kinds, which only the computer's owner may read; without them the rows
  /// name the devices alone.
  private func readKinds() async {
    guard let status = try? await host.client.remoteStatus() else { return }
    kinds = Dictionary(status.devices.map { ($0.id, $0.kind) }, uniquingKeysWith: { first, _ in first })
  }
}

/// A user message as the outline lists it.
struct OutlineRow: Identifiable, Hashable {
  let entryId: String
  let text: String
  /// Full prompt text when provided by `sessions.outline` or read from the thread.
  var body: String? = nil
  /// When the message was sent, in epoch ms.
  var at: Double? = nil
  /// Position in the host's full thread, used to load earlier pages directly on jump.
  var pos: Int?

  var id: String { entryId }
}

/// The session's own messages for the outline: the host's list, which reaches pages not read yet,
/// or the messages read so far from a host without it.
@Observable
final class SessionOutline {
  private(set) var rows: [OutlineRow] = []

  func refresh(_ model: SessionModel) async {
    if let entries = try? await model.host.client.outlineDetailed(model.id) {
      rows = entries.map {
        OutlineRow(
          entryId: $0.entryId,
          text: $0.title ?? Self.firstLine($0.text),
          body: $0.body ?? $0.text,
          at: $0.at,
          pos: $0.pos)
      }
    } else if let entries = try? await model.host.client.outline(model.id) {
      rows = entries.map {
        OutlineRow(entryId: $0.entryId, text: $0.title ?? Self.firstLine($0.text), body: $0.text, pos: $0.pos)
      }
    } else {
      rows = model.entries.compactMap { entry in
        guard case .user(let user) = entry, user.from == nil, user.approval != true, user.kettu != true else {
          return nil
        }
        let plain = user.content.plainText
        let text = Self.firstLine(plain)
        return text.isEmpty ? nil : OutlineRow(entryId: user.id, text: text, body: plain, at: user.at)
      }
    }
  }

  /// Position of `entryId` in the host's full thread when known.
  func pos(of entryId: String) -> Int? {
    rows.first { $0.entryId == entryId }?.pos
  }

  static func firstLine(_ text: String) -> String {
    text.split(whereSeparator: \.isNewline).lazy.map { $0.trimmingCharacters(in: .whitespaces) }
      .first { !$0.isEmpty } ?? ""
  }
}

/// Where the thread is scrolled and where the user's messages sit in it, for the outline's bar. An
/// object of its own, so scrolling redraws the bar and not the session screen.
@Observable
final class OutlineTrack {
  /// High-frequency scroll and row geometry stay un-observed; visible bars read them through the
  /// throttled `tick` counter so scrolling never triggers 120 Hz observation churn when hidden.
  @ObservationIgnored private var tracker = ThreadOutlineTracker()
  /// The user is moving the thread: dragging it or letting it coast, not a jump the app makes.
  private(set) var scrolling = false
  /// Bumped when the outline bar is visible and the reading position or scroll offset changed.
  private(set) var tick: UInt64 = 0
  /// Whether the outline bar is currently visible on screen.
  @ObservationIgnored private var barVisible = false
  /// Deferred tick dropped by throttling while scrolling, flushed when scrolling settles or the bar appears.
  @ObservationIgnored private var hasPendingTick = false
  @ObservationIgnored private var lastNotifiedOffset: Double = -.greatestFiniteMagnitude
  @ObservationIgnored private var lastNotifiedIndex: Int?
  @ObservationIgnored private var lastNotifyTime: CFTimeInterval = 0

  /// Resets all tracked state when switching sessions.
  func reset() {
    tracker.reset()
    scrolling = false
    hasPendingTick = false
    lastNotifiedOffset = -.greatestFiniteMagnitude
    lastNotifiedIndex = nil
    lastNotifyTime = 0
    tick &+= 1
  }

  /// Updates the outline rows while preserving any already-measured on-screen geometry.
  func setRows(_ rows: [OutlineRow]) {
    tracker.setRows(rows.map(\.entryId))
    if barVisible {
      flushTick()
    } else {
      hasPendingTick = true
    }
  }

  /// Updates whether the thread is currently anchored to the end.
  func setFollowing(_ value: Bool) {
    guard tracker.following != value else { return }
    let previous = tracker.resolve()?.index
    tracker.setFollowing(value)
    let next = tracker.resolve()?.index
    if previous != next {
      if barVisible { flushTick() } else { hasPendingTick = true }
    }
  }

  /// Updates the top edge of the thread viewport in global coordinates.
  func setViewTop(_ value: CGFloat) {
    guard value.isFinite else { return }
    let next = Double(value)
    guard abs(next - tracker.viewTop) > 0.5 else { return }
    tracker.setViewTop(next)
    if barVisible { flushTick() } else { hasPendingTick = true }
  }

  /// Tracks whether the bar is visible and flushes any pending update when it appears.
  func setBarVisible(_ visible: Bool) {
    barVisible = visible
    if visible, hasPendingTick {
      flushTick()
    }
  }

  /// Updates active user scrolling and flushes the final position once scrolling settles.
  func setScrolling(_ now: Bool) {
    guard scrolling != now else { return }
    scrolling = now
    if now || hasPendingTick {
      flushTick()
    }
  }

  func apply(_ next: ThreadOutlineScroll) {
    let previous = tracker.scroll
    guard next != previous else { return }
    let wasAtEnd = (previous?.toEnd ?? 0) <= ThreadOutlineTracker.bottomTolerance
    let isAtEnd = next.toEnd <= ThreadOutlineTracker.bottomTolerance
    let previousIndex = lastNotifiedIndex
    tracker.applyScroll(next)
    let resolvedIndex = tracker.resolve()?.index
    guard barVisible else {
      hasPendingTick = true
      return
    }
    let now = CACurrentMediaTime()
    if wasAtEnd != isAtEnd || resolvedIndex != previousIndex
      || (abs(next.offset - lastNotifiedOffset) >= 6 && now - lastNotifyTime >= 0.032)
    {
      lastNotifiedOffset = next.offset
      lastNotifiedIndex = resolvedIndex
      lastNotifyTime = now
      hasPendingTick = false
      tick &+= 1
    } else {
      hasPendingTick = true
    }
  }

  /// Notes that a message of the user's came on screen or left it.
  func show(_ entryId: String, _ shown: Bool) {
    let previousIndex = barVisible ? lastNotifiedIndex : nil
    tracker.setVisible(entryId, visible: shown)
    guard barVisible else {
      hasPendingTick = true
      return
    }
    if tracker.resolve()?.index != previousIndex {
      flushTick()
    }
  }

  /// Notes where a message of the user's is, from its top in the window.
  func saw(_ entryId: String, at minY: CGFloat) {
    guard minY.isFinite else { return }
    let previousIndex = barVisible ? lastNotifiedIndex : nil
    tracker.recordMinY(entryId, minY: Double(minY))
    guard barVisible else {
      hasPendingTick = true
      return
    }
    if tracker.resolve()?.index != previousIndex {
      flushTick()
    }
  }

  /// Clears off-screen cached coordinates when rows are inserted or removed above the viewport.
  func invalidateOffscreen() {
    tracker.invalidateOffscreenPositions()
    if barVisible { flushTick() } else { hasPendingTick = true }
  }

  /// Anchors the tracker on a message selected via scrub or outline jump.
  func anchor(on entryId: String) {
    tracker.setAnchor(entryId)
    flushTick()
  }

  /// Resolves the active reading position and entry identifier.
  func position() -> ThreadOutlinePosition? {
    _ = tick
    return tracker.resolve()
  }

  private func flushTick() {
    lastNotifiedOffset = tracker.scroll?.offset ?? -.greatestFiniteMagnitude
    lastNotifiedIndex = tracker.resolve()?.index
    lastNotifyTime = CACurrentMediaTime()
    hasPendingTick = false
    tick &+= 1
  }
}

/// The outline as the thread's own scroll bar on its right edge: a tick per message of the user's
/// and a thumb at the reading position, shown while the thread moves and gone 1.2 s after.
/// Dragging anywhere along the bar steps from message to message, a card naming each and the
/// thread following; tapping it opens the list level with the thumb.
struct OutlineScrubber: View {
  let rows: [OutlineRow]
  let track: OutlineTrack
  /// Messages a find matched, whose ticks take its color.
  var hits: Set<String> = []
  /// Stays shown, as while finding or with the list open.
  var pinned = false
  /// Extra trailing clearance to keep the scrubber separate from a trailing vertical bar.
  var trailingClearance: CGFloat = 0
  /// 顶部悬浮条（如页内搜索栏）避让高度，避免右侧大纲条刻度及手势热区覆盖关闭按钮。
  var topClearance: CGFloat = 0
  let time: (String) -> Double?
  @Binding var held: Bool
  /// Shows a message as the thumb passes it.
  let pass: (String) -> Void
  /// Lands on the message the thumb was let go on.
  let land: (String) -> Void
  /// Opens the list with its current row at this height.
  let openList: (CGFloat) -> Void

  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.horizontalSizeClass) private var sizeClass
  @State private var shown = false
  @State private var interactive = false
  @State private var hide: Task<Void, Never>?
  @State private var interactiveOff: Task<Void, Never>?
  @State private var finger: CGFloat?
  @State private var picked: Int?
  @State private var pressing = false
  @State private var press: Task<Void, Never>?
  @State private var lastY: CGFloat = 0
  @GestureState private var gestureActive = false

  private static let space = "outline-bar"
  private var visible: Bool { shown || pinned || finger != nil }

  var body: some View {
    GeometryReader { geometry in
      let width = GeometrySafety.nonNegativeFinite(geometry.size.width)
      let height = GeometrySafety.nonNegativeFinite(geometry.size.height)
      let bar = ThreadOutlineBarLayout(
        height: Double(height),
        count: rows.count,
        topClearance: Double(topClearance)
      )
      // Read only while shown, so a scroll redraws nothing while the bar is away.
      let resolved = visible ? track.position() : nil
      let fallbackY = bar.y(forIndex: max(0, rows.count - 1))
      let thumb =
        finger.map { CGFloat(bar.clamp(Double($0))) }
        ?? resolved.map { CGFloat(bar.y(forPosition: $0.progress)) }
        ?? CGFloat(fallbackY)
      ZStack(alignment: .topLeading) {
        if visible {
          // Apart from the thumb, which moves with scroll ticks while the static ticks do not.
          OutlineTicks(
            rows: rows, hits: hits, bar: bar, width: width, trailingClearance: trailingClearance,
            read: resolved?.index, grabbed: finger != nil, picked: picked
          )
          .equatable()
          thumbMark(bar, at: thumb, width: width)
        }
        if let picked, let finger, rows.indices.contains(picked) {
          card(picked, width: width, y: finger, height: height)
            .transition(reduceMotion ? .opacity : .scale(scale: 0.6, anchor: .trailing).combined(with: .opacity))
        }
        // Full-track touch strip pinned to the bar's fixed geometry so tapping or grabbing
        // any tick or the thumb stays reliable even while the list is still decelerating.
        let hitWidth: CGFloat = sizeClass == .regular ? 44 : 36
        Color.clear
          .frame(width: hitWidth, height: CGFloat(bar.hitFrameHeight))
          .contentShape(Rectangle())
          .position(
            x: max(hitWidth / 2, width - trailingClearance - hitWidth / 2),
            y: CGFloat(bar.hitFrameTop + bar.hitFrameHeight / 2)
          )
          .highPriorityGesture(drag(bar, thumb: thumb))
          .allowsHitTesting(interactive)
          .accessibilityHidden(true)
        Color.clear
          .frame(width: 30, height: max(1, CGFloat(bar.span)))
          .position(x: max(15, width - trailingClearance - 15), y: CGFloat(bar.top + bar.span / 2))
          .allowsHitTesting(false)
          .accessibilityElement()
          .accessibilityLabel("Your messages")
          .accessibilityValue(readingValue(resolved))
          .accessibilityAdjustableAction { direction in step(direction, current: resolved?.index) }
          .accessibilityAction(named: Text("Show the list")) { openList(thumb) }
      }
      .opacity(visible ? 1 : 0)
      .animation(.easeOut(duration: visible ? 0.12 : 0.45), value: visible)
    }
    .coordinateSpace(.named(Self.space))
    .onGeometryChange(for: CGFloat?.self) {
      let frame = $0.frame(in: .global)
      return GeometrySafety.isValidRect(frame) ? frame.minY : nil
    } action: {
      if let top = $0 { track.setViewTop(top) }
    }
    .sensoryFeedback(.selection, trigger: picked) { old, new in old != nil && new != nil }
    .sensoryFeedback(.impact(weight: .light), trigger: finger != nil) { _, now in now }
    .onChange(of: visible, initial: true) { _, now in
      track.setBarVisible(now)
      interactiveOff?.cancel()
      if now {
        interactive = true
      } else {
        // Keep the touch strip active through most of the fade-out so tapping a visible bar never drops.
        interactiveOff = Task {
          try? await Task.sleep(for: .milliseconds(350))
          guard !Task.isCancelled, !visible else { return }
          interactive = false
        }
      }
    }
    .onChange(of: track.scrolling) { _, now in
      if now {
        hide?.cancel()
        shown = true
      } else {
        scheduleHide()
      }
    }
    .onChange(of: gestureActive) { was, now in
      guard was, !now else { return }
      // Defer one turn so normal `onEnded` runs first; if the system cancelled the gesture without
      // calling `onEnded`, clean up so `pressing` and `held` never get stuck.
      Task { @MainActor in
        guard !gestureActive, pressing || finger != nil else { return }
        cancelGesture()
      }
    }
    .onDisappear {
      hide?.cancel()
      interactiveOff?.cancel()
      cancelGesture()
      track.setBarVisible(false)
    }
  }

  private func thumbMark(_ bar: ThreadOutlineBarLayout, at y: CGFloat, width: CGFloat) -> some View {
    let grabbed = finger != nil
    let thick: CGFloat = grabbed ? 7 : 3.5
    let height = min(26, max(14, CGFloat(bar.step) * 0.7))
    return Capsule()
      .fill(grabbed ? Palette.ink : Palette.ink.opacity(0.7))
      .frame(width: thick, height: height)
      .position(x: max(thick / 2, width - trailingClearance - (grabbed ? 4 : 3) - thick / 2), y: y)
  }

  /// The card beside the finger: which message, when, and its first lines.
  private func card(_ index: Int, width: CGFloat, y: CGFloat, height: CGFloat) -> some View {
    let row = rows[index]
    let cardWidth = CGFloat(
      SessionViewportLayout.outlinePreviewCardWidth(
        containerWidth: Double(width),
        trailingInset: Double(trailingClearance)
      )
    )
    let clampedY = GeometrySafety.clamped(y, min: 36, max: max(36, height - 36))
    let centerX = max(12 + cardWidth / 2, width - trailingClearance - 50 - cardWidth / 2)
    return VStack(alignment: .leading, spacing: 2) {
      HStack(spacing: 8) {
        Text("\(index + 1) of \(rows.count)")
        Spacer(minLength: 8)
        if let at = time(row.entryId) {
          Text(Date(timeIntervalSince1970: at / 1000), format: .dateTime.hour().minute())
        }
      }
      .font(Typography.scaled(12.5, relativeTo: .caption))
      .monospacedDigit()
      .foregroundStyle(Palette.ink3)
      Text(verbatim: row.text)
        .font(Typography.scaled(15, .medium, relativeTo: .subheadline))
        .foregroundStyle(Palette.ink)
        .lineLimit(2)
        .fixedSize(horizontal: false, vertical: true)
    }
    .padding(.horizontal, 12)
    .padding(.top, 8)
    .padding(.bottom, 10)
    .frame(width: cardWidth, alignment: .leading)
    .raised(.popover, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    .position(x: centerX, y: clampedY)
    .allowsHitTesting(false)
  }

  /// A press on the bar: held 0.16 s or moved, it grabs and scrubs; let go before that, it opens the list.
  private func drag(_ bar: ThreadOutlineBarLayout, thumb: CGFloat) -> some Gesture {
    DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.space))
      .updating($gestureActive) { _, state, _ in state = true }
      .onChanged { value in
        guard value.location.y.isFinite else { return }
        lastY = value.location.y
        if !pressing {
          pressing = true
          hide?.cancel()
          interactiveOff?.cancel()
          shown = true
          interactive = true
          press = Task {
            try? await Task.sleep(for: .milliseconds(160))
            if !Task.isCancelled, pressing, finger == nil { grab(at: lastY, bar) }
          }
        }
        if finger == nil, abs(value.translation.height) > 4 { grab(at: value.location.y, bar) }
        if finger != nil { move(to: value.location.y, bar) }
      }
      .onEnded { value in
        press?.cancel()
        pressing = false
        if finger != nil {
          let index = picked ?? bar.index(forY: Double(value.location.y))
          if rows.indices.contains(index) {
            track.anchor(on: rows[index].entryId)
            land(rows[index].entryId)
          }
          withAnimation(reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.34, dampingFraction: 0.86)) {
            finger = nil
            picked = nil
          }
          held = false
          scheduleHide()
        } else {
          openList(thumb)
          scheduleHide()
        }
      }
  }

  private func grab(at y: CGFloat, _ bar: ThreadOutlineBarLayout) {
    guard y.isFinite else { return }
    press?.cancel()
    hide?.cancel()
    interactiveOff?.cancel()
    shown = true
    interactive = true
    held = true
    withAnimation(reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.26, dampingFraction: 0.8)) {
      finger = y
    }
    move(to: y, bar)
  }

  private func move(to y: CGFloat, _ bar: ThreadOutlineBarLayout) {
    guard y.isFinite else { return }
    finger = y
    let index = bar.index(forY: Double(y))
    guard index != picked, rows.indices.contains(index) else { return }
    picked = index
    track.anchor(on: rows[index].entryId)
    pass(rows[index].entryId)
  }

  private func cancelGesture() {
    press?.cancel()
    pressing = false
    if finger != nil {
      withAnimation(reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.34, dampingFraction: 0.86)) {
        finger = nil
        picked = nil
      }
    }
    held = false
    scheduleHide()
  }

  private func scheduleHide() {
    hide?.cancel()
    hide = Task {
      try? await Task.sleep(for: .seconds(1.2))
      guard !Task.isCancelled, !pressing, finger == nil else { return }
      shown = false
    }
  }

  private func readingValue(_ resolved: ThreadOutlinePosition?) -> Text {
    guard let index = resolved?.index, rows.indices.contains(index) else {
      return Text("\(rows.count) messages")
    }
    return Text("\(index + 1) of \(rows.count), \(rows[index].text)")
  }

  private func step(_ direction: AccessibilityAdjustmentDirection, current: Int?) {
    let index = current ?? rows.count - 1
    let next = direction == .increment ? index + 1 : index - 1
    guard rows.indices.contains(next) else { return }
    track.anchor(on: rows[next].entryId)
    land(rows[next].entryId)
  }
}

/// The outline bar's ticks, one per message or per run of them, with the one being read darker.
private struct OutlineTicks: View, Equatable {
  let rows: [OutlineRow]
  let hits: Set<String>
  let bar: ThreadOutlineBarLayout
  let width: CGFloat
  let trailingClearance: CGFloat
  let read: Int?
  let grabbed: Bool
  let picked: Int?

  var body: some View {
    let indices = bar.tickIndices(minSpacing: 4)
    let activeRead = bar.representedTickIndex(for: read, in: indices)
    let activePicked = grabbed ? bar.representedTickIndex(for: picked, in: indices) : nil
    let hitIndices: Set<Int> =
      hits.isEmpty
      ? []
      : Set(rows.enumerated().compactMap { hits.contains($0.element.entryId) ? $0.offset : nil })
    ZStack(alignment: .topLeading) {
      ForEach(Array(indices.enumerated()), id: \.offset) { slot, index in
        let hit = bar.tickHasHit(at: slot, in: indices, hitIndices: hitIndices)
        let isPicked = activePicked == index
        let isRead = activeRead == index
        let tick: CGFloat = isPicked ? 20 : grabbed ? 13 : 7
        let trailing: CGFloat = trailingClearance + (grabbed ? 8 : 4)
        Capsule()
          .fill(
            hit
              ? Palette.limitWarn
              : isPicked ? Palette.ink : Palette.ink.opacity(grabbed ? 0.36 : isRead ? 0.5 : 0.24)
          )
          .frame(width: tick, height: hit ? 3 : 2)
          .position(x: max(tick / 2, width - trailing - tick / 2), y: CGFloat(bar.y(forIndex: index)))
      }
    }
    // Keep springs at container level instead of per-tick to avoid dozens of animation nodes on long threads.
    .animation(.spring(response: 0.24, dampingFraction: 0.86), value: grabbed)
    .animation(.spring(response: 0.2, dampingFraction: 0.86), value: activePicked)
  }
}

/// The outline opened: each message's first line, and its time where it has been read; a tap
/// jumps to it.
struct OutlineList: View {
  let rows: [OutlineRow]
  let reading: String?
  let time: (String) -> Double?
  let pick: (String) -> Void
  var maxHeight: CGFloat = OutlineList.tallest
  var width: CGFloat = 300

  static let rowHeight: CGFloat = 38
  static let inset: CGFloat = 4
  static let tallest: CGFloat = 380

  /// The list's height for this many rows.
  static func height(_ count: Int, maxHeight: CGFloat = tallest) -> CGFloat {
    let safeMax = GeometrySafety.nonNegativeFinite(maxHeight, fallback: tallest)
    return min(safeMax, CGFloat(max(0, count)) * rowHeight + inset * 2)
  }

  var body: some View {
    ScrollViewReader { proxy in
      ScrollView {
        VStack(spacing: 0) {
          ForEach(rows) { row in
            Button {
              pick(row.entryId)
            } label: {
              HStack(spacing: 9) {
                Text(verbatim: row.text)
                  .font(.system(size: 14.5, weight: row.entryId == reading ? .medium : .regular))
                  .foregroundStyle(Palette.ink)
                  .lineLimit(1)
                Spacer(minLength: 8)
                if let at = time(row.entryId) {
                  Text(Date(timeIntervalSince1970: at / 1000), format: .dateTime.hour().minute())
                    .font(.system(size: 13).monospacedDigit())
                    .foregroundStyle(.secondary)
                }
              }
              .padding(.horizontal, 10)
              .frame(height: Self.rowHeight)
              .background(
                row.entryId == reading ? Palette.subtle : .clear,
                in: RoundedRectangle(cornerRadius: 9, style: .continuous)
              )
              .contentShape(Rectangle())
            }
            .buttonStyle(MenuCardRowStyle())
            .id(row.entryId)
          }
        }
        .padding(Self.inset)
      }
      .scrollBounceBehavior(.basedOnSize)
      .frame(maxHeight: maxHeight)
      .fixedSize(horizontal: false, vertical: true)
      .onAppear { if let reading { proxy.scrollTo(reading, anchor: .center) } }
    }
    .frame(width: width)
    .raised(.popover, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
  }
}

/// Notes when a message of the user's is on screen, and where, for the outline.
struct ReadingMark: ViewModifier {
  let item: ConversationItem
  let track: OutlineTrack

  func body(content: Content) -> some View {
    if case .user = item {
      content
        .onScrollVisibilityChange(threshold: 0.3) { shown in track.show(item.id, shown) }
        // In the window: the scroll view's own space does not follow a List's rows as they scroll.
        // Quantize to an 8 pt grid (only on user rows, written un-observed) for crisp tracking without churn.
        .onGeometryChange(for: Int?.self) {
          let frame = $0.frame(in: .global)
          guard GeometrySafety.isValidRect(frame) else { return nil }
          return GeometrySafety.quantizedBucket(frame.minY, step: 8)
        } action: { bucket in
          guard let bucket else { return }
          track.saw(item.id, at: CGFloat(bucket * 8))
        }
    } else {
      content
    }
  }
}
