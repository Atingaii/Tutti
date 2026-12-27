import KettuKit
import SwiftUI

struct LimitGauge: View {
  let window: CardWindow
  var compactOnly = false
  /// 可选显式指定展示模式；默认跟随全局 `PlanLimitDisplayMode` 设置。
  var displayMode: PlanLimitDisplayMode?
  @AppStorage(PlanLimitDisplayMode.storageKey) private var storedDisplayMode = PlanLimitDisplayMode.used

  private var resolvedDisplayMode: PlanLimitDisplayMode {
    displayMode ?? storedDisplayMode
  }

  var body: some View {
    let full = window.limit.barName
    let short = window.limit.lengthName
    let presentation = ComposerLimitGaugePresentation(window: window, mode: resolvedDisplayMode)
    HStack(spacing: 5) {
      LimitRing(window: window, size: 15, width: 2.3, showRemaining: presentation.showRemaining)
      if compactOnly {
        percentText(presentation.formattedPercent).fixedSize()
      } else {
        ViewThatFits(in: .horizontal) {
          label(short, percent: presentation.formattedPercent)
          percentText(presentation.formattedPercent).fixedSize()
          percentText(presentation.formattedPercent)
        }
      }
    }
    .frame(minHeight: 34)
    .contentShape(Rectangle())
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(accessibilityLabel(full: full, presentation: presentation))
  }

  private func label(_ name: String, percent: String) -> some View {
    Text("\(Text(verbatim: name).foregroundStyle(.tertiary)) \(Text(verbatim: percent))")
      .monospacedDigit()
      .fixedSize()
  }

  private func percentText(_ percent: String) -> some View {
    Text(verbatim: percent).monospacedDigit().lineLimit(1)
  }

  /// 生成与当前已用/剩余模式一致的旁白无障碍文案。
  private func accessibilityLabel(full: String, presentation: ComposerLimitGaugePresentation) -> Text {
    switch presentation.mode {
    case .used:
      Text("\(full) limit, \(presentation.shownPercent)% used")
    case .left:
      Text("\(full) limit, \(presentation.shownPercent)% left")
    }
  }
}

struct TrayConnectionBadge: View {
  let signal: HostSignal

  private var foreground: Color {
    switch signal {
    case .connecting: Palette.primaryInk
    case .reconnecting: Palette.warning
    case .offline: Palette.ink3
    case .failed: Palette.danger
    case .online: Palette.online
    }
  }

  private var background: Color {
    switch signal {
    case .connecting: Palette.primaryBg
    case .reconnecting: Palette.warningTint
    case .offline: Palette.selected
    case .failed: Palette.dangerTint
    case .online: Palette.successTint
    }
  }

  var body: some View {
    HStack(spacing: 6) {
      ConnectionMark(signal: signal, size: 7)
      Text(verbatim: signal.name)
        .font(.system(size: 11.5, weight: .semibold))
        .lineLimit(1)
    }
    .foregroundStyle(foreground)
    .padding(.leading, 7)
    .padding(.trailing, 8)
    .frame(height: 22)
    .background(background, in: Capsule())
    .fixedSize()
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text(verbatim: signal.name))
  }
}

/// 悬浮在输入框托盘上方的提示条卡片（如等待回答、限额切换提示、离线待发消息），
/// 采用四周连续圆角并与下方输入托盘保持 8pt 间距，避免与托盘 30pt 液态玻璃圆角冲突。
struct ComposerTab<Content: View>: View {
  @ViewBuilder var content: Content
  private let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)

  var body: some View {
    HStack(spacing: 7) { content }
      .font(.system(size: 13))
      .padding(.leading, 12)
      .padding(.trailing, 8)
      .padding(.vertical, 4)
      .frame(minHeight: 38)
      .raised(.card, in: shape)
      .padding(.horizontal, 12)
      .padding(.bottom, 8)
  }
}

/// Violet words with a light running through them, as Ultracode is written while it is on. The
/// light runs in Core Animation, so the words cost the app nothing on each frame.
struct ShimmerText: View {
  let text: Text
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    text.foregroundStyle(Palette.ultra)
      .overlay {
        if !reduceMotion {
          ShimmerLight()
            .mask { text }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
      }
  }
}

/// The light of `ShimmerText`: a band half as wide as the words that crosses them every 2.2 s,
/// each in step with the others.
private struct ShimmerLight: UIViewRepresentable {
  func makeUIView(context: Context) -> ShimmerLightView { ShimmerLightView() }
  func updateUIView(_ view: ShimmerLightView, context: Context) {}
}

private final class ShimmerLightView: UIView {
  private let band = CAGradientLayer()
  /// The width the running animation was made for.
  private var runWidth: CGFloat?

