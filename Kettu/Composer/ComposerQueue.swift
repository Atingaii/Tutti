import KettuKit
import SwiftUI

/// Messages sent while a turn runs, stacked behind the upper edge of `ComposerTray` in the same
/// visual language as the desktop `QueueStack`.
///
/// - A single queued item never collapses: it stays compact at its natural height with inline
///   Send now, Edit, and Remove actions directly reachable.
/// - Multiple items fold into stacked peek cards (up to two 6pt edges peeking above the front card).
///   Tapping or swiping up fans them into a perspective stack with 44pt touch steps.
/// - Queues larger than the visible window fold extra items into top peek edges and scroll like a
///   periscope when dragged vertically, snapping to whole cards on release.
struct ComposerQueue: View {
  let model: SessionModel
  let queue: [QueuedPrompt]
  let paused: Bool
  let running: Bool
  @Binding var open: Bool
  /// Stable global top Y of the composer tray below this queue, used to choose visible card capacity
  /// without layout feedback loops.
  var composerTopY: CGFloat = 0
  /// Whether the composer field currently holds keyboard focus.
  var keyboardFocused: Bool = false
  /// Whether the queue sits directly above `ComposerTray` and can tuck behind its upper edge.
  var tuckedUnderTray: Bool = true

  @State private var selected: String?
  @State private var scrollOffset: Double = 0
  @State private var dragStartOffset: Double?
  @State private var isDraggingStack = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.colorScheme) private var colorScheme

  private var isSingle: Bool { queue.count == 1 }
  private var effectiveOpen: Bool { !isSingle && open }

  private var capacity: Int {
    ComposerQueueStackLayout.visibleCapacity(
      composerTopY: Double(composerTopY),
      keyboardFocused: keyboardFocused
    )
  }

  private var maxOffset: Double {
    ComposerQueueStackLayout.maxOffset(count: queue.count, capacity: capacity)
  }

  private var rise: CGFloat {
    CGFloat(ComposerQueueStackLayout.rise(count: queue.count, open: effectiveOpen, capacity: capacity))
  }

  private var showsTopBar: Bool {
    ComposerQueueStackLayout.showsTopBar(count: queue.count, open: effectiveOpen, paused: paused)
  }

  private var topBarReserve: CGFloat {
    showsTopBar ? CGFloat(ComposerQueueStackLayout.topBarHeight + ComposerQueueStackLayout.topBarSpacing) : 0
  }

  private var bottomTuck: CGFloat {
    tuckedUnderTray ? CGFloat(ComposerQueueStackLayout.tuckHeight) : 0
  }

  private var totalVisibleHeight: CGFloat {
    CGFloat(
      ComposerQueueStackLayout.totalVisibleHeight(
        count: queue.count,
        open: effectiveOpen,
        paused: paused,
        capacity: capacity
      )
    )
  }

  private var containerHeight: CGFloat {
    totalVisibleHeight + bottomTuck
  }

  private var frontIndex: Int {
    ComposerQueueStackLayout.frontIndex(scrollOffset: scrollOffset, count: queue.count)
  }

  private var effectiveFocusedId: String? {
    if let selected, queue.contains(where: { $0.id == selected }) {
      return selected
    }
    return queue.indices.contains(frontIndex) ? queue[frontIndex].id : queue.first?.id
  }

  private var settleAnimation: Animation {
    reduceMotion
      ? .easeOut(duration: 0.15)
      : .spring(response: 0.34, dampingFraction: 0.86)
  }

  var body: some View {
    ZStack(alignment: .top) {
      if showsTopBar {
        floatingTopBar
          .frame(height: CGFloat(ComposerQueueStackLayout.topBarHeight))
          .padding(.horizontal, CGFloat(ComposerQueueStackLayout.horizontalMargin))
          .zIndex(200)
          .transition(.opacity)
      }

      cardDeck
    }
    .frame(maxWidth: .infinity)
    .frame(height: containerHeight, alignment: .top)
    .mask {
      if tuckedUnderTray {
        VStack(spacing: 0) {
          Color.black
          LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
            .frame(height: 8)
        }
      } else {
        Rectangle()
      }
    }
    .padding(.bottom, -bottomTuck)
    .animation(isDraggingStack ? nil : settleAnimation, value: effectiveOpen)
    .animation(isDraggingStack ? nil : settleAnimation, value: scrollOffset)
    .animation(settleAnimation, value: queue.count)
    .animation(.easeOut(duration: 0.16), value: selected)
    .onChange(of: queue.map(\.id)) { _, ids in
      if ids.count <= 1 {
        open = false
        scrollOffset = 0
      } else {
        scrollOffset = ComposerQueueStackLayout.clampedOffset(
          scrollOffset, count: ids.count, capacity: capacity)
      }
      if let selected, !ids.contains(selected) {
        self.selected = nil
      }
    }
    .onChange(of: capacity) { _, newCapacity in
      scrollOffset = ComposerQueueStackLayout.clampedOffset(
        scrollOffset, count: queue.count, capacity: newCapacity)
    }
    .onChange(of: open) { _, isOpen in
      if !isOpen {
        scrollOffset = 0
        dragStartOffset = nil
        isDraggingStack = false
      } else {
        selected = queue.first?.id
      }
    }
  }

  // MARK: Floating Top Control Bar

  /// Compact pill bar sitting above expanded cards (and above folded/single cards while paused)
  /// so pause status, scroll range, Resume, and Collapse never crowd queued message text.
  private var floatingTopBar: some View {
    HStack(spacing: 8) {
      HStack(spacing: 6) {
        if paused {
          pausedBadge
        }
        if effectiveOpen {
          if queue.count > capacity && !paused {
            let start = min(queue.count, frontIndex + 1)
            let end = min(queue.count, start + capacity - 1)
            Text(verbatim: "\(start)–\(end) / \(queue.count)")
              .monospacedDigit()
          } else {
            Text("\(queue.count) queued")
              .monospacedDigit()
          }
        }
        if paused {
          Button("Resume") { model.resumeQueue() }
            .fontWeight(.semibold)
            .foregroundStyle(Palette.control)
            .buttonStyle(.plain)
        }
      }
      .font(.system(size: 11.5, weight: .medium))
      .foregroundStyle(Palette.ink3)
      .padding(.leading, paused ? 4 : 9)
      .padding(.trailing, 9)
      .frame(height: 24)
      .background(Palette.app.opacity(0.92), in: Capsule())
      .overlay(Capsule().strokeBorder(Palette.lineSubtle, lineWidth: 0.5))

      Spacer(minLength: 4)

      if effectiveOpen {
        Button {
          collapseStack()
        } label: {
          HStack(spacing: 3) {
            Text("Collapse")
            Image(icon: .chevronDown).font(Typography.icon(11.5, .semibold))
          }
          .font(.system(size: 11.5, weight: .medium))
          .foregroundStyle(Palette.ink2)
          .padding(.horizontal, 10)
          .frame(height: 24)
          .background(Palette.card.opacity(0.95), in: Capsule())
          .overlay(Capsule().strokeBorder(Palette.line, lineWidth: 0.5))
          .shadow(color: .black.opacity(colorScheme == .dark ? 0.28 : 0.06), radius: 4, y: 1)
          .contentShape(Capsule().inset(by: -6))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Collapse")
      }
    }
    .contentShape(Rectangle())
    .gesture(
      DragGesture(minimumDistance: 12).onEnded { drag in
        if effectiveOpen && drag.translation.height > 20 {
          collapseStack()
        }
      }
    )
  }

  private var pausedBadge: some View {
    HStack(spacing: 3) {
      Image(icon: .pause).font(Typography.icon(10))
      Text("Paused").font(.system(size: 11, weight: .semibold))
    }
    .foregroundStyle(Palette.warning)
    .padding(.horizontal, 6)
    .frame(height: 18)
    .background(Palette.warningTint, in: Capsule())
    .fixedSize()
  }

  // MARK: Stacked Card Deck

  /// Renders visible cards with continuous periscope placement anchored to the front card's top edge.
  private var cardDeck: some View {
    let baseTopY = topBarReserve + rise
    let focusedId = effectiveFocusedId
    let activeOffset = effectiveOpen ? scrollOffset : 0

    return ZStack(alignment: .top) {
      ForEach(Array(queue.enumerated()), id: \.element.id) { index, item in
        let placement = ComposerQueueStackLayout.placement(
          for: index,
          count: queue.count,
          open: effectiveOpen,
          offset: activeOffset,
          capacity: capacity,
          tucked: tuckedUnderTray
        )
        if placement.isVisible {
          let isFocused = effectiveOpen && item.id == focusedId && placement.isInteractive
          let showActions = isSingle || isFocused
          let showFoldedCount = !isSingle && !effectiveOpen && index == 0

          let isPendingConfirmation = item.isOptimisticPending

          QueueStackCard(
            number: index + 1,
            item: item,
            host: model.host,
            totalCount: queue.count,
            placement: placement,
            isOpenStack: effectiveOpen,
            isFocused: isFocused,
            showActions: showActions,
            showFoldedCount: showFoldedCount,
            canSendNow: running && (item.isSendable || (isPendingConfirmation && !item.content.isEmpty)),
            isPendingConfirmation: isPendingConfirmation,
            sendingNow: model.isSendingQueuedNow,
            editingQueued: model.isEditingQueued || model.rewinding || model.puttingBack,
            onTap: {
              if !effectiveOpen && !isSingle {
                expandStack()
              } else if effectiveOpen {
                selected = item.id
              }
            },
            sendNow: { model.sendNow(item.id) },
            edit: { model.edit(item) },
            remove: { model.unqueue(item.id) }
          )
          .padding(.horizontal, CGFloat(ComposerQueueStackLayout.horizontalMargin + placement.horizontalInset))
          .offset(y: baseTopY + CGFloat(placement.offsetY))
          .opacity(placement.cardOpacity)
          .zIndex(placement.zIndex)
          .allowsHitTesting(placement.isInteractive)
        }
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    .simultaneousGesture(verticalStackDragGesture)
  }

  /// Handles upward swipe-to-expand while folded, periscope vertical scrolling when expanded with
  /// overflow items, and downward swipe-to-collapse when all items already fit.
  private var verticalStackDragGesture: some Gesture {
    DragGesture(minimumDistance: 10)
      .onChanged { drag in
        guard !isSingle else { return }
        let dx = drag.translation.width
        let dy = drag.translation.height
        // Yield horizontal drags to per-card swipe-to-remove.
        guard abs(dy) > abs(dx) * 1.25 else { return }

        if effectiveOpen && maxOffset > 0 {
          if dragStartOffset == nil {
            dragStartOffset = scrollOffset
            isDraggingStack = true
          }
          let start = dragStartOffset ?? scrollOffset
          let raw = start + Double(dy) / ComposerQueueStackLayout.dragTravelPerRow
          scrollOffset = ComposerQueueStackLayout.rubberBandOffset(raw: raw, maxOffset: maxOffset)
        }
      }
      .onEnded { drag in
        defer {
          dragStartOffset = nil
          isDraggingStack = false
        }
        guard !isSingle else { return }
        let dx = drag.translation.width
        let dy = drag.translation.height
        guard abs(dy) > abs(dx) * 1.25 else { return }

        if !effectiveOpen {
          if dy < -14 {
            expandStack()
          }
          return
        }

        if maxOffset == 0 {
          if dy > 24 {
            collapseStack()
          }
          return
        }

        let predictedExtra =
          Double(drag.predictedEndTranslation.height - dy) / ComposerQueueStackLayout.dragTravelPerRow
        let snapped = ComposerQueueStackLayout.snappedOffset(
          current: scrollOffset,
          predictedDeltaRows: predictedExtra * 0.45,
          count: queue.count,
          capacity: capacity
        )
        withAnimation(settleAnimation) {
          scrollOffset = snapped
        }
        syncFocusAfterScroll(to: snapped)
      }
  }

  private func expandStack() {
    withAnimation(settleAnimation) {
      scrollOffset = 0
      selected = queue.first?.id
      open = true
    }
  }

  private func collapseStack() {
    withAnimation(settleAnimation) {
      scrollOffset = 0
      open = false
    }
  }

  private func syncFocusAfterScroll(to offset: Double) {
    let front = min(queue.count - 1, max(0, Int(offset.rounded())))
    let visibleRange = front..<min(queue.count, front + capacity)
    if let selected, let idx = queue.firstIndex(where: { $0.id == selected }), visibleRange.contains(idx) {
      return
    }
    if queue.indices.contains(front) {
      selected = queue[front].id
    }
  }
}

/// Renders a resolved `QueuedPromptSnippet` with localized fallbacks for comment-only,
/// attachment-only, or empty items.
private struct QueueSnippetText: View {
  let snippet: QueuedPromptSnippet

  var body: some View {
    switch snippet {
    case .text(let value):
      Text(verbatim: value)
    case .comments(let count):
      Text("^[\(count) comment](inflect: true)")
    case .attachments(let count):
      Text("^[\(count) attachment](inflect: true)")
    case .empty:
      Text("Queued message")
    }
  }
}

/// A single stacked queue card whose shape, tint, and inline controls adapt smoothly between the
/// tucked front tab and an expanded periscope row. A horizontal swipe left removes the item.
private struct QueueStackCard: View {
  let number: Int
  let item: QueuedPrompt
  let host: HostModel
  let totalCount: Int
  let placement: ComposerQueueCardPlacement
  let isOpenStack: Bool
  let isFocused: Bool
  let showActions: Bool
  let showFoldedCount: Bool
  let canSendNow: Bool
  let isPendingConfirmation: Bool
  let sendingNow: Bool
  let editingQueued: Bool
  let onTap: () -> Void
  let sendNow: () -> Void
  let edit: () -> Void
  let remove: () -> Void

  @State private var dragX: CGFloat = 0
  @Environment(\.colorScheme) private var colorScheme

  private var cardShape: UnevenRoundedRectangle {
    UnevenRoundedRectangle(
      topLeadingRadius: CGFloat(placement.topCornerRadius),
      bottomLeadingRadius: CGFloat(placement.bottomCornerRadius),
      bottomTrailingRadius: CGFloat(placement.bottomCornerRadius),
      topTrailingRadius: CGFloat(placement.topCornerRadius),
      style: .continuous
    )
  }

  private var cardFill: Color {
    if isFocused {
      return Palette.queueFocused
    }
    let mixFraction = min(placement.depth, 3.0) * 0.20
    return Palette.queueFront.mix(with: Palette.app, by: mixFraction)
  }

  private var borderColor: Color {
    isFocused ? Palette.lineStrong : Palette.line
  }

  private var shadowOpacity: Double {
    let dark = colorScheme == .dark
    if isFocused { return dark ? 0.44 : 0.08 }
    if isOpenStack { return dark ? 0.34 : 0.05 }
    return 0
  }

  var body: some View {
    let contentAlpha = isFocused ? 1.0 : placement.contentOpacity
    HStack(spacing: 8) {
      Text(number, format: .number)
        .font(.system(size: 11, weight: .semibold).monospacedDigit())
        .foregroundStyle(isFocused ? Palette.primaryInk : Palette.ink3)
        .frame(width: 18, height: 18)
        .background(
          isFocused ? Palette.primaryBg : Palette.card,
          in: RoundedRectangle(cornerRadius: 6, style: .continuous)
        )
        .overlay {
          if !isFocused {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
              .strokeBorder(Palette.lineStrong, lineWidth: 0.5)
          }
        }

      VStack(alignment: .leading, spacing: 1) {
        QueueSnippetText(snippet: item.previewSnippet)
          .font(.system(size: 14))
          .foregroundStyle(Palette.ink)
          .lineLimit(1)
          .truncationMode(.tail)

        // Show origin metadata for comments, Kettu notices, remote devices, and other sessions.
        if let comments = item.comments {
          Text("\(comments.count) comments on passages")
            .font(.caption2)
            .foregroundStyle(.tertiary)
            .lineLimit(1)
        } else if item.kettu == true {
          Text("From Tutti")
            .font(.caption2)
            .foregroundStyle(.tertiary)
            .lineLimit(1)
        } else if item.from == nil, let device = item.device, device.name != host.deviceName {
          Text("From \(Text(verbatim: device.name).foregroundStyle(.secondary))")
            .font(.caption2)
            .foregroundStyle(.tertiary)
            .lineLimit(1)
        }
        if let from = item.from {
          HStack(spacing: 4) {
            let sender = host.summary(from.sessionId)
            if let sender { AgentMark(sender.agentId, size: 10) }
            if let title = sender?.title ?? from.title {
              Text("From \(Text(verbatim: title).foregroundStyle(.secondary))").lineLimit(1)
            } else {
              Text("From another session")
            }
          }
          .font(.caption2)
          .foregroundStyle(.tertiary)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)

      if showFoldedCount {
        HStack(spacing: 3) {
          Text("\(totalCount) queued")
            .font(.system(size: 12, weight: .medium))
            .monospacedDigit()
          Image(icon: .chevronUp)
            .font(Typography.icon(12, .semibold))
        }
        .foregroundStyle(Palette.ink3)
        .fixedSize()
      } else if showActions {
        HStack(spacing: 2) {
          if canSendNow {
            action(.send, label: "Send now", primary: true, disabled: sendingNow || isPendingConfirmation, run: sendNow)
          }
          action(.edit, label: "Edit", disabled: editingQueued || isPendingConfirmation, run: edit)
          action(.close, label: "Remove", disabled: isPendingConfirmation, run: remove)
        }
      }
    }
    .opacity(contentAlpha)
    .padding(.leading, 10)
    .padding(.trailing, showActions ? 6 : 11)
    .padding(.bottom, CGFloat(placement.bottomPadding))
    .frame(maxWidth: .infinity)
    .frame(height: CGFloat(placement.height), alignment: .center)
    .background {
      cardShape
        .fill(cardFill)
        .shadow(
          color: .black.opacity(shadowOpacity),
          radius: isFocused ? 8 : 4,
          y: isFocused ? 3 : 1
        )
    }
    .overlay(cardShape.strokeBorder(borderColor, lineWidth: 0.5))
    .contentShape(cardShape)
    .offset(x: dragX)
    .onTapGesture(perform: onTap)
    .simultaneousGesture(
      DragGesture(minimumDistance: 16)
        .onChanged { drag in
          guard !isPendingConfirmation, showActions || !showFoldedCount else { return }
          if abs(drag.translation.width) > abs(drag.translation.height) * 1.3 {
            dragX = min(0, drag.translation.width)
          }
        }
        .onEnded { drag in
          guard !isPendingConfirmation, showActions || !showFoldedCount else { return }
          let isHorizontal = abs(drag.translation.width) > abs(drag.translation.height) * 1.3
          if isHorizontal && drag.translation.width < -90 {
            withAnimation(.easeOut(duration: 0.18)) { dragX = -400 }
            remove()
          } else if dragX != 0 {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) { dragX = 0 }
          }
        }
    )
    .accessibilityElement(children: showFoldedCount ? .combine : .contain)
    .accessibilityHint(showFoldedCount ? Text("Expands the queued messages") : Text(verbatim: ""))
    .accessibilityAction(named: "Remove") {
      guard !isPendingConfirmation else { return }
      remove()
    }
  }

  private func action(
    _ icon: ImageResource,
    label: LocalizedStringKey,
    primary: Bool = false,
    disabled: Bool = false,
    run: @escaping () -> Void
  ) -> some View {
    Button(action: run) {
      Image(icon: icon)
        .font(Typography.icon(15))
        .foregroundStyle(primary ? Palette.primaryInk : Palette.ink2)
        .frame(width: 28, height: 28)
        .background(primary ? Palette.primaryBg : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .contentShape(Rectangle().inset(by: -5))
    }
    .buttonStyle(.plain)
    .disabled(disabled)
    .opacity(disabled ? 0.45 : 1)
    .accessibilityLabel(Text(label))
  }
}

/// Messages written while the computer is being reached again, each removable; they go in order
/// once it is back, one for another agent between turns.
struct HeldMessages: View {
  let model: SessionModel

  private func goes(_ message: HeldMessage) -> String {
    guard let agent = message.switchTo.map({ model.host.agentName($0.agentId) }) else {
      return String(localized: "Sends when it is back")
    }
    return model.host.state.isConnected
      ? String(localized: "Goes to \(agent) after this turn")
      : String(localized: "Goes to \(agent) when it is back")
  }

  var body: some View {
    ComposerTab {
      VStack(alignment: .leading, spacing: 4) {
        ForEach(model.unconfirmed, id: \.pending?.requestId) { message in
          HStack(spacing: 8) {
            Image(icon: .clock).font(Typography.icon(14)).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 1) {
              Text(verbatim: message.text.isEmpty ? (message.comments.first?.note ?? "") : message.text)
                .font(.system(size: 14.5)).foregroundStyle(Palette.ink).lineLimit(1)
              (model.host.state.isConnected ? Text("Checking whether it arrived") : Text("Checks when it is back"))
                .font(.caption).foregroundStyle(.tertiary)
            }
            Spacer(minLength: 4)
            Button {
              withAnimation(.easeOut(duration: 0.18)) { model.putBackUnconfirmed(message) }
            } label: {
              Image(icon: .undo).font(Typography.icon(14)).foregroundStyle(Palette.ink3)
                .frame(width: 30, height: 30).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Put back in the message box")
          }
        }
        ForEach(model.held) { message in
          HStack(spacing: 8) {
            Image(icon: .clock).font(Typography.icon(14)).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 1) {
              Text(verbatim: message.text.isEmpty ? (message.comments.first?.note ?? "") : message.text)
                .font(.system(size: 14.5)).foregroundStyle(Palette.ink).lineLimit(1)
              Text(goes(message)).font(.caption).foregroundStyle(.tertiary)
            }
            Spacer(minLength: 4)
            Button {
              withAnimation(.easeOut(duration: 0.18)) { model.removeHeld(message) }
            } label: {
              Image(icon: .close).font(Typography.icon(14)).foregroundStyle(Palette.ink3)
                .frame(width: 30, height: 30).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Remove")
          }
        }
      }
    }
  }
}
