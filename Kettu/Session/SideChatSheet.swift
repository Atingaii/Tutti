import KettuKit
import SwiftUI

/// Questions asked beside the session and answered without entering its conversation: by the
/// agent's own side question or fork, or, where it has neither, by another agent the user picks.
struct SideChatSheet: View {
  let model: SessionModel
  /// A side chat to draw in place of the session's, for the debug gallery.
  var shown: SideChatView?
  var shownAgents: [SideChatAgent]?
  @State private var text = ""
  @State private var focused = false
  @State private var detent: PresentationDetent = .medium
  @State private var agents: [SideChatAgent] = []
  @State private var picked: String?
  /// For a session whose agent can't answer: the user has chosen who does.
  @State private var chose = false
  /// Undo for a clear, for a few seconds after it.
  @State private var cleared = false
  @State private var error: String?
  @AppStorage(ComposerPreferences.returnToSendKey) private var returnToSend = false

  private var chat: SideChatView? { shown ?? model.session?.sideChat }
  private var entries: [SideChatEntry] { chat?.entries ?? [] }
  private var answering: Bool { entries.last?.status == .answering }
  private var other: Bool { chat?.route == SideChatRoute.none }
  private var agentId: String? { other ? picked ?? chat?.answerAgent : model.session?.agentId }
  private var agentName: String { model.host.agentName(agentId) }

  var body: some View {
    VStack(spacing: 0) {
      head
      if other && !chose && entries.isEmpty && chat?.answerAgent == nil {
        pickAgent
      } else {
        ScrollViewReader { proxy in
          ScrollView {
            VStack(alignment: .leading, spacing: 10) {
              if entries.isEmpty { intro } else { ForEach(entries) { entry($0) } }
              Color.clear.frame(height: 1).id("end")
            }
            .padding(.horizontal, 18)
            .padding(.top, 4)
          }
          // 侧边问答消息流与主会话保持一致：滚动即收起键盘，并在用户开始拖拽时同步清除焦点。
          .scrollDismissesKeyboard(.immediately)
          .onScrollPhaseChange { oldPhase, phase in
            if oldPhase != .interacting && phase == .interacting && focused {
              focused = false
            }
          }
          .onChange(of: entries.last?.answer) { proxy.scrollTo("end", anchor: .bottom) }
          .onAppear { proxy.scrollTo("end", anchor: .bottom) }
        }
        input
      }
    }
    .presentationDetents([.medium, .large], selection: $detent)
    // 输入框聚焦时自动展开到大屏，避免半屏状态下键盘挡住对话与输入区。
    .onChange(of: focused) { _, isFocused in
      if isFocused { detent = .large }
    }
    .kettuSheet()
    .task { await readAgents() }
    .alert("Something went wrong", isPresented: Binding(get: { error != nil }, set: { _ in error = nil })) {
      Button("OK", role: .cancel) {}
    } message: {
      Text(error ?? "")
    }
  }

  // MARK: Parts

  private var head: some View {
    HStack(spacing: 9) {
      Image(icon: .sideChat).font(Typography.icon(20)).foregroundStyle(Palette.control)
      VStack(alignment: .leading, spacing: 1) {
        Text("Side chat").font(.system(size: 16, weight: .semibold)).foregroundStyle(Palette.ink)
        Text(other ? "Answered by another agent · temporary session" : "Not in the conversation · no tools")
          .font(.system(size: 12)).foregroundStyle(Palette.ink3)
      }
      Spacer(minLength: 0)
      if cleared {
        Button("Undo") { call { try await $0.sideClear(model.id, undo: true) } }
          .buttonStyle(.secondary(.small))
      } else if !entries.isEmpty {
        Button("Clear") { clear() }
          .buttonStyle(.secondary(.small))
          .disabled(answering)
      }
      Button {
        model.sideChatOpen = false
      } label: {
        Image(icon: .close).font(Typography.icon(16)).foregroundStyle(Palette.ink3)
          .frame(width: 32, height: 32).background(Palette.subtle, in: Circle())
      }
      .buttonStyle(.plain)
      .accessibilityLabel("Close")
    }
    .padding(.leading, 18)
    .padding(.trailing, 12)
    .padding(.top, 18)
    .padding(.bottom, 10)
  }

  private var intro: some View {
    VStack(alignment: .leading, spacing: 9) {
      Text("Ask \(agentName)").font(.system(size: 15, weight: .medium)).foregroundStyle(Palette.ink)
      bullet(.eye, "Sees this session's whole conversation so far, the running turn included")
      bullet(.pause, "Does not interrupt it, and nothing enters the conversation")
      bullet(.wrench, "No tools; to read files or run commands, ask in the main conversation")
    }
    .padding(.top, 2)
  }

