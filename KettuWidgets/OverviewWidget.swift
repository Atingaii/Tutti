import AppIntents
import KettuKit
import SwiftUI
import WidgetKit

/// Kettu 综合总控桌面小组件（W3 · 方案 A）：
/// 将最高优会话/审批与核心订阅账号额度融合在一张卡片内，避免主屏同时摆两张组件占用半屏空间。
/// - Medium（4×2）：顶栏状态与 + New + 焦点会话行（支持安全一键允许）+ 底部 3 账号超紧凑额度条
/// - Large（4×4）：全能主屏指挥舱（上 2 条高优会话 + 下 3 账号横条仪表盘 + 底栏主机在线与今日完成）
struct OverviewWidget: Widget {
  var body: some WidgetConfiguration {
    AppIntentConfiguration(kind: "overview", intent: OverviewWidgetIntent.self, provider: OverviewProvider()) { entry in
      OverviewWidgetView(entry: entry)
    }
    .configurationDisplayName("Overview")
    .description("Live sessions and plan limits together on one card.")
    .supportedFamilies([.systemMedium, .systemLarge])
  }
}

/// 综合总控小组件配置：支持按单台电脑筛选会话，并自由切换额度已用/剩余口径。
struct OverviewWidgetIntent: WidgetConfigurationIntent {
  static let title: LocalizedStringResource = "Overview"
  static let description = IntentDescription("Pick a computer filter and how plan limits are displayed.")

  @Parameter(title: "Computer") var host: SessionHostFilter?
  @Parameter(title: "Display", default: .used) var metric: LimitMetricMode

  init() {}
}

nonisolated struct OverviewEntry: TimelineEntry {
  let date: Date
  let sessions: SessionsSnapshot
  let usage: UsageSnapshot
  var sessionsEmpty = false
  var filteredHostName: String?
  var metric: LimitMetricMode = .used
}

nonisolated struct OverviewProvider: AppIntentTimelineProvider {
  func placeholder(in context: Context) -> OverviewEntry {
    OverviewEntry(date: .now, sessions: .sample(now: .now), usage: .sample(now: .now))
  }

  func snapshot(for configuration: OverviewWidgetIntent, in context: Context) async -> OverviewEntry {
    if context.isPreview {
      return OverviewEntry(
        date: .now, sessions: .sample(now: .now), usage: .sample(now: .now), metric: configuration.metric)
    }
    return read(at: .now, configuration: configuration)
  }

  func timeline(for configuration: OverviewWidgetIntent, in context: Context) async -> Timeline<OverviewEntry> {
    let now = Date.now
    let first = read(at: now, configuration: configuration)
    let entries = (0..<60).map { minute in
      OverviewEntry(
        date: now.addingTimeInterval(Double(minute) * 60),
        sessions: first.sessions,
        usage: first.usage,
        sessionsEmpty: first.sessionsEmpty,
        filteredHostName: first.filteredHostName,
        metric: first.metric)
    }
    return Timeline(entries: entries, policy: .atEnd)
  }

  private func read(at date: Date, configuration: OverviewWidgetIntent) -> OverviewEntry {
    let rawSessions = AppGroup.container.flatMap { AppGroupFile.sessions(in: $0).read() }
    let usage = AppGroup.container.flatMap { AppGroupFile.usage(in: $0).read() } ?? UsageSnapshot()
    let filtered = (rawSessions ?? SessionsSnapshot()).filtered(hostId: configuration.host?.id)
    return OverviewEntry(
      date: date,
      sessions: filtered,
      usage: usage,
      sessionsEmpty: rawSessions == nil,
      filteredHostName: configuration.host?.name,
      metric: configuration.metric)
  }
}

struct OverviewWidgetView: View {
  let entry: OverviewEntry
  @Environment(\.widgetFamily) private var family
  @Environment(\.widgetRenderingMode) private var renderingMode

  private var accented: Bool { renderingMode == .accented }

  private var limitCards: [LimitCardModel] {
    Array(entry.usage.leading(nil, now: entry.date).prefix(3)).map { LimitCardModel(account: $0, now: entry.date) }
  }

