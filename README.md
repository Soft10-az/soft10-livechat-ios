# Soft10 Live Chat for iOS

Add the Soft10 live chat to your iOS app. The SDK shows your live chat widget full screen, keeps
signed-in users on one conversation history across devices, and gives you an unread count for a
badge. It works with UIKit and SwiftUI.

- iOS 14.0 or later, Swift 5.9 or later, Xcode 16 or later
- No third-party dependencies
- No push notifications (the unread count is polled while the chat is closed)
- Bridge protocol version: 1

## Install

### Swift Package Manager

In Xcode choose File, Add Package Dependencies, and enter the repository URL:

```
https://github.com/Soft10-az/soft10-livechat-ios.git
```

Or in `Package.swift`:

```swift
dependencies: [
    .package(url: "https://github.com/Soft10-az/soft10-livechat-ios.git", from: "0.1.0")
],
targets: [
    .target(name: "YourApp", dependencies: [
        .product(name: "Soft10LiveChat", package: "soft10-livechat-ios")
    ])
]
```

### CocoaPods (optional)

```ruby
pod 'Soft10LiveChat', '~> 0.1'
```

## Before you start

1. In the Soft10 panel open Apps, Live chat, your widget, then the Mobile SDK tab.
2. Copy the **widget id** (`lc_...`).
3. Make sure **Allow mobile apps** is on.
4. To sign in users, generate the **identity secret** and keep it on your server only (see Identify).

## Info.plist keys

The chat lets people attach photos and files. iOS shows the camera and the photo library through the
web view, and the app must explain why. Add both keys to your app's `Info.plist`:

```xml
<key>NSCameraUsageDescription</key>
<string>Take a photo to send it in the support chat.</string>
<key>NSPhotoLibraryUsageDescription</key>
<string>Choose a photo or file to send in the support chat.</string>
```

Without them the app can crash when a user taps the attach button. Write your own wording.

## Configure

Call once at launch, before anything else.

```swift
import Soft10LiveChat

Soft10LiveChat.configure(widgetId: "lc_your_widget_id")
```

All options:

```swift
Soft10LiveChat.configure(
    widgetId: "lc_your_widget_id",
    baseUrl: URL(string: "https://backend-chat.soft10.az"),   // default
    language: .en,                  // .az, .en, .tr, .ru; default: device language if supported, else the widget's
    unreadPollInterval: 60,         // seconds; minimum 30; 0 turns polling off
    debug: false                    // logs to the unified log, subsystem io.soft10.livechat
)
```

`configure` never throws. An invalid widget id is reported as an `.error` event.

## Show the chat

UIKit:

```swift
Soft10LiveChat.present(from: self)
// optional: put a draft in the composer (it is never sent for the user)
Soft10LiveChat.present(from: self, prefillMessage: "I need help with order 1234")
```

`Soft10LiveChat.show()` presents from the top most view controller of the active window scene.
`Soft10LiveChat.hide()` closes the chat. The header close button closes it too.

SwiftUI:

```swift
struct HomeView: View {
    @State private var showChat = false

    var body: some View {
        Button("Chat") { showChat = true }
            .soft10LiveChat(isPresented: $showChat)
    }
}
```

`Soft10LiveChatView(onClose:)` is also public if you want to place the chat yourself (for example
inside your own `fullScreenCover`).

## Identify a signed-in user

Anonymous visitors work with no extra step. To tie the chat to your own users, sign each user id on
**your server** and pass the result to the SDK after login.

```swift
// userHash comes from your server
let identity = Soft10Identity(
    userId: user.id,
    userHash: user.soft10UserHash,
    name: user.name,
    email: user.email,
    phone: user.phone,
    attributes: ["plan": "gold", "orders": 12, "vip": true]   // optional, up to 20 keys
)

// async/await
try await Soft10LiveChat.identify(identity)

// completion handler (runs on the main thread)
Soft10LiveChat.identify(identity) { result in ... }

// fire and forget (failures arrive as .error events)
Soft10LiveChat.identify(identity)
```

`name`, `email` and `phone` are optional and are not part of the signature.

