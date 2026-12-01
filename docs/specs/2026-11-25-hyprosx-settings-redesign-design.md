# Settings redesign and Keybinds pane

## Intent

The owner finds the Settings window old: a plain top `TabView` with two text tabs in a fixed 640x520 window. The owner wants it modern, dynamic and fluid, without a real cost in memory or CPU. The redesign and the new Keybinds pane ship together.

The owner wants to see every keybind in one place and change the key of any bind from Settings, without opening `hyprland.conf` by hand. The config file stays the single source of truth: the tab is a view of the file and a precise editor of one field in it.

## Goals

- A sidebar Settings window (approach S-A below) with three panes: Apps, Keybinds, General.
- A third pane, "Keybinds", next to Apps and General.
- The tab lists every bind HyprOSX has loaded: keys, action (dispatcher and arguments), submap, and the file and line it comes from.
- A search field filters the list by key, dispatcher or arguments.
- The owner records a new key combination for a bind. HyprOSX writes the new keys into that bind's own line in the file it came from, then reloads the config.

## Non-goals

- No change of a bind's action, flags (`bind` vs `binde` and so on) or submap from the tab.
- No new binds and no bind deletion from the tab. Replaced on 2026-12-01 by `docs/specs/2026-12-01-hyprosx-keybind-catalog-design.md`.
- No change to mouse binds (`bindm`, `mouse:272`) or scroll binds (`mouse_down`, `mouse_up`) from the tab. They show in the list as read-only.

## Anti-goals

- The tab must never write an action. In particular it must never write or copy an `exec` command. A key change keeps the rest of the line byte for byte.
- The tab must never rewrite the whole file. Comments, blank lines, line order, variables such as `$mainMod` and every other line stay as they are.
- The tab must never save over a file that changed on disk after the load.

## Constraints

- HyprCore stays Foundation only. The line rewrite logic and its tests live in HyprCore (Swift Testing). The tab, the key recorder and the file I/O live in the HyprOSX app target, which has no test target.
- `ConfigEntry` already carries a `SourceLocation` (file, line) from `Hyprlang`. Lines continued with a trailing backslash have the location of their first physical line.
- Variables (`$mainMod = ALT`) are expanded before `BindParser` sees the value.
- The write follows the Task 8 rule for user-owned files: write to `URL(fileURLWithPath:).resolvingSymlinksInPath()` with an atomic write, so a symlinked config keeps its link.
- No AX calls on the main thread, no private API, no code comments except docstrings (global constraints of the project).
- `macos:ipc_*` options stay unsettable over IPC; the tab does not touch IPC.

## Approaches (window)

- **S-A. Sidebar window (chosen by the owner).** `NavigationSplitView` with the system Liquid Glass sidebar, grouped `Form` panes, one toolbar search.
- S-B. Centered toolbar tabs with SF Symbols (Safari, Mail). Rejected: plainer, no shared search, crowded past four or five panes.
- S-C. Custom glass cards and animated backgrounds. Rejected: Apple's HIG says not to use Liquid Glass in the content layer, and it costs GPU time on every frame.

## Approaches (keybind write)

- **A. Change the line in place (chosen by the owner).** Each loaded bind keeps the file and line it came from. A key change rewrites only the MODS and KEY fields of that line. Before the write, HyprOSX checks the line still has the text it had at load time.
- B. Write `unbind` plus a new `bind` into a HyprOSX-owned `binds.conf` loaded last. Rejected: the bind is then defined in two places, the old line in `hyprland.conf` stops matching what happens, and the action text (with `exec`) is copied into a second file.
- C. Rebuild `hyprland.conf` from the parsed config. Rejected: it drops comments and variables.

## Decided by the owner

- Resource budget, raised on 2026-11-25 after the build: at most 55 MB while Settings is open and at most 48 MB 10 s after it closes, measured after visiting any number of panes. The first budget (49 MB open, 45 MB closed) held for one pane per session but not for two or more (51 to 54 MB open, 47 MB closed after all three panes; `docs/perf/settings-redesign.md`).
- Minimum macOS: 26. `Package.swift`, `Resources/Info.plist` (`LSMinimumSystemVersion`) and the main spec move from 14.0 to 26.0, and the swift-tools-version rises if `.macOS(.v26)` needs it. No `#available` fallback for older systems.
- Window: sidebar (S-A).
- Keybinds scope: keys only for now.
- Keybind write: approach A.

## Design

### Source of each bind

`Bind` (or a parallel record kept by `Config`) carries the `SourceLocation` of the line it was parsed from, and the raw logical line text at load time. Binds added at runtime by `hyprctl keyword bind` have no file location and are read-only in the tab.

### Which binds are editable

A bind is editable when all of these hold:

