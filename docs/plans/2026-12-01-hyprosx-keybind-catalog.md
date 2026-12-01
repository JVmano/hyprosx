# Keybind catalog Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Ship four default keyboard binds and let the user assign, change or clear the keys of every catalog action in Settings > Keybinds.

**Architecture:** HyprCore gains a fixed `KeybindCatalog` and two pure file edits on `BindLineEditor` (append one line, clear one line), each checked by a full test load like the existing rewrite. The app adds `addBind` and `clearBind` on `AppController` next to `updateBind`, and `KeybindsModel` merges catalog actions with loaded binds into rows.

**Tech Stack:** Swift 6.2 tools, language mode v5, SwiftUI and AppKit, Swift Testing, macOS 26.

**Spec:** `docs/specs/2026-12-01-hyprosx-keybind-catalog-design.md` (extends `docs/specs/2026-11-25-hyprosx-settings-redesign-design.md`).

## Global Constraints

- HyprCore stays Foundation only; logic and tests live there. The app target has no test target.
- No code comments except docstrings. No private API. No AX calls on the main thread.
- Never write or copy an `exec` command from the pane.
- Never rewrite the whole file: append adds one line (plus one newline first when the file does not end with one); clear removes one physical line and its line ending.
- Refuse when the file fingerprint changed since the last load (`ConfigStore.isUnchanged`).
- Write through `KeybindsFile.write` (atomic, keeps symlink and mode).
- Every swift command runs with `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`. Build and install with `scripts/build-app.sh --install`.
- Commits: `type: subject`, lowercase, imperative, one line, no body, no trailers, no AI attribution. Author email 32498544+JVmano@users.noreply.github.com. No push.
- Live checks back up and restore `~/.config/hyprosx/hyprland.conf` and `cmp` it after. Never post Cmd+key events to other apps; close Settings with its close button.
- Settings memory budget: at most 55 MB open, 48 MB 10 s after close.

## Review Focus

- A main config that ends inside a `submap = X` block: the append must refuse, not add a bind to submap X. (Task 1 test.)
- A main config with no trailing newline, and one with CRLF endings: the append must not merge two lines. (Task 1 test.)
- Clear on the last line of a file without a trailing newline, and on a line in a sourced file. (Task 1 test.)
- Two catalog-matching binds for one action, and a bind whose arguments differ only in spacing (`resizeactive 50  50`): both show under the action. (Task 2 test.)
- Recording on an unbound row while HyprOSX is paused must refuse like a bound row. (Task 3 live check.)

---

### Task 1: Append and clear in HyprCore

**Files:**
- Modify: `Sources/HyprCore/Config/BindLineEditor.swift`
- Test: `Tests/HyprCoreTests/BindLineEditorAppendClearTests.swift` (new)

**Interfaces:**
- Produces:
  - `BindEditError` gains `case execRefused, inSubmap`.
  - `BindLineEditor.append(fileText: String, keyword: String, modifiers: Modifiers, keyCode: UInt16, dispatcher: String, arguments: String, variables: [String: String], mainPath: String, environment: [String: String], readFile: @escaping (String) -> String?, glob: @escaping (String) -> [String]) -> Result<String, BindEditError>`
  - `BindLineEditor.clear(fileText: String, bind: Bind, expectedLine: String) -> Result<String, BindEditError>`