  private func bullet(_ icon: ImageResource, _ text: LocalizedStringKey) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 10) {
      Image(icon: icon).font(Typography.icon(15)).foregroundStyle(Palette.ink3)
      Text(text).font(.system(size: 14)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
  }

  /// For a session whose agent has no side question or fork: who answers, from a copy.
  private var pickAgent: some View {
    VStack(alignment: .leading, spacing: 10) {
      let own = model.host.agentName(model.session?.agentId)
      Text("\(own) cannot side chat yet").font(.system(size: 15, weight: .medium)).foregroundStyle(Palette.ink)
      Text(
        "It has no side question or fork of its own. Another agent on \(model.host.displayName) can answer from a copy of the conversation."
      )
      .font(.system(size: 14)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      if agents.isEmpty {
        Text("No other agent on this computer can answer.").font(.system(size: 14)).foregroundStyle(Palette.ink3)
      } else {
        HStack {
          Text("Answer with").foregroundStyle(Palette.ink)
          Spacer(minLength: 8)
          Menu {
            ForEach(agents) { agent in
              Button(agent.name) { picked = agent.agentId }
            }
          } label: {
            HStack(spacing: 6) {
              AgentMark(picked ?? agents[0].agentId, size: 16)
              Text(model.host.agentName(picked ?? agents[0].agentId))
              Image(icon: .upDown).font(Typography.icon(11))
            }
            .foregroundStyle(Palette.ink2)
          }
        }
        .font(.system(size: 15))
        .padding(.horizontal, 14)
        .frame(minHeight: 48)
        .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        Text(
          "Uses \(model.host.agentName(picked ?? agents[0].agentId))'s plan; it carries the whole conversation when it fits, else the first request and the latest turns."
        )
        .font(.system(size: 13)).foregroundStyle(Palette.ink3).fixedSize(horizontal: false, vertical: true)
      }
      Spacer(minLength: 0)
      if let first = agents.first {
        Button("Ask with \(model.host.agentName(picked ?? first.agentId))") {
          if picked == nil { picked = first.agentId }
          chose = true
          focused = true
        }
        .buttonStyle(.primary(.large))
        .frame(maxWidth: .infinity)
        .padding(.bottom, 12)
      }
    }
    .padding(.horizontal, 18)
    .padding(.top, 4)
  }

  @ViewBuilder private func entry(_ entry: SideChatEntry) -> some View {
    VStack(alignment: .trailing, spacing: 4) {
      if let quote = entry.quote {
        Text(quote).font(.system(size: 12.5)).foregroundStyle(Palette.ink3).lineLimit(2)
          .padding(.leading, 7)
          .overlay(alignment: .leading) { Rectangle().fill(Palette.lineStrong).frame(width: 2) }
      }
      Text(entry.question).font(.system(size: 15)).foregroundStyle(Palette.ink)
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 8)
    .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    .frame(maxWidth: .infinity, alignment: .trailing)
    .padding(.leading, 40)
    if let saw = entry.saw {
      HStack(spacing: 5) {
        Image(icon: .eye).font(Typography.icon(12))
        Text(verbatim: sawLine(saw, agentId: entry.agentId))
      }
      .font(.system(size: 12.5)).foregroundStyle(Palette.ink3)
    }
    if !entry.answer.isEmpty {
      MarkdownText(markdown: entry.answer, font: .system(size: 15), streaming: entry.status == .answering)
        .foregroundStyle(Palette.prose)
    }
    switch entry.status {
    case .answering:
      HStack(spacing: 8) {
        DotMatrix(size: 14)
        Text("Answering…").font(.system(size: 14)).foregroundStyle(.secondary)
        Spacer(minLength: 0)
        Button {
          call { try await $0.sideStop(model.id) }
        } label: {
          Label("Stop", image: .stop)
        }
        .buttonStyle(.danger(.small, pill: true))
      }
    case .failed:
      Text(entry.error ?? String(localized: "The answer failed.")).font(.system(size: 14)).foregroundStyle(
        Palette.dangerStrong)
    case .stopped:
      Text("Stopped").font(.system(size: 13)).foregroundStyle(Palette.ink3)
    case .answered, .other:
      HStack(spacing: 14) {
        Button {
          quote(entry.answer)
        } label: {
          Label("Quote in composer", image: .quote)
        }
        Button {
          UIPasteboard.general.string = entry.answer
        } label: {
          Label("Copy", image: .copy)
        }
        Spacer(minLength: 0)
        if let end = entry.answeredAt {
          Text(verbatim: Elapsed.text((end - entry.askedAt) / 1000)).monospacedDigit()
        }
      }
      .buttonStyle(.plain)
      .font(.system(size: 13))
      .foregroundStyle(Palette.ink3)
      .padding(.bottom, 6)
    }
  }

  private var input: some View {
    VStack(alignment: .leading, spacing: 6) {
      if let quote = model.sideQuote {
        HStack(alignment: .top, spacing: 8) {
          Text(quote).font(.system(size: 12.5)).foregroundStyle(Palette.ink3).lineLimit(2)
            .padding(.leading, 7)
            .overlay(alignment: .leading) { Rectangle().fill(Palette.lineStrong).frame(width: 2) }
            .frame(maxWidth: .infinity, alignment: .leading)
          Button {
            model.sideQuote = nil
          } label: {
            Image(icon: .close).font(Typography.icon(13)).foregroundStyle(Palette.ink3)
          }
          .buttonStyle(.plain)
          .accessibilityLabel("Remove the passage")
        }
        .padding(.horizontal, 16)
      }
      HStack(alignment: .bottom, spacing: 8) {
        PlainTextEditor(
          placeholder: entries.isEmpty ? "Ask a question…" : "Ask a follow-up…", text: $text, lines: 1...5,
          isFocused: $focused,
          returnToSend: returnToSend,
          canSubmit: ready,
          onSubmit: ask
        )
        .padding(.vertical, 11)
        Button(action: ask) {
          SendFace(face: ready ? .send : .idle)
        }
        .buttonStyle(.plain)
        .disabled(!ready)
        .accessibilityLabel("Ask")
      }
      .padding(.leading, 14)
      .padding(.trailing, 6)
      .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 23, style: .continuous))
      .overlay(
        RoundedRectangle(cornerRadius: 23, style: .continuous)
          .strokeBorder(Palette.control, lineWidth: focused ? 1.5 : 0)
      )
      .padding(.horizontal, 12)
    }
    .padding(.top, 8)
    .padding(.bottom, 8)
  }

  // MARK: Actions

  private var ready: Bool {
    !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !answering && model.host.state.isConnected
  }

  private func ask() {
    let question = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !question.isEmpty else { return }
    text = ""
    cleared = false
    let quote = model.sideQuote
    model.sideQuote = nil
    let agent = other ? agentId : nil
    call { try await $0.sideAsk(model.id, question: question, quote: quote, agentId: agent) }
  }

  private func clear() {
    call { try await $0.sideClear(model.id) }
    cleared = true
    Task {
      try? await Task.sleep(for: .seconds(5))
      cleared = false
    }
  }

  /// The answer as a Markdown quote at the end of the composer's draft.
  private func quote(_ answer: String) {
    let quoted = answer.split(separator: "\n", omittingEmptySubsequences: false)
      .map { $0.isEmpty ? ">" : "> \($0)" }.joined(separator: "\n")
    model.draft = model.draft.isEmpty ? quoted + "\n\n" : model.draft + "\n\n" + quoted + "\n\n"
    model.sideChatOpen = false
  }

  private func call(_ action: @escaping (HostClient) async throws -> Void) {
    Task {
      do {
        try await action(model.host.client)
      } catch let failure as HostRequestError where failure.code == "unknown_method" {
      } catch {
        self.error = model.host.words(for: error)
      }
    }
  }

  private func readAgents() async {
    if let shownAgents {
      agents = shownAgents
      return
    }
    guard other else { return }
    agents = (try? await model.host.client.sideAgents(model.id)) ?? []
  }

  /// "Saw the whole conversation · Claude Code's own side question".
  private func sawLine(_ saw: SideChatEntry.Saw, agentId: String) -> String {
    let agent = model.host.agentName(agentId)
    var parts: [String] = []
    if let copy = saw.copy, copy.turns < copy.total {
      parts.append(String(localized: "Saw \(copy.turns) of \(copy.total) turns"))
    } else {
      parts.append(String(localized: "Saw the whole conversation"))
    }
    switch saw.source {
    case "agent": parts.append(String(localized: "\(agent)'s own side question"))
    case "fork": parts.append(String(localized: "a fork of the session"))
    default: parts.append(String(localized: "a copy of the conversation"))
    }
    if saw.compacted > 0 { parts.append(String(localized: "\(saw.compacted) turns compacted")) }
    return parts.joined(separator: " · ")
  }
}
