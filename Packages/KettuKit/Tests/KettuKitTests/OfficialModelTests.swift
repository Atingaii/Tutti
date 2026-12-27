import Foundation
import Testing

@testable import KettuKit

@Suite struct OfficialModelTests {
  private func options(_ names: [String]) throws -> [ConfigOption] {
    let choices = names.enumerated().map {
      ["value": $0.offset == 0 ? "opus" : "model\($0.offset)", "name": $0.element]
    }
    let json: [[String: Any]] = [
      [
        "id": "model", "name": "Model", "category": "model", "kind": "select", "type": "select", "value": "opus",
        "choices": choices,
      ]
    ]
    return try JSONDecoder().decode([ConfigOption].self, from: JSONSerialization.data(withJSONObject: json))
  }

  @Test func onAProviderTheAgentsOwnModelsKeepTheirNames() throws {
    let session = try options(["gpt-6.3-astra"])
    let own = try options(["My Opus", "My Sonnet"])
    #expect(session.officialModel(own: own, onProvider: true)?.choices?.map(\.name) == ["My Opus", "My Sonnet"])
    #expect(session.officialModel(own: own, onProvider: false)?.choices?.map(\.name) == ["gpt-6.3-astra"])
    #expect(session.officialModel(own: nil, onProvider: true)?.choices?.map(\.name) == ["gpt-6.3-astra"])
  }
}
