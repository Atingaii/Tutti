import KettuKit
import SwiftUI

// What a host's load is drawn with: its words and figures, CPU and memory at the end of a row,
// power and battery marks, the four tiles, the power detail card and the CPU's line.

/// The words and figures a host's load is shown in.
enum LoadText {
  /// What was not read: a dash, never 0.
  static let none = "–"

  /// "52%", or "<1%" for a share above nothing that rounds to it.
  static func percent(_ value: Double) -> String {
    value > 0 && value < 1 ? "<1%" : "\(Int(value.rounded()))%"
  }

  /// Disk space in decimal units, as Finder and drive makers count it: "6.4 GB", "994 GB".
  static func diskBytes(_ bytes: Double) -> String {
    scaled(bytes, step: 1000, digits: { unit, value in unit == 0 || value >= 100 ? 0 : 1 })
  }

  /// Bytes per second in decimal units: "12 MB/s", "320 KB/s"; a dash when it was not read.
  static func rate(_ bytes: Double?) -> String {
    bytes.map { "\(diskBytes($0))/s" } ?? none
  }

  /// Memory in binary units, as systems count it, moving up a unit at 1000: "820 MB", "25.6 GB".
  static func memoryBytes(_ bytes: Double) -> String {
    scaled(bytes, step: 1024, digits: { unit, value in unit < 2 || value >= 100 ? 0 : 1 })
  }

  private static let units = ["B", "KB", "MB", "GB", "TB"]

  private static func scaled(_ bytes: Double, step: Double, digits: (Int, Double) -> Int) -> String {
    var value = max(0, bytes)
    var unit = 0
    while unit < units.count - 1 && (value * 10).rounded() / 10 >= 1000 {
      value /= step
      unit += 1
    }
    let figure = value.formatted(.number.precision(.fractionLength(0...digits(unit, value))))
    return "\(figure) \(units[unit])"
  }

  /// "25.6 of 36 GB", the unit said once when both share it.
  static func memoryOf(_ memory: HostLoad.Memory) -> String {
    let used = memoryBytes(memory.used)
    let total = memoryBytes(memory.total)
    let usedParts = used.split(separator: " ")
    let totalParts = total.split(separator: " ")
    if usedParts.count == 2, totalParts.count == 2, usedParts[1] == totalParts[1] {
      return String(localized: "\(String(usedParts[0])) of \(total)")
    }
    return String(localized: "\(used) of \(total)")
  }

  /// "12 cores", or a container's limit.
  static func cores(_ load: HostLoad) -> String {
    let cores = load.cpu.cores
    guard cores.rounded() == cores else {
      let figure = cores.formatted(.number.precision(.fractionLength(0...1)))
      return load.container ? String(localized: "Limited to \(figure) cores") : String(localized: "\(figure) cores")
    }
    let count = Int(cores)
    return load.container ? String(localized: "Limited to \(count) cores") : String(localized: "\(count) cores")
  }

  /// "Plenty free", "Running tight" or "Critical"; nothing when the host could not judge.
  static func memoryState(_ state: HostLoad.MemoryState) -> String? {
    switch state {
    case .plenty: String(localized: "Plenty free")
    case .tight: String(localized: "Running tight")
    case .critical: String(localized: "Critical (memory)")
    case .unknown: nil
    }
  }

  /// "40 min" or "1 h 20 min".
  static func minutes(_ value: Double) -> String {
    let minutes = Int(value.rounded())
    let hours = minutes / 60
    return hours > 0 ? String(localized: "\(hours) h \(minutes % 60) min") : String(localized: "\(minutes) min")
  }

  /// "86%", or nothing where the system does not say.
  static func charge(_ battery: HostBattery) -> String? {
    battery.percent.map { "\(Int($0.rounded()))%" }
  }

  /// Power draw in watts rounded to one decimal place without trailing `.0`: "10.3 W", "30 W".
  static func watts(_ value: Double) -> String {
    HostPowerLoad.formatWatts(value)
  }

