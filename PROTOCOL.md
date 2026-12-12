# Bridge protocol (version 1)

This SDK speaks protocol version 1. The text below is the contract between the chat page and the native SDK (copied from the Soft10 design document, sections 2 and 4.5).

## 2. The JS bridge protocol (v1)

One protocol for all four platforms. Every message is one JSON **envelope**:

```json
{ "v": 1, "type": "<type>", "data": { }, "id": "optional-correlation-id" }
```

- `v` is the protocol version (integer). A receiver ignores a message whose `v` it does not know,
  and the web side answers `error {code: "unsupported_protocol"}` to one.
- `type` is one of the names below; unknown types are ignored (forward compatible).
- `data` is always an object (empty `{}` when there is nothing to send).
- `id` is set only on `ping` and echoed on its `pong`.
- Snake case everywhere on the wire; each SDK maps it to its own naming.

### 2.1 Transport

**Web to native.** The widget serialises the envelope with `JSON.stringify` and posts the string
through the first transport that exists, in this order:

| Order | JS call | Native side |
|---|---|---|
| 1 | `window.ReactNativeWebView.postMessage(str)` | react-native-webview `onMessage` (`event.nativeEvent.data`) |
| 2 | `window.Soft10LiveChatNative.postMessage(str)` | Android: `WebViewCompat.addWebMessageListener(webView, "Soft10LiveChatNative", allowedOrigins, listener)`, fallback `addJavascriptInterface(obj, "Soft10LiveChatNative")` with one `@JavascriptInterface fun postMessage(json: String)`. Flutter: `JavaScriptChannel(name: 'Soft10LiveChatNative')` (iOS and Android) |
| 3 | `window.webkit.messageHandlers.soft10LiveChat.postMessage(str)` | iOS: `WKUserContentController.add(handler, name: "soft10LiveChat")` (`WKScriptMessageHandler`, the body is a `String`) |

React Native is checked first because RN on iOS also exposes `webkit.messageHandlers`; the Android
name is checked before the iOS one because Flutter on iOS installs its channel object under
`window.Soft10LiveChatNative` too. If none exists the page runs standalone (web semantics), which
is what a desktop browser and the Playwright checks see.

**Native to web.** Native evaluates:

```js
window.Soft10LiveChat && window.Soft10LiveChat.receive(<envelope as a JSON object literal>)
```

with `evaluateJavaScript` (iOS), `evaluateJavascript` (Android), `injectJavaScript` (RN) or
`runJavaScript` (Flutter), always on the main thread. A standard JSON encoder output is a valid JS
expression; `receive` also accepts the envelope as a JSON **string**, so an SDK may pass
`receive("<escaped json>")` instead. Native must not send anything before the first `ready` and
must queue messages until then.

### 2.2 Native to web

| Type | `data` | When |
|---|---|---|
| `init` | `{ credential: { kind: "session" \| "visitor" \| "none", token?: string }, language?: "az"\|"en"\|"tr"\|"ru", visible: boolean, insets?: {top, right, bottom, left}, prefill_message?: string, debug?: boolean }` | **in reply to every `ready`** (the page reloads on `set_language` and after crashes, so `ready` can come more than once). The page starts nothing (no network) until `init` arrives. |
| `visibility` | `{ visible: boolean }` | the chat screen is shown or hidden, the app goes to background or comes back. Drives read receipts and the unread counter. |
| `set_language` | `{ language }` | runtime language change. The page reloads itself with the new `lang`; native answers the new `ready` with `init`. |
| `prefill_message` | `{ text }` (max 1000 characters) | puts text into the composer; never sends it. |
| `set_insets` | `{ top, right, bottom, left }` (CSS px, numbers >= 0) | safe-area change (rotation). |
| `ping` | `{}` with `id` | health check; the page answers `pong` with the same `id`. A missing `pong` within 3 s means the renderer died: reload. |

`credential.token` rules: `kind: "session"` carries an `lcs_...` token from `identify`;
`kind: "visitor"` carries the 64-hex anonymous token the page gave earlier in `visitor_token`;
`kind: "none"` carries no token (a new anonymous visitor; nothing is created until the first message).

### 2.3 Web to native

