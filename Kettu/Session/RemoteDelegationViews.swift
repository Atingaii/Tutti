import KettuKit
import SwiftUI

/// Renders a cross-host `remote_delegation` thread entry for either `.started` or `.report` phase.
struct RemoteDelegationEntryView: View {
  let entry: RemoteDelegationEntry
  let model: SessionModel

  var body: some View {
    switch entry.phase {
    case .started:
      RemoteDelegationStartedRow(entry: entry, model: model)
    case .report, .other:
      RemoteDelegationReportCard(entry: entry, model: model)
    }
  }
}

/// Resolves the target paired host and live session summary for a `RemoteDelegationEntry`.
@MainActor
private struct RemoteDelegationTarget {
  let host: HostModel?
  let summary: SessionSummary?
  let displayHostName: String
  let displayTitle: String
  let platform: String?

  init(entry: RemoteDelegationEntry, model: SessionModel, app: AppModel) {
    let resolvedHost: HostModel?
    if let targetHostId = entry.targetHostId {
      resolvedHost = targetHostId == model.host.id ? model.host : app.host(targetHostId)
    } else {
      resolvedHost = model.host
    }
    host = resolvedHost
    summary = resolvedHost?.summary(entry.targetSessionId)
    let liveHostName = resolvedHost?.displayName.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    displayHostName = !entry.targetHostName.isEmpty ? entry.targetHostName : liveHostName
    let liveTitle = summary?.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let fallbackTitle = entry.targetTitle.trimmingCharacters(in: .whitespacesAndNewlines)
    displayTitle = !liveTitle.isEmpty ? liveTitle : (!fallbackTitle.isEmpty ? fallbackTitle : entry.targetAgentName)
    platform = resolvedHost?.info.system ?? entry.targetHostPlatform
  }
}

/// Compact tappable link row rendered when a cross-host delegation starts (`phase == .started`).
private struct RemoteDelegationStartedRow: View {
  let entry: RemoteDelegationEntry
  let model: SessionModel
  @Environment(AppModel.self) private var app

  private var settledReport: RemoteDelegationEntry? {
    for candidate in model.entries.reversed() {
      if case .remoteDelegation(let other) = candidate,
        other.phase == .report,
        other.delegationId == entry.delegationId
      {
        return other
      }
    }
    return nil
  }

  private enum BadgeState {
    case needsApproval
    case running
    case done
    case stopped
    case failed
    case offline
  }

  private func badgeState(for target: RemoteDelegationTarget) -> BadgeState? {
    if let report = settledReport {
      switch report.outcome {
      case .completed, .other, nil: return .done
      case .stopped: return .stopped
      case .failed: return .failed
      }
    }
    if let host = target.host, !host.state.isConnected {
      return .offline
    }
    if let summary = target.summary {
      if summary.needsAnswer { return .needsApproval }
      if summary.status.isRunning || summary.status == .starting { return .running }
      if summary.status == .failed || summary.status == .authRequired { return .failed }
      if summary.status == .closed { return .stopped }
      if summary.status == .ready { return .done }
    }
    return nil
  }

  var body: some View {
    let target = RemoteDelegationTarget(entry: entry, model: model, app: app)
    let status = badgeState(for: target)
    let canOpen = target.host != nil
    let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)