  /// Compact headline text for a load header: "18.4 W" for system power, "CPU 16.2 W" for CPU-only.
  static func primaryPower(_ reading: PrimaryPowerReading) -> String {
    let figure = watts(reading.watts)
    switch reading.kind {
    case .system: return figure
    case .cpu: return String(localized: "CPU \(figure)")
    }
  }

  /// VoiceOver label for a headline power reading.
  static func primaryPowerAccessibility(_ reading: PrimaryPowerReading) -> String {
    let figure = watts(reading.watts)
    switch reading.kind {
    case .system: return String(localized: "System power \(figure)")
    case .cpu: return String(localized: "CPU power \(figure)")
    }
  }

  /// Descriptive label for battery power direction.
  static func batteryPowerLabel(_ state: HostBatteryPowerState?) -> String {
    switch state {
    case .charging: String(localized: "Battery charging")
    case .discharging: String(localized: "Battery discharging")
    case .idle, nil: String(localized: "Battery power")
    }
  }

  /// Battery wattage attached to battery summary lines when a meaningful charge/discharge flow is reported.
  static func batteryFlowWatts(_ battery: HostBattery, power: HostPowerLoad?) -> String? {
    guard let bw = power?.batteryWatts else { return nil }
    if battery.onBattery || battery.charging { return watts(bw) }
    if power?.batteryState == .charging || power?.batteryState == .discharging { return watts(bw) }
    return bw > 0 ? watts(bw) : nil
  }

  /// The battery beside a heading: "86% · Charging", "On battery · 18%", and with `time` / `power`,
  /// "On battery · 18% · 1 h 20 min left · 14.2 W" or "86% · Charging · 45 W".
  static func battery(_ battery: HostBattery, time: Bool = false, power: HostPowerLoad? = nil) -> String {
    let charge = charge(battery)
    let flow = batteryFlowWatts(battery, power: power)
    let parts: [String?] =
      battery.onBattery
      ? [
        String(localized: "On battery"), charge,
        time ? battery.minutesLeft.map { String(localized: "\(minutes($0)) left") } : nil,
        flow,
      ]
      : [charge, battery.charging ? String(localized: "Charging") : String(localized: "Plugged in"), flow]
    return parts.compactMap { $0 }.joined(separator: " · ")
  }
}

extension LoadLevel {
  /// Its words' color.
  var ink: Color? {
    switch self {
    case .ok: nil
    case .warn: Palette.warning
    case .critical: Palette.danger
    }
  }

  /// Its bar's color, or `normal` while it is fine.
  func fill(_ normal: Color) -> Color {
    switch self {
    case .ok: normal
    case .warn: Palette.limitWarn
    case .critical: Palette.limitBad
    }
  }
}

extension HostBattery {
  var icon: ImageResource {
    if charging { return .batteryCharging }
    guard let percent else { return .batteryFull }
    if percent <= HostLoadProtocol.batteryCriticalPercent { return .batteryEmpty }
    return percent <= HostLoadProtocol.batteryWarnPercent ? .batteryLow : .batteryFull
  }
}

/// The battery's icon with its words, yellow or red while it runs low on battery.
struct BatteryMark: View {
  let battery: HostBattery
  let text: String
  var power: HostPowerLoad? = nil
  var ink: Color = Palette.ink3

  var body: some View {
    HStack(spacing: 4) {
      Image(icon: battery.icon).font(Typography.icon(14))
      if !text.isEmpty { Text(verbatim: text).monospacedDigit() }
    }
    .foregroundStyle(battery.level.ink ?? ink)
    .lineLimit(1)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text(verbatim: LoadText.battery(battery, power: power)))
  }
}

/// Compact power draw mark for load headers: whole-system wattage when available, else CPU wattage
/// explicitly labeled. Renders nothing when no primary reading is available.
struct PowerMark: View {
  let power: HostPowerLoad
  var ink: Color = Palette.ink3

  var body: some View {
    if let primary = power.primaryReading {
      HStack(spacing: 3) {
        Image(icon: .bolt).font(Typography.icon(13))
        Text(verbatim: LoadText.primaryPower(primary)).monospacedDigit()
      }
      .foregroundStyle(ink)
      .lineLimit(1)
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(Text(verbatim: LoadText.primaryPowerAccessibility(primary)))
    }
  }
}

