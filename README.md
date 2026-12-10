# LockedIn

A local-first planner for starting, focusing, and picking up where you left off.

- [Try LockedIn in your browser](https://harshkvyas.github.io/locked-in/)
- [Download for Apple Silicon Macs](https://github.com/harshkvyas/locked-in/releases/latest)
- [Read the web and desktop privacy notice](https://harshkvyas.github.io/locked-in/guide.html#privacy)

The browser app runs on a static host. Your tasks and workspace stay in browser storage. The macOS download is a local, unsigned-by-Developer-ID preview for Apple Silicon, so Gatekeeper may restrict it. The web app works without installation.

## Run from source

Use Node.js 22.12 or newer. Run `npm ci` and `npm start` for Electron, or `python3 -m http.server 8000 --bind 127.0.0.1` for the browser version. Run `npm run check` and `npm test` to check the web and desktop source.

## iPhone and iPad source

LockedIn is a local-first planner for moments when starting or returning to a task is hard. Choose one task, bring its first unfinished step into Focus, and start with one minute or set a longer timer. You can pause, return to the same step after a distraction, and save a short check-in.

## Run in Xcode

Open [LockedIn.xcodeproj](ios/LockedIn.xcodeproj) in Xcode 26 or later. Choose the LockedIn scheme and an iPhone or iPad simulator, then Run.

To build without signing from this checkout:

```sh
xcodebuild -project ios/LockedIn.xcodeproj -scheme LockedIn \
  -destination 'generic/platform=iOS Simulator' \
  build CODE_SIGNING_ALLOWED=NO
```

The app targets iOS 17 and later. Optional natural-language capture requires iOS 26 and a device with Apple Intelligence enabled. For physical-device signing and the optional Screen Time features, see the [device setup guide](ios/SCREEN_TIME_SETUP.md).

The [privacy notice](ios/Store/PRIVACY_POLICY.md) explains local data, reminders, and backups.
