import Foundation

extension JSONValue {
  /// Reads JSON text with Foundation's parser, much faster than decoding `JSONValue` with
  /// `JSONDecoder`, which tries each kind of value in turn. A whole number is an `int`, as there.
  public init(parsing data: Data) throws {
    self = try Self(parsed: Self.object(parsing: data))
  }

  /// Reads JSON text a host wrote into Foundation's objects.
  ///
  /// JavaScript writes half a surrogate pair, as an emoji cut in two leaves, as an escape on its
  /// own, which Foundation refuses with the whole text. Such text is read again with U+FFFD in the
  /// place of each half; text Foundation takes at once is never touched.
  public static func object(parsing data: Data) throws -> Any {
    do {
      return try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
    } catch {
      guard let whole = replacingLoneSurrogates(in: data) else { throw error }
      return try JSONSerialization.jsonObject(with: whole, options: [.fragmentsAllowed])
    }
  }

  /// The JSON text with each `\uXXXX` escape that is half a surrogate pair written as `\ufffd`,
  /// which is as long; nil when it has none.
  private static func replacingLoneSurrogates(in data: Data) -> Data? {
    var text = [UInt8](data)
    let backslash = UInt8(ascii: "\\")

    /// The UTF-16 unit of the `\uXXXX` escape at `index`, nil when there is none.
    func unit(at index: Int) -> UInt16? {
      guard index + 6 <= text.count, text[index] == backslash, text[index + 1] == UInt8(ascii: "u") else { return nil }
      var unit: UInt16 = 0
      for digit in text[(index + 2)..<(index + 6)] {
        guard let value = Character(UnicodeScalar(digit)).hexDigitValue else { return nil }
        unit = unit << 4 | UInt16(value)
      }
      return unit
    }

    var replaced = false
    var index = 0
    while index < text.count {
      guard text[index] == backslash else {
        index += 1
        continue
      }
      guard let first = unit(at: index) else {
        // Another escape, such as a backslash's own, whose second character starts none.
        index += 2
        continue
      }
      if UTF16.isLeadSurrogate(first), let second = unit(at: index + 6), UTF16.isTrailSurrogate(second) {
        index += 12
        continue
      }
      if UTF16.isSurrogate(first) {
        text.replaceSubrange((index + 2)..<(index + 6), with: "fffd".utf8)
        replaced = true
      }
      index += 6
    }
    return replaced ? Data(text) : nil
  }

  private init(parsed object: Any) throws {
    switch object {
    case let string as String:
      self = .string(string)
    case let number as NSNumber:
      if CFGetTypeID(number) == CFBooleanGetTypeID() {
        self = .bool(number.boolValue)
      } else {
        // The hosts write JavaScript numbers, which a double holds exactly.
        let double = number.doubleValue
        self = Int(exactly: double).map(JSONValue.int) ?? .double(double)
      }
    case let array as [Any]:
      self = .array(try array.map(JSONValue.init(parsed:)))
    case let object as [String: Any]:
      var values = JSONObject(minimumCapacity: object.count)
      for (key, value) in object { values[key] = try JSONValue(parsed: value) }
      self = .object(values)
    case is NSNull:
      self = .null
    default:
      throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "Not a JSON value"))
    }
  }
}

/// Decodes a `Decodable` value straight from a `JSONValue`, as `JSONDecoder` does from the value's
/// text with its default strategies. Foundation decodes only from text, which cost every typed
/// read an encode and a decode of the whole value.
enum JSONValueDecoder {
  static func decode<T: Decodable>(_ type: T.Type, from value: JSONValue) throws -> T {
    try Node(value: value, codingPath: []).unbox(type)
  }

