import RabbitEarsAPI

/// The ways out of a video player in the cover: closing it, handing the
/// cover to what plays next, and, at a title's end, asking what follows.
@MainActor
public struct PlayerExit {
    let request: PlayRequest
    let model: PlayerModel
    let catalog: CatalogModel
    let browser: any VideoBrowser
    let close: () -> Void
    let finished: () -> Void

    /// `finished` runs once the session has ended and the watch state it left is read, as for a
    /// details page that reads it again.
    public init(
        request: PlayRequest, model: PlayerModel, catalog: CatalogModel, browser: any VideoBrowser,
        close: @escaping () -> Void, finished: @escaping () -> Void = {}
    ) {
        self.request = request
        self.model = model
        self.catalog = catalog
        self.browser = browser
        self.close = close
        self.finished = finished
    }

    /// Closing takes this device out of its Watch Together; the other
    /// members watch on.
    public func leave() {
        if let together = request.together { Task { await together.leave() } }
        finish()
        close()
    }

    /// Closing asks first while others watch on: what the dialog says, or nil to close at once.
    public var stillWatching: String? { request.together?.stillWatching }

    /// End for All: closes every member's player.
    public func endForAll() {
        if let together = request.together { Task { await together.endForAll() } }
        finish()
        close()
    }

    /// What Up next plays, in the same cover.
    public func playNext(_ next: PlayRequest) {
        finish()
        browser.playing = next
    }

    /// At a title's end: what Up next offers, or nil once the player has
    /// closed for want of it. A Watch Together offers nothing, so this device
    /// leaves it; every member's player reaches the end by itself. An answer
    /// that comes after the viewer moved on to another player does nothing
    /// to that player.
    public func ended(client: Client?, profile: Account?) async -> UpNextModel? {
        guard client != nil, let profile else {
            leave()
            return nil
        }
        let next = await UpNextModel.load(after: request, replica: catalog.replica, profile: profile)
        guard stillUp else { return nil }
        if let next { return next }
        leave()
        return nil
    }

    /// The cover keeps its id across Next episode and Up next; the title and
    /// the Watch together tell this player from the one replacing it.
    private var stillUp: Bool {
        guard let playing = browser.playing else { return false }
        return playing.id == request.id && playing.item.id == request.item.id && playing.together === request.together
    }

    /// Ends the server's session, then takes the watch state it left.
    public func finish() {
        let (id, finished) = (request.item.id, finished)
        Task {
            await model.stop()
            await catalog.refreshWatchState(id)
            finished()
        }
    }
}
