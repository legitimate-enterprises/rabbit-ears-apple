#!/usr/bin/env bash
# open-enums.swift rewrites every string enum the generator writes, and only
# those, into the form below; any string enum it cannot rewrite fails the
# run and leaves every file as it was.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

mkdir "$tmp/out"
cat > "$tmp/out/Types.swift" <<'SWIFT'
public enum Components {
    public enum Schemas {
        /// - Remark: Generated from `#/components/schemas/Platform`.
        @frozen public enum Platform: String, Codable, Hashable, Sendable, CaseIterable {
            case web = "web"
            case _internal = "internal"
        }
        public struct Station: Codable, Hashable, Sendable {
            @frozen public enum StatusPayload: String, Codable, Hashable, Sendable, CaseIterable {
                case offAir = "off_air"
            }
            public var status: Components.Schemas.Station.StatusPayload
            public enum CodingKeys: String, CodingKey {
                case status
            }
        }
    }
}
@frozen public enum Output: Sendable, Hashable {
    case ok(Ok)
}
SWIFT
cat > "$tmp/expected.swift" <<'SWIFT'
public enum Components {
    public enum Schemas {
        /// - Remark: Generated from `#/components/schemas/Platform`.
        @frozen public enum Platform: OpenEnum {
            case web
            case _internal
            /// A value this client does not know, as the server sent it.
            case unknown(String)
            public static let allCases: [Self] = [.web, ._internal]
            public init?(rawValue: String) {
                switch rawValue {
                case "web": self = .web
                case "internal": self = ._internal
                default: return nil
                }
            }
            public var rawValue: String {
                switch self {
                case .web: "web"
                case ._internal: "internal"
                case .unknown(let value): value
                }
            }
            public var isKnown: Bool { if case .unknown = self { false } else { true } }
            public init(from decoder: any Decoder) throws { try self.init(openFrom: decoder) }
            public func encode(to encoder: any Encoder) throws { try encodeKnown(to: encoder) }
        }
        public struct Station: Codable, Hashable, Sendable {
            @frozen public enum StatusPayload: OpenEnum {
                case offAir
                /// A value this client does not know, as the server sent it.
                case unknown(String)
                public static let allCases: [Self] = [.offAir]
                public init?(rawValue: String) {
                    switch rawValue {
                    case "off_air": self = .offAir
                    default: return nil
                    }
                }
                public var rawValue: String {
                    switch self {
                    case .offAir: "off_air"
                    case .unknown(let value): value
                    }
                }
                public var isKnown: Bool { if case .unknown = self { false } else { true } }
                public init(from decoder: any Decoder) throws { try self.init(openFrom: decoder) }
                public func encode(to encoder: any Encoder) throws { try encodeKnown(to: encoder) }
            }
            public var status: Components.Schemas.Station.StatusPayload
            public enum CodingKeys: String, CodingKey {
                case status
            }
        }
    }
}
@frozen public enum Output: Sendable, Hashable {
    case ok(Ok)
}
SWIFT
cp "$tmp/out/Types.swift" "$tmp/Client.swift"
cp "$tmp/out/Types.swift" "$tmp/out/Client.swift"
swift "$here/open-enums.swift" "$tmp/out"
diff -u "$tmp/expected.swift" "$tmp/out/Types.swift"
diff -u "$tmp/expected.swift" "$tmp/out/Client.swift"

# reject <what> <line>: a file holding <line> fails the run and nothing is written.
reject() {
    rm -rf "$tmp/bad"
    mkdir "$tmp/bad"
    cp "$tmp/Client.swift" "$tmp/bad/Client.swift"
    printf '%s\n' "$2" > "$tmp/bad/Types.swift"
    if swift "$here/open-enums.swift" "$tmp/bad" > "$tmp/log" 2>&1; then
        echo "open-enums.swift accepted $1" >&2
        exit 1
    fi
    cmp -s "$tmp/Client.swift" "$tmp/bad/Client.swift" || { echo "open-enums.swift wrote despite $1" >&2; exit 1; }
}
reject 'a case named unknown' "$(printf '%s\n' \
    '@frozen public enum Kind: String, Codable, Hashable, Sendable, CaseIterable {' \
    '    case unknown = "unknown"' '}')"
reject 'a string enum of another form' \
    '@frozen public enum Kind: String, Codable, Hashable, Sendable {'
reject 'an escaped raw value' "$(printf '%s\n' \
    '@frozen public enum Kind: String, Codable, Hashable, Sendable, CaseIterable {' \
    '    case quoted = "a\"b"' '}')"
reject 'an enum left open at the end' \
    '@frozen public enum Kind: String, Codable, Hashable, Sendable, CaseIterable {'
echo "open-enums: ok"
