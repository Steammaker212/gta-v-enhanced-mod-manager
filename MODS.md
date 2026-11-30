# Download the mods

Every link below is the **author's own page**. Nothing is bundled or reuploaded here, and the launcher never starts a
download by itself. Download the archive, put it in `mods\`, then use **Install mods → Install everything**.

The installers match file names loosely, so you do not need to rename anything. Keep the archives zipped if you like;
`.zip` is read directly, and `.7z` / `.rar` need [7-Zip](https://7-zip.org/).

## Core

### Script Hook V — v3889.0 / 1158.13

- **Page:** <https://www.dev-c.com/gtav/scripthookv/>
- **Get:** the **Download** zip on that page (`ScriptHookV_3889.0_1158.13.zip`, about 1.6 MB).
- **The manager takes:** `bin\ScriptHookV.dll` + `bin\xinput1_4.dll`, and creates `args.txt` with `-nobattleye`.
- **Do not copy:** `NativeTrainer.asi`. It is the Legacy trainer, clashes with Menyoo, and is not needed.

### ScriptHookVDotNet Enhanced — 3.9.x

- **Page:** <https://github.com/Chiheb-Bacha/ScriptHookVDotNetEnhanced/releases/latest>
- **Get:** the latest **Enhanced** release zip (about 2.6 MB).
- **The manager takes:** `ScriptHookVDotNet.asi`, `.ini`, `ScriptHookVDotNet2.dll`, `ScriptHookVDotNet3.dll`,
  `MinHook.x64.dll`.
- **Wrong download:** the normal ScriptHookVDotNet. It closes GTA V Enhanced about 20 seconds after loading; the
  installer checks the build and refuses it.

## Visuals

### NaturalVision Enhanced — Next-Gen Graphics Update #3 V2

- **Page:** <https://www.patreon.com/razedmods> (the current build is previewed at
  <https://downloads.razedmods.com/enhanced>).
- **Get:** the current Enhanced release. The archive is about **6.3 GB**.
- **What matters:** the folder named **`Main Package`**. It contains `NVE.asi`, `NVE.bin`, `NVE.ini`, `onigiri.asi`
  and `onigiri\`.
- **The manager does:** copies the contents of `Main Package` into the game folder, then installs NVE's ReShade
  shaders and selects `NVE.ini`.
- **Never:** put `OpenIV.asi` or `OpenRPF.asi` next to NVE. NVE stops at startup if it sees OpenIV.

### GTA VI-Inspired HUD — 2.8.2 (Enhanced)

- **Page:** <https://www.nexusmods.com/gta5enhanced/mods/2094>
- **Get:** `GTA-VI-Inspired-HUD-2.8.2-Enhanced.oiv` (about 112 MB), or the Nexus zip that contains it.
- **The manager does:** installs the scripts, the `vihud`, `vihudfonts` and `vihudanims` packs into NVE's loader, and
  adds their lines to `dlclist.xml`. No OIV Package Installer is needed.
- **Wrong download:** `…-Legacy.oiv` (crashes Enhanced) and `…-LoadingScreens-Enhanced.oiv` (an optional extra that
  needs a manual CodeWalker step). The manager filters both out.

### Lively World Expansion — 3.7.2 (Enhanced)

- **Page:** <https://livelyworldexpansion.com/> — the Enhanced package is on the
  [LWE Patreon](https://www.patreon.com/livelyworldexpansion).
- **Get:** the **Enhanced Single Player** package, about **2.0 GB**. It contains `LWE Enhanced - High Density`,
  `- Medium Density` and `- Low Density`.
- **The manager does:** unpacks the zip once if needed, installs exactly one density, and rewrites LWE's five
  `dlclist.xml` lines. Switch density later from the window or menu 3.
- **Wrong download:** the Legacy package. The window and `-Install lwe` reject more than one density at a time.

### NextGen Euphoria — 1.3

- **Page:** <https://www.nexusmods.com/gta5enhanced/mods/1>
- **Get:** the main file (about **14 KB**, a `.rar`). It contains `physicstasks.ymt`.
- **The manager does:** unpacks the `.rar` with 7-Zip and puts `physicstasks.ymt` in
  `onigiri\platform\data\tune` so it works alongside NVE.
- **OpenRPF mode:** without NVE it goes inside `mods\update\update.rpf\x64\data\tune` through the local RPF bridge.

## Extras

### Menyoo — 2.4.4 (Enhanced & Legacy)

- **Page:** <https://www.gta5-mods.com/scripts/menyoo-2-0>
- **Get:** the current `MenyooSP` zip (about 6.1 MB).
- **The manager does:** copies `Menyoo.asi` and `menyooStuff`, keeping your existing Menyoo settings and vehicles.
  **F8** opens the menu in game.

### XtremeTool — 1.2 (Enhanced)

- **Page:** <https://www.gta5-mods.com/misc/xtremetool-enhanced>
- **Get:** the zip (about 60 KB).
- **The manager does:** copies `XtremeTool.asi` and `XtremeTool.ini`. The `.ini` controls heap sizes, ped/vehicle
  limits and stream memory; edit it after installing if you want different limits.

## Tools

### ReShade — 6.7+

- **Page:** <https://reshade.me/>
- **Get:** the installer, choose **Grand Theft Auto V Enhanced**, and use the standard effects. The manager then
  tracks `ReShade.asi`, installs NVE's own `reshade-shaders` and selects `NVE.ini`.
- **Overlay:** Insert by default; the manager can change it to Home / End / F10–F12 / PageUp / PageDown / Tilde.
- **Add-ons:** NVE's RenoDX `*.addon64` switches with ReShade, so Online mode turns both off.

### 7-Zip — latest

- **Page:** <https://7-zip.org/>
- **Why:** `.7z` and `.rar` archives (NextGen Euphoria is a `.rar`). `.zip` and `.oiv` need nothing extra.

### OpenRPF — optional, only without NVE

- **Page:** <https://www.gta5-mods.com/tools/openrpf-openiv-asi-for-gta-v-enhanced>
- **Why:** an alternative mods-folder loader. **Do not install it next to NVE**; NVE's `onigiri` replaces it and NVE
  exits at startup if OpenRPF is present.

### OIV Package Installer — optional, only without NVE

- **Page:** <https://www.gta5-mods.com/tools/oiv-package-installer>
- **Why:** only for OpenRPF mode. With NVE the manager reads each package's `assembly.xml` itself, so you never need
  CodeWalker's OIV installer for the supported mods.

## After downloading

1. Put every archive in `mods\`.
2. Open the launcher → **Install mods → Install everything**.
3. **Verify installs**. It checks the loader, scripts, packs, `dlclist.xml` and the graphics profile.
4. Launch **PLAY STORY MODE**.

If a download is missing, **Install everything** skips that mod and says so in the summary. Nothing prompts, and
nothing already installed is overwritten.

## Expected size at a glance

| Download | Approx. size |
| --- | --- |
| NaturalVision Enhanced | 6.3 GB |
| Lively World Expansion | 2.0 GB |
| GTA VI-Inspired HUD | 126 MB |
| Menyoo | 6.1 MB |
| SHVDNE | 2.6 MB |
| Script Hook V | 1.6 MB |
| XtremeTool | 60 KB |
| NextGen Euphoria | 14 KB |

Allow about 20 GB free while NVE is unpacked and copied, on top of the game's own files.
