# HyprOSX M3: Apps and Polish Implementation Plan

**Goal:** Ship the spec's milestone 3: Settings (Apps and General with the system check), menu bar quick rules, error banner, Secure Input lock, hiding parked apps, and the full `hyprctl perf`.

**Architecture:** Every decision with logic lives in `HyprCore` and gets Swift Testing tests: the `apps.conf` model, rule changes on reload, rule explanations, parked-app hiding, the perf report, and the system-check table. The `HyprOSX` target only draws (SwiftUI Settings, menu items, banner panel) and talks to macOS (preferences, Secure Input, login item). A change from Settings or the menu writes `apps.conf` atomically and reloads at once; the reload applies changed static rules to open windows.

**Tech Stack:** Swift 6.4 toolchain in Swift 5 mode, SwiftPM, AppKit, SwiftUI, ServiceManagement, Carbon (`IsSecureEventInputEnabled`), Swift Testing.

**Spec:** `docs/specs/2026-10-12-hyprosx-design.md` sections 1, 4.4, 7.1, 8 (Secure Input), 13, 14 (`perf`), 20 item 3.

## Global Constraints

- Every swift command runs with `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`. Wait with `ALLOW_SLEEP=1 /bin/sleep`, never plain `sleep`.
- Build with zero warnings: `swift build --build-tests`. Full suite: `swift test`. Install: `scripts/build-app.sh --install` (uses the existing "HyprOSX Local Signing" identity; never create or change keychain items).
- `HyprCore` imports Foundation only. No Accessibility call on the main thread. No private API in new code.
- No code comments unless there is no other option. No `rm -rf`.
- Commits: git-commit-msg-linter format `type(scope)?: subject` (feat, fix, docs, style, refactor, test, chore, perf, ci, build, revert), one line, about 72 chars, no body, no trailers, no AI attribution of any kind.
- Success criteria (spec 1): idle CPU below 0.1% over 60 s; resident memory below 50 MB with about ten windows open and Settings closed; an app moves between Tile, Float and Ignore in two clicks from the Apps page or the menu bar, applied at once to its open windows.
- Security rules stay: spawned commands are disclaimed (use `Spawner.spawn` for any helper command), socket exec refused unless `macos:ipc_exec`, `macos:ipc_*` options cannot be set over IPC.
- Settings is created on open and released on close (spec 13.2).

## Rulings

- `apps.conf` lines the model does not recognize (comments after the header, hand-written rules) are kept verbatim after the managed lines. Cost if wrong: a hand-written rule moves to the end of the file, and because the last matching rule wins, a moved rule can override a managed line.
- The "New windows" policy line is always written: `windowrule = float on, match:class .*` or `windowrule = tile on, match:class .*, match:modal false`, so dialogs keep floating under the Tile policy.
- The workspace menu's "special" writes `workspace special silent`.
- Static rules re-apply on reload only when a window's outcome from the rules in `apps.conf` changed (spec 7.1). Edits to `hyprland.conf` reach new windows only.
- Ignored windows keep their `WindowSnapshot`, so an Ignore → Tile/Float change brings open windows back at once.
- System check restarts use `Spawner.spawn("killall Dock", environment:)` / `Spawner.spawn("killall WindowManager", environment:)`. "Displays have separate Spaces" needs a logout; its Fix writes the value and shows "Log out to apply".

## Review Focus

1. A hand-edited `apps.conf` (extra comments, a custom regex rule) must survive a write from Settings: Task 1 test `unknownLinesSurviveARewrite`.
2. A bundle id with regex characters (`-`, `+`) must round-trip and match only itself: Task 1 test `bundleIDsWithRegexCharactersRoundTrip`.
3. Ignore, then Tile, for an app with open windows must bring those windows back under management at once: Task 2 test `unignoringAnAppBringsItsOpenWindowsBack`.
4. The user activates an app that HyprOSX hid (Cmd+Tab): it must not be hidden again while frontmost, and its windows must not be suspended by our own hide: Task 3 tests `ourOwnHideDoesNotSuspendWindows` and `theFrontmostAppIsNeverHidden`.
5. An `apps.conf` write that fails (read-only folder) must leave the old file intact and show the error in the menu and banner, and an unreadable file must never be rewritten as empty: Task 5 live check step and `AppsFile.read() throws`.

