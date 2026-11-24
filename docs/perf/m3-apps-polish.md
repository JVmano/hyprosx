# M3 memory and CPU baseline

Measured 2026-11-24 on macOS 27.2.1 (build 26B131), Mac16,1 (M4 MacBook Pro, 16 GB), one 5120x1440 display. Build 9f80518, installed with `scripts/build-app.sh --install`. The measured process was a fresh HyprOSX (pid 60264) started 30 s before the first reading, with the first reading before Settings had ever opened.

## Conditions

- Windows: 5 in `hyprctl clients` (Slack, Ghostty and Zen tiled on workspace 1; Zed and Claude floating). The spec 1 target assumes about ten, so the memory rows come from half that load. `hyprctl perf` reports "tracked apps: 10", which counts apps, not windows. Per-window memory is small, so the gap should not move the numbers much, but the owner should re-run with ten windows to confirm.
- Idle check: seconds since the last keyboard or mouse input (`ioreg -c IOHIDSystem`, `HIDIdleTime`). Both 60 s CPU windows below ran with no input at all: the counter grew from 126 s to 187 s in the first window and from 32 s to 93 s in the second. Both readings are idle.
- RSS is the resident memory from `hyprctl perf`. Physical footprint is from `footprint` and `vmmap --summary`; the two tools agree within 0.5 MB. Spec 1 judges memory on physical footprint.
- Memory rows are the median of five readings 14 s apart over 60 s.
- Settings was opened and closed with System Events (status item press, then the menu item "Settings…", then the window's close button). Each reading came 3 s after open or 10 s after close.

## Numbers

| measure | result | target |
|---|---|---|
| Physical footprint, before Settings ever opened | 13 MB (all five readings) | below 50 MB |
| RSS, before Settings ever opened | 65.8 MB median (range 65.2 to 65.8) | below 50 MB |
| CPU over 60 s, before Settings | 0.20 s to 0.21 s: 0.01 s (about 0.02%) | below 0.1% |
| Physical footprint, Settings open (cycle 1, 2, 3) | 44, 44, 44 MB (vmmap 43.7, 44.0, 44.0) | - |
| RSS, Settings open (cycle 1, 2, 3) | 118.2, 116.0, 115.9 MB | - |
| Physical footprint, 10 s after close (cycle 1, 2, 3) | 40, 40, 40 MB (vmmap 39.5, 40.4, 40.3) | below 50 MB |
| RSS, 10 s after close (cycle 1, 2, 3) | 116.5, 113.6, 113.2 MB | below 50 MB |
| Physical footprint, after the three cycles, 60 s idle | 40 MB (all five readings); vmmap 39.6 MB, peak 44.1 MB | below 50 MB |
| RSS, after the three cycles, 60 s idle | 111.7 MB median (range 111.7 to 112.0) | below 50 MB |
| CPU over 60 s, after the three cycles, Settings closed | 1.07 s to 1.08 s: 0.01 s (about 0.02%) | below 0.1% |
| AX calls and errors since launch (uptime 305 s) | 29 calls, 0 errors | - |
| Frames written and skipped | 29 written, 20 skipped | - |

CPU time in `hyprctl perf` has a resolution of 0.01 s, so each 60 s delta of 0.01 s means between 0.00 and 0.03% of one core. Both windows are well under 0.1%.

`hyprctl perf` p95 per app (AX write time, since launch, read at uptime 108 s):

| app | average | p95 |
|---|---|---|
| Ghostty | 7.77 ms | 37.76 ms |
| Zen | 1.11 ms | 1.11 ms |
| Slack | 1.07 ms | 1.07 ms |
| Finder | 0.00 ms | 0.00 ms |
| WhatsApp | 0.00 ms | 0.00 ms |

The process had written only 29 frames at that point, so Zen and Slack have one sample each and their p95 equals their average. Only Ghostty has enough samples for the p95 to mean anything. These numbers are not comparable with the M1 and M2 tables (different uptime, different window mix).

## Flags

- Physical footprint: under 50 MB in every reading. Before Settings it is 13 MB. After Settings has opened once it is 40 MB at rest and 44 MB while the window is open (peak 44.1 MB). The headroom after Settings is about 10 MB.
- Idle CPU: under 0.1% in both 60 s windows, on a Mac with no input during the window. Not flagged.
- RSS: over 50 MB in every reading. It is 65.8 MB before Settings and 111.7 MB after, so the RSS figure from `hyprctl perf` does not meet "below 50 MB". This is flagged. Spec 1 is judged on footprint, but the RSS number from `hyprctl perf` will keep reading above 50 MB, even with Settings closed, once Settings has opened once.
- Window count: 5, not about 10. The memory rows are not confirmed at ten windows.

## Why RSS is far above the footprint

RSS counts every resident page mapped into the process, including clean, file-backed framework pages that live in the dyld shared cache and are shared with other processes. Footprint counts only the memory the process owns and dirties (heap, data, caches). After the first Settings open the gap is about 72 MB (111.7 MB RSS against 40 MB footprint). The `vmmap` summary after the three cycles shows where the shared part sits: 35.0 MB resident in `__AUTH_CONST` and 17.0 MB in `__DATA_CONST`, both clean framework data, with 417.5 MB of read-only library pages mapped and resident across the process. Opening Settings loads SwiftUI and its dependencies, which pulls most of those pages in. Before Settings the gap is 53 MB (65.8 MB against 13 MB), which is AppKit and the Accessibility stack.

The footprint rise from 13 MB to 40 MB is mostly dirty malloc pages (28 MB in `Malloc Small` after the close, against 7 MB before Settings) plus about 1.2 MB of CoreUI image data for the symbols. Task 7 checked that no HyprOSX Settings object survives a close (`heap` and `leaks` show none), so the 27 MB is framework caches and freed pages the allocator keeps, not a leak. It does not grow with each cycle: the footprint after close was 40 MB in cycles 1, 2 and 3, and RSS fell from 116.5 MB to 113.2 MB.

## Re-run

The owner should repeat the memory rows with about ten windows open and Settings closed, on a fresh process, and read `footprint <pid>` next to `hyprctl perf`.
