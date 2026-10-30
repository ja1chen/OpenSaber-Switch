# Runtime licences for the original Godot 4 NX probe

Keep this directory (except the audit-only `sources/` cache) with the NRO and its documentation. The probe project and local six-axis engine additions use the root MIT LICENSE, shipped in both deliveries. These notices do not relicense third-party components.

This is a practical notice collection, not legal advice or a certification of public-release compliance. It covers the fixed Godot NX source and the libraries supplied to this build's linker, not every package installed in the toolchain.

## Version 0.3.0 project update

Version 0.3.0 reuses the exact 0.2.1 GUARD runtime ELF. Its original GDScript orientation solver, guide, models and tests are covered by the root MIT licence. No new third-party runtime library, artwork or font was added. The 0.2.1 engine patch below remains unchanged.

## Build scope

- Local 0.2.1 GUARD additions: `patches/nx-guard-sixaxis.patch` contains the existing six-axis bridge plus a main-entry mode guard and finite startup diagnostics. No extra third-party runtime library was added.
- Godot: Decryptu/godot commit `1467fbb330a5085e09f7abdbe308d6dd0e117957`. `godot/LICENSE.txt` and `godot/COPYRIGHT.txt` are unchanged copies from that checkout. COPYRIGHT deliberately includes the engine's complete upstream notice collection, including some disabled modules; it is not an exact runtime SBOM.
- The expanded SCons link command supplied `EGL`, `GLESv2`, `glapi`, `drm_nouveau`, `theora`, `theoradec`, `vorbisfile`, `vorbis`, `ogg`, `webp`, `enet`, `wslay`, `miniupnpc`, `pcre2-32`, `zstd`, `nx` and `m`.
- FreeType, PNG, zlib, Mbed TLS, HarfBuzz, Graphite and ICU are Godot-bundled builds. Their installed portlibs counterparts must not be inferred to be linked. Godot's copyright collection covers these bundled components; additional original notices are retained under `godot/bundled/`.
- Theora and UPnP modules are disabled, but their archives still appear on the NX link command. Their notices are included conservatively. A static-link command alone does not prove that any particular archive member survived dead-code elimination. The earlier 0.2.0 build did not retain a map. The 0.2.1 GUARD build retains an unstripped ELF and linker map locally for diagnosis; this notice collection still conservatively describes link inputs, not an exhaustive surviving-member inventory.
- GCC's C/C++ startup and runtime support, libstdc++ and newlib are relevant to the final executable. The compiler, debugger and binutils programs are build tools, not included software in the NRO.
- FFmpeg, libmad, mpv, MuPDF and other unrelated installed packages are outside this notice collection. Installing a package does not imply linking it.

## External runtime and link-input notices

| Component / installed package | Notice location | Basis |
| --- | --- | --- |
| libnx 4.12.0-1 | `libnx/` | ISC-style root licence plus retained per-file BSD/other notices from v4.12.0 |
| switch-mesa 20.1.0-5 | `mesa/` | Mesa MIT and component-specific notices, including Khronos and C11 threading notices |
| libdrm_nouveau 1.0.1-2 | `libdrm_nouveau/` | Actual source/header notices; package metadata labels the package MIT |
| ENet 1.3.17-1 | `portlibs/enet-LICENSE.txt` | MIT |
| Ogg 1.3.4-2 / Vorbis 1.3.7-1 | `portlibs/libogg-COPYING.txt`, `libvorbis-COPYING.txt` | Xiph BSD-style licences |
| WebP 1.0.2-2 | `portlibs/libwebp-*` | BSD-style licence, authors and additional patent grant |
| Wslay 1.1.0-1 | `portlibs/wslay-COPYING.txt` | MIT |
| PCRE2 10.33-1 | `portlibs/pcre2-LICENCE.txt` | Upstream BSD-style licence |
| Zstandard 1.5.7-1 | `portlibs/zstd-LICENSE.txt` | BSD option selected from its BSD-or-GPL dual licence |
| Theora 1.2.0alpha1-1 | `portlibs/theora-COPYING.txt` | Conservatively retained link-input notice |
| miniupnpc 2.1.20190824-1 | `portlibs/miniupnpc-LICENSE.txt` | Exact dated source release's BSD-style notice; conservatively retained |
| newlib 4.6.0.20260123-4 | `newlib/` | Upstream multi-licence copyright file, AArch64 notices and devkitPro patch notices |
| GCC / libstdc++ 15.2.0-7 | `gcc-runtime/`, `common/` | GPLv3 with GCC Runtime Library Exception 3.1; supplementary header and imported-component notices |

The Mesa package is specifically **20.1.0-rc3 plus devkitPro's patch**, not upstream final 20.1.0. Its source archive and patch SHA-256 values match the official package recipe. The libdrm_nouveau and miniupnpc source archive hashes also match their official recipes. Exact sources, package versions and retained-file hashes are recorded in `SOURCES.json`.

The GCC runtime exception is part of the applicable terms; including GPL text here does not assert that the independent probe project is GPL-licensed. The exception has conditions, including eligible compilation. Supplementary notices for fast_float, Ryu and installed C++ headers are conservative and do not claim their code was pulled into this NRO. Newlib's complete upstream copyright file also describes other targets, including Linux-only LGPL sections, which are not an assertion that those implementations were used for aarch64-none-elf.

## Attributions and source availability

This software uses Godot Engine and FreeType. This software is based in part on the work of the Independent JPEG Group.

This product includes software developed by the University of California, Berkeley and its contributors. Additional copyright owners and permission notices are preserved in the accompanying files. No endorsement by any upstream author is implied.

Godot's built-in CA certificate bundle is covered by MPL-2.0. Its exact, unmodified source is included at `godot/bundled/certs/ca-bundle.crt`, with MPL-2.0 text in `godot/COPYRIGHT.txt`. It is also available in the [fixed engine source](https://github.com/Decryptu/godot/blob/1467fbb330a5085e09f7abdbe308d6dd0e117957/thirdparty/certs/ca-bundle.crt). This source file must not be discarded with the audit cache.

## Limits and packaging checks

1. Ship all notice directories, `README.md`, `SOURCES.json` and `SHA256SUMS.txt`; `sources/` contains audit inputs, recipes, extraction scripts and source archives and can be omitted from the lightweight binary package.
2. No final archive-member inventory was available. Mesa, libnx, newlib and C++ source/header notices intentionally preserve a superset, while unrelated installed packages are excluded.
3. libdrm_nouveau v1.0.1 has no top-level licence file, and `source/bomap.c` has no standalone copyright/licence statement. The official package declares MIT, and all available source/header licence blocks are retained. Do not represent that metadata as an independently verified licence grant for every unmarked file; clarify upstream provenance if preparing a public release.
4. The newlib/GCC versioned devkitPro patches were retrieved from the official buildscript repository, and their hashes are recorded. Their filenames match the installed package versions; the OCI does not provide a full source-to-binary build attestation.
5. This collection does not review Nintendo platform terms, the probe's original assets, or any future additions. Revisit notices and provenance if engine, toolchain, link flags or assets change.

Godot's own guidance recommends retaining its copyright file with a game's distribution: [Complying with licences](https://docs.godotengine.org/en/stable/about/complying_with_licenses.html).

## Added UI font in 0.4.0

The bundled Probe UI Sans SC is a renamed, subset derivative of the preinstalled official Noto Sans CJK SC face. It remains under SIL OFL 1.1, not the probe's MIT license. See NotoSansCJK-OFL.txt and reference/ui-font-manifest.json for source and output hashes. FontTools is a build tool, not embedded runtime code.
