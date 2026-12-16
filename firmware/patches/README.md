# UEFI framework source patches

The three UEFI workflows check patches before installing the compiler
toolchain. Run `python3 tools/ci_firmware.py check-patches` from the device
repository with the pinned checkouts under `.work/UniXNU` and
`.work/uefi-sheng`. Use `--ufs` or `--lzma` to match the build variant.
The LZMA check initializes the pinned DarwinBoot submodule if needed.
The check leaves the target source files unpatched.

Use `NNNN-target-description.patch` names. The target selects the checkout.

| Target | Checkout | Patches | Variants |
| --- | --- | --- | --- |
| `unixnu` | UniXNU | 0003 adds Tools, 0005 skips the second menu | All |
| `simplefb` | uefi-sheng | 0001 validates the framebuffer | All |
| `darwinboot` | UniXNU/drivers/DarwinBoot | 0002 adds LZMA, 0004 marks handoff stages | LZMA |

The build rechecks each group before applying it and records the names,
targets and SHA-256 digests in `firmware-result.json`. Update the routing
test when the series changes.

## SimpleFb

Baseline: UniXNU/uefi-sheng commit
66421cb7bb5694843aec8de1ca3d1de4c20cca38.

Apply 0001-simplefb-validate-region-and-propagate-gop-errors.patch to a clean
checkout of that base before overlaying/compiling the TB710FU platform.
This is a source patch for uefi-sheng, not a firmware.patches entry: the
UniXNU firmware.patches mechanism applies files to Mu_Basecore instead.
Do not edit fetched caches or silently omit a patch that no longer applies.

The patch changes only SimpleFb.c:
- initialize the memory descriptor and honor the memory lookup status;
- use Display_Reserved only when Display Reserved is not found;
- reject absent/empty framebuffer regions and packed-pixel size/range overflow;
- compute the advertised size in UINTN rather than overflowing UINT32 first;
- return the real GOP installation failure and safely release allocated buffers,
  including when a prior allocation left Mode unset.

Existing pixel formats and stride assumptions are retained. In particular,
32-bit pixels remain BGRA and PixelsPerScanLine remains the configured width.
The actual TB710FU ABL pixel format, scanout address, row stride, orientation,
and ownership/reservation still need same-device handoff evidence. This patch
neither selects a new layout nor proves that ABL scanout survives UEFI entry.
Missing framebuffer data must fail explicitly; no zero framebuffer or external
board RAW/binary is substituted. Full hardware/UEFI build qualification is pending.

Offline check evidence is in .local/uefi-simplefb-patch-check.json and the
UEFI cloud plan is .local/uefi-cloud-audit.md (both local-only reports).
