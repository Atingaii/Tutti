import KettuKit
import SwiftUI

/// A computer's load, read every 2 s while the page is open: its power and battery, the four tiles
/// a size up, the power card when available, and CPU and memory drawn from what the page received
/// since it opened, kept only while it shows.
struct HostLoadPage: View {
  enum TimeWindow: String, CaseIterable, Identifiable {
    case fiveMinutes = "5m"
    case fifteenMinutes = "15m"
    case oneHour = "1h"

    var id: String { rawValue }

    var seconds: TimeInterval {
      switch self {
      case .fiveMinutes: 5 * 60
      case .fifteenMinutes: 15 * 60
      case .oneHour: 60 * 60
      }
    }
  }

  let host: HostModel
  /// When the page appeared, or the reading it found then; its lines start there.
  @State private var since: Date?
  @State private var window: TimeWindow = .fiveMinutes

  var body: some View {
    let live = host.load.shownLive
    let now = live?.readings.last?.received ?? Date()
    let windowStart = now.addingTimeInterval(-window.seconds)
    let tileSince = since ?? now
    let chartReadings = live.map { filteredReadings(in: $0, since: windowStart) } ?? []
    let chartStart = chartReadings.first?.received ?? windowStart
    Form {
      Section {
        heading(live?.load).formBareRow()
        Group {
          if let live {
            VStack(spacing: 10) {
              LoadTiles(live: live, since: tileSince, detailed: true)
              if let power = live.load.power {
                LoadPowerCard(power: power)
              }
            }
          } else if host.state.isConnected {
            ProgressView().frame(maxWidth: .infinity, minHeight: 274)
          } else {
            Text("Opens once \(host.displayName) is online.")
              .font(Typography.scaled(14, relativeTo: .subheadline))
              .foregroundStyle(Palette.ink3)
              .frame(maxWidth: .infinity, alignment: .leading)
              .padding(.horizontal, 16)
          }
        }
        .formBareRow()
      }
      if let live {
        Section {
          LoadChart(readings: chartReadings, since: chartStart).formBareRow()
        } header: {
          HStack(spacing: 8) {
            Text("Live")
            Spacer(minLength: 8)
            Segmented(selection: $window, options: TimeWindow.allCases, small: true) { option in
              Text(verbatim: option.rawValue)
            }
            .fixedSize()
            .accessibilityLabel(Text("Time window"))
          }
        } footer: {
          FormFootnoteMark { note(battery: live.load.battery != nil, power: live.load.power != nil) }
        }
      }
    }
    .formPage(Text("Load"))
    .followsLoad(host)
    .onAppear {
      if self.since == nil { self.since = host.load.shownLive?.readings.last?.received ?? Date() }
    }
  }

  private func filteredReadings(in live: LiveLoad, since cutoff: Date) -> [LiveLoad.Reading] {
    let filtered = live.readings(since: cutoff)
    return filtered.isEmpty ? live.readings : filtered
  }

  /// The computer's mark and name, Live while readings come, and its power and battery (`.group-h`),
  /// wrapping power and battery onto a second line where all of it does not fit.
  private func heading(_ load: HostLoad?) -> some View {
    let power = load?.power?.primaryReading != nil ? load?.power : nil
    let battery = load?.battery
    return ViewThatFits(in: .horizontal) {
      HStack(spacing: 6) {
        name.fixedSize()
        Spacer(minLength: 8)
        if let power {
          PowerMark(power: power).fixedSize().padding(.trailing, 6)
        }
        if let battery {
          BatteryMark(
            battery: battery, text: LoadText.battery(battery, time: true, power: load?.power), power: load?.power
          )
          .fixedSize()
          .padding(.trailing, 6)
        }
        live
      }
      VStack(alignment: .leading, spacing: 4) {
        HStack(spacing: 6) {
          name
          Spacer(minLength: 8)
          live
        }
        if power != nil || battery != nil {
          HStack(spacing: 10) {
            if let power {
              PowerMark(power: power).fixedSize()
            }
            if let battery {
              BatteryMark(
                battery: battery,
                text: LoadText.battery(battery, time: true, power: load?.power),
                power: load?.power
              )
            }
          }
        }
      }
    }
    .font(Typography.section)
    .foregroundStyle(Palette.ink3)
    .lineLimit(1)
    .padding(.horizontal, 16)
    .padding(.top, -4)
    .padding(.bottom, 8)
    .accessibilityElement(children: .combine)
  }

