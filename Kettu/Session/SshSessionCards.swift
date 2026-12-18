import KettuKit
import SwiftUI
import UIKit

// MARK: - 普通会话托管 SSH（Managed SSH）三类卡片、摘要行与底部 RequestDock 视图
// 包含：
// 1. SshAccessEntryView -> SshAccessCard（待审批） / SshAccessLine（已结算 + 活跃租约撤销）
// 2. SshExecEntryView   -> SshExecApprovalCard（pending_exec） / SshExecRunningCard（canary_running / rolling）
//                          / SshCanaryReviewCard（pending_rollout） / SshExecSettledLine（settled）
// 3. SshAlertCard       -> host_key_mismatch（红色安全阻断） / unverified_host（琥珀色未验证提示）
// 4. SshAccessDock / SshExecDock / SshRolloutDock（底部 RequestDock 专属审批组件）
// 各区块均拆分为独立 struct View，避免 SwiftUI 深层 modifier 链导致 Release 构建 TypeDecoder 栈溢出。

// MARK: - 公共文案与格式化工具

/// 普通会话 SSH 卡片与首页请求卡片共用的文案拼接工具。
enum SshSessionCopy {
  /// 权限级别展示文案。
  static func levelLabel(_ level: SshAccessLevel) -> String {
    switch level {
    case .read: String(localized: "Read-only")
    case .exec: String(localized: "Read + Exec")
    }
  }

  /// 授权时长展示文案（0 表示本次会话）。
  static func durationLabel(_ minutes: Int) -> String {
    let normalized = SshLeaseDuration.normalized(minutes)
    if normalized == 0 {
      return String(localized: "This session")
    }
    return String(localized: "\(normalized) min")
  }

  /// 拼接单个执行节点的 stdout / stderr / error 预览文本。
  static func nodeOutputPreview(_ node: SshExecNodeOutcome?, includeError: Bool = false) -> String {
    guard let node else { return "" }
    var parts: [String] = []
    if let out = node.stdout, !out.isEmpty { parts.append(out) }
    if let err = node.stderr, !err.isEmpty { parts.append(err) }
    if includeError, let message = node.error, !message.isEmpty { parts.append(message) }
    return parts.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
  }

  /// 节点状态胶囊文案。
  static func nodeStatusLabel(_ node: SshExecNodeOutcome) -> String {
    switch node.status {
    case .ok:
      return String(localized: "exit \(node.exitCode ?? 0)")
    case .skipped, .cancelled:
      return String(localized: "skipped")
    case .failed, .timeout:
      let code = node.exitCode.map(String.init) ?? "err"
      return String(localized: "failed (\(code))")
    }
  }

  /// 格式化算法与指纹的组合展示。
  static func fingerprintLine(algorithm: String?, fingerprint: String) -> String {
    if let algorithm, !algorithm.isEmpty {
      return "\(algorithm) \(fingerprint)"
    }
    return fingerprint
  }
}

// MARK: - 通用轻量原子视图

/// SSH 卡片中目标服务器折叠/展开标签组（超过 `collapseLimit` 台默认折叠）。
private struct SshTargetListView: View {
  let targets: [SshEntryTarget]
  var collapseLimit: Int = 6
  @State private var expanded = false

  private var shown: [SshEntryTarget] {
    expanded ? targets : Array(targets.prefix(collapseLimit))
  }

  private var hiddenCount: Int {
    max(0, targets.count - shown.count)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      WrapLayout(spacing: 6, lineSpacing: 6) {
        ForEach(shown) { target in
          SshTargetChip(target: target)
        }
      }
      if targets.count > collapseLimit {
        Button {
          withAnimation(.easeOut(duration: 0.18)) { expanded.toggle() }
        } label: {
          HStack(spacing: 4) {
            Image(icon: expanded ? .chevronDown : .chevronRight)
              .font(Typography.icon(12))
            if expanded {
              Text("Show fewer")
            } else {
              Text("Show \(hiddenCount) more servers")
            }
          }
          .font(Typography.scaled(12.5, .medium, relativeTo: .caption))
          .foregroundStyle(Palette.ink2)
        }
        .buttonStyle(.plain)
      }
    }
  }
}

/// 单个目标服务器标签：展示 alias、endpoint、可选 jumpAlias 与 PROD 标记。
private struct SshTargetChip: View {
  let target: SshEntryTarget

  private var isProd: Bool { target.tier == .production }

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
    HStack(spacing: 5) {
      Text(verbatim: target.alias.isEmpty ? target.endpoint : target.alias)
        .font(Typography.mono(11.5, relativeTo: .caption2).weight(.semibold))
        .foregroundStyle(Palette.ink)
        .lineLimit(1)
      if !target.endpoint.isEmpty && target.endpoint != target.alias {
        Text(verbatim: target.endpoint)
          .font(Typography.mono(11, relativeTo: .caption2))
          .foregroundStyle(Palette.ink3)
          .lineLimit(1)
      }
      if let jump = target.jumpAlias, !jump.isEmpty {
        Text(verbatim: "via \(jump)")
          .font(Typography.mono(10.5, relativeTo: .caption2))
          .foregroundStyle(Palette.ink3)
          .lineLimit(1)
      }
      if isProd {
        Text(verbatim: "PROD")
          .font(Typography.scaled(9.5, .bold, relativeTo: .caption2))
          .foregroundStyle(Palette.danger)
      }
    }
    .padding(.horizontal, 8)
    .padding(.vertical, 4)
    .background(isProd ? Palette.dangerTint : Palette.subtle, in: shape)
    .overlay(shape.strokeBorder(isProd ? Palette.dangerBorder : Palette.lineSubtle, lineWidth: 0.5))
  }
}

/// 权限级别胶囊（仅只读绿色 / 只读 + 执行琥珀色）。
private struct SshAccessLevelPill: View {
  let level: SshAccessLevel

  var body: some View {
    Pill(Text(verbatim: SshSessionCopy.levelLabel(level)), tone: level == .exec ? .warn : .ok)
  }
}

/// 等待审批状态小徽章。
private struct SshWaitingPill: View {
  var body: some View {
    HStack(spacing: 5) {
      Circle().fill(Palette.attDot).frame(width: 6, height: 6)
      Text("Needs approval")
        .font(Typography.scaled(11, .medium, relativeTo: .caption2))
        .foregroundStyle(Palette.att)
    }
    .padding(.horizontal, 8)
    .padding(.vertical, 3)
    .background(Palette.attTint, in: Capsule())
    .fixedSize()
  }
}

