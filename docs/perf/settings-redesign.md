# Settings redesign memory and CPU

Measured 2026-11-25 on macOS 27.2.1 (build 26B131), Mac16,1 (Apple M4, 16 GB), one 5120x1440 display, Swift 6.4.2. Two builds were measured, and every table says which: 8d9b871 ("pre-cut") and 5871399 ("final", which adds the commit `perf: share one mode picker popover in the apps pane`). Each build was installed with `scripts/build-app.sh --install` before its readings.

The method is the one in `docs/perf/m3-apps-polish.md`, with one change: the idle check failed (see Conditions), so no CPU reading below is an idle reading.

## Conditions

- Windows: 3 in `hyprctl clients` (Slack, Ghostty and Zen, all tiled on workspace 1). The budget assumes about ten, so every memory row comes from a smaller load and is provisional. How much memory seven more windows add was not measured. The owner should re-run with about ten windows.
- Idle check: it failed on every window. `HIDIdleTime` (`ioreg -c IOHIDSystem`) never exceeded 5 s. A 1 s read over 30 s showed the counter climbing to 4.1 to 4.9 s and resetting to 0.1 to 0.9 s every 5.0 s. The pointer stayed at (2026, 830) and these measurements posted no event during a window (no System Events click, no CGEvent post, no screenshot). The source of the 5 s input was not identified. Amphetamine and a `caffeinate -i -t 300` process were running; neither was tested as the source. Across each 60 s window the counter grew by 0.4 to 0.5 s, not 60 s. Every CPU row below is therefore "with input", not idle.
- Settings was driven with System Events (status item, then "Settings…", then the window's close button, and `select row` on the sidebar), only outside the 60 s windows. Readings came 3 s after an open or a pane switch and 10 s after a close. The sidebar order is Apps, Keybinds, General.
- Footprint is from `footprint <pid>`; `vmmap --summary` read 47.5 and 47.3 MB where footprint read 47 MB (final build). The budget is judged on footprint. RSS is the resident memory from `hyprctl perf`; every RSS value in this doc is a single reading taken during this run and no raw log file was kept.
- Each 60 s window is five readings 14 s apart (wall time 60 to 61 s). CPU time in `hyprctl perf` has a resolution of 0.01 s, which is 0.016% of one core over 61 s.
- Run-to-run noise on footprint is about 3 to 4 MB: the same state read differently in repeated runs (Keybinds only, open, six cycles on two builds: 45 to 49 MB).
- The pane Settings opens on is the app's own `settingsLastPane` default. Runs that needed a given first pane set it in the previous process and then started a fresh one, so the measured process showed only the panes the row names.

## Budget

At most 45 MB footprint 10 s after Settings closes, at most 49 MB while it is open, idle CPU below 0.1% with Settings open and untouched for 60 s.

## Numbers: main run, final build (one fresh process, cycle 1 visits every pane)

| measure | footprint | RSS | budget |
|---|---|---|---|
| Before Settings ever opened (five readings: 13, 12, 12, 12, 12) | 12 MB (median) | 63.0 MB (median of 63.3, 62.8, 63.0, 63.1, 60.7) | - |
| Cycle 1, open 3 s, on Keybinds | 48 MB | 123.6 MB | 49 |
| Cycle 1, switched to Apps, 3 s | 53 MB | 120.3 MB | 49 |
| Cycle 1, switched to General, 3 s | 53 MB | 123.0 MB | 49 |
| Cycle 1, switched back to Keybinds, 3 s | 57 MB | 127.2 MB | 49 |
| Cycle 1, 60 s window open on Keybinds (five readings) | 57 MB (all five) | 127.2, 122.0, 119.4, 86.6, 83.8 MB | 49 |
| Cycle 1, 10 s after close | 47 MB (vmmap 47.5, peak 57.6) | 117.7 MB | 45 |
| Cycle 2, open 3 s on Keybinds / 10 s after close | 54 / 47 MB | 116.0 / 108.3 MB | 49 / 45 |
| Cycle 3, open 3 s on Keybinds / 10 s after close | 53 / 47 MB | 98.0 / 95.9 MB | 49 / 45 |
| After the three cycles, closed, 60 s window (five readings, all 47) | 47 MB (vmmap 47.3, peak 57.6) | 95.9, 88.6, 87.6, 86.9, 76.9 MB | 45 |

The same run on the pre-cut build read: open on Keybinds 48, Apps 56, General 56, Keybinds 59; closed 10 s after cycle 1 49; cycles 2 and 3 open 55 and 55, closed 48 and 48; the closed window 48, 48, 49, 49, 49 (peak 59.6).

RSS fell inside single 60 s windows by 43 MB open (127.2 to 83.8 MB) and 19 MB closed (95.9 to 76.9 MB) while footprint stayed constant. The reason was not measured.

## Numbers: one pane per process

Each row is a fresh process (25 s after launch), three open and close cycles, footprint only (MB).

| build | run | before | open 3 s (cycles 1, 2, 3) | 10 s after close (cycles 1, 2, 3) |
|---|---|---|---|---|
| pre-cut | Keybinds only | 12 | 48, 48, 47 | 39, 41, 40 |
| pre-cut | Apps only | 12 | 48, 46, 46 | 40, 40, 41 |
| final | Keybinds only | 12 | 49, 46, 45 | 40, 41, 40 |
| final | Apps only | 12 | 43, 43, 43 | 38, 39, 39 |

## Numbers: two panes in one process

Fresh process per run (before reading 12 MB in every run), first pane opened, then the second pane selected in the same window. Footprint in MB, 3 s after the switch, and 10 s after the window closed. K is Keybinds, A is Apps, G is General. The first-pane open reading was 48 to 49 for K and 48 to 49 for A on the pre-cut build, and 48 to 49 for K and 43 for A on the final build.

| pair | pre-cut: second pane open (runs) | pre-cut: 10 s after close | final: second pane open (runs) | final: 10 s after close |
|---|---|---|---|---|
| K then A | 56, 56, 56 | 45, 47, 45 | 51, 53, 53, 53 | 44, 44, 44, 44 |
| A then K | 53, 53, 54 | 44, 44, 43 | 51, 52 | 43, 43 |
| K then G | 52, 52 | 44, 44 | 54, 53 | 44, 45 |
| A then G | 51, 50 | 45, 42 | 46 (one run) | 41 |

The step a second pane adds, from the first-pane reading to the second-pane reading: pre-cut, A after K added 8, K after A 4 to 5, G after K 4, G after A 1 to 2. Apps was the largest adder.

## CPU (60 s windows, all with the 5 s input; none is idle)

| build | window | CPU time start to end | delta | share of one core (about 61 s) |
|---|---|---|---|---|
| final | Closed, never opened | 0.16 to 0.17 s | 0.01 s | about 0.02% |
| final | Open on Keybinds, after visiting all three panes | 1.00 to 1.07 s | 0.07 s | about 0.11% |
| final | Closed, after three cycles | 1.88 to 1.93 s | 0.05 s | about 0.08% |
| pre-cut | Closed, never opened (two processes) | 0.16 to 0.16 s, 0.16 to 0.16 s | 0.00 s, 0.00 s | 0.00% |
| pre-cut | Open on Keybinds, one pane only | 0.75 to 0.84 s | 0.09 s | about 0.15% |
| pre-cut | Open on Keybinds, after Apps then Keybinds | 0.80 to 0.88 s | 0.08 s | about 0.13% |
| pre-cut | Open on Keybinds, after visiting all three panes | 0.98 to 1.05 s | 0.07 s | about 0.11% |
| pre-cut | Closed, after three cycles | 1.86 to 1.91 s | 0.05 s | about 0.08% |
| pre-cut | Closed, after one open and close | 0.97 to 1.02 s | 0.05 s | about 0.08% |

`hyprctl perf` event counts (focusChanged, windowSuspended, monitorsChanged) did not change inside the pre-cut windows where they were logged; in the final-build windows focusChanged moved between windows but not inside one.

`sample` (pre-cut build, 15 s, 1 ms interval, main thread only; the other threads' call graphs were not read in full):

- Open on Keybinds, one pane, System Events quit (`pgrep` found none): 12,434 main-thread samples, 12,417 waiting in the run loop, 17 not waiting. 14 of the 17 are inside `CopyAttributeValue` calls that answer accessibility attribute requests from another process.
- Closed after one open: 12,065 samples, 12,051 waiting, 14 not waiting. 9 of the 14 are inside the same accessibility attribute requests.
- The requesting process was not identified.

## Flags

- One pane per process: the budget is met on the final build. Keybinds only opens at 45 to 49 MB (budget 49; one reading at the limit) and closes at 40 to 41 MB (budget 45). Apps only opens at 43 MB and closes at 38 to 39 MB.
- Two panes in one process, open: still missed on the final build for K then A (51 to 53), A then K (51, 52) and K then G (53, 54), against 49. A then G read 46 (one run). Pre-cut it missed for every pair (A then G read 50 and 51).
- Two panes in one process, 10 s after close: every pair reading on the final build is 45 MB or less (K then A 44, 44, 44, 44; A then K 43, 43; K then G 44, 45; A then G 41), so it meets 45, with K then G at the limit. Pre-cut readings of 47 (K then A, run 2) missed.
- After the whole tour (three panes, back to Keybinds) the closed readings miss 45: 47 MB in every final-build reading (cycle 1, 2, 3 and all five in the closed window), 48 to 49 pre-cut. Open after the tour reads 53 to 57 (final), 56 to 59 (pre-cut). Once the tour has run, later opens on Keybinds alone read 53 to 54 (final), 55 (pre-cut), against 45 to 49 for a process that only showed Keybinds.
- What the extra footprint is, as far as it was measured (pre-cut build, one process): `heap` after close counted 14.0 MB of live objects with the Apps pane only and 15.5 MB after Keybinds was shown as well (+1.5 MB: the Objective-C method cache, Swift metadata and dictionaries). The `heap` dump headers read a physical footprint of 40.7 MB before and 43.8 MB after. A `footprint` category listing from two other processes (Apps only closed, 41 MB; two panes closed, 47 MB) shows Malloc Small at 30 MB and 36 MB. The live objects do not account for the rise; this doc makes no claim about what does and makes no leak claim.
- CPU: not confirmed. No window was idle. With the 5 s input, open on Keybinds read 0.07 to 0.09 s per 60 s (about 0.11% to 0.15%, against 0.1%): 0.15% with one pane only and 0.13% after two panes (both pre-cut build readings), 0.11% after all three. Closed after Settings had opened once read 0.05 s (about 0.08%). Closed and never opened read 0.00 to 0.01 s. Whether open Settings is below 0.1% on an idle Mac is not known; the owner should re-run with no input source.
- Window count: 3, not about 10. The memory rows are not confirmed at ten windows.

## Cuts

Kept: the per-row "Mode" `Picker` in the Apps pane became a text `Button` that opens one shared popover, the same way the workspace button already did (commit 5871399). The Apps pane was the largest adder of the step. Apps only opened at 48, 46, 46 MB and now opens at 43, 43, 43. K then A second-pane open went from 56, 56, 56 to 51, 53, 53, 53, and closed from 45, 47, 45 to 44 in all four runs. For Apps only, the open readings fell 3 to 5 MB; the closed readings fell 1 to 3 MB (40, 40, 41 to 38, 39, 39), which is inside the noise. For K then A, every final reading is 3 to 5 MB below every pre-cut reading (the 53 readings sit at the edge of the noise). The step after a second pane is mostly still there: A then K went from 53, 53, 54 to 51, 52 because Keybinds shown second now adds 8 to 9 MB over a cheaper Apps first reading.

Tried and dropped (not committed):

- Replacing the Apps pane's `Form` and `Section` with an `HStack` and a segmented `Picker` on top of the kept cut: K then A second pane 52 (one run), Apps first 42 (one run), against 51 to 53 and 43 without it. No gain beyond noise.
- Calling `malloc_zone_pressure_relief(nil, 0)` one second after the Settings window closes, on the pre-cut build, K then A: closed 46, reopen 53, closed 45 against 45, 51, 47 without it. No gain beyond noise.

## Re-run

The owner should repeat the memory rows with about ten windows open and no 5 s input source, on a fresh process, reading `footprint <pid>` next to `hyprctl perf`: once on a single pane and once after visiting all three panes. The open-with-two-panes budget of 49 MB is not met and needs either a looser budget or a follow-up that finds what a second pane keeps.
