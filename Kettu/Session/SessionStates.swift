import KettuKit
import SwiftUI

// What keeps a session from going on, said in its thread and in place of its composer: its
// worktree being made or prepared, its preparation failed, its folder gone, its worktree and branch
// removed, or its agent signed out on the computer.

/// The worktree's state at the end of the thread, while it is not ready.
struct WorktreeStateCard: View {
  let model: SessionModel
  let worktree: SessionWorktree

  var body: some View {
    switch worktree.state {
    case "creating", "setup": PreparingCard(model: model, creating: worktree.state == "creating")
    case "setup-failed": SetupFailedCard(model: model, failure: worktree.failure)
    case "missing", "removed": MissingNote(branch: worktree.branch, missing: worktree.state == "missing")
    default: EmptyView()
    }
  }

  /// The first message waits for it.
  static func waits(_ worktree: SessionWorktree?) -> Bool {
    ["creating", "setup", "setup-failed"].contains(worktree?.state ?? "")
  }
}

/// Under the first message while it waits for the worktree.
struct WorktreeWaitNote: View {
  var body: some View {
    HStack(spacing: 4) {
      Image(icon: .clock).font(Typography.icon(12)).accessibilityHidden(true)
      Text("Waits for the worktree")
    }
    .threadFont(12.5, relativeTo: .caption)
    .foregroundStyle(Palette.ink3)
    .frame(maxWidth: .infinity, alignment: .trailing)
    .padding(.top, -10)
  }
}

/// The setup command's output, read every 2 s while it runs and is shown.
@Observable
private final class SetupLog {
  var text: String?
  var error: String?

  func follow(_ model: SessionModel, live: Bool) async {
    repeat {
      do {
        text = try await model.host.client.worktreeSetupLog(model.id)
        error = nil
      } catch {
        self.error = error.localizedDescription
      }
      if live { try? await Task.sleep(for: .seconds(2)) }
    } while live && !Task.isCancelled
  }
}

private struct PreparingCard: View {
  let model: SessionModel
  let creating: Bool
  @State private var log = SetupLog()
  @State private var showingOutput = false

  private var since: Date {
    guard let created = model.host.summary(model.id)?.createdAt else { return .now }
    return Date(timeIntervalSince1970: model.host.clock.local(created) / 1000)
  }

  var body: some View {
    WorktreeCard {
      HStack(spacing: 8) {
        ProgressView().controlSize(.small).frame(width: 18)
        Text(creating ? "Creating the worktree…" : "Preparing the worktree…")
        Spacer(minLength: 8)
        TimelineView(.periodic(from: .now, by: 1)) { context in
          Text(verbatim: Elapsed.text(max(0, context.date.timeIntervalSince(since))))
            .threadFont(13, relativeTo: .footnote)
            .monospacedDigit()
            .foregroundStyle(Palette.threadFaint)
        }
      }
      .threadFont(15, .medium, relativeTo: .callout)
      .foregroundStyle(Palette.threadInk)
      if !creating {
        if let last = log.text?.lastLines(1), !last.isEmpty {
          Text(verbatim: last.trimmingCharacters(in: .whitespaces))
            .font(Typography.mono(12.5, relativeTo: .footnote))
            .tracking(-0.25)
            .foregroundStyle(Palette.threadMuted)
            .lineLimit(1)
            .padding(.top, 6)
        }
        Button {
          showingOutput = true
        } label: {
          Label {
            Text("Show output")
          } icon: {
            Image(icon: .list)
          }
        }
        .buttonStyle(KettuButtonStyle(kind: .secondary, size: .small))
        .padding(.top, 11)
      }
    }
    .task(id: creating) {
      if !creating { await log.follow(model, live: true) }
    }
    .sheet(isPresented: $showingOutput) { SetupOutputSheet(model: model, live: true) }
  }
}

/// The white card a worktree's state is drawn on.
private struct WorktreeCard<Content: View>: View {
  @ViewBuilder var content: Content

