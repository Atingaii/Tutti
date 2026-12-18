import Foundation

// Kettu's plugins on a host: the `plugins.*` requests, and the commands and roles its plugins and the
// user's own folder hold. Hosts before plugins do not know the methods; a call to one fails with
// words that say so, never with an empty answer.

extension HostClient {
  /// The call, with a host that does not know the method answering in words the person can act on.
  private func plugin<T: Decodable>(_ method: String, _ params: JSONValue = .null, as type: T.Type = T.self)
    async throws -> T
  {
    do {
      return try await call(method, params)
    } catch let error as HostRequestError where error.unknownMethod {
      throw HostRequestError(code: error.code, message: PluginsUnavailable.message)
    }
  }

  private func pluginSend(_ method: String, _ params: JSONValue) async throws {
    do {
      try await send(method, params)
    } catch let error as HostRequestError where error.unknownMethod {
      throw HostRequestError(code: error.code, message: PluginsUnavailable.message)
    }
  }

  // MARK: Installed

  public func plugins() async throws -> [InstalledKettuPlugin] {
    try await plugin("plugins.list", .null, as: PluginList.self).plugins
  }

  /// Reads a package from its source and says what it holds and would run. Nothing is installed and
  /// nothing of it runs; the answer's token names the package for `installPlugin`.
  public func inspectPlugin(_ source: PluginSource) async throws -> PluginPlan {
    try await plugin("plugins.inspect", ["source": try JSONValue(encoding: source)])
  }

  /// Installs the package an inspection showed, once the user confirmed it.
  public func installPlugin(token: String) async throws -> InstalledKettuPlugin {
    try await plugin("plugins.install", ["token": .string(token)])
  }

  public func discardPlugin(token: String) async throws {
    try await pluginSend("plugins.discard", ["token": .string(token)])
  }

  /// Removes the plugin with every item it brought.
  public func uninstallPlugin(id: String) async throws {
    try await pluginSend("plugins.uninstall", ["pluginId": .string(id)])
  }

  public func setPluginEnabled(id: String, enabled: Bool) async throws -> InstalledKettuPlugin {
    try await plugin("plugins.setEnabled", ["pluginId": .string(id), "enabled": .bool(enabled)])
  }

  /// Sets a setting the plugin declares, other than a secret, to a value its declaration takes.
  public func setPluginSetting(id: String, key: String, value: PluginSettingValue) async throws
    -> InstalledKettuPlugin
  {
    try await plugin(
      "plugins.setSetting", ["pluginId": .string(id), "key": .string(key), "value": value.json])
  }

  /// Sets a secret the plugin declares, or with nil clears it. The host keeps it in the system's key
  /// store and never gives it back: the plugin's `secretsSet` only says it is set.
  public func setPluginSecret(id: String, key: String, value: String?) async throws -> InstalledKettuPlugin {
    try await plugin(
      "plugins.setSecret",
      ["pluginId": .string(id), "key": .string(key), "value": value.map(JSONValue.string) ?? .null])
  }

  /// 更新插件单个通知渠道订阅的通知类型列表；传空数组即关闭该渠道。
  public func setPluginChannelKinds(id: String, channel: String, kinds: [String]) async throws -> InstalledKettuPlugin {
    try await plugin(
      "plugins.setChannelKinds",
      ["pluginId": .string(id), "channel": .string(channel), "kinds": .array(kinds.map(JSONValue.string))])
  }

  /// 更新插件工具分配给哪些 Agent。
  public func setPluginToolAgents(id: String, agents: MarketAgents) async throws -> InstalledKettuPlugin {
    try await plugin(
      "plugins.setToolAgents",
      ["pluginId": .string(id), "agents": try JSONValue(encoding: agents)])
  }

  /// 重新加载本地开发中的插件文件夹。
  public func reloadPlugin(id: String) async throws -> InstalledKettuPlugin {
    try await plugin("plugins.reload", ["pluginId": .string(id)])
  }

  /// Looks for newer versions, of one plugin or all: a newer one is installed and the one before
  /// kept, but one that adds a script or asks for more waits as the plugin's `held`.
  public func checkPluginUpdates(id: String? = nil) async throws -> [InstalledKettuPlugin] {
    try await plugin(
      "plugins.checkUpdates", id.map { ["pluginId": .string($0)] } ?? [:], as: PluginList.self
    ).plugins
  }

  /// The user's answer to an update that waits: install it.
  public func applyPluginUpdate(id: String) async throws -> InstalledKettuPlugin {
    try await plugin("plugins.applyUpdate", ["pluginId": .string(id)])
  }

