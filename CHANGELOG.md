# Changelog

All notable changes to this project are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the project uses
[Semantic Versioning](https://semver.org/).

## [0.1.0] - 2026-12-13

First release. Speaks bridge protocol version 1.

### Added
- Full screen live chat in a `WKWebView` (UIKit presentation and SwiftUI view and modifier).
- Signed identity: `identify` and `logout` as native REST calls, session token in the Keychain.
- Silent re-identify after `SESSION_INVALID`, at most once per 60 seconds.
- Unread count with polling while the chat is hidden, listeners and Combine publishers.
- Events: shown, hidden, message received, conversation started, unread count changed, identity changed, error.
- Navigation lock: the web view never leaves the embed page; links open in the system.
- Privacy manifest, async/await, completion handler and fire-and-forget variants.
