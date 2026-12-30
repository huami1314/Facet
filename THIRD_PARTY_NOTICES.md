# Third-Party Notices

Facet incorporates ideas, protocols, or code adapted from the following open-source projects:

- **hotd0g** — Copyright (C) 2026 Simon Münch (`lostfnm`), licensed under **GPL-3.0**.
  - https://github.com/lostfnm/hotd0g
- **NeoSpring** — `rooootdev`, `neonmodder123`, `skadz108`, adapted via GestaltX, licensed under **GPL-3.0**.
  - https://github.com/rooootdev/neospring
- **AirBeep** — `LinkPass888`, call recording tone paths, silent audio assets, and hotd0g shim structure.
  - https://github.com/LinkPass888/AirBeep
- **Nugget / GoldenNugget** — `leminlimez` / `GoldensHQ`, status bar override structure and preference key references.
  - https://github.com/leminlimez/Nugget
- **Terminus** — `Revealer-team` (0xjohnny, ecc521, forcequit, htrowii, weezerOSINT), vendored at commit `ab98ffe002422df52f26d3480f6e839ac982f51f`, licensed under **GPL-3.0**.
  - https://github.com/Revealer-team/Terminus
  - Bundled dependencies: **libgrabkernel2** by Alfie CG (MIT), **partial** by dhinakg (MIT).
  - The vendored copy and its local changes are documented in [`Sources/Terminus/VENDORED.md`](Sources/Terminus/VENDORED.md).
- **Helium** — `leminlimez`, fork maintained by `AsakuraFuuko`, licensed under **GPL-3.0**. The status bar widget engine under `Sources/Helium` (HUD hosting, widget rendering, widget model, settings UI, lunar date / font / weather helpers) is merged from Helium 3.2.6. Helium itself derives its AssistiveTouch/HUD logic from **TrollSpeed** by `Lessica`.
  - https://github.com/AsakuraFuuko/Helium
  - https://github.com/leminlimez/Helium
- **lara-f2 / Cyanide-Terminus** — material recipe editing conventions and SpringBoard RemoteCall action recipes adapted for use over the Terminus Duo session, **GPL-3.0**.
- **FilzaJailed27Terminus** — `34306` (Huy Nguyen), licensed under **GPL-3.0**. The in-process sandbox-extension-token escape and the direct `apfs_own` inode ownership primitive (uid/gid rewrite in kernel memory for writing root-owned files) used in `Sources/Core/FacetKRWFile.m`, and the iOS 26/27 kernelcache offset tables, are adapted from this project.
  - https://github.com/34306/FilzaJailed27Terminus

## ZIPFoundation

[ZIPFoundation](https://github.com/weichsel/ZIPFoundation) is used to read keypad theme archives.
The release `0.9.21` source is vendored under `Sources/Vendor/ZIPFoundation` so the
arm64e device build can compile it as part of the app target.

MIT License

Copyright (c) 2017-2026 Thomas Zoechling (https://www.peakstep.com)

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