- [ ] **Step 1: Write the failing tests.** Use `readFile` closures over in-memory text, as the existing rewrite tests do. Cases and expected results:
  - `appendAddsOneLine`: text `"$mainMod = ALT\n"`, keyword `bind`, `[.option]`, key code for `H`, `movefocus`, `l` → `"$mainMod = ALT\nbind = ALT, H, movefocus, l\n"`.
  - `appendAddsNewlineWhenMissing`: text `"general {\n}"` → ends `"}\nbind = ALT, H, movefocus, l\n"`.
  - `appendKeepsCRLF`: text `"a = 1\r\n"` → `"a = 1\r\nbind = ALT, H, movefocus, l\r\n"`.
  - `appendBindeKeepsKeyword`: keyword `binde`, `resizeactive`, `-50 0` → line starts `binde = `.
  - `appendRefusesExec`: dispatcher `exec` → `.failure(.execRefused)`.
  - `appendRefusesOpenSubmap`: text `"submap = resize\n"` → `.failure(.inSubmap)`.
  - `appendEmptyArguments`: `togglefloating`, `""` → line `bind = ALT, H, togglefloating,`.
  - `clearRemovesLine`: three lines, clear line 2 → lines 1 and 3 only.
  - `clearLastLineWithoutNewline`: `"a = 1\nbind = ALT, H, movefocus, l"` clearing line 2 → `"a = 1\n"`.
  - `clearRefusesChangedLine` → `.failure(.lineChanged)`; `clearRefusesContinuedLine` (line ends in `\`) → `.failure(.fieldsNotFound)`.

- [ ] **Step 2: Run and see them fail.** `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test --filter BindLineEditorAppendClearTests` → compile errors for `append`/`clear`.

- [ ] **Step 3: Implement.** Detect the file's line ending from its first line break (`\r\n` or `\n`, default `\n`). Append: build the line with `modifierText` and the same key text as `rewrite` (single character upper-cased), add it, run one `HyprlangParser` test load with `readFile` returning the new text for `mainPath`, then `ConfigBuilder.build`; succeed only when a bind at `SourceLocation(file: mainPath, line: <new line number>)` has the new modifiers, key, dispatcher, arguments and submap `"global"`; a bind there in another submap → `.inSubmap`; none → `.wouldNotParse`. Clear: reuse `lineRanges`; remove the range plus the following line ending; when it is the last line, also drop the preceding line ending only if the line has no ending of its own and the file is otherwise non-empty (the `clearLastLineWithoutNewline` case keeps `"a = 1\n"`).

- [ ] **Step 4: Run the full suite.** `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test` → all pass, 0 warnings.

- [ ] **Step 5: Commit** `feat: add one-line append and clear for keybind lines`.

### Task 2: Catalog and minimal defaults

**Files:**
- Create: `Sources/HyprCore/Input/KeybindCatalog.swift`
- Modify: `Sources/HyprCore/Config/DefaultConfig.swift` (bind block at the end), `config/owner/hyprland.conf:67-123`, `Tests/HyprCoreTests/OwnerConfigTests.swift`, `README.md` (Usage step 5 and the Keybinds table)
- Test: `Tests/HyprCoreTests/KeybindCatalogTests.swift` (new)

**Interfaces:**
- Produces:
  - `public struct CatalogAction: Equatable, Sendable { public let title: String; public let keyword: String; public let dispatcher: String; public let arguments: String }`
  - `public enum KeybindCatalog { public static let actions: [CatalogAction]; public static func matches(_ action: CatalogAction, _ bind: Bind) -> Bool }`

- [ ] **Step 1: Write the failing tests.**
  - `catalogHasNoExec`: `KeybindCatalog.actions.allSatisfy { $0.dispatcher != "exec" }`.
  - `catalogParses`: every action parses with `CommandParser.parse(dispatcher:arguments:)` (same call as `OwnerConfigTests`).
  - `catalogIsUnique`: no two actions share dispatcher plus arguments.
  - `matchCollapsesSpaces`: a bind `resizeactive` with arguments `"50  50"` matches the `50 50` action.
  - `defaultConfigHasFourKeyBinds`: load `DefaultConfig.text` through the loader; keyboard binds (trigger `.key`) are exactly the four `CTRL CMD` `placeactive` binds from the spec, and every one matches a catalog action.
  - `OwnerConfigTests`: replace the placeactive expectation with `["33.33% 100% 0 0", "33.33% 100% 33.33% 0", "33.33% 100% 66.67% 0", "49% 100% 17% 0"]`; keyboard binds count is 4; mouse flag binds stay `["movewindow", "resizewindow"]`; drop the `resizeactive` expectation.

- [ ] **Step 2: Run and see them fail.**

- [ ] **Step 3: Implement** the catalog with the exact list and order in the spec section "Catalog". `matches`: equal dispatcher and equal arguments after collapsing whitespace runs and trimming. Trim `DefaultConfig` and `config/owner/hyprland.conf` to the four spec binds; in the owner file keep `$mainMod`, the `bindm` lines and the two scroll lines. README: step 5 says Settings > Keybinds assigns, changes and clears keys for every action; the table lists only the four binds and the mouse binds, and says to add the rest in Settings > Keybinds.

- [ ] **Step 4: Run the full suite** → all pass, 0 warnings.

- [ ] **Step 5: Commit** `feat: ship four default keybinds and an action catalog`.

### Task 3: Pane rows, assign and clear

**Files:**
- Modify: `Sources/HyprOSX/AppController.swift` (next to `updateBind`, `:349-381`, and the model factory `:430-448`), `Sources/HyprOSX/UI/Settings/KeybindsModel.swift`, `Sources/HyprOSX/UI/Settings/KeybindsPane.swift`

**Interfaces:**
- Consumes: Task 1 `append`, `clear`, errors; Task 2 `KeybindCatalog`.
- Produces: `AppController.addBind(_ action: CatalogAction, modifiers: Modifiers, keyCode: UInt16) -> KeybindSaveResult`, `AppController.clearBind(_ bind: Bind, expectedLine: String) -> KeybindSaveResult`.

- [ ] **Step 1: AppController.** `addBind` mirrors `updateBind`: refuse while paused; refuse unless `configStore.isUnchanged(configStore.path)`; read the main file, call `append`, map errors to text (`execRefused`: "HyprOSX does not add exec binds; edit the file.", `inSubmap`: "The config ends inside a submap; edit the file."), write with `KeybindsFile.write`, `reloadConfig(manual: true)`, return `.saved` when a loaded bind now matches the action with those keys, else `.savedButMissing`. `clearBind`: same guards on the bind's file, call `clear`, write, reload, `.saved`.

- [ ] **Step 2: KeybindsModel.** `KeybindRow.bind` becomes optional and the row gains `action: CatalogAction?`. `refresh()` builds one row per loaded bind matching a catalog action (in catalog order), one unbound row per catalog action with no match, then every other loaded bind in file and line order. An unbound row's ID uses the catalog index (`SourceLocation(file: "catalog", line: index)`), so recording, messages and conflicts key off it like today. Recording on an unbound row calls `addBind`; conflict and system-shortcut checks run the same way. Add `clear(_ row: KeybindRow)`, calling `clearBind`. The search text includes the action title.

- [ ] **Step 3: KeybindsPane.** Action column shows the title for catalog rows and `dispatcher arguments` for others. An unbound Keys cell is an empty key cap with "Add keys" as its accessibility label. Editable bound rows get a Clear button (`xmark.circle`, accessibility label "Clear keys") in the Keys cell.

- [ ] **Step 4: Build, test, install.** `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift build` (0 warnings), `swift test`, `scripts/build-app.sh --install`.

- [ ] **Step 5: Live check** (back up the live config first; restore and `cmp` after): assign keys to an unbound action and confirm one line appended and the hotkey works; clear it and confirm the file matches the backup; try recording while paused (refused). Measure Settings memory open and 10 s after close against 55/48 MB.

- [ ] **Step 6: Commit** `feat: assign and clear keys for any action in the keybinds pane`.
