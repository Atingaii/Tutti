import Foundation

/// Layout priority tiers and accessibility formatting for the composer footer's leading place row.
///
/// Within the outer tray row, status and metric pills keep higher priority than the flexible place
/// block so context usage and cache alerts never clip. Inside the place block, the project folder
/// name takes precedence over the host name so narrow widths and cache-alert states truncate the
/// computer name first and keep the project folder readable.
public enum ComposerTrayPlaceLayout {
  /// Priority of the flexible gap separating the leading place block from trailing status items.
  public static let spacerPriority: Double = -1
  /// Priority of the leading place block inside the outer tray row.
  public static let placePriority: Double = 0
  /// Priority of the Bot managed-projects button inside the outer tray row (above host, below metrics).
  public static let botProjectsPriority: Double = 0.5
  /// Priority of the trailing online metrics group (plan limits, cache alert, context usage).
  public static let metricsPriority: Double = 1
  /// Priority of the trailing offline/reconnecting connection badge.
  public static let connectionBadgePriority: Double = 2

  /// Priority of the computer name inside the leading place block (truncates first when tight).
  public static let hostNamePriority: Double = 0
  /// Priority of the project folder name inside the leading place block (stays readable over host name).
  public static let projectNamePriority: Double = 1
  /// Priority of fixed-size host and folder icons so they never compress.
  public static let iconPriority: Double = 2

  /// Formats a concise VoiceOver label combining the computer name and project name.
  public static func accessibilityLabel(hostName: String, projectName: String?) -> String {
    let trimmedHost = hostName.trimmingCharacters(in: .whitespacesAndNewlines)
    let trimmedProject = projectName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    switch (trimmedHost.isEmpty, trimmedProject.isEmpty) {
    case (false, false):
      return "\(trimmedHost), \(trimmedProject)"
    case (false, true):
      return trimmedHost
    case (true, false):
      return trimmedProject
    case (true, true):
      return ""
    }
  }

  /// 判断输入托盘底部栏（主机名、项目、上下文等）是否应当折叠隐藏。
  /// 接入键盘观察器时，仅在底部真实存在停靠软键盘时折叠，避免 Face ID 认证弹窗或外接键盘下焦点滞留导致无键盘却误隐藏底栏。
  public static func shouldFoldTray(keyboardVisible: Bool?, focused: Bool) -> Bool {
    keyboardVisible ?? focused
  }

  /// 在空间受限时为「电脑名」与「项目名」分配宽度：
  /// 两者总和放得下时均保持自然宽度；超宽时优先压缩电脑名以保留项目名完整可读，
  /// 但仍为电脑名保底不超过 `hostMinShare` 比例（默认 38%）的合理宽度，避免被超长项目名挤压成单个残字。
  public static func allocatePlaceWidths(
    availableWidth: Double,
    spacing: Double,
    hostNaturalWidth: Double,
    projectNaturalWidth: Double,
    hostMinShare: Double = 0.38
  ) -> (host: Double, project: Double) {
    let budget = max(0, availableWidth - max(0, spacing))
    let w0 = max(0, hostNaturalWidth)
    let w1 = max(0, projectNaturalWidth)
    if w0 + w1 <= budget {
      return (w0, w1)
    }
    let clampedShare = min(max(hostMinShare, 0), 0.5)
    let hostFloor = min(w0, (budget * clampedShare).rounded(.down))
    if w1 <= budget - hostFloor {
      return (max(0, budget - w1), w1)
    }
    return (hostFloor, max(0, budget - hostFloor))
  }
}

/// 输入托盘底部限额指示器（`LimitGauge`）的纯展示状态，统一依据 `PlanLimitDisplayMode` 计算圆环填充与百分比文案。
public struct ComposerLimitGaugePresentation: Equatable, Sendable {
  /// 当前生效的额度展示模式（已用 / 剩余）。
  public let mode: PlanLimitDisplayMode
  /// 当前模式下展示的整数百分比（0...100）。
  public let shownPercent: Int
  /// 当前模式下展示的格式化百分比文本（如 `"72%"` 或 `"28%"`）。
  public let formattedPercent: String
  /// 当前模式下圆环的归一化填充比例（0.0...1.0）。
  public let ringShare: Double
  /// 圆环是否按剩余额度方向填充。
  public let showRemaining: Bool
  /// 告警级别，始终由已用比例决定，不随已用/剩余模式反转。
  public let level: PlanLimit.Level

  /// 根据套餐限额窗口与全局展示模式生成指示器状态。
  public init(window: CardWindow, mode: PlanLimitDisplayMode) {
    self.mode = mode
    self.shownPercent = window.shownPercent(in: mode)
    self.formattedPercent = window.formattedPercent(in: mode)
    self.ringShare = window.shownShare(in: mode)
    self.showRemaining = mode.showsRemaining
    self.level = window.level
  }
}

/// Resolved full workspace location details displayed in the Session info sheet.
public struct SessionLocationInfo: Equatable, Sendable {
  public let hostName: String
  public let projectName: String?
  public let projectPath: String?
  public let worktreePath: String?
  public let branch: String?