/// SSH 命令代码块：支持等宽展示、横向/纵向限高滚动与一键复制按钮。
private struct SshCommandBlock: View {
  let command: String
  var cwd: String?
  var maxHeight: CGFloat = 140
  var onCopied: (() -> Void)?
  @State private var copied = false

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
    VStack(alignment: .leading, spacing: 6) {
      HStack(alignment: .top, spacing: 8) {
        ScrollView {
          Text(verbatim: command)
            .font(Typography.mono(13, relativeTo: .footnote))
            .foregroundStyle(Palette.threadInk)
            .frame(maxWidth: .infinity, alignment: .leading)
            .textSelection(.enabled)
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(maxHeight: maxHeight)
        .fixedSize(horizontal: false, vertical: true)

        Button(action: copyCommand) {
          Image(icon: copied ? .check : .copy)
            .font(Typography.icon(14))
            .foregroundStyle(copied ? Palette.ok : Palette.ink3)
            .frame(width: 28, height: 28)
            .background(Palette.card, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(
              RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(Palette.lineSubtle, lineWidth: 0.5)
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Copy command"))
      }

      if let cwd, !cwd.isEmpty {
        HStack(spacing: 5) {
          Image(icon: .folder).font(Typography.icon(12)).foregroundStyle(Palette.ink3)
          Text(verbatim: cwd)
            .font(Typography.mono(11.5, relativeTo: .caption2))
            .foregroundStyle(Palette.ink3)
            .lineLimit(1)
            .truncationMode(.middle)
        }
      }
    }
    .padding(.horizontal, 11)
    .padding(.vertical, 9)
    .background(Palette.codeBlock, in: shape)
    .overlay(shape.strokeBorder(Palette.lineSubtle, lineWidth: 0.5))
  }

  private func copyCommand() {
    UIPasteboard.general.string = command
    copied = true
    onCopied?()
    Task {
      try? await Task.sleep(for: .seconds(1.5))
      copied = false
    }
  }
}

/// 命中高危规则时的警告横幅与规则标签列表。
private struct SshHighRiskBanner: View {
  let matches: [SshHighRiskMatch]

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
    VStack(alignment: .leading, spacing: 6) {
      HStack(alignment: .top, spacing: 7) {
        Image(icon: .alert)
          .font(Typography.icon(15))
          .foregroundStyle(Palette.danger)
          .padding(.top, 1)
        Text("Potentially destructive command detected — review carefully before running.")
          .font(Typography.scaled(12.5, .medium, relativeTo: .caption))
          .foregroundStyle(Palette.danger)
          .fixedSize(horizontal: false, vertical: true)
      }
      if !matches.isEmpty {
        WrapLayout(spacing: 5, lineSpacing: 5) {
          ForEach(matches) { match in
            Text(verbatim: match.label)
              .font(Typography.scaled(11, .medium, relativeTo: .caption2))
              .foregroundStyle(Palette.danger)
              .padding(.horizontal, 7)
              .padding(.vertical, 3)
              .background(Palette.card.opacity(0.75), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
              .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                  .strokeBorder(Palette.dangerBorder, lineWidth: 0.5)
              )
          }
        }
      }
    }
    .padding(.horizontal, 11)
    .padding(.vertical, 9)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(Palette.dangerTint, in: shape)
    .overlay(shape.strokeBorder(Palette.dangerBorder, lineWidth: 0.5))
  }
}

/// 试跑开关与系统 Picker（仅在目标服务器 >= 2 台时展示）。
private struct SshCanaryPickerBox: View {
  let targets: [SshEntryTarget]
  @Binding var enabled: Bool
  @Binding var selectedAlias: String
  var disabled: Bool = false

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
    VStack(alignment: .leading, spacing: 8) {
      Toggle(isOn: $enabled) {
        Text("Run on 1 canary server first, then confirm rollout")
          .font(Typography.scaled(13, relativeTo: .footnote))
          .foregroundStyle(Palette.ink)
          .fixedSize(horizontal: false, vertical: true)
      }
      .tint(Palette.switchOn)
      .disabled(disabled)

      if enabled {
        HStack(spacing: 8) {
          Text("Canary server")
            .font(Typography.scaled(12.5, relativeTo: .caption))
            .foregroundStyle(Palette.ink2)
          Spacer(minLength: 6)
          Picker("Canary server", selection: $selectedAlias) {
            ForEach(targets) { target in
              Text(verbatim: target.alias.isEmpty ? target.endpoint : target.alias)
                .tag(target.alias)
            }
          }
          .pickerStyle(.menu)
          .labelsHidden()
          .tint(Palette.ink)
          .disabled(disabled)
        }
      }
    }
    .padding(.horizontal, 11)
    .padding(.vertical, 9)
    .background(Palette.subtle, in: shape)
    .overlay(shape.strokeBorder(Palette.lineSubtle, lineWidth: 0.5))
  }
}

/// 等宽只读输出预览块（用于试跑确认卡与逐节点结果）。
private struct SshOutputPreviewBox: View {
  let text: String
  var maxHeight: CGFloat = 150

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
    ScrollView {
      Text(verbatim: text)
        .font(Typography.mono(11.5, relativeTo: .caption2))
        .foregroundStyle(Palette.threadInk)
        .frame(maxWidth: .infinity, alignment: .leading)
        .textSelection(.enabled)
    }
    .scrollBounceBehavior(.basedOnSize)
    .frame(maxHeight: maxHeight)
    .fixedSize(horizontal: false, vertical: true)
    .padding(.horizontal, 10)
    .padding(.vertical, 8)
    .background(Palette.codeBlock, in: shape)
    .overlay(shape.strokeBorder(Palette.lineSubtle, lineWidth: 0.5))
  }
}

/// SSH 卡片通用外框：生产环境/高危/失败时展示红色描边，常规待审批展示中性微描边。
private struct SshCardSurface<Content: View>: View {
  var danger: Bool = false
  @ViewBuilder var content: Content

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
    VStack(alignment: .leading, spacing: 10) {
      content
    }
    .padding(13)
    .background(Palette.card, in: shape)
    .overlay(shape.strokeBorder(danger ? Palette.dangerBorder : Palette.line, lineWidth: danger ? 1 : 0.6))
  }
}

// MARK: - 1. SSH 访问申请卡片与已结算行（ssh_access）

struct SshAccessEntryView: View {
  let entry: SshAccessEntry
  let model: SessionModel

  var body: some View {
    if entry.outcome == nil {
      SshAccessCard(entry: entry, model: model)
    } else {
      SshAccessLine(entry: entry, model: model)
    }
  }
}

/// 待审批的 SSH 访问申请卡片（遵循 `answersInDock`，在 Dock 作答时隐藏重复交互区）。
struct SshAccessCard: View {
  let entry: SshAccessEntry
  let model: SessionModel
  @Environment(\.answersInDock) private var answersInDock
  @State private var busy = false
  @State private var failure: String?

  private var durationBinding: Binding<Int> {
    Binding(
      get: { model.requestDrafts.sshAccessDuration(for: entry) },
      set: { model.requestDrafts.sshAccessDurations[entry.id] = $0 }
    )
  }

  private var disabled: Bool { busy || !model.host.state.isConnected }