/// Detailed power breakdown card shown on the Load page whenever reliable wattage readings exist.
/// Clearly distinguishes total system power from CPU-only readings and battery charge/discharge draw.
struct LoadPowerCard: View {
  let power: HostPowerLoad

  var body: some View {
    if let primary = power.primaryReading {
      card(
        title: primary.kind == .cpu ? Text("CPU power") : Text("System power"),
        watts: primary.watts,
        details: secondaryRows(primary: primary)
      )
    } else if let batteryWatts = power.batteryWatts {
      card(
        title: Text(verbatim: LoadText.batteryPowerLabel(power.batteryState)),
        watts: batteryWatts,
        details: []
      )
    }
  }

  private func secondaryRows(primary: PrimaryPowerReading) -> [(label: String, value: String)] {
    var rows: [(String, String)] = []
    if primary.kind == .system, let cpuWatts = power.cpuWatts {
      rows.append((String(localized: "CPU power"), LoadText.watts(cpuWatts)))
    }
    if let batteryWatts = power.batteryWatts {
      rows.append((LoadText.batteryPowerLabel(power.batteryState), LoadText.watts(batteryWatts)))
    }
    return rows
  }

  private func card(title: Text, watts: Double, details: [(label: String, value: String)]) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 5) {
        Image(icon: .bolt).font(Typography.icon(15))
        title.fontWeight(.medium)
        Spacer(minLength: 0)
      }
      .font(Typography.scaled(14, relativeTo: .footnote))
      .foregroundStyle(Palette.ink3)
      .lineLimit(1)

      Text(verbatim: LoadText.watts(watts))
        .font(Typography.scaled(28, .semibold, relativeTo: .title2))
        .tracking(-0.84)
        .monospacedDigit()
        .foregroundStyle(Palette.ink)
        .lineLimit(1)
        .minimumScaleFactor(0.75)
        .padding(.top, 4)

      if !details.isEmpty {
        VStack(spacing: 6) {
          Rectangle().fill(Palette.line).frame(height: 0.5).padding(.top, 10).padding(.bottom, 2)
          ForEach(Array(details.enumerated()), id: \.offset) { _, row in
            HStack(spacing: 8) {
              Text(verbatim: row.label)
                .foregroundStyle(Palette.ink3)
              Spacer(minLength: 8)
              Text(verbatim: row.value)
                .fontWeight(.medium)
                .foregroundStyle(Palette.ink)
                .monospacedDigit()
            }
            .font(Typography.scaled(13.5, relativeTo: .footnote))
            .lineLimit(1)
          }
        }
      }
    }
    .padding(EdgeInsets(top: 12, leading: 14, bottom: 12, trailing: 14))
    .frame(maxWidth: .infinity, alignment: .topLeading)
    .hairlineCard()
    .accessibilityElement(children: .combine)
  }
}

/// CPU and memory as a short bar and a percent each (`.crow-l`), at the foot of a computer's card in
/// the list, with the battery while it runs on one; narrower bars and "Mem" where all of it does not
/// fit.
struct LoadLine: View {
  let load: HostLoad

  var body: some View {
    ViewThatFits(in: .horizontal) {
      if load.power?.primaryReading != nil {
        line(memory: Text("Memory (RAM)"), bar: 44, showPower: true)
        line(memory: Text("Mem"), bar: 30, showPower: true)
      }
      line(memory: Text("Memory (RAM)"), bar: 44, showPower: false)
      line(memory: Text("Mem"), bar: 30, showPower: false)
      line(memory: Text("Mem"), bar: 0, showPower: false)
    }
    .font(Typography.scaled(13, relativeTo: .footnote))
    .foregroundStyle(Palette.ink3)
    .monospacedDigit()
    .lineLimit(1)
  }

