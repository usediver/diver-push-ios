# DiverPush for iOS

Register your app's push tokens and report notification opens with
[Diver Push](https://push.usediver.com), so the campaigns you send from the
console reach your users and you can see who opened them.

The package does not touch Firebase or `UserNotifications`. Your app keeps
its own setup — permission, APNs registration, the FCM token, delivery —
and this is the few calls that tell Diver about it. Swift, `URLSession`,
async/await, no dependencies. iOS 15 and macOS 12 or later.

## Setup

1. In the push console, open your app's **Device tokens** card and **Create
   app key**. It starts with `pk_` and is safe to ship inside your build:
   it can register tokens and report opens for this one app, and nothing
   else. (Never ship a `dk_` CI key; the initializer refuses one.)
2. Add the package — **File → Add Package Dependencies…** with this
   repository's URL — and construct a client once, with the organization
   and app ids from the console's URL:

```swift
import DiverPush

let diverPush = try DiverPush(
    appKey: "pk_…",
    orgId: "<organization id>",
    appId: "<app id>"
    // baseURL: URL(string: "https://api-dev.usediver.com")!  // staging
)
```

## Register the token

Diver sends through FCM, so the token to register is Firebase's
registration token, not the raw APNs one. Register it under your own id for
the user or install — the `externalId` — and the tags campaigns target.
Firebase hands you the token, and every refresh of it, through
`MessagingDelegate`; the same `externalId` replaces its entry, so
re-registering is always safe.

```swift
extension AppDelegate: MessagingDelegate {
    func messaging(_ messaging: Messaging, didReceiveRegistrationToken fcmToken: String?) {
        guard let fcmToken, let userId = Session.current?.userId else { return }
        Task {
            try await diverPush.register(externalId: userId, token: fcmToken, tags: ["pro"])
        }
    }
}
```

On sign-out, forget it, so the next campaign does not land on a device
nobody is signed in on:

```swift
try await diverPush.unregister(externalId: userId)
```

## Report the tap

Hand the notification response to `handleTap`. It answers `nil` for
anything that is not a Diver campaign, so your other notifications fall
through untouched; otherwise it reports the open and answers the link the
campaign carried, for you to open. One handler covers both a tap that
brought a running app forward and one that launched it — `UNUserNotificationCenter`
delivers the launching tap through the same delegate method once the
delegate is set in `didFinishLaunchingWithOptions`.

```swift
extension AppDelegate: UNUserNotificationCenterDelegate {
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let userInfo = response.notification.request.content.userInfo
        if let uri = await diverPush.handleTap(userInfo, externalId: currentUserId) {
            await UIApplication.shared.open(uri)
        }
    }
}
```

Reporting is best effort: the user is waiting on the link, so a report that
fails (offline, mostly) is handed to `onError` and the link is still
answered. One open is counted per recipient per campaign, so a second tap
or a retry changes nothing.

## What is sent

Three routes on the Diver API, each with `Authorization: Bearer pk_…`:

| Call | Route |
| --- | --- |
| `register` | `POST /organizations/{org}/apps/{app}/push/tokens` with one `{externalId, token, platform, tags}` entry |
| `unregister` | `DELETE …/push/tokens/{externalId}` |
| `reportOpen` / `handleTap` | `POST …/push/campaigns/{campaignId}/opens` with `{externalId}` |

`platform` is `ios` or `macos` from the build; pass one to `register` from
anywhere else. A refusal throws `DiverPushError.refused` carrying the
server's own sentence.