  var body: some View {
    SshCardSurface(danger: entry.hasProduction) {
      SshAccessHeaderView(entry: entry, agentName: model.agentName, hostName: model.host.displayName)

      if !entry.reason.isEmpty {
        Text(verbatim: entry.reason)
          .font(Typography.scaled(13.5, relativeTo: .footnote))
          .foregroundStyle(Palette.ink)
          .padding(.horizontal, 10)
          .padding(.vertical, 8)
          .frame(maxWidth: .infinity, alignment: .leading)
          .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
      }

      SshTargetListView(targets: entry.targets)

      if entry.hasProduction {
        Banner(tone: .bad, icon: .shield) {
          Text(
            "Includes production servers. Every production command will still ask for approval, even in Full Access mode."
          )
          .font(Typography.scaled(12.5, relativeTo: .caption))
          .fixedSize(horizontal: false, vertical: true)
        }
      }

      if !answersInDock {
        if entry.expiresAt > 0 {
          AutoDenyNote(expiresAt: entry.expiresAt)
        }

        VStack(alignment: .leading, spacing: 6) {
          Text("Lease duration")
            .font(Typography.scaled(12, .medium, relativeTo: .caption))
            .foregroundStyle(Palette.ink3)
          Segmented(selection: durationBinding, options: SshLeaseDuration.options, small: true) { minutes in
            Text(verbatim: SshSessionCopy.durationLabel(minutes))
          }
          .disabled(disabled)
        }

        VStack(spacing: 8) {
          Button {
            answer(.allow)
          } label: {
            Label("Allow access", image: .check)
          }
          .buttonStyle(.primary(.regular, fill: true))
          .disabled(disabled)

          HStack(spacing: 8) {
            Button {
              answer(.deny)
            } label: {
              Label("Deny", image: .close)
            }
            .buttonStyle(.quiet(.regular, fill: true))
            .disabled(disabled)

            if entry.requestedLevel == .exec {
              Button("Allow read-only") {
                answer(.allowReadOnly)
              }
              .buttonStyle(.secondary(.regular, fill: true))
              .disabled(disabled)
            }
          }
        }
      }
    }
    .failureAlert($failure)
    .accessibilityElement(children: .contain)
    .accessibilityLabel(Text("SSH access request"))
  }

  private func answer(_ decision: SshAccessDecision) {
    busy = true
    let duration = model.requestDrafts.sshAccessDuration(for: entry)
    Task {
      defer { busy = false }
      if decision != .deny, !(await AppLock.mayAllow()) { return }
      do {
        try await model.host.client.answerSshAccess(
          model.id, entryId: entry.id, decision: decision,
          durationMinutes: decision == .deny ? nil : duration
        )
      } catch let error as HostRequestError where error.answeredAlready || error.code == "not_found" {
      } catch {
        failure = model.host.words(for: error)
      }
    }
  }
}

/// SSH 访问申请卡片头部。
private struct SshAccessHeaderView: View {
  let entry: SshAccessEntry
  let agentName: String
  let hostName: String

  var body: some View {
    HStack(alignment: .top, spacing: 9) {
      Tile(icon: .server, tone: entry.hasProduction ? .bad : nil, size: .small)
      VStack(alignment: .leading, spacing: 4) {
        HStack(spacing: 6) {
          Text("\(agentName) requests SSH access")
            .font(Typography.scaled(14.5, .semibold, relativeTo: .callout))
            .foregroundStyle(Palette.ink)
            .fixedSize(horizontal: false, vertical: true)
          Spacer(minLength: 4)
          SshWaitingPill()
        }
        WrapLayout(spacing: 5, lineSpacing: 5) {
          SshAccessLevelPill(level: entry.requestedLevel)
          if let group = entry.groupLabel, !group.isEmpty {
            KindTag(Text(verbatim: group))
          }
          if entry.hasProduction {
            Pill(Text(verbatim: "PROD"), tone: .bad)
          }
        }
        Text("\(entry.targets.count) servers on \(hostName)")
          .font(Typography.scaled(12.5, relativeTo: .caption))
          .foregroundStyle(Palette.ink3)
      }
    }
  }
}

/// 已结算的 SSH 访问申请摘要行：可展开查看目标服务器，且活跃租约支持一键红色「撤销」。
struct SshAccessLine: View {
  let entry: SshAccessEntry
  let model: SessionModel
  @State private var expanded = false
  @State private var revoking = false
  @State private var failure: String?

  private var leaseId: String? { entry.activeLeaseId }

  private var leaseStillActive: Bool {
    guard let leaseId else { return false }
    return model.host.isSshLeaseActive(leaseId)
  }

  private var isGrantedActiveOutcome: Bool {
    if case .granted(_, _, _, let revoked, _) = entry.outcome {
      return revoked != true
    }
    return false
  }

  private var summaryText: String {
    let count = entry.targets.count
    switch entry.outcome {
    case .granted(_, let level, let durationMinutes, let revoked, _):
      if revoked == true {
        return String(localized: "Revoked SSH access to \(count) servers")
      }
      let levelText = SshSessionCopy.levelLabel(level)
      let durationText = SshSessionCopy.durationLabel(durationMinutes)
      return String(localized: "Granted \(levelText) SSH access to \(count) servers (\(durationText))")
    case .denied:
      return String(localized: "Denied SSH access to \(count) servers")
    case .expired:
      return String(localized: "SSH access request timed out")
    case .ended, nil:
      return String(localized: "SSH access request cancelled")
    }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(alignment: .center, spacing: 8) {
        Button {
          guard !entry.targets.isEmpty else { return }
          withAnimation(.snappy(duration: 0.22)) { expanded.toggle() }
        } label: {
          HStack(spacing: 7) {
            Image(icon: isGrantedActiveOutcome ? .checkCircle : .xCircle)
              .font(Typography.icon(15))
              .foregroundStyle(isGrantedActiveOutcome ? Palette.ok : Palette.threadFaint)
            Text(verbatim: summaryText)
              .threadFont(13.5, .medium, relativeTo: .footnote)
              .foregroundStyle(Palette.threadText)
              .multilineTextAlignment(.leading)
              .fixedSize(horizontal: false, vertical: true)
            if let device = model.otherDevice(entry.device) {
              Text(verbatim: "· \(device)")
                .threadFont(12.5, relativeTo: .caption)
                .foregroundStyle(Palette.threadMuted)
                .lineLimit(1)
            }
            if !entry.targets.isEmpty {
              Image(icon: expanded ? .chevronDown : .chevronRight)
                .font(Typography.icon(12))
                .foregroundStyle(Palette.threadFaint)
            }
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)

        if leaseStillActive, let leaseId {
          Button {
            revoke(leaseId)
          } label: {
            HStack(spacing: 4) {
              if revoking {
                ProgressView().controlSize(.mini)
              }
              Text("Revoke")
                .threadFont(12.5, .semibold, relativeTo: .caption)
            }
            .foregroundStyle(Palette.danger)
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(Palette.dangerTint, in: Capsule())
            .overlay(Capsule().strokeBorder(Palette.dangerBorder, lineWidth: 0.5))
          }
          .buttonStyle(.plain)
          .disabled(revoking || !model.host.state.isConnected)
        }
      }

      if expanded, !entry.targets.isEmpty {
        DoneLineBox {
          ForEach(entry.targets) { target in
            HStack(spacing: 6) {
              Text(verbatim: target.alias.isEmpty ? target.endpoint : target.alias)
                .font(Typography.mono(12, relativeTo: .caption).weight(.semibold))
                .foregroundStyle(Palette.threadInk)
              if !target.endpoint.isEmpty && target.endpoint != target.alias {
                Text(verbatim: target.endpoint)
                  .font(Typography.mono(11.5, relativeTo: .caption2))
                  .foregroundStyle(Palette.threadMuted)
                  .lineLimit(1)
              }
              if let jump = target.jumpAlias, !jump.isEmpty {
                Text(verbatim: "via \(jump)")
                  .font(Typography.mono(11, relativeTo: .caption2))
                  .foregroundStyle(Palette.threadFaint)
                  .lineLimit(1)
              }
              Spacer(minLength: 4)
              if target.tier == .production {
                Text(verbatim: "PROD")
                  .font(Typography.scaled(10, .bold, relativeTo: .caption2))
                  .foregroundStyle(Palette.danger)
              }
            }
          }
        }
      }
    }
    .padding(.vertical, 3)
    .failureAlert($failure)
    .task(id: "\(leaseId ?? ""):\(model.host.state.isConnected)") {
      guard leaseId != nil, model.host.state.isConnected else { return }
      await model.host.ensureSshLeasesLoaded(for: model.id)
    }
  }