  var body: some View {
    VStack(alignment: .leading, spacing: 0) { content }
      .padding(.horizontal, 14)
      .padding(.top, 12)
      .padding(.bottom, 13)
      .frame(maxWidth: .infinity, alignment: .leading)
      .raised(.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
      .accessibilityElement(children: .contain)
  }
}

private struct SetupFailedCard: View {
  let model: SessionModel
  let failure: WorktreeFailure?
  @State private var busy: Bool?
  @State private var showingOutput = false

  private var reason: Text? {
    guard let failure else { return nil }
    if failure.stage == "copy" { return Text("Copying the local files failed.") }
    guard let code = failure.exitCode else { return Text("The setup command was stopped before it finished.") }
    return Text("The setup command exited with code \(code).")
  }

  var body: some View {
    WorktreeCard {
      HStack(spacing: 8) {
        Image(icon: .alertCircle).font(Typography.icon(18)).foregroundStyle(Palette.dangerStrong)
          .accessibilityHidden(true)
        Text("Couldn't prepare the worktree")
      }
      .threadFont(15, .medium, relativeTo: .callout)
      .foregroundStyle(Palette.threadInk)
      Text("\(reason ?? Text(verbatim: "")) \(Text("Your first message waits until the worktree is ready."))")
        .threadFont(13.5, relativeTo: .footnote)
        .foregroundStyle(Palette.threadMuted)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.leading, 26)
        .padding(.top, 2)
      if let detail = failure?.message.lastLines(6), !detail.isEmpty {
        Self.log(detail)
          .padding(.horizontal, 11)
          .padding(.vertical, 9)
          .frame(maxWidth: .infinity, alignment: .leading)
          .background(Palette.codeBlock, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
          .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Palette.lineSubtle, lineWidth: 0.5)
          )
          .padding(.top, 10)
      }
      HStack(spacing: 8) {
        Button {
          run(retry: true)
        } label: {
          if busy == true { ProgressView().controlSize(.mini) }
          Label {
            Text("Retry")
          } icon: {
            Image(icon: .refresh)
          }
        }
        .buttonStyle(KettuButtonStyle(kind: .secondary, size: .small))
        Button {
          run(retry: false)
        } label: {
          if busy == false { ProgressView().controlSize(.mini) }
          Text("Skip and continue")
        }
        .buttonStyle(KettuButtonStyle(kind: .secondary, size: .small))
        .layoutPriority(1)
        Spacer(minLength: 0)
        // Where the three don't fit, Show output keeps only its icon so Skip and continue reads whole.
        ViewThatFits(in: .horizontal) {
          outputButton(
            Label {
              Text("Show output")
            } icon: {
              Image(icon: .list)
            })
          outputButton(
            Label {
              Text("Show output")
            } icon: {
              Image(icon: .list)
            }.labelStyle(.iconOnly))
        }
      }
      .disabled(busy != nil || !model.host.state.isConnected)
      .padding(.top, 11)
    }
    .sheet(isPresented: $showingOutput) { SetupOutputSheet(model: model, live: false) }
  }

  private func outputButton(_ label: some View) -> some View {
    Button {
      showingOutput = true
    } label: {
      label
    }
    .buttonStyle(KettuButtonStyle(kind: .ghost, size: .small))
  }

  /// The failure's last lines in mono: the command it ran in ink, what it wrote in red.
  private static func log(_ text: String) -> some View {
    let lines = text.split(separator: "\n", omittingEmptySubsequences: false).enumerated().map { index, line in
      Text(verbatim: (index > 0 ? "\n" : "") + line)
        .foregroundStyle(line.hasPrefix("$ ") ? Palette.threadInk : Palette.dangerStrong)
    }
    let combined = BalancedReduce.reduce(lines) { Text("\($0)\($1)") } ?? Text(verbatim: "")
    return
      combined
      .font(.system(size: 12, design: .monospaced))
      .frame(maxWidth: .infinity, alignment: .leading)
      .textSelection(.enabled)
  }

  private func run(retry: Bool) {
    busy = retry
    Task {
      defer { busy = nil }
      do {
        if retry {
          try await model.host.client.retryWorktreeSetup(model.id)
        } else {
          try await model.host.client.skipWorktreeSetup(model.id)
        }
      } catch {
        model.fail(error)
      }
    }
  }
}

