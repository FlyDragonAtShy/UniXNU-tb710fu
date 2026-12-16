# Battery and charging

The desktop build reports its internal battery and power source through ADSP / PMIC GLINK.
See [STATUS.md](../STATUS.md) for the hardware baseline. The original bring-up notes follow the energy mode instructions.

| Piece | State |
|---|---|
| Battery-manager message codec | implemented, host checks pass (`scripts/check-tb710fu-power-host.py`) |
| `IOPMPowerSource` provider (capacity, charging, adapter details) | implemented, compiled by `build-tb710fu-power.py` |
| PMIC GLINK transport to the ADSP | running on the desktop build, confirmed by the internal battery in `pmset -g batt` |
| Charging itself | the PMIC/DSP firmware's; this package never enables or disables charging |

## Native energy modes (experimental, PL181)

On macOS 27.3 (26C5035r), publishing both IOPM features alone still leaves the TB710FU model
ineligible. The optional desktop ADT profile changes the root `model` to `Mac14,6` system-wide.
Applications and system services may use that value. The board identity under `/product`, serial,
compatible list, interrupt controller and all child nodes stay unchanged. Keep the original desktop
ADT and a verified matching boot image pair for recovery.

Prepare the sidecar before packaging, using explicit paths to the existing desktop ADT and the output.

```sh
python3 tools/adt_desktop_identity.py --adt "$desktop_adt" --energy-mode-compat --out "$energy_adt"
python3 tools/verify/verify_adt.py --baseline-adt "$desktop_adt" --adt "$energy_adt" --require-model Mac14,6 --json-out "$report"
```

Boot the kernel with the new governor and this sidecar. On the tablet, run
`bash tools/tb710fu-controls/install-power-mode.sh`. The launch daemon reads the active
`LowPowerMode` value on startup, preference changes and power-source notifications. Only root
can update `kern.tb710fu_power_mode`. The kernel starts in Automatic.

| System mode | pmset powermode | CPU interaction hold | GPU interaction floor | Lit-screen idle GPU sampling |
|---|---:|---:|---:|---:|
| Low Power | 1 | 120 ms | 422 MHz | 40 ms |
| Automatic | 0 | 240 ms | 578 MHz | 16 ms |
| High Power | 2 | 400 ms | 629 MHz | 8 ms |

The floors apply during active interaction with successful GPU power negotiation. Thermal limits
take precedence. Low Power also limits CPU peaks, DDR votes and the GPU ceiling (680 MHz).
Screen-off traffic gets no GPU interaction boost. Automatic and High Power recognize six successive
busy samples in the same performance domain even if no window is drawing.

Inspect both saved preferences with `pmset -g custom` and the active one with
`/usr/local/bin/tb710fu-power-mode --status`. A mismatch returns 2. The B-slot test verified
all three AC selections through `pmset -c`, with matching kernel values, and independent battery
preference storage while plugged in. Both menus in System Settings > Battery > Energy Mode were
also exercised through Accessibility. An already open pane can display an old selection after
command-line changes. Check the active value with `--status`. Physical unplug and battery endurance
still need separate checks. The bridge uses a weak-imported IOKit function. Recheck it after OS updates.

For rollback, return both sources to Automatic, unload the service with
`sudo launchctl bootout system/com.tb710fu.power-mode`, and remove its installed plist from
`/Library/LaunchDaemons` and binary from `/usr/local/bin`. Restore the verified previous
`vendor_boot_b` and `vbmeta_b` pair to revert the model and governor. Preserve the original slot backups.

## CPU governor submission window (experimental, PL184)

The CPU governor now checks the most recent unconsumed submissions for a pair
within 24 ms or four in less than 250 ms. For observations at 0, 100 and 112 ms,
the last pair qualifies at 112 ms. PL183 measured from 0 ms and missed the pair.
Each trigger consumes the window. Mode changes and screen-off samples clear it.
Fence counts are observed in batches, so two submissions seen in one poll count
as a pair even if the actual submission times are unknown.

Run `c++ -std=c++14 tests/tb710fu-submit-window.cpp -o /tmp/pl184 && /tmp/pl184`
on a host. The test compares the first trigger across 100,000 synthetic sequences
of six submissions. Earlier detection can raise L3 and DDR demand more often.
Measure frame intervals, temperature and power against PL183 on the same device
before drawing performance or battery conclusions.

### Repeating the Metal burst test

On the tablet, build the test once and use that executable for both kernels.
Use AC power, automatic mode and a lit, idle display. Wait for login tasks to
settle. Leave the tablet untouched during capture.

```sh
clang -fobjc-arc -O2 -Wall -Wextra -Werror -framework Foundation -framework Metal \
  tests/tb710fu-submit-burst.m -o "$HOME/burst"
```

From a host with pyserial and SSH access, pass the path on the tablet. Give
each run a new filename. Omit the options to reanalyze an existing capture.

```sh
python tests/measure-tb710fu-submit-burst.py run.jsonl \
  --host "$TABLET" --port "$CDC_PORT" --binary "$REMOTE_BURST"
```

Each trial submits three 1 MiB Metal fills, waits for completion and checks
the first byte. The host requests CPU votes about 175 ms after the first fill.
A hit means all four domains meet the automatic interaction floors in that
snapshot. Other CPU work can also raise these votes. Use the spaced pattern
as a negative control and the early pair as a positive control. Reject runs
with high background activity. The analyzer excludes samples outside 135–235 ms,
missing telemetry, GPU faults, CPU thermal caps and fence counts inconsistent
with three isolated completions.

### PL184 on-device results

On AC in automatic mode at 144 Hz, the same Metal binary ran 15 trials per
pattern per kernel. The median sample time was about 176 ms. GPU temperature
was 44.4–46.7 °C on PL183 and 45.9–47.5 °C on PL184. The last column shows
the median frequency vote for the prime CPU domain, truncated to whole MHz.

| Intended offsets (ms) | PL183 hits | PL184 hits | PL183 → PL184 d2 (MHz) |
|---|---:|---:|---:|
| 0, 100, 112 | 0/15 | 15/15 | 1478 → 2169 |
| 0, 56, 112 | 0/15 | 0/14 | 1478 → 1478 |
| 0, 12, 112 | 15/15 | 15/15 | 2169 → 2169 |

One PL184 spaced sample arrived at 246.8 ms and fell outside the window.
An earlier PL184 run during login activity reached 70.5 °C and had 6/15 hits
in the spaced control. It is retained separately as a contaminated run. These
snapshots verify the frequency response to the late pair. They do not measure
the exact activation time or establish a frame-rate or battery-life gain.

The PL184 automatic-mode desktop run averaged 143.81 FPS scrolling, 134.22 FPS
switching windows and 69.25 FPS under 75 s of heavy load. Rates use DPU retire
counts inside each phase, trimming 0.65 s at both ends. Peak sampled GPU
temperature was 84.1 °C with zero faults in 95 reports. Three PMIC observations
after 25 s of heavy load gave an estimated 11.51 W (USB minus signed battery
power). These are single-run results on AC. The historical PL182 run averaged
69.11 FPS under load at an estimated 11.18 W with a different starting temperature.

