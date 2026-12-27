import KettuKit
import SwiftUI

// What the Marketplace does with a computer's Kettu plugins: installing what the user confirmed
// and changing an installed one. Each says how it went in the page's toast.

extension MarketplaceModel {
  /// The key a plugin's busy state is kept under.
  static func pluginBusy(_ id: String) -> String { "plugin:\(id)" }

  func pluginName(_ plugin: InstalledKettuPlugin) -> String {
    plugin.contents.shownTitle(locale: WorkflowLocale.code)
  }

  /// Uninstall confirmation copy, appending active memory layer fallback notice when applicable.
  static func uninstallMessage(for plugin: InstalledKettuPlugin?) -> Text {
    let base = String(
      localized:
        "It leaves with everything it brought: its skills, MCP servers, commands, roles and Workflows."
    )
    guard let activeLayers = plugin?.activeMemoryLayers, !activeLayers.isEmpty else {
      return Text(verbatim: base)
    }
    let layers = MemoryText.formattedLayers(activeLayers)
    let notice = String(
      localized:
        "Currently providing \(layers) memory. Uninstalling will automatically switch those layers back to Tutti built-in (Markdown) without deleting your local files or remote data."
    )
    return Text(verbatim: "\(base)\n\n\(notice)")
  }

  /// Installs the package a plan held. Throws why it could not, which the consent shows.
  func installPlan(_ plan: PluginPlan) async throws {
    let plugin = try await host.client.installPlugin(token: plan.token)
    kettuPlugins.keep(plugin)
    await loadKept()
    await loadCommunityInstalled(refresh: true)
    show(String(localized: "\(pluginName(plugin)) is installed."))
  }

  /// Serializes mutations for the same plugin so responses never overwrite each other.
  private func runPluginSerial<T: Sendable>(_ id: String, _ work: @escaping @MainActor () async -> T) async -> T {
    let prior = pluginTurns[id]
    let task = Task { @MainActor () -> T in
      if let prior { await prior.value }
      return await work()
    }
    let marker = Task { _ = await task.value }
    pluginTurns[id] = marker
    let result = await task.value
    if pluginTurns[id] == marker { pluginTurns[id] = nil }
    return result
  }

  /// Runs one change of an installed plugin; a failure shows as a toast. Answers whether it held.
  @discardableResult
  private func changePlugin(
    _ plugin: InstalledKettuPlugin, failure: (String, String) -> String,
    run: @escaping @MainActor () async throws -> InstalledKettuPlugin
  ) async -> InstalledKettuPlugin? {
    let key = Self.pluginBusy(plugin.id)
    guard !busy.contains(key) else { return nil }
    busy.insert(key)
    defer { busy.remove(key) }
    let name = pluginName(plugin)
    let outcome: Result<InstalledKettuPlugin, Error> = await runPluginSerial(plugin.id) {
      do {
        let next = try await run()
        self.kettuPlugins.keep(next)
        return .success(next)
      } catch {
        return .failure(error)
      }
    }
    switch outcome {
    case .success(let next):
      return next
    case .failure(let error):
      show(failure(name, error.localizedDescription), ok: false)
      return nil
    }
  }

  func setPluginOn(_ plugin: InstalledKettuPlugin, _ on: Bool) async {
    let client = host.client
    let next = await changePlugin(
      plugin,
      failure: { String(localized: "Couldn't change \($0): \($1)") },
      run: { try await client.setPluginEnabled(id: plugin.id, enabled: on) })
    if next != nil {
      await loadKept()
      if plugin.contents.memoryBackend != nil { Task { await HostMemory.of(host).load() } }
    }
  }

  /// 更新插件单个非敏感设置项，失败时抛出错误由表单提示。
  func setPluginSetting(_ plugin: InstalledKettuPlugin, key: String, value: PluginSettingValue) async throws {
    let next = try await host.client.setPluginSetting(id: plugin.id, key: key, value: value)
    kettuPlugins.keep(next)
    if next.contents.memoryBackend != nil { Task { await HostMemory.of(host).load() } }
  }

  /// 更新或清空插件敏感密钥设置，原值仅加密传给宿主钥匙串存储。
  func setPluginSecret(_ plugin: InstalledKettuPlugin, key: String, value: String?) async throws {
    let next = try await host.client.setPluginSecret(id: plugin.id, key: key, value: value)
    kettuPlugins.keep(next)
    if next.contents.memoryBackend != nil { Task { await HostMemory.of(host).load() } }
  }

  private static func channelQueueKey(_ pluginId: String, _ channel: String) -> String {
    "\(pluginId)\0\(channel)"
  }

  /// Effective notice kinds for a channel: the queued value while saving, else the stored list.
  func effectiveChannelKinds(for plugin: InstalledKettuPlugin, channel: String) -> [String] {
    let stored = PluginSwitchQueue<[String]>.normalizeChannelKinds(
      kettuPlugins.plugin(plugin.id)?.channelKinds?[channel] ?? plugin.channelKinds?[channel] ?? [])
    return pluginChannelQueues[Self.channelQueueKey(plugin.id, channel)]?.effective(stored) ?? stored
  }