  private var name: some View {
    HStack(spacing: 6) {
      HostIcon(host.info, size: 13, relativeTo: .footnote)
      Text(verbatim: host.displayName)
    }
  }

  @ViewBuilder private var live: some View {
    if host.load.shownLive != nil {
      HStack(spacing: 6) {
        Circle().fill(Palette.online).frame(width: 6, height: 6)
          .background(Circle().fill(Palette.online.opacity(0.18)).padding(-3))
        Text("Live").fontWeight(.regular)
      }
      .fixedSize()
    }
  }

  private func note(battery: Bool, power: Bool) -> Text {
    switch (power, battery) {
    case (true, true):
      Text(
        "Only these totals are read: CPU, memory, disk, network, power and battery, and only while you look. They travel only between \(host.displayName) and your own devices, end-to-end encrypted; nothing is kept, and Kettu's servers never receive them."
      )
    case (true, false):
      Text(
        "Only these totals are read: CPU, memory, disk, network and power, and only while you look. They travel only between \(host.displayName) and your own devices, end-to-end encrypted; nothing is kept, and Kettu's servers never receive them."
      )
    case (false, true):
      Text(
        "Only these totals are read: CPU, memory, disk, network and battery, and only while you look. They travel only between \(host.displayName) and your own devices, end-to-end encrypted; nothing is kept, and Kettu's servers never receive them."
      )
    case (false, false):
      Text(
        "Only these totals are read: CPU, memory, disk and network, and only while you look. They travel only between \(host.displayName) and your own devices, end-to-end encrypted; nothing is kept, and Kettu's servers never receive them."
      )
    }
  }
}

/// CPU and memory on one chart (`.chart`) from the readings since the page opened, spread across
/// its width: a line each with its tint, three rules, and the time it began along the foot.
private struct LoadChart: View {
  let readings: [LiveLoad.Reading]
  let since: Date

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 12) {
        key(Text("CPU"), Palette.primaryInk)
        key(Text("Memory (RAM)"), Palette.violet)
        Spacer(minLength: 0)
      }
      .font(Typography.scaled(13, relativeTo: .footnote))
      .foregroundStyle(Palette.ink3)
      .lineLimit(1)
      ZStack {
        VStack(spacing: 0) {
          rule
          Spacer(minLength: 0)
          rule
          Spacer(minLength: 0)
          rule
        }
        Sparkline(readings: readings, value: \.memory, color: Palette.violet, tint: 0.08)
        Sparkline(readings: readings, value: \.cpu, color: Palette.primaryInk, tint: 0.11)
      }
      .frame(height: 110)
      .padding(.top, 10)
      HStack {
        Text(since, format: .dateTime.hour().minute())
        Spacer(minLength: 4)
        Text("now")
      }
      .font(Typography.scaled(11.5, relativeTo: .caption2))
      .foregroundStyle(Palette.faint)
      .monospacedDigit()
      .padding(.top, 6)
    }
    .padding(EdgeInsets(top: 12, leading: 14, bottom: 10, trailing: 14))
    .hairlineCard()
    .accessibilityElement(children: .combine)
  }

  private var rule: some View { Rectangle().fill(Palette.line).frame(height: 0.5) }

  private func key(_ name: Text, _ color: Color) -> some View {
    HStack(spacing: 5) {
      RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 10, height: 3)
      name
    }
  }
}