The full 12 s scroll phase had 13 display-link intervals over 25 ms on the first
run and zero on repeat (p99 18.919 ms and 7.334 ms respectively). Retain both
results. The trimmed DPU average does not exclude startup stalls, and the
cause of the first-run spikes remains open.

## Scroll onset and heavy-load callback cadence (PL185)

PL185 uses the running PL184 kernel and NativeMetal. Only the test application
changes. On the tablet, run the following commands separately in a GUI session.
Allow the tablet to cool back to a similar idle temperature between runs.

```sh
bash tests/run-tb710fu-desktop-load.sh --scroll-only
bash tests/run-tb710fu-desktop-load.sh 75
bash tests/run-tb710fu-desktop-load.sh 75 --half-rate
```

The first command ends after 12 seconds of scrolling. All three runs report
intervals starting in the first two seconds separately from the rest of the
scroll. For the first 16 gaps over 25 ms in each region, `STALL` reports the
preceding callback body and time outside it. The latter includes framework and
scheduling time. It cannot identify a kernel stall by itself. Timing records
are printed after the phase so the output does not block scrolling.

The final command asks CADisplayLink for half the screen maximum during phase 2
only. The three CPU workers and eight layers stay active. The `late` threshold
is 1.5 requested periods. The absolute `over25` threshold stays at 25 ms.
Verify the observed callback rate and hardware vsync independently.

For host analysis, save one workload log and a CDC TSV per run. Each TSV line
has the tablet Unix time in seconds, a tab and one complete CDC output line.
Use a common query timestamp for all lines of a single response. Capture
`disp`, `power` and `gpu` about every 1.2 seconds, with a clock calibrated over
an established SSH channel. Run `python tests/analyze-tb710fu-desktop.py run.log run.tsv`.
The analyzer trims 650 ms from each phase boundary for counter deltas. Power
estimates use complete, distinct AC cycles whose acquisition time falls at
least 25 seconds into the heavy phase and before the final 650 ms.

In the original PL184 run, 90 retirements occurred across 172 vsyncs between
0.39 and 1.59 s after scrolling started. Four new 12 s launches in an already
logged-in session each delivered 143.95 callbacks/s and no gaps over 25 ms.
The maximum onset interval was 7.489 ms. Only the fourth run captured display
counters at high resolution. It measured 142.41 swaps/s in the first two
seconds and 143.35 thereafter. The original outlier remains unexplained.

### Paired 75-second heavy runs

On AC in automatic mode, full rate ran first. After cooling, the same workload
ran with only the phase 2 callback request halved. Both runs used the same
PL184 kernel UUID `5ED3D718-4A2A-32C4-9F79-B0CECAFAE624`.

| Requested Hz | Callback Hz | Vsync Hz | DPU FPS | GPU busy | GPU start → peak °C | Estimated W | PMIC samples |
|---:|---:|---:|---:|---:|---:|---:|---:|
| 144 | 143.94 | 143.94 | 69.76 | 99.57% | 67.4 → 83.7 | 11.363 | 3 |
| 72 | 71.97 | 143.95 | 69.72 | 99.61% | 68.1 → 84.1 | 11.242 | 2 |

Halving the callback request reduced the number of measured intervals from
10,796 to 5,399 while completed swaps stayed within 0.04 FPS. The GPU remained
saturated. All 123 heavy-phase GPU fault reports were clear. One pair and five
PMIC readings cannot establish a power saving. Keep the reduced callback rate
opt-in for this workload. No system-wide refresh or governor change was made.

## A750 WindowServer composition (experimental, PL186)

PL186 keeps the PL184 kernel, ADT, display cadence and power policy. The B-slot
NativeMetal executable has CDHash `ffa7d625090691685d37ba5dc48903353ca9e9b1`.
The new driver was built locally for arm64e, packaged with its trust cache and
verified after boot. The paired B images passed AVB and readback checks.

The PL185 full-rate run completed 69.75 GPU fences/s and 69.76 display
retirements/s. Five separate WindowServer timestamp samples placed over 99%
of GPU time in pass 03, a 3200×2000 linear BGRA8 load/store pass with
474–486 draws. The pass contained framebuffer fetches without a pass-wide
feedback flag. Patch `0017-a750-scope-linear-fetch-order.patch` keeps the
ordered prologue and switches primitive ordering only when a pipeline bind
changes whether the shader reads the framebuffer. It preserves fetch barriers
and descriptor loads. Explicit feedback, depth, MSAA, layered rendering,
resolves, multiple targets, UBWC and GMEM stay on their existing paths.

### Checks

- In a disposable patched NativeMetal source tree, apply the test-only
  `tests/tb710fu-metal-fetch-pm4.patch` and run the PM4 test executable with
  `--tb710fu-fetch`. It checks the ordered → ordinary → ordered → ordinary
  register sequence, duplicate binds and fallbacks for explicit feedback,
  clear, absent fetch, A740 and depth. The original full suite fails on
  the 1024-byte fill split on both drivers. In separate test trees, the
  full suite passed ASan/UBSan on both drivers with five fixture updates from
  `UniXNU/NativeMetal@aaaa1f9b3eea57bfb38d30433fcd37c8b524a5e9` covering
  fill splitting, R8 and A8 UBWC, barrier coalescing and memoryless depth.
  These fixture updates are outside the driver patch series.
- Build `tests/tb710fu-metal-fetch.m` with
  `clang -arch arm64e -fobjc-arc -O2 -framework Foundation -framework Metal -framework IOKit -framework IOSurface tests/tb710fu-metal-fetch.m -o fetch`.
  Pass the absolute path to the NativeMetal executable as the only argument.
  The test checks driver identity and every pixel after alternating writes,
  color reads and scissored overwrites. The old, staged and installed drivers
  each passed all 38,400,000 comparisons.
- NativeMetal pass timestamps force a wait. Collect them separately from
  the PL185 frame-rate runs. Median pass 03 time fell from 14.093 ms
  (5 samples) to 10.227 ms (6 samples). The latter submissions contained
  nine extra small passes, so compare the matching pass only. A separate
  A–B–B–A microbenchmark with 480 overlapping draws and two color reads
  measured 7.845 ms and 7.571 ms respectively (16 timestamps per driver).

### Sustained desktop results

The two PL186 runs used the same PL185 application and script hashes, the
144 Hz request, AC power and automatic mode. Profiling was off. Each heavy
phase lasted 75 seconds. DPU FPS uses the display retirement counter. Mean
GPU wait is the change in scanout `waitus` divided by the change in `gpuwait`.
The last column counts application callback intervals over 25 ms.