  var body: some View {
    Group {
      if family == .systemLarge {
        LargeOverview(entry: entry, limitCards: limitCards, accented: accented)
      } else {
        MediumOverview(entry: entry, limitCards: limitCards, accented: accented)
      }
    }
    .containerBackground(for: .widget) { Palette.card }
  }
}

// MARK: Medium（4×2 方案 A：上焦点会话 + 下 3 账号紧凑额度条）

private struct MediumOverview: View {
  let entry: OverviewEntry
  let limitCards: [LimitCardModel]
  let accented: Bool

  private var snap: SessionsSnapshot { entry.sessions }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      SessionsHeader(snapshot: snap, accented: accented, showNewButton: !entry.sessionsEmpty)

      Spacer(minLength: 6)

      if let first = snap.rows.first {
        OverviewFocusRow(row: first, now: entry.date, accented: accented)
      } else {
        HStack(spacing: 8) {
          if entry.sessionsEmpty {
            Image(.kettuIcon)
              .resizable()
              .frame(width: 24, height: 24)
              .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
          } else {
            Image(icon: .checkCircle)
              .font(.system(size: 18))
              .foregroundStyle(accented ? Palette.ink : Palette.ok)
          }
          VStack(alignment: .leading, spacing: 1) {
            Text(entry.sessionsEmpty ? "Open Tutti" : "All clear")
              .font(.system(size: 13, weight: .semibold))
              .foregroundStyle(Palette.ink)
            Text(
              entry.sessionsEmpty ? "Connect a computer to see live sessions." : "Nothing needs you, and nothing runs."
            )
            .font(.system(size: 11))
            .foregroundStyle(Palette.ink3)
            .lineLimit(1)
          }
          Spacer(minLength: 0)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 8)
        .background(
          accented ? Color.primary.opacity(0.08) : Palette.subtle,
          in: RoundedRectangle(cornerRadius: 12, style: .continuous))
      }

      Spacer(minLength: 6)

      // 底部：最多 3 列超紧凑账号限额进度条（Antigravity / Claude / Codex 一眼看全）
      if !limitCards.isEmpty {
        HStack(spacing: 8) {
          ForEach(limitCards) { card in
            if let url = LimitCardModel.usageURL(card.account.hostId) {
              Link(destination: url) {
                OverviewLimitColumn(card: card, metric: entry.metric, accented: accented)
              }
              .frame(maxWidth: .infinity)
            } else {
              OverviewLimitColumn(card: card, metric: entry.metric, accented: accented)
                .frame(maxWidth: .infinity)
            }
          }
        }
        .padding(.top, 7)
        .overlay(alignment: .top) {
          Rectangle().fill(Palette.lineSubtle).frame(height: 0.5)
        }
      } else {
        HStack {
          Text("No plan limits yet").foregroundStyle(Palette.ink3)
          Spacer(minLength: 4)
          if let synced = snap.syncedAt {
            Text("Synced \(RelativeShort.clock(synced, now: entry.date))")
              .monospacedDigit()
              .foregroundStyle(Palette.faint)
          }
        }
        .font(.system(size: 10.5))
        .padding(.top, 6)
        .overlay(alignment: .top) {
          Rectangle().fill(Palette.lineSubtle).frame(height: 0.5)
        }
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
  }
}

/// Medium 总控卡片中的单行焦点会话：左侧 Link 跳转，右侧若有安全一键允许则提供紧凑直批按钮。
private struct OverviewFocusRow: View {
  let row: SessionsSnapshot.Row
  let now: Date
  let accented: Bool

