import Foundation
import RabbitEarsAPI

extension PlayerModel {
    /// A station asks for playback again; anything else sends the group that
    /// changed. A failed send never stops playback; the next tick retries it.
    public func capabilitiesChanged(_ group: CapabilityGroup) async {
        guard stream != nil, cast == nil else { return }
        if let station {
            // Starting a stream raises screen and route notifications that change nothing it was asked with.
            if let askedWith, askedWith.facts == capabilities.facts(), askedWith.quality == quality { return }
            return await retune(station)
        }
        await send(group)
    }

    func send(_ group: CapabilityGroup) async {
        guard let session = stream?.sessionId else { return }
        let facts = capabilities.facts()
        if group == .network { await endpoint.confirmHome(using: client, on: facts.path) }
        let sent = await update(surfacing: false) { [self] client in
            switch group {
            case .display:
                try await client.updatePlaybackDisplay(path: .init(sessionId: session), body: .json(display(facts)))
                    .ok.body.json
            case .audioRoute:
                try await client.updatePlaybackAudioRoute(
                    path: .init(sessionId: session), body: .json(CapabilitySnapshotBuilder.audioRoute(facts.route))
                ).ok.body.json
            case .network:
                try await client.updatePlaybackNetwork(
                    path: .init(sessionId: session),
                    body: .json(
                        CapabilitySnapshotBuilder.network(
                            facts.path, server: endpoint, maxBitrate: quality.maxBitrate, auto: quality == .auto))
                ).ok.body.json
            }
        }
        if sent { unsent.remove(group) } else { unsent.insert(group) }
    }
}
