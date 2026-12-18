import AppIntents
import KettuKit
import SwiftUI
import WidgetKit

/// 会话与待办全尺寸小组件：
/// - Small：顶栏状态汇总 + 最紧急 1 条焦点高亮卡（含命令代码胶囊与电脑归属）+ 优雅空闲/未连接态
/// - Medium：顶栏汇总与 + New + 焦点卡内安全快捷审批（或双条结构卡）+ 底部溢出统计
/// - Large：桌面工作台（含 + New 深链，分 Needs you / Running 两区展示并支持焦点卡内快捷审批）
/// - Lock Screen：270° 统一外弧圆形计数、带 Agent 图标与 Plan 进度条的矩形卡、单行状态文本
struct SessionsWidget: Widget {
  var body: some WidgetConfiguration {
    AppIntentConfiguration(kind: "sessions", intent: SessionsWidgetIntent.self, provider: SessionsProvider()) { entry in
      SessionsView(entry: entry)
    }
    .configurationDisplayName("Sessions")
    .description("What needs you and what runs on your computers.")
    .supportedFamilies([
      .systemSmall, .systemMedium, .systemLarge, .accessoryCircular, .accessoryRectangular, .accessoryInline,
    ])
  }
}

/// 会话小组件配置：可固定显示某台电脑的会话，留空则汇总全部电脑。
struct SessionsWidgetIntent: WidgetConfigurationIntent {
  static let title: LocalizedStringResource = "Sessions"
  static let description = IntentDescription("Show all computers or pick a specific computer.")

  @Parameter(title: "Computer") var host: SessionHostFilter?

  init() {}
}

nonisolated struct SessionsEntry: TimelineEntry {
  let date: Date
  let snapshot: SessionsSnapshot
  /// 主 App 尚未写入过快照文件。
  var empty = false
  /// 若用户按单台电脑筛选，记录该电脑名称供底栏提示。
  var filteredHostName: String?
}

/// 每分钟更新一次时间线以保持相对时间准确，主 App 写入新快照时立即刷新。
nonisolated struct SessionsProvider: AppIntentTimelineProvider {
  func placeholder(in context: Context) -> SessionsEntry {
    SessionsEntry(date: .now, snapshot: .sample(now: .now))
  }

  func snapshot(for configuration: SessionsWidgetIntent, in context: Context) async -> SessionsEntry {
    if context.isPreview {
      return SessionsEntry(date: .now, snapshot: .sample(now: .now))
    }
    return read(at: .now, host: configuration.host)
  }

  func timeline(for configuration: SessionsWidgetIntent, in context: Context) async -> Timeline<SessionsEntry> {
    let now = Date.now
    let first = read(at: now, host: configuration.host)
    let entries = (0..<60).map { minute in
      SessionsEntry(
        date: now.addingTimeInterval(Double(minute) * 60),
        snapshot: first.snapshot,
        empty: first.empty,
        filteredHostName: first.filteredHostName)
    }
    return Timeline(entries: entries, policy: .atEnd)
  }

  private func read(at date: Date, host: SessionHostFilter?) -> SessionsEntry {
    let raw = AppGroup.container.flatMap { AppGroupFile.sessions(in: $0).read() }
    let base = raw ?? SessionsSnapshot()
    let filtered = base.filtered(hostId: host?.id)
    return SessionsEntry(date: date, snapshot: filtered, empty: raw == nil, filteredHostName: host?.name)
  }
}

struct SessionsView: View {
  let entry: SessionsEntry
  @Environment(\.widgetFamily) private var family
  @Environment(\.widgetRenderingMode) private var renderingMode

  private var accented: Bool { renderingMode == .accented }

  var body: some View {
    content
      .containerBackground(for: .widget) { background }
  }

  @ViewBuilder private var content: some View {
    switch family {
    case .systemSmall:
      SmallSessions(entry: entry, accented: accented)
    case .systemLarge:
      LargeSessions(entry: entry, accented: accented)
    case .accessoryCircular:
      CircularSessions(snapshot: entry.snapshot)
    case .accessoryRectangular:
      RectangularSessions(entry: entry)
    case .accessoryInline:
      InlineSessions(snapshot: entry.snapshot)
    default:
      MediumSessions(entry: entry, accented: accented)
    }
  }

  @ViewBuilder private var background: some View {
    switch family {
    case .systemSmall, .systemMedium, .systemLarge: Palette.card
    case .accessoryInline: Color.clear
    default: AccessoryWidgetBackground()
    }
  }
}

// MARK: Small（2×2）

private struct SmallSessions: View {
  let entry: SessionsEntry
  let accented: Bool

  private var snap: SessionsSnapshot { entry.snapshot }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      // 顶栏：待处理优先，其次运行数，全空显示 Sessions
      HStack(spacing: 5) {
        if snap.needs > 0 {
          SmallHaloDot(color: accented ? .primary : Palette.attDot)
          Text("\(snap.needs) need you")
            .foregroundStyle(Palette.ink)
          Spacer(minLength: 4)
          if snap.running > 0 {
            HStack(spacing: 3) {
              DotMatrix(phase: .chase, size: 10)
              Text("\(snap.running)").monospacedDigit()
            }
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(Palette.ink3)
          }
        } else if snap.running > 0 {
          DotMatrix(phase: .chase, size: 11)
          Text("\(snap.running) running")
            .foregroundStyle(Palette.ink)
          Spacer(minLength: 4)
          Text(verbatim: "Tutti").font(.system(size: 11)).foregroundStyle(Palette.faint)
        } else {
          Image(.kettuIcon)
            .resizable()
            .frame(width: 15, height: 15)
            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
          Text("Sessions").foregroundStyle(Palette.ink)
          Spacer(minLength: 4)
          if !entry.empty {
            Link(destination: SessionsSnapshot.newSessionURL) {
              HStack(spacing: 2.5) {
                Image(icon: .plus).font(.system(size: 9.5, weight: .semibold))
                Text("New")
              }
              .font(.system(size: 10.5, weight: .semibold))
              .foregroundStyle(accented ? Palette.ink : Palette.primaryInk)
              .padding(.horizontal, 7)
              .padding(.vertical, 2.5)
              .background(accented ? Color.primary.opacity(0.12) : Palette.primaryBg, in: Capsule())
            }
          }
        }
      }
      .font(.system(size: 12.5, weight: .semibold))
      .lineLimit(1)

