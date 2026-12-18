import Foundation

/// Helper for 8-character short pairing codes (such as `K7M9-P4X2`) backed by the Kettu account
/// service. Short codes resolve to a standard `https://kettu.sh/pair#...` link and still require
/// the Noise IKpsk1 handshake and explicit 6-digit verification code confirmation on the host.
public enum ShortPairingCode: Sendable {
  /// Unambiguous uppercase alphabet matching the account service (excludes 0, O, 1, I, L).
  public static let alphabet = "23456789ABCDEFGHJKMNPQRSTUVWXYZ"
  /// Number of characters excluding the display hyphen.
  public static let length = 8

  private static let allowedChars = Set(alphabet)
  private static let timeout: TimeInterval = 8

  /// Failure reason returned when redeeming a short pairing code.
  public enum RedeemError: Error, Equatable, Sendable {
    case invalid
    case notFound
    case rateLimited
    case unreachable
  }

  /// Normalizes a user-entered 8-character short pairing code into `XXXX-XXXX` format, ignoring
  /// case, whitespace, and hyphens, or returns nil when invalid.
  public static func normalize(_ raw: String) -> String? {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    var cleaned = ""
    cleaned.reserveCapacity(length)
    for scalar in trimmed.unicodeScalars {
      if CharacterSet.whitespacesAndNewlines.contains(scalar)
        || scalar == "-" || scalar == "\u{2010}" || scalar == "\u{2011}"
        || scalar == "\u{2012}" || scalar == "\u{2013}" || scalar == "\u{2014}"
        || scalar == "\u{2015}"
      {
        continue
      }
      let ch = Character(scalar)
      guard allowedChars.contains(ch) else { return nil }
      cleaned.append(ch)
    }
    guard cleaned.count == length else { return nil }
    let split = cleaned.index(cleaned.startIndex, offsetBy: 4)
    return "\(cleaned[..<split])-\(cleaned[split...])"
  }

  /// Exchanges an 8-character short pairing code for its underlying `PairingCode`.
  public static func redeem(
    _ rawCode: String,
    base: URL = AccountService.production,
    fetch: AccountService.Fetch? = nil
  ) async throws -> PairingCode {
    guard let normalized = normalize(rawCode) else {
      throw RedeemError.invalid
    }
    guard let url = URL(string: "/api/v1/pairing-codes/redeem", relativeTo: base) else {
      throw RedeemError.unreachable
    }
    var request = URLRequest(url: url, timeoutInterval: timeout)
    request.httpMethod = "POST"
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.httpBody = try JSONEncoder().encode(["code": normalized])

    let data: Data
    let response: HTTPURLResponse
    do {
      if let fetch {
        (data, response) = try await fetch(request)
      } else {
        let (rawData, rawResponse) = try await URLSession.shared.data(for: request)
        guard let http = rawResponse as? HTTPURLResponse else {
          throw RedeemError.unreachable
        }
        data = rawData
        response = http
      }
    } catch is CancellationError {
      throw CancellationError()
    } catch let error as RedeemError {
      throw error
    } catch {
      throw RedeemError.unreachable
    }

    switch response.statusCode {
    case 200:
      struct Reply: Decodable {
        let link: String
      }
      guard let reply = try? JSONDecoder().decode(Reply.self, from: data),
        let code = PairingCode(link: reply.link)
      else {
        throw RedeemError.unreachable
      }
      return code
    case 400:
      throw RedeemError.invalid
    case 404:
      throw RedeemError.notFound
    case 429:
      throw RedeemError.rateLimited
    default:
      throw RedeemError.unreachable
    }
  }
}
