import Foundation
import Synchronization
import Testing

@testable import KettuKit

private final class StubChannel: HostChannel {
  private let results: [String: JSONValue]
  private let asked = Mutex<[(String, JSONValue)]>([])

  init(_ results: [String: JSONValue] = [:]) { self.results = results }

  var requests: [(method: String, params: JSONValue)] { asked.withLock { $0.map { ($0.0, $0.1) } } }

  func request(_ method: String, _ params: JSONValue) async throws -> JSONValue {
    asked.withLock { $0.append((method, params)) }
    return results[method] ?? .null
  }

  func messages() -> AsyncStream<ChannelMessage> { AsyncStream { $0.finish() } }
}

private func json(_ text: String) throws -> JSONValue {
  try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
}

/// What the agents' settings pages read from a host and send back.
@Suite struct AgentSettingsTests {
  @Test func loadsOnlyTheChosenTemplateAndKeepsItsRevision() async throws {
    let revision = String(repeating: "a", count: 64)
    let channel = StubChannel([
      "roles.list": try json(
        """
        {"roles":[{"ref":"user:reviewer","title":"Reviewer","description":"","suggests":{},
        "origin":{"kind":"user"},"version":"\(revision)"}]}
        """),
      "roles.read": try json(
        """
        {"slug":"reviewer","version":"\(revision)","title":"Reviewer","description":"","suggests":{},
        "needs":{"skills":["review"],"mcp":[]},"body":"Read it."}
        """),
    ])
    let client = HostClient(channel: channel)
    let roles = try await client.kettuRoles()
    #expect(channel.requests.map(\.method) == ["roles.list"])
    var summary = try #require(roles.first)
    var draft = try await client.roleDraft(for: summary)
    #expect(draft.body == "Read it.")
    #expect(draft.needs.skills == ["review"])
    #expect(draft.version == revision)
    draft.title = "Review changes"
    try await client.saveRole(draft)
    try await client.deleteRole(draft.slug, version: draft.version)
    let requests = channel.requests
    #expect(requests.map(\.method) == ["roles.list", "roles.read", "roles.save", "roles.delete"])
    #expect(requests[1].params["name"]?.stringValue == "user:reviewer")
    for request in requests.suffix(2) {
      #expect(request.params["slug"]?.stringValue == "reviewer")
      #expect(request.params["version"]?.stringValue == revision)
      #expect(request.params["previousSlug"] == nil)
    }
    summary.version = String(repeating: "b", count: 64)
    await #expect(throws: RoleTemplateError.changed) { try await client.roleDraft(for: summary) }
    #expect(channel.requests.last?.method == "roles.read")
  }

  @Test func userTemplateWithoutRevisionCannotBeOpenedForEditing() async throws {
    let channel = StubChannel([
      "roles.list": try json(
        """
        {"roles":[{"ref":"reviewer","title":"Reviewer","description":"","suggests":{},"origin":{"kind":"user"}}]}
        """),
      "roles.read": try json(
        """
        {"slug":"reviewer","title":"Reviewer","description":"","suggests":{},
         "needs":{"skills":[],"mcp":[]},"body":"Read it."}
        """),
    ])
    let client = HostClient(channel: channel)
    let roles = try await client.kettuRoles()
    var role = try #require(roles.first)
    await #expect(throws: RoleTemplateError.changed) { try await client.roleDraft(for: role) }
    role.origin = .plugin(id: "review", name: "review", title: "Reviews")
    let source = try await client.roleDraft(for: role)
    #expect(source.body == "Read it.")
    #expect(source.version == nil)
  }

  @Test func readsEditableRoles() async throws {
    let channel = StubChannel([
      "roles.listEditable": try json(
        """
        {"rolesDir":"/tmp/roles","occupiedSlugs":["reviewer"],"roles":[
          {"ref":"reviewer","slug":"reviewer","title":"Reviewer","description":"Reads a change",
           "suggests":{"agent":"codex"},"needs":{"skills":["review"],"mcp":[]},"body":"Read it.",
           "origin":{"kind":"user"},"file":"/tmp/roles/reviewer.md"}]}
        """)
    ])
    let roles = try await HostClient(channel: channel).editableRoles()
    #expect(roles.occupiedSlugs == ["reviewer"])
    #expect(roles.roles[0].suggests.agent == "codex")
    #expect(roles.roles[0].needs.skills == ["review"])
    #expect(roles.roles[0].body == "Read it.")
  }

  @Test func editingARoleKeepsItsOriginalSlugEvenWithoutARename() async throws {
    let channel = StubChannel()
    try await HostClient(channel: channel).saveRole(
      RoleDraft(slug: "reviewer", previousSlug: "reviewer", title: "Reviewer", body: "Check the changes."))
    let sent = try #require(channel.requests.first)
    #expect(sent.method == "roles.save")
    #expect(sent.params["slug"]?.stringValue == "reviewer")
    #expect(sent.params["previousSlug"]?.stringValue == "reviewer")
  }

