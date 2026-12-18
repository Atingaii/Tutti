import Foundation

/// 管理单台主机远程更新的客户端状态机：
/// 负责追踪点击后的瞬时提交态、主机推送的全生命周期状态，以及重启安装期间的断连与重连和解。
public struct HostUpdateTracker: Hashable, Sendable {
  /// 客户端已发出 RPC、尚未收到响应或状态推进时的瞬时操作类型。
  public enum PendingAction: Hashable, Sendable {
    case downloading
    case restarting
    case confirming(UpdateConfirmationAction)
    case cancelling
  }

  /// 主机因安装更新而重启的跨断连会话上下文。
  public struct RestartSession: Hashable, Sendable {
    /// 重启前主机正在运行的版本号。
    public var fromVersion: String
    /// 本次预期升级到的目标版本号（若主机已提供）。
    public var targetVersion: String?
    /// 进入重启阶段的时间。
    public var startedAt: Date
    /// 是否已经历了主机关闭导致的连接断开。
    public var sawDisconnect: Bool
    /// 关联的更新请求 ID。
    public var requestId: String?

    public init(
      fromVersion: String, targetVersion: String? = nil, startedAt: Date, sawDisconnect: Bool = false,
      requestId: String? = nil
    ) {
      self.fromVersion = fromVersion
      self.targetVersion = targetVersion
      self.startedAt = startedAt
      self.sawDisconnect = sawDisconnect
      self.requestId = requestId
    }
  }

  /// 重启重连后确认主机版本号已升级的完成记录。
  public struct CompletedUpdate: Hashable, Sendable {
    public var fromVersion: String
    public var toVersion: String
    public var completedAt: Date

    public init(fromVersion: String, toVersion: String, completedAt: Date) {
      self.fromVersion = fromVersion
      self.toVersion = toVersion
      self.completedAt = completedAt
    }
  }

  /// 主机最近一次上报的更新状态。
  public private(set) var status: HostUpdateStatus?
  /// 正在飞行中的客户端操作，用于立即给出反馈，避免点击后界面僵死。
  public private(set) var pendingAction: PendingAction?
  /// 处于安装重启过程中的跟踪会话，用于优雅处理预期断连与重连和解。
  public private(set) var restartSession: RestartSession?
  /// 主机重启升级成功后保留的一次性完成提示。
  public private(set) var completedUpdate: CompletedUpdate?

  /// 默认判定重启耗时过长的超时阈值（5 分钟）。
  public static let defaultRestartTimeout: TimeInterval = 300

  public init(
    status: HostUpdateStatus? = nil, pendingAction: PendingAction? = nil, restartSession: RestartSession? = nil,
    completedUpdate: CompletedUpdate? = nil
  ) {
    self.status = status
    self.pendingAction = pendingAction
    self.restartSession = restartSession
    self.completedUpdate = completedUpdate
  }

  /// 当前是否正处于更新重启安装流程中（包括已发重启指令、正在重启、以及重启引发的预期断连期）。
  public var isRestarting: Bool {
    restartSession != nil || status?.effectivePhase == .restarting
  }

  /// 判断重启等待是否超过指定阈值。
  public func isRestartTimedOut(now: Date = .now, threshold: TimeInterval = Self.defaultRestartTimeout) -> Bool {
    guard let restartSession else { return false }
    return now.timeIntervalSince(restartSession.startedAt) >= threshold
  }

  /// 用户点击更新相关按钮时立即记录瞬时操作，消除网络往返前的无反馈空白。
  public mutating func beginAction(_ action: PendingAction) {
    pendingAction = action
    completedUpdate = nil
  }