    Button {
      guard let targetHost = target.host else { return }
      app.open(.session(SessionRef(hostId: targetHost.id, sessionId: entry.targetSessionId)))
    } label: {
      HStack(spacing: 9) {
        AgentMark(entry.targetAgentId, size: 17)
        VStack(alignment: .leading, spacing: 2) {
          HStack(spacing: 5) {
            Text("Delegated to \(target.displayHostName)")
              .threadFont(12.5, .medium, relativeTo: .caption)
              .foregroundStyle(Palette.ink2)
              .lineLimit(1)
            HostPlatformIcon(platform: target.platform, size: 11)
              .foregroundStyle(Palette.ink3)
            if let project = entry.targetProjectName, !project.isEmpty {
              Text(verbatim: "·")
                .foregroundStyle(Palette.ink3)
              Text(verbatim: project)
                .threadFont(12, relativeTo: .caption)
                .foregroundStyle(Palette.ink3)
                .lineLimit(1)
            }
          }
          Text(verbatim: target.displayTitle)
            .threadFont(14, .medium, relativeTo: .subheadline)
            .foregroundStyle(Palette.ink)
            .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)

        if let status {
          statusBadge(status)
        }

        if canOpen {
          Image(icon: .external)
            .font(Typography.icon(13))
            .foregroundStyle(Palette.ink3)
            .accessibilityHidden(true)
        }
      }
      .padding(.horizontal, 12)
      .padding(.vertical, 9)
      .background(Palette.subtle, in: shape)
      .overlay(shape.strokeBorder(Palette.lineSubtle, lineWidth: 0.5))
      .contentShape(shape)
    }
    .buttonStyle(.plain)
    .disabled(!canOpen)
    .accessibilityLabel(Text("Open \(target.displayTitle) on \(target.displayHostName)"))
  }

  @ViewBuilder
  private func statusBadge(_ status: BadgeState) -> some View {
    switch status {
    case .needsApproval:
      HStack(spacing: 4) {
        Circle().fill(Palette.attDot).frame(width: 6, height: 6)
        Text("Needs you")
      }
      .font(Typography.scaled(11.5, .medium, relativeTo: .caption2))
      .foregroundStyle(Palette.att)
      .padding(.horizontal, 7)
      .padding(.vertical, 3)
      .background(Palette.attTint, in: Capsule())
    case .running:
      HStack(spacing: 4) {
        DotMatrix(phase: .chase, size: 9)
        Text("Running")
      }
      .font(Typography.scaled(11.5, .medium, relativeTo: .caption2))
      .foregroundStyle(Palette.primaryInk)
      .padding(.horizontal, 7)
      .padding(.vertical, 3)
      .background(Palette.primaryBg, in: Capsule())
    case .done:
      HStack(spacing: 3) {
        Image(icon: .checkCircle).font(Typography.icon(11))
        Text("Done")
      }
      .font(Typography.scaled(11.5, .medium, relativeTo: .caption2))
      .foregroundStyle(Palette.ok)
      .fixedSize()
    case .stopped:
      HStack(spacing: 3) {
        Image(icon: .stopCircle).font(Typography.icon(11))
        Text("Stopped")
      }
      .font(Typography.scaled(11.5, .medium, relativeTo: .caption2))
      .foregroundStyle(Palette.ink3)
      .fixedSize()
    case .failed:
      HStack(spacing: 3) {
        Image(icon: .alertCircle).font(Typography.icon(11))
        Text("Failed")
      }
      .font(Typography.scaled(11.5, .medium, relativeTo: .caption2))
      .foregroundStyle(Palette.dangerStrong)
      .fixedSize()
    case .offline:
      Text("Offline")
        .font(Typography.scaled(11.5, .medium, relativeTo: .caption2))
        .foregroundStyle(Palette.ink3)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(Palette.card, in: Capsule())
    }
  }
}

/// Outcome card rendered when a delegated remote run finishes, stops, or fails (`phase == .report`).
private struct RemoteDelegationReportCard: View {
  let entry: RemoteDelegationEntry
  let model: SessionModel
  @Environment(\.openInPlace) private var openInPlace
  @Environment(AppModel.self) private var app
  @State private var expanded = false

  private var outcomeIcon: (icon: ImageResource, color: Color) {
    switch entry.outcome {
    case .completed, .other, nil: (.checkCircle, Palette.ok)
    case .stopped: (.stopCircle, Palette.ink3)
    case .failed: (.alertCircle, Palette.dangerStrong)
    }
  }

  private func headline(hostName: String) -> String {
    let agent = entry.targetAgentName.isEmpty ? entry.targetAgentId : entry.targetAgentName
    switch entry.outcome {
    case .completed, .other, nil:
      return String(localized: "\(agent) on \(hostName) finished")
    case .stopped:
      return String(localized: "\(agent) on \(hostName) was stopped")
    case .failed:
      return String(localized: "\(agent) on \(hostName) failed")
    }
  }