  var body: some View {
    HStack(spacing: 8) {
      Link(destination: row.url) {
        HStack(spacing: 8) {
          ZStack {
            AgentMark(row.agentId ?? "", size: 14, mono: accented)
              .frame(width: 24, height: 24)
              .background(accented ? Color.primary.opacity(0.10) : Palette.card, in: Circle())
              .overlay(Circle().strokeBorder(Palette.line, lineWidth: 0.5))
          }
          .overlay(alignment: .topTrailing) {
            if row.waits {
              AskDot(size: 7.5, ground: accented ? .clear : Palette.attTint)
                .offset(x: 1, y: -1)
            }
          }

          VStack(alignment: .leading, spacing: 1.5) {
            HStack(spacing: 5) {
              Text(verbatim: row.title)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
              Spacer(minLength: 4)
              Text(verbatim: RelativeShort.text(row.since, now: now))
                .font(.system(size: 10).monospacedDigit())
                .foregroundStyle(Palette.faint)
            }
            HStack(spacing: 4) {
              if row.isCommand == true {
                Image(icon: .terminal)
                  .font(.system(size: 10))
                  .foregroundStyle(accented ? Palette.ink : (row.waits ? Palette.fox : Palette.control))
              }
              Text(verbatim: row.displayLine)
                .font(row.isCommand == true ? .system(size: 10.5, design: .monospaced) : .system(size: 11))
                .foregroundStyle(row.isCommand == true ? Palette.ink : Palette.ink2)
                .lineLimit(1)
            }
          }
          .frame(maxWidth: .infinity, alignment: .leading)
        }
      }

      if let notice = row.inlineNotice {
        Button(intent: AllowRequestIntent(notice)) {
          Text("Allow")
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(accented ? Palette.ink : Palette.primaryInk)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
              accented ? Color.primary.opacity(0.22) : Palette.primaryBg,
              in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
        }
        .buttonStyle(.plain)
      }
    }
    .padding(.horizontal, 9)
    .padding(.vertical, 7)
    .background(
      accented
        ? Color.primary.opacity(row.waits ? 0.14 : 0.08)
        : (row.waits ? Palette.attTint : Palette.subtle),
      in: RoundedRectangle(cornerRadius: 12.5, style: .continuous)
    )
    .overlay(
      RoundedRectangle(cornerRadius: 12.5, style: .continuous)
        .strokeBorder(row.waits && !accented ? Palette.attRing : Color.clear, lineWidth: 0.5)
    )
  }
}

/// Medium 总控底栏单列紧凑限额条：图标 + 缩写名 + 百分比 + 3.5pt 语义细进度条。
private struct OverviewLimitColumn: View {
  let card: LimitCardModel
  let metric: LimitMetricMode
  let accented: Bool

  var body: some View {
    let tightest = card.tightest
    let share = tightest.map { LimitCardModel.barShare(for: $0, metric: metric) } ?? 0
    let fillColor: Color =
      if accented {
        .primary
      } else if let tightest {
        LimitCardModel.barColor(for: tightest)
      } else {
        Palette.limitOk
      }

    VStack(alignment: .leading, spacing: 3.5) {
      HStack(spacing: 3) {
        AgentMark(card.account.markAgentId, size: 10.5, mono: accented)
        Text(verbatim: card.title)
          .font(.system(size: 10.5, weight: .semibold))
          .foregroundStyle(Palette.ink2)
          .lineLimit(1)
        Spacer(minLength: 2)
        Text(verbatim: card.tightestPercentText(metric: metric))
          .font(.system(size: 10.5, weight: .bold).monospacedDigit())
          .foregroundStyle(accented ? Palette.ink : card.tightestTextColor)
          .lineLimit(1)
      }

      GeometryReader { geo in
        ZStack(alignment: .leading) {
          Capsule().fill(accented ? Color.primary.opacity(0.18) : Palette.ringTrack)
          if share > 0 {
            Capsule()
              .fill(fillColor)
              .frame(width: max(3.5, geo.size.width * share))
          }
        }
      }
      .frame(height: 3.5)
      .widgetAccentable()
    }
    .accessibilityElement(children: .combine)
  }
}

// MARK: Large（4×4 全能主屏指挥舱）

private struct LargeOverview: View {
  let entry: OverviewEntry
  let limitCards: [LimitCardModel]
  let accented: Bool

  private var snap: SessionsSnapshot { entry.sessions }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      SessionsHeader(snapshot: snap, accented: accented, showNewButton: !entry.sessionsEmpty)

