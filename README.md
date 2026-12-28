# HyprOSX

A lightweight tiling window manager for macOS that follows the behavior and config language of [Hyprland](https://github.com/hyprwm/Hyprland): dwindle, master and monocle layouts, workspaces, window rules, animated window motion, borders, dimming and mouse binds.

## Why

I used to use [AeroSpace](https://github.com/nikitabobko/AeroSpace), but the lack of performance and cool effects made me create this personal project.

## Usage

Requirements: macOS 26 or later and Xcode (Swift 6.2 or later toolchain).

```sh
scripts/build-app.sh --install
```

This builds `~/Applications/HyprOSX.app` and links the `hyprctl` CLI to `~/.local/bin/hyprctl`. Add `--dmg` to also write a drag-to-Applications installer to `.build/HyprOSX-<version>.dmg`. The DMG is not notarized, so on another Mac you open the app once with Control-click, then Open.

1. Copy a config: `mkdir -p ~/.config/hyprosx && cp config/owner/*.conf ~/.config/hyprosx/`
2. Open `~/Applications/HyprOSX.app` and grant Accessibility access when macOS asks.
3. Edit `~/.config/hyprosx/hyprland.conf`. HyprOSX reloads it on save.
4. Use `hyprctl` like in Hyprland, for example `hyprctl dispatch workspace 2` or `hyprctl configerrors`.
5. Settings > Keybinds assigns, changes and clears the keys of any action.

Optional: `scripts/make-signing-identity.sh` creates a local signing identity, so macOS keeps the Accessibility grant across rebuilds.

## Keybinds

HyprOSX ships with four keyboard binds. `⌃` is Control and `⌘` is Command. Every other action gets its keys in Settings > Keybinds. The three mouse binds in the table come from `config/owner/hyprland.conf`, which step 1 above copies.

| Keys | Action |
|---|---|
| `⌃ ⌘ 1` / `2` / `3` | Place the window in the left / center / right third |
| `⌃ ⌘ C` | Place the window in the center, 49% wide |
| `⌃ ⌥` + left drag | Move the window |
| `⌃ ⌥` + right drag | Resize the window |
| `⌃ ⌥` + scroll | Go to the next / previous workspace |

A placed window keeps its rectangle, and the other windows tile around it.

## Uninstall

1. Quit HyprOSX from its menu bar item. It moves every window back on screen before it quits.
2. Remove the app, the CLI link and the saved state:

   ```sh
   rm -r ~/Applications/HyprOSX.app "$HOME/Library/Application Support/HyprOSX"
   rm ~/.local/bin/hyprctl
   ```

3. Remove the Accessibility grant: `tccutil reset Accessibility dev.hyprosx.HyprOSX`
4. Optional: remove your config with `rm -r ~/.config/hyprosx`.
5. If you created the signing identity: `security delete-identity -c "HyprOSX Local Signing"`

## Credits

See [NOTICE](NOTICE) for the code ported from AeroSpace (MIT) and the Hyprland reference (BSD-3-Clause).