| Run | DPU FPS | GPU wait (ms) | GPU busy | Mean MHz | Start → peak °C | Estimated W | >25 ms |
|---|---:|---:|---:|---:|---:|---:|---:|
| PL185 full | 69.76 | 14.300 | 99.57% | 903.0 | 67.4 → 83.7 | 11.363 | 0 |
| PL186 first | 78.73 | 10.246 | 81.21% | 869.6 | 72.8 → 84.5 | 12.492 | 2 |
| PL186 repeat | 77.50 | 10.062 | 79.26% | 859.6 | 74.0 → 84.9 | 12.363 | 23 |

Display throughput increased 11.1–12.9%. All 124 heavy-phase GPU fault
reports were clear. One intermediate fence reading on the repeat had its
validity flag clear. The display counter continued to advance. WindowServer
kept the same PID. The repeat averaged 79.18, 78.38 and 74.96 FPS across
successive 25-second windows. The GPU ran at 834 MHz in the last window.
Callback p99 rose from 7.389 ms to 7.920 and 13.813 ms. The gain in throughput
does not establish better frame pacing. Capture CPU submission and presentation
timestamps together before attributing the remaining gaps to a specific stage.

PL185 ran with a full battery. PL186 ran at about 31% with changing battery
current, higher initial temperature and background activity after boot. Each
power estimate uses only three PMIC cycles. The measurements do not isolate
the driver's effect on power or temperature.

## Single-ring NativeMetal status page (experimental, PL188)

PL187 tested sending only the screen scissor packet for a changed rectangle
with an otherwise identical A750 viewport. Over four runs per driver, the
median synchronous frame time for 480 small rectangles fell from 879 to
856 µs. With 500×300 rectangles it was 8.479 and 8.480 ms. This experiment
stayed out of the installed driver.

PL188 changes only the A750 kernel build's view of
`UniXNU/Adreno740@fabdf173f4de125f4e5d09c961539658694e95f6`. The B-slot
kernel UUID is `DCEC2952-48F8-31D9-B0E4-A5A137D916D8`. The PL186 Metal
executable, trust cache, GPU addon, ADT and display policy are unchanged.

In single-ring mode the ring assigns the fence number. The preemptive path
also updates `fence_issued_`. The old software status snapshot started from
that second counter even on a single ring. During 328 submissions on PL186,
the ring completion counter moved from 52,508 to 52,836 while the global
issued and retired fields stayed at zero across all 11,585 stable reads.
NativeMetal could not use those fields to confirm a completed wait.

The build now takes the issued number from ring 0 when there is exactly
one ring. The existing active-job scan still holds back the completion
prefix until the software release and imported write acquisition finish.
The two-ring path, interrupt handling and timeout rules are unchanged.

### Reproduction

On an arm64 Mac, run
`bash tests/run-tb710fu-fence-status.sh "$ADRENO740" "$UNIXNU/kits" "$GENERATED_SUBMIT_CPP"`.
The last argument is the generated `NativeAdrenoSubmit.cpp` from the board
build. The script applies the test patch to a temporary copy of the pinned
Adreno740 test and links the generated source with the host fixtures. The old
source fails the first new assertion during deferred retirement. The new
source passed the pending, partially retired and fully retired cases and
the upstream suite, including two-ring inversion and recovery simulations.

On the tablet, build the reader with the pinned Adreno740 headers and run
it separately from the uninstrumented desktop benchmarks.

```sh
clang++ -std=c++20 -arch arm64e -O2 -Wall -Wextra -Werror -I"$ADRENO740" \
  -framework IOKit -framework CoreFoundation tests/tb710fu-fence-status.cpp -o sample
./sample 6 > fence-trace.txt
python3 tests/analyze-tb710fu-fences.py fence-trace.txt
```

The reader maps the read-only STAT page and checks the sequence before and
after each read. It reports global software transitions across all clients.
The analyzer rejects inconsistent or discontinuous traces, including stalls
across a suspend or recovery epoch. It estimates intervals from the midpoints
of consecutive observation windows, using only isolated queue transitions.
Very short gaps can be missed. These data cannot identify a particular
process or provide GPU hardware start and stop times.

### On-device measurements

The six pixel trials and 322 mixed batches produced 328 submissions. On PL188,
all 11,240 stable reads agreed with the ring. All 328 submissions and all 328
completions were observed separately, with no pending work at the end. The six
trials had zero mismatches in 38,400,000 pixel comparisons.

In a separate 24-second sample during desktop load, the global counters
advanced by 1,851 submissions and 1,851 completions. One job was pending at
each endpoint. Of 3,607 observed transitions, 94 contained combined or missed
events. For isolated transitions, median submission to software completion
was 10.621 ms (1,643 intervals). The median empty-queue interval was 2.523 ms
(1,746 intervals). The median observation window was 0.637 ms. The two
samples cover different subsets of events. The empty interval includes
software scheduling and presentation pacing and is not a direct measure
of recoverable GPU time.

### Uninstrumented 75-second heavy phase

The same PL185 workload ran on AC at 144 Hz in automatic mode. The first
row is the installed PL186 driver and kernel remeasured before flashing.
Calls per fence uses the ratio of the global Metal call rate to the valid
GPU completion rate. It includes calls other than waits.

| Run | DPU FPS | GPU wait (ms) | Calls/fence | Mean MHz | Heavy start → peak °C | Callback p99 (ms) |
|---|---:|---:|---:|---:|---:|---:|
| PL186 recheck | 86.30 | 9.940 | 2.012 | 886.3 | 66.2 → 84.5 | 7.625 |
| PL188 first | 78.11 | 10.179 | 2.020 | 855.1 | 68.9 → 84.5 | 7.744 |
| PL188 repeat | 79.26 | 10.296 | 2.012 | 857.8 | 72.8 → 84.9 | 7.599 |
| PL188 after cooling | 79.69 | 10.288 | 2.014 | 869.6 | 68.1 → 84.5 | 7.662 |

All 185 PL188 heavy-phase fault reports were clear. The mean time from
display validation to flip was 10.260–10.371 ms, including the fence wait.
WindowServer kept the same PID throughout the tests. No on-device fault
recovery or suspend cycle was induced.

The completion reporting fix passed its correctness checks. It did not
reduce calls per fence or raise sustained FPS. PL188 was 7.7–9.5% below the
single pre-flash recheck, close to the earlier PL186 results of 77.50–78.73
FPS. During the first 25 seconds of the cooled run and pre-flash recheck,
both sampled 903 MHz but delivered 81.77 and 88.02 FPS respectively.
Clock rate alone cannot explain the gap. Session state and thermal history
were not identical across boots. Keep this change experimental pending a
matched comparison before attributing the difference to the kernel.

## A750 linear composition in GMEM (experimental, PL189–190)