/// The worktree folder went away; the next message makes it again from the branch.
private struct MissingNote: View {
  let branch: String
  let missing: Bool

  var body: some View {
    let name = Text(verbatim: branch).font(Typography.mono(12.5, relativeTo: .footnote)).foregroundStyle(
      Palette.threadText)
    HStack(alignment: .top, spacing: 10) {
      Image(icon: .folderSearch).font(Typography.icon(16)).foregroundStyle(Palette.threadMuted)
        .padding(.top, 1)
        .accessibilityHidden(true)
      Group {
        if missing {
          Text("The worktree folder was deleted outside Tutti. Your next message recreates it from branch \(name).")
        } else {
          Text("The worktree folder was removed. Your next message recreates it from branch \(name).")
        }
      }
      .foregroundStyle(Palette.threadMuted)
      .fixedSize(horizontal: false, vertical: true)
      Spacer(minLength: 0)
    }
    .threadFont(13.5, relativeTo: .footnote)
    .padding(.horizontal, 13)
    .padding(.top, 11)
    .padding(.bottom, 12)
    .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
  }
}

/// The setup command's whole output, mono, with Copy.
private struct SetupOutputSheet: View {
  let model: SessionModel
  let live: Bool
  @State private var log = SetupLog()
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    NavigationStack {
      ScrollView {
        Group {
          if let text = log.text {
            MonoLog(text: text.isEmpty ? String(localized: "No output yet.") : text)
          } else if let error = log.error {
            Text("Couldn't read the output: \(error)").foregroundStyle(Palette.dangerStrong)
          } else {
            ProgressView().frame(maxWidth: .infinity)
          }
        }
        .padding(16)
      }
      // Short output sits at the top; longer output opens and follows at its end.
      .defaultScrollAnchor(.top, for: .alignment)
      .defaultScrollAnchor(.bottom, for: .initialOffset)
      .defaultScrollAnchor(.bottom, for: .sizeChanges)
      .kettuNavigationTitle(Text("Worktree setup output"), ground: Color(.systemBackground))
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .topBarLeading) {
          Button("Copy", image: .copy) { UIPasteboard.general.string = log.text }
            .disabled(log.text?.isEmpty != false)
        }
        ToolbarItem(placement: .topBarTrailing) {
          Button("Done", image: .check) { dismiss() }
        }
      }
    }
    .presentationDetents([.large])
    .task { await log.follow(model, live: live) }
  }
}

/// In place of the composer once the session's worktree and its branch are gone: why it can't go
/// on, and Archive, so it isn't left without a way out. No Fork, as a fork would have no branch to
/// work on either.
struct WorktreeGoneBar: View {
  let model: SessionModel
  let summary: SessionSummary
  @Environment(AppModel.self) private var app
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    NoComposerBar(icon: .branch) {
      Text("This session's worktree and its branch were removed, so it can't continue.")
    } action: {
      if summary.parentId == nil {
        Button("Archive") {
          app.archive(model.host, summary)
          dismiss()
        }
        .buttonStyle(.secondary(.small))
      }
    }
  }
}

/// In place of the composer while the agent is signed out on the computer: where to sign in, with
/// no button, since signing in opens a browser or a terminal there. The host carries on by itself
/// once the agent is signed in, and the card goes.
struct SignInNeededCard: View {
  let model: SessionModel
  let agentId: String

  var body: some View {
    let agent = model.host.harnessName(agentId)
    VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 10) {
        Bubble { AgentMark(agentId, size: 17) }
        Text("Sign in to \(agent) to continue").font(.system(size: 16, weight: .semibold)).foregroundStyle(Palette.ink)
      }
      Text("Your history stays here; the session picks up where it was.")
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
      HStack(alignment: .firstTextBaseline, spacing: 8) {
        HostIcon(model.host.info, size: 14, relativeTo: .subheadline).foregroundStyle(.secondary)
        Text(
          "Sign in on \(Text(model.host.displayName).fontWeight(.semibold)): open Tutti there and go to Settings › Agents › \(agent)."
        )
        .foregroundStyle(Palette.ink)
        .fixedSize(horizontal: false, vertical: true)
      }
      .padding(12)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
    .font(.system(size: 15))
    .padding(16)
    .frame(maxWidth: .infinity, alignment: .leading)
    .kettuGlass(in: RoundedRectangle(cornerRadius: 28, style: .continuous), fallback: .tray)
    .padding(.horizontal, 8)
    .padding(.bottom, 2)
  }
}

