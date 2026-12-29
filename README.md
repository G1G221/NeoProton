# NeoProton

Play Windows games from the normal Steam for Mac. NeoProton adds itself to Steam's **Compatibility** menu, like
Proton on the Steam Deck. No Terminal, no virtual machine, no CrossOver.

**This is a beta.** It was built and tested on one Mac (MacBook Neo, A18 Pro, 8 GB, macOS 27.3). Expect problems,
and please report them in Issues.

## Support the project

I'm Roma. I make NeoProton alone, on one MacBook Neo with 8 GB of memory. It is free and open source, and it will
stay that way.

**Current goal: $200.** About half is one year of Apple Developer signing, which lets NeoProton open on your Mac
without a security warning. The other half is a month of the AI coding tools I build NeoProton with. After that, the
plan is a used MacBook with 16 GB, so games get tested on more than one small Mac.

If NeoProton works for you and you want to say thanks, even the price of one coffee helps:
[Support NeoProton on Ko-fi](https://ko-fi.com/g1g221). Nothing in NeoProton depends on it. People who helped are in
[SUPPORTERS.md](SUPPORTERS.md), if they want to be.

## What you need

- A Mac with Apple Silicon and macOS 27.3 or newer
- [Steam for Mac](https://store.steampowered.com/about/) in the Applications folder

## Install

1. Download `NeoProton.dmg` from [Releases](../../releases) and open it.
2. Drag **NeoProton** to **Applications**, open it and click **Install**. Steam closes during this. The first time,
   macOS wants your permission to change Steam: NeoProton opens the right settings page, you turn on one switch, and
   the installation continues when you come back.
3. In Steam, open a game's **Properties → Compatibility** and choose **NeoProton 11**. Then press Play.

The first start of a game takes longer, because its Windows folder is created then.

To remove it, open NeoProton and click **Remove from Steam**. Games and saves stay.

## Updates

NeoProton updates itself. Once a day, after a game or when you open the app, it looks at this page's releases,
downloads the files that changed (the whole app if it is several versions behind) and installs them while no game is
running. It also replaces NeoProton in Applications with the new version. An update must carry NeoProton's
Apple signature, or it is thrown away. You can turn this off in the app.

## What works

| Games | How |
|---|---|
| DirectX 8 and older 2D games (DirectDraw) | d3d8to9 and cnc-ddraw, chosen automatically |
| DirectX 9 | DXVK on KosmicKrisp (Vulkan on Metal) |
| DirectX 10 and 11 | DXMT (Metal) |
| DirectX 12 (new, 64-bit) | vkd3d-proton on KosmicKrisp |
| OpenGL and Vulkan | macOS OpenGL, KosmicKrisp |
| 32-bit and 64-bit Windows programs | Wine from Valve's Proton Experimental with FEX, without Rosetta |

The right one is picked for each game by itself. Games with kernel anti-cheat do not work. DirectX 12 games that
depend on what the Mac's Vulkan driver lacks (ray tracing, mesh shaders, sparse textures) may not start or may
show errors.

**Games with VAC** (Counter-Strike 2, Team Fortress 2 and others): in the game's Properties → Compatibility choose
**NeoProton 11 VAC**. It runs the real Windows Steam in the background. On the first start it downloads Steam from
Valve and asks you to sign in once, by password or with the QR code in the Steam app on your phone. After that you
just press Play. This part is new, so treat it as a beta.
NeoProton does not try to get around any anti-cheat.

NeoHUD, a small FPS and temperature display, is built in: turn on **Metal HUD** in the same Compatibility panel.

To record a clip of a game, press **Option+Shift+R** in the game with NeoHUD on, and again to stop. A sound
confirms each press. Clips are saved in `Movies/NeoGameRunner`.

## What it changes on your Mac

- Adds one module to `/Applications/Steam.app` and signs the app again. **Remove from Steam** takes the module out.
- Puts its files in `~/Library/Application Support/NeoProton` and `NeoWine`, and two tools in Steam's
  `compatibilitytools.d`.
- Keeps downloaded updates in `~/Library/Application Support/NeoProton Updates` until they are installed.
- Nothing else by default. The launch options `NEO_FAST=1 %command%` turn on speed tweaks for one game: Metal 4, other
  apps on the efficiency cores, idle memory freed. They can make a game less stable.
- If a game crashes or does not start, a report is written to `~/Library/Application Support/NeoProton/reports`. It is
  sent only if you said yes in the app: the game, its log, your Mac model and macOS version, without your name, folders,
  mail or Steam ID. The most common problems are fixed first, in weekly updates.

## Source and licence

NeoProton is free software under the [GNU GPL v3](LICENSE). It stands on Wine, Proton, Proton-GE, NotProton, FEX,
DXVK, DXMT and Mesa. [THIRD_PARTY.md](THIRD_PARTY.md) lists every part and its licence, and `patches/` has our changes
with the exact upstream versions. The complete Wine source is attached to each release.

NeoProton is not made or endorsed by Valve or Apple. Steam and Proton are trademarks of Valve Corporation.