### Compute `user_hash` on your server

`user_hash = lowercase hex( HMAC-SHA256( key = identity secret, message = user id ) )`

The key is the whole secret string, including the `lcis_` prefix. Read it from an environment
variable.

Node.js

```js
const crypto = require('crypto')

// SOFT10_IDENTITY_SECRET: the identity secret from the panel, kept on the server
const userHash = crypto
  .createHmac('sha256', process.env.SOFT10_IDENTITY_SECRET)
  .update(String(user.id))
  .digest('hex')
```

PHP

```php
<?php
// SOFT10_IDENTITY_SECRET: the identity secret from the panel, kept on the server
$userHash = hash_hmac('sha256', (string) $user->id, getenv('SOFT10_IDENTITY_SECRET'));
```

Python

```python
import hashlib, hmac, os

# SOFT10_IDENTITY_SECRET: the identity secret from the panel, kept on the server
user_hash = hmac.new(
    os.environ["SOFT10_IDENTITY_SECRET"].encode(),
    str(user.id).encode(),
    hashlib.sha256,
).hexdigest()
```

### Security notes

- **Never put the identity secret in the app.** Anyone can unpack an app and read its strings. With
  the secret, an attacker can sign in as any of your users and read their chats. The app only ever
  receives the finished `user_hash`, and only for the user who is signed in.
- Your server should return `user_hash` only to the authenticated user it belongs to.
- If the secret leaks, rotate it in the panel. Every signed-in app user is signed out of the chat and
  the SDK signs them in again as soon as your server signs with the new secret.
- The SDK keeps the session token, the user id and the hash in the iOS Keychain (accessible after
  first unlock, this device only, never in backups). The hash is kept so the SDK can sign the user in
  again silently when a session expires. It is the same value your app already holds.
- The web view loads only the chat page from the configured host. Any other link opens in Safari, the
  Mail app or the Phone app. Only `http`, `https`, `mailto` and `tel` links are ever opened.

## Log out

```swift
await Soft10LiveChat.logout()        // async
Soft10LiveChat.logout()              // fire and forget
Soft10LiveChat.logout { ... }        // completion
```

Logout clears the session on the device and revokes it on the server. The next chat starts as a new
anonymous visitor. It never fails from your app's point of view.

If the same person chatted anonymously before signing in, that conversation stays in the inbox as it
was and an agent gets a suggestion to merge the two profiles. The app user does not see the old
anonymous thread.

## Unread badge

```swift
let count = Soft10LiveChat.unreadCount                 // last known value

let subscription = Soft10LiveChat.addUnreadCountListener { count in
    badge.text = count > 0 ? String(count) : nil        // main thread
}
subscription.cancel()                                   // stop listening

let fresh = await Soft10LiveChat.refreshUnreadCount()   // ask the server now
```

Combine:

```swift
Soft10LiveChat.unreadCountPublisher
    .receive(on: DispatchQueue.main)
    .sink { count in ... }
    .store(in: &cancellables)
```

The count is read from the server after `configure`, `identify` and `logout`, when the app comes to
the foreground, when the chat closes, and every `unreadPollInterval` seconds while the app is in the
foreground and the chat is closed. While the chat is open the page reports the count itself.

## Events

```swift
let subscription = Soft10LiveChat.addEventListener { event in
    switch event {
    case .shown, .hidden: break
    case .messageReceived(let message): print(message.preview, message.from)    // agent, ai or bot
    case .conversationStarted(let conversationId): print(conversationId)
    case .unreadCountChanged(let count): print(count)
    case .identityChanged(let state): print(state)        // .identified(userId:) or .anonymous
    case .error(let error): print(error.code, error.message)
    }
}
```

`Soft10LiveChat.eventPublisher` is the Combine version. Listeners run on the main thread.

### Errors

`Soft10LiveChatError` has `code`, `message`, `httpStatus` and `retryAfter`.