  private func revoke(_ leaseId: String) {
    guard !revoking else { return }
    revoking = true
    Task {
      defer { revoking = false }
      do {
        _ = try await model.host.revokeSshLease(leaseId)
        model.flash(String(localized: "SSH access revoked and connections closed."))
      } catch {
        failure = model.host.words(for: error)
      }
    }
  }
}

// MARK: - 2. SSH 命令审批、运行态、试跑确认与结果摘要（ssh_exec）

struct SshExecEntryView: View {
  let entry: SshExecEntry
  let model: SessionModel

  var body: some View {
    switch entry.phase {
    case .pendingExec:
      SshExecApprovalCard(entry: entry, model: model)
    case .canaryRunning, .rolling:
      SshExecRunningCard(entry: entry, connected: model.host.state.isConnected)
    case .pendingRollout:
      SshCanaryReviewCard(entry: entry, model: model)
    case .settled:
      SshExecSettledLine(entry: entry)
    }
  }
}

/// 命令执行审批卡片（`phase == .pendingExec`）。
struct SshExecApprovalCard: View {
  let entry: SshExecEntry
  let model: SessionModel
  @Environment(\.answersInDock) private var answersInDock
  @State private var busy = false
  @State private var failure: String?

  private var canaryEnabledBinding: Binding<Bool> {
    Binding(
      get: { model.requestDrafts.sshExecCanary(for: entry) },
      set: { model.requestDrafts.sshExecCanaryEnabled[entry.id] = $0 }
    )
  }

  private var canaryAliasBinding: Binding<String> {
    Binding(
      get: { model.requestDrafts.sshExecCanaryTarget(for: entry) },
      set: { model.requestDrafts.sshExecCanaryAlias[entry.id] = $0 }
    )
  }

  private var disabled: Bool { busy || !model.host.state.isConnected }

  private var primaryTitle: String {
    let useCanary = entry.supportsCanary && canaryEnabledBinding.wrappedValue
    if entry.targets.count <= 1 {
      return String(localized: "Run command")
    }
    if useCanary {
      let alias = canaryAliasBinding.wrappedValue
      return String(localized: "Run canary on \(alias)")
    }
    return String(localized: "Run on all \(entry.targets.count) servers")
  }

  var body: some View {
    SshCardSurface(danger: entry.isHighRisk || entry.hasProduction) {
      SshExecHeaderView(entry: entry, agentName: model.agentName, hostName: model.host.displayName)

      if entry.isHighRisk {
        SshHighRiskBanner(matches: entry.highRiskMatches)
      }

      SshCommandBlock(command: entry.command, cwd: entry.cwd) {
        model.flash(String(localized: "Command copied."))
      }

      SshTargetListView(targets: entry.targets)

      if !answersInDock {
        if let expiresAt = entry.expiresAt, expiresAt > 0 {
          AutoDenyNote(expiresAt: expiresAt)
        }

        if entry.supportsCanary {
          SshCanaryPickerBox(
            targets: entry.targets,
            enabled: canaryEnabledBinding,
            selectedAlias: canaryAliasBinding,
            disabled: disabled
          )
        }

        HStack(spacing: 8) {
          Button {
            answer(.deny)
          } label: {
            Label("Cancel", image: .close)
          }
          .buttonStyle(.quiet(.regular, fill: true))
          .disabled(disabled)

          Button {
            answer(.run)
          } label: {
            Label {
              Text(verbatim: primaryTitle)
            } icon: {
              Image(icon: entry.isHighRisk ? .alert : .check)
            }
          }
          .buttonStyle(
            KettuButtonStyle(kind: entry.isHighRisk ? .danger : .primary, size: .regular, fill: true)
          )
          .disabled(disabled)
        }
      }
    }
    .failureAlert($failure)
    .accessibilityElement(children: .contain)
    .accessibilityLabel(Text("SSH command approval"))
  }

  private func answer(_ decision: SshExecDecision) {
    busy = true
    let useCanary = entry.supportsCanary && model.requestDrafts.sshExecCanary(for: entry)
    let alias = model.requestDrafts.sshExecCanaryTarget(for: entry)
    Task {
      defer { busy = false }
      if decision == .run, !(await AppLock.mayAllow()) { return }
      do {
        try await model.host.client.answerSshExec(
          model.id, entryId: entry.id, decision: decision,
          canary: decision == .run ? (entry.supportsCanary ? useCanary : false) : nil,
          canaryAlias: decision == .run && useCanary ? alias : nil
        )
      } catch let error as HostRequestError where error.answeredAlready || error.code == "not_found" {
      } catch {
        failure = model.host.words(for: error)
      }
    }
  }
}

/// 命令执行审批卡片头部。
private struct SshExecHeaderView: View {
  let entry: SshExecEntry
  let agentName: String
  let hostName: String

  var body: some View {
    HStack(alignment: .top, spacing: 9) {
      Tile(icon: .terminal, tone: (entry.isHighRisk || entry.hasProduction) ? .bad : nil, size: .small)
      VStack(alignment: .leading, spacing: 4) {
        HStack(spacing: 6) {
          Text("Run SSH command on \(entry.targets.count) servers")
            .font(Typography.scaled(14.5, .semibold, relativeTo: .callout))
            .foregroundStyle(Palette.ink)
            .fixedSize(horizontal: false, vertical: true)
          Spacer(minLength: 4)
          SshWaitingPill()
        }
        if entry.isHighRisk || entry.hasProduction || entry.fullAccessOverride {
          WrapLayout(spacing: 5, lineSpacing: 5) {
            if entry.isHighRisk { Pill("High risk", tone: .bad) }
            if entry.hasProduction { Pill(Text(verbatim: "PROD"), tone: .bad) }
            if entry.fullAccessOverride { Pill("Full Access guard", tone: .warn) }
          }
        }
        Text("Requested by \(agentName) via \(hostName)")
          .font(Typography.scaled(12.5, relativeTo: .caption))
          .foregroundStyle(Palette.ink3)
      }
    }
  }
}

