import Foundation
import GRDB
import RabbitEarsAPI

extension AppModel {
    func signedInClient() throws -> Client {
        guard let client else { throw AppError.signedOut }
        return client
    }

    /// Replaces the signed-in adult's password; their other devices are signed out.
    public func changePassword(current: String, new: String) async throws {
        let client = try signedInClient()
        do {
            _ = try await client.changePassword(body: .json(.init(currentPassword: current, newPassword: new)))
                .noContent
        } catch {
            if APIError.from(error)?.code == .forbidden { throw AppError.wrongPassword }
            throw AppError.from(error, unauthorized: .signedOut)
        }
    }

    /// Saves a profile's color, as the server's uppercase hex, its
    /// Autoplay, skip amounts, Home rows and languages, and an adult's Hide
    /// kids' content; nil keeps what it has, and an empty language blanks it.
    /// Saved here at once, offline too; one the server refuses is told and undone by catch-up.
    public func savePreferences(
        for profile: Account, color: String?, hideKidsContent: Bool?, autoplay: Bool? = nil,
        skipForward: SkipSeconds? = nil, skipBack: SkipSeconds? = nil, homeRows: [HomeRowSetting]? = nil,
        audioLanguage: String? = nil, subtitleLanguage: String? = nil
    ) async throws {
        guard let sync, let acting = serverActiveProfile?.id else { throw AppError.signedOut }
        do {
            try await sync.queue.setProfilePreferences(
                profile.id, color: color?.uppercased(), hideKidsContent: hideKidsContent, autoplay: autoplay,
                skipForward: skipForward, skipBack: skipBack, homeRows: homeRows, audioLanguage: audioLanguage,
                subtitleLanguage: subtitleLanguage, as: acting)
        } catch {
            throw AppError.from(error, unauthorized: .signedOut)
        }
        await reload()
    }

    /// The languages of the library's audio and subtitle tracks, for a
    /// profile's language pickers; nil when the server does not answer.
    public func trackLanguages() async -> TrackLanguages? {
        try? await client?.listTrackLanguages().ok.body.json
    }

    /// `me` with each profile's color, Autoplay, skip amounts, languages, Home rows and Hide kids' content as
    /// the replica holds them, which includes this device's unsent changes;
    /// the rest of a profile is the server's, as pinLocked has no column there.
    func replicaSettings(_ me: Components.Schemas.Me) async -> Components.Schemas.Me {
        let ids = [me.account.id] + me.profiles.map(\.id)
        guard
            let (rows, homeRows) = try? await sync?.replica.read({ db in
                let homeRows = try SQLRequest<Row>(
                    literal: """
                        SELECT account_id, kind, enabled FROM profile_home_row WHERE account_id IN \(ids)
                        ORDER BY position, kind
                        """
                ).fetchAll(db).reduce(into: [UID: [HomeRowSetting]]()) { all, row in
                    let kind = HomeRowSetting.KindPayload(serverValue: row["kind"])
                    all[row["account_id"], default: []].append(.init(kind: kind, enabled: row["enabled"]))
                }
                return (
                    try SQLRequest<Row>(
                        literal: """
                            SELECT id, color, hide_kids_content, no_autoplay, skip_forward_seconds, skip_back_seconds,
                                audio_language, subtitle_language
                            FROM account WHERE id IN \(ids)
                            """
                    ).fetchAll(db).map {
                        (
                            id: $0["id"] as UID, color: $0["color"] as String?,
                            hide: $0["hide_kids_content"] as Bool? ?? false,
                            stopped: $0["no_autoplay"] as Bool? ?? false,
                            forward: ($0["skip_forward_seconds"] as Int?).flatMap(SkipSeconds.init),
                            back: ($0["skip_back_seconds"] as Int?).flatMap(SkipSeconds.init),
                            audio: $0["audio_language"] as String?, subtitle: $0["subtitle_language"] as String?
                        )
                    }, homeRows
                )
            })
        else { return me }
        let settings = Dictionary(rows.map { ($0.id, $0) }) { first, _ in first }
        func settle(_ profile: inout Account) {
            guard let row = settings[profile.id] else { return }
            // As the server's ShownColor: none of its own wears the palette's for its id.
            profile.color =
                row.color.flatMap { $0.isEmpty ? nil : $0 } ?? ProfilePalette.color(for: profile.id)
            profile.autoplay = !row.stopped
            profile.skipForwardSeconds = row.forward ?? profile.skipForwardSeconds
            profile.skipBackSeconds = row.back ?? profile.skipBackSeconds
            profile.homeRows = homeRows[profile.id] ?? profile.homeRows
            profile.audioLanguage = row.audio.flatMap { $0.isEmpty ? nil : $0 }
            profile.subtitleLanguage = row.subtitle.flatMap { $0.isEmpty ? nil : $0 }
            if profile.kind == .adult { profile.hideKidsContent = row.hide }
        }
        var settled = me
        settle(&settled.account)
        for index in settled.profiles.indices { settle(&settled.profiles[index]) }
        return settled
    }