  /// Effective tool-agent assignment: the queued value while saving, else the stored choice.
  func effectiveToolAgents(for plugin: InstalledKettuPlugin) -> MarketAgents {
    let stored = kettuPlugins.plugin(plugin.id)?.toolAgents ?? plugin.toolAgents ?? .all
    return pluginToolAgentQueues[plugin.id]?.effective(stored) ?? stored
  }

  func toolAgentsError(for pluginId: String) -> String? {
    pluginToolAgentQueues[pluginId]?.error
  }

  func clearToolAgentsError(for pluginId: String) {
    if pluginToolAgentQueues[pluginId]?.running == false {
      pluginToolAgentQueues[pluginId] = nil
    }
  }

  func toolAgentsDrawerOpened(for pluginId: String) {
    openToolAgentsDrawers.insert(pluginId)
    clearToolAgentsError(for: pluginId)
  }

  func toolAgentsDrawerClosed(for pluginId: String) {
    openToolAgentsDrawers.remove(pluginId)
    clearToolAgentsError(for: pluginId)
  }

  /// 更新插件某个通知渠道订阅的系统事件种类列表；连续点击时按顺序合并提交，失败时退回已确认状态。
  func setPluginChannelKinds(_ plugin: InstalledKettuPlugin, channel: String, kinds: [String]) async {
    let queueKey = Self.channelQueueKey(plugin.id, channel)
    let pluginId = plugin.id
    let name = pluginName(plugin)
    let stored = PluginSwitchQueue<[String]>.normalizeChannelKinds(
      kettuPlugins.plugin(pluginId)?.channelKinds?[channel] ?? plugin.channelKinds?[channel] ?? [])
    let normalized = PluginSwitchQueue<[String]>.normalizeChannelKinds(kinds)
    var queue = pluginChannelQueues[queueKey] ?? PluginSwitchQueue<[String]>()
    let shouldStart = queue.enqueue(stored: stored, next: normalized)
    pluginChannelQueues[queueKey] = queue
    guard shouldStart else { return }

    let client = host.client
    var failure: String?
    while true {
      let step = pluginChannelQueues[queueKey]?.nextStep() ?? .done
      switch step {
      case .settled:
        failure = nil
        pluginChannelQueues[queueKey]?.finish(error: nil)
        pluginChannelQueues[queueKey] = nil
        return
      case .done:
        pluginChannelQueues[queueKey]?.finish(error: failure)
        if let failure {
          show(failure, ok: false)
        } else {
          pluginChannelQueues[queueKey] = nil
        }
        return
      case .send(let target):
        let outcome: Result<InstalledKettuPlugin?, Error> = await runPluginSerial(pluginId) {
          guard self.kettuPlugins.plugin(pluginId) != nil else { return .success(nil) }
          do {
            return .success(try await client.setPluginChannelKinds(id: pluginId, channel: channel, kinds: target))
          } catch {
            return .failure(error)
          }
        }
        switch outcome {
        case .success(let updated?):
          kettuPlugins.keep(updated)
          pluginChannelQueues[queueKey]?.markSaved(target)
          failure = nil
        case .success(nil):
          pluginChannelQueues[queueKey]?.finish(error: nil)
          pluginChannelQueues[queueKey] = nil
          return
        case .failure(let error):
          failure = String(localized: "Couldn't update notifications for \(name): \(error.localizedDescription)")
        }
      }
    }
  }

  /// 更新插件提供的工具分配给哪些 Agent；连续点击时按顺序合并提交，失败时退回已确认状态并在抽屉内显示原因。
  func setPluginToolAgents(_ plugin: InstalledKettuPlugin, agents: MarketAgents) async {
    let pluginId = plugin.id
    let name = pluginName(plugin)
    let stored = kettuPlugins.plugin(pluginId)?.toolAgents ?? plugin.toolAgents ?? .all
    var queue = pluginToolAgentQueues[pluginId] ?? PluginSwitchQueue<MarketAgents>()
    let shouldStart = queue.enqueue(stored: stored, next: agents)
    pluginToolAgentQueues[pluginId] = queue
    guard shouldStart else { return }

    let client = host.client
    var failure: String?
    while true {
      let step = pluginToolAgentQueues[pluginId]?.nextStep() ?? .done
      switch step {
      case .settled:
        failure = nil
        pluginToolAgentQueues[pluginId]?.finish(error: nil)
        pluginToolAgentQueues[pluginId] = nil
        return
      case .done:
        let keepingError = openToolAgentsDrawers.contains(pluginId)
        let toastFailure = pluginToolAgentQueues[pluginId]?.finish(error: failure, keepingErrorInQueue: keepingError)
        if !keepingError || failure == nil { pluginToolAgentQueues[pluginId] = nil }
        if let toastFailure { show(toastFailure, ok: false) }
        return
      case .send(let target):
        let outcome: Result<InstalledKettuPlugin?, Error> = await runPluginSerial(pluginId) {
          guard self.kettuPlugins.plugin(pluginId) != nil else { return .success(nil) }
          do {
            return .success(try await client.setPluginToolAgents(id: pluginId, agents: target))
          } catch {
            return .failure(error)
          }
        }
        switch outcome {
        case .success(let updated?):
          kettuPlugins.keep(updated)
          pluginToolAgentQueues[pluginId]?.markSaved(target)
          failure = nil
        case .success(nil):
          pluginToolAgentQueues[pluginId]?.finish(error: nil)
          pluginToolAgentQueues[pluginId] = nil
          return
        case .failure(let error):
          failure = String(localized: "Couldn't update tool agents for \(name): \(error.localizedDescription)")
        }
      }
    }
  }

