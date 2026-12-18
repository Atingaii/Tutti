import KettuKit
import SwiftUI

/// A session's sub-agents on its Home row, as on the desktop's sidebar: how many run, with a
/// spinner, or how many there are once finished ones are shown. A tap lists them, each opening
/// its own page. With finished ones hidden and none running, it is not there.
struct SubagentBadge: View {
  let host: HostModel
  let subagents: [SessionSummary]
  @AppStorage(SubagentList.showFinishedKey) private var showFinished = false
  @State private var listing = false

  var body: some View {
    let listed = SubagentList.listed(subagents, showFinished: showFinished)
    let running = listed.count(where: \.working)
    if !listed.isEmpty {
      Button {
        listing = true
      } label: {
        HStack(spacing: 3) {
          Image(icon: .subagent).font(Typography.icon(13)).foregroundStyle(.tertiary)
          Text(verbatim: "\(running > 0 ? running : listed.count)").monospacedDigit()
          if running > 0 {
            // In an overlay: the spinner's first baseline is its top, which would drop the badge
            // below the title whose baseline it is aligned with.
            Color.clear.frame(width: 10, height: 10)
              .overlay { ProgressView().controlSize(.mini).scaleEffect(0.75) }
          }
        }
        .font(.system(size: 11.5, weight: .medium))
        .foregroundStyle(.secondary)
        .padding(.leading, 5)
        .padding(.trailing, running > 0 ? 4 : 6)
        .frame(height: 18)
        .background(Palette.subtle, in: Capsule())
        .contentShape(Capsule())
      }
      .buttonStyle(.borderless)
      .accessibilityLabel(
        running > 0
          ? Text("^[\(running) sub-agent](inflect: true) running")
          : Text("^[\(listed.count) sub-agent](inflect: true)")
      )
      .popover(isPresented: $listing) {
        SubagentList(host: host, subagents: subagents) { listing = false }
          .presentationCompactAdaptation(.popover)
      }
    }
  }
}

/// The sub-agents behind a badge: the running ones, the latest started first, then with the
/// switch on the finished ones, the latest finished first.
struct SubagentList: View {
  static let showFinishedKey = "showFinishedSubagents"

  let host: HostModel
  let subagents: [SessionSummary]
  let dismiss: () -> Void
  @AppStorage(showFinishedKey) private var showFinished = false
  @State private var details = SubSessionDetails()
  @Environment(AppModel.self) private var app
  @Environment(\.inSplitLayout) private var inSplitLayout

  static func listed(_ all: [SessionSummary], showFinished: Bool) -> [SessionSummary] {
    let running = all.filter(\.working).sorted { $0.createdAt > $1.createdAt }
    guard showFinished else { return running }
    return running + all.filter { !$0.working }.sorted { $0.updatedAt > $1.updatedAt }
  }

  var body: some View {
    let listed = Self.listed(subagents, showFinished: showFinished)
    let running = listed.count(where: \.working)
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 6) {
        Text("Sub-agents of this session").fontWeight(.medium)
        Spacer(minLength: 8)
        if running > 0 {
          HStack(spacing: 5) {
            DotMatrix(phase: .chase, size: 11, tint: Palette.fox, live: host.state.isConnected)
            Text("\(running) running").monospacedDigit()
          }
        }
      }
      .font(.subheadline)
      .foregroundStyle(.secondary)
      .padding(.horizontal, 14)
      .padding(.top, 12)
      .padding(.bottom, 4)
      ScrollView {
        VStack(spacing: 0) {
          ForEach(listed) { agent in
            Button {
              open(agent)
            } label: {
              item(agent)
            }
            .buttonStyle(PanelRowStyle())
          }
        }
      }
      .scrollBounceBehavior(.basedOnSize)
      .frame(maxHeight: 320)
      .fixedSize(horizontal: false, vertical: true)
      Divider().padding(.vertical, 4)
      Toggle("Show finished sub-agents", isOn: $showFinished)
        .font(.subheadline)
        .padding(.horizontal, 14)
        .padding(.bottom, 10)
    }
    .frame(width: 300)
    .task(id: SubSessionDetails.key(host, listed)) { await details.refresh(host, listed) }
  }

  private func item(_ agent: SessionSummary) -> some View {
    HStack(spacing: 8) {
      SubSessionStateMark(summary: agent)
      Text(verbatim: agent.title ?? agent.description ?? String(localized: "Sub-agent"))
        .foregroundStyle(Palette.ink)
        .lineLimit(1)
      Spacer(minLength: 8)
      TimelineView(.periodic(from: .now, by: agent.working ? 1 : 60)) { context in
        meta(agent, now: context.date)
      }
    }
    .font(.subheadline)
    .padding(.horizontal, 14)
    .frame(height: 36)
    .contentShape(Rectangle())
  }

  /// "8 tools · 2m 10s" while it runs; "Done · 2m 10s" or "Failed" once it ended.
  private func meta(_ agent: SessionSummary, now: Date) -> some View {
    let end = agent.working ? now.timeIntervalSince1970 * 1000 : agent.updatedAt
    let took = Elapsed.text((end - agent.createdAt) / 1000)
    let state: Text? =
      if agent.working {
        details[agent.id]?.tools.map { Text("^[\($0) tool](inflect: true)") }
      } else if agent.endedInError {
        Text("Failed").foregroundStyle(Palette.dangerStrong)
      } else {
        Text("Done")
      }
    return Group {
      if let state { Text("\(state) · \(took)") } else { Text(verbatim: took) }
    }
    .foregroundStyle(.secondary)
    .monospacedDigit()
    .fixedSize()
  }

  private func open(_ agent: SessionSummary) {
    dismiss()
    let ref = SessionRef(hostId: host.id, sessionId: agent.id)
    let regular = inSplitLayout || app.regular
    // After the popover has gone, or the push is lost with it.
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { app.open(ref, regular: regular) }
  }
}
