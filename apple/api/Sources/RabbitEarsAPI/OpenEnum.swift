import Foundation

/// Every string enum of the spec, as `apple/scripts/open-enums.swift` rewrites the generated one: a
/// value this client does not know decodes to `unknown`, carrying the server's text, instead of
/// failing the whole response, and encoding one throws, so it is never sent; only an encoder that
/// sets `keepsUnknownValues` writes it. `init?(rawValue:)` and `allCases` know only the listed cases.
public protocol OpenEnum: RawRepresentable, Codable, Hashable, Sendable, CaseIterable
where RawValue == String, AllCases == [Self] {
    static func unknown(_ value: String) -> Self
    /// Whether this client knows the value, so it may show it, act on it or send it: false for every
    /// `unknown`, even one carrying a listed value, as `==` compares raw values alone.
    var isKnown: Bool { get }
}

extension CodingUserInfoKey {
    /// True on an encoder of what this device keeps for itself or relays as the server sent it, never
    /// of a request to the server: it writes a value its enum does not know as the server sent it.
    public static let keepsUnknownValues = CodingUserInfoKey(rawValue: "keepsUnknownValues")!
}

extension OpenEnum {
    /// Text the server wrote, as a sync row holds it; `unknown` when this client does not know it.
    public init(serverValue value: String) {
        self = Self(rawValue: value) ?? .unknown(value)
    }

    init(openFrom decoder: any Decoder) throws {
        self.init(serverValue: try decoder.singleValueContainer().decode(String.self))
    }

    func encodeKnown(to encoder: any Encoder) throws {
        guard isKnown || encoder.userInfo[.keepsUnknownValues] as? Bool == true else {
            throw EncodingError.invalidValue(
                rawValue,
                .init(codingPath: encoder.codingPath, debugDescription: "\(Self.self) does not know \(rawValue)"))
        }
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}
