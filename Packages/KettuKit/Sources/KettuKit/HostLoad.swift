import Foundation

// A host's load (`src/shared/host-load.ts`): totals of the whole computer, CPU, memory, disk,
// network, power and battery. A device watches it with a lease it renews while a page shows it; the
// host reads it only then, keeps nothing and sends it only to its owner's devices.

/// The host's constants for its load, as `src/shared/host-load.ts` names them.
public enum HostLoadProtocol {
  /// The welcome's feature of a host that reads its load; an older host has none of its methods.
  public static let feature = "load"
  /// How long a `host.load.watch` lasts unless the device asks again.
  public static let lease: TimeInterval = 30
  /// A watch is renewed this long before its lease would run out.
  public static let renew: TimeInterval = lease - 10
  /// How often a watched host sends `host.load`.
  public static let read: TimeInterval = 2
  /// The disk turns yellow under 10 GB free and red under 2 GB, in decimal bytes.
  public static let diskWarnBytes: Double = 10e9
  public static let diskCriticalBytes: Double = 2e9
  /// On battery, the battery turns yellow at 20% or less and red at 10% or less.
  public static let batteryWarnPercent: Double = 20
  public static let batteryCriticalPercent: Double = 10
}

/// How a figure stands against its limits, for its color.
public enum LoadLevel: Hashable, Sendable {
  case ok, warn, critical
}

public struct HostBattery: Decodable, Hashable, Sendable {
  /// Unknown on Windows.
  public var percent: Double?
  public var charging: Bool
  public var onBattery: Bool
  /// Until empty on battery, until full while charging; nil when the system has no estimate.
  public var minutesLeft: Double?

  public init(percent: Double?, charging: Bool, onBattery: Bool, minutesLeft: Double? = nil) {
    self.percent = percent
    self.charging = charging
    self.onBattery = onBattery
    self.minutesLeft = minutesLeft
  }

  /// Yellow at 20% or less and red at 10% or less, only while it runs on battery.
  public var level: LoadLevel {
    guard onBattery, let percent else { return .ok }
    if percent <= HostLoadProtocol.batteryCriticalPercent { return .critical }
    return percent <= HostLoadProtocol.batteryWarnPercent ? .warn : .ok
  }
}

/// Direction of battery power flow when a battery power reading is available.
public enum HostBatteryPowerState: String, Hashable, Sendable {
  case charging, discharging, idle
}

/// The headline power reading for compact load headers: whole-system first, else CPU only.
public struct PrimaryPowerReading: Hashable, Sendable {
  public enum Kind: Hashable, Sendable {
    case system, cpu
  }

  public var kind: Kind
  public var watts: Double

  public init(kind: Kind, watts: Double) {
    self.kind = kind
    self.watts = watts
  }
}

/// Unprivileged power consumption readings reported by a host, in watts.
/// Malformed payloads and empty objects fail decoding so `HostLoad.power` degrades cleanly to `nil`.
public struct HostPowerLoad: Decodable, Hashable, Sendable {
  /// Whole-system power draw in watts; nil when the OS or hardware does not reliably report it.
  public var systemWatts: Double?
  /// CPU package power draw in watts (e.g. Linux RAPL); nil when unavailable.
  public var cpuWatts: Double?
  /// Battery charge or discharge power magnitude in watts; nil when unavailable.
  public var batteryWatts: Double?
  /// Direction of `batteryWatts` when a battery power reading is present.
  public var batteryState: HostBatteryPowerState?

  public init(
    systemWatts: Double? = nil,
    cpuWatts: Double? = nil,
    batteryWatts: Double? = nil,
    batteryState: HostBatteryPowerState? = nil
  ) {
    self.systemWatts = Self.normalizedWatts(systemWatts)
    self.cpuWatts = Self.normalizedWatts(cpuWatts)
    self.batteryWatts = Self.normalizedWatts(batteryWatts)
    // Strip `batteryState` whenever `batteryWatts` is absent so direction never stands alone.
    self.batteryState = self.batteryWatts != nil ? batteryState : nil
  }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    let system = try Self.decodeOptionalWatts(from: container, forKey: .systemWatts)
    let cpu = try Self.decodeOptionalWatts(from: container, forKey: .cpuWatts)
    let battery = try Self.decodeOptionalWatts(from: container, forKey: .batteryWatts)
    guard system != nil || cpu != nil || battery != nil else {
      throw DecodingError.dataCorrupted(
        .init(
          codingPath: decoder.codingPath,
          debugDescription: "HostPowerLoad requires at least one valid wattage reading"
        )
      )
    }

    var state: HostBatteryPowerState?
    if container.contains(.batteryState), !(try container.decodeNil(forKey: .batteryState)) {
      let raw = try container.decode(String.self, forKey: .batteryState)
      guard let parsed = HostBatteryPowerState(rawValue: raw) else {
        throw DecodingError.dataCorruptedError(
          forKey: .batteryState,
          in: container,
          debugDescription: "Unknown battery power state: \(raw)"
        )
      }
      if battery != nil { state = parsed }
    }

