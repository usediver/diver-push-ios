/// The platforms Diver Push targets a campaign at. The raw value is the
/// wire name.
public enum DiverPushPlatform: String, Sendable {
    case ios
    case android
    case web
    case macos
    case windows

    /// The platform this code was built for, or nil where Diver has no
    /// transport to send to (Linux, and Apple platforms FCM does not reach).
    public static var current: DiverPushPlatform? {
        #if os(iOS)
            return .ios
        #elseif os(macOS)
            return .macos
        #else
            return nil
        #endif
    }
}
