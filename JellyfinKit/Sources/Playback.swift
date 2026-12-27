import Foundation

public struct ExternalSubtitle: Hashable, Sendable {
    public let url: URL
    public let title: String?
    public let language: String?
    public let format: String?
    public let isForced: Bool
    public let isHearingImpaired: Bool
}

/// Alles, was der Player zum Starten braucht.
public struct PlaybackPlan: Sendable {
    public enum Method: String, Sendable {
        case directPlay = "DirectPlay"
        case transcode = "Transcode"
    }

    public let itemId: String
    public let source: JellyfinMediaSource
    public let playSessionId: String?
    public let method: Method
    public let url: URL
    public let externalSubtitles: [ExternalSubtitle]
}

struct PlaybackReport: Encodable {
    let itemId: String
    let mediaSourceId: String?
    let playSessionId: String?
    let playMethod: String
    let positionTicks: Int64
    let isPaused: Bool
    let isMuted = false
    let canSeek = true
}

extension JellyfinClient {
    public func playbackPlan(itemId: String, mediaSourceId: String? = nil) async throws -> PlaybackPlan {
        struct Body: Encodable {
            let userId: String?
            let mediaSourceId: String?
            let maxStreamingBitrate = DeviceProfile.maxBitrate
            let enableDirectPlay = true
            let enableDirectStream = true
            let enableTranscoding = true
            let autoOpenLiveStream = true
            let deviceProfile = DeviceProfile()
        }
        let response: PlaybackInfoResponse = try await send(
            "POST", "/Items/\(itemId)/PlaybackInfo", query: userQuery,
            body: Body(userId: credentials?.userId, mediaSourceId: mediaSourceId)
        )
        return try plan(itemId: itemId, response: response)
    }

    /// Bevorzugt immer die Originaldatei. Transcoding ist nur der Notnagel für Formate ohne Decoder.
    func plan(itemId: String, response: PlaybackInfoResponse) throws -> PlaybackPlan {
        let sources = response.mediaSources ?? []
        guard let source = sources.first(where: { $0.supportsDirectPlay == true }) ?? sources.first else {
            throw JellyfinError.notPlayable(response.errorCode)
        }

        let method: PlaybackPlan.Method
        let streamURL: URL
        if source.supportsDirectPlay == true {
            method = .directPlay
            streamURL = url("/Videos/\(itemId)/stream", query: [
                URLQueryItem(name: "static", value: "true"),
                URLQueryItem(name: "mediaSourceId", value: source.id),
                URLQueryItem(name: "playSessionId", value: response.playSessionId),
                URLQueryItem(name: "deviceId", value: info.deviceId),
                URLQueryItem(name: "tag", value: source.eTag),
            ].filter { $0.value != nil })
        } else if let path = source.transcodingUrl, let transcodingURL = url(serverPath: path) {
            method = .transcode
            streamURL = transcodingURL
        } else {
            throw JellyfinError.notPlayable(response.errorCode)
        }

        return PlaybackPlan(
            itemId: itemId,
            source: source,
            playSessionId: response.playSessionId,
            method: method,
            url: streamURL,
            externalSubtitles: source.subtitleStreams.compactMap(externalSubtitle)
        )
    }

    private func externalSubtitle(_ stream: JellyfinStream) -> ExternalSubtitle? {
        // Eingebettete Untertitel liest der Player selbst aus der Datei.
        guard stream.isExternal == true, let path = stream.deliveryUrl, let fileURL = url(serverPath: path) else {
            return nil
        }
        return ExternalSubtitle(
            url: fileURL,
            title: stream.title ?? stream.displayTitle,
            language: stream.language,
            format: stream.codec?.lowercased(),
            isForced: stream.isForced ?? false,
            isHearingImpaired: stream.isHearingImpaired ?? false
        )
    }

    // MARK: - Fortschritt melden

    public func reportStart(_ plan: PlaybackPlan, seconds: Double) async throws {
        try await sendWithoutResult("POST", "/Sessions/Playing", body: report(plan, seconds, isPaused: false))
    }

    public func reportProgress(_ plan: PlaybackPlan, seconds: Double, isPaused: Bool) async throws {
        try await sendWithoutResult("POST", "/Sessions/Playing/Progress", body: report(plan, seconds, isPaused: isPaused))
    }

    public func reportStop(_ plan: PlaybackPlan, seconds: Double) async throws {
        try await sendWithoutResult("POST", "/Sessions/Playing/Stopped", body: report(plan, seconds, isPaused: true))
    }

    private func report(_ plan: PlaybackPlan, _ seconds: Double, isPaused: Bool) -> PlaybackReport {
        PlaybackReport(
            itemId: plan.itemId,
            mediaSourceId: plan.source.id,
            playSessionId: plan.playSessionId,
            playMethod: plan.method.rawValue,
            positionTicks: Ticks.from(seconds: seconds),
            isPaused: isPaused
        )
    }
}