  fileprivate struct Node: Decoder, SingleValueDecodingContainer {
    let value: JSONValue
    let codingPath: [any CodingKey]
    var userInfo: [CodingUserInfoKey: Any] { [:] }

    func container<Key: CodingKey>(keyedBy type: Key.Type) throws -> KeyedDecodingContainer<Key> {
      guard case .object(let object) = value else { throw mismatch(JSONObject.self) }
      return KeyedDecodingContainer(Keyed<Key>(object: object, codingPath: codingPath))
    }

    func unkeyedContainer() throws -> any UnkeyedDecodingContainer {
      guard case .array(let array) = value else { throw mismatch([JSONValue].self) }
      return Unkeyed(array: array, codingPath: codingPath)
    }

    func singleValueContainer() throws -> any SingleValueDecodingContainer { self }

    /// The value as `T`, taking the JSON forms of the host's values as they are, and the types
    /// `JSONDecoder` reads in its own way as it does.
    func unbox<T: Decodable>(_ type: T.Type) throws -> T {
      if T.self == JSONValue.self { return value as! T }
      if T.self == JSONObject.self {
        guard case .object(let object) = value else { throw mismatch(T.self) }
        return object as! T
      }
      if T.self == Data.self {
        switch value {
        case .bytes(let data): return data as! T
        case .string(let base64):
          guard let data = Data(base64Encoded: base64) else {
            throw DecodingError.dataCorrupted(.init(codingPath: codingPath, debugDescription: "Not base64"))
          }
          return data as! T
        default: throw mismatch(T.self)
        }
      }
      if T.self == URL.self {
        guard case .string(let string) = value, let url = URL(string: string) else { throw mismatch(T.self) }
        return url as! T
      }
      if T.self == Decimal.self {
        switch value {
        case .int(let int): return Decimal(int) as! T
        case .double(let double): return Decimal(double) as! T
        default: throw mismatch(T.self)
        }
      }
      return try T(from: self)
    }

    func mismatch(_ type: Any.Type) -> DecodingError {
      .typeMismatch(type, .init(codingPath: codingPath, debugDescription: "Expected \(type), found \(value)"))
    }

    func integer<T: FixedWidthInteger>(_ type: T.Type) throws -> T {
      switch value {
      case .int(let int): if let exact = T(exactly: int) { return exact }
      case .double(let double): if let exact = T(exactly: double) { return exact }
      default: break
      }
      throw mismatch(T.self)
    }

    func decodeNil() -> Bool { value == .null }

    func decode(_ type: Bool.Type) throws -> Bool {
      guard case .bool(let bool) = value else { throw mismatch(type) }
      return bool
    }

    func decode(_ type: String.Type) throws -> String {
      guard case .string(let string) = value else { throw mismatch(type) }
      return string
    }

    func decode(_ type: Double.Type) throws -> Double {
      guard let number = value.numberValue else { throw mismatch(type) }
      return number
    }

    func decode(_ type: Float.Type) throws -> Float {
      guard let number = value.numberValue else { throw mismatch(type) }
      return Float(number)
    }

    func decode(_ type: Int.Type) throws -> Int { try integer(type) }
    func decode(_ type: Int8.Type) throws -> Int8 { try integer(type) }
    func decode(_ type: Int16.Type) throws -> Int16 { try integer(type) }
    func decode(_ type: Int32.Type) throws -> Int32 { try integer(type) }
    func decode(_ type: Int64.Type) throws -> Int64 { try integer(type) }
    func decode(_ type: UInt.Type) throws -> UInt { try integer(type) }
    func decode(_ type: UInt8.Type) throws -> UInt8 { try integer(type) }
    func decode(_ type: UInt16.Type) throws -> UInt16 { try integer(type) }
    func decode(_ type: UInt32.Type) throws -> UInt32 { try integer(type) }
    func decode(_ type: UInt64.Type) throws -> UInt64 { try integer(type) }
    func decode<T: Decodable>(_ type: T.Type) throws -> T { try unbox(type) }
  }

  private struct Index: CodingKey {
    let intValue: Int?
    var stringValue: String { "Index \(intValue ?? 0)" }
    init(_ index: Int) { intValue = index }
    init?(stringValue: String) { nil }
    init?(intValue: Int) { self.intValue = intValue }
  }

  private struct Keyed<Key: CodingKey>: KeyedDecodingContainerProtocol {
    let object: JSONObject
    let codingPath: [any CodingKey]

    var allKeys: [Key] { object.keys.compactMap(Key.init(stringValue:)) }

    func contains(_ key: Key) -> Bool { object[key.stringValue] != nil }

    private func node(_ key: Key) throws -> Node {
      guard let value = object[key.stringValue] else {
        throw DecodingError.keyNotFound(
          key, .init(codingPath: codingPath, debugDescription: "No value for key \(key.stringValue)"))
      }
      return Node(value: value, codingPath: codingPath + [key])
    }

