# LockedIn for iPhone and iPad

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
