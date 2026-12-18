import KettuKit
import SwiftUI

/// Native branches sheet for sessions whose agent supports native tree branching such as Pi
/// (`g3-session/branches.html` and `branches-run.html`).
struct SessionBranchesSheet: View {
  let model: SessionModel
  let onSwitched: (SessionBranchesResult) -> Void

  @Environment(\.dismiss) private var dismiss
  @State private var result: SessionBranchesResult?
  @State private var loading = true
  @State private var switchingId: String?
  @State private var errorText: String?

  private var isRunning: Bool {
    model.session?.isActivelyRunning == true
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      header
      if isRunning {
        runningBanner
          .padding(.horizontal, 16)
          .padding(.bottom, 12)
      }
      if let errorText {
        HStack(spacing: 8) {
          Image(icon: .alert).font(Typography.icon(15)).foregroundStyle(Palette.dangerStrong)
          Text(verbatim: errorText)
            .font(Typography.scaled(13.5, relativeTo: .footnote))
            .foregroundStyle(Palette.dangerStrong)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 10)
      }

      if loading && result == nil {
        ProgressView()
          .frame(maxWidth: .infinity, maxHeight: .infinity)
      } else if let result, !result.nodes.isEmpty {
        ScrollView {
          VStack(alignment: .leading, spacing: 0) {
            VStack(spacing: 0) {
              ForEach(Array(result.nodes.enumerated()), id: \.element.id) { index, node in
                if index > 0 {
                  Rectangle()
                    .fill(Palette.line)
                    .frame(height: 0.5)
                    .padding(.leading, 14 + CGFloat(min(node.depth, 4)) * 18)
                }
                branchRow(node)
              }
            }
            .background(Palette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Palette.line, lineWidth: 0.5))
            .padding(.horizontal, 16)

            Text(
              isRunning
                ? "Stop the turn, or wait for it to end, to switch."
                : "Tap a branch to carry on from it."
            )
            .font(Typography.scaled(12.5, relativeTo: .caption))
            .foregroundStyle(Palette.ink3)
            .padding(.horizontal, 22)
            .padding(.top, 10)
            .padding(.bottom, 20)
          }
        }
      } else {
        ContentUnavailableView {
          Label("No branches yet", image: .branch)
        } description: {
          Text("This session has a single conversation path so far.")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
      }
    }
    .background(Palette.app)
    .presentationDetents([.medium, .large])
    .presentationDragIndicator(.visible)
    .task { await loadBranches() }
  }

  private var header: some View {
    HStack(spacing: 10) {
      Image(icon: .branch)
        .font(Typography.icon(20))
        .foregroundStyle(Palette.ink2)
      VStack(alignment: .leading, spacing: 1) {
        Text("Branches")
          .font(Typography.navTitle)
          .foregroundStyle(Palette.ink)
        if let result {
          Text(
            result.branchCount == 1
              ? String(localized: "1 branch in this session")
              : String(localized: "\(result.branchCount) branches in this session")
          )
          .font(Typography.facts)
          .foregroundStyle(Palette.ink3)
        }
      }
      Spacer(minLength: 0)
      SheetCloseButton()
    }
    .padding(.leading, 20)
    .padding(.trailing, 16)
    .padding(.top, 18)
    .padding(.bottom, 12)
  }

  private var runningBanner: some View {
    HStack(spacing: 8) {
      Image(icon: .lock)
        .font(Typography.icon(15))
        .foregroundStyle(Palette.ink2)
      Text("Switching branches is disabled while the agent is running.")
        .font(Typography.scaled(13.5, relativeTo: .footnote))
        .foregroundStyle(Palette.ink2)
        .fixedSize(horizontal: false, vertical: true)
      Spacer(minLength: 0)
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 10)
    .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
  }

  private func branchRow(_ node: SessionBranchNode) -> some View {
    let canSwitch = !isRunning && !node.isCurrent && switchingId == nil && model.host.state.isConnected
    let indent = CGFloat(min(node.depth, 4)) * 18
    let dimmed = isRunning && !node.onActivePath && !node.isCurrent
    return Button {
      switchTo(node)
    } label: {
      HStack(alignment: .top, spacing: 10) {
        if node.depth > 0 {
          Image(icon: .chevronRight)
            .font(Typography.icon(11))
            .foregroundStyle(Palette.lineStrong)
            .padding(.top, 5)
            .padding(.leading, max(0, indent - 14))
        }
        Circle()
          .fill(node.isCurrent ? Palette.ok : node.onActivePath ? Palette.control : Palette.lineStrong)
          .frame(width: 8, height: 8)
          .padding(.top, 6)

        VStack(alignment: .leading, spacing: 3) {
          HStack(spacing: 6) {
            if let label = node.label, !label.isEmpty {
              Text(verbatim: label)
                .font(Typography.scaled(11.5, .medium, relativeTo: .caption2))
                .foregroundStyle(Palette.ink2)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Palette.subtle, in: Capsule())
                .fixedSize()
            }
            Text(verbatim: displayPreview(for: node))
              .font(Typography.scaled(14.5, node.isCurrent ? .semibold : .medium, relativeTo: .callout))
              .foregroundStyle(Palette.ink)
              .lineLimit(2)
              .multilineTextAlignment(.leading)
              .frame(maxWidth: .infinity, alignment: .leading)

            if node.isCurrent {
              HStack(spacing: 3) {
                Image(icon: .check).font(Typography.icon(10, .bold))
                Text("Current")
              }
              .font(Typography.scaled(11.5, .semibold, relativeTo: .caption2))
              .foregroundStyle(Palette.ok)
              .padding(.horizontal, 7)
              .padding(.vertical, 3)
              .background(Palette.ok.opacity(0.14), in: Capsule())
              .fixedSize()
            } else if switchingId == node.id {
              ProgressView().controlSize(.mini)
            }
          }

          HStack(spacing: 5) {
            Text(verbatim: turnLabel(for: node))
            if let ts = node.timestamp {
              Text(verbatim: "·")
              Text(verbatim: formatTime(ts))
            }
          }
          .font(Typography.scaled(12.5, relativeTo: .caption).monospacedDigit())
          .foregroundStyle(Palette.ink3)
        }
      }
      .padding(.horizontal, 14)
      .padding(.vertical, 11)
      .opacity(dimmed ? 0.45 : 1)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .disabled(!canSwitch)
  }

  private func displayPreview(for node: SessionBranchNode) -> String {
    let trimmed = node.preview.trimmingCharacters(in: .whitespacesAndNewlines)
    if !trimmed.isEmpty { return trimmed }
    switch node.previewRole {
    case "assistant": return String(localized: "Assistant reply")
    case "summary": return String(localized: "Compacted summary")
    case "system": return String(localized: "System branch")
    default: return String(localized: "Branch point")
    }
  }

  private func turnLabel(for node: SessionBranchNode) -> String {
    if !node.isLeaf && node.turnCount == 0 {
      return String(localized: "Branch point")
    }
    if node.turnCount == 1 { return String(localized: "1 turn") }
    if node.turnCount > 1 { return String(localized: "\(node.turnCount) turns") }
    return String(localized: "Branch point")
  }

  private func formatTime(_ ms: Double) -> String {
    let date = Date(timeIntervalSince1970: ms / 1000)
    return Calendar.current.isDateInToday(date)
      ? date.formatted(date: .omitted, time: .shortened)
      : date.formatted(.dateTime.month(.abbreviated).day().hour().minute())
  }

  private func loadBranches() async {
    loading = true
    errorText = nil
    defer { loading = false }
    do {
      result = try await model.host.client.branches(model.id)
    } catch {
      errorText = model.host.words(for: error)
    }
  }

  private func switchTo(_ node: SessionBranchNode) {
    switchingId = node.id
    errorText = nil
    Task {
      defer { switchingId = nil }
      do {
        let updated = try await model.host.client.switchBranch(model.id, branchId: node.id)
        result = updated
        onSwitched(updated)
        dismiss()
      } catch {
        errorText = model.host.words(for: error)
      }
    }
  }
}
