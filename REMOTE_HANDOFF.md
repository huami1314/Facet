# Remote Facet handoff — 2026-12-27

This repository was rsynced from the user's Mac to the remote Mac at
`/Volumes/DATA/Facet` for an autonomous remote DSH agent, launched through
Orca. The user has explicitly said:

> 远程 dsh 的 dsh，切换模型 daybreak v5，让他去弄吧。挂 goal。不要用 lara
> 后端了，继续推进。用 rsync 同步过去，data 卷 2t 空间顺便他弄。

The local assistant must not touch the user's iPhone.

## Goal to create

Use the DSH `create_goal` tool first, with the objective below and a generous
round limit (for example `max_goal_rounds: 80`):

> Continue Facet's iOS 27 work from `/Volumes/DATA/Facet` without using the lara
> backend. Deliver a working, dynamic kernel read/write and sandbox path for
> H17/H18 (iPhone 17 family / iPhone Air), integrate it into Facet, finish the
> remaining Facet system tools and regression fixes, and produce buildable
> unsigned arm64e test IPAs plus a clear validation/status report. Do not push
> to GitHub, publish a release, or touch the user's iPhone.

The lara backend is **forbidden** for the new direction. Do not spend more time
fixing lara. Remove or leave it disabled as appropriate, and pursue a different
viable backend. A group lead worth evaluating is Cyanide-Terminus beta-1
(`https://github.com/kolbicz/Cyanide-terminus/releases/tag/beta-1`); a tester
reported iPhone 17 Pro Max with it, but this is unverified. Also review the
existing Terminus/dynamic-profile research before committing to any approach.

## Repository and remote data

- Local source copied here: `/Volumes/DATA/Facet`
  - Branch: `feature/tools-preview`
  - The working tree was dirty when synced; preserve the existing uncommitted
    work unless you deliberately reconstruct it.
- Remote prior research (read these; do not overwrite):
  - `/Volumes/DATA/facet_ios27_material_re` — iOS 27 material/consumer research.
  - `/Volumes/DATA/facet_krw_profiles` — dynamic profile derivation, 343
    device/build profiles and ~139 kernelcaches; `facet_integration.md`,
    `facet_file_layouts.json`, scripts, and a `Facet/` subset.
  - `/Volumes/DATA/facet_probe` — synced Telegram group history, test reports,
    panic logs, Facet crash reports and attachments. `current/messages.txt`
    has the latest group state.
- `/Volumes/DATA` has about 1 TB free; use it for build products, kernelcaches,
  caches and experiments. Do not fill the boot volume.

## What was being solved

Facet is an iOS 27 (27.0–27.2.1) multi-tool app for system fonts, desktop
material presets, system file access, status bar, etc. The existing Terminus
backend has correct dynamic profile/KASLR and works on H18g (iPhone 18 Pro Max),
H12/H16/H18g families, but H17/H18 had invalid Terminus zero/write carrier
assumptions. A lara-f2 ANE F2 backend had been integrated:

- H17 (iPhone 16 Pro) was reported to initialize after restoring the old ANE
  hash walk + raising the ANE model cap.
- H18/Air still crashed; the latest Air panic was at
  `AppleH16ANEInterface+0xcbb8` with a top-byte-tagged FAR, even after stripping
  tags from the ANE target in a diagnostic build. The user has now said to drop
  lara entirely.
- The last local group-test artifacts were built on 2026-12-27 04:09 local:
  - default `20261226T200903Z-1dee8c9`
  - Air diagnostic `20261226T200903Z-1dee8c9-lara2`
  - Both statically linked XPF into the main executable (fixing a likely
    distribution-certificate Library Validation crash caused by the previous
    nested ad-hoc `libxpf.dylib`).
  - These lara-based artifacts must not be treated as the new direction.

Relevant known fixes already in the synced tree:

- Dynamic profiles from the exact kernelcache via XPF; XPF now linked
  statically (`Vendor/XPF/libxpf.a`, `-force_load` in `project.yml`).
- Signing diagnostics report `getTaskAllow`, `increaseMemoryLimit`, team, appid.
- H13/H14/H15 true s4/s5/s6 templates and scratch-rule fixes; H12 remains
  unresolved.
- KASLR memory can hold 5–6 GB; lara upstream v1.1 added a bounded squeeze
  (max RAM/3 or 3 GB) that is not merged. The user has reported memory-related
  crashes on certificate-signed builds.
- Build: `scripts/build-release.sh` (xcodegen + unsigned arm64e Release IPA).
  `build/` was excluded from rsync; build outputs locally on the remote.

## Hard constraints

- Real KRW writes only; no preview/staging substitutes.
- No static per-device profile addresses in the shipped/group-test path. Raw
  kernelcache input and per-build derived geometry are acceptable. Compile-time
  ABI struct offsets and ANE template geometry are not device profile addresses.
- Opening a page must never auto-write. Only explicit Apply/Restore may write.
- Default automatic activation stays off. Failed attempts must be retryable.
- Do not show "unsupported" wording; use neutral/status-specific messages.
- Do not push to GitHub, tag, or publish GitHub Releases. Local commits on the
  remote are fine if useful.
- **Never touch the user's own iPhone 18 Pro Max (iPhone19,7, iOS 27.0.1).** No
  install, launch, selftest, respring, or writes on it.
- Follow the group feedback in `/Volumes/DATA/facet_probe`; prioritize H17/H18
  functional kernel R/W without lara, then remaining tools.

## Deliverables / reporting

- Build an unsigned arm64e Facet IPA in the remote repo and give the exact build
  stamp and SHA-256.
- Document the chosen backend, why it is safe/dynamic, what is hardware-verified
  and what is still unverified.
- Write a short `REMOTE_STATUS.md` in the repo (and commit locally if useful)
  so the local side can relay progress to the user/group.
- Do not message Telegram from the remote; the local assistant handles the
  user/group communication.
- If blocked by a real lack of hardware or ground truth, state the exact blocker
  instead of guessing or fabricating device success.
