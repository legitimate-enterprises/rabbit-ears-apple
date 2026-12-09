import Foundation
import GRDB
import Observation
import RabbitEarsAPI

/// Named apart from Swift's `Collection` protocol, which the plain name would shadow.
public typealias MovieCollection = Components.Schemas.Collection

/// The movie collections the active profile may see, by name: TMDB's, read-only.
@MainActor
@Observable
public final class CollectionsModel {
    public internal(set) var collections: [MovieCollection] = []
    /// The movies the profile may see in each of `collections`.
    public internal(set) var movieIds: [UID: [UID]] = [:]
    public private(set) var error: String?
    public let replica: Replica
    /// The active profile, whose view of each collection is read.
    public let profileId: UID

    public init(replica: Replica, profileId: UID) {
        self.replica = replica
        self.profileId = profileId
    }

    /// Before the replica's first snapshot nothing is loaded.
    public func load() async {
        await write {
            do {
                try await reload()
            } catch Replica.Failure.empty {}
        }
    }

    /// Its movies in release order; nil when they could not be read.
    /// A collection reached by a link is read too, as the list may not be loaded.
    public func movies(of collectionId: UID) async -> [Item]? {
        var movies: [Item]?
        await write {
            let (collection, read) = try await replica.read { [profileId] db in
                (
                    try CollectionRows.list(db, profile: profileId, only: collectionId).first,
                    try CollectionRows.movies(db, profile: profileId, of: collectionId)
                )
            }
            guard let collection else { throw AppError.server("not found") }
            if !collections.contains(where: { $0.id == collectionId }) { collections.append(collection) }
            movies = read
        }
        return movies
    }

    /// The collections holding the movie that the profile may see.
    public func collections(of movieId: UID) async -> [MovieCollection] {
        (try? await replica.read { [profileId] in try CollectionRows.list($0, profile: profileId, holding: movieId) })
            ?? []
    }

    private func reload() async throws {
        (collections, movieIds) = try await replica.read { [profileId] in
            (try CollectionRows.list($0, profile: profileId), try CollectionRows.movieIds($0, profile: profileId))
        }
    }

    private func write(_ body: () async throws -> Void) async {
        do {
            try await body()
            error = nil
        } catch {
            self.error = AppError.from(error, unauthorized: .signedOut).localizedDescription
        }
    }
}

extension MovieCollection {
    /// `3 movies`, counting those the profile may see.
    public var summary: String { Format.count(movieCount, "movie") }
}