The PL188 recheck on AC at 144 Hz retired 78.32 frames/s over the heavy
phase, with 10.216 ms per GPU wait and a peak of 84.5 °C. Seven separate
WindowServer samples placed the 475–487 draw main pass in SYSMEM at a
median 9.943 ms. PL189 replayed a synthetic mix of 480 scissored draws
and two framebuffer reads. At 2.25 screens of accumulated scissor area,
tile replay cost more than SYSMEM. At 4.5 screens it cost less. Increasing
the read count to 240 erased the advantage even at 11.25 screens.

PL190 changes the pre-VSC cost decision in `0018-a750-gmem-linear-composition.patch`.
It keeps the existing non-VSC GMEM recorder for eligible framebuffer reads.
The pass must have a single aligned 5–6.4 MP linear BGRA8 load/store target,
one sample, 5–10 active tiles, at most 10 total tiles, 128–512 direct draws,
and at most 16,384 input vertices including instances. The minimum summed
scissor area is five screens through 32 fetch barriers and ten screens
through 96. Wider scissors can overestimate actual pixel coverage and make
replay slower on small geometry. The existing replay, alias, capacity and
synchronization checks still apply. The PL188 kernel, device tree, clock
policy and temperature limits are unchanged.

### Reproduction and isolated results

Use LF line endings for the PM4 test source when applying patches in WSL.
Apply `tests/tb710fu-metal-fetch-pm4.patch` followed by
`tests/tb710fu-metal-composition-pm4.patch` to a disposable patched driver
tree. Run the PM4 test with `--tb710fu-fetch` for the PL186 sequence checks
and 13 PL190 routing cases. The full ASan/UBSan run used the same five
upstream test fixture updates described under PL186.

Build `tests/tb710fu-metal-composition.m` with the PL186 compiler flags
and frameworks, naming the executable `composition`.
Run `./composition ABSOLUTE_DRIVER_PATH MODE NEW_OUTPUT_FILE` in separate
processes for each driver. Set `NATIVE_ADRENO_METAL_FORCE_PUBLISH=1`
only for the standalone staged driver process. Compare the two 25,600,000-byte
outputs with `cmp`. All nine seeded images matched. Omit the output file
and set `NATIVE_METAL_PROFILE_PASSES=1` for 242 submissions with GPU
timestamps. The table gives median times for the 480-draw pass alone
from six timestamp samples per mode and driver.

| Mode | PL186 driver (ms) | PL190 candidate (ms) | Candidate path |
| --- | ---: | ---: | --- |
| mixed | 7.608 | 3.686 | GMEM |
| gradient | 7.554 | 3.833 | GMEM |
| opaque | 5.154 | 3.664 | GMEM |
| half | 3.939 | 2.723 | GMEM |
| fetch-16 | 7.495 | 4.140 | GMEM |
| fetch-240 | 8.243 | 8.239 | SYSMEM |
| tiny | 0.112 | 0.128 | SYSMEM |
| no-fetch | 2.256 | 2.253 | GMEM+VSC |
| local | 1.943 | 1.944 | GMEM |

### Installed B-slot checks

The PL188 boot, vendor boot and vbmeta backups matched the previous
receipt. Both new B images passed AVB and readback. Both GPT copies
retained A at `0x73` and restored B retries from `0x17` to `0x27`.
After reboot the installed executable matched SHA-256
`d67fb37e8822c45e758f99061702f40c0ecdb80d3ee0ff2ac12cbc06dc9ab7db`
and CDHash `f90ab2a1e0d41ee9bcfe1fe7b48e5386a698d214`. The six PL186
pixel checks passed. Each of the nine seeded result digests and changed
pixel counts matched the pre-flash reference.

WindowServer selected ten-tile GMEM in all seven matching pass 03 samples
after reboot (486 draws, 3200×2000, two barriers, median 8.233 ms).
The median fell 17.2% relative to the seven SYSMEM samples. Other passes
in the submission varied across boots. The comparison excludes a 149-draw
pass 00 captured during the transition out of the workload.
After the two sustained runs, eight more samples with 13 passes per
submission matched the pre-flash pass count. Pass 03 again used ten tiles
and 486 draws, with a median of 8.162 ms (17.9% lower than PL188).

The PL185 workload ran separately with pass profiling off, automatic power
mode, AC and 144 Hz. FPS uses display retirements. GPU wait uses the
change in cumulative wait time divided by the change in wait count.

| Run | Heavy FPS | Last 25 s FPS | Wait (ms) | Mean MHz | Heavy start → peak °C | Scroll FPS | Switch FPS | Activation p50 (ms) |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| PL188 recheck | 78.32 | 74.90 | 10.216 | 880.4 | 69.3 → 84.5 | 140.35 | 133.71 | 21.90 |
| PL190 first | 99.67 | 97.27 | 8.606 | 903.0 | 70.5 → 82.6 | 143.91 | 130.09 | 43.92 |
| PL190 repeat | 97.05 | 96.84 | 8.609 | 903.0 | 69.3 → 82.6 | 139.27 | 128.52 | 45.81 |

The heavy phase gained 23.9–27.3% in display FPS and cut average GPU
wait by 15.7–15.8%. Calls per fence stayed near 2.01. Both runs held
903 MHz on sampled intervals, 2.6% above the baseline mean. Frequency,
background activity and differences across boots limit attribution.
All 123 heavy-phase GPU fault samples were clear. WindowServer kept
the same PID and the completed fence caught up with the submitted fence.

Application activation was slower on this boot. All 20 switches completed
in each run. The activation metric measures time to observe the new
frontmost PID on a display callback. Mean GPU waits while switching were
2.782 ms before and 2.907 and 2.778 ms after. In six separate switching
samples, no 3200×2000 pass exceeded 96 draws, below the new 128-draw
threshold. Those samples cannot rule out other frames or identify the
source of the delay. Keep PL190 experimental pending a switching recheck.

## A750 viewport reuse (experimental, PL191)

PL191 targets CPU time spent emitting the same viewport registers every
time the screen scissor moves. The earlier PL187 experiment covered
SYSMEM only. PL190 also records GMEM draw bodies for tile replay.
Patch `0019-a750-reuse-viewport.patch` uses the existing per-pass state
cache on both paths. The first viewport in each body is emitted in full.
Subsequent updates compare all bytes outside the four scissor coordinates.
If they match, the validated screen scissor packet is sufficient. An
identical full payload still takes the existing complete deduplication path.

Reuse requires one slot-zero viewport and one color target on A750.
Depth, stencil, binning, multiple viewports and A740 keep full updates.
The change preserves segment budgeting, clip validation, framebuffer
read barriers, submission order and fence handling.

### Checks and CPU measurements

Start with the PL186 and PL190 PM4 test patches described above. Apply
one of the following test patches in each disposable tree.

- `tests/tb710fu-metal-viewport-pm4.patch` checks the new path with
  `--tb710fu-fetch`. The ten-tile replay issued ten viewport updates and
  all 4,800 expected screen scissor positions. SYSMEM cases include empty
  and invalid scissors, depth, guardband, clip flags, z range, duplicates
  and A740. The full ASan/UBSan suite used the PL186 fixture updates.