    self.systemWatts = system
    self.cpuWatts = cpu
    self.batteryWatts = battery
    self.batteryState = state
  }

  private enum CodingKeys: String, CodingKey {
    case systemWatts, cpuWatts, batteryWatts, batteryState
  }

  private static func normalizedWatts(_ value: Double?) -> Double? {
    guard let value, value.isFinite, value >= 0 else { return nil }
    return value == 0 ? 0 : value
  }

  private static func decodeOptionalWatts(
    from container: KeyedDecodingContainer<CodingKeys>,
    forKey key: CodingKeys
  ) throws -> Double? {
    guard container.contains(key) else { return nil }
    if try container.decodeNil(forKey: key) { return nil }
    let value = try container.decode(Double.self, forKey: key)
    guard value.isFinite, value >= 0 else {
      throw DecodingError.dataCorruptedError(
        forKey: key,
        in: container,
        debugDescription: "Power reading must be a non-negative finite number"
      )
    }
    return value == 0 ? 0 : value
  }

  /// Picks the single overview power reading for a load header: whole-system power when available,
  /// otherwise CPU package power explicitly tagged as `.cpu`. Never promotes battery power alone.
  public var primaryReading: PrimaryPowerReading? {
    if let systemWatts, systemWatts.isFinite, systemWatts >= 0 {
      return PrimaryPowerReading(kind: .system, watts: systemWatts == 0 ? 0 : systemWatts)
    }
    if let cpuWatts, cpuWatts.isFinite, cpuWatts >= 0 {
      return PrimaryPowerReading(kind: .cpu, watts: cpuWatts == 0 ? 0 : cpuWatts)
    }
    return nil
  }

  /// Formats a power reading in watts rounded to one decimal place without a trailing `.0`:
  /// `"10.3 W"`, `"30 W"`. Returns `"–"` for non-finite or negative values rather than fabricating `"0 W"`.
  public static func formatWatts(_ watts: Double) -> String {
    guard watts.isFinite, watts >= 0 else { return "–" }
    let rounded = (watts * 10).rounded() / 10
    let clean = rounded == 0 ? 0 : rounded
    if clean.rounded() == clean {
      return String(format: "%.0f W", locale: Locale(identifier: "en_US_POSIX"), clean)
    }
    return String(format: "%.1f W", locale: Locale(identifier: "en_US_POSIX"), clean)
  }
}

public struct HostLoad: Decodable, Hashable, Sendable {
  public struct CPU: Decodable, Hashable, Sendable {
    /// The whole computer's, or a container's share of its CPU limit: 0 to 100.
    public var percent: Double
    /// Cores, or a container's CPU limit in cores.
    public var cores: Double

    public init(percent: Double, cores: Double) {
      self.percent = percent
      self.cores = cores
    }
  }

  public enum MemoryState: String, Hashable, Sendable {
    case plenty, tight, critical, unknown
  }

  public struct Memory: Decodable, Hashable, Sendable {
    /// Bytes.
    public var used: Double
    public var total: Double
    /// The system's own judgment, or by the share available where it has none.
    public var state: MemoryState

    public init(used: Double, total: Double, state: MemoryState) {
      self.used = used
      self.total = total
      self.state = state
    }

    public init(from decoder: any Decoder) throws {
      let container = try decoder.container(keyedBy: CodingKeys.self)
      used = try container.decode(Double.self, forKey: .used)
      total = try container.decode(Double.self, forKey: .total)
      let raw = try container.decodeIfPresent(String.self, forKey: .state)
      state = raw.flatMap(MemoryState.init(rawValue:)) ?? .unknown
    }

    private enum CodingKeys: String, CodingKey { case used, total, state }

    /// The share in use, in percent.
    public var percent: Double { total > 0 ? min(100, max(0, used / total * 100)) : 0 }

    /// Yellow when the system finds it tight and red when critical.
    public var level: LoadLevel {
      switch state {
      case .critical: .critical
      case .tight: .warn
      case .plenty, .unknown: .ok
      }
    }
  }

  /// Of the volumes holding a project or Kettu's data, the one with the least free space.
  public struct Disk: Decodable, Hashable, Sendable {
    public var name: String
    /// Bytes free for the user, with the purgeable space macOS counts as available.
    public var free: Double
    public var total: Double

    public init(name: String, free: Double, total: Double) {
      self.name = name
      self.free = free
      self.total = total
    }

    /// The share in use, 0 to 1.
    public var usedShare: Double { total > 0 ? min(1, max(0, (total - free) / total)) : 0 }

    /// Yellow under 10 GB free and red under 2 GB.
    public var level: LoadLevel {
      if free < HostLoadProtocol.diskCriticalBytes { return .critical }
      return free < HostLoadProtocol.diskWarnBytes ? .warn : .ok
    }
  }

