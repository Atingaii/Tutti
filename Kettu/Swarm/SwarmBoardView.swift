import KettuKit
import SwiftUI

/// Shared Swarm message board rendered directly underneath `SwarmLanesView`:
/// - Horizontal member filter tabs (`Everyone`, `You`, + all agents) sharing focus with the lanes.
/// - Quiet `• Live` indicator while work or approvals are active.
/// - Message cards with member mark, `to` / quoted reply strip, `Handoff` / `Needs you` badges,
///   expandable full text & metadata facts on tap, and centered 880 pt max column on wide screens.
struct SwarmBoardView: View {
  let agents: [SwarmLaneAgent]
  /// What each member runs, by its id.
  let models: [String: RanModel]
  let messages: [SwarmBoardMessage]
  let live: Bool
  let wide: Bool
  @Binding var focusMemberId: String?
  @Binding var selectedMessageId: String?

  @State private var flashedMessageId: String?

  private var agentById: [String: SwarmLaneAgent] {
    Dictionary(agents.map { ($0.id.lowercased(), $0) }, uniquingKeysWith: { _, last in last })
  }

  private var messageById: [String: SwarmBoardMessage] {
    Dictionary(messages.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
  }

  /// Ordered member tabs: `you` first when any message involves you, then speakers & all agents.
  private var tabIds: [String] {
    var order: [String] = []
    var seen: Set<String> = []
    let hasYou = messages.contains {
      $0.from.lowercased() == "you" || $0.to.contains { $0.lowercased() == "you" }
    }
    if hasYou {
      order.append("you")
      seen.insert("you")
    }
    for agent in agents {
      let key = agent.id.lowercased()
      if seen.insert(key).inserted {
        order.append(agent.id)
      }
    }
    for msg in messages where msg.kind != .spawn {
      let key = msg.from.lowercased()
      if seen.insert(key).inserted {
        order.append(msg.from)
      }
    }
    return order
  }

  private var visibleMessages: [SwarmBoardMessage] {
    guard let focusMemberId else { return messages }
    return messages.filter { $0.involves(focusMemberId) }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      filterBar
      messageStream
    }
    .frame(maxWidth: wide ? 880 : .infinity, alignment: .leading)
    .frame(maxWidth: .infinity, alignment: .center)
  }

  // MARK: - Top Filter Tabs & Live Indicator

  private var filterBar: some View {
    HStack(spacing: 10) {
      ScrollViewReader { proxy in
        ScrollView(.horizontal) {
          HStack(spacing: 3) {
            tabButton(id: nil, label: String(localized: "Everyone")) {
              EmptyView()
            }
            .id("__all__")
            ForEach(tabIds, id: \.self) { id in
              let isYou = id.lowercased() == "you"
              tabButton(id: id, label: isYou ? String(localized: "You") : displayName(for: id)) {
                memberOrYouMark(for: id, size: 16)
              }
              .id(id.lowercased())
            }
          }
          .padding(.vertical, 2)
          .padding(.trailing, 8)
        }
        .scrollIndicators(.hidden)
        .onChange(of: focusMemberId, initial: true) { _, next in
          let target = next?.lowercased() ?? "__all__"
          withAnimation(.easeOut(duration: 0.2)) {
            proxy.scrollTo(target, anchor: .center)
          }
        }
      }

      if live {
        HStack(spacing: 5) {
          SwarmPulseDotBlue()
          Text("Live")
            .font(Typography.scaled(12, relativeTo: .caption))
            .foregroundStyle(Palette.ink3)
        }
        .fixedSize()
      }
    }
  }