| Code | Meaning |
|---|---|
| `notConfigured` | `configure` was not called or failed |
| `invalidArgument` | a bad widget id, user id, hash or attribute |
| `invalidUserHash` | the server does not accept the `userHash` |
| `identityNotConfigured` | no identity secret was generated in the panel yet |
| `mobileSdkDisabled` | Allow mobile apps is off for this widget |
| `widgetUnavailable` | unknown or switched off widget, or the page could not load it |
| `sessionInvalid` | the session expired or was revoked (the SDK signs in again once) |
| `rateLimited` | too many requests, see `retryAfter` |
| `network` | no connection or the page did not load in 15 seconds |
| `server` | the server answered with an error |
| `unsupportedProtocol` | this SDK is older than the chat page, update the SDK |

## Language and debugging

```swift
Soft10LiveChat.setLanguage(.tr)
Soft10LiveChat.setDebugLogging(true)
```

Debug logs use the tag `Soft10LiveChat` (subsystem `io.soft10.livechat`) and never contain a full
token or hash.

## Threads

Every public method can be called from any thread. Listeners and completion handlers run on the main
thread. `present(from:)` must be called on the main thread.

## Privacy and App Store review

The chat collects what the visitor types and sends (messages, photos, files), the contact details
you pass in `identify` (name, email, phone, user id), and technical details that every web request
carries (IP address, device model, OS version, app id and version).

- **App Privacy answers.** Declare contact info (name, email, phone), user id and user content
  (messages, photos) as collected for app functionality, linked to the user, not used for tracking.
- **Privacy manifest.** The package ships `PrivacyInfo.xcprivacy` with these types and the
  `UserDefaults` required reason `CA92.1` (the SDK stores a random install id there).
- The SDK does not use the advertising identifier and does not track users across apps.

## Troubleshooting

| What you see | Cause and fix |
|---|---|
| Chat closes at once and an `.error(.mobileSdkDisabled)` arrives, or `MOBILE_SDK_DISABLED` | Turn on Allow mobile apps for the widget in the panel (Mobile SDK tab). |
| `identify` fails with `invalidUserHash` (`INVALID_USER_HASH`) | The hash does not match. Check: the key is the whole secret including `lcis_`; the message is exactly the user id string you pass as `userId`; the output is lowercase hex; the secret is the current one (it changes when rotated). |
| `identify` fails with `identityNotConfigured` | Generate the identity secret in the panel first. |
| `.error(.sessionInvalid)` (`SESSION_INVALID`) after a while | The session expired (90 days without use), was revoked, or the secret was rotated. The SDK signs the user in again once a minute at most using the stored hash. If your server now signs with a new secret, call `identify` again with a fresh hash. |
| Chat shows "could not be loaded" | The page did not send `ready` in 15 seconds. Check the device's connection, the `baseUrl`, and that the widget id is right. |
| `.error(.widgetUnavailable)` | The widget id is wrong or the widget is switched off in the panel. |
| The app crashes when attaching a photo | Add `NSCameraUsageDescription` and `NSPhotoLibraryUsageDescription` to `Info.plist`. |
| The widget has an allowed domains list | The list does not affect the app. Only websites are checked against it. |
| Unread badge never changes | Polling is off (`unreadPollInterval: 0`), the app is in the background, or the session is not valid. Call `refreshUnreadCount()` to see the error path in debug logs. |

## Example app

`Example/Soft10LiveChatExample.xcodeproj` is a small SwiftUI app: configure, a sign-in button with a
placeholder hash, a Chat button with a badge, and logout. Put your widget id in `ExampleApp.swift`.
The dummy hash is not valid, so a real widget answers `invalidUserHash`. Generate a real hash on your
server to try signed identity.

## Development

```bash
swift test                    # unit tests of the pure logic (envelope codec, bridge state machine,
                              # URL builder, navigation policy, REST client, storage, identity flows)
xcodebuild -scheme Soft10LiveChat -sdk iphonesimulator \
  -destination 'generic/platform=iOS Simulator' build
```

`swift test` runs on the Mac host (the package declares macOS only for this). The chat screen
itself is iOS only.

## License

MIT. Copyright Smart Soft and Services MMC. See [LICENSE](LICENSE).
