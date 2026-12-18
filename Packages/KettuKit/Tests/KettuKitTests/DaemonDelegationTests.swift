import Foundation
import Synchronization
import Testing

@testable import KettuKit

private final class StubHostChannel: HostChannel {
  private let response: Mutex<JSONValue>
  private let recorded = Mutex<[(String, JSONValue)]>([])

  init(_ response: JSONValue) {
    self.response = Mutex(response)
  }

  func setResponse(_ next: JSONValue) {
    response.withLock { $0 = next }
  }

  var requests: [(method: String, params: JSONValue)] {
    recorded.withLock { $0.map { ($0.0, $0.1) } }
  }

  func request(_ method: String, _ params: JSONValue) async throws -> JSONValue {
    recorded.withLock { $0.append((method, params)) }
    return response.withLock { $0 }
  }

  func messages() -> AsyncStream<ChannelMessage> {
    AsyncStream { $0.finish() }
  }
}

@Suite struct DaemonDelegationTests {
  private let base = URL(string: "https://www.kettu.test")!

  @Test func delegateDaemonSendsExpectedPayloadAndParsesResult() async throws {
    let captured = Mutex<(path: String?, auth: String?, body: JSONValue?)>((nil, nil, nil))
    let service = AccountService(
      base: base,
      fetch: { request in
        let parsed = try request.httpBody.map { try JSONDecoder().decode(JSONValue.self, from: $0) }
        captured.withLock {
          $0 = (request.url?.path(), request.value(forHTTPHeaderField: "Authorization"), parsed)
        }
        let body = """
          {
            "familyId": "fam-daemon-1",
            "access_token": "at_1",
            "token_type": "Bearer",
            "expires_in": 3600,
            "refresh_token": "rt_daemon_1",
            "account": {
              "id": "acc-1",
              "email": "ada@example.com",
              "name": "Ada",
              "avatarUrl": "/api/v1/avatars/ada.webp"
            },
            "subscription": { "status": "active" }
          }
          """
        let response = HTTPURLResponse(
          url: request.url!, statusCode: 201, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
        return (Data(body.utf8), response)
      }
    )

    let delegated = try await service.delegateDaemon(
      "at_ios",
      clientInfo: DaemonClientInfo(name: "prod-01", os: "Linux 6.8", arch: "x64", version: "0.1.42", user: "deploy"),
      mode: .new
    )

    let seen = captured.withLock { $0 }
    #expect(seen.path == "/api/v1/me/clients/daemon")
    #expect(seen.auth == "Bearer at_ios")
    #expect(seen.body?["mode"]?.stringValue == "new")
    #expect(seen.body?["client_info"]?["kind"]?.stringValue == "daemon")
    #expect(seen.body?["client_info"]?["name"]?.stringValue == "prod-01")
    #expect(seen.body?["client_info"]?["user"]?.stringValue == "deploy")

    #expect(delegated.familyId == "fam-daemon-1")
    #expect(delegated.refreshToken == "rt_daemon_1")
    #expect(delegated.account.id == "acc-1")
    #expect(delegated.account.email == "ada@example.com")
    #expect(delegated.account.name == "Ada")
    #expect(delegated.subscription == "active")
  }

  @Test func delegateDaemonParsesDeviceLimitCounts() async {
    let service = AccountService(
      base: base,
      fetch: { request in
        let body = #"{"error":"device_limit","message":"Device limit reached","devices":5,"maxDevices":5}"#
        let response = HTTPURLResponse(
          url: request.url!, statusCode: 409, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
        return (Data(body.utf8), response)
      }
    )

    do {
      _ = try await service.delegateDaemon(
        "at_ios",
        clientInfo: DaemonClientInfo(name: "box", os: "Linux", arch: "arm64", version: "0.1.42"),
        mode: .existing
      )
      Issue.record("Expected AccountServiceError")
    } catch let error as AccountServiceError {
      #expect(error.status == 409)
      #expect(error.code == "device_limit")
      #expect(error.devices == 5)
      #expect(error.maxDevices == 5)
    } catch {
      Issue.record("Unexpected error: \(error)")
    }
  }

  @Test func revokeDaemonUsesKettuDaemonClientId() async throws {
    let capturedForm = Mutex<String>("")
    let service = AccountService(
      base: base,
      fetch: { request in
        let raw = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
        capturedForm.withLock { $0 = raw }
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
        return (Data(), response)
      }
    )

    try await service.revokeDaemon("rt_unused")
    let form = capturedForm.withLock { $0 }
    #expect(form.contains("client_id=kettu-daemon"))
    #expect(form.contains("token=rt_unused"))
    #expect(form.contains("token_type_hint=refresh_token"))
  }

  @Test func welcomeParsesDaemonMetadataAndDeviceId() {
    let json: JSONValue = [
      "type": "welcome",
      "protocol": 3,
      "host": ["name": "prod-box", "platform": "linux", "version": "0.1.42"],
      "device": ["id": "dev-123", "name": "iPhone"],
      "features": [.string(accountAttachFeature)],
      "daemon": [
        "ownRelayOnly": false,
        "clientInfo": [
          "kind": "daemon",
          "name": "prod-box",
          "os": "Linux 6.8",
          "arch": "x64",
          "version": "0.1.42",
          "user": "ubuntu",
        ],
      ],
    ]

    let welcome = Welcome(json: json)
    #expect(welcome != nil)
    #expect(welcome?.deviceId == "dev-123")
    #expect(welcome?.deviceName == "iPhone")
    #expect(welcome?.features.contains(accountAttachFeature) == true)
    #expect(welcome?.account == nil)
    #expect(welcome?.daemon?.ownRelayOnly == false)
    #expect(welcome?.daemon?.clientInfo.name == "prod-box")
    #expect(welcome?.daemon?.clientInfo.user == "ubuntu")
  }

  @Test func hostClientAccountAttachEncodesAndParsesStatus() async throws {
    let channel = StubHostChannel(["status": "attached", "accountId": "acc-1", "clientId": "fam-1"])
    let client = HostClient(channel: channel)
    let delegated = DelegatedDaemon(
      familyId: "fam-1",
      refreshToken: "rt_1",
      account: AccountProfile(id: "acc-1", email: "ada@example.com", name: "Ada", avatarURL: nil),
      subscription: "active"
    )

    let attached = try await client.accountAttach(delegated)
    #expect(attached.status == .attached)
    #expect(attached.accountId == "acc-1")
    #expect(attached.clientId == "fam-1")

    let last = try #require(channel.requests.last)
    #expect(last.method == "account.attach")
    #expect(last.params["refreshToken"]?.stringValue == "rt_1")
    #expect(last.params["subscription"]?.stringValue == "active")
    #expect(last.params["account"]?["id"]?.stringValue == "acc-1")

    channel.setResponse(["status": "other_account", "accountId": "acc-2", "clientId": nil])
    let other = try await client.accountAttach(delegated)
    #expect(other.status == .otherAccount)
  }
}
