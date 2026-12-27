import Foundation

/// Typed requests to a host's terminal host, over its terminal channel, named and shaped as the
/// desktop's terminal methods.
public struct TerminalClient: Sendable {
  public let channel: any HostChannel

  public init(channel: any HostChannel) {
    self.channel = channel
  }

  /// `folder` is where the shell starts, relative to the project and inside it, which hosts before
  /// 0.1.6 drop, starting it at the project; `sessionId` is the session it belongs to.
  public func create(
    projectPath: String, cols: Int, rows: Int, command: TerminalCommand? = nil, folder: String? = nil,
    sessionId: String? = nil
  ) async throws -> TerminalInfo {
    var params: JSONObject = ["projectPath": .string(projectPath), "cols": .int(cols), "rows": .int(rows)]
    if let command { params["command"] = try JSONValue(encoding: command) }
    if let folder { params["folder"] = .string(folder) }
    if let sessionId { params["sessionId"] = .string(sessionId) }
    return try await channel.request("terminals.create", .object(params)).decode()
  }

  /// Every terminal, or a project's. An entry this version cannot read is left out rather than
  /// failing the list.
  public func list(projectPath: String? = nil) async throws -> [TerminalInfo] {
    var params: JSONObject = [:]
    if let projectPath { params["projectPath"] = .string(projectPath) }
    let list: [JSONValue] = try await channel.request("terminals.list", .object(params)).decode()
    return list.compactMap { try? $0.decode(as: TerminalInfo.self) }
  }

  /// Names the tab; an empty name goes back to the title. Hosts before 0.1.14 throw
  /// `unknown_method`.
  public func rename(_ id: String, name: String) async throws -> TerminalInfo {
    try await channel.request("terminals.rename", ["id": .string(id), "name": .string(name)]).decode()
  }

  /// The output so far, to show first. The events after `ChannelMessage.answered(mark)` go on from
  /// where it ends; `TerminalOutput` joins the two. `marked` is false when the channel does not say
  /// that place.
  public func attach(_ id: String, mark: UUID) async throws -> (replay: String, marked: Bool) {
    let (result, marked) = try await channel.request("terminals.attach", ["id": .string(id)], mark: mark)
    return (result["replay"]?.stringValue ?? "", marked)
  }

  public func input(_ id: String, data: String) async throws {
    _ = try await channel.request("terminals.input", ["id": .string(id), "data": .string(data)])
  }

  public func resize(_ id: String, cols: Int, rows: Int) async throws {
    _ = try await channel.request("terminals.resize", ["id": .string(id), "cols": .int(cols), "rows": .int(rows)])
  }

  /// Acknowledges characters the screen has drawn, in UTF-16 units.
  public func ack(_ id: String, chars: Int) async throws {
    _ = try await channel.request("terminals.ack", ["id": .string(id), "chars": .int(chars)])
  }

  /// Ends the terminal's shell and removes it.
  public func kill(_ id: String) async throws {
    _ = try await channel.request("terminals.kill", ["id": .string(id)])
  }

  /// Starts a new shell in the same terminal after its shell exited.
  public func restart(_ id: String) async throws -> TerminalInfo {
    try await channel.request("terminals.restart", ["id": .string(id)]).decode()
  }
}