  private func line(memory: Text, bar: CGFloat, showPower: Bool) -> some View {
    HStack(spacing: 14) {
      meter(
        Text("CPU"), share: load.cpu.percent / 100, fill: Palette.primaryInk, text: LoadText.percent(load.cpu.percent),
        bar: bar)
      meter(
        memory, spoken: Text("Memory (RAM)"), share: load.memory.percent / 100,
        fill: load.memory.level.fill(Palette.violet), text: LoadText.percent(load.memory.percent),
        ink: load.memory.level.ink ?? Palette.ink, bar: bar)
      if showPower, let power = load.power, power.primaryReading != nil {
        PowerMark(power: power, ink: Palette.ink)
          .fontWeight(.medium)
      }
      if let battery = load.battery, battery.onBattery {
        BatteryMark(battery: battery, text: LoadText.charge(battery) ?? "", power: load.power, ink: Palette.ink)
          .fontWeight(.medium)
      }
    }
    .fixedSize()
  }

  private func meter(
    _ name: Text, spoken: Text? = nil, share: Double, fill: Color, text: String, ink: Color = Palette.ink,
    bar: CGFloat
  ) -> some View {
    HStack(spacing: 6) {
      name
      if bar > 0 { LimitBar(share: share, fill: fill, height: 4).frame(width: bar) }
      Text(verbatim: text).fontWeight(.medium).foregroundStyle(ink).frame(minWidth: 30, alignment: .leading)
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text("\(spoken ?? name) \(text)"))
  }
}

/// CPU and memory at the end of a computer's row in a menu, with the battery while it runs on one.
struct LoadFigures: View {
  let load: HostLoad

  var body: some View {
    HStack(spacing: 4) {
      Text("CPU").foregroundStyle(Palette.faint)
      Text(verbatim: LoadText.percent(load.cpu.percent)).foregroundStyle(Palette.ink2)
      Text("Mem").foregroundStyle(Palette.faint).padding(.leading, 4)
      Text(verbatim: LoadText.percent(load.memory.percent)).foregroundStyle(load.memory.level.ink ?? Palette.ink2)
      if let battery = load.battery, battery.onBattery {
        BatteryMark(battery: battery, text: LoadText.charge(battery) ?? "", ink: Palette.ink2).padding(.leading, 4)
      }
    }
    .font(Typography.scaled(13, relativeTo: .footnote))
    .monospacedDigit()
    .lineLimit(1)
    .fixedSize()
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(
      Text(
        "CPU \(LoadText.percent(load.cpu.percent)), memory \(LoadText.percent(load.memory.percent))"
      ))
  }
}

/// The four tiles of a host's load (`.ltiles`): CPU with its line since `since`, memory, the
/// fullest disk with what it reads and writes, and the network. `detailed` is the Load page's: a
/// size up, with one more line each.
struct LoadTiles: View {
  let live: LiveLoad
  /// When the page appeared; the CPU's line starts there.
  let since: Date
  var detailed = false

  private var load: HostLoad { live.load }

  var body: some View {
    Grid(horizontalSpacing: 10, verticalSpacing: 10) {
      GridRow {
        cpu
        memory
      }
      GridRow {
        disk
        network
      }
    }
  }

  private var cpu: some View {
    let seen = live.readings(since: since)
    var lines = [LoadText.cores(load)]
    if detailed, seen.count > 1 {
      let average = seen.map(\.cpu).reduce(0, +) / Double(seen.count)
      lines.append(String(localized: "\(LoadText.percent(average)) on average"))
    }
    return LoadTile(icon: .cpu, name: Text("CPU"), lines: lines, detailed: detailed) {
      Text(verbatim: LoadText.percent(load.cpu.percent))
    } below: {
      if detailed { LimitBar(share: load.cpu.percent / 100, fill: Palette.primaryInk, height: 5) }
    } art: {
      if !detailed { Sparkline(readings: seen) }
    }
  }

  private var memory: some View {
    var lines = [LoadText.memoryOf(load.memory)]
    if detailed, let state = LoadText.memoryState(load.memory.state) { lines.append(state) }
    return LoadTile(icon: .chip, name: Text("Memory (RAM)"), lines: lines, detailed: detailed) {
      Text(verbatim: LoadText.percent(load.memory.percent))
    } below: {
      LimitBar(share: load.memory.percent / 100, fill: load.memory.level.fill(Palette.violet), height: 5)
    }
  }