- it comes from a file (not IPC),
- its line is one physical line (no backslash continuation),
- its trigger is a keyboard key (`BindTrigger.key`), not mouse, scroll or catchall,
- the MODS and KEY fields can be found on its line by the rule below.

Every other bind shows in the list with a lock and the reason ("set over IPC", "mouse bind", "line continues", "edit the file").

### The line rewrite (HyprCore, pure function)

Input: the current file text, the line number, the expected raw line, the new modifiers, the new key name, and the variable table at load time. Output: the new file text or a refusal reason.

1. Refuse when the line at that number is not the expected raw line. The app layer also refuses before this step when the file's fingerprint differs from the one stored at the last config load (see Save and reload).
2. Split the line at the first `=` into keyword and value. Keep the keyword part and any whitespace exactly.
3. In the value, the first comma-separated field is MODS and the second is KEY (Hyprland bind syntax; the `d` flag puts a description field after KEY, which stays untouched). Replace only those two fields. Everything after the second comma stays byte for byte.
4. MODS text: when the old MODS field contained a variable (such as `$mainMod`) and the new modifier set still contains every modifier that variable stands for, write the variable followed by the remaining modifiers in canonical order (`$mainMod SHIFT`). Otherwise write plain modifier names in canonical order (`CTRL CMD`). An empty modifier set writes an empty field.
5. KEY text: the canonical key name `BindParser` accepts for that key code (the same spelling the parser maps back to the same code).
6. The result line must parse with `BindParser` to the same dispatcher, arguments, flags and submap and to the new modifiers and key. If it does not, refuse.

Tests cover: a plain line, a `$mainMod` line kept and dropped, extra spaces around commas, a `binde` line, a bind with the `d` description field, an `exec` bind (action bytes unchanged), a changed file refused, a line in a sourced file, and CRLF line endings.

### Conflicts

Before the write, HyprOSX checks the new keys against every loaded bind in the same submap with the same keys and the same press or release kind (a `bind` and a `bindr` on the same keys are a valid pair, not a conflict). Recording the bind's own current keys is a no-op with no write. If one exists, the tab shows it ("Already used by: workspace 3") and asks the owner to confirm. On confirm both lines stay; Hyprland semantics run both binds. The tab also warns, without blocking, when the combination is a known macOS system shortcut that wins over HyprOSX (Cmd+Tab, Cmd+Space, Ctrl+Cmd+Q, Ctrl+Cmd+F, Cmd+Shift+3/4/5).

### Recording a key

The owner clicks a bind's keys, the cell shows "Press keys…", and the next key press with its modifiers is the new combination. Escape cancels; Delete/Backspace without modifiers also cancels (no unbound state from the tab). While recording, HyprOSX turns its own hotkeys and key tap off, so the press is not dispatched, and turns them back on when the recording ends, the Settings window closes or loses focus. A press of a modifier alone is not a combination. A combination needs at least one modifier, except F1 to F20 and the keys without a character (arrows, Home, End, Page Up, Page Down, Return, Tab, Space, forward Delete); a bare letter, digit or symbol is refused with a message, because it would stop that key from typing anywhere. Recording is off while HyprOSX is paused (the tab shows "Resume HyprOSX to change keys"), because a paused HyprOSX does not reload the config.

### Save and reload

1. Read the file at the bind's location (resolved through symlinks). Refuse when its fingerprint differs from the one `ConfigStore` stored at the last load, so an edit anywhere in the file (a `$mainMod` change, a new `submap` or `unbind` line) is never saved over. The refusal offers "Reload config".
2. Run the line rewrite. On refusal, show the reason and offer "Reload config".
3. Write atomically to the resolved path, keeping the file's permissions.
4. Reload the config through the same path as a file change, so `configerrors` and the error banner work as today.
5. The list refreshes from the new config. If the reload reports an error on that line, the tab shows it on the row.
6. After the reload, HyprOSX checks that a bind with the new keys exists at that file and line. If it does not (for example a later `unbind` in a sourced file removes it), the tab shows "Saved, but a later line removes this bind" with that line when it can find it.

### The window (S-A)

Sources: Apple HIG Settings, Sidebars, Materials, Motion and Accessibility pages; SwiftUI "Applying Liquid Glass to custom views"; WWDC25 sessions 256 and 323.

