# Build 50 accessibility report

| Test | Result |
|---|---|
| Download list: ↑/↓, ⇧↓ range selection | PASS (live) |
| Recent Activity rows: selected state exposed (`.isSelected`), "Remove from Recent Activity" accessibility action | PASS (code + tests); not heard through VoiceOver |
| U2 explanation has an accessibility label | PASS (code) |
| Tab / Shift-Tab through Settings and dialogs | NOT TESTED |
| VoiceOver | **BLOCKED**: VoiceOver was started, but its speech can't be read back without "Allow VoiceOver to be controlled with AppleScript" (not enabled, it is a system setting); VO keys were intercepted by Mission Control. VoiceOver was turned off again |
