import Foundation

/// What a Diver campaign notification carries in its data: which campaign
/// it was, and the link it opens, if any.
public struct DiverCampaignTap: Equatable, Sendable {
    public let campaignId: String

    /// The app link the campaign was composed with — one of the app's own
    /// deeplinks — or nil for a notification that just opens the app.
    public let uri: URL?

    public init(campaignId: String, uri: URL?) {
        self.campaignId = campaignId
        self.uri = uri
    }

    /// Reads a notification's payload, as `UNNotificationContent.userInfo`
    /// hands it over: FCM puts the data keys at the top level, beside `aps`.
    /// Nil when this is not a Diver campaign: a notification from somewhere
    /// else is somebody else's to handle.
    public static func parse(_ userInfo: [AnyHashable: Any]) -> DiverCampaignTap? {
        guard let campaignId = userInfo["campaignId"] as? String, !campaignId.isEmpty else { return nil }
        let uri = (userInfo["uri"] as? String).flatMap { $0.isEmpty ? nil : URL(string: $0) }
        return DiverCampaignTap(campaignId: campaignId, uri: uri)
    }
}
