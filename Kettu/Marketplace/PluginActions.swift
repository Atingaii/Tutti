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

  /// Installs the package a plan held. Throws why it could not, which the consent shows.
  func installPlan(_ plan: PluginPlan) async throws {
    let plugin = try await host.client.installPlugin(token: plan.token)
    kettuPlugins.keep(plugin)
    await loadKept()
    await loadCommunityInstalled(refresh: true)
    show(String(localized: "\(pluginName(plugin)) is installed."))
  }

  /// Runs one change of an installed plugin; a failure shows as a toast. Answers whether it held.
  @discardableResult
  private func changePlugin(
    _ plugin: InstalledKettuPlugin, failure: (String, String) -> String,
    run: () async throws -> InstalledKettuPlugin
  ) async -> InstalledKettuPlugin? {
    let key = Self.pluginBusy(plugin.id)
    guard !busy.contains(key) else { return nil }
    busy.insert(key)
    defer { busy.remove(key) }
    do {
      let next = try await run()
      kettuPlugins.keep(next)
      return next
    } catch {
      show(failure(pluginName(plugin), error.localizedDescription), ok: false)
      return nil
    }
  }

  func setPluginOn(_ plugin: InstalledKettuPlugin, _ on: Bool) async {
    let client = host.client
    let next = await changePlugin(
      plugin,
      failure: { String(localized: "Couldn't change \($0): \($1)") },
      run: { try await client.setPluginEnabled(id: plugin.id, enabled: on) })
    if next != nil { await loadKept() }
  }

  /// 更新插件单个非敏感设置项，失败时抛出错误由表单提示。
  func setPluginSetting(_ plugin: InstalledKettuPlugin, key: String, value: PluginSettingValue) async throws {
    let next = try await host.client.setPluginSetting(id: plugin.id, key: key, value: value)
    kettuPlugins.keep(next)
  }

  /// 更新或清空插件敏感密钥设置，原值仅加密传给宿主钥匙串存储。
  func setPluginSecret(_ plugin: InstalledKettuPlugin, key: String, value: String?) async throws {
    let next = try await host.client.setPluginSecret(id: plugin.id, key: key, value: value)
    kettuPlugins.keep(next)
  }

  /// 更新插件某个通知渠道订阅的系统事件种类列表。
  func setPluginChannelKinds(_ plugin: InstalledKettuPlugin, channel: String, kinds: [String]) async {
    let client = host.client
    _ = await changePlugin(
      plugin,
      failure: { String(localized: "Couldn't update notifications for \($0): \($1)") },
      run: { try await client.setPluginChannelKinds(id: plugin.id, channel: channel, kinds: kinds) })
  }

  /// 更新插件提供的工具分配给哪些 Agent。
  func setPluginToolAgents(_ plugin: InstalledKettuPlugin, agents: MarketAgents) async {
    let client = host.client
    _ = await changePlugin(
      plugin,
      failure: { String(localized: "Couldn't update tool agents for \($0): \($1)") },
      run: { try await client.setPluginToolAgents(id: plugin.id, agents: agents) })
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
    do {
      let found = try await host.client.checkPluginUpdates(id: plugin.id)
      for item in found { kettuPlugins.keep(item) }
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
    do {
      let next = try await host.client.applyPluginUpdate(id: plugin.id)
      kettuPlugins.keep(next)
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
    do {
      try await host.client.uninstallPlugin(id: plugin.id)
      kettuPlugins.drop(plugin.id)
      await loadKept()
      await loadCommunityInstalled(refresh: true)
      show(String(localized: "\(pluginName(plugin)) is uninstalled."))
    } catch {
      show(String(localized: "Couldn't uninstall \(pluginName(plugin)): \(error.localizedDescription)"), ok: false)
    }
  }
}