  /// The whole computer's disk reads and writes, in bytes per second.
  public struct IO: Decodable, Hashable, Sendable {
    public var readPerSecond: Double
    public var writePerSecond: Double

    public init(readPerSecond: Double, writePerSecond: Double) {
      self.readPerSecond = readPerSecond
      self.writePerSecond = writePerSecond
    }
  }

  /// Received and sent over the physical interfaces, in bytes per second.
  public struct Network: Decodable, Hashable, Sendable {
    public var receivePerSecond: Double
    public var sendPerSecond: Double

    public init(receivePerSecond: Double, sendPerSecond: Double) {
      self.receivePerSecond = receivePerSecond
      self.sendPerSecond = sendPerSecond
    }
  }

  /// When it was read, in milliseconds since the epoch.
  public var at: Double
  public var cpu: CPU
  public var memory: Memory
  /// Nil when it could not be read, as is `io` or `network` for a reading now and then.
  public var disk: Disk?
  public var io: IO?
  public var network: Network?
  /// Nil without a battery, and on Windows while it runs on mains.
  public var battery: HostBattery?
  /// Unprivileged power consumption readings in watts; nil when unavailable or malformed.
  public var power: HostPowerLoad?
  /// A daemon in a container: CPU and memory are its limits, disk activity and network its own.
  public var container: Bool

  public init(
    at: Double, cpu: CPU, memory: Memory, disk: Disk? = nil, io: IO? = nil, network: Network? = nil,
    battery: HostBattery? = nil, power: HostPowerLoad? = nil, container: Bool = false
  ) {
    self.at = at
    self.cpu = cpu
    self.memory = memory
    self.disk = disk
    self.io = io
    self.network = network
    self.battery = battery
    self.power = power
    self.container = container
  }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    at = try container.decode(Double.self, forKey: .at)
    cpu = try container.decode(CPU.self, forKey: .cpu)
    memory = try container.decode(Memory.self, forKey: .memory)
    // A part that does not read is left out rather than failing the whole reading.
    disk = try? container.decodeIfPresent(Disk.self, forKey: .disk)
    io = try? container.decodeIfPresent(IO.self, forKey: .io)
    network = try? container.decodeIfPresent(Network.self, forKey: .network)
    battery = try? container.decodeIfPresent(HostBattery.self, forKey: .battery)
    power = try? container.decodeIfPresent(HostPowerLoad.self, forKey: .power)
    self.container = (try? container.decodeIfPresent(Bool.self, forKey: .container)) == true
  }

  private enum CodingKeys: String, CodingKey { case at, cpu, memory, disk, io, network, battery, power, container }

  /// The reading the host's JSON carries in a `host.load` event, or nil for any other event.
  public init?(event json: JSONValue) {
    guard json["type"]?.stringValue == "host.load",
      let load = try? (json["load"] ?? .null).decode(as: HostLoad.self)
    else { return nil }
    self = load
  }
}

/// `host.load.watch`'s answer: the load now.
public struct HostLoadWatch: Decodable, Hashable, Sendable {
  public var load: HostLoad

  public init(load: HostLoad) {
    self.load = load
  }
}

/// A host's load as the pages that follow it show it: the latest reading, and the CPU and memory of
/// each one since the watch began, for the lines drawn from what a page received.
public struct LiveLoad: Hashable, Sendable {
  public struct Reading: Hashable, Sendable {
    /// When the host read it, in milliseconds since the epoch.
    public var at: Double
    /// When this device got it, by its own clock, which a page that appeared later compares with.
    public var received: Date
    public var cpu: Double
    public var memory: Double
  }

  /// How far back the readings go: an hour at one every 2 s.
  public static let kept: Double = 60 * 60 * 1000

  public var load: HostLoad
  /// Oldest first.
  public var readings: [Reading]

  public init(_ load: HostLoad, received: Date = Date()) {
    self.load = load
    readings = []
    receive(load, received: received)
  }

  /// A reading heard while watching; one no newer than the last is only shown, not drawn again.
  public mutating func receive(_ load: HostLoad, received: Date = Date()) {
    self.load = load
    guard (readings.last?.at ?? -.infinity) < load.at else { return }
    readings.append(Reading(at: load.at, received: received, cpu: load.cpu.percent, memory: load.memory.percent))
    if let first = readings.first, first.at <= load.at - Self.kept {
      readings.removeAll { $0.at <= load.at - Self.kept }
    }
  }

  /// The readings this device got since `date`, as a page that appeared then draws them.
  public func readings(since date: Date) -> [Reading] {
    readings.filter { $0.received >= date }
  }
}

extension HostClient {
  /// The host's load now, then `host.load` every 2 s until the lease runs out; asking again renews
  /// it.
  public func watchLoad() async throws -> HostLoadWatch {
    try await call("host.load.watch")
  }

  public func unwatchLoad() async throws {
    try await send("host.load.unwatch", .null)
  }
}