/// 试跑中 / 批量执行中进度卡片（`phase == .canaryRunning || .rolling`）。
struct SshExecRunningCard: View {
  let entry: SshExecEntry
  let connected: Bool

  private var total: Int { entry.progress?.total ?? entry.targets.count }
  private var completed: Int { entry.progress?.completed ?? 0 }
  private var percent: Int {
    guard total > 0 else { return 0 }
    return min(100, Int((Double(completed) / Double(total) * 100).rounded()))
  }

  private var statusTitle: String {
    if entry.phase == .canaryRunning {
      let alias = entry.resolvedCanaryAlias
      return String(localized: "Running canary on \(alias)…")
    }
    return String(localized: "Running across servers (\(completed)/\(total))…")
  }

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 15, style: .continuous)
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 10) {
        DotMatrix(phase: .chase, size: 15, live: connected)
        VStack(alignment: .leading, spacing: 2) {
          Text(verbatim: statusTitle)
            .font(Typography.scaled(14, .medium, relativeTo: .subheadline))
            .foregroundStyle(Palette.ink)
          Text(verbatim: entry.command)
            .font(Typography.mono(11.5, relativeTo: .caption2))
            .foregroundStyle(Palette.ink3)
            .lineLimit(1)
        }
        Spacer(minLength: 4)
        if entry.phase == .rolling {
          Text(verbatim: "\(percent)%")
            .font(Typography.mono(12, relativeTo: .caption))
            .foregroundStyle(Palette.ink3)
            .monospacedDigit()
        }
      }

      if entry.phase == .rolling {
        GeometryReader { proxy in
          let width = GeometrySafety.nonNegativeFinite(proxy.size.width)
          let fillWidth = width * CGFloat(percent) / 100
          ZStack(alignment: .leading) {
            Capsule().fill(Palette.subtle)
            Capsule().fill(Palette.fox).frame(width: fillWidth)
          }
        }
        .frame(height: 5)
      }
    }
    .padding(.horizontal, 13)
    .padding(.vertical, 11)
    .background(Palette.card, in: shape)
    .overlay(shape.strokeBorder(Palette.line, lineWidth: 0.6))
  }
}

/// 试跑结果确认卡片（`phase == .pendingRollout`，失败时安全反转按钮）。
struct SshCanaryReviewCard: View {
  let entry: SshExecEntry
  let model: SessionModel
  @Environment(\.answersInDock) private var answersInDock
  @State private var busy = false
  @State private var failure: String?

  private var canary: SshExecNodeOutcome? { entry.canaryResult }
  private var failed: Bool { entry.canaryFailed }
  private var remainingCount: Int { entry.remainingAfterCanary }
  private var alias: String { canary?.alias ?? entry.resolvedCanaryAlias }
  private var preview: String { SshSessionCopy.nodeOutputPreview(canary) }
  private var disabled: Bool { busy || !model.host.state.isConnected }

  var body: some View {
    let codeText = canary?.exitCode.map(String.init) ?? "—"
    let msText = String(Int((canary?.durationMs ?? 0).rounded()))
    SshCardSurface(danger: failed) {
      HStack(alignment: .top, spacing: 9) {
        Tile(icon: failed ? .alert : .checkCircle, tone: failed ? .bad : .ok, size: .small)
        VStack(alignment: .leading, spacing: 3) {
          HStack(spacing: 6) {
            if failed {
              Text("Canary failed on \(alias)")
                .font(Typography.scaled(14.5, .semibold, relativeTo: .callout))
                .foregroundStyle(Palette.ink)
            } else {
              Text("Canary succeeded on \(alias)")
                .font(Typography.scaled(14.5, .semibold, relativeTo: .callout))
                .foregroundStyle(Palette.ink)
            }
            Spacer(minLength: 4)
            SshWaitingPill()
          }
          Text("exit \(codeText) · \(msText) ms · \(remainingCount) remaining")
            .font(Typography.mono(11.5, relativeTo: .caption2))
            .foregroundStyle(Palette.ink3)
            .monospacedDigit()
        }
      }

      if let errorText = canary?.error, !errorText.isEmpty {
        Banner(tone: .bad, icon: .alert) {
          Text(verbatim: errorText)
            .font(Typography.scaled(12.5, relativeTo: .caption))
            .fixedSize(horizontal: false, vertical: true)
        }
      }

      if preview.isEmpty {
        Text("Command produced no output.")
          .font(Typography.scaled(13, relativeTo: .footnote))
          .foregroundStyle(Palette.ink3)
      } else {
        SshOutputPreviewBox(text: preview)
      }

      if failed {
        HStack(alignment: .top, spacing: 6) {
          Image(icon: .shield).font(Typography.icon(14)).foregroundStyle(Palette.danger)
          Text("The canary server failed. Aborting is recommended before affecting remaining servers.")
            .font(Typography.scaled(12.5, relativeTo: .caption))
            .foregroundStyle(Palette.danger)
            .fixedSize(horizontal: false, vertical: true)
        }
      }

      if !answersInDock {
        if let expiresAt = entry.expiresAt, expiresAt > 0 {
          AutoDenyNote(expiresAt: expiresAt)
        }

        if failed {
          // 试跑失败安全反转：主按钮为「中止全量执行」，次要红色警示按钮为「忽略失败并继续」。
          VStack(spacing: 8) {
            Button {
              answer(.stop)
            } label: {
              Label("Abort rollout", image: .close)
            }
            .buttonStyle(.primary(.regular, fill: true))
            .disabled(disabled)

            Button {
              answer(.continue)
            } label: {
              Label("Continue anyway (\(remainingCount))", image: .alert)
            }
            .buttonStyle(.danger(.regular, fill: true))
            .disabled(disabled)
          }
        } else {
          HStack(spacing: 8) {
            Button {
              answer(.stop)
            } label: {
              Label("Abort (\(remainingCount) skipped)", image: .close)
            }
            .buttonStyle(.quiet(.regular, fill: true))
            .disabled(disabled)

            Button {
              answer(.continue)
            } label: {
              Label("Continue on remaining \(remainingCount)", image: .check)
            }
            .buttonStyle(.primary(.regular, fill: true))
            .disabled(disabled)
          }
        }
      }
    }
    .failureAlert($failure)
    .accessibilityElement(children: .contain)
    .accessibilityLabel(Text("SSH canary verification"))
  }

  private func answer(_ decision: SshRolloutDecision) {
    busy = true
    Task {
      defer { busy = false }
      if decision == .continue, !(await AppLock.mayAllow()) { return }
      do {
        try await model.host.client.answerSshRollout(model.id, entryId: entry.id, decision: decision)
      } catch let error as HostRequestError where error.answeredAlready || error.code == "not_found" {
      } catch {
        failure = model.host.words(for: error)
      }
    }
  }
}

