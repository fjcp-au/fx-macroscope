# Red Alert banner

- **Covers:** the macs window's Red Alert strip (item 093439); the command itself, its stop and its record are the hub's (arch's design 090533)
- **The strip:** scki's `RedAlertBannerView`, the same in macs and isos, first in `DetailBanners`, so it sits above every pane while an alert is on
- **Shows:** the topic, the start time in local time, how many agents are held, and two buttons: Let all go and End
- **State:** `AppModel.redAlertBanner`, set from the hub's `red-alert` broadcast (`WindowHarness.onRedAlert`); no alert, or a garbled one, turns it off
- **A button:** `AppModel.pressRedAlert` shows a spinner at once and sends the `red-alert` request (`let-all-go` or `off`)
  - the buttons come back on the hub's answer, or on its refusal, which is logged
  - a changed alert keeps a pending wait; the alert ending clears it
- **No composer change:** the human's `/red` line is taken by the hub, never by the app
- **Needs:** fx-scopekit 30.6.0 or later, which has the banner (093438); `Package.swift` pins it