  private func tabButton<Mark: View>(
    id: String?,
    label: String,
    @ViewBuilder mark: () -> Mark
  ) -> some View {
    let active =
      if let id {
        focusMemberId?.lowercased() == id.lowercased()
      } else {
        focusMemberId == nil
      }
    return Button {
      selectedMessageId = nil
      withAnimation(.easeOut(duration: 0.18)) {
        if let id {
          focusMemberId = active ? nil : id
        } else {
          focusMemberId = nil
        }
      }
    } label: {
      HStack(spacing: 6) {
        mark()
        Text(verbatim: label)
          .font(Typography.scaled(12.5, active ? .medium : .regular, relativeTo: .caption))
          .foregroundStyle(active ? Palette.ink : Palette.ink3)
          .lineLimit(1)
      }
      .padding(.horizontal, 9)
      .frame(height: 30)
      .background(
        active ? SwarmPalette.laneFill : Color.clear,
        in: RoundedRectangle(cornerRadius: 7, style: .continuous)
      )
      .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(active ? .isSelected : [])
  }

  // MARK: - Message Stream

  private var messageStream: some View {
    ScrollViewReader { proxy in
      LazyVStack(alignment: .leading, spacing: 8) {
        if visibleMessages.isEmpty {
          Text(
            live
              ? "No messages yet — they'll appear here as the team works."
              : "No messages yet."
          )
          .font(Typography.scaled(13, relativeTo: .footnote))
          .foregroundStyle(Palette.ink3)
          .padding(.vertical, 20)
          .frame(maxWidth: .infinity, alignment: .leading)
        } else {
          ForEach(Array(visibleMessages.enumerated()), id: \.element.id) { index, msg in
            let prev = index > 0 ? visibleMessages[index - 1] : nil
            let same =
              prev != nil
              && prev?.kind != .spawn
              && msg.kind != .spawn
              && prev?.from == msg.from
              && prev?.to == msg.to
            let quoted: SwarmBoardMessage? =
              if let replyId = msg.replyTo, replyId != prev?.id {
                messageById[replyId]
              } else {
                nil
              }
            messageRow(
              msg,
              sameAsPrevious: same,
              quoted: quoted,
              onJumpToQuote: { targetId in
                jumpToMessage(targetId, proxy: proxy)
              }
            )
            .id(msg.id)
          }
        }
      }
      .padding(.top, 2)
      .padding(.bottom, 16)
    }
  }

  private func messageRow(
    _ msg: SwarmBoardMessage,
    sameAsPrevious: Bool,
    quoted: SwarmBoardMessage?,
    onJumpToQuote: @escaping (String) -> Void
  ) -> some View {
    let isYou = msg.from.lowercased() == "you"
    let isSelected = selectedMessageId == msg.id
    let isDimmed = selectedMessageId != nil && !isSelected
    let isFlashed = flashedMessageId == msg.id
    let cardShape = RoundedRectangle(cornerRadius: 12, style: .continuous)

    return HStack(alignment: .top, spacing: 10) {
      if !isYou {
        Group {
          if !sameAsPrevious {
            memberOrYouMark(for: msg.from, size: 16)
              .padding(.top, 11)
          } else {
            Color.clear.frame(width: 16, height: 1)
          }
        }
        .frame(width: 16)
      } else {
        Spacer(minLength: 28)
      }

      VStack(alignment: .leading, spacing: 7) {
        if !sameAsPrevious {
          HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(verbatim: displayName(for: msg.from))
              .font(Typography.scaled(13, .medium, relativeTo: .footnote))
              .foregroundStyle(Palette.ink)
              .lineLimit(1)

            if msg.kind == .handoff {
              Text("Handoff")
                .font(Typography.scaled(11, .medium, relativeTo: .caption2))
                .foregroundStyle(Palette.ink2)
                .padding(.horizontal, 6)
                .frame(height: 18)
                .background(SwarmPalette.laneFill, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            }

            if msg.kind == .question {
              Text("Needs you")
                .font(Typography.scaled(11, .medium, relativeTo: .caption2))
                .foregroundStyle(SwarmPalette.laneWarnFg)
                .padding(.horizontal, 6)
                .frame(height: 18)
                .background(SwarmPalette.laneWarnBg, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            }

            Spacer(minLength: 8)

            if let at = msg.at {
              Text(verbatim: at)
                .font(Typography.scaled(12, relativeTo: .caption).monospacedDigit())
                .foregroundStyle(Palette.faint)
            }
          }
        }

        if let quoted {
          Button {
            onJumpToQuote(quoted.id)
          } label: {
            quoteStrip(msg: msg, quoted: quoted)
          }
          .buttonStyle(.plain)
        } else if !sameAsPrevious {
          recipientsStrip(to: msg.to)
        }

        if !msg.text.isEmpty {
          Text(verbatim: msg.text)
            .font(Typography.scaled(13.5, relativeTo: .subheadline))
            .foregroundStyle(isSelected ? Palette.ink : Palette.ink2)
            .lineSpacing(2)
            .lineLimit(isSelected ? nil : 3)
            .fixedSize(horizontal: false, vertical: true)
        }

        if isSelected {
          detailsFacts(for: msg)
            .transition(.opacity)
        }
      }
      .padding(.horizontal, 12)
      .padding(.vertical, 10)
      .frame(maxWidth: wide ? 560 : .infinity, alignment: .leading)
      .background(isYou ? SwarmPalette.boardWell : SwarmPalette.lanesCard, in: cardShape)
      .overlay(
        cardShape.strokeBorder(
          isFlashed ? Palette.control : SwarmPalette.laneLine,
          lineWidth: isFlashed ? 1.5 : 0.5
        )
      )
      .shadow(color: .black.opacity(isYou ? 0 : 0.04), radius: 2, y: 1)
      .contentShape(cardShape)
      .onTapGesture {
        withAnimation(.easeOut(duration: 0.16)) {
          selectedMessageId = isSelected ? nil : msg.id
        }
      }

      if !isYou && wide {
        Spacer(minLength: 0)
      }
    }
    .padding(.top, sameAsPrevious ? -4 : 0)
    .opacity(isDimmed ? 0.3 : 1)
    .animation(.easeOut(duration: 0.18), value: isDimmed)
  }

  private func quoteStrip(msg: SwarmBoardMessage, quoted: SwarmBoardMessage) -> some View {
    VStack(alignment: .leading, spacing: 2) {
      HStack(spacing: 5) {
        if msg.to.contains(where: { $0.lowercased() == quoted.from.lowercased() }) {
          Text(String(localized: "swarm.board.to", defaultValue: "to"))
            .foregroundStyle(Palette.ink3)
        }
        memberOrYouMark(for: quoted.from, size: 14)
        Text(verbatim: displayName(for: quoted.from))
          .fontWeight(.medium)
          .foregroundStyle(Palette.ink2)
      }
      .font(Typography.scaled(11.5, relativeTo: .caption2))
      .lineLimit(1)

      Text(verbatim: quoted.text)
        .font(Typography.scaled(12, relativeTo: .caption))
        .foregroundStyle(Palette.ink3)
        .lineLimit(1)
        .truncationMode(.tail)
    }
    .padding(.horizontal, 9)
    .padding(.vertical, 6)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(SwarmPalette.boardWell, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
  }

  private func recipientsStrip(to: [String]) -> some View {
    let isAll = to.contains { $0.lowercased() == "all" }
    let maxShown = 3
    let shown = isAll ? [] : Array(to.prefix(to.count > maxShown ? maxShown - 1 : maxShown))
    let overflow = isAll ? 0 : max(0, to.count - shown.count)

    return HStack(spacing: 6) {
      Text(String(localized: "swarm.board.to", defaultValue: "to"))
        .foregroundStyle(Palette.ink3)

      if isAll {
        Text("Everyone")
          .fontWeight(.medium)
          .foregroundStyle(Palette.ink2)
      } else {
        ForEach(shown, id: \.self) { target in
          HStack(spacing: 4) {
            memberOrYouMark(for: target, size: 14)
            Text(verbatim: displayName(for: target))
              .fontWeight(.medium)
              .foregroundStyle(Palette.ink2)
              .lineLimit(1)
          }
        }
        if overflow > 0 {
          Text(verbatim: "+\(overflow)")
            .foregroundStyle(Palette.ink3)
            .monospacedDigit()
        }
      }
    }
    .font(Typography.scaled(11.5, relativeTo: .caption2))
    .padding(.horizontal, 8)
    .padding(.vertical, 4)
    .background(SwarmPalette.boardWell, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
  }

  private func detailsFacts(for msg: SwarmBoardMessage) -> some View {
    let model = agentById[msg.from.lowercased()].flatMap { models[$0.id] }
    return HStack(alignment: .top, spacing: 18) {
      factItem(label: String(localized: "Post"), value: "#\(msg.seq)")
      if !msg.channel.isEmpty && msg.channel != defaultSwarmChannel {
        factItem(label: String(localized: "swarm.board.channel", defaultValue: "Channel"), value: "#\(msg.channel)")
      }
      if let model {
        // A line that wraps ends with the dot instead of starting with it.
        let words = model.words.replacingOccurrences(of: " \u{00B7} ", with: "\u{00A0}\u{00B7} ")
        factItem(label: String(localized: "Model"), value: words, lines: 3)
      }
    }
    .padding(.top, 6)
    .overlay(alignment: .top) {
      Rectangle().fill(SwarmPalette.laneLine).frame(height: 0.5)
    }
  }

  private func factItem(label: String, value: String, lines: Int = 1) -> some View {
    VStack(alignment: .leading, spacing: 1) {
      Text(verbatim: label.uppercased())
        .font(Typography.scaled(10, .medium, relativeTo: .caption2))
        .tracking(0.4)
        .foregroundStyle(Palette.ink3)
      Text(verbatim: value)
        .font(Typography.scaled(12, .medium, relativeTo: .caption).monospacedDigit())
        .foregroundStyle(Palette.ink)
        .lineLimit(lines)
    }
  }

  private func jumpToMessage(_ targetId: String, proxy: ScrollViewProxy) {
    // If focused on one member and the quoted post isn't visible, clear focus so the jump lands.
    if focusMemberId != nil && !visibleMessages.contains(where: { $0.id == targetId }) {
      focusMemberId = nil
    }
    withAnimation(.easeOut(duration: 0.22)) {
      proxy.scrollTo(targetId, anchor: .center)
      flashedMessageId = targetId
    }
    Task {
      try? await Task.sleep(for: .milliseconds(1400))
      if flashedMessageId == targetId {
        flashedMessageId = nil
      }
    }
  }

  private func displayName(for id: String) -> String {
    let key = id.lowercased()
    if key == "you" { return String(localized: "You") }
    if key == "all" { return String(localized: "Everyone") }
    return agentById[key]?.name ?? id
  }

  @ViewBuilder
  private func memberOrYouMark(for id: String, size: CGFloat) -> some View {
    if id.lowercased() == "you" {
      SwarmYouMark(size: size)
    } else {
      let agent = agentById[id.lowercased()]
      SwarmMemberMark(
        name: agent?.name ?? id,
        colorKey: agent?.colorKey ?? .purple,
        size: size)
    }
  }
}

private struct SwarmPulseDotBlue: View {
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var dimmed = false

  var body: some View {
    Circle()
      .fill(SwarmPalette.laneRunFg)
      .frame(width: 6, height: 6)
      .opacity(dimmed ? 0.35 : 1)
      .onAppear {
        guard !reduceMotion else { return }
        withAnimation(.easeInOut(duration: 0.7).repeatForever(autoreverses: true)) {
          dimmed = true
        }
      }
  }
}