/// 命令执行结算摘要行（`phase == .settled`），支持展开逐节点输出检查。
struct SshExecSettledLine: View {
  let entry: SshExecEntry
  @State private var expanded = false

  private var nodes: [SshExecNodeOutcome] { entry.outcome?.nodes ?? [] }
  private var succeededCount: Int { nodes.count { $0.status == .ok } }
  private var failedCount: Int { nodes.count { $0.status == .failed || $0.status == .timeout } }
  private var skippedCount: Int { nodes.count { $0.status == .skipped || $0.status == .cancelled } }

  private var isOk: Bool {
    if case .finished(.done, _, _, _) = entry.outcome { return failedCount == 0 }
    return false
  }

  private var isPartialOrBroken: Bool {
    switch entry.outcome {
    case .finished(.stoppedOnError, _, _, _): true
    case .finished(.done, _, _, _): failedCount > 0
    default: false
    }
  }

  private var summaryLabel: String {
    switch entry.outcome {
    case .finished(.done, _, _, _):
      if failedCount == 0 {
        return String(localized: "SSH command succeeded on \(succeededCount) servers")
      }
      return String(localized: "SSH command finished: \(succeededCount) succeeded, \(failedCount) failed")
    case .finished(.stoppedOnError, _, _, _):
      return String(
        localized: "Circuit breaker tripped: \(succeededCount) ok, \(failedCount) failed, \(skippedCount) skipped")
    case .finished(.canaryStopped, _, _, _):
      return String(localized: "Aborted rollout after canary")
    case .finished(.cancelled, _, _, _):
      return String(localized: "SSH command interrupted")
    case .denied:
      return String(localized: "SSH command cancelled")
    case .expired:
      return String(localized: "SSH command approval timed out")
    case .ended, nil:
      return String(localized: "SSH command interrupted")
    }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      Button {
        guard !nodes.isEmpty else { return }
        withAnimation(.snappy(duration: 0.22)) { expanded.toggle() }
      } label: {
        HStack(spacing: 7) {
          Image(icon: isOk ? .checkCircle : isPartialOrBroken ? .alert : .xCircle)
            .font(Typography.icon(15))
            .foregroundStyle(isOk ? Palette.ok : isPartialOrBroken ? Palette.danger : Palette.threadFaint)
          Text(verbatim: summaryLabel)
            .threadFont(13.5, .medium, relativeTo: .footnote)
            .foregroundStyle(Palette.threadText)
            .lineLimit(2)
            .multilineTextAlignment(.leading)
          Text(verbatim: entry.command)
            .font(Typography.mono(11, relativeTo: .caption2))
            .foregroundStyle(Palette.threadInk)
            .lineLimit(1)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
          Spacer(minLength: 4)
          if !nodes.isEmpty {
            Image(icon: expanded ? .chevronDown : .chevronRight)
              .font(Typography.icon(12))
              .foregroundStyle(Palette.threadFaint)
          }
        }
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)

      if expanded, !nodes.isEmpty {
        VStack(alignment: .leading, spacing: 6) {
          ForEach(nodes) { node in
            SshExecNodeRow(node: node)
          }
        }
        .padding(.leading, 22)
      }
    }
    .padding(.vertical, 3)
  }
}

/// 逐节点执行结果展开卡片。
private struct SshExecNodeRow: View {
  let node: SshExecNodeOutcome

  private var tone: Tone {
    switch node.status {
    case .ok: .ok
    case .skipped, .cancelled: .neutral
    case .failed, .timeout: .bad
    }
  }

  private var preview: String {
    SshSessionCopy.nodeOutputPreview(node, includeError: true)
  }

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
    let ms = Int(node.durationMs.rounded())
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 6) {
        Text(verbatim: node.alias.isEmpty ? node.serverId : node.alias)
          .font(Typography.mono(12, relativeTo: .caption).weight(.semibold))
          .foregroundStyle(Palette.ink)
          .lineLimit(1)
        Pill(Text(verbatim: SshSessionCopy.nodeStatusLabel(node)), tone: tone)
        Spacer(minLength: 4)
        Text(verbatim: "\(ms) ms")
          .font(Typography.mono(11, relativeTo: .caption2))
          .foregroundStyle(Palette.ink3)
          .monospacedDigit()
      }
      if !preview.isEmpty {
        SshOutputPreviewBox(text: preview, maxHeight: 112)
      }
    }
    .padding(.horizontal, 11)
    .padding(.vertical, 8)
    .background(Palette.card, in: shape)
    .overlay(shape.strokeBorder(Palette.lineSubtle, lineWidth: 0.5))
  }
}

// MARK: - 3. SSH 主机指纹安全阻断警告卡片（ssh_alert）

struct SshAlertCard: View {
  let entry: SshAlertEntry
  let hostName: String

  var body: some View {
    switch entry.alertKind {
    case .hostKeyMismatch:
      SshHostKeyMismatchCard(entry: entry, hostName: hostName)
    case .unverifiedHost:
      SshUnverifiedHostCard(entry: entry, hostName: hostName)
    }
  }
}

/// 红色安全阻断卡片：主机公钥指纹变更（防中间人攻击）。
private struct SshHostKeyMismatchCard: View {
  let entry: SshAlertEntry
  let hostName: String

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
    let detailShape = RoundedRectangle(cornerRadius: 11, style: .continuous)
    VStack(alignment: .leading, spacing: 10) {
      HStack(alignment: .top, spacing: 9) {
        Image(icon: .alert)
          .font(Typography.icon(18))
          .foregroundStyle(Palette.danger)
          .padding(.top, 1)
        VStack(alignment: .leading, spacing: 3) {
          Text("Blocked: SSH host key changed for \(entry.alias)")
            .font(Typography.scaled(14.5, .semibold, relativeTo: .callout))
            .foregroundStyle(Palette.danger)
            .fixedSize(horizontal: false, vertical: true)
          Text(
            "The remote host presented a different SSH public key than pinned. Connection aborted to protect against MITM attacks."
          )
          .font(Typography.scaled(13, relativeTo: .footnote))
          .foregroundStyle(Palette.danger.opacity(0.9))
          .fixedSize(horizontal: false, vertical: true)
        }
      }

      VStack(alignment: .leading, spacing: 6) {
        SshFingerprintDetailRow(
          label: Text("Host"),
          value: "\(entry.alias) (\(entry.endpoint))",
          tint: Palette.ink2
        )
        if let expected = entry.expectedFingerprint, !expected.isEmpty {
          SshFingerprintDetailRow(
            label: Text("Expected fingerprint"),
            value: SshSessionCopy.fingerprintLine(algorithm: entry.expectedAlgorithm, fingerprint: expected),
            tint: Palette.ink2
          )
        }
        if let received = entry.receivedFingerprint, !received.isEmpty {
          SshFingerprintDetailRow(
            label: Text("Received fingerprint"),
            value: SshSessionCopy.fingerprintLine(algorithm: entry.receivedAlgorithm, fingerprint: received),
            tint: Palette.danger
          )
        }
      }
      .padding(10)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(Palette.card, in: detailShape)
      .overlay(detailShape.strokeBorder(Palette.dangerBorder, lineWidth: 0.6))

      Text("Inspect this host in Settings › SSH servers on \(hostName).")
        .font(Typography.scaled(12.5, .medium, relativeTo: .caption))
        .foregroundStyle(Palette.danger.opacity(0.9))
        .fixedSize(horizontal: false, vertical: true)
    }
    .padding(13)
    .background(Palette.dangerTint, in: shape)
    .overlay(shape.strokeBorder(Palette.dangerBorder, lineWidth: 1))
    .accessibilityElement(children: .contain)
  }
}