  /// 重新加载本地开发插件目录。
  func reloadPlugin(_ plugin: InstalledKettuPlugin) async {
    let client = host.client
    let next = await changePlugin(
      plugin,
      failure: { String(localized: "Couldn't reload \($0): \($1)") },
      run: { try await client.reloadPlugin(id: plugin.id) })
    if let next {
      await loadKept()
      show(String(localized: "Reloaded \(pluginName(next))."))
    }
  }

  /// Looks for a newer version of one plugin and says what it found.
  func checkPluginUpdate(_ plugin: InstalledKettuPlugin) async {
    let key = Self.pluginBusy(plugin.id)
    guard !busy.contains(key) else { return }
    busy.insert(key)
    defer { busy.remove(key) }
    let name = pluginName(plugin)
    let client = host.client
    let outcome: Result<[InstalledKettuPlugin], Error> = await runPluginSerial(plugin.id) {
      do {
        let found = try await client.checkPluginUpdates(id: plugin.id)
        for item in found { self.kettuPlugins.keep(item) }
        return .success(found)
      } catch {
        return .failure(error)
      }
    }
    do {
      let found = try outcome.get()
      let now = found.first { $0.id == plugin.id }
      if let error = now?.updateError {
        show(String(localized: "Couldn't check \(name) for an update: \(error)"), ok: false)
      } else if now?.held != nil {
        show(String(localized: "\(name) has an update that asks for more. Review it to update."))
      } else if let now, now.revision != plugin.revision {
        show(String(localized: "\(name) updated to \(now.contents.version ?? "")."))
        await loadKept()
      } else {
        show(String(localized: "\(name) is up to date."))
      }
      await loadCommunityInstalled(refresh: true)
    } catch {
      show(String(localized: "Couldn't check \(name) for an update: \(error.localizedDescription)"), ok: false)
    }
  }

  /// Installs the update the user agreed to. Throws why it could not, which the card shows.
  func applyHeldUpdate(_ plugin: InstalledKettuPlugin) async throws {
    let client = host.client
    let outcome: Result<InstalledKettuPlugin, Error> = await runPluginSerial(plugin.id) {
      do {
        let next = try await client.applyPluginUpdate(id: plugin.id)
        self.kettuPlugins.keep(next)
        return .success(next)
      } catch {
        return .failure(error)
      }
    }
    do {
      let next = try outcome.get()
      await loadKept()
      await loadCommunityInstalled(refresh: true)
      show(String(localized: "\(pluginName(next)) updated to \(next.contents.version ?? "")."))
    } catch {
      // The update may have grown since it was shown; read again so the card says so.
      await kettuPlugins.load()
      throw error
    }
  }

  func declineHeldUpdate(_ plugin: InstalledKettuPlugin) async {
    let client = host.client
    await changePlugin(
      plugin,
      failure: { String(localized: "Couldn't change \($0): \($1)") },
      run: { try await client.declinePluginUpdate(id: plugin.id) })
  }

  func rollBackPlugin(_ plugin: InstalledKettuPlugin) async {
    let client = host.client
    let next = await changePlugin(
      plugin,
      failure: { String(localized: "Couldn't roll \($0) back: \($1)") },
      run: { try await client.rollBackPlugin(id: plugin.id) })
    if let next {
      await loadKept()
      show(String(localized: "\(pluginName(next)) rolled back to \(next.contents.version ?? "")."))
    }
  }

  /// Removes a plugin with everything it brought.
  func uninstallPlugin(_ plugin: InstalledKettuPlugin) async {
    let key = Self.pluginBusy(plugin.id)
    guard !busy.contains(key) else { return }
    busy.insert(key)
    defer { busy.remove(key) }
    let client = host.client
    let outcome: Result<Void, Error> = await runPluginSerial(plugin.id) {
      do {
        try await client.uninstallPlugin(id: plugin.id)
        self.kettuPlugins.drop(plugin.id)
        return .success(())
      } catch {
        return .failure(error)
      }
    }
    do {
      try outcome.get()
      await loadKept()
      await loadCommunityInstalled(refresh: true)
      if plugin.contents.memoryBackend != nil || plugin.activeMemoryLayers?.isEmpty == false {
        Task { await HostMemory.of(host).load() }
      }
      show(String(localized: "\(pluginName(plugin)) is uninstalled."))
    } catch {
      show(String(localized: "Couldn't uninstall \(pluginName(plugin)): \(error.localizedDescription)"), ok: false)
    }
  }
}
