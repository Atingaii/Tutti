import Foundation
import Synchronization
import Testing

@testable import KettuKit

@Test func workspaceCookieStaysWithTheAccountOrigin() throws {
  let secret = String(repeating: "a", count: 43)
  let req = try TuttiWorkspace.request("/relay-token", session: "abc:" + secret, body: [:])
  #expect(req.url?.absoluteString == "https://tutti.sparkon.cn/api/workspace/relay-token")
  #expect(req.value(forHTTPHeaderField: "Cookie") == "__Host-tutti-workspace=" + secret)
  #expect(req.value(forHTTPHeaderField: "X-Tutti-Session") == "abc")
  #expect(req.httpShouldHandleCookies == false)
  #expect(throws: (any Error).self) { try TuttiWorkspace.request("//untrusted.test", session: "abc:" + secret) }
  #expect(throws: (any Error).self) { try TuttiWorkspace.request("", session: "abc\r\n:" + secret) }
}

@Test func workspaceGrantStaysAtItsApprovedOrigin() throws {
  let json =
    #"{"token":"kr1.primary.ticket","expiresAt":1820000000000,"relays":[{"url":"https://8.8.8.8","token":"kr1.edge.ticket","name":"Edge","priority":10,"online":true,"hosts":{}}]}"#
  let token = try TuttiWorkspace.grant(Data(json.utf8))
  let grant = try #require(token.workspace.first)
  var endpoint = RelayEndpoint(origin: grant.url)
  endpoint.workspaceGrant = grant
  #expect(endpoint.credential(token.token) == grant.token)
  endpoint.origin = "https://other.example"
  #expect(endpoint.credential(token.token) == nil)
  #expect(!WorkspaceGrant.eligible("https://127.0.0.1"))
  #expect(!WorkspaceGrant.eligible("https://192.168.100.100"))
  #expect(!WorkspaceGrant.eligible("https://8.8.8.8/redirect"))
  #expect(!WorkspaceGrant.eligible("https://a.relay.sparkon.cn.evil.test"))
  #expect(
    Relay.socketURL(TuttiWorkspace.origin, path: "/v1/hosts/abc/connect")?.absoluteString
      == "wss://tutti.sparkon.cn/workspace/relay/v1/hosts/abc/connect")
  #expect(
    Relay.socketURL(grant.url, path: "/v1/hosts/abc/connect")?.absoluteString == "wss://8.8.8.8/v1/hosts/abc/connect")
}

@Test func workspaceSignInBindsTheDeviceAndScopesTheDirectory() async throws {
  let secret = String(repeating: "t", count: 43)
  let key = Data(repeating: 7, count: 32)
  let json = """
    {"account":{"id":"alice","email":"alice@example.test"},"sessionId":"client",
     "machines":[{"name":"Computer","hostKey":"\(base64URL(key))","relayId":"\(String(repeating:"a",count:26))"}]}
    """
  let store = AccountStore(store: MemorySecrets())
  let workspace = TuttiWorkspace(
    store: store,
    fetch: { request in
      let url = try #require(request.url)
      var headers: [String: String] = [:]
      if url.path == "/api/workspace/login" {
        let body = try JSONDecoder().decode([String: String].self, from: request.httpBody ?? Data())
        #expect(body["deviceKey"] == base64URL(key))
        headers["Set-Cookie"] =
          "__Host-tutti-workspace=\(secret); Path=/; Max-Age=86400; HttpOnly; Secure; SameSite=Strict, __Host-kettu-workspace=; Path=/; Max-Age=0; HttpOnly; Secure; SameSite=Strict"
      } else {
        #expect(request.value(forHTTPHeaderField: "X-Tutti-Session") == "client")
        #expect(request.value(forHTTPHeaderField: "Cookie") == "__Host-tutti-workspace=" + secret)
      }
      let response = try #require(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: headers))
      return (Data(json.utf8), response)
    }, publicKey: { key })
  let member = try await workspace.login(identifier: "alice", password: "test-only")
  #expect(member.profile.id == "alice")
  #expect(await workspace.status.account?.profile.id == "alice")
  let mine = await workspace.machines(owner: "alice")
  let other = await workspace.machines(owner: "bob")
  #expect(mine?.first?.publicKey == key)
  #expect(mine?.first?.relay?.urls == [TuttiWorkspace.origin])
  var computer = try #require(mine?.first)
  #expect(!computer.belongsElsewhere(signedIn: "alice"))
  #expect(computer.belongsElsewhere(signedIn: "bob"))
  #expect(computer.belongsElsewhere(signedIn: nil))
  computer.account = nil
  #expect(computer.belongsElsewhere(signedIn: "alice"))
  #expect(computer.belongsElsewhere(signedIn: nil))
  computer.relay = nil
  #expect(!computer.belongsElsewhere(signedIn: nil))
  #expect(other == nil)
  await workspace.check()
  await workspace.signOut()
  #expect(await workspace.status.account == nil)
  let after = await workspace.machines(owner: "alice")
  #expect(after == nil)
  #expect(try store.read() == nil)
}

@Test func workspaceDeactivationRetiresTheInFlightRelayExchange() async throws {
  let (started, signal) = AsyncStream<CheckedContinuation<Void, Never>>.makeStream()
  let exchanges = Mutex(0)
  let service = RelayRegionService(
    main: TuttiWorkspace.origin, keys: [:], file: nil,
    accessToken: { _ in
      Issue.record("A workspace must only request scoped relay grants")
      return nil
    },
    exchange: {
      let number = exchanges.withLock { value in
        value += 1
        return value
      }
      if number == 1 {
        await withCheckedContinuation { (resume: CheckedContinuation<Void, Never>) in
          signal.yield(resume)
        }
      }
      return RelayToken(token: "grant-\(number)", expiresAt: Date().addingTimeInterval(3600))
    }, active: true)
  let first = Task {
    defer { signal.finish() }
    return await service.token(refused: nil)
  }
  var iterator = started.makeAsyncIterator()
  let pending = await iterator.next()
  let resume = try #require(pending)
  await service.setActive(false)
  #expect(await service.token(refused: nil) == nil)
  await service.setActive(true)
  #expect(await service.token(refused: nil) == "grant-2")
  resume.resume()
  #expect(await first.value == nil)
  #expect(await service.token(refused: nil) == "grant-2")
  #expect(exchanges.withLock { $0 } == 2)
}