      if let first = snap.rows.first {
        Link(destination: first.url) {
          VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
              if let steps = first.steps {
                TaskRing(states: steps, size: 16, line: 2.2)
              } else {
                AgentMark(first.agentId ?? "", size: 15, mono: accented)
              }
              if first.waits {
                Text("Needs you")
                  .font(.system(size: 11, weight: .semibold))
                  .foregroundStyle(accented ? Palette.ink : Palette.att)
              } else if let done = first.planDone, let total = first.planTotal, total > 0 {
                Text(verbatim: "Plan \(min(done + 1, total))/\(total)")
                  .font(.system(size: 11, weight: .semibold).monospacedDigit())
                  .foregroundStyle(accented ? Palette.ink : Palette.control)
                Spacer(minLength: 2)
                PlanProgressRing(done: done, total: total, size: 13, width: 2, accented: accented)
              } else {
                Text("Running")
                  .font(.system(size: 11, weight: .semibold))
                  .foregroundStyle(Palette.ink3)
              }
            }

            Text(verbatim: first.title)
              .font(.system(size: 13, weight: .semibold))
              .foregroundStyle(Palette.ink)
              .lineLimit(2)
              .frame(maxWidth: .infinity, alignment: .leading)

            Spacer(minLength: 0)

            HStack(spacing: 4) {
              if first.isCommand == true {
                Image(icon: .terminal)
                  .font(.system(size: 10.5))
                  .foregroundStyle(first.waits && !accented ? Palette.fox : Palette.ink3)
              } else if first.isQuestion == true {
                Image(icon: .chat)
                  .font(.system(size: 10.5))
                  .foregroundStyle(accented ? Palette.ink : Palette.fox)
              } else if first.isTask && first.waits {
                Image(icon: .review)
                  .font(.system(size: 10.5))
                  .foregroundStyle(accented ? Palette.ink : Palette.fox)
              }
              Text(verbatim: first.displayLine)
                .font(
                  first.isCommand == true
                    ? .system(size: 10.5, design: .monospaced)
                    : .system(size: 11.5)
                )
                .foregroundStyle(first.isCommand == true ? Palette.ink : Palette.ink2)
                .lineLimit(1)
            }
            .padding(.horizontal, first.isCommand == true ? 6 : 0)
            .padding(.vertical, first.isCommand == true ? 3 : 0)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
              first.isCommand == true
                ? (accented ? Color.primary.opacity(0.08) : Palette.card.opacity(0.85))
                : Color.clear,
              in: RoundedRectangle(cornerRadius: 6, style: .continuous)
            )
          }
          .padding(.horizontal, 9)
          .padding(.vertical, 8)
          .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
          .background(
            cardFill(waits: first.waits),
            in: RoundedRectangle(cornerRadius: 13, style: .continuous)
          )
          .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
              .strokeBorder(first.waits && !accented ? Palette.attRing : Color.clear, lineWidth: 0.5)
          )
        }
        .padding(.top, 8)

        HStack(spacing: 4) {
          if let host = first.hostName {
            PlatformLogo(platform: first.platform, size: 10.5)
            Text(verbatim: host).lineLimit(1)
          }
          Spacer(minLength: 4)
          Text(verbatim: RelativeShort.text(first.since, now: entry.date))
            .monospacedDigit()
            .foregroundStyle(Palette.faint)
        }
        .font(.system(size: 10.5))
        .foregroundStyle(Palette.ink3)
        .padding(.top, 6)
      } else {
        SmallSessionsEmpty(empty: entry.empty, finishedToday: snap.finishedToday, accented: accented)
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
  }

  private func cardFill(waits: Bool) -> Color {
    if accented { return Color.primary.opacity(waits ? 0.14 : 0.08) }
    return waits ? Palette.attTint : Palette.subtle
  }
}

private struct SmallSessionsEmpty: View {
  let empty: Bool
  let finishedToday: Int?
  let accented: Bool

  var body: some View {
    VStack(alignment: .leading, spacing: 5) {
      Spacer(minLength: 0)
      if empty {
        Image(.kettuIcon)
          .resizable()
          .frame(width: 26, height: 26)
          .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        Text("Open Tutti")
          .font(.system(size: 14, weight: .semibold))
          .foregroundStyle(Palette.ink)
        Text("Connect a computer to see live sessions here.")
          .font(.system(size: 11.5))
          .foregroundStyle(Palette.ink3)
          .lineLimit(2)
      } else {
        Image(icon: .checkCircle)
          .font(.system(size: 22))
          .foregroundStyle(accented ? Palette.ink : Palette.ok)
        Text("All clear")
          .font(.system(size: 14, weight: .semibold))
          .foregroundStyle(Palette.ink)
          .padding(.top, 2)
        Text("Nothing needs you, and nothing runs.")
          .font(.system(size: 11.5))
          .foregroundStyle(Palette.ink3)
          .lineLimit(2)
      }
      Spacer(minLength: 0)
      if !empty, let done = finishedToday, done > 0 {
        Text("\(done) finished today")
          .font(.system(size: 10.5))
          .foregroundStyle(Palette.ink3)
          .padding(.top, 6)
          .frame(maxWidth: .infinity, alignment: .leading)
          .overlay(alignment: .top) {
            Rectangle().fill(Palette.lineSubtle).frame(height: 0.5)
          }
      }
    }
  }
}

