import Foundation
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

/// The Diver Push client for one app.
///
/// Three calls, over the app's public key: ``register(externalId:token:platform:tags:)``
/// a token, ``unregister(externalId:)`` it, and ``reportOpen(campaignId:externalId:)``
/// a tap. ``handleTap(_:externalId:onError:)`` wraps the last one for the
/// notification-response handler.
///
/// The key is public on purpose — it ships inside your build — and can do
/// nothing but these three things for this one app. Keep your `dk_` CI keys
/// out of the app; the initializer refuses one.
public final class DiverPush: Sendable {
    /// Sends one request and answers what came back. The default is
    /// `URLSession.shared`; tests hand in their own.
    public typealias Transport = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    /// The deployed Diver API. Pass `https://api-dev.usediver.com` for the staging stack.
    public static let defaultBaseURL = URL(string: "https://api.usediver.com")!

    public let appKey: String
    public let orgId: String
    public let appId: String
    public let baseURL: URL
    private let transport: Transport

    /// - Throws: ``DiverPushError/notAnAppKey`` for anything but a `pk_…` key.
    public init(
        appKey: String,
        orgId: String,
        appId: String,
        baseURL: URL = DiverPush.defaultBaseURL,
        transport: Transport? = nil
    ) throws {
        guard appKey.hasPrefix("pk_") else { throw DiverPushError.notAnAppKey }
        self.appKey = appKey
        self.orgId = orgId
        self.appId = appId
        self.baseURL = baseURL
        self.transport = transport ?? { request in try await URLSession.shared.data(for: request) }
    }

    /// Registers this install's push `token` under `externalId`: your own id
    /// for the user or the install, and what you report opens with later.
    ///
    /// Call it once you hold an FCM token, and again every time Firebase
    /// refreshes it (`MessagingDelegate`'s `didReceiveRegistrationToken`):
    /// the same `externalId` replaces its entry, so re-registering is always
    /// safe. `tags` are what campaigns target; a tag cannot contain a comma.
    ///
    /// - Throws: ``DiverPushError/unknownPlatform`` when no `platform` is
    ///   given and the build has no name for this one.
    public func register(
        externalId: String,
        token: String,
        platform: DiverPushPlatform? = nil,
        tags: [String] = []
    ) async throws {
        guard let platform = platform ?? DiverPushPlatform.current else { throw DiverPushError.unknownPlatform }
        try await send(
            "POST", "/tokens",
            body: ["tokens": [["externalId": externalId, "token": token, "platform": platform.rawValue, "tags": tags]]]
        )
    }

    /// Forgets `externalId`'s token, so the next campaign does not reach a
    /// device nobody is signed in on. Call it on sign-out. Forgetting a
    /// token that was never registered is not an error.
    public func unregister(externalId: String) async throws {
        try await send("DELETE", "/tokens/\(escaped(externalId))", quiet: [404])
    }

    /// Reports that `externalId` tapped the notification for `campaignId`.
    ///
    /// Counted once per recipient per campaign, so reporting twice — a
    /// second tap, a retried call — changes nothing. Throws a 409
    /// ``DiverPushError/refused(statusCode:message:)`` for a campaign that
    /// has not been sent, which only a forged notification could produce.
    public func reportOpen(campaignId: String, externalId: String) async throws {
        try await send("POST", "/campaigns/\(escaped(campaignId))/opens", body: ["externalId": externalId])
    }

    /// The tap handler, for `userNotificationCenter(_:didReceive:)`: hand it
    /// `response.notification.request.content.userInfo`.
    ///
    /// Answers nil when the notification is not a Diver campaign, so your
    /// other notifications fall through untouched. Otherwise it reports the
    /// open and answers the link the campaign carried, for you to open — or
    /// nil for a campaign that just opens the app.
    ///
    /// Reporting is best effort: the user is waiting on the link, so a
    /// report that fails (offline, mostly) is handed to `onError` and the
    /// link is still answered. Nothing throws out of here.
    public func handleTap(
        _ userInfo: [AnyHashable: Any],
        externalId: String,
        onError: (@Sendable (Error) -> Void)? = nil
    ) async -> URL? {
        guard let tap = DiverCampaignTap.parse(userInfo) else { return nil }
        do {
            try await reportOpen(campaignId: tap.campaignId, externalId: externalId)
        } catch {
            onError?(error)
        }
        return tap.uri
    }

    // MARK: - Wire

    private func escaped(_ segment: String) -> String {
        segment.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(["/"])) ?? segment
    }

    private func send(_ method: String, _ path: String, body: [String: Any]? = nil, quiet: Set<Int> = []) async throws {
        // Joined as text rather than with appendingPathComponent, which would
        // encode the percent signs of an already-escaped segment a second time.
        var base = baseURL.absoluteString
        while base.hasSuffix("/") { base.removeLast() }
        guard let url = URL(string: "\(base)/organizations/\(escaped(orgId))/apps/\(escaped(appId))/push\(path)") else {
            throw DiverPushError.notHTTP
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("Bearer \(appKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let body {
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }

        let (data, response) = try await transport(request)
        guard let http = response as? HTTPURLResponse else { throw DiverPushError.notHTTP }
        if (200..<300).contains(http.statusCode) || quiet.contains(http.statusCode) { return }
        let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        throw DiverPushError.refused(
            statusCode: http.statusCode,
            message: text.isEmpty ? HTTPURLResponse.localizedString(forStatusCode: http.statusCode) : text
        )
    }
}
