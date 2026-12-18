import KettuKit
import SwiftUI
import UIKit

/// Top banner in the Computers tab when one or more paired computers have updates or an active
/// multi-host update batch is under way.
struct FleetUpdateBanner: View {
  let summary: FleetUpdateSummary
  let onOpen: () -> Void
  let onUpdateAll: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 11) {
        if summary.overallPhase == .running || summary.overallPhase == .checking {
          DotMatrix(phase: summary.overallPhase == .checking ? .think : .chase, size: 22)
        } else {
          FoxMark(size: 32, relativeTo: .body)
        }
        VStack(alignment: .leading, spacing: 2) {
          titleText
            .font(Typography.scaled(15, .semibold, relativeTo: .callout))
            .foregroundStyle(Palette.ink)
            .lineLimit(1)
          subtitleText
            .font(Typography.facts)
            .foregroundStyle(Palette.ink3)
            .lineLimit(2)
        }
        Spacer(minLength: 4)
      }

      if summary.overallPhase == .running || summary.overallPhase == .attention {
        ProgressView(value: max(0.05, summary.progress), total: 1.0)
          .tint(summary.overallPhase == .attention ? Palette.attDot : Palette.primaryInk)
      }

      HStack(spacing: 8) {
        Button("Review", action: onOpen)
          .buttonStyle(.secondary(fill: true))
        if summary.overallPhase == .available && summary.triggerableCount > 0 {
          Button("Update all (\(summary.triggerableCount))", action: onUpdateAll)
            .buttonStyle(.primary(fill: true))
        }
      }
    }
    .padding(.vertical, 4)
  }

  private var titleText: Text {
    let version = summary.highestTargetVersion ?? ""
    switch summary.overallPhase {
    case .checking:
      return Text("Checking computers for updates…")
    case .available:
      return Text("^[\(summary.triggerableCount) computer](inflect: true) can update to \(version)")
    case .running:
      return Text("Updating computers · \(summary.updatedCount)/\(summary.primaryHosts.count)")
    case .attention:
      let count = summary.attentionCount + summary.failedCount
      return Text("^[\(count) computer](inflect: true) needs attention")
    case .done:
      return Text("^[\(summary.updatedCount) computer](inflect: true) updated to \(version)")
    case .idle:
      return Text("All computers are up to date")
    }
  }

  private var subtitleText: Text {
    switch summary.overallPhase {
    case .checking:
      return Text("Checking online computers in parallel.")
    case .available:
      return Text("Busy computers finish running turns first by default.")
    case .running:
      return Text("Downloads and restarts run in parallel across online computers.")
    case .attention:
      return Text("Other computers continue updating normally.")
    case .done:
      return Text("Sessions come back automatically after restarting.")
    case .idle:
      return Text("Nothing pending.")
    }
  }
}

/// Interactive bottom sheet orchestrating updates across all paired computers from iOS, plus an
/// explicit local-device row for TestFlight / App Store updates.
struct FleetUpdateSheet: View {
  @Environment(AppModel.self) private var app
  @Environment(\.dismiss) private var dismiss
  @Environment(\.openURL) private var openURL
  @State private var showSkipped = false
  @State private var copiedHostId: String?

  private var fleet: FleetUpdateModel { app.fleetUpdates }
  private var currentDeviceId: String? { app.deviceId }
  private var appVersion: String {
    Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
  }

