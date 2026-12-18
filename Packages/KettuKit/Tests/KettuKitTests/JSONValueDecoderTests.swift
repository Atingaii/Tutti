import Foundation
import Testing

@testable import KettuKit

// Reading a value straight from its JSON form gives what JSONDecoder gives from its text.

private func viaText<T: Decodable>(_ value: JSONValue, as type: T.Type) throws -> T {
  try JSONDecoder().decode(T.self, from: JSONEncoder().encode(value))
}

private func expectSame<T: Decodable & Equatable>(_ value: JSONValue, as type: T.Type) {
  let direct = Result { try value.decode(as: T.self) }
  let text = Result { try viaText(value, as: T.self) }
  switch (direct, text) {
  case (.success(let a), .success(let b)): #expect(a == b)
  case (.failure, .failure): break
  default: Issue.record("Read \(T.self) as \(direct) directly, \(text) from text")
  }
}

private let session: JSONValue = [
  "id": "s1", "agentId": "fake-agent", "projectPath": "/tmp/project", "acpSessionId": "acp-1", "status": "running",
  "title": "Fix it", "config": [], "commands": [], "usage": nil, "error": nil, "turnStartedAt": 1_731_600_000_000,
  "turnStartUsed": nil, "createdAt": 1, "updatedAt": 1.5, "parentId": nil, "origin": "user", "subagent": nil,
  "routine": nil, "queue": [], "queuePaused": false, "future": ["kept": true],
]

private let tool: JSONValue = [
  "kind": "tool", "id": "t:1", "title": "Run", "toolKind": "execute", "status": "completed",
  "content": [["type": "diff", "path": "a.swift", "oldText": nil, "newText": "let a = 1"]],
  "locations": [["path": "a.swift", "line": 3]], "rawInput": ["command": ["ls", "-la"], "timeout": 1.5],
  "permission": [
    "requestId": "r1",
    "options": [
      ["id": "auto", "name": "Auto", "kind": "allow_once", "preferred": true],
      ["id": "keep", "name": "Keep planning", "kind": "reject_once", "note": true],
    ],
  ],
  "permissionResult": ["optionId": "yes", "kind": "allow_once", "device": ["id": "d1", "name": "Lin's iPad"]],
]

@Suite struct JSONValueDecoding {
  @Test func parsesTextAsJSONDecoderDoes() throws {
    let text = #"""
      {"a":1,"b":1.5,"c":-0,"d":true,"e":null,"f":"café 🦊","g":[1,"2",false,{"h":[]}],
      "i":12345678901234567890,"j":1731600000000,"k":0.1,"l":-42,"m":1e3,"n":false,"o":{}}
      """#
    let data = Data(text.utf8)
    #expect(try JSONValue(parsing: data) == JSONDecoder().decode(JSONValue.self, from: data))
    #expect(try JSONValue(parsing: Data("7".utf8)) == .int(7))
    #expect(throws: (any Error).self) { try JSONValue(parsing: Data("{".utf8)) }
  }

  @Test func readsTheHostsValuesAsJSONDecoderDoes() {
    expectSame(session, as: SessionView.self)
    expectSame(tool, as: ToolEntry.self)
    expectSame(["kind": "user", "id": "e:1", "content": [["type": "text", "text": "Hi"]]], as: UserEntry.self)
    expectSame(
      ["kind": "agent", "id": "m:1", "markdown": "Hel", "attachments": [], "streaming": true], as: AgentEntry.self)
    expectSame(
      ["kind": "turn_end", "id": "x", "stopReason": "end_turn", "durationMs": 1200], as: TurnEndEntry.self)
    expectSame(
      [
        "kind": "device_access", "id": "d:1", "deviceId": "ios-sim:1A2B", "deviceName": "iPhone 17 Pro",
        "decision": "always", "after": "m:1", "device": ["id": "9ed0", "name": "Lin's iPhone"],
      ], as: DeviceAccessEntry.self)
    expectSame(
      [
        "kind": "takeover", "id": "t:1", "agentId": "codex", "turns": 3, "omitted": 1, "carried": "Earlier turns",
      ], as: TakeoverEntry.self)
    // Values that do not fit fail both ways.
    expectSame(["kind": "turn_end", "id": "x", "durationMs": 1.5], as: TurnEndEntry.self)
    expectSame(["kind": "user", "id": 3], as: UserEntry.self)
  }

  @Test func readsNumbersBytesAndOptionalsAsJSONDecoderDoes() throws {
    expectSame(.int(3), as: Double.self)
    expectSame(.double(3), as: Int.self)
    expectSame(.double(3.5), as: Int.self)
    expectSame(.int(300), as: UInt8.self)
    expectSame(.int(-1), as: UInt.self)
    expectSame(.string("3"), as: Int.self)
    expectSame(.null, as: Int?.self)
    expectSame(["a": nil, "b": 1], as: [String: Int?].self)
    expectSame(.string("https://kettu.sh/a?b=1"), as: URL.self)
    expectSame(.string(Data("hi".utf8).base64EncodedString()), as: Data.self)
    expectSame(.double(1_000_000.25), as: Date.self)
    #expect(try JSONValue.bytes(Data([1, 2])).decode(as: Data.self) == Data([1, 2]))
  }

  @Test func triesAFailedElementAgainAsAnotherType() throws {
    struct Lossy: Decodable, Equatable {
      var numbers: [Int] = []
      init(from decoder: any Decoder) throws {
        var list = try decoder.unkeyedContainer()
        while !list.isAtEnd {
          if let number = try? list.decode(Int.self) {
            numbers.append(number)
          } else {
            _ = try list.decode(JSONValue.self)
          }
        }
      }
    }
    expectSame([1, "two", 3, nil, 4], as: Lossy.self)
    let mixed: JSONValue = [1, "two", 3]
    #expect(try mixed.decode(as: Lossy.self).numbers == [1, 3])
  }
}
