import Foundation

/// What can go wrong talking to Diver.
public enum DiverPushError: Error, Equatable, LocalizedError {
    /// The key is not an app key. A CI key (`dk_…`) is a server secret and
    /// must not ship in an app; only the public `pk_…` kind belongs here.
    case notAnAppKey

    /// No platform could be named for this build; pass one to `register`.
    case unknownPlatform

    /// Diver refused the call. `message` is the server's own sentence, which
    /// says what to fix: a key for another app, a campaign that has not
    /// been sent, a token entry the server would not take.
    case refused(statusCode: Int, message: String)

    /// The server answered with something other than HTTP.
    case notHTTP

    public var errorDescription: String? {
        switch self {
        case .notAnAppKey:
            return "Diver Push takes the app key (pk_…) minted in the push console. "
                + "A CI key (dk_…) is a server secret and must not ship in an app."
        case .unknownPlatform:
            return "Diver Push has no platform name for this build; pass one to register()."
        case let .refused(statusCode, message):
            return "Diver refused the request (\(statusCode)): \(message)"
        case .notHTTP:
            return "Diver answered with something other than an HTTP response."
        }
    }
}