/// 指纹比对详情单行（等宽可复制）。
private struct SshFingerprintDetailRow: View {
  let label: Text
  let value: String
  let tint: Color

  var body: some View {
    VStack(alignment: .leading, spacing: 1) {
      label
        .font(Typography.scaled(11, .semibold, relativeTo: .caption2))
        .foregroundStyle(Palette.ink3)
      Text(verbatim: value)
        .font(Typography.mono(11.5, relativeTo: .caption2))
        .foregroundStyle(tint)
        .textSelection(.enabled)
        .fixedSize(horizontal: false, vertical: true)
    }
  }
}

/// 琥珀色安全拦截卡片：目标 SSH 主机尚未验证并信任指纹。
private struct SshUnverifiedHostCard: View {
  let entry: SshAlertEntry
  let hostName: String

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
    HStack(alignment: .top, spacing: 9) {
      Image(icon: .shield)
        .font(Typography.icon(17))
        .foregroundStyle(Palette.warning)
        .padding(.top, 1)
      VStack(alignment: .leading, spacing: 3) {
        Text("Blocked: unverified SSH host \(entry.alias)")
          .font(Typography.scaled(14, .semibold, relativeTo: .subheadline))
          .foregroundStyle(Palette.warning)
          .fixedSize(horizontal: false, vertical: true)
        Text(
          "Verify and trust the fingerprint of \(entry.endpoint) in Settings › SSH servers on \(hostName) before agents can connect."
        )
        .font(Typography.scaled(13, relativeTo: .footnote))
        .foregroundStyle(Palette.warning.opacity(0.9))
        .fixedSize(horizontal: false, vertical: true)
      }
    }
    .padding(.horizontal, 13)
    .padding(.vertical, 11)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(Palette.warningTint, in: shape)
    .overlay(shape.strokeBorder(Palette.warning.opacity(0.28), lineWidth: 0.6))
    .accessibilityElement(children: .contain)
  }
}

// MARK: - 4. 底部 RequestDock 专属审批视图

/// 底部 Dock：SSH 访问租约申请（支持选授权时长、允许访问、仅允许只读与拒绝）。
struct SshAccessDock<Trail: View>: View {
  let entry: SshAccessEntry
  @Bindable var drafts: RequestDrafts
  let answerer: RequestAnswerer
  let agentName: String
  let computer: String
  @ViewBuilder let trail: Trail
  @Binding var answered: Int

  private var durationBinding: Binding<Int> {
    Binding(
      get: { drafts.sshAccessDuration(for: entry) },
      set: { drafts.sshAccessDurations[entry.id] = $0 }
    )
  }

  var body: some View {
    AnswerDock(waiting: true) {
      DockHead(icon: .server) {
        Text("\(agentName) requests SSH access")
          .fontWeight(.medium)
          .foregroundStyle(Palette.ink)
      } trail: {
        trail
      }
    } content: {
      DockScroll {
        VStack(alignment: .leading, spacing: 8) {
          WrapLayout(spacing: 5, lineSpacing: 5) {
            SshAccessLevelPill(level: entry.requestedLevel)
            if let group = entry.groupLabel, !group.isEmpty {
              KindTag(Text(verbatim: group))
            }
            if entry.hasProduction {
              Pill(Text(verbatim: "PROD"), tone: .bad)
            }
          }

          if !entry.reason.isEmpty {
            Text(verbatim: entry.reason)
              .font(Typography.scaled(13, relativeTo: .footnote))
              .foregroundStyle(Palette.ink2)
              .fixedSize(horizontal: false, vertical: true)
          }

          SshTargetListView(targets: entry.targets)

          if entry.hasProduction {
            Banner(tone: .bad, icon: .shield) {
              Text(
                "Includes production servers. Every production command will still ask for approval, even in Full Access mode."
              )
              .font(Typography.scaled(12, relativeTo: .caption))
              .fixedSize(horizontal: false, vertical: true)
            }
          }

          VStack(alignment: .leading, spacing: 5) {
            Text("Lease duration")
              .font(Typography.scaled(12, .medium, relativeTo: .caption))
              .foregroundStyle(Palette.ink3)
            Segmented(selection: durationBinding, options: SshLeaseDuration.options, small: true) { minutes in
              Text(verbatim: SshSessionCopy.durationLabel(minutes))
            }
          }
        }
        .padding(.vertical, 2)
      }
    } actions: {
      DockActions {
        Button {
          submit(.allow)
        } label: {
          Label("Allow access", image: .check)
        }
        .buttonStyle(.dock(.primary))
        .tint(Palette.primaryInk)
      } others: {
        Button {
          submit(.deny)
        } label: {
          Label {
            Text("Deny")
          } icon: {
            Image(icon: .close).foregroundStyle(Palette.dangerStrong)
          }
        }
        .buttonStyle(.dock(.secondary))
        .tint(Palette.ink)

        if entry.requestedLevel == .exec {
          Button {
            submit(.allowReadOnly)
          } label: {
            Label {
              Text("Allow read-only")
            } icon: {
              Image(icon: .eye).foregroundStyle(Palette.ink2)
            }
          }
          .buttonStyle(.dock(.secondary))
          .tint(Palette.ink)
        }
      }
    }
  }

  private func submit(_ decision: SshAccessDecision) {
    answered += 1
    let duration = drafts.sshAccessDuration(for: entry)
    answerer.sshAccess(entry.id, decision: decision, durationMinutes: decision == .deny ? nil : duration)
  }
}

/// 底部 Dock：SSH 命令执行审批（支持命令复制、高危提示、试跑开关与系统 Picker 选择节点）。
struct SshExecDock<Trail: View>: View {
  let entry: SshExecEntry
  @Bindable var drafts: RequestDrafts
  let answerer: RequestAnswerer
  @ViewBuilder let trail: Trail
  @Binding var answered: Int

  private var canaryEnabledBinding: Binding<Bool> {
    Binding(
      get: { drafts.sshExecCanary(for: entry) },
      set: { drafts.sshExecCanaryEnabled[entry.id] = $0 }
    )
  }

