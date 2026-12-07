import Foundation
import TVServices

/// Shows the snapshot the app keeps in the App Group; with none, or none
/// with titles, the system shows the app's own Top Shelf image.
final class ContentProvider: TVTopShelfContentProvider {
    override func loadTopShelfContent(completionHandler: @escaping ((any TVTopShelfContent)?) -> Void) {
        completionHandler(content())
    }

    private func content() -> (any TVTopShelfContent)? {
        guard let snapshot = TopShelfSnapshot.read(), let folder = TopShelfSnapshot.folder else { return nil }
        let sections = snapshot.sections.map { section in
            let collection = TVTopShelfItemCollection<TVTopShelfSectionedItem>(
                items: section.entries.map { entry in
                    // A title may be in both sections.
                    let item = TVTopShelfSectionedItem(identifier: "\(section.title) \(entry.itemId)")
                    item.title = entry.title
                    item.imageShape = .hdtv
                    let image = folder.appending(path: entry.imageName)
                    if FileManager.default.fileExists(atPath: image.path) {
                        item.setImageURL(image, for: [.screenScale1x, .screenScale2x])
                    }
                    item.playAction = TVTopShelfAction(url: entry.play)
                    item.displayAction = TVTopShelfAction(url: entry.open)
                    return item
                })
            collection.title = section.title
            return collection
        }
        return sections.isEmpty ? nil : TVTopShelfSectionedContent(sections: sections)
    }
}
