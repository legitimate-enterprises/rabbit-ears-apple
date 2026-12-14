// open-enums.swift <directory>: rewrites each string enum the OpenAPI generator wrote into the
// directory's Swift files as an OpenEnum (api/Sources/RabbitEarsAPI/OpenEnum.swift), so a value
// this client does not know decodes to `unknown` instead of failing the whole response. A string
// enum in any other form fails the run before any file is written.
import Foundation

struct Unopenable: Error, CustomStringConvertible {
    let description: String
}

let header = #/( *)@frozen public enum (\w+): String, Codable, Hashable, Sendable, CaseIterable \{/#
/// A string enum that is not a struct's coding keys.
let stringEnum = #/enum \w+: String\b(?!, CodingKey \{)/#
let caseLine = #/ *case (\w+) = "([^"\\]*)"/#

/// `source` with every string enum opened.
func opened(_ source: String, _ file: String) throws -> String {
    var lines = source.components(separatedBy: "\n")[...]
    var out: [String] = []
    while let line = lines.popFirst() {
        guard let match = line.wholeMatch(of: header) else {
            if line.contains(stringEnum) { throw Unopenable(description: "\(file): cannot open \(line)") }
            out.append(line)
            continue
        }
        let indent = String(match.1)
        let name = String(match.2)
        var cases: [(name: String, raw: String)] = []
        while true {
            guard let next = lines.popFirst() else { throw Unopenable(description: "\(file): \(name) never closes") }
            if next == indent + "}" { break }
            guard next.hasPrefix(indent + "    "), let known = next.wholeMatch(of: caseLine), known.1 != "unknown"
            else { throw Unopenable(description: "\(file): cannot open \(name) at \(next)") }
            cases.append((String(known.1), String(known.2)))
        }
        out += open(name, cases).map { indent + $0 }
    }
    return out.joined(separator: "\n")
}

func open(_ name: String, _ cases: [(name: String, raw: String)]) -> [String] {
    var lines = ["@frozen public enum \(name): OpenEnum {"]
    lines += cases.map { "    case \($0.name)" }
    lines += [
        "    /// A value this client does not know, as the server sent it.",
        "    case unknown(String)",
        "    public static let allCases: [Self] = [\(cases.map { ".\($0.name)" }.joined(separator: ", "))]",
        "    public init?(rawValue: String) {",
        "        switch rawValue {",
    ]
    lines += cases.map { "        case \"\($0.raw)\": self = .\($0.name)" }
    lines += [
        "        default: return nil", "        }", "    }", "    public var rawValue: String {",
        "        switch self {",
    ]
    lines += cases.map { "        case .\($0.name): \"\($0.raw)\"" }
    lines += [
        "        case .unknown(let value): value",
        "        }",
        "    }",
        "    public var isKnown: Bool { if case .unknown = self { false } else { true } }",
        "    public init(from decoder: any Decoder) throws { try self.init(openFrom: decoder) }",
        "    public func encode(to encoder: any Encoder) throws { try encodeKnown(to: encoder) }",
        "}",
    ]
    return lines
}

do {
    let directory = URL(fileURLWithPath: CommandLine.arguments[1])
    let names = try FileManager.default.contentsOfDirectory(atPath: directory.path).filter { $0.hasSuffix(".swift") }
    var rewritten: [(URL, String)] = []
    for name in names.sorted() {
        let url = directory.appendingPathComponent(name)
        let source = try String(contentsOf: url, encoding: .utf8)
        let result = try opened(source, name)
        if result != source { rewritten.append((url, result)) }
    }
    for (url, result) in rewritten { try result.write(to: url, atomically: true, encoding: .utf8) }
} catch {
    FileHandle.standardError.write(Data("open-enums: \(error)\n".utf8))
    exit(1)
}
