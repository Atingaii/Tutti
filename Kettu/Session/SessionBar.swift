import KettuKit
import SwiftUI
import UIKit

/// 会话页导航栏双行居中标题：主行为会话标题与菜单下拉箭；副行按连接状态、子会话层级、
/// Git 分支/PR 或项目/电脑兜底顺次展示，确保无分支会话同样保持稳定的双行结构。
struct SessionTitleLabel: View {
  let title: String
  let branch: String?
  let pr: PullRequestRef?
  /// 无分支/PR 时展示的项目名，scratch 或无项目会话为 nil。
  var projectName: String? = nil
  /// 项目自定义图标，nil 时在副标题中回退为双色文件夹标记。
  var projectIcon: ProjectIcon? = nil
  /// 无分支/PR 时兜底展示的宿主机名称。
  var hostName: String? = nil
  /// 无项目兜底仅展示宿主机时的系统图标信息。
  var hostInfo: HostInfo? = nil
  var subagentOf: String? = nil
  var subSessionOf: String? = nil
  /// The computer while it is being reached, or just back, which the line under the title says
  /// in place of the branch.
  var connecting: HostModel? = nil
  var back = false
  /// How many clients have the session open, this one included, once another has.
  var openOn = 0
  /// When true, viewers are shown in the `AlsoOpenOnCapsule` glass pill below the title instead of inline here.
  var hideViewersInSubtitle = false
  var showViewers: (() -> Void)? = nil

  private var inlineOpenOn: Int { hideViewersInSubtitle ? 0 : openOn }

  private var showsGitSubtitle: Bool { branch != nil || pr != nil }

  private var showsContextSubtitle: Bool {
    projectName != nil || hostName != nil || inlineOpenOn > 1
  }