    /// Makes the profile browsing here the server's active one when `me`,
    /// as last heard, names another, as after a switch made offline; one the
    /// server no longer unlocks goes back to Who's watching.
    func unlockSwitchedOffline(_ me: Components.Schemas.Me) async {
        guard phase == .browsing, let active = activeProfile, me.activeProfileId != active.id,
            me.profiles.contains(where: { $0.id == active.id })
        else { return }
        do { try await unlock(active) } catch { if error as? AppError != .unreachable { lockedOut() } }
    }

    /// Rethrows the failed unlock's `error`, unless it says the server is
    /// unreachable and the replica says the profile has no PIN, so this
    /// device switches to it offline. A server that no longer knows this
    /// device signs it out first.
    func switchOffline(to profile: Account, after error: any Error) async throws {
        // As at launch and in sync, a proxy's 401 does not sign out.
        if APIError.from(error)?.code == .unauthorized { await signOut() }
        let failure = AppError.from(error, unauthorized: .signedOut)
        let id = profile.id
        let hasPin = try? await sync?.replica.read {
            try Bool.fetchOne($0, sql: "SELECT has_pin FROM account WHERE id = ?", arguments: [id])
        }
        guard failure == .unreachable, hasPin == false else { throw failure }
    }

    /// Sets the active adult's own PIN, or removes it when nil.
    public func setOwnPin(_ pin: String?) async throws {
        guard let id = serverActiveProfile?.id else { throw AppError.signedOut }
        let client = try signedInClient()
        do {
            if let pin {
                _ = try await client.setProfilePin(path: .init(profileId: id), body: .json(.init(pin: pin))).noContent
            } else {
                _ = try await client.clearProfilePin(path: .init(profileId: id)).noContent
            }
        } catch {
            throw AppError.from(error, unauthorized: .signedOut)
        }
        await reload()
    }

    /// The visiting adult leaves this household. The server signs out their
    /// own devices there, so this device signs out when it is theirs;
    /// another goes back to Who's watching.
    public func leaveHousehold() async throws {
        guard let visitor = serverActiveProfile else { return }
        do {
            _ = try await signedInClient().deleteProfile(path: .init(profileId: visitor.id)).noContent
        } catch {
            throw AppError.from(error, unauthorized: .signedOut)
        }
        if visitor.id == me?.account.id { return await signOut() }
        await reload()
        await switchProfile()
    }

    public func signIn(server: String, email: String, password: String) async throws {
        let endpoint = try await chosen(server)
        let request = Components.Schemas.SignInRequest(
            email: email.trimmingCharacters(in: .whitespaces), password: password, deviceName: deviceName,
            platform: platform)
        try await signedIn(endpoint) { try await $0.signIn(body: .json(request)).created.body.json }
    }

    public func joinPreview(server: String, code: String) async throws -> Components.Schemas.JoinPreview {
        let endpoint = try await chosen(server)
        guard let code = JoinCode.normalize(code) else { throw AppError.inviteInvalid }
        do {
            return try await endpoint.client(token: nil, transport: transport).getJoin(path: .init(code: code)).ok
                .body.json
        } catch {
            throw APIError.from(error)?.status == 404 ? AppError.inviteInvalid : AppError.from(error)
        }
    }

    public func acceptJoin(server: String, code: String, name: String, password: String) async throws {
        let endpoint = try await chosen(server)
        guard let code = JoinCode.normalize(code) else { throw AppError.inviteInvalid }
        let request = Components.Schemas.AcceptRequest(
            name: name, password: password, deviceName: deviceName, platform: platform)
        try await signedIn(endpoint, notFound: .inviteInvalid) {
            try await $0.acceptJoin(path: .init(code: code), body: .json(request)).created.body.json
        }
    }
}
