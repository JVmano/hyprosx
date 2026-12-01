# Keybind catalog and minimal defaults

## Intent

The owner finds the shipped keybinds too many. A new install gets only four keyboard binds, and the user picks the keys for every other action in Settings > Keybinds. This extends `docs/specs/2026-11-25-hyprosx-settings-redesign-design.md` and replaces its non-goal "No new binds and no bind deletion from the tab".

## Goals

- `DefaultConfig` (first-run config) and `config/owner/hyprland.conf` keep only these keyboard binds:
  - `bind = CTRL CMD, 1, placeactive, 33.33% 100% 0 0`
  - `bind = CTRL CMD, 2, placeactive, 33.33% 100% 33.33% 0`
  - `bind = CTRL CMD, 3, placeactive, 33.33% 100% 66.67% 0`
  - `bind = CTRL CMD, C, placeactive, 49% 100% 17% 0`
- The mouse binds in `config/owner/hyprland.conf` stay (`bindm` drag move and resize, and the `mouse_down`/`mouse_up` scroll binds), because the pane cannot record them.
- HyprCore holds a fixed action catalog. The Keybinds pane shows every catalog action once, bound or not, plus every loaded bind that is not in the catalog.
- An unbound action shows an empty key cap. Recording keys on it appends one bind line to the end of the main config file and reloads.
- A bound row from a file has a Clear button that deletes its line and reloads.

## Non-goals

- No change of a bind's action, flags or submap from the pane.
- No `exec` action in the catalog. An existing `exec` bind still shows and can be cleared or rekeyed.
- No mouse or scroll binds from the pane.
- The owner's live `~/.config/hyprosx/hyprland.conf` is not changed by this work.

## Anti-goals

- The pane never writes or copies an `exec` command.
- The pane never rewrites the whole file. An append adds one line (and one newline before it when the file does not end with one). A clear removes one physical line and its line ending. Every other byte stays.
- The pane never saves over a file that changed on disk after the load (same fingerprint rule as the key change).

## Approaches

- **A. Catalog plus append and delete (chosen by the owner).** Described here.
- B. Ship every bind as a comment and let the pane uncomment it. Rejected: comments are ambiguous to parse and hide what is bound.

## Design

### Catalog

`KeybindCatalog.actions: [CatalogAction]`, in display order. `CatalogAction` has `title`, `keyword` (`bind` or `binde`), `dispatcher`, `arguments`. The list: focus left/down/up/right (`movefocus l|d|u|r`), move window left/down/up/right (`movewindow l|d|u|r`), workspace 1 to 10 (`workspace N`), move to workspace 1 to 10 (`movetoworkspace N`), previous workspace (`workspace previous`), next workspace (`workspace e+1`), next monitor (`focusmonitor +1`), move window to next monitor (`movewindow mon:+1`), toggle special workspace (`togglespecialworkspace magic`), move to special workspace (`movetoworkspace special:magic`), toggle floating (`togglefloating`, empty arguments), pseudo (`pseudo`), fullscreen (`fullscreen 1`), maximize (`fullscreen 0`), toggle split (`layoutmsg togglesplit`), toggle monocle (`workspacelayout dwindle monocle`), close window (`killactive`), resize narrower/wider/shorter/taller (`binde`, `resizeactive -50 0|50 0|0 -50|0 50`), grow/shrink (`resizeactive 50 50|-50 -50`), the four `placeactive` presets above plus left half (`50% 100% 0 0`) and right half (`50% 100% 50% 0`), exit HyprOSX (`exit`).

A loaded bind matches an action when the dispatcher is equal and the arguments are equal after whitespace runs collapse to one space and ends trim. An action with several matching binds shows one row per bind.

### Append (HyprCore, pure)

Input: main file text, keyword, modifiers, key code, dispatcher, arguments, variable table, main path, environment, readFile, glob. The new line is `<keyword> = <MODS>, <KEY>, <dispatcher>, <arguments>` with `BindLineEditor.modifierText` and the same key text the rewrite uses. Refuse when the dispatcher is `exec`. A full test load with the new text must show a bind at the new last line with the new keys, the same dispatcher and arguments, and submap `global`; otherwise refuse (this catches a file that ends inside a `submap` block).

### Clear (HyprCore, pure)

Input: file text, bind, expected line. Refuse when the line at the bind's number is not the expected line, or when the line continues. Remove that physical line and its line ending.

### Pane

The Keys cell of an unbound row is the record control, as for bound rows. The same recording, modifier, conflict and system shortcut rules apply. A clear asks no confirmation. A Clear button appears only on editable rows. The app checks the main file fingerprint (`ConfigStore.isUnchanged`) before an append and the bind's file fingerprint before a clear, writes with `KeybindsFile.write`, and reloads.

## Calls made here (not asked of the owner)

- The catalog list and titles.
- Append goes to the main config file, never a sourced file.
- Clear without a confirm dialog.
- The scroll binds stay with the mouse drag binds.