- `tests/tb710fu-metal-emit-bench.patch` times the borrowed in-process
  emitter on the tablet. Link the same test object against each build's
  `libpm4_a740.a` and run with `--tb710fu-fetch` and assertions enabled.
  The last output field on the BENCH line is thread CPU microseconds per
  emission averaged over 2,000 iterations after 300 warmups. The batch
  contains 480 draws and two fetch barriers. No GPU work is submitted.

Across six alternating runs per build, median emission CPU time fell
from 111.86 to 75.98 µs. Secondary command storage fell from 19,518 to
6,585 dwords. Both builds used 1,883 primary dwords and 70 patch entries.
Repeating with the standalone benchmark patch and an explicit arm64e
macOS 27.0 target gave 120.17 and 80.76 µs respectively.
Nine seeded images matched byte for byte. The six PL186 pixel checks
passed and all nine profile cases retained their PL190 rendering paths.

For the GPU test, apply `tests/tb710fu-metal-submit-bench.patch` to a
copy of the PL190 composition fixture. Use the same build flags and
driver arguments as PL190 with profiling disabled and no output file.
Each driver ran four times in ABBA BAAB order.
After 42 warmup frames, each process measured 320 frames. The table
uses the median of the four run medians. Submission spans the driver's
`kernelStartTime` through `kernelEndTime`. Total includes encoding,
commit and waiting for completion. Timings are in microseconds.

| Mode | PL190 submit | PL191 submit | PL190 total | PL191 total |
| --- | ---: | ---: | ---: | ---: |
| tiny | 392.00 | 311.85 | 916.44 | 819.48 |
| mixed | 332.27 | 329.42 | 4,471.02 | 4,506.38 |
| local | 258.36 | 224.75 | 2,765.32 | 2,614.23 |
| no-fetch | 542.96 | 440.00 | 3,307.11 | 3,106.42 |

The mixed run had substantial variation. Process CPU time per frame
rose from 1,008 to 1,122 µs there, including encoding and worker threads.
The isolated emitter savings do not imply a uniform whole-process gain.

After the reboot and desktop runs, repeat the comparison in BAAB ABBA
order with PL191 installed and PL190 loaded from its staged bundle.
Driver identity and final pixel digests were checked in both directions.

| Mode | PL190 submit (µs) | PL191 submit (µs) | PL190 total (µs) | PL191 total (µs) |
| --- | ---: | ---: | ---: | ---: |
| tiny | 392.42 | 305.54 | 919.98 | 812.53 |
| mixed | 378.78 | 350.05 | 4,591.15 | 4,577.01 |
| local | 246.10 | 239.70 | 2,710.72 | 2,675.21 |
| no-fetch | 557.82 | 476.74 | 3,383.98 | 3,178.11 |

Submission decreased in both comparisons for tiny (20.4–22.1%) and
no-fetch (14.5–19.0%). The mixed workload used 1,176 and 1,169 µs
of process CPU per frame on the second comparison. Its whole-frame
time changed by less than 1% in either direction.

### Installed driver

The PL190 B-slot backups matched the prior receipt. Both GPT copies
agreed on A at `0x73` and B at `0x1f`. Only vendor_boot_b and vbmeta_b
were written and both read back correctly. The PL188 kernel and ADT
were unchanged. After reboot the installed executable matched SHA-256
`cc04e9d96f603bb4cf10f9ea6f542993496d557bb5b6a45ee9fcd28014196c39`
and CDHash `bd235047cb1b539fefe199cc12d909fd93c8770f`. The six pixel
checks passed and all nine seeded image digests and changed pixel counts
matched PL190. WindowServer pass 03 stayed on ten-tile GMEM at 3200×2000.
Median GPU timestamps were 8.205 ms before (10 samples) and 8.166 ms
after (7 samples). The difference was small relative to sample variation.
All ten pre-flash submissions contained four passes. Two of the first
seven PL191 submissions contained four passes and five contained 13.
With 13 passes, nine additional PL191 samples after the sustained runs
gave a median of 8.130 ms for pass 03 and 8.630 ms for the submission.
The earlier eight PL190 samples with 13 passes measured 8.162 and
8.665 ms. The pass mix during unprofiled runs remains unknown.

The PL185 desktop workload ran separately at 144 Hz on AC with automatic
power mode, profiling off and a 75-second heavy phase. All three runs
sampled 903 MHz throughout the heavy phase. The baseline had slightly
taller windows (708 and 820 points compared with 705 and 818 after boot).

| Run | Heavy FPS | Last 25 s FPS | Wait (ms) | Heavy start → peak °C | Scroll FPS | Switch FPS | Activation p50 (ms) |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| PL190 recheck | 105.69 | 105.32 | 8.217 | 66.6 → 81.4 | 143.23 | 131.97 | 48.70 |
| PL191 first | 101.65 | 98.37 | 8.571 | 69.7 → 83.3 | 143.78 | 133.77 | 47.91 |
| PL191 repeat | 99.17 | 98.66 | 8.576 | 71.3 → 83.3 | 140.64 | 126.17 | 42.48 |

The two PL191 runs retired 3.8% and 6.2% fewer frames per second than
the immediate baseline. Calls per fence stayed at 2.01. All 123 PL191
heavy-phase GPU fault samples were clear. All 40 switches completed.
The post-boot results overlap the earlier PL190 range of 97.05–99.67 FPS.
Neither the frame rate nor the activation latency establishes a repeatable
desktop improvement. Keep the change experimental.

## Frame pacing and load test (experimental, PL182)

The first touch or first display wait after a quiet period wakes the idle governors.
The workers still own all frequency votes and keep the original thermal limits. During a
drag, the HID and pointer paths carry forward up to half a refresh period of sampling
delay. Contact transitions bypass pacing. Tests cover 60, 120 and 144 Hz, idle gaps
and refresh changes in `tests/tb710fu-touch-pacing.cpp`.

The first display latch timer uses `UniXNU/GopFramebuffer@14894a4` with the board's
hardware vblank timestamp. Passing `gop-latch-2stage=0` restores the 150 µs first poll.
Both paths wait for the two interfaces before releasing the old buffer. The first
unsatisfied fence signals demand as in `GopFramebuffer@f768618`. NativeMetal patch
0016 takes the trigger-file poll out of the device lock and rechecks retirement before
reacquiring the lock after a successful wait (`UniXNU/NativeMetal@e82098e`).

On the tablet, run `bash tests/run-tb710fu-desktop-load.sh 75` in a logged-in GUI session.
It switches focus between its own two windows. Leave the machine untouched while it runs.
Repeat in each energy mode with the same display rate, brightness, power supply and cooling.

