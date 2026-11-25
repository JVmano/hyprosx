# Settings Redesign and Keybinds Pane Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace the tabbed Settings window with a macOS 26 sidebar window (Apps, Keybinds, General) and add a Keybinds pane that changes a bind's keys by rewriting only the MODS and KEY fields of its own config line.

**Architecture:** The line rewrite, the editability rules, the conflict check and the allowed-combination rules are pure functions in HyprCore with Swift Testing tests. The app target adds the save path (fingerprint check, symlink-safe atomic write, reload, presence check), hotkey suspension while recording, and the SwiftUI sidebar window hosted in an `NSHostingController` that is created on open and released on close.

**Tech Stack:** Swift 6 package (language mode 5), HyprCore (Foundation only, Swift Testing), HyprOSX app (AppKit, SwiftUI, Carbon hotkeys), macOS 26 SDK.

**Spec:** `docs/specs/2026-11-25-hyprosx-settings-redesign-design.md` (read it before any task).

## Global Constraints

- Minimum macOS 26; no `#available` fallback for older systems.
- HyprCore stays Foundation only. Pure logic and its tests go in HyprCore; UI and file I/O go in HyprOSX (no test target).
- Every `swift` command runs with `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`. Wait with `ALLOW_SLEEP=1 /bin/sleep`, never plain `sleep`.
- No code comments except docstrings. No private API in new code. No AX calls on the main thread.
- Writes to user-owned config files go to `URL(fileURLWithPath:).resolvingSymlinksInPath()` with an atomic write and keep the file's POSIX permissions.
- The tab never writes an action and never rewrites a whole file: a key change keeps every byte of the line after the KEY field, and every other line.
- Glass only from the system sidebar and toolbar, plus `.buttonStyle(.glass)` on at most one primary button per pane. No `glassEffect` on content. No indefinite animation, no timer, no hover or scroll animation. Every animation is off under `accessibilityReduceMotion`.
- Settings window, controller and models are created on open and released on close.
- Resource budget (Task 10 method of `docs/perf/m3-apps-polish.md`): footprint at most 45 MB 10 s after Settings closes, at most 49 MB while open, idle CPU below 0.1 percent with Settings open and untouched for 60 s.
- Commits: `type: subject`, lowercase, imperative, one line of about 72 chars, no body, no trailers, no AI attribution. Local `main` only; never push.
- Live checks on the owner's Mac restore any config they change: back up the file to the scratchpad, restore it, and `cmp` it. Never press a System Check Fix button or write a macOS preference.
- Install with `scripts/build-app.sh --install` (existing signing identity; never touch the keychain).

## Review Focus

1. A bind line with a trailing `# comment` or extra arguments after KEY keeps those bytes exactly after a key change (Task 2 test `keepsTheTailOfTheLineByteForByte`).
2. A bind in a sourced file (for example `source = ./binds.conf`) is edited in that file, not in `hyprland.conf` (Task 2 test `editsALineInASourcedFile`; Task 4 live check).
3. Settings closing or losing key status during a recording turns hotkeys back on (Task 6 step "Resume on every exit path").
4. A line with tabs, CRLF endings or no space after commas rewrites cleanly (Task 2 tests `rewritesWithTabsAndNoSpaces`, `keepsCRLF`).
5. A bind whose keys were changed by an `unbind` plus a new `bind` later in the file is shown read-only at the line that defines it now, not at the dead line (Task 2 test `locationPointsAtTheDefiningLine`).

---

### Task 1: Raise the minimum macOS to 26

**Files:**
- Modify: `Package.swift` (tools version and platform)
- Modify: `Resources/Info.plist` (`LSMinimumSystemVersion`)
- Modify: `docs/specs/2026-10-12-hyprosx-design.md:382` (14.0 to 26.0)

