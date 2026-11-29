# Final keyboard focus report (K5)

Date: 2026-11-20. Builds 73–77 (QA installs) and release build **78**. Chrome with the Nexus extension; local test server `127.0.0.1:8766`. macOS keyboard navigation is at its default setting, Full Keyboard Access off.

Statuses used in this report:
- **Fixed and verified**
- **Tested and passed**
- **Partially resolved**
- **Not tested**
- **Blocked**

## The problem
When a download was captured from the browser, Nexus showed its "Download File" pop-up, but the keyboard stayed with the browser. Return, Escape and Tab went to the web page, so the pop-up needed a mouse click first.

The pop-up deliberately did not activate Nexus. That was fix B1: activating Nexus used to switch to the main window's Space, which hid a full-screen browser.

A second problem appeared once the keyboard reached the pop-up. Return in the pre-filled URL field was consumed by the field itself, so it did nothing.

## Root causes and fixes
| # | Cause | Fix | Commit |
|---|---|---|---|
| K5a | The pop-up panel never received key events because Nexus was not the active app. | `DownloadPromptPresenter`:<br>1. Orders the panel onto the **current** Space first (it already joins all Spaces).<br>2. Asks macOS for a normal, cooperative activation, `NSRunningApplication.current.activate(options: [])`, so the activation finds a Nexus window on the current Space and does not switch Spaces.<br>3. Remembers the app that had the keyboard and gives the keyboard back to it when the last pop-up closes, unless the user has moved on to another Nexus window.<br><br>No global keyboard hooks, event taps, accessibility control or forced (ignoring-other-apps) activation. Only the pop-up comes forward, not the main window. | `fb4e973` |
| K5b | Return in the pre-filled URL field triggered only the field's own submit action ("fill in the name"). | Return in the URL field now starts the download, but only when:<br>- the pop-up came from a browser;<br>- the URL is unchanged;<br>- the form is valid.<br><br>It then does exactly what the default button does: Download, or Add Anyway when a duplicate warning is shown. In the ⌘N dialog, Return in the URL field keeps its old meaning. | `cf5c864` |

### Fixes from two independent reviews (commits `fdcd929` and `35be20b`)
After K5a and K5b, the changes since Build 71 had an independent security and stability review, with an adversarial verifier per finding. A second review then checked the fixes themselves. It found that my first fix for R2 had dropped a check that still mattered, and that R3 didn't cover every pop-up. The table shows the final state, as shipped in release 78.

| # | Problem | Final fix |
|---|---|---|
| R1 (medium) | The app to give the keyboard back to was recorded only once. With pop-ups from two apps open at once (for example Chrome, then a full-screen Brave or Safari), closing them would activate the first app and could switch Spaces away from where the user was. | The most recent other app is the target. It is updated when a pop-up takes the keyboard from another app, and also when the user switches apps while a pop-up is open. If Nexus itself is in front, the target is kept. |
| R2 (low → reworked) | The "user moved on to another Nexus window" check looked at the key window while the pop-up was closing. When a pop-up closes through its own buttons or keys it is itself the key window, so the check rarely fired. Clicking Nexus's main window and then Download still jumped to the browser. | Two signals now, and either keeps the keyboard in Nexus:<br>1. While the pop-up is open, the user clicks or types in a regular Nexus window (main window, Settings). Panels, open/save sheets, New Folder, the menu-bar window, alerts and pop-ups don't count.<br>2. At close time, another visible Nexus window holds the keyboard. This covers moves by ⌘\`, menus or the Dock. |
| R3 (hardening, reworked) | A web page can open a pop-up at any moment (a captured download or a `nexusdm://` link). A Return the user was already typing could confirm it. The first fix covered only the URL field, and timed from when the form was created. | The pop-up window itself (`PromptPanel`) ignores Return and keypad Enter for 0.6 s after it receives the keyboard, whichever control has focus. This covers the download, media and batch pop-ups. Escape, Tab and ⌘-shortcuts are never delayed. |

Tests:
- `DownloadPromptTests.noRestoreTargetWithoutAnotherApp`: closing always clears the target.
- `DownloadPromptTests.panelsSheetsAndPopUpsAreNotRegularWindows`: real windows, panels, pop-ups and menu-bar-level windows are told apart.
- `KeyboardHandBackTests.latestOtherAppBecomesTheRestoreTarget` (R1).
- `KeyboardHandBackTests.onlyUserInputInARegularNexusWindowCountsAsMovingOn` (R2).
- `KeyboardHandBackTests.returnIsIgnoredRightAfterAPopUpGetsTheKeyboard` (R3):
  - Return and Enter are ignored inside 0.6 s;
  - Escape, Tab and ⌘-Return are never ignored.
