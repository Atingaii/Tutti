import Foundation
import Testing
@testable import KettuKit

@Test func workspaceCookieStaysWithTheAccountOrigin() throws {
  let secret = String(repeating:"a",count:43)
  let req = try TuttiWorkspace.request("/relay-token",session:"abc:"+secret,body:[:])
  #expect(req.url?.absoluteString == "https://tutti.sparkon.cn/api/workspace/relay-token")
  #expect(req.value(forHTTPHeaderField:"Cookie") == "__Host-tutti-workspace="+secret)
  #expect(req.value(forHTTPHeaderField:"X-Tutti-Session") == "abc")
  #expect(req.httpShouldHandleCookies == false)
  #expect(throws: (any Error).self) { try TuttiWorkspace.request("//untrusted.test",session:"abc:"+secret) }
  #expect(throws: (any Error).self) { try TuttiWorkspace.request("",session:"abc\r\n:"+secret) }
}

@Test func workspaceGrantStaysAtItsApprovedOrigin() throws {
  let json = #"{"token":"kr1.primary.ticket","expiresAt":1820000000000,"relays":[{"url":"https://8.8.8.8","token":"kr1.edge.ticket","name":"Edge","priority":10,"online":true,"hosts":{}}]}"#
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
  #expect(Relay.socketURL(TuttiWorkspace.origin,path:"/v1/hosts/abc/connect")?.absoluteString == "wss://tutti.sparkon.cn/workspace/relay/v1/hosts/abc/connect")
  #expect(Relay.socketURL(grant.url,path:"/v1/hosts/abc/connect")?.absoluteString == "wss://8.8.8.8/v1/hosts/abc/connect")
}