  /// RPC 返回后结算瞬时操作，并立即应用同步返回的最新状态（同时兼容旧版主机返回 `nil`）。
  public mutating func finishAction(
    returnedStatus: HostUpdateStatus?, expectedRestart: Bool = false, now: Date = .now
  ) {
    pendingAction = nil
    if let returnedStatus {
      apply(status: returnedStatus, now: now)
    } else if expectedRestart, let currentStatus = status {
      // 旧版主机调用 `updates.restart` 只返回 null，提前建立重启会话以平滑承接随后的断连。
      startRestartSession(
        fromVersion: currentStatus.current, targetVersion: currentStatus.targetVersion,
        requestId: currentStatus.requestId, now: now)
    }
  }

  /// RPC 抛出错误时清理瞬时操作态。
  public mutating func failAction() {
    pendingAction = nil
  }

  /// 应用主机通过 RPC 返回或 `updates.changed` 推送的最新更新状态。
  public mutating func apply(status next: HostUpdateStatus, now: Date = .now) {
    status = next
    pendingAction = nil
    let phase = next.effectivePhase

    if phase == .restarting {
      completedUpdate = nil
      startRestartSession(
        fromVersion: next.current, targetVersion: next.targetVersion, requestId: next.requestId, now: now)
      return
    }

    // 正在等待重启安装的主机重新发来非重启态时，根据版本号判断是否已升级成功或中止回退。
    if let session = restartSession {
      if next.current != session.fromVersion || next.updatedFrom == session.fromVersion {
        restartSession = nil
        completedUpdate = CompletedUpdate(fromVersion: session.fromVersion, toVersion: next.current, completedAt: now)
      } else if phase != .accepted {
        // 仍为旧版本且退出重启阶段（例如取消、失败、等待确认或回到就绪），清理重启会话以显示真实状态。
        restartSession = nil
      }
    }
  }

  /// 连接状态变更时更新重启会话（断开时标记预期断连并清理瞬时提交态，绝不抹除最后一次状态）。
  public mutating func connectionChanged(connected: Bool, now: Date = .now) {
    guard !connected else { return }
    pendingAction = nil
    if var session = restartSession {
      session.sawDisconnect = true
      restartSession = session
    } else if let currentStatus = status, currentStatus.effectivePhase == .restarting {
      restartSession = RestartSession(
        fromVersion: currentStatus.current, targetVersion: currentStatus.targetVersion, startedAt: now,
        sawDisconnect: true, requestId: currentStatus.requestId)
    }
  }

  /// 主机重新连接并读取完 `host.info` 与 `updates.status` 后的状态和解。
  public mutating func reconciledAfterReconnect(
    detailsVersion: String?, status nextStatus: HostUpdateStatus?, now: Date = .now
  ) {
    if let nextStatus {
      apply(status: nextStatus, now: now)
      return
    }
    guard let session = restartSession, let detailsVersion, !detailsVersion.isEmpty else { return }
    if detailsVersion != session.fromVersion {
      restartSession = nil
      completedUpdate = CompletedUpdate(
        fromVersion: session.fromVersion, toVersion: detailsVersion, completedAt: now)
      if status?.current == session.fromVersion || status?.effectivePhase == .restarting {
        status = HostUpdateStatus(
          state: .idle(checkedAt: nil), current: detailsVersion, mode: status?.mode ?? "install",
          updatedFrom: session.fromVersion, phase: .idle)
      }
    }
  }

  /// 主动清除一次性升级完成横幅（如用户关闭提示或重新发起检查更新）。
  public mutating func dismissCompletedUpdate() {
    completedUpdate = nil
  }

  private mutating func startRestartSession(
    fromVersion: String, targetVersion: String?, requestId: String?, now: Date
  ) {
    if var existing = restartSession, existing.fromVersion == fromVersion {
      if existing.targetVersion == nil { existing.targetVersion = targetVersion }
      if existing.requestId == nil { existing.requestId = requestId }
      restartSession = existing
    } else {
      restartSession = RestartSession(
        fromVersion: fromVersion, targetVersion: targetVersion, startedAt: now, sawDisconnect: false,
        requestId: requestId)
    }
  }
}