| Phase | Workload | Measurement |
|---|---|---|
| 0 | 12 s horizontal layer scrolling | Callback intervals and direct scanout rate |
| 1 | 20 foreground activations over 12 s during scrolling | Request to observed foreground, sampled on the next display callback |
| 2 | Eight blended strips, 576 cards and three CPU workers | Sustained throughput, interval variation, thermal response and input power |

The test animates layers programmatically. It does not measure physical touch-to-photon
latency. The activation call runs on the main thread, so synchronous application work is
part of the callback delay. A callback can fire even if the previous frame is still on screen.
Use the CDC `disp` counter delta `retire` divided by elapsed time to measure completed swaps.
Check `vsync_send` separately. The standard deviation of rates over sampling windows measures
throughput variation. Individual frame tails require per-frame timestamps.

Record `gpu` for temperature and faults and `power` for PMIC readings. Count each
`cycle` once and use `age_ms` to associate it with the workload. The 60 s refresh timer
can be preempted by DSP notifications. At full charge on USB the battery can still
supplement the adapter. Estimate total source power in watts as
`(usb_mw - battery_mw) / 1000` with the driver's signed battery current. The sensors
may update at different times. These sparse readings include conversion losses and
cannot establish unplugged battery life.

## Historical battery bring-up

## What this board actually has

The battery and charger are owned by the audio DSP, not by the application processor's PMIC bus:

- The live DT declares `/soc/qcom,pmic_glink` with `qcom,pmic-glink-channel = "PMIC_RTR_ADSP_APPS"`,
  `qcom,subsys-name = "lpass"`, `qcom,protection-domain = "tms/servreg", "msm/adsp/charger_pd"` and a child
  `qcom,battery_charger` (`compatible = "qcom,battery-charger"`).
- The same channel appears on the ADSP's `glink-edge` (`/soc/remoteproc-adsp@03000000/glink-edge`,
  `qcom,glink-label = "lpass"`, `qcom,glink-channels = "PMIC_RTR_ADSP_APPS"`, mbox `adsp_smem`, remote-pid 2).
- This device's `vendor_dlkm.img` loads `qti_battery_charger.ko` (on the same channel, owner 32778) and
  `qcom-spmi-adc5-gen3.ko`; the board DT has **no** fuel-gauge, charger or battery ADC node.

Consequence: no direct PMIC/SPMI read on this board can produce a state of charge. Any percentage has to come from
the battery manager on the DSP. This is the same architecture UniXNU-sheng used on SM8550 (hardware-verified there).

## The Linux port on this same board

The mainline Linux port for this exact device (`MeteoricmeteorLL/tb710fu-linux`, Linux 7.2.0 mainline plus a
49-file board diff) settles the architecture and gives a working reference:

- `docs/STATUS.md` lists **Battery reporting** and **Charging** as working on the real device (⚠️ partial):
  `qcom_battmgr` drives the battery (upower needs its system user and `PrivateUsers=no` under a root session),
  the tablet charges over USB-C, and some properties intermittently log `-110` (`ETIMEDOUT`).
- `board/hardware.md`: `battery | qcom_battmgr (ADSP)`. There is **no board-specific gauge or charger driver** in
  that port: stock mainline `drivers/power/supply/qcom_battmgr.c` is the whole battery stack.
- The ADSP is loaded by the usual remoteproc path; the board DTS names the firmware files
  `qcom/sm8650/xiaoxin/gt/adsp.mbn` and `adsp_dtb.mbn` (`&remoteproc_adsp { firmware-name = ...; status = "okay"; }`),
  and the firmware set also carries a small `battmgr.jsn`.
- `qcom_battmgr.c` (SM8550 pmic-glink variant, which this board's DT compatible selects) sends the **same 24-byte
  property request** (`{owner, type, opcode, battery 0, property, value}`) and the **same 28-byte
  notification-enable frame** as `Tb710fuBattmgr.c`, and numbers the properties exactly as this board's
  `qti_battery_charger.ko` does (`CHG_CTRL_LIM` 10 / `CHG_CTRL_LIM_MAX` 11, temperature 12, charge counter 14,
  cycle count 15). That is an independent confirmation of the table extracted from the local module.
- Its notification classes are `0x30`/`0x32`/`0x34` (a property family), `0x80` (battery status), `0x81` (battery
  information), `0x83` (charging state). `Tb710fuBattmgr.c` now re-reads the slow set (model, design/full capacity,
  cycles) only on `0x81`, instead of waiting for the ten-cycle pass.
- The `-110` timeouts are the behaviour the codec is built to tolerate: the Linux port ships no workaround for them,
  so one unanswered property is expected and must not invalidate the rest of the cycle.

Consequences for this port:

1. We do not need a TB710FU-specific battery driver; the DSP protocol is generic Qualcomm. The one missing piece is
   the **ADSP + PMIC GLINK transport**.
2. Firmware packaging is the gating item: `adsp.mbn` is 34.8 MB and `adsp_dtb.mbn` 64 KB. The 56 MiB payload held
   the LZMA kernel, the Data seed, the TrustCache and the boot shim with about 10 MiB free, so 34.9 MB do not fit
   raw. The port carries them in the boot addon (zlib, 22.3 MB) and raises `board.toml [payload] size_mib` to 78;
   a UFS partition read in place or a file installed on the Data volume remain the fallbacks.
3. The closest transport template is sheng's own ADSP stack (`.work/UniXNU-sheng/package`: `AdspProbe.cpp`,
   `QcomGlink.c`, `QcomSmem.c`, `QcomSmp2p.c`, `QcomQmp.c`, `QcomRpmh.c`, `AdspFirmware.c`, `ShengAdsp.h`, all
   BSD-2-Clause-Patent): same PMIC GLINK battery protocol, already hardware-verified, and its channel API is the
   shape `Tb710fuPowerLink.h` mirrors. PianoPower remains the newer alternative, but its battery protocol is
   Xiaomi's MCA, so only its transport is reusable.

## Property numbers are this device's own

`qti_battery_charger.ko` keeps its property tables in `.rodata`; the strings are contiguous in source order:

- `battery_props` (file offsets 113201..113631): STATUS, HEALTH, PRESENT, CHG_TYPE, CAPACITY, SOH, VOLT_OCV,
  VOLT_NOW, VOLT_MAX, CURR_NOW, **CHG_CTRL_LIM, CHG_CTRL_LIM_MAX**, TEMP, TECHNOLOGY, CHG_COUNTER, CYCLE_COUNT,
  CHG_FULL_DESIGN, CHG_FULL, MODEL_NAME, TTF_AVG, TTE_AVG, RESISTANCE, POWER_NOW, POWER_AVG, CHG_CTRL_EN,
  CHG_CTRL_START_THR, CHG_CTRL_END_THR, CURR_AVG, PROP_MAX.
