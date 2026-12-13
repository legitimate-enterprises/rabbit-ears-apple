import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Writes the `store-` attachments of a screenshot run into `screenshots/<device>/`, once every one is
/// valid: a known name at the device's size, and the whole set unless the run took only some.
struct ScreenshotExport {
    struct TestAttachments: Decodable {
        let attachments: [Attachment]
    }

    struct Attachment: Decodable {
        let exportedFileName: String
        let suggestedHumanReadableName: String
        let isAssociatedWithFailure: Bool
    }

    struct InvalidExport: Error, CustomStringConvertible {
        let description: String
        init(_ description: String) { self.description = description }
    }

    static let names = [
        "01-home", "02-movie-details", "03-player", "04-now-playing", "05-whos-watching", "06-stations",
        "07-watch-together",
    ]

    static let sizes = [
        "iphone": (1206, 2622), "ipad": (2064, 2752), "tv": (3840, 2160), "macos": (2880, 1800),
    ]

    static func run(_ arguments: [String]) throws {
        guard arguments.count == 5, let size = sizes[arguments[1]], ["all", "some"].contains(arguments[4]) else {
            throw InvalidExport(
                "usage: export-screenshots.swift iphone|ipad|tv|macos attachments-directory output-directory all|some")
        }
        let source = URL(fileURLWithPath: arguments[2], isDirectory: true)
        let output = URL(fileURLWithPath: arguments[3], isDirectory: true)
        let manifest = try Data(contentsOf: source.appendingPathComponent("manifest.json"))
        let captures = try JSONDecoder().decode([TestAttachments].self, from: manifest).flatMap(\.attachments)
            .filter { $0.suggestedHumanReadableName.hasPrefix("store-") }
        var images: [String: CGImage] = [:]
        for capture in captures {
            let name = try captureName(capture.suggestedHumanReadableName)
            guard !capture.isAssociatedWithFailure, images[name] == nil else {
                throw InvalidExport("duplicate or failed screenshot: \(name)")
            }
            let file = URL(fileURLWithPath: capture.exportedFileName).lastPathComponent
            images[name] = try flattened(source.appendingPathComponent(file), size: size)
        }
        if arguments[4] == "all", Set(images.keys) != Set(names) {
            throw InvalidExport("expected \(names.joined(separator: ", ")); got \(images.keys.sorted())")
        }
        guard !images.isEmpty else { throw InvalidExport("no store screenshots") }
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        if arguments[4] == "all" {  // A full set replaces every image, including any of an older set's names.
            for file in try FileManager.default.contentsOfDirectory(at: output, includingPropertiesForKeys: nil)
            where file.pathExtension == "png" {
                try FileManager.default.removeItem(at: file)
            }
        }
        for (name, image) in images {
            try write(image, to: output.appendingPathComponent(name + ".png"))
        }
        print("Exported \(images.count) screenshots to \(output.path)")
    }

    /// xcresulttool may append a suffix to the attachment's name.
    static func captureName(_ suggested: String) throws -> String {
        guard let name = names.first(where: { suggested == "store-" + $0 || suggested.hasPrefix("store-\($0)_") })
        else { throw InvalidExport("unknown store screenshot: \(suggested)") }
        return name
    }

    /// The capture at its exact size, alpha flattened, never rescaled.
    static func flattened(_ file: URL, size: (Int, Int)) throws -> CGImage {
        guard let decoded = CGImageSourceCreateWithURL(file as CFURL, nil),
            let image = CGImageSourceCreateImageAtIndex(decoded, 0, nil)
        else { throw InvalidExport("cannot decode \(file.lastPathComponent)") }
        guard image.width == size.0, image.height == size.1 else {
            throw InvalidExport(
                "\(file.lastPathComponent): expected \(size.0)x\(size.1), got \(image.width)x\(image.height)")
        }
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { throw InvalidExport("cannot create an RGB image") }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard let flat = context.makeImage() else { throw InvalidExport("cannot flatten \(file.lastPathComponent)") }
        return flat
    }

    static func write(_ image: CGImage, to file: URL) throws {
        guard let writer = CGImageDestinationCreateWithURL(file as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { throw InvalidExport("cannot write \(file.path)") }
        CGImageDestinationAddImage(writer, image, nil)
        guard CGImageDestinationFinalize(writer) else { throw InvalidExport("cannot encode \(file.path)") }
    }
}

do {
    try ScreenshotExport.run(CommandLine.arguments)
} catch {
    FileHandle.standardError.write(Data("screenshot export: \(error)\n".utf8))
    exit(1)
}