  @Test func newRolesAndCopiesOmitThePreviousSlug() async throws {
    let channel = StubChannel()
    let client = HostClient(channel: channel)
    try await client.saveRole(RoleDraft(slug: "reviewer", title: "Reviewer", body: "Read it."))
    try await client.saveRole(RoleDraft(slug: "reviewer-copy", title: "Reviewer (Copy)", body: "Read it."))
    #expect(channel.requests.count == 2)
    for request in channel.requests {
      #expect(request.params["previousSlug"] == nil)
    }
  }

  @Test func savesARoleUnderItsNewName() async throws {
    let channel = StubChannel()
    try await HostClient(channel: channel).saveRole(
      RoleDraft(
        slug: "auditor", previousSlug: "reviewer", title: "Auditor", suggests: RoleSuggests(effort: "high"),
        body: "Read it."))
    let sent = channel.requests[0]
    #expect(sent.method == "roles.save")
    #expect(sent.params["previousSlug"]?.stringValue == "reviewer")
    #expect(sent.params["suggests"]?.objectValue == ["effort": "high"])
    #expect(RoleDraft.slug(for: "Code Reviewer", taken: ["code-reviewer"]) == "code-reviewer-2")
    #expect(RoleDraft.slug(for: "代码评审", taken: []) == "role")
  }

  @Test func readsTheHostsOwnSshServersAndSendsThemBackWhole() async throws {
    let channel = StubChannel([
      "sshVault.discoverConfig": try json(
        """
        {"state":"ok","candidates":[
          {"alias":"web-1","host":"10.0.8.41","port":22,"username":"deploy","groups":[],"tier":"standard",
           "source":"ssh_config","configFile":"~/.ssh/config"},
          {"alias":"api","host":"10.0.8.20","port":2222,"username":"deploy","groups":[],"tier":"standard",
           "alreadyAdded":true}]}
        """),
      "sshVault.importServers": ["imported": [["id": "1"]], "skipped": []],
    ])
    let client = HostClient(channel: channel)
    let hosts = try await client.sshConfigHosts()
    #expect(hosts.map(\.alias) == ["web-1", "api"])
    #expect(hosts[1].alreadyAdded)
    #expect(try await client.importSshServers([hosts[0]]) == 1)
    #expect(channel.requests[1].params["candidates"] == .array([hosts[0].json]))
    #expect(hosts[0].json["configFile"]?.stringValue == "~/.ssh/config")
  }

  @Test func throwsWhenTheSshConfigurationCannotBeRead() async throws {
    let channel = StubChannel(["sshVault.discoverConfig": ["state": "failed", "reason": "denied"]])
    await #expect(throws: SshConfigUnread(reason: "denied")) {
      try await HostClient(channel: channel).sshConfigHosts()
    }
  }

  @Test func readsAServersLastCheckAndAnUnknownProbe() throws {
    let server = try json(
      """
      {"id":"1","alias":"api","name":"API","host":"10.0.8.20","port":22,"username":"deploy","tier":"standard",
       "lastCheck":{"status":"host_key_changed","checkedAt":5,"latencyMs":12.4,
         "offeredKey":{"algorithm":"ssh-ed25519","fingerprint":"SHA256:new"},
         "expectedKey":{"algorithm":"ssh-ed25519","fingerprint":"SHA256:old"}}}
      """
    ).decode(as: SshVaultServer.self)
    #expect(server.title == "API")
    #expect(server.lastCheck?.offeredKey?.fingerprint == "SHA256:new")
    let probe = try json(#"{"serverId":"1","status":"auth_failed"}"#).decode(as: SshProbeResult.self)
    #expect(probe.status == .authFailed)
  }

  @Test func readsAndChangesTheNewerSettings() throws {
    let patch = HostSettingsPatch()
      .agentProxy("codex", .init(mode: "custom", url: "http://127.0.0.1:7890"))
      .agentProxy("claude-code", nil)
      .startedWorking(nil)
      .strictPermissions(true)
    #expect(patch.json["agentProxies"]?["codex"]?["mode"]?.stringValue == "custom")
    #expect(patch.json["agentProxies"]?["claude-code"] == .null)
    #expect(patch.json["startedSessions"]?["working"] == .null)
    #expect(patch.json["general"]?["strictPermissions"]?.boolValue == true)

    let status = try json(#"{"driver":true,"accessibility":"granted","fullDiskAccess":"denied"}"#)
      .decode(as: ComputerUseStatus.self)
    #expect(status.fullDiskAccess == false)
  }

  @Test func startsASignInAndReadsItsPage() async throws {
    let channel = StubChannel(["agents.startAgyLogin": ["url": "https://example.com/sign-in"]])
    let page = try await HostClient(channel: channel).startAntigravitySignIn("antigravity")
    #expect(page == URL(string: "https://example.com/sign-in"))
  }

  @Test func readsWhetherBotsKeepTheirOwnMemory() throws {
    let overview = try json(#"{"enabled":true,"botEnabled":false}"#).decode(as: MemoryOverview.self)
    #expect(overview.botEnabled == false)
    #expect(try json(#"{"enabled":true}"#).decode(as: MemoryOverview.self).botEnabled == nil)
  }
}