- `usb_props` (115649..115892): ONLINE, VOLT_NOW, VOLT_MAX, CURR_NOW, CURR_MAX, INPUT_CURR_LIMIT, TYPE,
  ADAP_TYPE, MOISTURE_DET_EN, MOISTURE_DET_STS, TEMP, REAL_TYPE, TYPEC_COMPLIANT, SCOPE, CONNECTOR_TYPE,
  NUM_PORTS, PROP_MAX.

sheng's table inserted thermal level / its max / charge current before temperature, so its 10..21 are shifted by
one against this board. Using sheng's numbers here would read the charger's current limit as battery temperature.
`Tb710fuBattmgr.c` therefore uses status 0, present 2, capacity 4, voltage 7, current 9, **temperature 12**,
charge counter 14, cycles 15, design 16, full 17, time-to-full 19, time-to-empty 20, charge control limit 10.

The board-level ids (`0x8a/0x8b`, `0xa6/0xa7`, `0xa5`, `0x18`, `0x2a`, `0x33`, `0x03`, `0x07`) belong to the
OPPO/ColorOS "FAC" family this vendor image ships. They are read only when they answer; if a gauge or the second
cell is absent the snapshot falls back to `BATT_CAPACITY`, so a single-cell board does not get a wrong percentage.

## Package layout and wiring

`package/Tb710fuPower/`:

- `Tb710fuBattmgr.h/.c` — the codec: one request in flight, a cycle over the fields, notification enable,
  timeouts that skip a field, retention of the last known charger state, gauge/capacity percentage, adapter
  details, and the optional input-current-limit write.
- `Tb710fuPowerLink.h` — the transport contract (`acquire`, `send`, and the state/receive callbacks). The ADSP
  subsystem is expected to define these three functions; the battery code itself touches no hardware.
- `Tb710fuBattery.cpp` — the `IOPMPowerSource`: work loop, 2 s request timer, 60 s refresh (slow fields every
  tenth), a 16-slot message ring, `battery=1` opt-in, an ADT survey line, and publication only after a charge
  reading exists.

Wiring: `board.toml` archive list, `configs/tb710fu_macos_defconfig` (`-force_load` of `libTb710fuPower.a` and
`libTb710fuAdsp.a`, `-DXNU_TB710FU_POWER=1`, `-DXNU_TB710FU_ADSP=1`), and `package/Macos27Services.cpp` (metaclass
init before `postModLoad`, the ADSP probe ahead of the weak battery start).

## The ADSP transport (`package/Tb710fuAdsp`)

The battery manager only runs inside the audio DSP, so the PMIC GLINK client needs the DSP awake. That is this
package, adapted from UniXNU-sheng's probe (BSD-2-Clause-Patent, hardware-verified on SM8550) with this board's
addresses:

- `QcomSmem.c`, `QcomSmp2p.c`, `QcomGlink.c`, `QcomQmp.c`, `QcomRpmh.c`, `QcomMdt.c`, `QcomScm.h` — copied
  unchanged (SMEM partitions/alloc under the TCSR mutex, SMP2P items, GLINK native protocol on a pair of SMEM
  FIFOs, the AOSS mailbox handshake, RPMh proxy votes, `.mbn` parsing and SCM/PAS calls).