---

### Task 1: `apps.conf` model

**Files:**
- Create: `Sources/HyprCore/Config/AppsConfig.swift`
- Test: `Tests/HyprCoreTests/AppsConfigTests.swift`

**Interfaces:**
- Produces:
  - `public enum AppMode: String, CaseIterable, Sendable { case standard, tile, float, ignore }` (`standard` is shown as "Default").
  - `public struct AppsConfig: Equatable, Sendable` with `public var newWindowsFloat: Bool`, `public private(set) var modes: [String: AppMode]`, `public private(set) var workspaces: [String: String]` (keys are bundle ids), `public static func parse(_ text: String) -> AppsConfig`, `public func render(names: [String: String]) -> String`, `public mutating func setMode(_ mode: AppMode, for bundleID: String)`, `public mutating func setWorkspace(_ workspace: String?, for bundleID: String)`, `public func mode(of bundleID: String) -> AppMode`, `public static let sourceLine = "source = ./apps.conf"`.

Line shapes (spec 13.2), `<p>` is the bundle id with every regex metacharacter backslash-escaped (`NSRegularExpression.escapedPattern(for:)`):

```
windowrule = float on, match:class .*
windowrule = tile on, match:class .*, match:modal false
windowrule = tile on, match:class <p>, match:modal false
windowrule = float on, match:class <p>
windowrule = ignore on, match:class <p>
windowrule = workspace <ws> silent, match:class <p>
```

Render order: leading `#` lines of the parsed file (the header), the policy line, then for each bundle id sorted by `names[id] ?? id` (case-insensitive) its mode line then its workspace line, then the unrecognized lines. Setting `.standard` with no workspace removes the app. A line is recognized only if it has one of these exact shapes and its pattern re-escapes to itself.

- [ ] **Step 1: Write the failing tests** in `AppsConfigTests`:
  - `parsesTheOwnerFile`: parse the text of `config/owner/apps.conf` (inline it as a string literal); expect `newWindowsFloat == true`, `mode(of: "com.mitchellh.ghostty") == .tile`, `mode(of: "app.zen-browser.zen") == .tile`, `mode(of: "com.apple.calculator") == .float`, 7 modes total.
  - `rendersSortedByAppName`: render with names Ghostty, Zen, Slack, kitty, Calculator, System Settings, Alfred; the managed lines appear in the order Alfred, Calculator, Ghostty, kitty, Slack, System Settings, Zen; the header comment stays line 1; `render(parse(x)) == x` for the output `x`.
  - `setModeWritesTheSpecShapes`: start empty, `setMode(.tile, "com.mitchellh.ghostty")`, `setMode(.ignore, "com.raycast.macos")`, `setWorkspace("2", "com.tinyspeck.slackmacgap")` with mode standard; with `newWindowsFloat = false`, render equals `windowrule = tile on, match:class .*, match:modal false` followed by the three spec lines for these apps.
  - `standardWithoutWorkspaceRemovesTheApp`.
  - `unknownLinesSurviveARewrite`: a file with `windowrule = float on, match:title ^Picture in Picture$` and a mid-file comment keeps both lines after a `setMode`.
  - `bundleIDsWithRegexCharactersRoundTrip`: `"com.foo.bar-baz+1"` renders `com\.foo\.bar-baz\+1` and parses back to the same id.
  - `theRenderedFileLoadsWithoutDiagnostics`: run the rendered text through `HyprlangParser.parse` and `ConfigBuilder.build` and expect both `diagnostics` lists empty (`makeConfig` drops them, so call the two directly).
  - `theTilePolicyLeavesDialogsFloating`: load the Tile policy line; a `snap(1, kind: .dialog)` window has `isFloating == true`.
- [ ] **Step 2:** `swift test --filter AppsConfigTests` → FAIL (type missing).
- [ ] **Step 3:** Implement `AppsConfig.swift`.
- [ ] **Step 4:** `swift test --filter AppsConfigTests` → PASS; full `swift test` → PASS.
- [ ] **Step 5:** Commit `feat: add the apps.conf model`.

### Task 2: Rules apply at once on reload, and rule reasons