  private var formattedTime: String? {
    guard entry.at > 0 else { return nil }
    let date = Date(timeIntervalSince1970: entry.at / 1000)
    return date.formatted(date: .omitted, time: .shortened)
  }

  private var summaryText: String? {
    let trimmed = entry.summary?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    return trimmed.isEmpty ? nil : trimmed
  }

  private var errorText: String? {
    let trimmed = entry.error?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    return trimmed.isEmpty ? nil : trimmed
  }

  private var summaryMayTruncate: Bool {
    guard let summaryText else { return false }
    return summaryText.count > 160 || summaryText.components(separatedBy: .newlines).count > 3
  }

  var body: some View {
    let target = RemoteDelegationTarget(entry: entry, model: model, app: app)
    let canOpen = target.host != nil
    let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)

    VStack(alignment: .leading, spacing: 8) {
      HStack(alignment: .center, spacing: 7) {
        Image(icon: outcomeIcon.icon)
          .font(Typography.icon(15))
          .foregroundStyle(outcomeIcon.color)
          .accessibilityHidden(true)
        AgentMark(entry.targetAgentId, size: 15)
        Text(verbatim: headline(hostName: target.displayHostName))
          .threadFont(14, .semibold, relativeTo: .subheadline)
          .foregroundStyle(Palette.ink)
          .lineLimit(2)
          .frame(maxWidth: .infinity, alignment: .leading)
        if let formattedTime {
          Text(verbatim: formattedTime)
            .threadFont(12, relativeTo: .caption)
            .foregroundStyle(Palette.ink3)
            .monospacedDigit()
            .fixedSize()
        }
      }

      HStack(spacing: 6) {
        HostPlatformIcon(platform: target.platform, size: 11)
          .foregroundStyle(Palette.ink3)
        if let project = entry.targetProjectName, !project.isEmpty {
          Text(verbatim: project)
            .threadFont(12.5, relativeTo: .caption)
            .foregroundStyle(Palette.ink3)
            .lineLimit(1)
          Text(verbatim: "·")
            .foregroundStyle(Palette.ink3)
        }
        Button {
          guard let targetHost = target.host else { return }
          app.open(.session(SessionRef(hostId: targetHost.id, sessionId: entry.targetSessionId)))
        } label: {
          HStack(spacing: 4) {
            Text(verbatim: target.displayTitle)
              .threadFont(13, .medium, relativeTo: .footnote)
              .foregroundStyle(canOpen ? Palette.primaryInk : Palette.ink2)
              .lineLimit(1)
            if canOpen {
              Image(icon: .external)
                .font(Typography.icon(11))
                .foregroundStyle(Palette.primaryInk)
                .accessibilityHidden(true)
            }
          }
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!canOpen)
      }

      if let errorText {
        Text(verbatim: errorText)
          .threadFont(13, relativeTo: .footnote)
          .foregroundStyle(Palette.dangerStrong)
          .fixedSize(horizontal: false, vertical: true)
      }

      if let summaryText {
        Button {
          guard summaryMayTruncate else { return }
          openInPlace { expanded.toggle() }
        } label: {
          VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: summaryText)
              .threadFont(13.5, relativeTo: .footnote)
              .foregroundStyle(Palette.ink2)
              .lineLimit(expanded ? nil : 3)
              .multilineTextAlignment(.leading)
              .fixedSize(horizontal: false, vertical: true)
            if summaryMayTruncate {
              Text(expanded ? "Show less" : "Show more")
                .threadFont(12, .medium, relativeTo: .caption)
                .foregroundStyle(Palette.primaryInk)
            }
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!summaryMayTruncate)
      }
    }
    .padding(12)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(Palette.subtle, in: shape)
    .overlay(shape.strokeBorder(Palette.lineSubtle, lineWidth: 0.5))
    .accessibilityElement(children: .contain)
  }
}