  private var canaryAliasBinding: Binding<String> {
    Binding(
      get: { drafts.sshExecCanaryTarget(for: entry) },
      set: { drafts.sshExecCanaryAlias[entry.id] = $0 }
    )
  }

  private var primaryTitle: String {
    let useCanary = entry.supportsCanary && canaryEnabledBinding.wrappedValue
    if entry.targets.count <= 1 {
      return String(localized: "Run command")
    }
    if useCanary {
      let alias = canaryAliasBinding.wrappedValue
      return String(localized: "Run canary on \(alias)")
    }
    return String(localized: "Run on all \(entry.targets.count) servers")
  }

  var body: some View {
    AnswerDock(waiting: true) {
      DockHead(icon: .terminal) {
        Text("Run SSH command on \(entry.targets.count) servers")
          .fontWeight(.medium)
          .foregroundStyle(Palette.ink)
      } trail: {
        trail
      }
    } content: {
      DockScroll {
        VStack(alignment: .leading, spacing: 8) {
          if entry.isHighRisk || entry.hasProduction || entry.fullAccessOverride {
            WrapLayout(spacing: 5, lineSpacing: 5) {
              if entry.isHighRisk { Pill("High risk", tone: .bad) }
              if entry.hasProduction { Pill(Text(verbatim: "PROD"), tone: .bad) }
              if entry.fullAccessOverride { Pill("Full Access guard", tone: .warn) }
            }
          }

          if entry.isHighRisk {
            SshHighRiskBanner(matches: entry.highRiskMatches)
          }

          SshCommandBlock(command: entry.command, cwd: entry.cwd, maxHeight: 110)

          SshTargetListView(targets: entry.targets)

          if entry.supportsCanary {
            SshCanaryPickerBox(
              targets: entry.targets,
              enabled: canaryEnabledBinding,
              selectedAlias: canaryAliasBinding
            )
          }
        }
        .padding(.vertical, 2)
      }
    } actions: {
      let primaryKind: KettuButtonStyle.Kind = entry.isHighRisk ? .danger : .primary
      DockActions {
        Button {
          submit(.run)
        } label: {
          Label {
            Text(verbatim: primaryTitle)
          } icon: {
            Image(icon: entry.isHighRisk ? .alert : .check)
          }
        }
        .buttonStyle(.dock(primaryKind))
        .tint(entry.isHighRisk ? Palette.danger : Palette.primaryInk)
      } others: {
        Button {
          submit(.deny)
        } label: {
          Label {
            Text("Cancel")
          } icon: {
            Image(icon: .close).foregroundStyle(Palette.dangerStrong)
          }
        }
        .buttonStyle(.dock(.secondary))
        .tint(Palette.ink)
      }
    }
  }

  private func submit(_ decision: SshExecDecision) {
    answered += 1
    let useCanary = entry.supportsCanary && drafts.sshExecCanary(for: entry)
    let alias = drafts.sshExecCanaryTarget(for: entry)
    answerer.sshExec(
      entry.id, decision: decision,
      canary: decision == .run ? (entry.supportsCanary ? useCanary : false) : nil,
      canaryAlias: decision == .run && useCanary ? alias : nil
    )
  }
}

/// 底部 Dock：SSH 试跑结果确认（失败时主次按钮安全反转）。
struct SshRolloutDock<Trail: View>: View {
  let entry: SshExecEntry
  let answerer: RequestAnswerer
  @ViewBuilder let trail: Trail
  @Binding var answered: Int

  private var canary: SshExecNodeOutcome? { entry.canaryResult }
  private var failed: Bool { entry.canaryFailed }
  private var remainingCount: Int { entry.remainingAfterCanary }
  private var alias: String { canary?.alias ?? entry.resolvedCanaryAlias }
  private var preview: String { SshSessionCopy.nodeOutputPreview(canary) }

  var body: some View {
    let codeText = canary?.exitCode.map(String.init) ?? "—"
    let msText = String(Int((canary?.durationMs ?? 0).rounded()))
    AnswerDock(waiting: true) {
      DockHead(icon: failed ? .alert : .checkCircle) {
        if failed {
          Text("Canary failed on \(alias)")
            .fontWeight(.semibold)
            .foregroundStyle(Palette.danger)
        } else {
          Text("Canary succeeded on \(alias)")
            .fontWeight(.medium)
            .foregroundStyle(Palette.ink)
        }
      } trail: {
        trail
      }
    } content: {
      DockScroll {
        VStack(alignment: .leading, spacing: 8) {
          Text("exit \(codeText) · \(msText) ms · \(remainingCount) remaining")
            .font(Typography.mono(11.5, relativeTo: .caption2))
            .foregroundStyle(Palette.ink3)
            .monospacedDigit()

          if let errorText = canary?.error, !errorText.isEmpty {
            Banner(tone: .bad, icon: .alert) {
              Text(verbatim: errorText)
                .font(Typography.scaled(12.5, relativeTo: .caption))
                .fixedSize(horizontal: false, vertical: true)
            }
          }

          if preview.isEmpty {
            Text("Command produced no output.")
              .font(Typography.scaled(13, relativeTo: .footnote))
              .foregroundStyle(Palette.ink3)
          } else {
            SshOutputPreviewBox(text: preview, maxHeight: 130)
          }

          if failed {
            HStack(alignment: .top, spacing: 6) {
              Image(icon: .shield).font(Typography.icon(14)).foregroundStyle(Palette.danger)
              Text("The canary server failed. Aborting is recommended before affecting remaining servers.")
                .font(Typography.scaled(12, relativeTo: .caption))
                .foregroundStyle(Palette.danger)
                .fixedSize(horizontal: false, vertical: true)
            }
          }
        }
        .padding(.vertical, 2)
      }
    } actions: {
      if failed {
        // 试跑失败安全反转：主按钮为「中止全量执行」，次要警示按钮为「忽略失败并继续」。
        DockActions {
          Button {
            submit(.stop)
          } label: {
            Label("Abort rollout", image: .stopCircle)
          }
          .buttonStyle(.dock(.primary))
          .tint(Palette.primaryInk)
        } others: {
          Button {
            submit(.continue)
          } label: {
            Label("Continue anyway (^[\(remainingCount) server](inflect: true))", image: .play)
          }
          .buttonStyle(.dock(.danger))
          .tint(Palette.danger)
        }
      } else {
        DockActions {
          Button {
            submit(.continue)
          } label: {
            Label("Continue on remaining \(remainingCount)", image: .check)
          }
          .buttonStyle(.dock(.primary))
          .tint(Palette.primaryInk)
        } others: {
          Button {
            submit(.stop)
          } label: {
            Label {
              Text("Abort (\(remainingCount) skipped)")
            } icon: {
              Image(icon: .close).foregroundStyle(Palette.dangerStrong)
            }
          }
          .buttonStyle(.dock(.secondary))
          .tint(Palette.ink)
        }
      }
    }
  }

  private func submit(_ decision: SshRolloutDecision) {
    answered += 1
    answerer.sshRollout(entry.id, decision: decision)
  }
}