    func decodeNil(forKey key: Key) throws -> Bool { try node(key).decodeNil() }
    func decode(_ type: Bool.Type, forKey key: Key) throws -> Bool { try node(key).decode(type) }
    func decode(_ type: String.Type, forKey key: Key) throws -> String { try node(key).decode(type) }
    func decode(_ type: Double.Type, forKey key: Key) throws -> Double { try node(key).decode(type) }
    func decode(_ type: Float.Type, forKey key: Key) throws -> Float { try node(key).decode(type) }
    func decode(_ type: Int.Type, forKey key: Key) throws -> Int { try node(key).decode(type) }
    func decode(_ type: Int8.Type, forKey key: Key) throws -> Int8 { try node(key).decode(type) }
    func decode(_ type: Int16.Type, forKey key: Key) throws -> Int16 { try node(key).decode(type) }
    func decode(_ type: Int32.Type, forKey key: Key) throws -> Int32 { try node(key).decode(type) }
    func decode(_ type: Int64.Type, forKey key: Key) throws -> Int64 { try node(key).decode(type) }
    func decode(_ type: UInt.Type, forKey key: Key) throws -> UInt { try node(key).decode(type) }
    func decode(_ type: UInt8.Type, forKey key: Key) throws -> UInt8 { try node(key).decode(type) }
    func decode(_ type: UInt16.Type, forKey key: Key) throws -> UInt16 { try node(key).decode(type) }
    func decode(_ type: UInt32.Type, forKey key: Key) throws -> UInt32 { try node(key).decode(type) }
    func decode(_ type: UInt64.Type, forKey key: Key) throws -> UInt64 { try node(key).decode(type) }
    func decode<T: Decodable>(_ type: T.Type, forKey key: Key) throws -> T { try node(key).unbox(type) }

    func nestedContainer<NestedKey: CodingKey>(keyedBy type: NestedKey.Type, forKey key: Key) throws
      -> KeyedDecodingContainer<NestedKey>
    {
      try node(key).container(keyedBy: type)
    }

    func nestedUnkeyedContainer(forKey key: Key) throws -> any UnkeyedDecodingContainer {
      try node(key).unkeyedContainer()
    }

    func superDecoder() throws -> any Decoder {
      Node(value: object["super"] ?? .null, codingPath: codingPath)
    }

    func superDecoder(forKey key: Key) throws -> any Decoder {
      Node(value: object[key.stringValue] ?? .null, codingPath: codingPath + [key])
    }
  }

  /// Moves on only past an element it decoded, as `JSONDecoder`'s does, so a caller may try a
  /// failed element again as another type.
  private struct Unkeyed: UnkeyedDecodingContainer {
    let array: [JSONValue]
    let codingPath: [any CodingKey]
    var currentIndex = 0

    var count: Int? { array.count }
    var isAtEnd: Bool { currentIndex >= array.count }

    private func node() throws -> Node {
      guard !isAtEnd else {
        throw DecodingError.valueNotFound(
          JSONValue.self, .init(codingPath: codingPath + [Index(currentIndex)], debugDescription: "At the end"))
      }
      return Node(value: array[currentIndex], codingPath: codingPath + [Index(currentIndex)])
    }

    private mutating func next<T>(_ read: (Node) throws -> T) throws -> T {
      let value = try read(node())
      currentIndex += 1
      return value
    }

    mutating func decodeNil() throws -> Bool {
      guard try node().decodeNil() else { return false }
      currentIndex += 1
      return true
    }

    mutating func decode(_ type: Bool.Type) throws -> Bool { try next { try $0.decode(type) } }
    mutating func decode(_ type: String.Type) throws -> String { try next { try $0.decode(type) } }
    mutating func decode(_ type: Double.Type) throws -> Double { try next { try $0.decode(type) } }
    mutating func decode(_ type: Float.Type) throws -> Float { try next { try $0.decode(type) } }
    mutating func decode(_ type: Int.Type) throws -> Int { try next { try $0.decode(type) } }
    mutating func decode(_ type: Int8.Type) throws -> Int8 { try next { try $0.decode(type) } }
    mutating func decode(_ type: Int16.Type) throws -> Int16 { try next { try $0.decode(type) } }
    mutating func decode(_ type: Int32.Type) throws -> Int32 { try next { try $0.decode(type) } }
    mutating func decode(_ type: Int64.Type) throws -> Int64 { try next { try $0.decode(type) } }
    mutating func decode(_ type: UInt.Type) throws -> UInt { try next { try $0.decode(type) } }
    mutating func decode(_ type: UInt8.Type) throws -> UInt8 { try next { try $0.decode(type) } }
    mutating func decode(_ type: UInt16.Type) throws -> UInt16 { try next { try $0.decode(type) } }
    mutating func decode(_ type: UInt32.Type) throws -> UInt32 { try next { try $0.decode(type) } }
    mutating func decode(_ type: UInt64.Type) throws -> UInt64 { try next { try $0.decode(type) } }
    mutating func decode<T: Decodable>(_ type: T.Type) throws -> T { try next { try $0.unbox(type) } }

    mutating func nestedContainer<NestedKey: CodingKey>(keyedBy type: NestedKey.Type) throws
      -> KeyedDecodingContainer<NestedKey>
    {
      try next { try $0.container(keyedBy: type) }
    }

    mutating func nestedUnkeyedContainer() throws -> any UnkeyedDecodingContainer {
      try next { try $0.unkeyedContainer() }
    }

    mutating func superDecoder() throws -> any Decoder { try next { $0 } }
  }
}