**Files:**
- Modify: `Sources/HyprCore/World/World.swift` (`reload` at :71, `addWindow` ignore path at :406, `removeWindow` at :476)
- Modify: `Sources/HyprCore/World/World+Events.swift` (`retitle` ignore path at :65-68, `.appTerminated` handling, `frameChanged`), `Sources/HyprCore/World/World+DropPreview.swift:25` (copies `ignored`)
- Modify: `Sources/HyprCore/Rules/RuleEngine.swift` (`StaticRuleOutcome` at :34, `staticOutcome` at :87)
- Test: `Tests/HyprCoreTests/WorldRuleReloadTests.swift`

**Interfaces:**
- Produces: `StaticRuleOutcome.floatingSource: SourceLocation?` (location of the last matching `float`/`tile` rule); `World.ignoredSnapshots: [WindowID: WindowSnapshot]` (replaces the `ignored` set; keep a computed `ignored` if callers need it); `public func ruleReason(_ id: WindowID) -> String`.
- `reload(_:)` computes, per window, the static outcome under the old and the new config using only rules whose `location.file` has the last path component `apps.conf`, and compares field by field. A window with no changed field stays as it is. Only a changed field applies, and its value comes from the full new outcome:
  - `ignore` turned on: store the snapshot, remove the window, and emit a frame that restores it on screen. `removeWindow` emits no frame and the thread lookup needs `world.windows`, so add `Effect.restoreFrame(pid: Int32, id: WindowID, frame: Rect)`, executed through `tracker.threads[pid]`. If the pid is in `hiddenApps` (Task 3), also emit `.unhideApp`.
  - `floating` changed: for an unsuspended window, `setFloating(id, outcome.floating ?? isModal)`. For a suspended window, write `isFloating` directly, because `setFloating` skips it.
  - `workspace` changed: for an unsuspended window, `moveWindow(id, toWorkspace:, silent: true)` always. For a suspended window, write `workspace` directly.
- Every ignored snapshot whose new outcome is not `ignore` is re-added with `addWindow` without taking focus (add a parameter `takingFocus: Bool = true`).
- Snapshots stay current: `retitle` and `frameChanged` update `ignoredSnapshots` before their early return. `.appTerminated` drops that pid's snapshots, because no `.windowDisappeared` follows it.
- `ruleReason` strings: `"tiled by apps.conf line 4"`, `"floating by hyprland.conf line 12"` (file is the last path component of `floatingSource`), `"floating: dialog"`, `"floating: toggled by hand"`, `"tiled: toggled by hand"`, `"tiled: default"`.

- [ ] **Step 1: Write the failing tests** (use `world(_:)` and `snap(...)` from `WorldCoreTests.swift`; build the new config with `makeConfig`):
  - `aNewFloatRuleFloatsOpenWindowsOnReload`: tiled Ghostty window, reload with `windowrule = float on, match:class com\.mitchellh\.ghostty`, expect `isFloating == true` and a frame effect.
  - `removingATileRuleRestoresTheDefault`.
  - `unchangedRulesLeaveAHandToggledWindowAlone`: toggle floating by hand, reload the same config text with an extra blank line before the rule (line numbers shift), expect the toggle kept.
  - `ignoringAnAppRemovesItsOpenWindows`.
  - `unignoringAnAppBringsItsOpenWindowsBack`.
  - `aWorkspaceRuleMovesOpenWindowsSilently`: focus stays on workspace 1.
  - `ignoringAParkedWindowRestoresItOnScreen`: a window on a hidden workspace, reload with Ignore, expect `.restoreFrame`.
  - `aQuitIgnoredAppLeavesNoGhostTile`: Ignore, `.appTerminated`, Tile; no window exists.
  - `aReAddedWindowDoesNotTakeFocus`.
  - `aSuspendedWindowTakesTheNewRuleWhenItReturns`: minimize, reload with a float rule, resume, expect `isFloating == true`.
  - `changingOnlyTheWorkspaceRuleKeepsAHandToggle`.
  - `aRuleInHyprlandConfDoesNotTouchOpenWindows`.
  - `ruleReasonNamesTheDecidingLine`: rule loaded from a parser path `/x/apps.conf` line 4 → `"tiled by apps.conf line 4"`; a dialog → `"floating: dialog"`; a hand toggle → `"floating: toggled by hand"`.