  var body: some View {
    VStack(spacing: 1) {
      HStack(spacing: 6) {
        Text(title)
          .font(.headline)
          .foregroundStyle(Palette.ink)
          .lineLimit(1)
        if subagentOf == nil {
          Image(icon: .chevronDown)
            .font(Typography.icon(13))
            .foregroundStyle(.secondary)
            .frame(width: Typography.iconSpace(17), height: Typography.iconSpace(17))
            .background(Palette.selected, in: Circle())
        }
      }
      if let connecting {
        HStack(spacing: 6) {
          ConnectionMark(signal: back ? .online : connecting.signal, size: 6)
          Text(verbatim: back ? String(localized: "Back online") : connecting.signalSentence).lineLimit(1)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
      } else if let subagentOf {
        Text("Sub-agent of \(subagentOf)")
          .font(.caption)
          .foregroundStyle(.secondary)
          .lineLimit(1)
      } else if let subSessionOf {
        Text("Sub-session of \(subSessionOf)")
          .font(.caption)
          .foregroundStyle(.secondary)
          .lineLimit(1)
      } else if showsGitSubtitle {
        HStack(spacing: 5) {
          if let branch {
            HStack(spacing: 4) {
              Image(icon: .branch).font(Typography.icon(12))
              Text(branch).lineLimit(1).truncationMode(.middle)
            }
          }
          if branch != nil && pr != nil {
            Text(verbatim: "·").opacity(0.5)
          }
          if let pr {
            HStack(spacing: 3) {
              Image(icon: PullRequestLook.icon(pr.state)).font(Typography.icon(13))
                .accessibilityHidden(true)
              Text(verbatim: "#\(pr.number)").fontWeight(.medium)
            }
            .foregroundStyle(PullRequestLook.color(pr.state))
            .fixedSize()
          }
          if inlineOpenOn > 1 {
            Text(verbatim: "·").opacity(0.5)
            viewersButton
          }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
      } else if showsContextSubtitle {
        HStack(spacing: 5) {
          if let projectName {
            HStack(spacing: 4) {
              ProjectIconMark(
                icon: projectIcon,
                size: 12,
                fallback: .folder(),
                defaultIconTint: Palette.ink3,
                dynamicType: false
              )
              Text(verbatim: projectName).lineLimit(1).truncationMode(.middle)
            }
          }
          if projectName != nil && hostName != nil {
            Text(verbatim: "·").opacity(0.5).fixedSize()
          }
          if let hostName {
            HStack(spacing: 4) {
              if projectName == nil, let hostInfo {
                HostIcon(hostInfo, size: 11, relativeTo: .caption)
              }
              Text(verbatim: hostName).lineLimit(1)
            }
          }
          if inlineOpenOn > 1 {
            if projectName != nil || hostName != nil {
              Text(verbatim: "·").opacity(0.5).fixedSize()
            }
            viewersButton
          }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
      }
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text(title))
    .accessibilityValue(
      subagentOf.map { Text("Sub-agent of \($0)") } ?? subSessionOf.map { Text("Sub-session of \($0)") }
        ?? Text(accessibilityValue))
  }

  private var viewersButton: some View {
    Button {
      showViewers?()
    } label: {
      HStack(spacing: 3) {
        Image(icon: .eye).font(Typography.icon(12))
        Text(openOn, format: .number).monospacedDigit()
      }
      .padding(.vertical, 6)
      .padding(.horizontal, 4)
      .contentShape(Rectangle())
      .padding(.vertical, -6)
      .padding(.horizontal, -4)
    }
    .buttonStyle(.plain)
    .fixedSize()
  }

  private var accessibilityValue: String {
    var parts: [String] = []
    if let connecting { parts.append(back ? String(localized: "Back online") : connecting.signalSentence) }
    if let branch { parts.append(branch) }
    if let pr {
      parts.append(String(localized: "Pull request \(pr.number), \(PullRequestLook.stateName(pr.state))"))
    }
    if !showsGitSubtitle {
      if let projectName { parts.append(projectName) }
      if let hostName { parts.append(hostName) }
    }
    if openOn > 1 { parts.append(String(localized: "Open on \(openOn) devices")) }
    return parts.joined(separator: ", ")
  }
}

/// A pull request's state in GitHub's own colors, as the session page draws it.
enum PullRequestLook {
  static func icon(_ state: String) -> ImageResource {
    switch state {
    case "merged": .merge
    case "closed": .prClosed
    case "draft": .prDraft
    default: .pr
    }
  }

  static func stateName(_ state: String) -> String {
    switch state {
    case "merged": String(localized: "merged")
    case "closed": String(localized: "closed")
    case "draft": String(localized: "draft")
    default: String(localized: "open")
    }
  }

  static func color(_ state: String) -> Color {
    switch state {
    case "merged": Palette.ghMerged
    case "closed": Palette.ghClosed
    case "draft": Palette.ghDraft
    default: Palette.ghOpen
    }
  }
}

/// The panel button: three dots on iPhone (opening the Workbench sheet or panel menu) and the side
/// panel icon on iPad split layouts, with a blue dot when something new landed since it was opened.
struct PanelButtonLabel: View {
  let dot: Bool
  var sidebar = false

  var body: some View {
    Image(icon: sidebar ? .panel : .more)
      .overlay(alignment: .topTrailing) {
        if dot { Circle().fill(Palette.control).frame(width: 7, height: 7).offset(x: 6, y: -7) }
      }
  }
}

/// Quick-access panel icon for the outer-display vertical bar, mirroring `PanelButtonLabel`'s
/// subtle blue update dot when fresh changes or artifacts arrived since the panel was last opened.
struct VerticalBarPanelIcon: View {
  let icon: ImageResource
  let dot: Bool

  var body: some View {
    Image(icon: icon)
      .overlay(alignment: .topTrailing) {
        if dot { Circle().fill(Palette.control).frame(width: 7, height: 7).offset(x: 6, y: -7) }
      }
  }
}

/// Compact jump-to-latest glyph anchored at the thumb end of the outer-display vertical bar.
/// Rests subtly dimmed when already at the latest entry, and reflects `JumpState` while scrolled up.
struct VerticalBarJumpIcon: View {
  let state: JumpState
  let highlighted: Bool

  var body: some View {
    if !highlighted {
      Image(icon: .arrowDown)
        .foregroundStyle(Palette.ink3)
    } else {
      switch state {
      case .idle:
        Image(icon: .arrowDown)
          .foregroundStyle(Palette.ink)
      case .running:
        DotMatrix(phase: .chase).scaleEffect(14 / 16)
      case .waiting:
        WaitDot()
      case .newBelow:
        Image(icon: .arrowDown)
          .foregroundStyle(Palette.fox)
      case .failed:
        Text(verbatim: "!")
          .font(.system(size: 17, weight: .bold))
          .foregroundStyle(Palette.dangerStrong)
      }
    }
  }
}

/// Centered glass pill under the title naming another client that also has this session open.
struct AlsoOpenOnCapsule: View {
  let host: HostModel
  let viewers: [SessionViewer]
  let action: () -> Void

  private var primaryName: String {
    guard let first = viewers.first else { return host.displayName }
    if first.kind == "host" { return host.displayName }
    return first.name ?? String(localized: "another device")
  }

  var body: some View {
    Button(action: action) {
      HStack(spacing: 6) {
        Image(icon: .eye)
          .font(Typography.icon(14))
          .foregroundStyle(Palette.ink2)
        if viewers.count == 1 {
          Text("Also open on \(Text(verbatim: primaryName).fontWeight(.semibold).foregroundStyle(Palette.ink))")
        } else {
          Text(
            "Also open on \(Text(verbatim: primaryName).fontWeight(.semibold).foregroundStyle(Palette.ink)) +\(viewers.count - 1)"
          )
        }
        Image(icon: .chevronDown)
          .font(Typography.icon(11.5, .semibold))
          .foregroundStyle(Palette.ink3)
      }
      .font(Typography.scaled(13, relativeTo: .footnote))
      .foregroundStyle(Palette.ink2)
      .lineLimit(1)
      .padding(.horizontal, 12)
      .frame(height: 32)
      .kettuGlass(in: Capsule())
      .contentShape(Capsule())
    }
    .buttonStyle(.plain)
    .padding(.horizontal, 16)
    .accessibilityLabel(Text("Open on \(viewers.count + 1) devices"))
    .accessibilityHint(Text("Shows devices with this session open"))
  }
}

/// Centered pill under the title identifying a watch-only Bot work session and linking to its Bot chat.
struct BotWorkHeaderPill: View {
  let bot: BotView?
  let botName: String
  let homeHost: HostModel
  let openBotChat: (() -> Void)?

  var body: some View {
    Button {
      openBotChat?()
    } label: {
      HStack(spacing: 7) {
        if let bot {
          BotAvatarView(
            avatar: bot.avatar, size: 18, status: bot.status, host: homeHost, botId: bot.id,
            fallbackName: bot.name, ground: Palette.card
          )
        } else {
          Image(icon: .bot)
            .font(Typography.icon(13))
            .foregroundStyle(Palette.ink2)
        }
        Text(
          "Bot work · \(Text(verbatim: botName).fontWeight(.semibold).foregroundStyle(Palette.ink)) runs this session"
        )
        .lineLimit(1)
        if openBotChat != nil {
          Image(icon: .chevronRight)
            .font(Typography.icon(11.5, .semibold))
            .foregroundStyle(Palette.ink3)
        }
      }
      .font(Typography.scaled(12.5, relativeTo: .caption))
      .foregroundStyle(Palette.ink2)
      .padding(.horizontal, 12)
      .frame(height: 32)
      .kettuGlass(in: Capsule())
      .contentShape(Capsule())
    }
    .buttonStyle(.plain)
    .disabled(openBotChat == nil)
    .padding(.horizontal, 16)
    .accessibilityLabel(Text("Bot work, \(botName) runs this session"))
  }
}

/// 方案 C：44pt 正圆液态玻璃返回按钮 + 右上角带底色切口环的狐狸橙待处理计数角标。
/// 恒定占用 44pt 栏宽，与右侧面板圆钮左右对称，不压缩中间标题空间。
struct SessionBackButton: View {
  /// 其他会话等待处理的计数（> 0 时展示角标，超过 99 折算为 99+）。
  let count: Int
  let action: () -> Void

  /// 角标文案：两位数以内显示精确数字，超过 99 显示 99+。
  private var badgeText: String {
    count > 99 ? "99+" : count.formatted()
  }

  /// 按位数微调右上角水平偏移（已计入 2pt 切口外环尺寸），避免压住返回箭头。
  private var badgeOffsetX: CGFloat {
    if count > 99 { return 12 }
    if count >= 10 { return 9 }
    return 6
  }

  var body: some View {
    GlassButton(action: action) {
      Image(icon: .back)
        .font(Typography.icon(21, .medium))
        .offset(x: -1)
        .frame(width: 44, height: 44)
    }
    .overlay(alignment: .topTrailing) {
      if count > 0 {
        Text(verbatim: badgeText)
          .font(Typography.scaled(11.5, .semibold, relativeTo: .caption2))
          .monospacedDigit()
          .foregroundStyle(.white)
          .padding(.horizontal, 5.5)
          .frame(minWidth: 19, minHeight: 19)
          .background(Palette.attDot, in: Capsule())
          .padding(2)
          .background(Palette.app, in: Capsule())
          .shadow(color: Palette.attDot.opacity(0.24), radius: 2, y: 1)
          .offset(x: badgeOffsetX, y: -4)
          .allowsHitTesting(false)
          .accessibilityHidden(true)
      }
    }
    .accessibilityLabel(Text("Back"))
    .accessibilityValue(count > 0 ? Text("\(count) waiting for you") : Text(""))
  }
}

/// 隐藏系统返回按钮时，保活 `UINavigationController` 原生边缘侧滑与 iOS 26 全屏侧滑返回手势。
/// 仅在当前页面位于导航栈非根层且未展开遮罩浮层时放行，离页或关闭时无损还原原 delegate。
struct InteractivePopEnabler: UIViewControllerRepresentable {
  /// 是否需要接管并保活侧滑返回（仅当隐藏了系统返回按钮时开启）。
  let enabled: Bool
  /// 当前界面交互状态是否允许触发侧滑返回（展开顶部菜单或计划浮卡时暂禁）。
  let allowPop: Bool

  func makeCoordinator() -> Coordinator {
    Coordinator()
  }

  func makeUIViewController(context: Context) -> HostController {
    let controller = HostController()
    controller.coordinator = context.coordinator
    context.coordinator.update(enabled: enabled, allowPop: allowPop, host: controller)
    return controller
  }

  func updateUIViewController(_ uiViewController: HostController, context: Context) {
    uiViewController.coordinator = context.coordinator
    context.coordinator.update(enabled: enabled, allowPop: allowPop, host: uiViewController)
  }

  static func dismantleUIViewController(_ uiViewController: HostController, coordinator: Coordinator) {
    coordinator.restore()
  }

  /// 零视觉透明宿主控制器，用于定位所属的 `UINavigationController` 并监听进出栈生命周期。
  final class HostController: UIViewController {
    weak var coordinator: Coordinator?

    override func viewDidLoad() {
      super.viewDidLoad()
      view.isUserInteractionEnabled = false
      view.backgroundColor = .clear
    }

    override func didMove(toParent parent: UIViewController?) {
      super.didMove(toParent: parent)
      coordinator?.sync(host: self)
    }

    override func viewDidAppear(_ animated: Bool) {
      super.viewDidAppear(animated)
      coordinator?.setVisible(true, host: self)
    }

    override func viewDidDisappear(_ animated: Bool) {
      super.viewDidDisappear(animated)
      coordinator?.setVisible(false, host: self)
    }
  }

  /// 弱持有原始手势代理的拦截器，确保多级进出栈互不干扰且绝不在根页面误触发侧滑。
  final class Coordinator: NSObject, UIGestureRecognizerDelegate {
    private struct SavedRecognizer {
      weak var recognizer: UIGestureRecognizer?
      weak var originalDelegate: (any UIGestureRecognizerDelegate)?
    }

    private var enabled = false
    private var allowPop = true
    private var disappeared = false
    private weak var host: UIViewController?
    private weak var navigationController: UINavigationController?
    private var saved: [SavedRecognizer] = []

    func update(enabled: Bool, allowPop: Bool, host: UIViewController) {
      self.enabled = enabled
      self.allowPop = allowPop
      self.host = host
      sync(host: host)
    }

    func setVisible(_ visible: Bool, host: UIViewController) {
      disappeared = !visible
      self.host = host
      if visible {
        sync(host: host)
      } else {
        restore()
      }
    }

    func sync(host: UIViewController) {
      self.host = host
      guard enabled, !disappeared, let nav = host.navigationController, isInTopController(of: nav, host: host) else {
        restore()
        return
      }
      if navigationController !== nav {
        restore()
        navigationController = nav
      }
      for recognizer in popRecognizers(of: nav) {
        attach(recognizer)
      }
    }

    func restore() {
      for entry in saved {
        if let recognizer = entry.recognizer, recognizer.delegate === self {
          recognizer.delegate = entry.originalDelegate
        }
      }
      saved.removeAll()
      navigationController = nil
    }

    isolated deinit {
      restore()
    }

    /// 收集当前导航控制器支持的返回手势（含边缘侧滑与 iOS 26+ 全屏内容侧滑）。
    private func popRecognizers(of nav: UINavigationController) -> [UIGestureRecognizer] {
      var list: [UIGestureRecognizer] = []
      if let edge = nav.interactivePopGestureRecognizer {
        list.append(edge)
      }
      if #available(iOS 26.0, *), let content = nav.interactiveContentPopGestureRecognizer {
        list.append(content)
      }
      return list
    }

    /// 首次接管某个手势时记录其原始 delegate，随后切换为当前协调器并启用手势。
    private func attach(_ recognizer: UIGestureRecognizer) {
      if !saved.contains(where: { $0.recognizer === recognizer }) {
        let original = recognizer.delegate === self ? nil : recognizer.delegate
        saved.append(SavedRecognizer(recognizer: recognizer, originalDelegate: original))
      }
      recognizer.isEnabled = true
      recognizer.delegate = self
    }

    /// 判断宿主控制器是否隶属于导航栈顶页面，防止压入下级子页后错误接管手势。
    private func isInTopController(of nav: UINavigationController, host: UIViewController) -> Bool {
      guard let top = nav.topViewController else { return false }
      var cursor: UIViewController? = host
      while let current = cursor {
        if current === top { return true }
        cursor = current.parent
      }
      return false
    }

    /// 查找指定手势对应的原始代理，用于转发除 `shouldBegin` 外的系统手势冲突仲裁规则。
    private func originalDelegate(for gestureRecognizer: UIGestureRecognizer) -> (any UIGestureRecognizerDelegate)? {
      saved.first(where: { $0.recognizer === gestureRecognizer })?.originalDelegate
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
      guard enabled, allowPop, !disappeared,
        let host,
        let nav = navigationController,
        nav.viewControllers.count > 1,
        isInTopController(of: nav, host: host)
      else {
        return false
      }
      return true
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
      originalDelegate(for: gestureRecognizer)?.gestureRecognizer?(gestureRecognizer, shouldReceive: touch) ?? true
    }

    func gestureRecognizer(
      _ gestureRecognizer: UIGestureRecognizer,
      shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
      originalDelegate(for: gestureRecognizer)?.gestureRecognizer?(
        gestureRecognizer,
        shouldRecognizeSimultaneouslyWith: otherGestureRecognizer
      ) ?? false
    }

    func gestureRecognizer(
      _ gestureRecognizer: UIGestureRecognizer,
      shouldRequireFailureOf otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
      originalDelegate(for: gestureRecognizer)?.gestureRecognizer?(
        gestureRecognizer,
        shouldRequireFailureOf: otherGestureRecognizer
      ) ?? false
    }

    func gestureRecognizer(
      _ gestureRecognizer: UIGestureRecognizer,
      shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
      originalDelegate(for: gestureRecognizer)?.gestureRecognizer?(
        gestureRecognizer,
        shouldBeRequiredToFailBy: otherGestureRecognizer
      ) ?? false
    }
  }
}

/// A glass capsule over the top of the thread while the host is away: which computer, since when.
struct OfflineCapsule: View {
  let host: HostModel
  let since: Date?

  var body: some View {
    let name = Text(host.displayName).fontWeight(.medium)
    HStack(spacing: 7) {
      ConnectionMark(signal: .offline)
      if let since {
        Text("\(name) is offline since \(Self.time(since))")
      } else {
        Text("\(name) is offline")
      }
    }
    .font(.footnote)
    .lineLimit(1)
    .padding(.horizontal, 12)
    .padding(.vertical, 7)
    .kettuGlass(in: Capsule())
    .padding(.horizontal, 16)
    .accessibilityElement(children: .combine)
  }

  static func time(_ date: Date) -> String {
    Calendar.current.isDateInToday(date)
      ? date.formatted(date: .omitted, time: .shortened) : date.formatted(date: .abbreviated, time: .shortened)
  }
}

/// A block of the thread rising into place when the session is entered: out of a 4 pt blur and
/// 4 pt down, 0.32 s, after `delay`. Blocks drawn later, such as earlier history, are already in place.
struct EntranceRise: ViewModifier {
  let entered: Bool
  let delay: Double

  func body(content: Content) -> some View {
    // 保留平滑的透明与位移上浮过渡，移除同时对 14 行施加动态高斯模糊造成的进页掉帧。
    content
      .opacity(entered ? 1 : 0)
      .offset(y: entered ? 0 : 4)
      .animation(.timingCurve(0.22, 1, 0.36, 1, duration: 0.28).delay(delay), value: entered)
  }
}