| Type | `data` | Meaning |
|---|---|---|
| `ready` | `{ protocol: 1, widget_version: "1.9.0" }` | the bridge listener is installed; send `init`. |
| `close_requested` | `{}` | the close button was tapped. Native dismisses the screen (the page never hides itself). |
| `unread_count` | `{ count }` | the page's own counter changed (it counts agent, AI and bot messages that arrive while `visible` is false; `0` when it becomes visible). |
| `message_received` | `{ id, conversation_id, preview, from: "agent"\|"ai"\|"bot", at }` | a live message to the visitor arrived over the socket (not history). `preview` is the text cut to 140 characters (empty for a file), `at` is ISO 8601. |
| `conversation_started` | `{ conversation_id }` | the first conversation was created, or the server opened a new one after a close. |
| `visitor_token` | `{ token }` | a **new anonymous** visitor token was issued (first message of an anonymous visitor). Native stores it securely and sends it back next time as `credential {kind:"visitor"}`. Never sent for session tokens. |
| `open_url` | `{ url }` | open in the system browser (or the OS handler). Only `http`, `https`, `mailto`, `tel` are ever sent; native must re-check the scheme. |
| `error` | `{ code, message? }` | see below. |
| `pong` | `{}` with the `ping`'s `id` | |
| `log` | `{ level: "debug"\|"info"\|"warn"\|"error", message }` | only when `init.debug` is true. |

`error.code` values:

| Code | Meaning | What native does |
|---|---|---|
| `session_invalid` | the session token was refused (expired, revoked by logout or secret rotation, the app switched off, the widget changed) | drop the stored session; if a user id and hash are stored, call `identify` once and reload; otherwise reload as anonymous; emit `error` |
| `mobile_sdk_disabled` | "Allow mobile apps" is off | close the chat, emit `error` |
| `widget_unavailable` | unknown or switched-off widget, or the styles could not load | close the chat, emit `error` |
| `unsupported_protocol` | native sent a `v` the page does not know | log; the SDK is newer than the server: emit `error` |

There is **no `file_picker` message**: iOS WKWebView shows the photo picker for
`<input type="file">` itself; Android needs `WebChromeClient.onShowFileChooser` (native SDK),
react-native-webview and `webview_flutter_android` (`setOnShowFileSelector`) wire it in their own
code. Each SDK implements the platform chooser; the page needs no help.

### 2.4 Why `identify` and `logout` are not bridge messages

The owner's draft listed `identify` and `logout` as native-to-web messages. This design makes them
native REST calls (section 4), and the WebView only receives the resulting credential in `init`:

- `identify` must work **without the WebView** (at login time, long before the chat opens) so the
  unread badge works at once; a WebView-only identify would have to be loaded first.
- The session token is needed natively anyway (unread endpoint, logout, secure storage), so a
  web-side identify would have to hand it back over the bridge.
- `user_hash` never enters the page's JavaScript context.
- One code path for the page: a credential change is always "reload with a new `init`". Swapping an
  identity inside a running widget (socket rooms, conversation id, contact card state, history)
  would be a second, fragile code path.

So after `identify`, `logout` or a re-identify, an SDK whose WebView is loaded simply reloads it.

### 2.5 Security rules for the bridge

Native side (every SDK):

1. **Accept messages only from our origin**: the main frame's origin must equal the configured
   `baseUrl` origin. iOS: `message.frameInfo.isMainFrame` and `message.frameInfo.securityOrigin`.
   Android: `WebMessageListener` with `allowedOriginRules = {baseUrl origin}` (preferred; checks the
   frame origin for us), the JS-interface fallback checks `webView.url` on the UI thread. RN:
   `event.nativeEvent.url`. Flutter: `controller.currentUrl()`.
2. **Navigation lock**: the WebView may only show `baseUrl + /widget/mobile`. Any other navigation
   (link, redirect, `window.open`, `target=_blank`) is cancelled and opened in the system browser
   if its scheme is `http`, `https`, `mailto` or `tel`; every other scheme (`javascript:`, `file:`,
   `intent:`, custom) is dropped. No `file://` access, no universal access from file URLs.