  public init(
    hostName: String,
    projectName: String?,
    projectPath: String?,
    worktreePath: String?,
    branch: String?
  ) {
    self.hostName = hostName
    self.projectName = projectName
    self.projectPath = projectPath
    self.worktreePath = worktreePath
    self.branch = branch
  }

  /// Whether any location row has content worth displaying.
  public var hasAnyDetail: Bool {
    !hostName.isEmpty || projectName != nil || projectPath != nil || worktreePath != nil || branch != nil
  }

  /// Whether the project name or full project path should be shown.
  public var showsProjectDetail: Bool {
    projectName != nil || projectPath != nil
  }

  /// Whether the full project path adds detail beyond `projectName` and should render on its own line.
  public var showsSeparatePath: Bool {
    guard let projectPath, let projectName else { return false }
    return projectName != projectPath
  }

  /// Normalizes a session path for display in Session info while preserving full POSIX, Windows
  /// drive, and UNC paths and stripping redundant trailing separators outside roots.
  public static func normalizePath(_ rawPath: String) -> String {
    let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return "" }

    if trimmed.allSatisfy({ $0 == "/" }) { return "/" }
    if trimmed.allSatisfy({ $0 == "\\" }) { return trimmed.count >= 2 ? "\\\\" : "\\" }
    if trimmed.allSatisfy({ $0 == "/" || $0 == "\\" }) { return String(trimmed.first!) }

    if isWindowsDriveRoot(trimmed) {
      return String(trimmed.prefix(3))
    }

    var end = trimmed.endIndex
    while end > trimmed.startIndex {
      let prev = trimmed.index(before: end)
      let ch = trimmed[prev]
      if ch == "/" || ch == "\\" {
        end = prev
      } else {
        break
      }
    }
    return String(trimmed[..<end])
  }

  /// 提取跨平台路径的最后一级目录/文件名，同时识别 POSIX `/` 与 Windows `\` 分隔符，
  /// 避免在 iOS 上对 Windows 路径调用 `NSString.lastPathComponent` 时回退为完整绝对路径。
  public static func lastPathComponent(_ rawPath: String) -> String {
    let normalized = normalizePath(rawPath)
    guard !normalized.isEmpty else { return "" }
    return pathBasename(normalized)
  }

  /// Resolves clean host, project, worktree, and branch values for the Session info sheet.
  public static func resolve(
    hostName: String,
    projectName: String?,
    projectPath: String?,
    folderPath: String?,
    branch: String?
  ) -> SessionLocationInfo {
    let cleanHost = hostName.trimmingCharacters(in: .whitespacesAndNewlines)
    let normalizedProjectPath = projectPath.map(normalizePath).flatMap { $0.isEmpty ? nil : $0 }

    let explicitProjectName = projectName?.trimmingCharacters(in: .whitespacesAndNewlines)
    let resolvedProjectName: String?
    if let explicitProjectName, !explicitProjectName.isEmpty {
      resolvedProjectName = explicitProjectName
    } else if let normalizedProjectPath {
      resolvedProjectName = pathBasename(normalizedProjectPath)
    } else {
      resolvedProjectName = nil
    }

    let normalizedFolderPath = folderPath.map(normalizePath).flatMap { $0.isEmpty ? nil : $0 }
    let resolvedWorktreePath: String?
    if let normalizedFolderPath, normalizedFolderPath != normalizedProjectPath {
      resolvedWorktreePath = normalizedFolderPath
    } else {
      resolvedWorktreePath = nil
    }

    let cleanBranch = branch?.trimmingCharacters(in: .whitespacesAndNewlines)
    return SessionLocationInfo(
      hostName: cleanHost,
      projectName: resolvedProjectName,
      projectPath: normalizedProjectPath,
      worktreePath: resolvedWorktreePath,
      branch: cleanBranch?.isEmpty == false ? cleanBranch : nil
    )
  }

  /// Matches a Windows drive root such as `C:\`, `C:/`, or `D:\\\` with no trailing path segment.
  private static func isWindowsDriveRoot(_ path: String) -> Bool {
    guard path.count >= 3 else { return false }
    let chars = Array(path)
    guard chars[0].isASCII && chars[0].isLetter, chars[1] == ":" else { return false }
    return chars.dropFirst(2).allSatisfy { $0 == "/" || $0 == "\\" }
  }

  /// Extracts the last path component across both POSIX and Windows separators.
  private static func pathBasename(_ normalizedPath: String) -> String {
    if normalizedPath == "/" || normalizedPath == "\\" || normalizedPath == "\\\\" || isWindowsDriveRoot(normalizedPath)
    {
      return normalizedPath
    }
    if let index = normalizedPath.lastIndex(where: { $0 == "/" || $0 == "\\" }) {
      let tail = normalizedPath[normalizedPath.index(after: index)...]
      if !tail.isEmpty { return String(tail) }
    }
    return normalizedPath
  }
}