- `ReturnSubmitsTests.onlyForUnchangedBrowserURLs`, with its original expectations:
  - browser pop-up yes;
  - edited URL no;
  - ⌘N dialog no.

## Live results
| Check | Result | Status |
|---|---|---|
| Pop-up opens from a Chrome capture (normal window) | appears in front, URL field focused and selected | Fixed and verified |
| Keyboard works immediately (no click) | yes | Fixed and verified |
| Escape closes the pop-up | closed; downloads 50 → 50 (no record) | Fixed and verified |
| Keyboard returns to the browser after Escape | Chrome frontmost | Fixed and verified |
| Return starts the download | `disk (1).dmg` created 05:24:51, completed, SHA-256 equal to the original, no Chrome copy | Fixed and verified |
| Keyboard returns to the browser after Download | Chrome frontmost | Fixed and verified |
| Tab and Shift+Tab | URL → File name → URL, and back with Shift+Tab, with a visible focus ring. With Full Keyboard Access off (the macOS default), Tab stops only at text fields | Tested and passed |
| **Full-screen Chrome**: pop-up appears on the full-screen Space | appears on top of the full-screen page; **no Space switch**; Chrome stays full screen | Fixed and verified (B1 still correct) |
| Full-screen: Tab, Shift+Tab, Return | focus moves; Return created `disk (2).dmg` at 05:28:19, completed, SHA-256 equal; Chrome still full screen afterwards | Fixed and verified |
| Full-screen: Escape | release build 76: pop-up appeared over full-screen Chrome on the first click; Escape closed it; downloads 54 → 54; Chrome still full screen | Fixed and verified |
| R3: Return pressed the instant the download pop-up appears | ignored: pop-up stays open, no record. Return a second later downloaded the file (SHA-256 equal) and Chrome got the keyboard back. Verified with the first fix (`slides.pptx`) and again with the reworked fix (`tool.exe`) | Fixed and verified |
| R3: Return pressed the instant the **media** pop-up appears (reworked fix) | ignored: "Download Video" stays open, no record; Escape then closed it and Chrome got the keyboard back | Fixed and verified |
| R2: pop-up from Chrome, user clicks Nexus's main window, then Cancel in the pop-up | Nexus stays in front (before: Chrome jumped forward); no record. Verified with both versions of the fix | Fixed and verified |
| Escape after the rework | pop-up closed, no record, Chrome got the keyboard back | Fixed and verified |
| R1: pop-up A from Chrome left open, then pop-up B from **full-screen Brave**; Cancel B, then A | both pop-ups shown on Brave's full-screen Space, cascaded; after both close, Brave is in front and still full screen; no Space switch; no records | Tested and passed (live). The live run can't tell old code from new here, because macOS's cooperative activation left Brave the active app throughout. The decision itself is covered by the unit test. |
| Extension popup (Chrome toolbar): Tab / Shift+Tab | visible focus ring moves between checkboxes and buttons | Tested and passed |
| Extension popup: Return on a focused button | "Open Nexus" brought Nexus forward; no download created (53 → 53) | Tested and passed |
| Extension popup: Escape | popup closes | Tested and passed |

Observation (not a Nexus defect): the first click on a link right after Chrome entered full screen only focused the page. No download started, Nexus received nothing, and Chrome saved nothing. The second click worked normally.

## Release smoke test (installed from the DMG)
On release build 76, installed from its DMG:
- a Chrome capture of `sheet.xlsx`, confirmed with Return: new record, SHA-256 equal to the original, quarantined, no Chrome copy, Chrome in front afterwards;
- full-screen Chrome plus Escape (above).

Release build 78, the final one, repeats the smoke test. See `FINAL_RELEASE_VERIFICATION_REPORT.md`.

## Not tested
- **Full Keyboard Access on.** This is a macOS setting, which I did not change without permission. With it on, Tab would also stop on buttons, pickers and toggles.
- **Firefox.** Its extension is a temporary add-on that is gone after a restart, and Firefox wasn't running. Firefox uses the same pop-up code in Nexus.
- **Moving to another Nexus window by ⌘\` or a menu while a pop-up is open.** This is covered by the close-time check and was reviewed, but not exercised live.
- **Brave keyboard keys.** Brave was used for the two-app overlap test (pop-ups opened and cancelled by mouse). Return, Escape and Tab were exercised in Chrome only.

## Security note
Return now confirms a browser-captured download without a click. A page that starts a download by script while the user is typing could receive a stray Return. The effect equals Chrome's own default of saving downloads automatically:
- the file goes to the Downloads folder;
- it keeps the macOS quarantine flag;
- it is never opened automatically.

Escape or Cancel discards it. Since R3, a Return or Enter pressed within 0.6 s of a pop-up getting the keyboard is ignored, so a keystroke already in progress can't confirm it.
