# GTA V Enhanced Mod Manager

A dark, single-window launcher for a **Story Mode** GTA V Enhanced install. It installs the NaturalVision stack in
the order that actually works, keeps every mod switchable, applies a tested flicker-free quality profile, and refuses
to start GTA Online while a mod file is still active.

![The launcher](docs/screenshot.png)

> Story Mode only. GTA Online uses BattlEye; the launcher turns every managed mod off and checks the folder before it
> starts Online.

## Quick start

1. Download the mods from their official pages — see **[MODS.md](MODS.md)**. Nothing is bundled with this project.
2. Put the archives in `mods\`. They can stay zipped; the installers read them.
3. Double-click **`GTAV-Enhanced-Launcher.ps1`** for the window, or **`Launch GTA V Enhanced.bat`** for the console
   manager and every repair option.
4. **Install mods → Install everything**. Existing mods are left alone; missing downloads are skipped.
5. **Verify installs**. Every required file, loader and dlclist line is checked.
6. **PLAY STORY MODE**.

The first full setup can take a while: NVE alone is about 6.3 GB to unpack and copy.

## What it does

- Installs **Script Hook V**, **ScriptHookVDotNet Enhanced**, **NaturalVision Enhanced**, the **GTA VI-Inspired HUD**,
  **Lively World Expansion** (High / Medium / Low), **NextGen Euphoria**, **Menyoo** and **XtremeTool**, and tracks
  **ReShade**.
- **Install everything** runs that list in the tested order, never prompts for a missing file, and never reinstalls a
  mod that is already tracked.
- **Verify installs** is a file-by-file health check with a non-zero exit code for scripts and automation.
- Turns mods **ON/OFF** without copying gigabytes: plugin files get a `.off` suffix, DLC packs are added or removed
  from `dlclist.xml`. `ReShade` and its `*.addon64` add-ons switch together.
- **LWE density switching** moves the old packs to quarantine and rewrites only LWE's five lines.
- **Uninstall** moves files to `<game>\_ModManager_Quarantine\<date>\`; nothing is deleted.
- **GTA Online** mode turns everything off first and refuses to launch if an active `.asi`, `.addon64` or loader is
  left behind. The Story Mode selection is remembered.
- Applies the **quality graphics profile** and repairs **NVE's ReShade shaders** in one step.
- Lists every author's **download page** inside the window and in **[MODS.md](MODS.md)**.

## The tested install order

The order matters because the later mods live inside the earlier ones:

| # | Mod | Why it is here |
| --- | --- | --- |
| 1 | Script Hook V | Provides `ScriptHookV.dll` and the Enhanced ASI loader (`xinput1_4.dll`). Nothing else loads without it. |
| 2 | SHVDNE | The Enhanced .NET script host. The normal ScriptHookVDotNet closes Enhanced after a few seconds. |
| 3 | NaturalVision Enhanced | Installs `onigiri.asi`, `onigiri\` and NVE's own `dlclist.xml`. Packs are read from `onigiri\dlcpacks`. |
| 4 | GTA VI-Inspired HUD | Scripts go in `scripts\`; the `vihud`, `vihudfonts` and `vihudanims` packs go into NVE's loader. |
| 5 | Lively World Expansion | One density only. Its packs go into `onigiri\dlcpacks` and its lines into NVE's `dlclist.xml`. |
| 6 | NextGen Euphoria | `physicstasks.ymt` goes to `onigiri\platform\data\tune`. It works alongside NVE. |
| 7 | Menyoo | `Menyoo.asi` + `menyooStuff`. F8 opens it in game. |
| 8 | XtremeTool | `XtremeTool.asi` + `.ini`; raises crowd, heap and stream limits. |
| 9 | ReShade + NVE look | ReShade installs itself from reshade.me; the manager tracks it, installs NVE's shaders and selects `NVE.ini`. |

**Never** put `OpenIV.asi` or `OpenRPF.asi` next to NVE. NVE's `onigiri` loader replaces them, and NVE exits at
startup if it sees OpenIV. "Scan and fix" offers to quarantine the leftovers.

## The look: maximum quality, no shadow flicker

NVE ships its own ReShade shaders and `NVE.ini`. If only some NVE files were copied, ReShade loads zero effects and
the game's Shader Quality can stay at Normal; NVE's custom shadows then look blocky, flicker or disappear.

The **Graphics** tab applies the tested profile to the game's `settings.xml` (a backup is made first):

- **Shadow Quality = Very High (`3`)** — `2` is only High, and this was the biggest missing setting.
- **Shader Quality = Very High**, **Tessellation = Very High**, **DoF = Normal**.
- **Soft Shadows = Softer**, **Long Shadows = Off**.
- **RT Shadows and RT Character Shadows = Off** — Enhanced's RT shadow denoiser flickers even on a clean install;
  standard Very High shadows at Softer are cleaner.
- **Extended Shadows Distance = 1.0** (`0/10` in the menu) and **Extended Distance Scaling = 0**.
- **DLSS = Quality**, sharpening `0.8`, **Reflex = On + Boost**, **VSync = Off**, **Frame Generation = Off**,
  **Motion Blur = 0**.
- **Refresh Rate = the monitor's rate** (179 Hz on the reference 180 Hz panel).

`-FixLook` (or **Graphics → Repair NVE look**) also copies NVE's `reshade-shaders`, points `ReShade.ini` at them and
at `NVE.ini`, and drops effect references whose `.fx` file is not in the package.

The settings are applied with numeric comparison, so running the profile twice does not rewrite the file or make a
second backup. The game must be closed: it rewrites `settings.xml` when it exits.

## Download pages

| Mod | Version used here | Official page |
| --- | --- | --- |
| Script Hook V | v3889.0 / 1158.13 | <https://www.dev-c.com/gtav/scripthookv/> |
| ScriptHookVDotNet Enhanced | 3.9.0.6 | <https://github.com/Chiheb-Bacha/ScriptHookVDotNetEnhanced/releases/latest> |
| NaturalVision Enhanced | Next-Gen Update #3 V2 | <https://www.patreon.com/razedmods> |
| GTA VI-Inspired HUD | 2.8.2 (Enhanced) | <https://www.nexusmods.com/gta5enhanced/mods/2094> |
| Lively World Expansion | 3.7.2 (Enhanced) | <https://livelyworldexpansion.com/> |
| NextGen Euphoria | 1.3 | <https://www.nexusmods.com/gta5enhanced/mods/1> |
| Menyoo | 2.4.4 (Enhanced & Legacy) | <https://www.gta5-mods.com/scripts/menyoo-2-0> |
| XtremeTool | 1.2 (Enhanced) | <https://www.gta5-mods.com/misc/xtremetool-enhanced> |
| ReShade | 6.7+ | <https://reshade.me/> |

**[MODS.md](MODS.md)** lists what to grab from each page, the file names and sizes, and which downloads are the wrong
edition. `links.json` is the single source for the pages shown in the window.

## The crash this project was built around

`OpenIV.asi` was in the game folder as a **0-byte file**. NaturalVision Enhanced checks for that name at startup and
stops the game:

> OpenIV.asi is not supported in Enhanced. Please remove the file. The game will exit now.

Enhanced needs either **OpenRPF** (loads a `mods` folder) **or NVE's own loader (onigiri)** — never OpenIV/OpenRPF next
to NVE. The manager quarantines `OpenIV.asi` and the 2015 Legacy `dinput8.dll`, and a fresh scan is clean.

## Window

- **Overview** — every tracked mod with its real ON/OFF state, counts, LWE density, and Story/Online buttons.
  Click a mod's **ON/OFF badge** to switch just that mod; double-click its row for its download page.
- **Install mods** — one mod, any archive or extracted folder, LWE density, **Install everything**, **Verify installs**.
- **Downloads** — the authors' pages with an **Open page** button, plus shortcuts to `mods\`, `MODS.md` and `README.md`.
- **Graphics** — the profile summary, **Apply quality profile**, **Repair NVE look**.
- **Activity** — the manager's real output for every job, with elapsed time and exit codes.
- **Tools** — open the full console manager, the game folder, the README, or refresh the state.

The window only reads `state.json` and runs the manager. It never copies or deletes mod files itself.

## Command line

Run from this folder with `powershell -NoProfile -ExecutionPolicy Bypass -File .\GTAV-Enhanced-ModManager.ps1`.

| Switch | What it does |
| --- | --- |
| `-ScanOnly` | List problems, change nothing. |
| `-Fix` | Apply every safe fix. |
| `-Status` | Show what is installed / ON / OFF. |
| `-Verify` | File-by-file install check; exit `1` on blocking problems. |
| `-Install all` | Install every download found in `mods\` in the tested order. |
| `-Install shv\|shvdne\|menyoo\|xtreme\|nve\|hud\|lwe\|nge\|reshade\|custom` | Install one component. |
| `-Density high\|medium\|low` | LWE density for `-Install lwe`. |
| `-Source "<file\|folder>"` | Use a specific download (.zip/.7z/.rar/.oiv/folder). |
| `-Clean` | Turn everything off for Online, keeping the saved selection. |
| `-PrepareOnline` | Turn everything off, then exit `1` if active mod files remain. |
| `-Restore` | Turn the saved selection back on. |
| `-Toggle <key>` | Turn one mod ON/OFF (`HUD`, `LWE`, `NVE`, `MENYOO`, ...). |
| `-ApplyGraphics` | Apply only the quality graphics profile (no shader copy). |
| `-FixLook` | Install NVE's ReShade shaders and apply the quality profile. |
| `-Links` | Print the authors' download pages. |
| `-GamePath "<folder>"` | Override the game folder. |
| `-Screenshot <path>` (GUI) / `-ScreenshotPage` | Render the window to a PNG (used for `docs/screenshot.png`). |

`-Install custom -Source "<path>"` installs without dialogs. The path can be an archive, an extracted folder or a
single `.oiv`; the package's `assembly.xml` names the real DLC pack.

## Profiles

Menu 3 → **S** saves the current ON set under a name (for example `Story`, `Online`, `Graphics only`). **L** applies one
with the same toggle logic, **P** lists them, **D** deletes one. Profiles live in `state.json` next to the component
state (under `%LOCALAPPDATA%\GTAVEnhancedModManager`).

## LWE has options (and you can switch any time)

LWE ships three densities. Menu 2 → LWE lists every option it finds with its size and the one installed. Pick one (or
type `high` / `medium` / `low`). Switching later quarantines the old density's packs, installs the new ones, and
rewrites the five `dlclist.xml` lines (`lwecity…`, `lwedesert…`, `lweforest…`, `lwemountains…`, `lweprops`).

The manager accepts the **extracted package**, one **density folder**, the **LWE zip** (unpacked once, then removed),
or **LWE's own NVE package** (`onigiri\dlcpacks\lwe*`). With NVE installed the `.oiv` packs are read through
`assembly.xml`; you are never sent to the CodeWalker OIV installer in that mode.

## ReShade

Menu 2 → **10 ReShade** (or the ReShade entry in menu 3) opens:

- **Preset** — lists every `.ini` with a `Techniques=` line and writes it to `[GENERAL] PresetPath`.
- **Overlay key** — Home / Insert / End / F10–F12 / PageUp / PageDown / Tilde, or a key code.
- **Performance mode** — on/off in `[GENERAL] PerformanceMode`.
- **Shader paths** — repairs `EffectSearchPaths` / `TextureSearchPaths`.
- **Fix the NVE look** — copies NVE's shaders and applies the shadow-safe graphics settings.

`ReShade.asi` is an ASI plugin, so the normal `.off` toggle works; its `*.addon64` add-ons (NVE's RenoDX) switch with
it, while `ReShade.ini` and the shaders stay in place.

## OpenRPF (the other loader)

With **OpenRPF** and no NVE, LWE and NextGen Euphoria can use `mods\update`. The packs go to
`mods\update\x64\dlcpacks` and their lines are edited inside `mods\update\update.rpf` through the small local **RPF
bridge**. The first time, it offers to copy the game's ~3 GB `update\update.rpf` into `mods\update` and convert that copy
to OPEN (the format OpenRPF loads). No CodeWalker window and no manual OIV installer are involved.

Build the bridge once with `tools\Build-RpfBridge.ps1` (needs the .NET SDK and internet). Its binary lives in
`%LOCALAPPDATA%\GTAVEnhancedModManager\tools`, not in this folder. CodeWalker has no redistribution license, so the
bridge is deliberately local-only and is not shipped with the launcher.

## Any mod with a tree

Menu 2 → **9 Other mod** accepts a `.zip/.7z/.rar` or an extracted folder. It:

1. reads the mod's `tree.txt` (any `*tree*.txt`) when present and reports what it lists;
2. prefers a `Put in main folder` / `Main folder` / `Game folder` subfolder when the archive has one;
3. builds a plan: `.asi` files (+ their `.ini/.dll`) go to the game folder, `scripts` and `menyooStuff` merge, any
   `.oiv` package is installed from its own `assembly.xml` (packs and scripts), any folder with `dlc.rpf` becomes a DLC
   pack and is registered in `dlclist.xml`;
4. shows the plan before copying, then records the mod so menu 3/4 work on it.

## Where each mod is installed

| Mod | Files | Packs |
| --- | --- | --- |
| Script Hook V | `ScriptHookV.dll`, `xinput1_4.dll`, `args.txt` | — |
| SHVDNE | the 5 files in the game folder | — |
| Menyoo | `Menyoo.asi`, `menyooStuff\` (your settings are kept) | — |
| XtremeTool | `XtremeTool.asi`, `XtremeTool.ini` | — |
| NaturalVision Enhanced | `NVE.asi`, `NVE.bin`, `NVE.ini`, `onigiri.asi`, `onigiri\` | — |
| GTA VI HUD | `ViMinimap.asi`, `ViPreload.asi`, `scripts\` | `onigiri\dlcpacks\vihud*`, in NVE's `dlclist.xml` |
| LWE | nothing | `onigiri\dlcpacks\lwe*` + NVE's `dlclist.xml`, or `mods\update\x64\dlcpacks\lwe*` with OpenRPF |
| NextGen Euphoria | `onigiri\platform\data\tune\physicstasks.ymt`, or inside `mods\update\update.rpf\x64\data\tune` | — |
| ReShade | `ReShade.asi`, `ReShade.ini`, `reshade-shaders\`, `*.addon64` | — |

`.oiv` mods install **without** the OIV Package Installer: the manager reads `assembly.xml` and puts scripts, root
`.asi` files and DLC packs where the active loader reads them.

## Good to know

- **LWE + NVE**: packs go into `onigiri\dlcpacks` and their lines into NVE's own `dlclist.xml`. Never copy LWE's
  `dlclist.xml` over NVE's.
- **HUD and LWE read as OFF when their dlclist lines are gone**, even though their packs stay in `onigiri\dlcpacks`.
  Online removes the lines; the packs are left in place for the one-click Story restore, not deleted.
- **NextGen Euphoria works with NVE.** Menu 3 toggles either form; menu 4 removes it cleanly.
- In game: **Settings → Graphics → Screen Type = Windowed Borderless**, **Refresh Rate = your monitor's maximum**,
  language English, and keep **F5/F6/F7** free of trainer keys (the HUD uses them to switch characters).
- `NativeTrainer.asi` clashes with Menyoo on the same keys; "Scan and fix" offers to quarantine it.
- Mods are for Story Mode. Use **PLAY GTA ONLINE** so every mod is switched off before BattlEye starts; the selection
  is remembered, so **PLAY STORY MODE** brings those mods back afterwards.

## Safety and housekeeping

- The launcher **never downloads mods**; it only opens the authors' pages.
- Removals go to `_ModManager_Quarantine\<date>\`; delete that folder yourself to free the space.
- `settings.xml`, `dlclist.xml`, `ReShade.ini` and every file the manager rewrites are backed up next to the original.
- Every action checks that GTA V is closed first.
- `mods\` (downloads) and local build output are **not** committed.

## Repository layout

```
GTAV-Enhanced-Launcher.ps1     entry point (starts the GUI)
GTAV-Enhanced-Gui.ps1          the window
GTAV-Enhanced-ModManager.ps1   installers, state, scan, ON/OFF, profiles, CLI
Launch GTA V Enhanced.bat      console manager
links.json                     download pages used by the window and -Links
MODS.md                        what to download and where
docs/screenshot.png            current window screenshot
tools/Build-RpfBridge.ps1      optional OpenRPF helper builder
tools/RpfBridge/               its source project (binary is built outside the repo)
mods/                          your downloads (git-ignored)
```

## Requirements

- Windows 10 or 11, Windows PowerShell 5.1 (built in).
- GTA V **Enhanced** (`GTA5_Enhanced.exe`); this does not manage Legacy.
- 7-Zip for `.7z` / `.rar` downloads (NextGen Euphoria ships as `.rar`).
- About 20 GB free for the NVE unpack plus the game's own files.
- The mods are the authors' work. Download them from their pages; do not reupload them.