- [ ] **Step 2:** Run `swift test --filter WorldRuleReloadTests` → FAIL.
- [ ] **Step 3:** Implement.
- [ ] **Step 4:** Filter run PASS; full `swift test` PASS.
- [ ] **Step 5:** Commit `feat: apply changed window rules to open windows on reload`.

### Task 3: Hide parked apps

**Files:**
- Modify: `Sources/HyprCore/World/World.swift` (`refresh` visible branch :235-247, `takeEffects` :86-125, `apply` `.appUnhidden`/`.appTerminated` :56-59)
- Modify: `Sources/HyprCore/World/World+Events.swift` (`appHidden` :48)
- Modify: `Sources/HyprCore/World/World+Release.swift` (clear `hiddenApps`)
- Modify: `Sources/HyprOSX/AppController.swift` (`execute`, `togglePause`, `applicationWillTerminate`)
- Modify: `Sources/HyprOSX/Platform/AppTracker.swift`, `Sources/HyprOSX/AX/AXAppThread.swift` (`prune` :166, `pruneClosed`)
- Test: `Tests/HyprCoreTests/HideParkedAppsTests.swift`

**Interfaces:**
- Produces: `public internal(set) var hiddenApps: Set<Int32>` and `public func hideParkedApps(frontmost: Int32?) -> [Effect]` on `World`.
- `hideParkedApps` returns nothing when `config.macos.hideParkedApps` is false. Otherwise it returns `.hideApp(pid)` (sorted by pid) for each pid that has at least one managed window, all its managed windows parked, no `.nativeFullscreen` window, no ignored window, is not `frontmost`, and is not in `hiddenApps`; it inserts each into `hiddenApps`. Minimized windows do not count against the app.
- `appHidden(pid, byUser: false)` never suspends. If the pid is in `hiddenApps` it does nothing; otherwise (a late event after the pid left the set) it emits `.unhideApp(pid)`. `.appUnhidden(pid)` removes the pid from `hiddenApps` first. `.appTerminated` removes it. `releaseParked()` clears it.
- When `refresh` writes a frame for any window whose pid is in `hiddenApps` (a parked window shown, or a new window of a hidden app), it removes the pid and emits `.unhideApp(pid)`. `takeEffects` puts every `.unhideApp` before `.setFrames`.
- Prune guard (Critical): `AX.windowExists` sees only on-screen windows, so a hidden app's windows look closed and `forget` would delete them. `AXAppThread` gains `setHidden(_:)`; `prune()` and `pruneClosed()` return while it is true. `AppTracker.hide` and `hidden` set it, and `unhidden` clears it and calls `rescan`.
- App: after `execute(_:)` runs effects that contain `.park`, after an app activation, and after a window closes, schedule one `DispatchWorkItem` (replace any pending one) 1.5 s later that runs `execute(world.hideParkedApps(frontmost: NSWorkspace.shared.frontmostApplication?.processIdentifier))`. `togglePause` cancels it. In `togglePause` and `applicationWillTerminate`, call `tracker.unhideAllHiddenByUs()` before `execute(world.releaseParked())`.

- [ ] **Step 1: Write the failing tests:**
  - `anAppWithOnlyParkedWindowsIsHidden`: two apps on ws1, switch to ws2, `hideParkedApps(frontmost: nil)` → `.hideApp` for both pids.
  - `theFrontmostAppIsNeverHidden`.
  - `anAppWithAVisibleWindowStays`: one window of the pid on ws2.
  - `theOptionTurnsItOff`: `macos:hide_parked_apps = false`.
  - `showingTheWorkspaceUnhidesBeforeFrames`: after the hide, switch back to ws1; the `.unhideApp` index is lower than the `.setFrames` index.
  - `ourOwnHideDoesNotSuspendWindows`: `.appHidden(pid:, byUser: false)` for a hidden pid leaves `suspended == nil`.
  - `aLateOwnHideUnhidesInsteadOfSuspending`: `.appHidden(byUser: false)` for a pid not in `hiddenApps` gives `.unhideApp` and no suspend.
  - `aFullscreenWindowKeepsTheAppVisible`.
  - `anIgnoredWindowKeepsTheAppVisible`.
  - `aNewWindowOfAHiddenAppUnhidesIt`.
  - `aUserHideStillSuspends`: `.appHidden(byUser: true)` for a pid not in `hiddenApps` suspends (default config).