  var body: some View {
    TimelineView(.periodic(from: .now, by: 5)) { context in
      let summary = fleet.summary(for: app.hosts, now: context.date)
      NavigationStack {
        Form {
          if summary.overallPhase == .available && !summary.primaryHosts.isEmpty {
            Section {
              Segmented(
                selection: Binding(
                  get: { fleet.strategy },
                  set: { fleet.strategy = $0 }
                ),
                options: FleetUpdateStrategy.allCases,
                large: true
              ) { option in
                switch option {
                case .whenIdle: Text("When idle")
                case .now: Text("Restart now")
                case .downloadOnly: Text("Download only")
                }
              }
            } header: {
              Text("When a computer has running sessions")
            } footer: {
              FormFootnoteMark {
                Text("Computers with unsaved files are never restarted automatically.")
              }
            }
          }

          if !summary.primaryHosts.isEmpty {
            Section {
              ForEach(summary.primaryHosts) { item in
                if let host = app.hosts.first(where: { $0.id == item.id }) {
                  hostRow(item: item, host: host)
                }
              }
            } header: {
              HStack {
                Text("Computers · \(summary.updatedCount)/\(summary.primaryHosts.count)")
                Spacer()
                if let version = summary.highestTargetVersion {
                  Text(verbatim: version).font(Typography.code)
                }
              }
            }
          }

          // Honest local-device status row: iOS updates go through TestFlight / App Store.
          Section {
            HStack(spacing: 11) {
              MarkTile(size: .regular) { Image(icon: .phone).font(Typography.icon(18)) }
              VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                  Text(verbatim: UIDevice.current.model).fontWeight(.medium)
                  Pill("This device", tone: .neutral)
                }
                Text("iOS \(appVersion) · Updated via TestFlight or App Store")
                  .font(Typography.facts)
                  .foregroundStyle(Palette.ink3)
              }
              Spacer(minLength: 4)
              if let url = URL(string: "itms-beta://") {
                Button("TestFlight") { openURL(url) }
                  .buttonStyle(.secondary(.small))
              }
            }
            .padding(.vertical, 2)
          } header: {
            Text("This device")
          }

          if !summary.skippedHosts.isEmpty {
            Section {
              DisclosureGroup(
                "Not included (\(summary.skippedHosts.count))",
                isExpanded: $showSkipped
              ) {
                ForEach(summary.skippedHosts) { item in
                  skippedRow(item)
                }
              }
            }
          }
        }
        .formPage(Text("Update all clients"), density: .compact)
        .toolbar {
          ToolbarItem(placement: .topBarLeading) {
            Button("Close") { dismiss() }
          }
          ToolbarItem(placement: .topBarTrailing) {
            if fleet.checkingAll {
              DotMatrix(phase: .think, size: 15, tint: Palette.ink3)
            } else {
              Button {
                Task { await fleet.checkAll(hosts: app.hosts) }
              } label: {
                Image(icon: .refresh)
              }
              .accessibilityLabel("Check all updates")
            }
          }
        }
        .safeAreaInset(edge: .bottom) {
          bottomActionBar(summary: summary)
        }
        .ignoresSafeArea(.keyboard, edges: .bottom)
      }
    }
    .task {
      fleet.bind(hosts: app.hosts)
    }
  }

  @ViewBuilder
  private func hostRow(item: FleetHostSnapshot, host: HostModel) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 11) {
        MarkTile(size: .regular) { HostIcon(host.info, size: 18) }
        VStack(alignment: .leading, spacing: 2) {
          Text(verbatim: item.name)
            .fontWeight(.medium)
            .foregroundStyle(Palette.ink)
            .lineLimit(1)
          versionSubtitle(item)
            .font(Typography.code)
            .foregroundStyle(Palette.ink3)
            .lineLimit(1)
        }
        Spacer(minLength: 4)
        trailingStatus(item: item, host: host)
      }

      inlineDetail(item: item, host: host)
    }
    .padding(.vertical, 3)
  }

  private func versionSubtitle(_ item: FleetHostSnapshot) -> Text {
    if item.phase == .updated { return Text("\(item.currentVersion) · Reconnected") }
    if let target = item.targetVersion, target != item.currentVersion {
      return Text(verbatim: "\(item.currentVersion) → \(target)")
    }
    return Text(verbatim: item.currentVersion)
  }

  @ViewBuilder
  private func trailingStatus(item: FleetHostSnapshot, host: HostModel) -> some View {
    switch item.phase {
    case .available:
      if item.busySessions > 0 {
        Pill(Text("^[\(item.busySessions) running](inflect: true)"), tone: .warn)
      } else {
        Button("Update") { Task { await fleet.updateOne(host: host) } }
          .buttonStyle(.secondary(.small))
      }
    case .downloading(let pct):
      HStack(spacing: 6) {
        DotMatrix(phase: .chase, size: 13)
        Text(verbatim: "\(pct)%").font(Typography.code).foregroundStyle(Palette.ink2)
      }
    case .ready:
      Button("Restart") { Task { await fleet.restartNow(host: host) } }
        .buttonStyle(.secondary(.small))
    case .waitingForIdle:
      HStack(spacing: 6) {
        DotMatrix(phase: .think, size: 13, tint: Palette.ink3)
        Text("Waiting").font(Typography.facts).foregroundStyle(Palette.warning)
      }
    case .awaitingHostConfirmation:
      HStack(spacing: 6) {
        DotMatrix(phase: .chase, size: 13)
        Pill("Confirm on host", tone: .fox)
      }
    case .awaitingConfirmation:
      if item.unsavedFiles > 0 {
        Pill("Unsaved files", tone: .bad)
      } else {
        Pill("Confirm", tone: .fox)
      }
    case .restarting:
      HStack(spacing: 6) {
        DotMatrix(phase: .chase, size: 13)
        Text("Restarting…").font(Typography.facts).foregroundStyle(Palette.ink2)
      }
    case .updated:
      HStack(spacing: 4) {
        Image(icon: .checkCircle).font(Typography.icon(14)).foregroundStyle(Palette.success)
        Text("Updated").font(Typography.facts).fontWeight(.medium).foregroundStyle(Palette.success)
      }
    case .failed:
      Button("Retry") { Task { await fleet.updateOne(host: host, joinBatch: true) } }
        .buttonStyle(.primary(.small))
    case .checking:
      DotMatrix(phase: .think, size: 13, tint: Palette.ink3)
    default:
      EmptyView()
    }
  }

  @ViewBuilder
  private func inlineDetail(item: FleetHostSnapshot, host: HostModel) -> some View {
    switch item.phase {
    case .downloading(let pct):
      ProgressView(value: Double(pct), total: 100)
    case .waitingForIdle:
      Banner(tone: .warn, icon: .clock) {
        HStack {
          Text("Restarts automatically after ^[\(max(item.busySessions, 1)) session](inflect: true) finish.")
            .font(Typography.facts)
          Spacer(minLength: 6)
          Button("Now") { Task { await fleet.restartNow(host: host) } }
            .buttonStyle(.secondary(.small))
        }
      }
    case .awaitingHostConfirmation:
      Banner(tone: .fox, icon: .shield) {
        let isWin = item.hostConfirmation?.kind == .windowsSystem || item.hostConfirmation?.platform == "win32"
        Text(
          isWin
            ? "Approve the Windows UAC / SmartScreen prompt on \(item.name) to finish installing."
            : "Approve the system authorization prompt on \(item.name) to continue."
        )
        .font(Typography.facts)
      }
    case .awaitingConfirmation:
      if let conf = item.confirmation {
        let canAnswer = conf.canAnswer(deviceId: currentDeviceId)
        if item.unsavedFiles > 0 {
          Banner(tone: .bad, icon: .alert) {
            VStack(alignment: .leading, spacing: 8) {
              Text(
                "\(item.name) has ^[\(item.unsavedFiles) unsaved file](inflect: true). Save on the computer first, skip it, or restart without saving."
              )
              .font(Typography.facts)
              if canAnswer {
                HStack(spacing: 8) {
                  Button("Skip") { Task { await fleet.skip(host: host) } }
                    .buttonStyle(.secondary(.small))
                  if conf.allowsNow {
                    Button("Restart without saving") {
                      Task { await fleet.confirm(host: host, requestId: conf.requestId, action: .now) }
                    }
                    .buttonStyle(.danger(.small))
                  }
                }
              }
            }
          }
        } else if canAnswer {
          Banner(tone: .warn, icon: .alert) {
            VStack(alignment: .leading, spacing: 8) {
              Text("Work is still running on \(item.name). Choose when to restart.")
                .font(Typography.facts)
              HStack(spacing: 8) {
                if conf.allowsWhenIdle {
                  Button("When idle") {
                    Task { await fleet.confirm(host: host, requestId: conf.requestId, action: .whenIdle) }
                  }
                  .buttonStyle(.primary(.small))
                }
                if conf.allowsNow {
                  Button("Now") {
                    Task { await fleet.confirm(host: host, requestId: conf.requestId, action: .now) }
                  }
                  .buttonStyle(.secondary(.small))
                }
                Button("Skip") { Task { await fleet.skip(host: host) } }
                  .buttonStyle(.ghost(.small))
              }
            }
          }
        } else {
          Banner(tone: .neutral, icon: .info) {
            Text("Waiting for confirmation on \(conf.initiator.deviceName ?? item.name).")
              .font(Typography.facts)
          }
        }
      }
    case .restarting where item.restartTimedOut:
      Banner(tone: .warn, icon: .clock) {
        HStack {
          Text("Taking longer than usual. Check \(item.name) for a system prompt.")
            .font(Typography.facts)
          Spacer(minLength: 6)
          Button("Reconnect") { host.retry() }
            .buttonStyle(.secondary(.small))
        }
      }
    case .failed:
      Banner(tone: .bad, icon: .alertCircle) {
        if let err = item.error, !err.isEmpty {
          Text(verbatim: err).font(Typography.facts)
        } else {
          Text("Update failed. Other computers continue normally.").font(Typography.facts)
        }
      }
    default:
      EmptyView()
    }
  }

  private func skippedRow(_ item: FleetHostSnapshot) -> some View {
    HStack(spacing: 10) {
      VStack(alignment: .leading, spacing: 2) {
        Text(verbatim: item.name).fontWeight(.medium).foregroundStyle(Palette.ink2)
        Text(skippedReasonKey(item.skipReason))
          .font(Typography.facts)
          .foregroundStyle(Palette.ink3)
      }
      Spacer(minLength: 6)
      if let cmd = item.manualCommand {
        Button {
          UIPasteboard.general.string = cmd
          copiedHostId = item.id
        } label: {
          HStack(spacing: 4) {
            Image(icon: copiedHostId == item.id ? .check : .copy).font(Typography.icon(12))
            if copiedHostId == item.id {
              Text("Copied").font(Typography.facts)
            } else {
              Text(verbatim: cmd).font(Typography.code)
            }
          }
        }
        .buttonStyle(.secondary(.small))
      } else {
        Text(verbatim: item.currentVersion).font(Typography.code).foregroundStyle(Palette.ink3)
      }
    }
  }

  private func skippedReasonKey(_ reason: FleetHostSkipReason?) -> LocalizedStringKey {
    switch reason {
    case .offline: "Offline"
    case .upToDate: "Up to date"
    case .development: "Development build"
    case .packageManager: "Managed by package manager"
    case .linkOnly: "Manual DMG download required"
    case .manualDaemon: "Legacy daemon · run kettu update"
    case nil: "Up to date"
    }
  }

  @ViewBuilder
  private func bottomActionBar(summary: FleetUpdateSummary) -> some View {
    VStack(spacing: 8) {
      switch summary.overallPhase {
      case .available where summary.triggerableCount > 0:
        Button {
          Task { await fleet.startUpdateAll(hosts: app.hosts) }
        } label: {
          Text("Update all computers (\(summary.triggerableCount))").frame(maxWidth: .infinity)
        }
        .buttonStyle(.primary(.large, fill: true))
      case .attention where summary.failedCount > 0:
        Button {
          Task { await fleet.retryFailed(hosts: app.hosts) }
        } label: {
          Text("Retry failed (\(summary.failedCount))").frame(maxWidth: .infinity)
        }
        .buttonStyle(.primary(.large, fill: true))
      case .running:
        Button {
          dismiss()
        } label: {
          Text("Continue in background").frame(maxWidth: .infinity)
        }
        .buttonStyle(.secondary(.large, fill: true))
      case .done:
        Button {
          fleet.dismissCompleted(hosts: app.hosts)
          dismiss()
        } label: {
          Text("Done").frame(maxWidth: .infinity)
        }
        .buttonStyle(.primary(.large, fill: true))
      default:
        EmptyView()
      }
    }
    .padding(.horizontal, 16)
    .padding(.top, 8)
    .padding(.bottom, 4)
  }
}