3. **No capability beyond this list.** The bridge exposes exactly the messages above. No eval
   endpoint, no file system, no arbitrary intent, no cookies or storage access, no native UI except
   what the list implies (close, open URL, JS `alert()` shown as a native alert).
4. Android `addJavascriptInterface` (fallback only): the object has a single method that takes a
   string; it is reachable by every frame of the page, so rule 1 and 2 matter (only our page can
   ever be loaded). `WebMessageListener` is used whenever
   `WebViewFeature.isFeatureSupported(WEB_MESSAGE_LISTENER)`.
5. Never log tokens or `user_hash`; debug logs show the first 6 characters only.

Web side: `window.Soft10LiveChat.receive` validates `v`, `type` and every field (types, lengths,
token formats) and ignores anything else. Only `/widget.js` and socket.io run in the page (CSP).

### 2.6 Sequence

```
App                      SDK (native)                 WebView page            Backend
 |  show()  ------------>  |  load /widget/mobile?... ---> |  GET /widget/mobile -->|
 |                         |                               |  GET /widget.js  ----->|
 |                         |  <---------- ready ---------- |                        |
 |                         |  init {credential, visible} ->|  translations, styles, |
 |                         |                               |  /merchant, socket ---->|
 |                         |                               |  POST /conversation    |
 |                         |                               |  (lookupOnly, token) ->|
 |  user taps X            |  <------ close_requested ---- |                        |
 |  <---- hidden event --- |  visibility {visible:false} ->|                        |
```

### 4.5 Endpoints

All three are `PUBLIC` in `src/permissions/routeMap.js` (no panel user), behind
`liveChatWidgetAuth` (widget id, `live-chat-id` header) and a new `liveChatSdkGate` middleware
(403 `MOBILE_SDK_DISABLED` when the switch is off). Responses use the usual envelope; errors use
`errorWithCode` (`{success:false, statusCode, message, code}`).

**`POST /api/live-chat/sdk/identify`**

```json
{
  "user_id": "12345",
  "user_hash": "9f86d081884c7d659a2feaa0c55ad015a3bf4f1b2b0b822cd15d6c15b0f00a08",
  "name": "Aysel Məmmədova",
  "email": "aysel@example.com",
  "phone": "+994 50 123 45 67",
  "attributes": { "plan": "gold", "orders": 12 },
  "device": {
    "install_id": "2f0f6a2e-6c2f-4f43-9d8f-1b7c3f6d9a10",
    "platform": "ios",
    "sdk_version": "1.0.0",
    "app_id": "az.shop.app",
    "app_version": "4.2.0",
    "os_version": "18.1",
    "model": "iPhone15,2"
  },
  "session_token": "lcs_...",
  "anonymous_token": "<64 hex>"
}
```

| Field | Rule |
|---|---|
| `user_id` | required string, 1 to 191 characters, no control characters. Signed as is (no trimming). |
| `user_hash` | required, 64 hex (either case). Compared with `crypto.timingSafeEqual`. |
| `name`, `email`, `phone` | optional, **not signed** (the user is already proven by the hash; they can only change their own profile, like the contact card). Same sanitising as the contact card: name 100 characters, email `sanitizeEmail`, phone digits only, 7 to 20. Written to the identity and, if the customer exists, to the customer (a given value replaces the old one). |
| `attributes` | optional object, at most 20 keys (`^[a-z0-9_]{1,40}$`), values string (max 255), number or boolean. Stored on the identity only in v1 (not shown in the panel yet). |
| `device.install_id` | required, `^[A-Za-z0-9._-]{8,64}$`. |
| `device.*` (rest) | optional, length-capped, stored on the session for support. |
| `session_token` | optional: the token this install holds now (enables "keep the token"). |
| `anonymous_token` | optional: the anonymous visitor token this install holds (section 4.6). |

`200 { "data": { "session_token": "lcs_...", "expires_at": "2027-03-13T10:00:00.000Z", "rotated": true, "user_id": "12345" } }`

**`POST /api/live-chat/sdk/logout`**: header `visitor-token: lcs_...` (or body `{session_token}`).
Always `200 { "data": { "revoked": true|false } }` for a well-formed request: it does not tell
whether the token was valid. Idempotent.

**`GET /api/live-chat/sdk/unread`**: section 3.