- [ ] **Step 2:** `swift test --filter HideParkedAppsTests` → FAIL.
- [ ] **Step 3:** Implement the World part, then the AppController timer.
- [ ] **Step 4:** Filter and full runs PASS. Build with zero warnings, install, then live check: switch to a workspace without Slack; after about 2 s `osascript -e 'tell application "System Events" to get visible of process "Slack"'` prints `false`; switch back; Slack windows return to their tiles; press a keybind while Slack is hidden and check that `hyprctl clients` still lists Slack; press Cmd+Tab to a hidden app and check that its workspace shows and the app stays visible; hide an app, then pause, then quit in a second run, and check that its windows return on screen each time.
- [ ] **Step 5:** Commit `feat: hide apps whose windows are all parked`.

### Task 4: Full `hyprctl perf`

**Files:**
- Create: `Sources/HyprCore/IPC/PerfReport.swift`
- Modify: `Sources/HyprCore/World/World.swift` (counters in `apply` and `refresh`), `Sources/HyprCore/World/Effects.swift` (`PlatformEvent.name`)
- Modify: `Sources/HyprCore/IPC/IPCResponder.swift` (`perfReport: () -> PerfReport`, `-j` support)
- Modify: `Sources/HyprOSX/AX/AXAppThread.swift` (:49-66, :349), `Sources/HyprOSX/Motion/MotionEngine.swift` (`setFrames` :42), `Sources/HyprOSX/AppController.swift` (`perfReport` :533)
- Test: `Tests/HyprCoreTests/PerfReportTests.swift`

**Interfaces:**
- Produces:
  - `public struct PerfApp: Codable, Equatable, Sendable { name: String; averageMs: Double; p95Ms: Double }`
  - `public struct PerfReport: Codable, Equatable, Sendable { cpuSeconds: Double; residentMB: Double; uptimeSeconds: Double; trackedApps: Int; axCalls: Int; axErrors: Int; slowestApps: [PerfApp]; framesWritten: Int; framesSkipped: Int; layoutPasses: Int; events: [String: Int] }` with `public func render() -> String` and `public static func percentile(_ values: [Double], _ p: Double) -> Double` (nearest rank; 0 for empty).
  - `World.eventCounts: [String: Int]` (key `PlatformEvent.name`, the case name such as `"windowAppeared"`) and `World.layoutPasses: Int` (one per `refresh` call), both `public private(set)`.
  - `AXAppThread.p95LatencyMs: Double` from the last 256 write durations.
  - `framesWritten` is the frame jobs that ran. `framesSkipped` is the frames `MotionEngine` drops within 1 pt of the written frame plus the jobs `AXAppThread` replaces before they run (:298-304; add a counter). `axCalls` keeps its current meaning, frame jobs (:347), and the report labels it `ax calls`.
- `render()` lines, in order: `cpu time: %.2f s`, `resident memory: %.1f MB`, `uptime: %.0f s`, `tracked apps: N`, `ax calls: N, errors: N`, one `  <name>: %.2f ms average, %.2f ms p95` per slowest app (top 5 by p95), `frames written: N, skipped: N`, `layout passes: N`, `events:` then `  <name>: N` sorted by name.

- [ ] **Step 1: Write the failing tests:** `percentileUsesNearestRank` (`[1...20]`, p 0.95 → 19), `renderListsEveryField` (exact text for a fixed report), `worldCountsEventsAndLayoutPasses` (two `windowAppeared` → `eventCounts["windowAppeared"] == 2`, `layoutPasses > 0`), `perfJsonUsesTheFieldNames` (`IPCResponder.handle("j/perf", ...)` decodes to the same `PerfReport`).
- [ ] **Step 2:** `swift test --filter PerfReportTests` → FAIL.
- [ ] **Step 3:** Implement HyprCore, then the app counters.
- [ ] **Step 4:** Filter and full runs PASS; install; `hyprctl perf` and `hyprctl -j perf` show every field after a workspace switch.
- [ ] **Step 5:** Commit `feat: report p95 AX times, frames, layout passes and events in perf`.