- Structure: an AppKit `NSWindow` whose content is an `NSHostingController` (not a bare `NSHostingView`) with `sceneBridgingOptions` for title and toolbar, hosting a SwiftUI `NavigationSplitView`. The window, controller and models are still created on open and released on close (`windowWillClose` drops the controller). The first plan step is a spike that confirms the SwiftUI toolbar, title and `.searchable` reach the `NSWindow` this way; if they do not, the fallback is an `NSToolbar` with an `NSSearchToolbarItem` and the title set from the selected pane. The sidebar lists Apps (`square.grid.2x2`), Keybinds (`keyboard`) and General (`gearshape`), with SF Symbols in the accent color. Two levels at most; no actions at the bottom of the sidebar; the sidebar is visible by default.
- Window chrome: full-size content view with the unified toolbar, so the system draws the Liquid Glass sidebar and toolbar. Title follows the selected pane ("Keybinds"). Minimize and zoom buttons are hidden or disabled. The window is resizable with a minimum size of 720x480 and opens at 820x560. The last pane and the window frame are restored (`UserDefaults`, frame autosave name). The menu's "Settings…" opens the last pane; the first-launch system hint opens General.
- Panes: settings rows (General, and the "New windows" choice in Apps) are a `Form` with `.formStyle(.grouped)`, `Section` headers and `LabeledContent` rows. Long lists are lazy: the Apps list is a `List` with the inset style below that section, and the Keybinds pane is a SwiftUI `Table` with the columns Keys, Action, Submap and Source (sortable, default sort by file and line). No long list sits inside a `Form`.
- Key caps: keys show as small rounded caps (`⌥` `⇧` `H`), drawn with plain shapes and text, no glass.
- Search: one `.searchable` field on the split view, in the toolbar, shown on the Apps and Keybinds panes. The query filters the visible pane (apps by name or bundle id, binds by keys, dispatcher or arguments) and stays when the pane changes. An empty result shows "No matches". There is no cross-pane search.
- Glass: only the system sidebar and toolbar, plus `.buttonStyle(.glass)` on at most one primary button per pane (for example "Add App…"). No `glassEffect` on content, rows or backgrounds; no custom bar backgrounds.
- Motion: a pane change cross-fades (about 0.2 s). Rows insert and remove with `.animation(_:value:)` on the filtered list. A successful save fires one `symbolEffect(.bounce, value:)` on a checkmark next to the changed row; a refusal shows an inline message that fades in. No indefinite animation, no timer, no animation on hover or scroll. With Reduce Motion on, every animation is off (`accessibilityReduceMotion`). With Reduce Transparency on, the system materials handle themselves; HyprOSX adds nothing.
- Apps pane: the "New windows" choice becomes a `Section` with a segmented `Picker`; the app list becomes a section with icon, name, bundle id (secondary), mode `Picker` and workspace `Menu`, as today.
- General pane: the current rows (launch at login, Accessibility, config folder, `apps.conf` source, system check) become grouped sections; the system check rows keep their Fix buttons and states.
- Resource budget, measured with the Task 10 method in `docs/perf/m3-apps-polish.md`: physical footprint at most 45 MB 10 s after Settings closes (M3: 40 MB) and at most 49 MB while it is open (M3: 44 MB), always under the 50 MB spec target. Idle CPU with Settings open and untouched for 60 s stays below 0.1 percent. On a miss, the build first removes cost (lazy rows, fewer live controls per row) and measures again; if it still misses, the result goes to the owner with the numbers before anything ships.

### Layout (Keybinds pane)

```
Keybinds                                   [Search          ]
Keys            Action                          Submap  Source
Alt H           movefocus l                             hyprland.conf:67
Alt Shift H     movewindow l                            hyprland.conf:71
Ctrl Cmd C      placeactive 49% 100% 17% 0              hyprland.conf:122
🔒 Ctrl Alt ⌘272 movewindow (mouse bind)                 hyprland.conf:125
```

Rows sort by file and line. The Keys cell is the record control.

### Lifetime and memory

The tab follows the existing Settings rule: created on open, released on close. No long-lived strong reference from `AppController` or `StatusItem` to the tab model.

## Calls made in the design (not asked of the owner)

- Window sizes (open 820x560, minimum 720x480), SF Symbol names, the 0.2 s cross-fade, and the one glass button per pane.
- The Settings resource budget (footprint within 5 MB of today, idle CPU below 0.1 percent).
- Search filters the visible pane only, and the query stays across panes.
- The AppKit shell moves to `NSHostingController`, with a spike first and an `NSToolbar` fallback.
- Keybinds is a `Table`; Apps is a lazy `List`; only settings rows use a grouped `Form`.
- "Settings…" opens the last pane; the system hint opens General.
- The budget numbers (45 MB after close, 49 MB open) and the slim-then-report rule on a miss.
- The whole-file fingerprint check, on top of the line check.
- The post-reload presence check.
- Recording off while paused.
- Press and release binds on the same keys are not a conflict.
- A combination needs a modifier, except F-keys and non-character keys.

## Left to the builder

- Whether the source location and raw line live on `Bind` or in a side table on `Config`.
- The modifier canonical order, as long as the parser accepts it and the test pins it.
- The macOS shortcut list for the warning.
- SwiftUI control details and the search matching rule.
