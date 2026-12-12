# Publishing Soft10 Live Chat for iOS

Swift Package Manager needs no registry account: a public Git repository with a version tag is the
package. CocoaPods is optional.

> Before you start: the repository URL used in `README.md`, `Soft10LiveChat.podspec` and `ci.yml`
> is `https://github.com/Soft10-az/soft10-livechat-ios`. Change it everywhere (search for
> `soft10-io`) if the GitHub organisation or the repository name is different.

## 1. Accounts and prerequisites

| Needed for | What |
|---|---|
| Source and SPM | A GitHub organisation and a public repository `soft10-livechat-ios` |
| Example app on a device (optional) | An Apple Developer account, only to run the example on hardware or ship it |
| CocoaPods (optional) | A CocoaPods trunk session (`pod trunk register`) with a verified e-mail |
| Licence | Confirm MIT (the proposal) or switch to Apache 2.0 in `LICENSE` and `Soft10LiveChat.podspec` |

No signing certificate is needed for the library itself. Source packages are not code signed.

CocoaPods note: the CocoaPods trunk is moving to read-only in December 2026 (check
https://blog.cocoapods.org before publishing). If it is read-only, skip section 4 and keep SPM as
the only distribution. The podspec stays in the repository for teams that use it from a Git URL:
`pod 'Soft10LiveChat', :git => 'https://github.com/Soft10-az/soft10-livechat-ios.git', :tag => '0.1.0'`.

## 2. Pre-flight checks (on a Mac with Xcode and an iOS simulator runtime)

```bash
cd soft10-livechat-ios

# unit tests (pure logic, runs on the Mac host)
swift test

# the library for iOS Simulator
xcodebuild -scheme Soft10LiveChat -sdk iphonesimulator \
  -destination 'generic/platform=iOS Simulator' build

# tests on a simulator (pick any installed iPhone simulator)
xcodebuild test -scheme Soft10LiveChat -sdk iphonesimulator \
  -destination 'platform=iOS Simulator,name=iPhone 16'

# the example app
xcodebuild -project Example/Soft10LiveChatExample.xcodeproj -scheme Soft10LiveChatExample \
  -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' build CODE_SIGNING_ALLOWED=NO

# the podspec
pod lib lint --allow-warnings
```

Then run the manual end to end checklist from the design document on a real device with a staging
widget: anonymous chat, identify, same user on two devices, logout, secret rotation, Allow mobile
apps off, a widget with an allowed domains list, a 5 MB camera photo.

## 3. Release with Swift Package Manager

Versioning is SemVer. Update, in one commit: `CHANGELOG.md` (move items under the new version and
date), `SDKInfo.version` in `Sources/Soft10LiveChat/Core/Platform.swift`, and `s.version` in
`Soft10LiveChat.podspec`. The three must match.

```bash
git init
git add .
git commit -m "Soft10 Live Chat iOS SDK 0.1.0"
git branch -M main
git remote add origin git@github.com:Soft10-az/soft10-livechat-ios.git
git push -u origin main

git tag 0.1.0            # tags are plain x.y.z, no "v" prefix
git push origin 0.1.0
```

Then create a GitHub release from the tag and paste the changelog section. Check the install in a
clean Xcode project: File, Add Package Dependencies, the repository URL, "Up to Next Major 0.1.0".

Pre-1.0 note: while the version is 0.x, the minor number may carry breaking changes. Tell users to
pin with `.upToNextMinor(from: "0.1.0")` or `exact:`.

## 4. Release with CocoaPods (optional)

```bash
pod lib lint --allow-warnings          # on a Mac with a simulator runtime
pod spec lint --allow-warnings         # checks the tag on GitHub, push the tag first
pod trunk push Soft10LiveChat.podspec --allow-warnings
```

`pod trunk push` must be run by the owner of the trunk session. Add a second owner with
`pod trunk add-owner Soft10LiveChat other@example.com`.

## 5. After the release

- Update the install snippet version in the panel if it shows one (`SDK_VERSION` in
  `soft10-react/src/features/settings/apps/livechat-sdk-snippets.ts`). Note that the panel
  currently names `1.0.0` while this SDK starts at `0.1.0`.
- Turn on the panel tab with `LIVECHAT_MOBILE_SDK_PANEL=on` on the backend when the first SDK is public.
- Each release states the bridge protocol version it speaks (`v: 1`, see `PROTOCOL.md`).