  override init(frame: CGRect) {
    super.init(frame: frame)
    isUserInteractionEnabled = false
    band.startPoint = CGPoint(x: 0, y: 0.5)
    band.endPoint = CGPoint(x: 1, y: 0.5)
    layer.addSublayer(band)
    paint()
    registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: ShimmerLightView, _: UITraitCollection) in
      view.paint()
    }
  }

  required init?(coder: NSCoder) { nil }

  private func paint() {
    let light = UIColor(hex: traitCollection.userInterfaceStyle == .dark ? 0xFAF5FF : 0xE9D5FF)
    band.colors = [light.withAlphaComponent(0).cgColor, light.cgColor, light.withAlphaComponent(0).cgColor]
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    band.bounds = CGRect(x: 0, y: 0, width: bounds.width * 0.5, height: bounds.height)
    band.position = CGPoint(x: -bounds.width * 0.5, y: bounds.midY)
    CATransaction.commit()
    if runWidth != bounds.width { run() }
  }

  override func didMoveToWindow() {
    super.didMoveToWindow()
    run()
  }

  /// From just before the words to just after them, at the phase the clock gives, so every light on
  /// screen is at the same point.
  private func run() {
    band.removeAnimation(forKey: "light")
    runWidth = nil
    guard window != nil, bounds.width > 0 else { return }
    runWidth = bounds.width
    let move = CABasicAnimation(keyPath: "position.x")
    move.fromValue = -bounds.width * 0.5
    move.toValue = bounds.width * 1.5
    move.duration = 2.2
    move.repeatCount = .infinity
    move.isRemovedOnCompletion = false
    move.beginTime =
      band.convertTime(CACurrentMediaTime(), from: nil)
      - Date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 2.2)
    // A slow sweep gains nothing from more than 60 Hz on a ProMotion screen.
    move.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
    band.add(move, forKey: "light")
  }
}

/// An option's choices on the kit's small segmented control.
struct SegmentPicker: View {
  let choices: [ConfigOption.Choice]
  let selected: String?
  let pick: (String) -> Void

  var body: some View {
    Segmented(
      selection: Binding(get: { selected ?? "" }, set: { pick($0) }), options: choices.map(\.value), small: true
    ) { value in
      Text(Self.short(choices.first { $0.value == value }?.name ?? value))
    }
  }

  /// Five segments share the card's width, so the one long name is cut as the desktop cuts it.
  private static func short(_ name: String) -> String { name == "Medium" ? "Med" : name }
}

/// A row in one of the composer's cards: its pressed ground is the desktop's hover.
struct MenuCardRowStyle: ButtonStyle {
  var lifted = false
  @Environment(\.isEnabled) private var isEnabled

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .background(
        configuration.isPressed || lifted ? Palette.selected : .clear,
        in: RoundedRectangle(cornerRadius: 9, style: .continuous)
      )
      .opacity(isEnabled ? 1 : 0.45)
      .contentShape(Rectangle())
  }
}

/// A control in the composer's row (`.cchip`): 34 points high and without a fill, as on the
/// desktop; the sunk gray shows only while it is pressed or its menu is open. `filled` is kept for
/// callers and draws the same.
struct ComposerChipStyle: ButtonStyle {
  var filled = false
  var open = false
  var inset: CGFloat = 8

  func makeBody(configuration: Configuration) -> some View {
    let active = configuration.isPressed || open
    let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
    configuration.label
      .font(.system(size: 14))
      .foregroundStyle(Palette.threadText)
      .lineLimit(1)
      .padding(.horizontal, inset)
      .frame(height: 34)
      .background(active ? Palette.subtle : .clear, in: shape)
      .contentShape(shape)
  }
}

/// What the model button shows: the agent's mark, where the model comes from, the model with a speed
/// indicator while a faster tier is active (a blue bolt for legacy boolean Fast mode, or a tinted
/// Fast / Ultrafast badge for `service-tier`), then the effort or Ultracode.
struct ModelChipLabel: View {
  private let agentId: String
  private let online: Bool
  private let role: String?
  private let title: ModelTitle
  private let effortName: String?
  private let speed: ActiveSpeed?
  private let ultra: Bool