/// The thread's last line while the agent is signed out on the computer.
struct SignedOutLine: View {
  let model: SessionModel
  let agentId: String

  var body: some View {
    QuietLine(icon: .logout, text: Text("Signed out on \(model.host.displayName)"))
      .frame(maxWidth: .infinity, alignment: .leading)
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(Text("\(model.host.harnessName(agentId)) is signed out on \(model.host.displayName)."))
  }
}

/// In the composer's place when the session takes no message: an icon, why, and at most one
/// button. Only the box changes; the thread above stays where it is.
struct NoComposerBar<Lead: View, Message: View, Action: View>: View {
  @ViewBuilder let lead: () -> Lead
  @ViewBuilder let message: () -> Message
  @ViewBuilder var action: () -> Action

  var body: some View {
    let inner = RoundedRectangle(cornerRadius: 24, style: .continuous)
    HStack(spacing: 10) {
      lead().frame(width: 20)
      message()
        .font(.system(size: 14))
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
      action()
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 12)
    .frame(minHeight: 52)
    .background(Palette.card, in: inner)
    .overlay(inner.strokeBorder(Palette.line, lineWidth: 0.5))
    .shadow(color: .black.opacity(0.06), radius: 2, y: 1)
    .padding(5)
    .kettuGlass(in: RoundedRectangle(cornerRadius: 30, style: .continuous), fallback: .tray)
    .padding(.horizontal, 8)
    .padding(.bottom, 2)
    .accessibilityElement(children: .contain)
  }
}

extension NoComposerBar where Lead == NoComposerIcon, Action == EmptyView {
  init(icon: ImageResource, @ViewBuilder message: @escaping () -> Message) {
    self.init(lead: { NoComposerIcon(icon: icon) }, message: message, action: { EmptyView() })
  }
}

extension NoComposerBar where Lead == NoComposerIcon {
  init(
    icon: ImageResource, @ViewBuilder message: @escaping () -> Message, @ViewBuilder action: @escaping () -> Action
  ) {
    self.init(lead: { NoComposerIcon(icon: icon) }, message: message, action: action)
  }
}

struct NoComposerIcon: View {
  let icon: ImageResource

  var body: some View {
    Image(icon: icon).font(Typography.icon(17)).foregroundStyle(Palette.ink3).accessibilityHidden(true)
  }
}

/// In the composer's place while a program outside Kettu, such as a terminal, has the session open.
struct HeldOutsideBar: View {
  var body: some View {
    NoComposerBar(icon: .terminal) {
      Text(
        "This session is open in a terminal. Exit it there with \(Text(verbatim: "/exit").font(.system(size: 13.5, design: .monospaced)).foregroundStyle(Palette.ink)), and its conversation shows up here."
      )
    }
  }
}

/// In the composer's place while the computer is away, with an optional Continue on another computer button.
struct AwayBar: View {
  let host: HostModel
  let since: Date?
  var continueOnAnother: (() -> Void)? = nil

  var body: some View {
    VStack(spacing: 8) {
      NoComposerBar(icon: .wifiOff) {
        if let since {
          Text(
            "\(Text(verbatim: host.displayName).fontWeight(.medium).foregroundStyle(Palette.ink)) is not connected: offline since \(OfflineCapsule.time(since)). You can send messages again once it is back."
          )
        } else {
          Text(
            "\(Text(verbatim: host.displayName).fontWeight(.medium).foregroundStyle(Palette.ink)) is not connected. You can send messages again once it is back."
          )
        }
      }
      if let continueOnAnother {
        Button(action: continueOnAnother) {
          Label {
            Text("Continue on another computer…")
          } icon: {
            Image(icon: .swap)
          }
        }
        .buttonStyle(.secondary(.regular))
        .padding(.bottom, 4)
      }
    }
  }
}