  /// The user's answer to an update that waits: stay on the version in place.
  public func declinePluginUpdate(id: String) async throws -> InstalledKettuPlugin {
    try await plugin("plugins.declineUpdate", ["pluginId": .string(id)])
  }

  /// Goes back to the version before the last update.
  public func rollBackPlugin(id: String) async throws -> InstalledKettuPlugin {
    try await plugin("plugins.rollBack", ["pluginId": .string(id)])
  }

  /// The plugins Claude Code and Codex agents have of their own, which Kettu only lists.
  public func ownPlugins(refresh: Bool = false) async throws -> AgentOwnPlugins {
    try await call("market.ownPlugins", refresh ? ["refresh": true] : [:])
  }

  // MARK: The composer and the thread

  /// What the plugins that are on declare for the composer's `@` menu and for links in replies.
  public func pluginRefs() async throws -> [PluginRefSource] {
    try await plugin("plugins.refs", .null, as: PluginRefList.self).plugins
  }

  /// The items a plugin's mention source offers for what was typed after the `@`. A script that
  /// fails, hangs or answers badly gives a failure with why, never an error.
  public func searchMentions(pluginId: String, source: String, query: String) async throws -> PluginMentionResult {
    try await plugin(
      "plugins.mentionSearch",
      ["pluginId": .string(pluginId), "source": .string(source), "query": .string(query)])
  }

  /// The card a plugin gives for a link in a reply, when it names the address.
  public func pluginLinkCard(pluginId: String, link: String, url: String) async throws -> PluginLinkResult {
    try await plugin(
      "plugins.linkCard", ["pluginId": .string(pluginId), "link": .string(link), "url": .string(url)])
  }

  // MARK: Plugin views

  /// Reads the current declarative view content from an enabled plugin's script.
  public func pluginViewData(
    pluginId: String, viewId: String, params: [String: String] = [:]
  ) async throws -> PluginViewResult {
    var payload: JSONObject = ["pluginId": .string(pluginId), "viewId": .string(viewId)]
    if !params.isEmpty {
      payload["params"] = .object(params.mapValues(JSONValue.string))
    }
    return try await plugin("plugins.viewData", .object(payload))
  }

  /// Runs a declared action on a plugin view (optionally for a row or with form values).
  public func pluginViewAction(
    pluginId: String, viewId: String, params: [String: String] = [:], action: String,
    row: String? = nil, values: [String: PluginFormValue]? = nil
  ) async throws -> PluginViewActionResult {
    var payload: JSONObject = [
      "pluginId": .string(pluginId),
      "viewId": .string(viewId),
      "action": .string(action),
    ]
    if !params.isEmpty {
      payload["params"] = .object(params.mapValues(JSONValue.string))
    }
    if let row { payload["row"] = .string(row) }
    if let values { payload["values"] = .object(values.mapValues(\.json)) }
    return try await plugin("plugins.viewAction", .object(payload))
  }

  /// Kettu's commands that the plugins that are on and the user's own folder hold, for the slash list.
  public func kettuCommands() async throws -> [KettuCommand] {
    try await plugin("commands.list", .null, as: CommandList.self).commands
  }

  /// Kettu's roles that the plugins that are on and the user's own folder hold, for New session.
  public func kettuRoles() async throws -> [KettuRole] {
    try await plugin("roles.list", .null, as: RoleList.self).roles
  }

  private struct PluginList: Decodable { var plugins: [InstalledKettuPlugin] }
  private struct PluginRefList: Decodable { var plugins: [PluginRefSource] }
  private struct CommandList: Decodable { var commands: [KettuCommand] }
  private struct RoleList: Decodable { var roles: [KettuRole] }
}

/// What a plugin call says when the host does not know the method.
public enum PluginsUnavailable {
  public static var message: String {
    t("Plugins need a newer Kettu on this computer. Update Kettu there, then try again.")
  }
}

/// A plugin in one Claude Code or Codex agent's own configuration, which Kettu only lists.
public struct AgentOwnPlugin: Hashable, Sendable, Codable {
  /// `<name>@<marketplace>`, as the harness names it.
  public var id: String
  /// `claude-code` or `codex`.
  public var harness: String
  public var agentId: String
  public var version: String?
  public var enabled: Bool

  /// Its name without the marketplace.
  public var name: String {
    guard let at = id.lastIndex(of: "@"), at > id.startIndex else { return id }
    return String(id[..<at])
  }
}

public struct AgentOwnPlugins: Hashable, Sendable, Codable {
  public struct Failure: Hashable, Sendable, Codable {
    public var agentId: String
    public var message: String
  }

  public var plugins: [AgentOwnPlugin]
  public var errors: [Failure]
}