- `Tb710fuAddon.c` — the `NGPUADD2` container walk (bounds checked, whole container to its exact end).
- `Tb710fuAdspFirmware.c` — the two firmware sources: the boot addon (entries
  `EFI/UniXNU/firmware/Adsp/adsp_dtb.mbn` and `adsp.mbn`, zlib-inflated with libkern's zlib) first, then VFS
  reads of the same names under a directory. No FAT/modem partition path: nothing is unpacked from the vendor
  image.
- `Tb710fuAdsp.cpp` — the probe/thread: maps SMEM/TCSR/IPCC/AOSS/RSC, surveys (`adsp=1`), then for `adsp=2`
  allocates the SMP2P out item, attaches the two GIC SPIs, runs QMP `load_state adsp`, votes lcx/lmx through
  RPMh, authenticates and loads `adsp_dtb.mbn` (PAS 36) then `adsp.mbn` (PAS 1), waits for the DSP's ready bit,
  allocates the GLINK descriptor and TX FIFO items and registers channels.
- `tb710fu_power_link_acquire/send` — the client API from `Tb710fuPowerLink.h`; registration succeeds whether or
  not the DSP has opened `PMIC_RTR_ADSP_APPS` yet, and the state callback reports the open/close.

Constants were checked against mainline, not guessed: `sm8650-adsp-pas` uses `sm8550_adsp_resource` in
`qcom_q6v5_pas.c` (PAS 1, DTB PAS 0x24, crash-reason item 423, `smem_host_id` 2, rails lcx/lmx, load state
`adsp`); `sm8650.dtsi` gives SMEM `0x81d00000 + 0x200000` with TCSR hwlock 3, SMP2P `443/429`, IPCC `0x406000`
(SPI 229, LPASS client 3), AOSS QMP `0xc300000 + 0x400`, apps RSC `0x17a20000` drv 2 with TCS `+0xd00` (SPI 5),
cmd-db `0x81c60000`, `adspslpi` `0x9df00000 + 0x4080000`, `q6-adsp-dtb` `0x9de80000 + 0x80000`; GLINK items
478/479/480 are the ids `qcom_glink_smem.c` itself allocates. `armcpu_spi_attach` resolves in this kernel
(`_armcpu_spi_attach` is in the built symbol table).

Firmware: `adsp.mbn` (34.8 MB) and `adsp_dtb.mbn` (64 KB) come from the Linux port's archive
(`firmware/tb710fu-firmware-20261005.tar.gz`, revision `16e800d4`), verified against its `MD5SUMS`:
`a0686c2b0ed4b6a8a0250c31aa2bc46c` and `4b2480da1dbff4932c6d9f4eb40222e4`.

They travel in the **boot addon**, the same `kernel.macho.gpuaddon` channel the boot shim uses: the payload's
CI job downloads the archive, checks both files, and appends `EFI/UniXNU/firmware/Adsp/adsp.mbn` +
`adsp_dtb.mbn` (`addon-add-dir.py`, zlib). DarwinBoot hands the container to the kernel at
`/chosen/memory-map GpuAddon`; the reader inflates the pair into kernel memory before the MDT parse, so no manual
copy is needed on a fresh install. zlib turns the 34.9 MB into 22.3 MB, and `board.toml [payload] size_mib` is
78 MiB: the LZMA kernel (23 MiB), the Data seed (20.8 MiB), the TrustCache, the boot shim and the firmware addon
fit under 95% of the volume and inside the 85,024,768-byte vendor_ramdisk budget.

`adsp-fw=DIR` still pins the source to a directory and skips the addon; the same files under
`/private/var/firmware/qcom/sm8650/xiaoxin/gt/` (the Linux port's paths) are the fallback when an older image
carries no firmware addon. The probe retries the directory for about five minutes, so it can start before the
Data volume is mounted; the addon path needs no wait.

Boot arguments:

- `battery=1` — required; without it the provider only prints that it was not requested.
- `adsp=1` — read-only survey into `native_tb710fu_adsp_stats`; writes nothing and starts no DSP.
- `adsp=2` — start the DSP and bring up GLINK. Needed before `battery=1` can publish anything.
- `adsp-fw=DIR` — pin the firmware to this directory (the addon is then skipped), default
  `/private/var/firmware/qcom/sm8650/xiaoxin/gt`.
- `usb-sdp-ma=N` — input current limit for a standard host port, 0..3000 mA. Default 0: the firmware's limit is
  left alone, which is also what the DSP does when no host asks for more.
- `tb710fu-ucsi=0` disables the USB-C port manager client. By default, `battery=1` initializes the
  UCSI mailbox on the same PMIC GLINK channel and refreshes charger readings on connector changes.
  The PMIC/DSP firmware negotiates PD and controls battery charging.

For a third-party PD charger, collect `ioreg -r -c Tb710fuBattery -w0` over Wi-Fi with the charger
connected directly. `Tb710fuUcsiStatusValid` qualifies the connector status and request data object
(`Tb710fuUcsiRDO`). The `Tb710fuUsb*` properties report source watts, measured USB voltage and current,
and the firmware's current limits. An unsigned value of 4294967295 denotes an unavailable reading.
`InstantAmperage` is the signed battery current in mA. The CDC `power` command reports USB input and
net battery power in mW. A negative battery reading indicates discharge.

## Host verification

```
python3 scripts/check-tb710fu-power-host.py
```

Compiles the codec and `tests/tb710fu_battmgr_test.c` with the host compiler (`-Wall -Wextra -Werror`, sanitizers
when the toolchain has a runtime), runs a fake DSP through a full cycle and checks: percentage from summed gauges
with capacity fallback, voltage/current/temperature units, adapter details and watts, time-to-full/empty, the
notification enable frame, a foreign owner and malformed frames being ignored, a timed-out field keeping the last
known external state, and the input-limit policy (no write at 0; one set at `usb-sdp-ma`, three tries per port).
Result: all checks pass; `build/tb710fu-power-host/report.json` records compiler, command and hashes.

## Device acceptance

The original transport build and acceptance sequence are recorded below. The image names refer to
that historical build.

1. **Payload and vendor_boot are built.** The boot-shims job builds `boot-shims.bin` with
   `EFI/UniXNU/firmware/Adsp/adsp.mbn` and `adsp_dtb.mbn` (verified build: 22,348,456 B, SHA-256
   `c44c532b56e359562a3a71782945fdacf091072ab4c6726eab37632e82b845e4`, run 45649974291); `board.toml [payload] size_mib` is 78 MiB, so the
   payload carries the firmware addon next to the kernel and seed. Flash `out/charge-battery-45670705406/vendor_boot.img`
   and `vbmeta.img`; the boot arguments already carry `adsp=2 battery=1`. A fresh install then needs no copy.
   The verified local copies stay in
   `.local/input-sources/firmware/lib/firmware/qcom/sm8650/xiaoxin/gt/` for a manual fallback on the Data volume
   (`/private/var/firmware/qcom/sm8650/xiaoxin/gt/`, or a directory named by `adsp-fw=DIR`); they are never
   committed.
2. **Both archives compile on the macOS runner.** Native run 45670705406 ended with
   `TB710FU ADSP archive passed` (`libTb710fuAdsp.a` 51ac07df3bc6) and prelink run 45672961043 produced
   `kernel.macho` 142,999,552 B, SHA-256 `63239c4e1ba02cfb87bde6094f334c363d7727151d548b344304572f2a06a227`.
   The shipped payload uses that kernel after `seal-source-crypto-kernel.py`, LZMA_ALONE 24,163,570 B
   (SHA-256 `9af880122b4c3e841a18febe43a2114554ff97002a193af395903a86d89c7bbe`).

Acceptance order on hardware, each step separately observable:

1. `adsp=1` — the survey writes nothing. `native_tb710fu_adsp_stats[4]` shows which of the five SMEM items
   (443, 429, 478, 479, 480) exist and bits 8/9 the APPS/global partitions; `[3]` is the DSP's `slave-kernel`
   value (`-1` when the item is absent, `>0` when the DSP is already up); `[5]` carries the QMP state and AOSS
   link bits; `[6]` the RSC DRV id. A failure here is a fact about boot state, not a driver bug.
2. `adsp=2` — `native_tb710fu_adsp_stats[0]` walks stages 1..13 (`-N` means step N failed, `[1]` its error):
   mapped, surveyed, firmware, SMP2P, doorbells, load-state, rails, dtb, loaded, started, ready, glink, channel.
   `[8]` is the milliseconds from `auth_and_reset` to ready; `[9]/[10]` GLINK messages in/out; `[11]` channels up
   (bit 0 is `PMIC_RTR_ADSP_APPS`), version agreed and broken link; `[12]` opens nobody serves; `[13]/[14]` the
   last SCM return; `[15]` the lcx/lmx vote and RSC completion.
3. `adsp=2 battery=1` — the battery prints its ADT survey, registers at `native_battery_stats[0]=2`, goes to 3 on
   channel up and 4 when it publishes. A published `IOPMPowerSource` should carry a percentage close to Android's
   on the same charge, a plausible voltage/current/temperature, and `[9]` (notifications) should grow.
4. Unplug and replug within one 60 s refresh: `ExternalConnected`/`IsCharging` (seen in `native_battery_stats[5]`
   bits 1 and 2) must follow, and the DSP's occasional `-110` timeout must not lose the charger state
   (`native_battery_raw[8]` records the skipped field).
5. Reboot and compare the menu-bar percentage with the previous boot.

The property table and the transport's addresses are both independently confirmed (this device's
`qti_battery_charger.ko` string table and mainline `qcom_battmgr.c` for the former; `sm8650.dtsi` and
`qcom_q6v5_pas.c` for the latter), so a mismatch at step 1-3 points at boot state (firmware not installed, DSP
already running, a wrong carveout) rather than at the codec.

## Limits

- No battery percentage is invented when the transport is absent: the provider registers nothing and prints one
  line. `native_battery_stats[0]` records the stage (`-1` no transport archive, `-2` the ADSP was not started
  with `adsp=2`, `2` channel registered, `3` channel up, `4` published).
- The ADSP code follows sheng's SM8550 sequence with this board's addresses. Use the `adsp=1`
  survey when validating a different firmware or board revision.
- The firmware is a vendor blob from the Linux port and is not committed. The Data-seed path keeps it off the
  boot image deliberately; the cost is that the battery cannot appear before the Data volume is mounted.
- `ShengPlatformPower` (the previous reference's iPadOS ABI fixture) is still not imported; only the battery
  manager design and the transport shape are taken from sheng, with its own device's property order corrected.
- Chromium/AppleSmartBattery keys this package does not publish (serial, manufacture date, SOH) are not faked.