### Task 5: Menu bar quick rules and Secure Input lock

**Files:**
- Create: `Sources/HyprOSX/Platform/SecureInput.swift`, `Sources/HyprOSX/Config/AppsFile.swift`
- Modify: `Sources/HyprOSX/UI/StatusItem.swift`, `Sources/HyprOSX/AppController.swift` (`statusState` :524, observer setup in `setUp`)

**Interfaces:**
- Consumes: `AppsConfig`, `AppMode` (Task 1); `World.ruleReason(_:)` (Task 2).
- Produces:
  - `enum SecureInput { static func owner() -> (on: Bool, pid: pid_t?) }`: `IsSecureEventInputEnabled()` plus the `kCGSSessionSecureInputPID` value of `CGSessionCopyCurrentDictionary()`.
  - `struct AppsFile { let path: String; func read() throws -> AppsConfig; func write(_ config: AppsConfig, names: [String: String]) throws }`: atomic write (`Data.write(to:options: .atomic)`). Only a missing file reads as an empty config; any other read failure throws, so the write never wipes rules.
  - `AppController.setAppMode(_ mode: AppMode, bundleID: String)` and `setAppWorkspace(_:bundleID:)`: read, change, write, then `reloadConfig()`. A read or write error adds `apps.conf: <error>` to `runtimeErrors` and calls `status.update()`; the next good write removes it.
  - `StatusState` gains `frontApp: (name: String, bundleID: String, mode: AppMode)?`, `reason: String?`, `secureInputApp: String?` (the app name, or "an app" when the pid is unknown); `StatusItem.onAppMode: (String, AppMode) -> Void`.
- Menu order (spec 13.1): front app title line `Ghostty (com.mitchellh.ghostty)` (disabled), the four items Default/Tile/Float/Ignore with the current one checked, the reason line (disabled), separator, then the existing items, plus `Settings…` (key `,`) before Reload Config. With Secure Input on, the title gets ` 🔒` and the menu's first line reads `Secure Input is on (<app>): keybinds are blocked`.
- Secure Input is read on `NSWorkspace.didActivateApplicationNotification` and in `menuNeedsUpdate`; no timer.

- [ ] **Step 1:** Implement `SecureInput`, `AppsFile`, the state, the menu and the callbacks.
- [ ] **Step 2:** Build with zero warnings; full `swift test` PASS; install.
- [ ] **Step 3: Live checks:** with Calculator frontmost, open the menu: it shows `Calculator (com.apple.calculator)` with Float checked and `floating by apps.conf line N`. Pick Tile: Calculator tiles at once and `apps.conf` has its tile line. Pick Default: the line goes away. Open a password field in Safari: the title shows the lock and the menu names Safari. Run `chmod 555 ~/.config/hyprosx`, pick Tile: `apps.conf` is unchanged and the menu shows the error. Run `chmod 755 ~/.config/hyprosx`, pick Tile: the error goes away.
- [ ] **Step 4:** Commit `feat: add menu bar quick rules and the Secure Input lock`.

### Task 6: Error banner

**Files:**
- Create: `Sources/HyprOSX/UI/ErrorBanner.swift`
- Modify: `Sources/HyprOSX/AppController.swift` (call after `applyConfig`, `reloadConfig`, `refreshHotkeys`, and on runtime error changes)

**Interfaces:**
- Produces: `final class ErrorBanner { func update(_ errors: [String]) }`. An empty list closes the panel and forgets the dismissal. A non-empty list that differs from the last shown or dismissed list shows the panel.
- Panel: `NSPanel` with `.nonactivatingPanel`, level `.statusBar`, `collectionBehavior [.canJoinAllSpaces, .ignoresCycle]`, top center of `NSScreen.main?.visibleFrame` with 8 pt margin, up to 5 error lines (one line each, truncated at 120 characters like `StatusItem.oneLine`) plus `and N more: hyprctl configerrors`, and a Dismiss button. Created on first show, released on close.