  private var disk: some View {
    let disk = load.disk
    let read = LoadText.rate(load.io?.readPerSecond)
    let write = LoadText.rate(load.io?.writePerSecond)
    let io =
      detailed
      ? [String(localized: "Read \(read) (disk)"), String(localized: "Write \(write) (disk)")]
      : [String(localized: "R \(read) · W \(write)")]
    let of = disk.map { String(localized: "of \(LoadText.diskBytes($0.total))") } ?? LoadText.none
    return LoadTile(
      icon: .hardDrive, name: Text("Disk"), end: detailed ? disk?.name : nil, lines: [of] + io, detailed: detailed
    ) {
      if let disk {
        let free = LoadText.diskBytes(disk.free)
        FigureWithUnit(text: String(localized: "\(free) free (disk space)"), figure: free, detailed: detailed)
          .foregroundStyle(disk.level.ink ?? Palette.ink)
      } else {
        Text(verbatim: LoadText.none)
      }
    } below: {
      if let disk { LimitBar(share: disk.usedShare, fill: disk.level.fill(Palette.ink3), height: 5) }
    }
    .accessibilityLabel(
      Text("Disk, \(disk.map { LoadText.diskBytes($0.free) } ?? LoadText.none) free, read \(read), write \(write)"))
  }

  private var network: some View {
    let receive = LoadText.rate(load.network?.receivePerSecond)
    let send = LoadText.rate(load.network?.sendPerSecond)
    return LoadTile(
      icon: .network, name: Text("Network"), lines: detailed ? [String(localized: "↓ received · ↑ sent")] : [],
      detailed: detailed
    ) {
      VStack(alignment: .leading, spacing: 2) {
        rate("↓", receive)
        rate("↑", send)
      }
      .font(Typography.scaled(detailed ? 22 : 19, .semibold, relativeTo: .title3))
      .tracking(-0.4)
    } below: {
      EmptyView()
    }
    .accessibilityLabel(Text("Network, received \(receive), sent \(send)"))
  }

  private func rate(_ arrow: String, _ text: String) -> some View {
    HStack(spacing: 4) {
      Text(verbatim: arrow).foregroundStyle(Palette.faint)
      Text(verbatim: text)
    }
  }
}

/// A tile's figure with its unit small after it (`.lt > b small`), "142 GB free" in any language:
/// `figure` keeps the tile's size, the rest is smaller in the tertiary gray.
private struct FigureWithUnit: View {
  let text: String
  let figure: String
  var detailed = false

  var body: some View {
    var shown = AttributedString(text)
    shown.font = Typography.scaled(detailed ? 15.5 : 14, .medium, relativeTo: .subheadline)
    shown.foregroundColor = Palette.ink3
    shown.tracking = 0
    if let large = text.range(of: figure), let range = Range(large, in: shown) {
      shown[range].font = nil
      shown[range].foregroundColor = nil
      shown[range].tracking = nil
    }
    return Text(shown)
  }
}

/// One tile (`.lt`): its icon and name, a large figure, lines under it and a bar at its foot, or a
/// line drawn behind it. `detailed` draws it a size up.
struct LoadTile<Value: View, Below: View, Art: View>: View {
  let icon: ImageResource
  let name: Text
  var end: String?
  let lines: [String]
  var detailed = false
  @ViewBuilder var value: Value
  @ViewBuilder var below: Below
  @ViewBuilder var art: Art