      if snap.rows.isEmpty {
        HStack(spacing: 10) {
          if entry.sessionsEmpty {
            Image(.kettuIcon)
              .resizable()
              .frame(width: 28, height: 28)
              .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
          } else {
            Image(icon: .checkCircle)
              .font(.system(size: 20))
              .foregroundStyle(accented ? Palette.ink : Palette.ok)
          }
          VStack(alignment: .leading, spacing: 2) {
            Text(entry.sessionsEmpty ? "Open Tutti" : "All clear")
              .font(.system(size: 14, weight: .semibold))
              .foregroundStyle(Palette.ink)
            Text(
              entry.sessionsEmpty
                ? "Connect a computer to see live sessions here." : "Nothing needs you, and nothing runs."
            )
            .font(.system(size: 11.5))
            .foregroundStyle(Palette.ink3)
            .lineLimit(2)
          }
          Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 12)
        .background(
          accented ? Color.primary.opacity(0.08) : Palette.subtle,
          in: RoundedRectangle(cornerRadius: 13, style: .continuous)
        )
        .padding(.top, 10)
      } else {
        let visible = Array(snap.rows.prefix(2))
        VStack(spacing: 6.5) {
          ForEach(Array(visible.enumerated()), id: \.element.id) { idx, row in
            if idx == 0, let notice = row.inlineNotice {
              SessionsActionRowCard(row: row, notice: notice, now: entry.date, accented: accented, compact: true)
            } else {
              Link(destination: row.url) {
                SessionsRowCard(row: row, now: entry.date, accented: accented)
              }
            }
          }
        }
        .padding(.top, 9)
      }

      Spacer(minLength: 8)

      // 下半区：3 账号横条额度仪表盘
      VStack(alignment: .leading, spacing: 7) {
        HStack(spacing: 6) {
          Text("PLAN LIMITS")
            .font(.system(size: 10, weight: .semibold))
            .tracking(0.3)
            .foregroundStyle(Palette.ink3)
          MetricModePill(metric: entry.metric, accented: accented)
          Spacer(minLength: 4)
          if let readAt = limitCards.first?.readAt {
            Text(verbatim: readAt)
              .font(.system(size: 10).monospacedDigit())
              .foregroundStyle(Palette.faint)
          }
        }

        if limitCards.isEmpty {
          Text("No plan limits yet")
            .font(.system(size: 11.5))
            .foregroundStyle(Palette.ink3)
        } else {
          VStack(spacing: 7) {
            ForEach(limitCards) { card in
              if let url = LimitCardModel.usageURL(card.account.hostId) {
                Link(destination: url) {
                  CompactAccountBarRow(card: card, metric: entry.metric, accented: accented)
                }
              } else {
                CompactAccountBarRow(card: card, metric: entry.metric, accented: accented)
              }
            }
          }
        }
      }
      .padding(.top, 9)
      .overlay(alignment: .top) {
        Rectangle().fill(Palette.lineSubtle).frame(height: 0.5)
      }

      Spacer(minLength: 8)

      HStack(spacing: 5) {
        Image(icon: .layers).font(.system(size: 11)).foregroundStyle(Palette.ink3)
        if let hostName = entry.filteredHostName {
          Text(verbatim: hostName)
        } else if let online = snap.onlineHosts {
          Text("\(online) online")
        } else {
          Text("All computers")
        }
        if let done = snap.finishedToday, done > 0 {
          Text(verbatim: "·").foregroundStyle(Palette.faint)
          Text("\(done) finished today")
        }
        Spacer(minLength: 6)
        Text("Open")
          .fontWeight(.semibold)
          .foregroundStyle(accented ? Palette.ink : Palette.primaryInk)
      }
      .font(.system(size: 11))
      .foregroundStyle(Palette.ink3)
      .lineLimit(1)
      .padding(.top, 7)
      .overlay(alignment: .top) {
        Rectangle().fill(Palette.lineSubtle).frame(height: 0.5)
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
  }
}

#Preview(as: .systemMedium) {
  OverviewWidget()
} timeline: {
  OverviewEntry(date: .now, sessions: .sample(now: .now), usage: .sample(now: .now))
}
