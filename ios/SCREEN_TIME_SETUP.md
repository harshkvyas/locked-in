# Screen Time: development setup and limits

Updated October 20, 2026. Code is for local development and personal testing. Do not publish yet. No reachable signed iPhone/iPad was available for acceptance checks on this date; hardware behavior remains unverified.

## User journey

1. Open **Protect**. Screen Time access is optional and is never requested during onboarding.
2. Tap **Enable Screen Time access** and authorize your own device using Apple's prompt.
3. **Choose apps** opens Apple's picker. Save or cancel. Categories include their apps and websites. No defaults are selected.
4. **Check today** opens an on-demand Apple report for these choices. It shows up to 10 apps and 5 websites with durations and Apple's last-updated time. No usage log, combined total, export, or AI input is created.
5. Choose **Task first**, select an open task, and tap **Block until task + proof**. Normal unlock requires that task to be done with a current, unreopened completion record containing a note, HTTPS link, or screenshot/photo. The proof is supplied by the user; the app does not verify the work. A 24-hour safety end releases protection even if the task is unfinished.
6. Alternatively, **Timed → Block for 15 / 30 / 60 minutes** applies a separate scheduled window. Starting, pausing, or finishing a focus timer does not supply proof or change either mode. **Stop protection** and **Clear this app's blocks** remain free escape controls and do not mark a task complete.
7. **Return to Focus** preserves the selected task. The app's default system shield is used; it does not show private task, completion-image, or health text. There is no Duolingo connection.

No daily allowance, automatic usage nudges, recurring schedules, custom shield, or website Reels filter is included in this version. Native Instagram Reels-only filtering is not provided by the documented app/domain shield APIs.

## Xcode and signing

The project includes four targets. Use the **same development team** for all four:

| Target | Bundle ID | Capabilities |
| --- | --- | --- |
| LockedIn | com.harshkapilvyas.lockedin | Family Controls; App Groups |
| LockedInMonitor | com.harshkapilvyas.lockedin.monitor | Family Controls; App Groups |
| LockedInReport | com.harshkapilvyas.lockedin.report | Family Controls |
| LockedInWidgets | com.harshkapilvyas.lockedin.widgets | Existing generic widget; neither of the above |

Create/configure the App Group **group.com.harshkapilvyas.lockedin.protection** for the app and monitor in Signing & Capabilities. The local entitlement files already reference it. Developer portal registration/provisioning is a separate step; no team, portal registration, or provisioning profile was configured by this change. Xcode may need a developer membership/profile that supports these capabilities. Do not add the App Group to the report or widget.

If another developer forks this project, use bundle IDs and an App Group registered to their team. Change the group in **both** main/monitor entitlement files and `Shared/ProtectionState.swift`; keep extension bundle IDs under the main app's bundle ID.

Use a physical iPhone/iPad for authorization, shielding, and usage data. An unsigned build or simulator cannot establish that these integrations work. Planning still works when authorization is denied or the group is unavailable. The app displays unavailable blocking rather than pretending to have started it.

For TestFlight/App Store distribution, the account holder must request Apple's Family Controls distribution entitlement for **the app, monitor, and report IDs** and obtain matching provisioning profiles. An entitlement file is not approval. No request has been submitted. The user's instruction remains **test first; do not list yet**.

## Data boundary

- Main app: `Application Support/LockedInProtection/selection.json` contains opaque selected tokens, under complete file protection, excluded from backup. Main planning schema is version 6; local task completion notes/links/images stay in its separate protected state file and require a separate export opt-in.
- App/monitor group: `Protection/window.json` contains the current UUID, start/end dates, time-zone ID, lifecycle state, and optional linked task ID. It contains no task text or completion evidence. `window.lock` serializes cross-process state changes. These files are usable after first device unlock so expiry can execute while locked; the directory is excluded from backup.
- Report extension: usage is aggregated only in memory, inside Apple's report sandbox. No shared container, database, UserDefaults, backend, analytics, or network calls.
- Exports/imports contain neither choices nor protection metadata. Import replaces planning data; task-first protection is reconciled against the resulting task state. Reset and Delete choices clear this app's shields, stop its schedules, and remove choices/current metadata.

## Expiry and failure behavior

Every window has a unique activity ID and uses only the named `lockedin.protection` settings store. The monitor checks the matching ID under a file lock before clearing it, so an old callback cannot normally clear a newer window. Lock acquisition is bounded to about one second. An extension callback that cannot verify ownership leaves shields unchanged; main-app recovery and Stop clear this app's store even when metadata cannot be read. Expiry metadata is persisted **before** shields are applied, and the resolved schedule interval is checked against the requested end. Monitor callbacks never reapply shields.

Foreground expiry, launch/activation, authorization changes, significant clock changes, and time-zone changes reconcile state. Expired/revoked/lost or changed schedules clear protection. Schedules use UTC to preserve the absolute end across time-zone changes. A five-second start padding keeps the 15-minute option above Apple's minimum schedule length after whole-second rounding. Scheduling or write failure clears this app's shields and schedules. Restriction application is requested through Apple's API; the code cannot prove that iOS is enforcing it.

Background expiry depends on Apple's monitor delivery; it is not a hard real-time promise. A crash, reboot, OS callback delay, or provisioning failure still needs hardware checks. If something is stuck, use **Clear this app's blocks** or revoke Screen Time access in iOS Settings. Restrictions from Apple or other blockers may remain. Do not claim verified background cleanup until the following have been exercised.

Task-first unlock is reconciled in the main app from a done task and current evidence-bearing receipt. Reopened receipts do not qualify. Deleting the protected task, losing state, or reaching the safety end can release restrictions as recovery; this does not create a completion record. The monitor receives no completion note or image. Focus uses a continuous deadline while its process lives and a saved wall deadline after relaunch. Timer expiry only makes a check-in available.

## Manual acceptance before wider testing

- Deny, grant, revoke, and regrant access; choose nothing; save and cancel picker edits.
- A chosen app is shielded, an unselected needed app remains usable, Stop clears only our restrictions.
- Expiry with app backgrounded/terminated and screen locked; reboot; time/time-zone changes.
- Stop/restart windows; late callbacks; failed scheduling; corrupted/missing shared record.
- Task-first completion without proof remains blocked; note/link/image proof plus done releases only the matching window. Reopened/previous receipts do not count. Test missing/deleted tasks and the 24-hour safety end separately from the free Stop control.
- Report populated, empty, delayed, and permission-revoked states; iPhone/iPad device scope; no misleading zero or live-counter claim.
- Delete choices / Delete all data remove choices and blocks; export/import leave protection separate.
- Large text, VoiceOver, iPad layout, and access without Screen Time or notifications.
- Signed entitlements and embedded extensions match the configured team/profile.

## Official sources

- [Individual authorization and named stores](https://developer.apple.com/videos/play/wwdc2022/110336/)
- [Minimum monitoring interval: fifteen minutes](https://developer.apple.com/documentation/deviceactivity/deviceactivitycenter/monitoringerror/intervaltooshort)
- [Private DeviceActivityReport sandbox](https://developer.apple.com/documentation/deviceactivity/deviceactivityreport)
- [Monitor extension callbacks](https://developer.apple.com/documentation/deviceactivity/deviceactivitymonitor)
- [Family Controls distribution approval](https://developer.apple.com/documentation/familycontrols/requesting-the-family-controls-entitlement)
