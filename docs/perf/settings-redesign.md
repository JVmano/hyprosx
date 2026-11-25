# Settings redesign memory and CPU

Measured 2026-11-25 on macOS 27.2.1 (build 26B131), Mac16,1 (Apple M4, 16 GB), one 5120x1440 display, Swift 6.4.2. Build 8d9b871. The installed binary was rebuilt from that tree before the first reading (`scripts/build-app.sh --install` reported the build was already up to date).

The method is the Task 10 method of `docs/perf/m3-apps-polish.md`, with one change: the idle check failed (see Conditions), so no CPU reading below is an idle reading.

## Conditions

- Windows: 3 in `hyprctl clients` (Slack, Ghostty and Zen, all tiled on workspace 1). The budget assumes about ten, so every memory row comes from a smaller load and is provisional. How much memory seven more windows add was not measured. The owner should re-run with about ten windows.
- Idle check: it failed on every window. `HIDIdleTime` (`ioreg -c IOHIDSystem`) never exceeded 5 s. A 1 s read over 30 s showed the counter climbing to 4.1 to 4.9 s and resetting to 0.1 to 0.9 s every 5.0 s. The pointer stayed at (2026, 830) and no event was posted by these measurements (the windows ran with no System Events click, no CGEvent post and no screenshot). The source of the 5 s input was not identified. Amphetamine and a `caffeinate -i -t 300` process were running; neither was tested as the source. Across a 60 s window the counter grew by 0.4 to 0.5 s, not 60 s. Every CPU row below is therefore "with input", not idle.
- Settings was driven with System Events (status item, then "Settings…", then the window's close button, and `select row` on the sidebar), only outside the 60 s windows. Readings came 3 s after an open or a pane switch and 10 s after a close. The sidebar order is Apps, Keybinds, General.
- RSS is the resident memory from `hyprctl perf`. Footprint is from `footprint <pid>` (`vmmap --summary` read 49.3 and 48.6 MB where footprint read 49 and 48 MB). The budget is judged on footprint.
- Each 60 s window is five readings 14 s apart (wall time 60 to 61 s in the windows where it was logged). CPU time in `hyprctl perf` has a resolution of 0.01 s, which is 0.016% of one core over 61 s.
- Run-to-run noise on footprint is about 3 MB (Task 5 and Task 6 reports). Sections that give one value per row are single readings; "median" is stated where it is one.
- The pane Settings opens on is the app's own `settingsLastPane` default. The runs below set it only by switching panes in the window.

## Budget

At most 45 MB footprint 10 s after Settings closes, at most 49 MB while it is open, idle CPU below 0.1% with Settings open and untouched for 60 s.

## Numbers: main run (one fresh process, cycle 1 visits every pane)

| measure | footprint | RSS | budget |
|---|---|---|---|
| Before Settings ever opened (five readings: 13, 12, 12, 12, 12) | 12 MB (median) | 65.8 MB (median; range 65.7 to 67.4) | - |
| Cycle 1, open 3 s, on Keybinds | 48 MB | 115.5 MB | 49 |
| Cycle 1, switched to Apps, 3 s | 56 MB | 127.5 MB | 49 |
| Cycle 1, switched to General, 3 s | 56 MB | 130.2 MB | 49 |
| Cycle 1, switched back to Keybinds, 3 s | 59 MB | 132.8 MB | 49 |
| Cycle 1, 60 s window open on Keybinds (five readings) | 59 MB (all five) | 92.6 MB (median; 132.8, 130.3, 92.6, 92.5, 92.7) | 49 |
| Cycle 1, 10 s after close | 49 MB (vmmap 49.3, peak 59.6) | 104.4 MB | 45 |
| Cycle 2, open 3 s on Keybinds / 10 s after close | 55 / 48 MB | 123.1 / 116.8 MB | 49 / 45 |
| Cycle 3, open 3 s on Keybinds / 10 s after close | 55 / 48 MB | 122.6 / 117.2 MB | 49 / 45 |
| After the three cycles, closed, 60 s window (five readings: 48, 48, 49, 49, 49) | 49 MB (median; vmmap 48.6, peak 59.6) | 96.3 MB (median; 117.2, 112.6, 96.3, 96.2, 95.1) | 45 |

RSS fell from 132.8 MB to 92.6 MB inside one 60 s window while footprint stayed at 59 MB. It also fell inside the closed window. The reason was not measured.

## Numbers: one pane per process

Each row is a fresh process (25 s after launch), three open and close cycles, footprint only.

| run | before | open 3 s (cycles 1, 2, 3) | 10 s after close (cycles 1, 2, 3) |
|---|---|---|---|
| Keybinds only | 12 MB | 48, 48, 47 MB | 39, 41, 40 MB |
| Apps only | 12 MB | 48, 46, 46 MB | 40, 40, 41 MB |

Two panes in one process, footprint in MB (single readings, one run each):

| run | before | first pane open | second pane open | 10 s after close | reopen | 10 s after second close |
|---|---|---|---|---|---|---|
| Apps then Keybinds | 12 | 48 | 53 | 44 | 52 | 45 |
| Keybinds then Apps | 12 | 49 | 56 | 45 | 51 | 47 |

General was measured only inside the main run: switching from Apps to General read 56 MB both times, so it added nothing beyond the 3 MB noise.

## CPU (60 s windows, all with the 5 s input; none is idle)

| window | process state | CPU time start to end | delta | share of one core (about 61 s) |
|---|---|---|---|---|
| Closed, never opened (twice, two processes) | fresh | 0.16 to 0.16 s, 0.16 to 0.16 s | 0.00 s, 0.00 s | 0.00% |
| Open on Keybinds, after visiting all panes | main run | 0.98 to 1.05 s | 0.07 s | about 0.11% (wall time not logged) |
| Open on Keybinds, after Apps then Keybinds | System Events running | 0.80 to 0.88 s | 0.08 s | about 0.13% |
| Open on Keybinds, one pane only | System Events quit before the window | 0.75 to 0.84 s | 0.09 s | about 0.15% |
| Closed, after three cycles | main run | 1.86 to 1.91 s | 0.05 s | about 0.08% |
| Closed, after one open and close | System Events running | 0.97 to 1.02 s | 0.05 s | about 0.08% |

`hyprctl perf` event counts (focusChanged, windowSuspended, monitorsChanged, windowTitleChanged) did not change inside the windows where they were logged.

Where the CPU goes (`sample`, 15 s, 1 ms interval, main thread only; the other threads' call graphs were not read in full):

- Open on Keybinds: 12,434 main-thread samples, 12,417 waiting in the run loop, 15 in run loop sources. Of those 15, 14 are inside `CopyAttributeValue` calls that answer accessibility attribute requests from another process.
- Closed after one open: 12,065 samples, 12,051 waiting, 10 in run loop sources, 9 of them accessibility attribute requests.
- The requesting process was not identified. It was not System Events: the open sample ran with System Events quit (`pgrep` found none), and the CPU delta there was 0.09 s, the highest of the open windows.

## Flags

- Budget with one pane per process: met. Keybinds only opens at 47 to 48 MB (budget 49) and closes at 39 to 41 MB (budget 45). Apps only opens at 46 to 48 MB and closes at 40 to 41 MB.
- Budget after visiting two or three panes in one open window: missed. Open reads 53 to 59 MB (budget 49). Closed 10 s later reads 44 to 49 MB (budget 45; 45 is at the limit). Once a second pane has been shown the process keeps the extra footprint: later opens on Keybinds alone read 55 MB and later closes read 48 MB, against 47 to 48 and 39 to 41 for a process that only ever showed Keybinds.
- What the extra footprint is, as far as it was measured: in one process, `heap` after close counted 14.0 MB of live objects with the Apps pane only and 15.5 MB after Keybinds was shown as well (+1.5 MB: the Objective-C method cache, Swift metadata and dictionaries), while `footprint` rose from 41 to 45 MB. A `footprint` category listing from two different processes (Apps only closed, 41 MB; two panes closed, 47 MB) shows Malloc Small at 30 MB and 36 MB. The live objects do not account for the rise; this doc makes no claim about what does. No Settings model or view class was searched for in the two heap dumps beyond the totals above, and this doc makes no leak claim.
- CPU: not confirmed. No window was idle. With the 5 s input, open on Keybinds read 0.07 to 0.09 s per 60 s (about 0.11% to 0.15%, against the budget of 0.1%), and closed after Settings had opened once read 0.05 s (about 0.08%). Never-opened read 0.00 s. The earlier "0.13 to 0.15% with input" result reproduces. Whether open Settings is below 0.1% on an idle Mac is not known; the owner should re-run with no input source. The samples show the busy time is answering accessibility requests from another process, not Settings work.
- Window count: 3, not about 10. The memory rows are not confirmed at ten windows.

## Cuts tried

Cut tried: call `malloc_zone_pressure_relief(nil, 0)` one second after the Settings window closes, to return freed pages. Measured on "Keybinds then Apps" (footprint MB, single run): closed 46, reopen 53, closed 45, against 45, 51, 47 without it. No gain beyond noise, so the change was reverted (nothing of it is committed). No other cut was tried. Task 5 already measured and kept or dropped the icon, picker and Form cuts.

## Re-run

The owner should repeat the memory rows with about ten windows open and the 5 s input source off (or a window count and idle check that pass), on a fresh process, reading `footprint <pid>` next to `hyprctl perf`, once on a single pane and once after visiting all three panes.
