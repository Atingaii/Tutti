import KettuKit
import SwiftUI

/// How many of a session's sub-agents run now, the ones a sub-agent started included, on its row on
/// Home and in a computer's list. A tap lists them, each opening its own page. With none running it
/// is the icon alone while finished ones are listed, and else not there.
struct SubagentBadge: View {
  let host: HostModel
  let session: SessionSummary
  /// Every sub-agent under the session, at any depth.
  let subagents: [SessionSummary]
  @AppStorage(SubagentList.showFinishedKey) private var showFinished = false
  @State private var listing = false

  var body: some View {
    let running = SessionSubagents.runningCount(subagents, of: session)
    // Kept while its list is open, so switching the finished ones off does not close it.
    if running > 0 || listing || (showFinished && !subagents.isEmpty) {
      Button {
        listing = true
      } label: {
        HStack(spacing: 4) {
          Image(icon: .subagents).font(Typography.icon(14)).foregroundStyle(Palette.ink2)
          if running > 0 {
            Text(verbatim: "\(running)").monospacedDigit().foregroundStyle(Palette.ink)
          }
        }
        .font(Typography.scaled(13, .medium, relativeTo: .footnote))
        .padding(.horizontal, 7)
        .frame(minHeight: 22)
        .background(Palette.subtle, in: Capsule())
        .contentShape(Rectangle().inset(by: -10))
      }
      .buttonStyle(.borderless)
      .accessibilityLabel(
        running > 0
          ? Text("^[\(running) sub-agent](inflect: true) running")
          : Text("^[\(subagents.count) sub-agent](inflect: true)")
      )
      .popover(isPresented: $listing, arrowEdge: .top) {
        SubagentList(host: host, session: session, subagents: subagents) { listing = false }
          .presentationCompactAdaptation(.popover)
      }
    }
  }
}

/// The sub-agents behind a badge: the running ones, those that wait for an answer before the others
/// and the latest started first, then with the switch on the finished ones, the latest finished first.
struct SubagentList: View {
  static let showFinishedKey = "showFinishedSubagents"

  let host: HostModel
  let session: SessionSummary
  let subagents: [SessionSummary]
  let dismiss: () -> Void
  @AppStorage(showFinishedKey) private var showFinished = false
  @Environment(AppModel.self) private var app
  @Environment(\.splitCanDockColumns) private var splitCanDockColumns

  private var listed: [SessionSummary] {
    let running = subagents.filter(\.working).sorted {
      $0.needsAnswer == $1.needsAnswer ? $0.createdAt > $1.createdAt : $0.needsAnswer
    }
    guard showFinished else { return running }
    return running + subagents.filter { !$0.working }.sorted { $0.updatedAt > $1.updatedAt }
  }

  var body: some View {
    let listed = listed
    let running = SessionSubagents.runningCount(subagents, of: session)
    VStack(alignment: .leading, spacing: 0) {
      HStack(alignment: .firstTextBaseline, spacing: 8) {
        Text("Sub-agents of this session").fontWeight(.medium)
        Spacer(minLength: 0)
        if running > 0 { Text("\(running) running").monospacedDigit() }
      }
      .font(Typography.scaled(13, relativeTo: .footnote))
      .foregroundStyle(Palette.ink2)
      .padding(.horizontal, 16)
      .padding(.top, 16)
      .padding(.bottom, 6)
      ScrollView {
        VStack(spacing: 0) {
          ForEach(listed) { agent in
            Button {
              open(agent)
            } label: {
              SubagentRow(
                facts: SubagentFacts(host: host, summary: agent, detail: host.subSessionDetails[agent.id])
              )
              .padding(.horizontal, 16)
              .padding(.vertical, 8)
            }
            .buttonStyle(PanelRowStyle())
          }
        }
      }
      .scrollBounceBehavior(.basedOnSize)
      // As high as its rows, and less where the popover has no room for them.
      .frame(maxHeight: 380)
      Divider().padding(.top, 4)
      Toggle("Show finished sub-agents", isOn: $showFinished)
        .font(Typography.scaled(15, relativeTo: .subheadline))
        .foregroundStyle(Palette.ink)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }
    .frame(idealWidth: 344, maxWidth: 344)
    .task(id: SubSessionDetails.key(host, listed)) { await host.subSessionDetails.refresh(host, listed) }
  }

  private func open(_ agent: SessionSummary) {
    dismiss()
    let ref = SessionRef(hostId: host.id, sessionId: agent.id)
    let regular = splitCanDockColumns
    // After the popover has gone, or the push is lost with it.
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { app.open(ref, regular: regular) }
  }
}