// MARK: Medium（4×2）

private struct MediumSessions: View {
  let entry: SessionsEntry
  let accented: Bool

  private var snap: SessionsSnapshot { entry.snapshot }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      SessionsHeader(snapshot: snap, accented: accented, showNewButton: !entry.empty)

      if snap.rows.isEmpty {
        Spacer(minLength: 0)
        HStack(spacing: 12) {
          if entry.empty {
            Image(icon: .computer)
              .font(.system(size: 20))
              .foregroundStyle(Palette.ink2)
              .frame(width: 40, height: 40)
              .background(
                accented ? Color.primary.opacity(0.10) : Palette.subtle,
                in: RoundedRectangle(cornerRadius: 11, style: .continuous)
              )
          } else {
            Image(icon: .checkCircle)
              .font(.system(size: 22))
              .foregroundStyle(accented ? Palette.ink : Palette.ok)
          }
          VStack(alignment: .leading, spacing: 2) {
            Text(entry.empty ? "Open Tutti" : "All clear")
              .font(.system(size: 14.5, weight: .semibold))
              .foregroundStyle(Palette.ink)
            Text(
              entry.empty
                ? "Connect a computer to see live sessions here." : "Nothing needs you, and nothing runs."
            )
            .font(.system(size: 12))
            .foregroundStyle(Palette.ink3)
            .lineLimit(2)
          }
        }
        Spacer(minLength: 0)
      } else if let first = snap.rows.first, let notice = first.inlineNotice {
        // 焦点待审批行具备安全内联动作时，在卡片内直接展开「拒绝 / 允许一次」按钮，底部保留第二条紧凑摘要。
        SessionsActionRowCard(row: first, notice: notice, now: entry.date, accented: accented, compact: true)
          .padding(.top, 8)

        Spacer(minLength: 4)

        if snap.rows.count > 1 {
          let second = snap.rows[1]
          let more = max(0, (snap.needs + snap.running) - 2)
          Link(destination: second.url) {
            HStack(spacing: 7) {
              if let steps = second.steps {
                TaskRing(states: steps, size: 16, line: 2)
              } else {
                AgentMark(second.agentId ?? "", size: 13, mono: accented)
                  .frame(width: 20, height: 20)
                  .background(accented ? Color.primary.opacity(0.10) : Palette.card, in: Circle())
                  .overlay(Circle().strokeBorder(Palette.line, lineWidth: 0.5))
              }
              Text(verbatim: second.title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
              Spacer(minLength: 4)
              if let done = second.planDone, let total = second.planTotal, total > 0 {
                Text(verbatim: "\(min(done + 1, total))/\(total)")
                  .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                  .foregroundStyle(accented ? Palette.ink : Palette.control)
              } else if let host = second.hostName {
                Text(verbatim: "\(RelativeShort.text(second.since, now: entry.date)) · \(host)")
                  .font(.system(size: 10.5).monospacedDigit())
                  .foregroundStyle(Palette.faint)
                  .lineLimit(1)
              } else {
                Text(verbatim: RelativeShort.text(second.since, now: entry.date))
                  .font(.system(size: 10.5).monospacedDigit())
                  .foregroundStyle(Palette.faint)
                  .lineLimit(1)
              }
              if more > 0 {
                Text("+\(more)")
                  .font(.system(size: 10.5).monospacedDigit())
                  .foregroundStyle(Palette.faint)
              }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(
              accented ? Color.primary.opacity(0.08) : Palette.subtle,
              in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
          }
        } else {
          HStack {
            Text(verbatim: entry.filteredHostName ?? String(localized: "All computers"))
              .foregroundStyle(Palette.ink3)
            Spacer(minLength: 6)
            if let synced = snap.syncedAt {
              Text("Synced \(RelativeShort.clock(synced, now: entry.date))")
                .monospacedDigit()
                .foregroundStyle(Palette.faint)
            }
          }
          .font(.system(size: 10.5))
          .lineLimit(1)
        }
      } else {
        let visible = Array(snap.rows.prefix(2))
        VStack(spacing: 7) {
          ForEach(visible) { row in
            Link(destination: row.url) {
              SessionsRowCard(row: row, now: entry.date, accented: accented)
            }
          }
        }
        .padding(.top, 8)

        Spacer(minLength: 4)

        // 底栏：展示溢出活动数或当日已完成统计，保持 Medium 底部视觉饱满平衡
        HStack {
          let remaining = max(0, (snap.needs + snap.running) - visible.count)
          if remaining > 0 {
            Text("+\(remaining) more active")
              .foregroundStyle(Palette.ink3)
          } else if let done = snap.finishedToday, done > 0 {
            Text("\(done) finished today")
              .foregroundStyle(Palette.ink3)
          } else {
            Text(verbatim: entry.filteredHostName ?? String(localized: "All computers")).foregroundStyle(Palette.ink3)
          }
          Spacer(minLength: 6)
          if let synced = snap.syncedAt, remaining == 0 {
            Text("Synced \(RelativeShort.clock(synced, now: entry.date))")
              .monospacedDigit()
              .foregroundStyle(Palette.faint)
          } else {
            Text("Open")
              .fontWeight(.semibold)
              .foregroundStyle(accented ? Palette.ink : Palette.primaryInk)
          }
        }
        .font(.system(size: 11))
        .lineLimit(1)
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
  }
}

// MARK: Large（4×4 工作台看板）

private struct LargeSessions: View {
  let entry: SessionsEntry
  let accented: Bool

  private var snap: SessionsSnapshot { entry.snapshot }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      SessionsHeader(snapshot: snap, accented: accented, showNewButton: true)

      if snap.rows.isEmpty {
        Spacer(minLength: 0)
        VStack(alignment: .leading, spacing: 6) {
          if entry.empty {
            Image(.kettuIcon)
              .resizable()
              .frame(width: 34, height: 34)
              .clipShape(RoundedRectangle(cornerRadius: 8.5, style: .continuous))
            Text("Open Tutti")
              .font(.system(size: 16, weight: .semibold))
              .foregroundStyle(Palette.ink)
            Text("Open Tutti to see your sessions here.")
              .font(.system(size: 13))
              .foregroundStyle(Palette.ink3)
          } else {
            HStack(spacing: 6) {
              Image(icon: .checkCircle).font(.system(size: 20)).foregroundStyle(accented ? Palette.ink : Palette.ok)
              Text("All clear").font(.system(size: 16, weight: .semibold)).foregroundStyle(Palette.ink)
            }
            Text("Nothing needs you, and nothing runs.")
              .font(.system(size: 13))
              .foregroundStyle(Palette.ink3)
          }
        }
        Spacer(minLength: 0)
      } else {
        let waiting = snap.rows.filter(\.waits)
        let running = snap.rows.filter { !$0.waits }
        let hasInlineFirst = waiting.first?.inlineNotice != nil
        let totalCap = hasInlineFirst ? 3 : 4
        let shownWaiting = Array(waiting.prefix(running.isEmpty ? totalCap : min(2, totalCap)))
        let shownRunning = Array(running.prefix(max(1, totalCap - shownWaiting.count)))

        if !shownWaiting.isEmpty {
          SectionHeading(title: String(localized: "Needs you"), count: snap.needs)
            .padding(.top, 10)
          VStack(spacing: 6) {
            ForEach(Array(shownWaiting.enumerated()), id: \.element.id) { idx, row in
              if idx == 0, let notice = row.inlineNotice {
                SessionsActionRowCard(row: row, notice: notice, now: entry.date, accented: accented, compact: false)
              } else {
                Link(destination: row.url) {
                  SessionsRowCard(row: row, now: entry.date, accented: accented)
                }
              }
            }
          }
          .padding(.top, 5)
        }

        if !shownRunning.isEmpty {
          SectionHeading(title: String(localized: "Running"), count: snap.running)
            .padding(.top, shownWaiting.isEmpty ? 10 : 10)
          VStack(spacing: 6) {
            ForEach(shownRunning) { row in
              Link(destination: row.url) {
                SessionsRowCard(row: row, now: entry.date, accented: accented)
              }
            }
          }
          .padding(.top, 5)
        }

        Spacer(minLength: 6)
      }

      HStack(spacing: 5) {
        Image(icon: .layers).font(.system(size: 11.5)).foregroundStyle(Palette.ink3)
        if let hostName = entry.filteredHostName {
          Text(verbatim: hostName)
        } else if let online = snap.onlineHosts {
          Text("All computers · \(online) online")
        } else {
          Text("All computers")
        }
        Spacer(minLength: 6)
        if let synced = snap.syncedAt {
          Text("Synced \(RelativeShort.clock(synced, now: entry.date))")
            .monospacedDigit()
            .foregroundStyle(Palette.faint)
        }
      }
      .font(.system(size: 11))
      .foregroundStyle(Palette.ink3)
      .lineLimit(1)
      .padding(.top, 8)
      .overlay(alignment: .top) {
        Rectangle().fill(Palette.lineSubtle).frame(height: 0.5)
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
  }
}

// MARK: 共享局部结构组件（供 SessionsWidget 与 OverviewWidget 复用）

struct SessionsHeader: View {
  let snapshot: SessionsSnapshot
  let accented: Bool
  let showNewButton: Bool

  var body: some View {
    HStack(spacing: 6) {
      if snapshot.needs > 0 {
        SmallHaloDot(color: accented ? .primary : Palette.attDot)
        Text("\(snapshot.needs) need you")
      }
      if snapshot.needs > 0 && snapshot.running > 0 {
        Text(verbatim: "·").fontWeight(.regular).foregroundStyle(Palette.faint)
      }
      if snapshot.running > 0 {
        if snapshot.needs == 0 {
          DotMatrix(phase: .chase, size: 11.5)
        }
        Text("\(snapshot.running) running")
          .foregroundStyle(snapshot.needs > 0 && !accented ? Palette.control : Palette.ink)
      }
      if snapshot.needs == 0 && snapshot.running == 0 {
        Image(.kettuIcon)
          .resizable()
          .frame(width: 15, height: 15)
          .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
        Text("Sessions")
      }
      Spacer(minLength: 6)
      if showNewButton {
        Link(destination: SessionsSnapshot.newSessionURL) {
          HStack(spacing: 3) {
            Image(icon: .plus).font(.system(size: 10.5, weight: .semibold))
            Text("New")
          }
          .font(.system(size: 11, weight: .semibold))
          .foregroundStyle(accented ? Palette.ink : Palette.primaryInk)
          .padding(.horizontal, 7.5)
          .padding(.vertical, 3)
          .background(accented ? Color.primary.opacity(0.12) : Palette.primaryBg, in: Capsule())
        }
      } else {
        Text(verbatim: "Tutti").font(.system(size: 11)).foregroundStyle(Palette.faint)
      }
    }
    .font(.system(size: 13, weight: .semibold))
    .foregroundStyle(Palette.ink)
    .lineLimit(1)
  }
}

private struct SectionHeading: View {
  let title: String
  let count: Int

  var body: some View {
    HStack(spacing: 5) {
      Text(verbatim: title.uppercased())
        .font(.system(size: 10.5, weight: .semibold))
        .tracking(0.3)
        .foregroundStyle(Palette.ink3)
      Text("\(count)")
        .font(.system(size: 10.5, weight: .medium).monospacedDigit())
        .foregroundStyle(Palette.faint)
    }
  }
}

/// 具备桌面内联安全审批按钮的焦点行卡片（上行 Link 跳会话 + 下行 Button(intent:) 原地静默作答）。
struct SessionsActionRowCard: View {
  let row: SessionsSnapshot.Row
  let notice: PushNotice
  let now: Date
  let accented: Bool
  let compact: Bool

  var body: some View {
    VStack(alignment: .leading, spacing: compact ? 6 : 7) {
      Link(destination: row.url) {
        HStack(alignment: .center, spacing: 8) {
          ZStack {
            AgentMark(row.agentId ?? "", size: compact ? 14 : 15, mono: accented)
              .frame(width: compact ? 24 : 26, height: compact ? 24 : 26)
              .background(accented ? Color.primary.opacity(0.10) : Palette.card, in: Circle())
              .overlay(Circle().strokeBorder(Palette.line, lineWidth: 0.5))
          }
          .overlay(alignment: .topTrailing) {
            AskDot(size: 7.5, ground: accented ? .clear : Palette.attTint)
              .offset(x: 1, y: -1)
          }

          VStack(alignment: .leading, spacing: 1.5) {
            HStack(spacing: 6) {
              Text(verbatim: row.title)
                .font(.system(size: compact ? 12.5 : 13, weight: .semibold))
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
              Spacer(minLength: 4)
              if let host = row.hostName {
                Text(verbatim: "\(RelativeShort.text(row.since, now: now)) · \(host)")
                  .font(.system(size: 10).monospacedDigit())
                  .foregroundStyle(Palette.faint)
                  .lineLimit(1)
              } else {
                Text(verbatim: RelativeShort.text(row.since, now: now))
                  .font(.system(size: 10.5).monospacedDigit())
                  .foregroundStyle(Palette.faint)
              }
            }

            HStack(spacing: 4) {
              if row.isCommand == true {
                Image(icon: .terminal)
                  .font(.system(size: 10.5))
                  .foregroundStyle(accented ? Palette.ink : Palette.fox)
              }
              Text(verbatim: row.displayLine)
                .font(
                  row.isCommand == true
                    ? .system(size: 11, design: .monospaced)
                    : .system(size: 11.5)
                )
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
            }
          }
          .frame(maxWidth: .infinity, alignment: .leading)
        }
      }

      // 按钮放在 Link 之外作为独立兄弟视图，防止 WidgetKit 点击冲突。
      HStack(spacing: 6) {
        if notice.deny != nil {
          Button(intent: DenyRequestIntent(notice)) {
            Text("Deny")
              .font(.system(size: 11, weight: .semibold))
              .foregroundStyle(Palette.ink2)
              .padding(.horizontal, 12)
              .padding(.vertical, compact ? 4.5 : 5)
              .background(
                accented ? Color.primary.opacity(0.10) : Palette.card,
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
              )
              .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                  .strokeBorder(Palette.line, lineWidth: 0.5)
              )
          }
          .buttonStyle(.plain)
        }

        Button(intent: AllowRequestIntent(notice)) {
          Text("Allow once")
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(accented ? Palette.ink : Palette.primaryInk)
            .frame(maxWidth: .infinity)
            .padding(.vertical, compact ? 4.5 : 5)
            .background(
              accented ? Color.primary.opacity(0.22) : Palette.primaryBg,
              in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
        }
        .buttonStyle(.plain)
      }
    }
    .padding(.horizontal, 9)
    .padding(.vertical, compact ? 7 : 8)
    .background(
      accented ? Color.primary.opacity(0.14) : Palette.attTint,
      in: RoundedRectangle(cornerRadius: 13, style: .continuous)
    )
    .overlay(
      RoundedRectangle(cornerRadius: 13, style: .continuous)
        .strokeBorder(accented ? Color.clear : Palette.attRing, lineWidth: 0.5)
    )
  }
}

/// 统一的高亮结构行卡片（Medium 与 Large 共用）：带状态角标、命令/计划语义行与右侧电脑名。
struct SessionsRowCard: View {
  let row: SessionsSnapshot.Row
  let now: Date
  let accented: Bool

  var body: some View {
    HStack(alignment: .center, spacing: 9) {
      mark
      VStack(alignment: .leading, spacing: 2) {
        HStack(spacing: 6) {
          Text(verbatim: row.title)
            .font(.system(size: 13.5, weight: .medium))
            .foregroundStyle(Palette.ink)
            .lineLimit(1)
          Spacer(minLength: 4)
          Text(verbatim: RelativeShort.text(row.since, now: now))
            .font(.system(size: 11).monospacedDigit())
            .foregroundStyle(Palette.faint)
            .fixedSize(horizontal: true, vertical: false)
        }

        HStack(spacing: 5) {
          subContent
          Spacer(minLength: 4)
          if let host = row.hostName {
            HStack(spacing: 3) {
              PlatformLogo(platform: row.platform, size: 10)
              Text(verbatim: host).lineLimit(1)
            }
            .font(.system(size: 10.5))
            .foregroundStyle(Palette.faint)
            .padding(.leading, 4)
            .layoutPriority(1)
          }
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .padding(.horizontal, 9)
    .padding(.vertical, 7)
    .background(
      rowFill,
      in: RoundedRectangle(cornerRadius: 13, style: .continuous)
    )
    .overlay(
      RoundedRectangle(cornerRadius: 13, style: .continuous)
        .strokeBorder(row.waits && !accented ? Palette.attRing : Color.clear, lineWidth: 0.5)
    )
  }

  private var rowFill: Color {
    if accented { return Color.primary.opacity(row.waits ? 0.14 : 0.08) }
    return row.waits ? Palette.attTint : Palette.subtle
  }

  @ViewBuilder private var mark: some View {
    if let steps = row.steps {
      TaskRing(states: steps, size: 25, line: 2.8)
        .frame(width: 28, height: 28)
        .widgetAccentable()
    } else {
      ZStack {
        AgentMark(row.agentId ?? "", size: 15.5, mono: accented)
          .frame(width: 28, height: 28)
          .background(accented ? Color.primary.opacity(0.10) : Palette.card, in: Circle())
          .overlay(Circle().strokeBorder(Palette.line, lineWidth: 0.5))
      }
      .overlay(alignment: .topTrailing) {
        if row.waits {
          AskDot(size: 8, ground: accented ? .clear : (row.waits ? Palette.attTint : Palette.card))
            .offset(x: 1, y: -1)
        }
      }
      .overlay(alignment: .bottomTrailing) {
        if !row.waits {
          DotMatrix(phase: .chase, size: 7.5)
            .frame(width: 13, height: 13)
            .background(accented ? Color.primary.opacity(0.15) : Palette.card, in: Circle())
            .overlay(Circle().strokeBorder(Palette.line, lineWidth: 0.5))
            .offset(x: 2, y: 2)
        }
      }
    }
  }

  @ViewBuilder private var subContent: some View {
    if !row.waits, let done = row.planDone, let total = row.planTotal, total > 0 {
      PlanProgressRing(done: done, total: total, size: 12, width: 1.9, accented: accented)
      Text(verbatim: "\(min(done + 1, total))/\(total)")
        .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
        .foregroundStyle(Palette.ink)
        .fixedSize(horizontal: true, vertical: false)
      if let line = row.line {
        Text(verbatim: line)
          .font(.system(size: 11.5))
          .foregroundStyle(Palette.ink2)
          .lineLimit(1)
      }
    } else if row.isCommand == true {
      Image(icon: .terminal)
        .font(.system(size: 11.5))
        .foregroundStyle(accented ? Palette.ink : (row.waits ? Palette.fox : Palette.control))
      Text(verbatim: row.displayLine)
        .font(.system(size: 11.5, design: .monospaced))
        .foregroundStyle(Palette.ink)
        .lineLimit(1)
    } else if row.isQuestion == true {
      Image(icon: .chatQuestion)
        .font(.system(size: 11.5))
        .foregroundStyle(accented ? Palette.ink : Palette.fox)
      if let count = row.optionsCount, count > 0 {
        Text("Question (\(count))")
          .font(.system(size: 11, weight: .semibold))
          .foregroundStyle(accented ? Palette.ink : Palette.att)
          .fixedSize(horizontal: true, vertical: false)
      }
      Text(verbatim: row.displayLine)
        .font(.system(size: 11.5))
        .foregroundStyle(Palette.ink2)
        .lineLimit(1)
    } else {
      if row.isTask && row.waits {
        Image(icon: .review)
          .font(.system(size: 11.5))
          .foregroundStyle(accented ? Palette.ink : Palette.fox)
      }
      Text(verbatim: row.displayLine)
        .font(.system(size: 11.5))
        .foregroundStyle(Palette.ink2)
        .lineLimit(1)
    }
  }
}

struct SmallHaloDot: View {
  let color: Color

  var body: some View {
    Circle()
      .fill(color)
      .frame(width: 7, height: 7)
      .padding(2)
      .background(color.opacity(0.24), in: Circle())
      .accessibilityHidden(true)
  }
}

// MARK: 锁屏小组件（Accessory Circular / Rectangular / Inline）

/// 锁屏圆形会话微件（L3）：与 `CircularLimit` 共享 270° 开口进度外弧语言，整排摆放比例与线宽一致。
private struct CircularSessions: View {
  let snapshot: SessionsSnapshot

  private static let arcSpan: CGFloat = 0.75
  private static let strokeWidth: CGFloat = 4.6

  private var arcShares: (done: CGFloat, active: CGFloat) {
    if snapshot.needs > 0 { return (1.0, 1.0) }
    if snapshot.running > 0 {
      if let first = snapshot.rows.first(where: { !$0.waits }),
        let done = first.planDone, let total = first.planTotal, total > 0
      {
        let clampedDone = min(max(done, 0), total)
        let doneShare = CGFloat(clampedDone) / CGFloat(total)
        let activeShare = CGFloat(min(clampedDone + 1, total)) / CGFloat(total)
        return (doneShare, activeShare)
      }
      return (0.62, 0.62)
    }
    return (0, 0)
  }

  var body: some View {
    let inset = Self.strokeWidth / 2 + 1
    let shares = arcShares
    ZStack {
      // 270° 统一暗轨（左下 135° 顺时针至右下 405°，底部 90° 开口嵌状态标签）
      Circle()
        .trim(from: 0, to: Self.arcSpan)
        .stroke(Color.primary.opacity(0.24), style: StrokeStyle(lineWidth: Self.strokeWidth, lineCap: .round))
        .rotationEffect(.degrees(135))
        .padding(inset)

      if shares.active > shares.done {
        Circle()
          .trim(from: Self.arcSpan * shares.done, to: Self.arcSpan * shares.active)
          .stroke(Color.primary.opacity(0.52), style: StrokeStyle(lineWidth: Self.strokeWidth, lineCap: .round))
          .rotationEffect(.degrees(135))
          .padding(inset)
      }

      if shares.done > 0 {
        Circle()
          .trim(from: 0, to: Self.arcSpan * shares.done)
          .stroke(Color.primary, style: StrokeStyle(lineWidth: Self.strokeWidth, lineCap: .round))
          .rotationEffect(.degrees(135))
          .padding(inset)
      }

      if snapshot.needs > 0 {
        Text("\(snapshot.needs)")
          .font(.system(size: 19, weight: .bold).monospacedDigit())
          .offset(y: -2)
      } else if snapshot.running > 0 {
        Text("\(snapshot.running)")
          .font(.system(size: 19, weight: .bold).monospacedDigit())
          .offset(y: -2)
      } else {
        Image(icon: .checkCircle)
          .font(.system(size: 18))
          .offset(y: -2)
      }
    }
    .overlay(alignment: .bottom) {
      Group {
        if snapshot.needs > 0 {
          Text("NEED")
        } else if snapshot.running > 0 {
          Text("RUN")
        } else {
          Text("OK")
        }
      }
      .font(.system(size: 8.5, weight: .bold))
      .tracking(0.3)
      .lineLimit(1)
      .minimumScaleFactor(0.8)
      .padding(.bottom, 0.5)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .widgetAccentable()
    .accessibilityLabel(
      snapshot.needs > 0
        ? Text("\(snapshot.needs) need you")
        : snapshot.running > 0 ? Text("\(snapshot.running) running") : Text("All clear"))
  }
}

/// 锁屏矩形会话微件（L1）：补齐运行九点阵 / 待审批高对比微胶囊、单色 Agent 标志与迷你 Plan 进度条。
private struct RectangularSessions: View {
  let entry: SessionsEntry

  private var snap: SessionsSnapshot { entry.snapshot }

  var body: some View {
    VStack(alignment: .leading, spacing: 2.5) {
      HStack(spacing: 4) {
        if snap.needs > 0 {
          HStack(spacing: 3.5) {
            Circle().fill(.primary).frame(width: 5, height: 5)
            Text("\(snap.needs) need you")
          }
          .font(.system(size: 11, weight: .bold))
          .padding(.horizontal, 5.5)
          .padding(.vertical, 1)
          .background(.primary.opacity(0.18), in: Capsule())
        } else if snap.running > 0 {
          DotMatrix(phase: .chase, size: 9)
          Text("\(snap.running) running")
            .font(.system(size: 12, weight: .semibold))
        } else {
          Text("Sessions")
            .font(.system(size: 12, weight: .semibold))
        }
        Spacer(minLength: 4)
        if let first = snap.rows.first {
          Text(verbatim: RelativeShort.text(first.since, now: entry.date))
            .font(.system(size: 10.5).monospacedDigit())
            .foregroundStyle(.secondary)
        }
      }
      .lineLimit(1)
      .widgetAccentable()

      if let first = snap.rows.first {
        HStack(spacing: 4) {
          if let agentId = first.agentId, !agentId.isEmpty {
            AgentMark(agentId, size: 11, mono: true)
          }
          Text(verbatim: first.title)
            .font(.system(size: 11.5, weight: .semibold))
            .lineLimit(1)
        }

        if !first.waits, let done = first.planDone, let total = first.planTotal, total > 0 {
          if done >= total {
            // 全部计划步骤标完但回合仍在收尾时，直接显示 "✓ 4/4 · 当前动作/阶段"，告别静态满条无详情。
            HStack(spacing: 4) {
              Text(verbatim: "✓ \(total)/\(total)")
                .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
              Text(verbatim: "·")
                .foregroundStyle(.secondary)
              Text(
                verbatim: first.isCommand == true
                  ? first.displayLine : (first.line ?? String(localized: "Wrapping up…"))
              )
              .font(first.isCommand == true ? .system(size: 10, design: .monospaced) : .system(size: 10.5))
              .foregroundStyle(.secondary)
              .lineLimit(1)
            }
            .padding(.top, 0.5)
          } else {
            // 存在进行中 Plan 步数时以极细进度条 + 步数对齐右侧 270° 进度弧视觉语言
            HStack(spacing: 5) {
              if total <= 12 {
                HStack(spacing: 2) {
                  ForEach(0..<total, id: \.self) { index in
                    Capsule()
                      .fill(
                        index < done
                          ? Color.primary
                          : index == done ? Color.primary.opacity(0.52) : Color.primary.opacity(0.20))
                  }
                }
                .frame(height: 3)
                .widgetAccentable()
              } else {
                GeometryReader { geo in
                  let doneRatio = min(1, max(0, Double(done) / Double(total)))
                  let activeRatio = min(1, Double(min(done + 1, total)) / Double(total))
                  ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.20))
                    if activeRatio > doneRatio {
                      Capsule()
                        .fill(Color.primary.opacity(0.52))
                        .frame(width: max(3, geo.size.width * activeRatio))
                    }
                    if doneRatio > 0 {
                      Capsule()
                        .fill(Color.primary)
                        .frame(width: max(3, geo.size.width * doneRatio))
                    }
                  }
                }
                .frame(height: 3)
                .widgetAccentable()
              }
              Text(verbatim: "\(min(done + 1, total))/\(total)")
                .font(.system(size: 10, weight: .semibold).monospacedDigit())
                .foregroundStyle(.secondary)
            }
            .padding(.top, 1)
          }
        } else {
          Text(verbatim: first.displayLine)
            .font(first.isCommand == true ? .system(size: 10.5, design: .monospaced) : .system(size: 11))
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
      } else {
        Text(entry.empty ? "Open Tutti" : "All clear")
          .font(.system(size: 11.5))
          .foregroundStyle(.secondary)
          .lineLimit(1)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}

private struct InlineSessions: View {
  let snapshot: SessionsSnapshot

  var body: some View {
    if snapshot.needs > 0 && snapshot.running > 0 {
      Label {
        Text("\(snapshot.needs) need you · \(snapshot.running) running")
      } icon: {
        Image(icon: .hand)
      }
    } else if snapshot.needs > 0 {
      Label {
        Text("\(snapshot.needs) need you")
      } icon: {
        Image(icon: .hand)
      }
    } else if snapshot.running > 0 {
      Label {
        Text("\(snapshot.running) running")
      } icon: {
        Image(icon: .activity)
      }
    } else {
      Text("All clear")
    }
  }
}

// MARK: 辅助扩展与样例

extension SessionsSnapshot {
  nonisolated static var newSessionURL: URL { URL(string: "kettu://new-session")! }

  /// 供小组件画廊和占位视图使用的完整 4 行高保真样例数据。
  nonisolated static func sample(now: Date) -> SessionsSnapshot {
    let ms = now.timeIntervalSince1970 * 1000
    return SessionsSnapshot(
      needs: 2, running: 2,
      rows: [
        Row(
          hostId: "", itemId: "a", title: String(localized: "Fix midnight streak reset"), agentId: "claude-code",
          waits: true, line: "pnpm test streak --watch=false", since: ms - 120_000,
          hostName: "MacBook Pro", platform: "macOS", isCommand: true),
        Row(
          hostId: "", itemId: "b", isTask: true, title: String(localized: "Export shortcut"),
          steps: [.done, .needsYou, .notReached, .notReached, .notReached, .notReached], waits: true,
          line: String(localized: "Design is waiting for you"), since: ms - 480_000,
          hostName: "MacBook Pro", platform: "macOS"),
        Row(
          hostId: "", itemId: "c", title: String(localized: "JSON flag for habits report"), agentId: "claude-code",
          waits: false, line: String(localized: "Run the test suite"), since: ms - 240_000,
          hostName: "MacBook Pro", platform: "macOS", planDone: 2, planTotal: 5),
        Row(
          hostId: "", itemId: "d", title: String(localized: "Speed up the sync job"), agentId: "codex",
          waits: false, line: "cargo bench --workspace", since: ms - 720_000,
          hostName: "build-box", platform: "Linux", isCommand: true),
      ],
      onlineHosts: 2, finishedToday: 6, syncedAt: ms - 60_000)
  }
}

extension SessionsSnapshot.Row {
  /// 点击跳转目标 URL。
  nonisolated var url: URL {
    var link = URLComponents()
    link.scheme = "kettu"
    link.host = isTask ? "task" : "session"
    link.queryItems = [URLQueryItem(name: "host", value: hostId), URLQueryItem(name: "id", value: itemId)]
    return link.url!
  }

  /// 去除冗余 "Run " 前缀后的紧凑动作行文本。
  var displayLine: String {
    guard let line else {
      return waits ? String(localized: "Waiting for you") : String(localized: "Running")
    }
    if isCommand == true, line.hasPrefix("Run ") {
      return String(line.dropFirst(4))
    }
    return line
  }
}

/// 相对时间精简格式："Now"、"2m"、"3h"、"Yesterday"、"Nov 8"。
enum RelativeShort {
  static func text(_ ms: Double, now: Date) -> String {
    let date = Date(timeIntervalSince1970: ms / 1000)
    let seconds = now.timeIntervalSince(date)
    if seconds < 60 { return String(localized: "Now") }
    if seconds < 3600 { return "\(Int(seconds / 60))m" }
    if Calendar.current.isDate(date, inSameDayAs: now) { return "\(Int(seconds / 3600))h" }
    if let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: now),
      Calendar.current.isDate(date, inSameDayAs: yesterday)
    {
      return String(localized: "Yesterday")
    }
    return date.formatted(.dateTime.month(.abbreviated).day())
  }

  static func clock(_ ms: Double, now: Date) -> String {
    let date = Date(timeIntervalSince1970: ms / 1000)
    if Calendar.current.isDate(date, inSameDayAs: now) {
      return date.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute())
    }
    return date.formatted(.dateTime.month(.abbreviated).day())
  }
}

#Preview(as: .systemLarge) {
  SessionsWidget()
} timeline: {
  SessionsEntry(date: .now, snapshot: .sample(now: .now))
  SessionsEntry(date: .now, snapshot: SessionsSnapshot())
}