- [ ] **Step 1:** Implement and wire.
- [ ] **Step 2:** Build with zero warnings; full `swift test` PASS; install.
- [ ] **Step 3: Live checks:** add `general:gaps_in = abc` to `~/.config/hyprosx/hyprland.conf` and save: the banner shows `hyprland.conf:N: ...` within 1 s. Dismiss: it stays closed. Remove the line: no banner, red dot gone. Check that the RSS in `hyprctl perf` grows by less than 2 MB with the banner shown.
- [ ] **Step 4:** Commit `feat: show config errors in a banner`.

### Task 7: Settings window and the Apps tab

**Files:**
- Create: `Sources/HyprOSX/UI/Settings/SettingsWindow.swift`, `Sources/HyprOSX/UI/Settings/AppsTab.swift`, `Sources/HyprOSX/UI/Settings/AppsModel.swift`
- Modify: `Sources/HyprOSX/AppController.swift`, `Sources/HyprOSX/UI/StatusItem.swift` (`onSettings`)

**Interfaces:**
- Consumes: `AppsConfig`, `AppMode` (Task 1), `AppsFile`, `setAppMode`, `setAppWorkspace` (Task 5).
- Produces:
  - `final class SettingsWindow: NSObject, NSWindowDelegate { func show(tab: SettingsTab) }` with `enum SettingsTab { case apps, general }`. It builds an `NSWindow` with an `NSHostingView` of a `TabView` on show, calls `NSApp.activate(ignoringOtherApps: true)`, and sets its window and hosting view to nil in `windowWillClose`.
  - `final class AppsModel: ObservableObject` with `rows: [AppRow]` (`bundleID`, `name`, `icon: NSImage`, `mode: AppMode`, `workspace: String?`), `newWindowsFloat: Bool`, `search: String`, and callbacks into `AppController`. Rows: running apps where `AppTracker.isTracked` is true, plus every bundle id in `apps.conf`; names and icons from `NSWorkspace.shared.urlForApplication(withBundleIdentifier:)`.
- Apps tab (spec 13.2): "New windows" segmented picker (Tile, Float); search field filtering by name or bundle id; each row shows the icon, name, bundle id, a mode `Picker` (Default, Tile, Float, Ignore) and a workspace `Menu` (Any, 1 to 10, special); an "Add App…" button opens `NSOpenPanel` in `/Applications` for `.app` bundles.

- [ ] **Step 1:** Implement.
- [ ] **Step 2:** Build with zero warnings; full `swift test` PASS; install.
- [ ] **Step 3: Live checks:** open Settings from the menu; switch Slack to Float in two clicks: Slack floats at once. Set Slack's workspace to 3: `apps.conf` has `windowrule = workspace 3 silent, match:class com\.tinyspeck\.slackmacgap` and the open Slack window moves to workspace 3. Add an app with Add App…. Close Settings, wait 10 s: RSS in `hyprctl perf` is within 5 MB of the value before opening.
- [ ] **Step 4:** Commit `feat: add the Settings window with the Apps tab`.

### Task 8: General tab and the system check

**Files:**
- Create: `Sources/HyprCore/Platform/SystemCheck.swift`, `Sources/HyprOSX/Platform/SystemPreferences.swift`, `Sources/HyprOSX/UI/Settings/GeneralTab.swift`
- Modify: `Sources/HyprOSX/UI/Settings/SettingsWindow.swift`, `Sources/HyprOSX/UI/StatusItem.swift`, `Sources/HyprOSX/AppController.swift`
- Test: `Tests/HyprCoreTests/SystemCheckTests.swift`

**Interfaces:**
- Produces:
  - `public enum SystemRestart: Sendable { case none, dock, windowManager, logout }`
  - `public struct SystemSetting: Identifiable, Sendable { id: String; title: String; domain: String; key: String; desired: Bool; defaultValue: Bool; restart: SystemRestart; func isOK(_ value: Bool?) -> Bool }` (`(value ?? defaultValue) == desired`).
  - `public enum SystemCheck { public static let settings: [SystemSetting] }` with exactly these rows:

| id | title | domain | key | desired | default | restart |
|---|---|---|---|---|---|---|
| stageManager | Stage Manager | com.apple.WindowManager | GloballyEnabled | false | false | windowManager |
| edgeTiling | Tile by dragging to screen edges | com.apple.WindowManager | EnableTilingByEdgeDrag | false | true | windowManager |
| topEdgeTiling | Fill the screen by dragging to the menu bar | com.apple.WindowManager | EnableTopTilingByEdgeDrag | false | true | windowManager |
| optionTiling | Tile by holding Option while dragging | com.apple.WindowManager | EnableTilingOptionAccelerator | false | true | windowManager |
| clickWallpaper | Click wallpaper to reveal desktop | com.apple.WindowManager | EnableStandardClickToShowDesktop | false | true | windowManager |
| mruSpaces | Automatically rearrange Spaces | com.apple.dock | mru-spaces | false | true | dock |
| separateSpaces | Displays have separate Spaces | com.apple.spaces | spans-displays | false | false | logout |

  - App: `enum SystemPreferences { static func value(_ s: SystemSetting) -> Bool?; static func fix(_ s: SystemSetting) }` using `CFPreferencesCopyAppValue`, `CFPreferencesSetAppValue`, `CFPreferencesAppSynchronize`, then `Spawner.spawn("killall Dock", environment:)` or `Spawner.spawn("killall WindowManager", environment:)` per `restart`.
- General tab: Launch at login toggle (`SMAppService.mainApp.register()` / `unregister()`, the error text under the toggle on failure); Accessibility status (`AXIsProcessTrusted()`) with an "Open System Settings" button (the URL in `AppController.setUp`); config folder path with Open and Reload buttons; when the config diagnostics contain `apps.conf is not sourced`, a "Fix" button that inserts `AppsConfig.sourceLine` plus a newline at the top of the main file and reloads; the system check rows with a state mark and a Fix button for rows that are not OK (`separateSpaces` shows "Log out to apply" after its Fix).
- First-launch hint: in `finishStartup`, if any row is not OK and `UserDefaults.standard.bool(forKey: "systemCheckHintShown")` is false, the menu shows `macOS settings conflict with tiling: open Settings` (opens the General tab) until the menu has been opened once; then the flag is set.

- [ ] **Step 1: Write the failing tests:** `everyRowMatchesTheSpecTable` (ids, domains, keys, desired values above), `aMissingValueUsesTheDefault` (`edgeTiling.isOK(nil) == false`, `stageManager.isOK(nil) == true`), `separateSpacesWantsSpansDisplaysOff`.
- [ ] **Step 2:** `swift test --filter SystemCheckTests` → FAIL.
- [ ] **Step 3:** Implement HyprCore, then the app parts.
- [ ] **Step 4:** Filter and full runs PASS; build with zero warnings; install. Live checks: General tab shows each row's current value matching `defaults read com.apple.WindowManager`; turn Launch at login on and off and check System Settings → General → Login Items; do not press a system-check Fix button on the owner's Mac unless the owner asks.
- [ ] **Step 5:** Commit `feat: add the General tab with the system check`.

### Task 9: M2 leftovers

**Files:**
- Modify: `Sources/HyprOSX/Input/EventTap.swift`, `Sources/HyprOSX/Input/MouseTap.swift` (`stop` :38-46)

- [ ] **Step 1:** F1: `MouseTap.stop()` delivers `.end(cursor)` only when `tap.stop()` returns true (one call, no separate `isRunning` read). F2: each `EventTap.start` keeps its run loop and finish semaphore in a per-start object captured by its thread, so a stalled old thread cannot overwrite the next start's run loop; `stop()` uses the object of the current start.
- [ ] **Step 2:** Build with zero warnings; full `swift test` PASS; install; both taps active after a pause and resume (`hyprctl binds` lists the mouse binds; Ctrl+⌥ drag works).
- [ ] **Step 3:** Commit `fix: close the event tap stop race`.

### Task 10: M3 measurement

**Files:**
- Create: `docs/perf/m3-apps-polish.md`

- [ ] **Step 1:** With about ten windows and Settings closed, record the median of five RSS readings over 60 s idle (`hyprctl perf`), the CPU time delta over 60 s, and the RSS after opening and closing Settings three times (wait 10 s after each close).
- [ ] **Step 2:** Write the numbers, the macOS version and the date to `docs/perf/m3-apps-polish.md`; flag any value over the spec 1 targets.
- [ ] **Step 3:** Commit `docs: record the M3 memory and CPU baseline`.