  private let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
  @ScaledMetric(relativeTo: .title2) private var height: CGFloat = 106
  @ScaledMetric(relativeTo: .title2) private var detailedHeight: CGFloat = 132

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 5) {
        Image(icon: icon).font(Typography.icon(detailed ? 15 : 14))
        name.fontWeight(.medium)
        if let end {
          Spacer(minLength: 4)
          Text(verbatim: end).font(Typography.scaled(detailed ? 13 : 12, relativeTo: .caption)).foregroundStyle(
            Palette.faint)
        }
      }
      .font(Typography.scaled(detailed ? 14 : 13, relativeTo: .footnote))
      .foregroundStyle(Palette.ink3)
      .lineLimit(1)
      value
        .font(Typography.scaled(detailed ? 28 : 24, .semibold, relativeTo: .title2))
        .tracking(detailed ? -0.84 : -0.72)
        .monospacedDigit()
        .foregroundStyle(Palette.ink)
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .padding(.top, 4)
      ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
        Text(verbatim: line)
          .font(Typography.scaled(detailed ? 13.5 : 12.5, relativeTo: .caption))
          .foregroundStyle(Palette.ink3)
          .monospacedDigit()
          .lineLimit(1)
          .minimumScaleFactor(0.85)
          .padding(.top, 1)
      }
      Spacer(minLength: 6)
      below
    }
    .padding(EdgeInsets(top: 11, leading: 13, bottom: 12, trailing: 13))
    .frame(maxWidth: .infinity, minHeight: detailed ? detailedHeight : height, alignment: .topLeading)
    .background(alignment: .bottomTrailing) {
      GeometryReader { proxy in
        art.frame(width: proxy.size.width * 0.58, height: 44)
          .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
      }
      .clipShape(shape)
    }
    .hairlineCard()
    .accessibilityElement(children: .combine)
  }
}

extension LoadTile where Art == EmptyView {
  init(
    icon: ImageResource, name: Text, end: String? = nil, lines: [String], detailed: Bool,
    @ViewBuilder value: () -> Value, @ViewBuilder below: () -> Below
  ) {
    self.init(icon: icon, name: name, end: end, lines: lines, detailed: detailed, value: value, below: below) {
      EmptyView()
    }
  }
}

/// A line of percents with a tint under it (`.spark`), 0 to 100 from bottom to top, spread across
/// the whole width by time.
struct Sparkline: View {
  let readings: [LiveLoad.Reading]
  var value: KeyPath<LiveLoad.Reading, Double> = \.cpu
  var color: Color = Palette.primaryInk
  var tint = 0.11

  var body: some View {
    GeometryReader { proxy in
      let points = Self.points(readings, value: value, in: proxy.size)
      if points.count > 1 {
        ZStack {
          Path { path in
            path.addLines(points)
            path.addLine(to: CGPoint(x: points[points.count - 1].x, y: proxy.size.height))
            path.addLine(to: CGPoint(x: points[0].x, y: proxy.size.height))
            path.closeSubpath()
          }
          .fill(color.opacity(tint))
          Path { $0.addLines(points) }
            .stroke(color, style: StrokeStyle(lineWidth: 1.7, lineCap: .round, lineJoin: .round))
        }
      }
    }
    .accessibilityHidden(true)
  }

  static func points(
    _ readings: [LiveLoad.Reading], value: KeyPath<LiveLoad.Reading, Double>, in size: CGSize
  ) -> [CGPoint] {
    guard let first = readings.first?.at, let last = readings.last?.at else { return [] }
    let span = max(1, last - first)
    // 最多绘制 120 个采样点（宽屏像素下已远超视觉分辨极限），避免 1800 点全量构造双 Path。
    let maxPoints = 120
    let step = readings.count > maxPoints ? max(1, readings.count / maxPoints) : 1
    var out: [CGPoint] = []
    out.reserveCapacity(min(readings.count, maxPoints + 2))
    var index = 0
    while index < readings.count {
      let reading = readings[index]
      out.append(
        CGPoint(
          x: (reading.at - first) / span * size.width,
          y: size.height - 1 - min(100, max(0, reading[keyPath: value])) / 100 * (size.height - 2))
      )
      index += step
    }
    if step > 1, let tail = readings.last {
      let tailPoint = CGPoint(
        x: (tail.at - first) / span * size.width,
        y: size.height - 1 - min(100, max(0, tail[keyPath: value])) / 100 * (size.height - 2))
      if out.last != tailPoint { out.append(tailPoint) }
    }
    return out
  }
}