- [ ] **Step 1:** Set `// swift-tools-version: 6.2` and `platforms: [.macOS(.v26)]`. If the installed toolchain rejects 6.2, use the lowest tools version that accepts `.v26` and say so in the report.
- [ ] **Step 2:** Set `LSMinimumSystemVersion` to `26.0` in `Resources/Info.plist` and in the spec line 382.
- [ ] **Step 3:** Run `swift build --build-tests` and `swift test`. Expected: 0 warnings, all tests pass (604 at the plan's base). Fix only deprecation warnings that the new floor surfaces, with the replacement API.
- [ ] **Step 4:** Commit `build: raise the minimum macos to 26`.

### Task 2: Bind line rewrite in HyprCore

**Files:**
- Create: `Sources/HyprCore/Config/BindLineEditor.swift`
- Test: `Tests/HyprCoreTests/BindLineEditorTests.swift`

**Interfaces:**
- Produces:
  - `public enum BindEditability: Equatable, Sendable { case editable; case readOnly(String) }`
  - `public enum BindEditError: Error, Equatable, Sendable { case lineChanged, fieldsNotFound, wouldNotParse, sameKeys }`
  - `public enum BindLineEditor`
    - `static func editability(of bind: Bind, lineText: String?) -> BindEditability`
    - `static func rewrite(fileText: String, bind: Bind, expectedLine: String, modifiers: Modifiers, keyCode: UInt16) -> Result<String, BindEditError>`
    - `static func modifierText(_ modifiers: Modifiers) -> String`
    - `static func physicalLine(_ fileText: String, _ number: Int) -> String?`

Rules (from the spec):
- `editability` is `.readOnly` with these exact reasons: file `hyprctl` gives `"set over hyprctl"`; trigger not `.key` gives `"mouse or scroll bind"`; `lineText` nil or ending in a backslash continuation gives `"line continues; edit the file"`; MODS and KEY not found gives `"edit the file"`.
- `rewrite` splits the physical line at the first `=`; the value's first comma field is MODS, the second is KEY; only those two fields change, and their surrounding whitespace is kept. The line ending style (LF or CRLF) is kept.
- MODS text: canonical order `CTRL ALT CMD SHIFT FN` (`modifierText`). Variable rule: when the old MODS field has exactly one `$name` token, the variable stands for `bind.modifiers` minus the modifiers of the plain tokens in that field; when the new set contains all of those, write `$name` then the remaining modifiers in canonical order. Otherwise write plain names.
- KEY text: `Keysym.name(for:)`.
- The rewritten line must parse through `BindParser.parse` (keyword from the line, `bind.submap`, same location) to the same dispatcher, arguments, flags, description and submap, with the new modifiers and `.key(keyCode)`; else `.wouldNotParse`. Same modifiers and key as now gives `.sameKeys`. Line text not equal to `expectedLine` gives `.lineChanged`.

- [ ] **Step 1: Write the failing tests** in `BindLineEditorTests` (Swift Testing, `@Suite struct BindLineEditorTests`):
  - `rewritesAPlainLine`: `bind = CTRL CMD, C, placeactive, 49% 100% 17% 0` to Ctrl+Alt+K gives `bind = CTRL ALT, K, placeactive, 49% 100% 17% 0`.
  - `keepsTheMainModVariable`: `bind = $mainMod SHIFT, H, movewindow, l` (mainMod = ALT) to Alt+Shift+J gives `bind = $mainMod SHIFT, J, movewindow, l`.
  - `dropsTheVariableWhenItsModifierGoes`: same line to Ctrl+Shift+J gives `bind = CTRL SHIFT, J, movewindow, l`.
  - `keepsTheTailOfTheLineByteForByte`: `bind = $mainMod, Return, exec, open -a Ghostty   # term` keeps `exec, open -a Ghostty   # term` exactly.
  - `rewritesABindeLine` and `keepsTheDescriptionField` (`bindd = CTRL, A, Say hi, exec, x` keeps `Say hi, exec, x`).
  - `rewritesWithTabsAndNoSpaces`: `bind=CTRL,C,exec,x` to Cmd+D gives `bind=CMD,D,exec,x`.
  - `keepsCRLF`: a CRLF file keeps `\r\n` on every line.
  - `refusesAChangedLine`: `expectedLine` differs gives `.lineChanged`.
  - `refusesTheSameKeys` gives `.sameKeys`.
  - `editsALineInASourcedFile`: `rewrite` uses `bind.location.line` against the given file text only (a second file text is unchanged).
  - `locationPointsAtTheDefiningLine`: parse a config text through `HyprlangParser` and `ConfigBuilder` with `bind = CTRL, A, exec, x` then `unbind = CTRL, A` then `bind = CTRL, A, exec, y`; the one remaining bind's location line is 3.
  - `editability` cases: hyprctl, mouse trigger, continued line, editable.
- [ ] **Step 2:** Run `swift test --filter BindLineEditorTests`. Expected: build failure (types missing).
- [ ] **Step 3:** Implement `BindLineEditor` in `Sources/HyprCore/Config/BindLineEditor.swift`.
- [ ] **Step 4:** Run `swift test --filter BindLineEditorTests`, then `swift test`. Expected: all pass, 0 warnings.
- [ ] **Step 5:** Commit `feat: rewrite only the keys of a bind line`.

### Task 3: Conflict and combination rules in HyprCore

**Files:**
- Create: `Sources/HyprCore/Input/KeybindRules.swift`
- Test: `Tests/HyprCoreTests/KeybindRulesTests.swift`

**Interfaces:**
- Produces:
  - `public enum KeybindRules`
    - `static func conflicts(for bind: Bind, modifiers: Modifiers, keyCode: UInt16, in binds: [Bind]) -> [Bind]`: same submap, same modifiers, `.key(keyCode)`, same press or release kind (`.release` flag), excluding `bind` itself (match by `location`).
    - `static func isAllowed(modifiers: Modifiers, keyCode: UInt16) -> Bool`: false for modifiers only; with no modifier, true only for F1 to F20, arrows, Home, End, Page Up, Page Down, Return, Tab, Space, forward Delete (key codes from `Keysym`).
    - `static func systemShortcut(modifiers: Modifiers, keyCode: UInt16) -> String?`: names Cmd+Tab, Cmd+Space, Ctrl+Cmd+Q, Ctrl+Cmd+F, Cmd+Shift+3, Cmd+Shift+4, Cmd+Shift+5 (for example `"macOS uses Cmd+Tab to switch apps"`), else nil.
    - `static func displayKeys(modifiers: Modifiers, trigger: BindTrigger) -> [String]`: key cap labels in order `⌃ ⌥ ⌘ ⇧ fn` then the key (`H`, `F5`, `←`, `Return`, `mouse 272`).

- [ ] **Step 1: Write the failing tests**: `pressAndReleaseAreNotAConflict`, `sameSubmapSameKeysIsAConflict`, `otherSubmapIsNotAConflict`, `theBindItselfIsNotAConflict`, `bareLetterIsRefused`, `bareF5IsAllowed`, `bareArrowIsAllowed`, `modifierOnlyIsRefused`, `cmdTabIsASystemShortcut`, `displayKeysOrder` (`[.control, .option] + H` gives `["⌃", "⌥", "H"]`).
- [ ] **Step 2:** Run `swift test --filter KeybindRulesTests`. Expected: build failure.
- [ ] **Step 3:** Implement `KeybindRules`.
- [ ] **Step 4:** Run the filter, then `swift test`. Expected: all pass, 0 warnings.
- [ ] **Step 5:** Commit `feat: add conflict and allowed key rules for bind edits`.

### Task 4: Save path and hotkey suspension in the app

**Files:**
- Modify: `Sources/HyprOSX/Config/ConfigStore.swift` (stamps for every loaded file; `isUnchanged`)
- Create: `Sources/HyprOSX/Config/KeybindsFile.swift`
- Modify: `Sources/HyprOSX/AppController.swift` (`updateBind`, `suspendHotkeys`, `resumeHotkeys`, `isPaused`, `binds`)

**Interfaces:**
- Consumes: `BindLineEditor.rewrite`, `BindLineEditor.physicalLine` (Task 2).
- Produces:
  - `ConfigStore.isUnchanged(_ file: String) -> Bool`: true when the file's stamp equals the one recorded at the last `load()`. `load()` records stamps for the main file, `apps.conf` and every file in the loaded `config.sourcedFiles`.
  - `enum KeybindSaveResult: Equatable { case saved; case refused(String); case savedButMissing(String) }`
  - `enum KeybindsFile { static func write(_ text: String, to path: String) throws }`: resolve symlinks, atomic write, restore the original POSIX permissions.
  - `AppController.updateBind(_ bind: Bind, expectedLine: String, modifiers: Modifiers, keyCode: UInt16) -> KeybindSaveResult`
  - `AppController.suspendHotkeys()` and `AppController.resumeHotkeys()`: `hotkeys.deactivate()` and `refreshHotkeys()`; `resumeHotkeys` is a no-op when not suspended.
  - `AppController.isPaused: Bool`, `AppController.loadedBinds: [Bind]` (`world.config.binds`).

Save flow in `updateBind` (spec "Save and reload"): paused gives `.refused("Resume HyprOSX to change keys")`; `isUnchanged` false gives `.refused("The file changed after the last load. Reload the config first.")`; read the resolved file; `rewrite`; map each `BindEditError` to a one-line message; write; `reloadConfig(manual: true)`; then look for a bind at the same file and line with the new keys: missing gives `.savedButMissing("Saved, but a later line removes this bind")`.

- [ ] **Step 1:** Implement the `ConfigStore` change and `isUnchanged`.
- [ ] **Step 2:** Implement `KeybindsFile.write` and the `AppController` members.
- [ ] **Step 3:** Run `swift build --build-tests` and `swift test`. Expected: 0 warnings, all pass.
- [ ] **Step 4:** Install and confirm `hyprctl configerrors` is empty and `hyprctl binds` is unchanged. Add no debug entry point for `updateBind`; its live check is Task 6 Step 6.
- [ ] **Step 5:** Commit `feat: save bind key changes into their own config line`.

### Task 5: Sidebar Settings window

**Files:**
- Modify: `Sources/HyprOSX/UI/Settings/SettingsWindow.swift`
- Modify: `Sources/HyprOSX/UI/Settings/AppsTab.swift`, `Sources/HyprOSX/UI/Settings/GeneralTab.swift` (restyle only; models unchanged)
- Modify: `Sources/HyprOSX/AppController.swift:24,75,77` (menu and hint entry points)

**Interfaces:**
- Produces:
  - `enum SettingsPane: String, CaseIterable { case apps, keybinds, general }` (replaces `SettingsTab`), with `title` ("Apps", "Keybinds", "General") and `symbol` (`square.grid.2x2`, `keyboard`, `gearshape`).
  - `SettingsWindow.init(makeApps: @escaping () -> AppsModel, makeKeybinds: @escaping () -> KeybindsModel, makeGeneral: @escaping () -> GeneralModel)`
  - `SettingsWindow.show(pane: SettingsPane?)`: nil opens the last pane (`UserDefaults` key `settingsLastPane`), a value opens that pane. The menu's Settings… passes nil; the system hint passes `.general`.
  - `KeybindsModel` is created in Task 6; in this task add a placeholder `KeybindsModel` class with no members and an empty Keybinds pane, so the window builds.

- [ ] **Step 1: Spike** in this task's branch of work: host `NavigationSplitView` in an `NSHostingController` set as the window's `contentViewController` with `sceneBridgingOptions = [.title, .toolbars]`, a `.searchable` field and `.navigationTitle(pane.title)`. Confirm by eye on the installed app that the title follows the pane and the search field sits in the toolbar. If not, use the spec fallback (`NSToolbar` with `NSSearchToolbarItem`, title set from the pane). Record which one shipped in the report.
- [ ] **Step 2:** Window: style mask with `.fullSizeContentView`, unified toolbar, minimize and zoom hidden, open size 820x560, minimum 720x480, frame autosave name `HyprOSXSettings`, last pane restored. `windowWillClose` drops the controller, window and models as today.
- [ ] **Step 3:** Sidebar rows with SF Symbols in the accent color; pane change cross-fades (0.2 s, off under Reduce Motion); `.searchable` bound to one query string that the Apps and Keybinds panes read; the field shows only on those panes.
- [ ] **Step 4:** Apps pane: "New windows" as a grouped `Form` section with the segmented picker; the app list as a lazy inset `List` below it with the existing row content; "Add App…" uses `.buttonStyle(.glass)`; the list animates inserts and removals on the filtered rows. General pane: the existing rows as grouped `Form` sections with `LabeledContent`.
- [ ] **Step 5:** Run `swift build --build-tests` (0 warnings) and `swift test`. Install. Open Settings from the menu with System Events, switch panes, close; confirm with `heap $(pgrep -x HyprOSX)` that no `AppsModel`, `GeneralModel`, `KeybindsModel` or `NSHostingController` for Settings survives 10 s after close.
- [ ] **Step 6:** Commit `feat: move settings to a sidebar window`.

### Task 6: Keybinds pane

**Files:**
- Create: `Sources/HyprOSX/UI/Settings/KeybindsModel.swift`
- Create: `Sources/HyprOSX/UI/Settings/KeybindsPane.swift`
- Modify: `Sources/HyprOSX/AppController.swift` (`makeKeybindsModel`)

**Interfaces:**
- Consumes: `BindLineEditor.editability`, `BindLineEditor.physicalLine` (Task 2); `KeybindRules` (Task 3); `AppController.updateBind`, `suspendHotkeys`, `resumeHotkeys`, `isPaused`, `loadedBinds` (Task 4); `SettingsWindow` (Task 5).
- Produces: `final class KeybindsModel: ObservableObject` with rows `[KeybindRow]` (keys, action text `dispatcher arguments`, submap, `file:line` with the file's last path component, editability, last message), `query`, `recording: KeybindRow.ID?`, `startRecording(_:)`, `cancelRecording()`, `record(modifiers:keyCode:)`, `confirmConflict()`.

- [ ] **Step 1:** `KeybindsModel` builds rows from `loadedBinds` with each line text read once per refresh (`BindLineEditor.physicalLine`), sorted by file then line; filter by query on keys, dispatcher and arguments.
- [ ] **Step 2:** `KeybindsPane`: a SwiftUI `Table` with columns Keys, Action, Submap, Source; Keys shows key caps from `KeybindRules.displayKeys` (rounded rectangles with text, no glass); read-only rows show a `lock` symbol with the reason as help text; rows sort by any column.
- [ ] **Step 3:** Recording: a click on an editable Keys cell calls `startRecording`, which calls `suspendHotkeys()` and installs a local `NSEvent` monitor for `.keyDown` and `.flagsChanged`; the cell shows "Press keys…". Escape, or Delete/Backspace with no modifier, cancels. A refused combination (`KeybindRules.isAllowed` false) shows "Add a modifier, or use an F-key, arrow, Return, Tab or Space". While `isPaused` the cells are disabled and the pane shows "Resume HyprOSX to change keys".
- [ ] **Step 4:** Resume on every exit path: `cancelRecording`, a finished save, the window resigning key, and the window closing each remove the monitor and call `resumeHotkeys()` exactly once.
- [ ] **Step 5:** Save: conflicts from `KeybindRules.conflicts` show "Already used by: <action>" with Cancel and "Use anyway"; a system shortcut shows its warning text under the row without blocking. On `.saved` the row's keys update and a checkmark fires `symbolEffect(.bounce, value:)`; `.refused` and `.savedButMissing` show the message inline with a fade (off under Reduce Motion) and a "Reload config" button for the changed-file refusal.
- [ ] **Step 6:** Build (0 warnings), `swift test`, install. **Live check:** back up `~/.config/hyprosx/hyprland.conf` to the scratchpad; in Settings > Keybinds change Ctrl+Cmd+C (`placeactive 49% 100% 17% 0`) to Ctrl+Cmd+X with System Events; confirm the file diff is exactly that one line, `hyprctl binds` shows the new keys, and Alt+H still moves focus after the recording ends; restore the backup, reload, and `cmp` it. Also confirm the changed-file refusal by `touch`ing the file during a recording. Record what needs a human (real clicks, visual check) as owner checks.
- [ ] **Step 7:** Commit `feat: add the keybinds pane with key recording`.

### Task 7: Measure and record

**Files:**
- Create: `docs/perf/settings-redesign.md`
- Modify: `README.md` (one line under Usage: Settings > Keybinds changes keys)

- [ ] **Step 1:** Measure with the Task 10 method (fresh HyprOSX, `footprint`, `hyprctl perf` CPU over 60 s with the HID idle check): footprint before Settings, while open on each pane, 10 s after three open and close cycles, and idle CPU over 60 s with Settings open on Keybinds. Record the window count.
- [ ] **Step 2:** Compare with the budget (45 MB after close, 49 MB open, idle CPU below 0.1 percent). On a miss, remove cost first (lazy rows, fewer live controls) and measure again; if it still misses, write the numbers in the doc and flag them for the owner.
- [ ] **Step 3:** Write the doc with only measured facts (macOS version, model, date, numbers, flags). Add the README line.
- [ ] **Step 4:** Commit `docs: record the settings redesign memory and cpu`.
