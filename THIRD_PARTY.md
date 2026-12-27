# Third-party parts

NeoProton itself is licensed under the GNU GPL v3 (see LICENSE). The app also carries these programs, each under
its own licence. Our changes to them, with the exact upstream version, are published next to this repository.

| Part | What it does | Licence |
|---|---|---|
| NeoHUD (`hud/`) | FPS, temperature and load display | GPL-3.0-or-later, ours |
| Wine (Valve Proton Experimental tree, Proton-GE patches) | runs Windows programs | LGPL-2.1-or-later |
| Wine 11.23 | runs the real Windows Steam for games with VAC | LGPL-2.1-or-later |
| Proton's Steam bridge (lsteamclient, steam_helper) | connects games to Steam | Valve's Proton licence, see its LICENSE files |
| FEX-Emu | runs x86 code on ARM | MIT |
| DXVK 1.10.3 | DirectX 9 on Vulkan | zlib |
| DXVK 2.6.2 (only its DXGI) | shows the picture of DirectX 12 games | zlib |
| vkd3d-proton 3.0 | DirectX 12 on Vulkan | LGPL-2.1-or-later |
| DXMT | DirectX 10/11 on Metal | LGPL-2.1 |
| Mesa (KosmicKrisp) | Vulkan on Metal | MIT |
| SPIRV-Tools, Vulkan loader | Vulkan support | Apache-2.0 |
| NotProton's Steam module (our fork) | adds the tool to Mac Steam | GPL-3.0 |
| GStreamer, GLib, libintl, libsndfile family | video and sound in games | LGPL-2.1-or-later |
| FFmpeg, x264, x265 | video decoding | GPL-2.0-or-later as built |
| ICU 68.2 | Unicode library that .NET games need | Unicode licence (permissive) |
| cnc-ddraw, d3d8to9 | older 2D and DirectX 8 games | MIT, BSD-2-Clause |
| Dobby | used inside the Steam module | Apache-2.0 |
| SDL2, SDL3 | controllers | zlib |
| FreeType, libpng, libvpx, Opus, Ogg, Vorbis, FLAC, dav1d, SVT-AV1, Orc, Brotli, PCRE2 | fonts, sound, video | permissive (BSD, zlib and similar) |
| GnuTLS, Nettle, GMP, libidn2, libunistring, libtasn1, p11-kit, mpg123, LAME | secure connections, sound | LGPL (some dual with GPL), p11-kit BSD |
| OpenSSL | secure connections | Apache-2.0 |

Never included: Steam, games, Microsoft DLLs, CrossOver, dgVoodoo, and the dxvk-async patch (it has no licence).

The video, sound, font and network libraries are unmodified Homebrew builds. Their sources and build recipes are at
https://formulae.brew.sh under the same names.
