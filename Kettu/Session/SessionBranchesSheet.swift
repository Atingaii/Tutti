import KettuKit
import SwiftUI

/// The conversation's branches, for an agent that keeps them as a tree; a tap carries on from one.
struct SessionBranchesSheet: View {
  let model: SessionModel
  let onSwitched: (SessionBranchesResult) -> Void

  @Environment(\.putAway) private var putAway
  @State private var result: SessionBranchesResult?
  @State private var loading = true
  @State private var switchingId: String?
  @State private var errorText: String?

  private var isRunning: Bool {
    model.session?.isActivelyRunning == true
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      DrawerHead(
        title: Text("Branches"),
        note: isRunning ? Text("Switch once the turn ends.") : result.map { Text("\($0.branchCount) branches") })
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
          .frame(maxWidth: .infinity, minHeight: 160)
      } else if let result, !result.nodes.isEmpty {
        DrawerCard {
          ForEach(Array(result.nodes.enumerated()), id: \.element.id) { index, node in
            if index > 0 { DrawerLine(inset: 14 + CGFloat(min(node.depth, 4)) * 18) }
            branchRow(node)
          }
        }
        .padding(.bottom, 20)
      } else {
        ContentUnavailableView {
          Label("No branches yet", image: .branch)
        }
        .frame(maxWidth: .infinity, minHeight: 200)
      }
    }
    .drawerHeight(.fit)
    .task { await loadBranches() }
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
        putAway()
      } catch {
        errorText = model.host.words(for: error)
      }
    }
  }
}