  /// `provider` serves the model, nil for the agent's own. `role` is what a session is being started
  /// as, before the model: "Reviewer \u{00B7} Opus". `hideOfficialModel` leaves the agent's own
  /// model, effort and speed out, for when its account is turned off.
  init(
    host: HostModel, agentId: String, options: [ConfigOption], provider: SessionProviderView? = nil,
    online: Bool = true, role: String? = nil, hideOfficialModel: Bool = false
  ) {
    self.agentId = agentId
    self.online = online
    self.role = role
    let shown = hideOfficialModel && provider == nil ? [] : options
    title =
      host.modelTitle(shown, provider: provider, agentId: agentId) ?? ModelTitle(name: host.agentName(agentId))
    effortName = shown.first { $0.category == .thoughtLevel && !$0.isBoolean }?.shownEffortName
    speed = provider == nil ? shown.activeSpeed : nil
    ultra = ComposerOptions.ultracodeOn(shown)
  }

  /// The button for VoiceOver, with all of what the row may have to cut.
  var words: Text {
    let details = [title.words, speed?.label, ultra ? nil : effortName].compactMap(\.self).filter { !$0.isEmpty }
    return Text("Model, \(details.joined(separator: ", "))")
  }

  var body: some View {
    HStack(spacing: 6) {
      AgentMark(agentId, size: 16).opacity(online ? 1 : 0.45)
      if let role { Text("\(Text(verbatim: role).fontWeight(.medium).foregroundStyle(Palette.ink)) \u{00B7}") }
      OriginLead(origin: title.origin, quiet: Palette.threadMuted) { whole in
        if let speed, speed.isSelect {
          if whole {
            ViewThatFits(in: .horizontal) {
              row(speed, effort: effortName, compact: false)
              row(speed, effort: effortName, compact: true)
            }
          } else {
            row(speed, effort: nil, compact: true)
          }
        } else {
          row(effort: whole ? effortName : nil)
        }
      }
      Image(icon: .chevronDown).font(Typography.icon(14)).foregroundStyle(Palette.threadFaint)
    }
    .lineLimit(1)
  }

  private var model: Text { Text(verbatim: title.name).fontWeight(.medium).foregroundStyle(Palette.ink) }

  @ViewBuilder private func row(effort: String?) -> some View {
    let bolt = Text(Image(icon: .bolt)).font(Typography.icon(14)).foregroundStyle(Palette.control)
    let name = speed == nil ? model : Text("\(model) \(bolt)")
    if ultra {
      HStack(spacing: 6) {
        name
        ShimmerText(text: Text("Ultracode").fontWeight(.medium)).lineLimit(1).layoutPriority(1)
      }
    } else if let effort {
      Text("\(name) \(Text(verbatim: effort).foregroundStyle(Palette.threadMuted))")
    } else {
      name
    }
  }

  private func row(_ speed: ActiveSpeed, effort: String?, compact: Bool) -> some View {
    HStack(spacing: 5) {
      if compact {
        model.lineLimit(1)
      } else {
        model.fixedSize()
      }
      SpeedBadge(speed: speed, compact: compact)
      if ultra {
        ShimmerText(text: Text("Ultracode").fontWeight(.medium))
          .lineLimit(1)
          .fixedSize(horizontal: !compact, vertical: false)
          .layoutPriority(1)
      } else if let effort {
        let label = Text(verbatim: effort).foregroundStyle(Palette.threadMuted)
        if compact {
          label.lineLimit(1)
        } else {
          label.fixedSize()
        }
      }
    }
  }
}

/// A compact speed-tier badge on the composer's model button: blue for Fast and amber for
/// Ultrafast, matching the desktop picker's badge tones.
private struct SpeedBadge: View {
  let speed: ActiveSpeed
  var compact = false

  var body: some View {
    let fg = speed.isUltrafast ? Palette.warning : Palette.control
    let bg = speed.isUltrafast ? Palette.warning.opacity(0.14) : Palette.control.opacity(0.12)
    Group {
      if compact && !speed.isUltrafast {
        Image(icon: .bolt)
          .font(Typography.icon(14))
          .foregroundStyle(fg)
      } else {
        HStack(spacing: 2.5) {
          Image(icon: .bolt)
            .font(Typography.icon(11))
          if !compact {
            Text(verbatim: speed.label)
              .font(Typography.scaled(11, .medium, relativeTo: .caption2))
              .fixedSize()
          }
        }
        .foregroundStyle(fg)
        .padding(.horizontal, compact ? 4 : 5)
        .frame(height: 18)
        .background(bg, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
      }
    }
    .accessibilityHidden(true)
  }
}

/// Reading an agent's options the way the composer and its menus need them.
enum ComposerOptions {
  static func ultracode(_ options: [ConfigOption]) -> ConfigOption? {
    options.first { $0.isBoolean && ($0.id == "__ultracode" || $0.name.lowercased().contains("ultracode")) }
  }

  static func ultracodeOn(_ options: [ConfigOption]) -> Bool {
    ultracode(options)?.isBooleanOn == true
  }
}
