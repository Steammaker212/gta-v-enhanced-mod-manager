#Requires -Version 5.1
<#
  GTAV-Enhanced-ModManager.ps1  (v3.2)

  Mod manager + launcher for GTA V Enhanced (GTA5_Enhanced.exe only).

  What it does
    - Repairs the usual crash causes (OpenIV.asi in the game folder, dsound.dll,
      stale Legacy ASI loader, zero-byte .asi files, bad ScriptHookVDotNet.ini...).
    - Installs Script Hook V, ScriptHookVDotNet Enhanced, NaturalVision Enhanced,
      the GTA VI-Inspired HUD (.oiv), Lively World Expansion (.oiv packs) and
      NextGen Euphoria (physicstasks.ymt), each in the place that version reads.
    - Tracks ReShade and configures its preset, overlay key, performance mode and shader paths.
    - Turns every mod ON/OFF without copying gigabytes (plugin files get a .off
      suffix, dlc packs are added/removed from dlclist.xml).
    - Uninstalls: files are moved to <game>\_ModManager_Quarantine\<date>\ first,
      so nothing is destroyed by accident.

  Usage
    powershell -ExecutionPolicy Bypass -File .\GTAV-Enhanced-ModManager.ps1
    ... -ScanOnly              scan and list problems, change nothing
    ... -Fix                   scan and apply every safe fix
    ... -Status                show what is installed / ON / OFF
    ... -Install hud           install a mod without the menu (shv, shvdne, nve,
                               hud, lwe, nge); add -Source "<file or folder>"
    ... -Density high          pick the LWE density for -Install lwe
    ... -Clean / -Restore      turn everything off for Online / restore the saved ON set
    ... -PrepareOnline         turn everything off, then exit 1 if active mod files remain
    ... -FixLook               install NVE's ReShade shaders + shadow-safe graphics settings
    ... -ApplyGraphics         apply only the quality graphics profile (no shader copy)
    ... -Verify                file-by-file install check (exit 1 when something is broken)
    ... -Links                 list the authors' download pages
    ... -Install all           install every download in mods\ in the tested order
    ... -Toggle <key>          turn one mod ON/OFF (HUD, LWE, NVE, MENYOO, ...)
    ... -GamePath "<folder>"   override the game folder
#>
[CmdletBinding()]
param(
    [string]$GamePath,
    [switch]$ScanOnly,
    [switch]$Fix,
    [switch]$Status,
    [ValidateSet('shv', 'shvdne', 'menyoo', 'xtreme', 'nve', 'hud', 'lwe', 'nge', 'reshade', 'custom', 'all')]
    [string]$Install,
    [string]$Source,
    [ValidateSet('high', 'medium', 'low')]
    [string]$Density,
    [string]$Toggle,
    [switch]$Clean,
    [switch]$Restore,
    [switch]$PrepareOnline,
    [switch]$FixLook,
    [switch]$ApplyGraphics,
    [switch]$Verify,
    [switch]$Links
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression.FileSystem
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

$script:ExeName   = 'GTA5_Enhanced.exe'
$script:Session   = Get-Date -Format 'yyyyMMdd-HHmmss'
$script:StateDir  = Join-Path $env:LOCALAPPDATA 'GTAVEnhancedModManager'
$script:StateFile = Join-Path $script:StateDir 'state.json'
$script:ModsDir   = Join-Path $PSScriptRoot 'mods'
$script:Game      = $null
$script:Store     = $null
$script:GameVersion = ''
$script:C         = @{}
$script:Profiles  = @{}
$script:HudPacks  = @('vihud', 'vihudfonts', 'vihudanims')
$script:Findings  = New-Object System.Collections.Generic.List[object]
$script:NoPromptDownloads = $false   # -Install all: never stop for a file picker
$script:LastNveSource     = ''       # the NVE zip used by -Install nve, reused for -FixLook
$script:LweStagedRoot     = ''       # LWE package unpacked from a zip, removed after install
$script:HudStagedOiv      = ''       # HUD .oiv extracted from a zip, removed after install

$script:ComponentNames = [ordered]@{
    'SHV'     = 'Script Hook V + ASI loader'
    'SHVDNE'  = 'ScriptHookVDotNet Enhanced'
    'MENYOO'  = 'Menyoo'
    'XTREME'  = 'XtremeTool'
    'NVE'     = 'NaturalVision Enhanced'
    'HUD'     = 'GTA VI-Inspired HUD'
    'LWE'     = 'Lively World Expansion'
    'NGE'     = 'NextGen Euphoria'
    'RESHADE' = 'ReShade'
}

# ============================ helpers ============================
function Say {
    param([string]$Level, [string]$Text)
    $colors = @{ OK = 'Green'; INFO = 'Gray'; WARN = 'Yellow'; ERR = 'Red'; STEP = 'Cyan' }
    Write-Host ('[{0,-4}] {1}' -f $Level, $Text) -ForegroundColor $colors[$Level]
}
function Ask-YesNo([string]$Question) { (Read-Host "$Question [y/N]") -match '^\s*y(es)?\s*$' }
function InGame([string]$Rel) { Join-Path $script:Game $Rel }
function Has([string]$Rel) { Test-Path -LiteralPath (InGame $Rel) }
function Ensure-Dir([string]$Path) {
    if ($Path -and -not (Test-Path -LiteralPath $Path)) { New-Item -ItemType Directory -Path $Path -Force | Out-Null }
}
function Test-IsAdmin {
    ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
        [Security.Principal.WindowsBuiltInRole]::Administrator)
}
function Test-GameRunning {
    [bool](Get-Process -Name 'GTA5_Enhanced', 'GTA5_Enhanced_BE', 'PlayGTAV' -ErrorAction SilentlyContinue)
}
function Test-WriteAccess([string]$Dir) {
    try {
        $probe = Join-Path $Dir ('.mm_write_' + [guid]::NewGuid().ToString('N') + '.tmp')
        [IO.File]::WriteAllText($probe, 'x')
        Remove-Item -LiteralPath $probe -Force
        $true
    } catch { $false }
}
function Get-LongPath([string]$Path) {
    if ($Path.Length -ge 240 -and -not $Path.StartsWith('\\?\')) { return '\\?\' + $Path }
    $Path
}

function Pick-File([string]$Title, [string]$Filter) {
    $d = New-Object System.Windows.Forms.OpenFileDialog
    $d.Title = $Title
    $d.Filter = $Filter
    if (Test-Path -LiteralPath $script:ModsDir) { $d.InitialDirectory = $script:ModsDir }
    if ($d.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) { return $d.FileName }
    $null
}
function Pick-Folder([string]$Description) {
    $d = New-Object System.Windows.Forms.FolderBrowserDialog
    $d.Description = $Description
    if (Test-Path -LiteralPath $script:ModsDir) { $d.SelectedPath = $script:ModsDir }
    if ($d.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) { return $d.SelectedPath }
    $null
}

function Get-QuarantineDir {
    $dir = InGame "_ModManager_Quarantine\$script:Session"
    Ensure-Dir $dir
    $dir
}
function Move-ToQuarantine([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path)) { return }
    $rel = $Path.Substring($script:Game.Length).TrimStart('\')
    $dest = Join-Path (Get-QuarantineDir) $rel
    Ensure-Dir (Split-Path -Parent $dest)
    if (Test-Path -LiteralPath $dest) { $dest = "$dest.$([guid]::NewGuid().ToString('N').Substring(0,4))" }
    try {
        Move-Item -LiteralPath $Path -Destination $dest -Force
    } catch {
        # A junction or another volume: copy, then remove the original.
        if (Test-Path -LiteralPath $Path -PathType Container) {
            Copy-Item -LiteralPath $Path -Destination $dest -Recurse -Force
            Remove-Item -LiteralPath $Path -Recurse -Force
        } else {
            Copy-Item -LiteralPath $Path -Destination $dest -Force
            Remove-Item -LiteralPath $Path -Force
        }
    }
    Say OK "Moved $rel -> _ModManager_Quarantine\$script:Session\"
}
function Backup-File([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path)) { return }
    $bak = "$Path.bak"
    if (-not (Test-Path -LiteralPath $bak)) { Copy-Item -LiteralPath $Path -Destination $bak }
}

# ---- ini ----
function Get-IniValue([string]$Path, [string]$Section, [string]$Key) {
    if (-not (Test-Path -LiteralPath $Path)) { return $null }
    $inside = $false
    foreach ($line in [IO.File]::ReadAllLines($Path)) {
        if ($line -match '^\s*\[(.+?)\]') { $inside = ($Matches[1] -ieq $Section); continue }
        if ($inside -and $line -match ('^\s*' + [regex]::Escape($Key) + '\s*=\s*([^;]*?)\s*(;.*)?$')) { return $Matches[1] }
    }
    $null
}
function Set-IniValue([string]$Path, [string]$Section, [string]$Key, [string]$Value) {
    $lines = New-Object System.Collections.Generic.List[string]
    if (Test-Path -LiteralPath $Path) { foreach ($l in [IO.File]::ReadAllLines($Path)) { $lines.Add($l) } }
    $inside = $false
    for ($i = 0; $i -lt $lines.Count; $i++) {
        if ($lines[$i] -match '^\s*\[(.+?)\]') { $inside = ($Matches[1] -ieq $Section); continue }
        if ($inside -and $lines[$i] -match ('^(\s*' + [regex]::Escape($Key) + '\s*=\s*)')) {
            Backup-File $Path
            $lines[$i] = $Matches[1] + $Value
            [IO.File]::WriteAllLines($Path, $lines)
            return $true
        }
    }
    $false
}

# ============================ state ============================
function Load-State {
    $script:C = @{}
    $script:Profiles = @{}
    $script:SavedGame = $null
    if (-not (Test-Path -LiteralPath $script:StateFile)) { return }
    try {
        $j = Get-Content -LiteralPath $script:StateFile -Raw | ConvertFrom-Json
        if ($j.PSObject.Properties['GamePath']) { $script:SavedGame = [string]$j.GamePath }
        if ($j.Profiles) {
            foreach ($p in $j.Profiles.PSObject.Properties) {
                $script:Profiles[$p.Name] = @($p.Value | Where-Object { $_ })
            }
        }
        if ($j.Components) {
            foreach ($p in $j.Components.PSObject.Properties) {
                $v = $p.Value
                $script:C[$p.Name] = @{
                    Enabled     = [bool]$v.Enabled
                    Files       = @($v.Files | Where-Object { $_ })
                    AllFiles    = @($v.AllFiles | Where-Object { $_ })
                    Packs       = @($v.Packs | Where-Object { $_ })
                    Dirs        = @($v.Dirs | Where-Object { $_ })
                    PacksDir    = [string]$v.PacksDir
                    DlcList     = [string]$v.DlcList
                    ToggleLines = [bool]$v.ToggleLines
                    Density     = [string]$v.Density
                    Installed   = [string]$v.Installed
                    Note        = [string]$v.Note
                    Label       = [string]$v.Label
                    Rpf         = [string]$v.Rpf
                    RpfInternal = [string]$v.RpfInternal
                    RpfSource   = [string]$v.RpfSource
                }
            }
        }
    } catch { Say WARN 'state.json could not be read - starting with an empty state.' }
}
function Save-State {
    Ensure-Dir $script:StateDir
    $out = [ordered]@{ GamePath = $script:Game; Components = [ordered]@{}; Profiles = [ordered]@{} }
    foreach ($k in @($script:C.Keys | Sort-Object)) { $out.Components[$k] = $script:C[$k] }
    foreach ($k in @($script:Profiles.Keys | Sort-Object)) { $out.Profiles[$k] = @($script:Profiles[$k]) }
    $out | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $script:StateFile -Encoding UTF8
}
function Get-Comp([string]$Key) {
    if ($script:C.ContainsKey($Key)) { return $script:C[$Key] }
    $null
}
function Save-Component([string]$Key, $Component) {
    $script:C[$Key] = $Component
    Save-State
}

# ---- dlclist.xml (NVE's onigiri\common\data\dlclist.xml is a plain file) ----
function Get-DlcItems([string]$ListPath) {
    if (-not (Test-Path -LiteralPath $ListPath)) { return @() }
    $t = [IO.File]::ReadAllText($ListPath)
    @([regex]::Matches($t, '(?i)<Item>\s*dlcpacks:[/\\]([^/\\<\s]+)') | ForEach-Object { $_.Groups[1].Value.ToLower() })
}
function Set-DlcItems {
    param([string]$ListPath, [string[]]$Add = @(), [string[]]$Remove = @())
    if (-not $ListPath -or -not (Test-Path -LiteralPath $ListPath)) {
        Say WARN "dlclist.xml not found: $ListPath"
        return $false
    }
    $bytes = [IO.File]::ReadAllBytes($ListPath)
    $bom = ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF)
    $text = [IO.File]::ReadAllText($ListPath)
    $nl = "`n"
    if ($text.Contains("`r`n")) { $nl = "`r`n" }
    $changed = $false

    foreach ($name in @($Add) + @($Remove)) {
        if (-not $name) { continue }
        $pattern = '(?im)^[ \t]*<Item>\s*dlcpacks:[/\\]' + [regex]::Escape($name) + '[/\\]?\s*</Item>[ \t]*\r?\n?'
        $new = [regex]::Replace($text, $pattern, '')
        if ($new -ne $text) { $text = $new; $changed = $true }
    }

    $toAdd = @()
    foreach ($name in @($Add)) {
        if (-not $name) { continue }
        if ($text -match ('(?i)dlcpacks:[/\\]' + [regex]::Escape($name) + '[/\\<]')) { continue }
        $toAdd += $name
    }
    if ($toAdd.Count) {
        $index = $text.LastIndexOf('</Paths>', [StringComparison]::OrdinalIgnoreCase)
        if ($index -lt 0) { Say ERR "No </Paths> in $ListPath"; return $false }
        $block = ''
        foreach ($name in $toAdd) { $block += "`t`t<Item>dlcpacks:/$name/</Item>$nl" }
        $lineStart = $text.LastIndexOf("`n", $index)
        if ($lineStart -lt 0) { $text = $text.Insert($index, $nl + $block) }
        else { $text = $text.Insert($lineStart + 1, $block) }
        $changed = $true
    }

    if (-not $changed) { return $false }
    Backup-File $ListPath
    [IO.File]::WriteAllText($ListPath, $text, (New-Object System.Text.UTF8Encoding($bom)))
    $true
}
function Test-PackSame([string]$A, [string]$B) {
    $fa = Join-Path $A 'dlc.rpf'
    $fb = Join-Path $B 'dlc.rpf'
    if (-not (Test-Path -LiteralPath $fa) -or -not (Test-Path -LiteralPath $fb)) { return $false }
    $ia = Get-Item -LiteralPath $fa
    $ib = Get-Item -LiteralPath $fb
    ($ia.Length -eq $ib.Length) -and ($ia.LastWriteTimeUtc -eq $ib.LastWriteTimeUtc)
}
function Get-LwePacks([string]$Root) {
    if (-not (Test-Path -LiteralPath $Root)) { return @() }
    @(Get-ChildItem -LiteralPath $Root -Directory -Filter 'lwe*' -ErrorAction SilentlyContinue | ForEach-Object {
        $density = 'any'
        if ($_.Name -match '(?i)(high|medium|low)$') { $density = $Matches[1].ToLower() }
        [pscustomobject]@{
            Name    = $_.Name.ToLower()
            Path    = $_.FullName
            Density = $density
            HasRpf  = (Test-Path -LiteralPath (Join-Path $_.FullName 'dlc.rpf'))
        }
    })
}
# ============================ game folder ============================
function Test-EnhancedFolder([string]$Path) {
    $Path -and (Test-Path -LiteralPath (Join-Path $Path $script:ExeName))
}
function Find-GamePath {
    if ($GamePath) {
        if (Test-EnhancedFolder $GamePath) { return (Resolve-Path -LiteralPath $GamePath).Path }
        if (Test-Path -LiteralPath (Join-Path $GamePath 'GTA5.exe')) {
            throw 'That folder is GTA V Legacy (GTA5.exe). This manager is for Enhanced only.'
        }
        Say WARN "No $script:ExeName in '$GamePath'."
    }
    if (Test-EnhancedFolder $script:SavedGame) { return $script:SavedGame }

    $settings = Join-Path $PSScriptRoot 'GTAV-Enhanced-ModManager.json'
    if (Test-Path -LiteralPath $settings) {
        try {
            $j = Get-Content -LiteralPath $settings -Raw | ConvertFrom-Json
            if (Test-EnhancedFolder $j.GamePath) { return $j.GamePath }
        } catch { }
    }

    $candidates = New-Object System.Collections.Generic.List[string]
    $candidates.Add((Join-Path $env:ProgramFiles 'Rockstar Games\Grand Theft Auto V Enhanced'))
    $candidates.Add((Join-Path $env:ProgramFiles 'Epic Games\GTAVEnhanced'))
    foreach ($steam in @((Join-Path ${env:ProgramFiles(x86)} 'Steam'), (Join-Path $env:ProgramFiles 'Steam'))) {
        $libs = @($steam)
        $vdf = Join-Path $steam 'steamapps\libraryfolders.vdf'
        if (Test-Path -LiteralPath $vdf) {
            $libs += [regex]::Matches((Get-Content -LiteralPath $vdf -Raw), '"path"\s+"([^"]+)"') |
                     ForEach-Object { $_.Groups[1].Value -replace '\\\\', '\' }
        }
        foreach ($lib in $libs) { $candidates.Add((Join-Path $lib 'steamapps\common\Grand Theft Auto V Enhanced')) }
    }
    foreach ($path in $candidates) { if (Test-EnhancedFolder $path) { return $path } }

    $picked = Pick-Folder 'Pick the folder that contains GTA5_Enhanced.exe'
    if (Test-EnhancedFolder $picked) { return $picked }
    throw 'GTA V Enhanced folder not found.'
}

function Ensure-WriteAccess([string]$Game) {
    if (Test-WriteAccess $Game) { return }
    Say WARN 'Windows does not let your user change files in the game folder (Program Files).'
    Write-Host '  1  Give your Windows user change rights on this folder (one UAC prompt). Recommended.'
    Write-Host '  2  Restart this manager as administrator (drag-and-drop into installers stops working).'
    switch (Read-Host 'Choose 1 or 2') {
        '1' {
            $sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
            Start-Process icacls.exe -Verb RunAs -Wait -ArgumentList "`"$Game`" /grant *${sid}:(OI)(CI)M"
            if (Test-WriteAccess $Game) { Say OK 'Write access granted.'; return }
            throw 'Still no write access to the game folder.'
        }
        '2' {
            Start-Process powershell.exe -Verb RunAs -ArgumentList "-NoProfile -ExecutionPolicy Bypass -NoExit -File `"$PSCommandPath`" -GamePath `"$Game`""
            exit
        }
        default { throw 'No write access to the game folder.' }
    }
}

function Get-StoreDir([string]$Game) {
    $options = @(
        (Join-Path (Split-Path $Game -Parent) 'GTAV_Enhanced_ModManager'),
        (Join-Path $Game '_ModManager_Store')
    )
    foreach ($dir in $options) {
        try { Ensure-Dir $dir; if (Test-WriteAccess $dir) { return $dir } } catch { }
    }
    $dir = Join-Path $env:LOCALAPPDATA 'GTAVEnhancedModManager\store'
    Ensure-Dir $dir
    Say WARN "Mod store: $dir (on another drive, so big mods move slower)."
    $dir
}

function Get-Setup {
    $onigiri = Join-Path $script:Game 'onigiri'
    $nve = Test-Path -LiteralPath $onigiri
    $dlc = Join-Path $script:Game 'mods\update\x64\dlcpacks'
    $list = $null
    if ($nve) {
        $dlc = Join-Path $onigiri 'dlcpacks'
        $list = Join-Path $onigiri 'common\data\dlclist.xml'
    }
    [pscustomobject]@{
        Game     = $script:Game
        Nve      = $nve
        Dlc      = $dlc
        DlcList  = $list
        ModsRpf  = Join-Path $script:Game 'mods\update\update.rpf'
        GameRpf  = Join-Path $script:Game 'update\update.rpf'
        OpenRpf  = (Test-Path -LiteralPath (Join-Path $script:Game 'OpenRPF.asi'))
    }
}

# ---- local RPF bridge (OpenRPF mode; binary lives under LOCALAPPDATA) ----
function Get-RpfBridge {
    $exe = Join-Path $env:LOCALAPPDATA 'GTAVEnhancedModManager\tools\rpfbridge\RpfBridge.exe'
    if (Test-Path -LiteralPath $exe) { return $exe }
    $null
}
function Invoke-RpfBridge {
    param([string]$Command, [string]$RpfPath, [string[]]$Rest = @())
    $exe = Get-RpfBridge
    if (-not $exe) {
        Say ERR 'The local RPF bridge is missing. Run tools\Build-RpfBridge.ps1 once.'
        return $false
    }
    $argv = @($Command, $RpfPath, $script:Game) + @($Rest)
    $out = @(& $exe @argv 2>&1)
    $code = $LASTEXITCODE
    foreach ($line in $out) { if ("$line" -match '\S') { Write-Host "    $line" -ForegroundColor DarkGray } }
    if ($code -ne 0) { Say ERR "RPF bridge $Command failed ($code)."; return $false }
    $true
}
function Test-RpfEntry {
    param([string]$RpfPath, [string]$Internal)
    if (-not $RpfPath -or -not $Internal) { return $false }
    if (-not (Test-Path -LiteralPath $RpfPath)) { return $false }
    $exe = Get-RpfBridge
    if (-not $exe) { return $false }
    $out = @(& $exe 'has' $RpfPath $script:Game $Internal 2>&1)
    if ($LASTEXITCODE -ne 0) { return $false }
    (($out -join "`n") -match '(?m)^YES\s*$')
}
function Set-RpfDlcItems {
    param([string]$RpfPath, [string[]]$Add = @(), [string[]]$Remove = @())
    if (-not (Test-Path -LiteralPath $RpfPath)) { Say ERR "RPF not found: $RpfPath"; return $false }
    $ok = $true
    if (@($Add).Count) { if (-not (Invoke-RpfBridge 'dlclist-add' $RpfPath $Add)) { $ok = $false } }
    if (@($Remove).Count) { if (-not (Invoke-RpfBridge 'dlclist-remove' $RpfPath $Remove)) { $ok = $false } }
    $ok
}
function Ensure-ModsRpf {
    $setup = Get-Setup
    if (Test-Path -LiteralPath $setup.ModsRpf) { return $true }
    if (-not $setup.OpenRpf) { Say ERR 'OpenRPF.asi is missing; the mods folder is ignored. Install OpenRPF first.'; return $false }
    if (-not (Get-RpfBridge)) { Say ERR 'Run tools\Build-RpfBridge.ps1 once to build the local RPF bridge.'; return $false }
    Say WARN 'mods\update\update.rpf does not exist yet.'
    if (-not (Ask-YesNo 'Copy the game''s update\update.rpf into mods\update now (about 3 GB)?')) { return $false }
    Ensure-Dir (Split-Path -Parent $setup.ModsRpf)
    Say STEP 'Copying update.rpf (one time)...'
    Copy-Item -LiteralPath $setup.GameRpf -Destination $setup.ModsRpf
    if (-not (Invoke-RpfBridge 'ensure-open' $setup.ModsRpf)) { return $false }
    Say OK 'mods\update\update.rpf is ready in OpenRPF format.'
    $true
}

# ============================ archives ============================
function Expand-ZipTo([string]$ZipPath, [string]$Dest) {
    Ensure-Dir $Dest
    $zip = [IO.Compression.ZipFile]::OpenRead($ZipPath)
    try {
        foreach ($entry in $zip.Entries) {
            if ($entry.FullName.EndsWith('/')) { continue }
            $target = Join-Path $Dest ($entry.FullName -replace '/', '\')
            Ensure-Dir (Split-Path -Parent $target)
            [IO.Compression.ZipFileExtensions]::ExtractToFile($entry, (Get-LongPath $target), $true)
        }
    } finally { $zip.Dispose() }
}
function Expand-SourceTo([string]$SourcePath, [string]$Dest) {
    Ensure-Dir $Dest
    if (Test-Path -LiteralPath $SourcePath -PathType Container) {
        Copy-Item -LiteralPath $SourcePath -Destination $Dest -Recurse -Force
        return
    }
    if ($SourcePath -match '(?i)\.oiv$') {
        # An .oiv is a package, not a folder. Keep it whole so assembly.xml names the real pack.
        Copy-Item -LiteralPath $SourcePath -Destination $Dest -Force
        return
    }
    $sevenZip = @("$env:ProgramFiles\7-Zip\7z.exe", "${env:ProgramFiles(x86)}\7-Zip\7z.exe") |
                Where-Object { [IO.File]::Exists($_) } | Select-Object -First 1
    if ($SourcePath -match '(?i)\.zip$') {
        Expand-ZipTo $SourcePath $Dest
    } elseif ($sevenZip) {
        & $sevenZip x $SourcePath "-o$Dest" -y | Out-Null
        if ($LASTEXITCODE -gt 1) { throw "7-Zip could not extract $SourcePath (code $LASTEXITCODE)" }
    } else {
        throw 'To open .7z / .rar install 7-Zip (https://7-zip.org), or extract the download yourself.'
    }
}

function Get-OivAdds([string]$Text) {
    $adds = @()
    foreach ($m in [regex]::Matches($Text, '(?is)<add\b[^>]*\bsource="([^"]+)"[^>]*>(.*?)</add>')) {
        $source = $m.Groups[1].Value -replace '/', '\'
        $target = $m.Groups[2].Value.Trim() -replace '/', '\'
        if ($source -and $target) { $adds += [pscustomobject]@{ Source = $source; Target = $target } }
    }
    $adds
}

function Read-Oiv([string]$Path) {
    $zip = [IO.Compression.ZipFile]::OpenRead($Path)
    try {
        $text = ''
        $entry = $zip.Entries | Where-Object { $_.FullName -ieq 'assembly.xml' } | Select-Object -First 1
        if ($entry) {
            $reader = New-Object IO.StreamReader($entry.Open(), $true)
            try { $text = $reader.ReadToEnd() } finally { $reader.Dispose() }
        }
        $packs = New-Object System.Collections.Generic.List[string]
        foreach ($add in @(Get-OivAdds $text)) {
            if ($add.Target -match '(?i)(?:^|\\)dlcpacks\\([^\\]+)\\dlc\.rpf$') {
                $name = $Matches[1].ToLower()
                if (-not $packs.Contains($name)) { $packs.Add($name) }
            }
        }
        if ($packs.Count -eq 0) {
            foreach ($e in $zip.Entries) {
                if ($e.FullName -match '^content/dlcpacks/([^/]+)/') {
                    $name = $Matches[1].ToLower()
                    if (-not $packs.Contains($name)) { $packs.Add($name) }
                }
            }
        }
        $name = ''
        if ($text -match '(?is)<metadata>.*?<name>\s*(.*?)\s*</name>') { $name = $Matches[1] }
        [pscustomobject]@{
            Path        = $Path
            Name        = $name
            Packs       = @($packs)
            Adds        = @(Get-OivAdds $text)
            HasAssembly = [bool]$entry
        }
    } finally { $zip.Dispose() }
}

# Installs an .oiv without the OIV Package Installer, using the package's own
# assembly.xml commands (works for whole pack folders and single dlc.rpf packs).
# Only these targets are taken: scripts, root .asi files and dlc packs.
# Everything the installer would put INSIDE update.rpf is skipped on purpose,
# because with NVE the game reads onigiri instead.
function Install-OivDirect {
    param([string]$Oiv, [string]$TargetDlc)
    $zip = [IO.Compression.ZipFile]::OpenRead($Oiv)
    $files = New-Object System.Collections.Generic.List[string]
    $packs = New-Object System.Collections.Generic.List[string]
    $prepared = @{}
    try {
        $entries = @{}
        foreach ($e in $zip.Entries) {
            if ($e.FullName.EndsWith('/')) { continue }
            $entries[$e.FullName.Replace('\', '/').ToLower()] = $e
        }
        $text = ''
        $entry = $zip.Entries | Where-Object { $_.FullName -ieq 'assembly.xml' } | Select-Object -First 1
        if ($entry) {
            $reader = New-Object IO.StreamReader($entry.Open(), $true)
            try { $text = $reader.ReadToEnd() } finally { $reader.Dispose() }
        }

        foreach ($add in @(Get-OivAdds $text)) {
            $sourceKey = $add.Source.TrimStart('\').Replace('\', '/').ToLower()
            $zipEntry = $entries[$sourceKey]
            if (-not $zipEntry) { $zipEntry = $entries[('content/' + $sourceKey)] }
            if (-not $zipEntry) { continue }

            if ($add.Target -match '(?i)(?:^|\\)dlcpacks\\([^\\]+)\\dlc\.rpf$') {
                $pack = $Matches[1].ToLower()
                if (-not $prepared.ContainsKey($pack)) {
                    $root = Join-Path $TargetDlc $pack
                    if (Test-Path -LiteralPath $root) { Move-ToQuarantine $root }
                    $prepared[$pack] = $true
                }
                if (-not $packs.Contains($pack)) { $packs.Add($pack) }
                $dest = Join-Path (Join-Path $TargetDlc $pack) 'dlc.rpf'
                Ensure-Dir (Split-Path -Parent $dest)
                [IO.Compression.ZipFileExtensions]::ExtractToFile($zipEntry, (Get-LongPath $dest), $true)
            } elseif ($add.Target -match '(?i)^([^\\]+\.asi)$') {
                $dest = Join-Path $script:Game $Matches[1]
                [IO.Compression.ZipFileExtensions]::ExtractToFile($zipEntry, (Get-LongPath $dest), $true)
                $files.Add($Matches[1])
            } elseif ($add.Target -match '(?i)^scripts\\(.+)$') {
                $rel = $Matches[1]
                $dest = Join-Path $script:Game ('scripts\' + $rel)
                Ensure-Dir (Split-Path -Parent $dest)
                [IO.Compression.ZipFileExtensions]::ExtractToFile($zipEntry, (Get-LongPath $dest), $true)
                $files.Add('scripts\' + $rel)
            }
        }

        $folderPacks = New-Object System.Collections.Generic.List[string]
        foreach ($key in @($entries.Keys)) {
            if ($key -match '^content/dlcpacks/([^/]+)/') {
                $pack = $Matches[1].ToLower()
                if (-not $folderPacks.Contains($pack)) { $folderPacks.Add($pack) }
            }
        }
        foreach ($pack in $folderPacks) {
            if ($packs.Contains($pack)) { continue }
            $root = Join-Path $TargetDlc $pack
            if (Test-Path -LiteralPath $root) { Move-ToQuarantine $root }
            $packs.Add($pack)
            $prefix = "content/dlcpacks/$pack/"
            foreach ($key in @($entries.Keys)) {
                if (-not $key.StartsWith($prefix)) { continue }
                $rel = $key.Substring($prefix.Length) -replace '/', '\'
                $dest = Join-Path $root $rel
                Ensure-Dir (Split-Path -Parent $dest)
                [IO.Compression.ZipFileExtensions]::ExtractToFile($entries[$key], (Get-LongPath $dest), $true)
            }
        }
        foreach ($pack in $packs) {
            if (-not (Test-Path -LiteralPath (Join-Path (Join-Path $TargetDlc $pack) 'dlc.rpf'))) {
                Say ERR "$pack did not install (no dlc.rpf)."
            }
        }
    } finally { $zip.Dispose() }
    [pscustomobject]@{ Files = @($files); Packs = @($packs) }
}

function Find-Download {
    param([string[]]$Patterns, [string]$Title, [string]$ExcludePattern)
    if ($Source -and (Test-Path -LiteralPath $Source)) { return (Get-Item -LiteralPath $Source).FullName }
    $hits = New-Object System.Collections.Generic.List[object]
    if (Test-Path -LiteralPath $script:ModsDir) {
        foreach ($pattern in $Patterns) {
            foreach ($hit in @(Get-ChildItem -LiteralPath $script:ModsDir -Filter $pattern -File -Recurse -ErrorAction SilentlyContinue)) {
                if ($ExcludePattern -and $hit.Name -match $ExcludePattern) { continue }
                $hits.Add($hit)
            }
        }
    }
    if ($hits.Count) {
        $best = $hits | Sort-Object LastWriteTime -Descending | Select-Object -First 1
        Say INFO "Using $($best.FullName)"
        return $best.FullName
    }
    if ($script:NoPromptDownloads) { Say INFO "No download in mods for: $Title"; return $null }
    Pick-File $Title 'All files (*.*)|*.*'
}
# ============================ ON / OFF ============================
function Set-CompEnabled {
    param([string]$Key, [bool]$On, [switch]$Transient)
    if (Test-GameRunning) { Say ERR 'Close GTA V before changing mods.'; return }
    if ($Key -eq 'RESHADE') { Register-Reshade | Out-Null }
    $comp = Get-Comp $Key
    if (-not $comp) { Say WARN "$Key is not installed (nothing recorded)."; return }
    $changed = 0
    foreach ($rel in @($comp.Files)) {
        if ($rel -match '(?i)\.rpf$') { continue }  # old NGE entries stored the whole archive
        $live = InGame $rel
        $off = "$live.off"
        if ($On) {
            if ((Test-Path -LiteralPath $off) -and -not (Test-Path -LiteralPath $live)) {
                Move-Item -LiteralPath $off -Destination $live -Force
                $changed++
            }
        } else {
            if (Test-Path -LiteralPath $live) {
                if (Test-Path -LiteralPath $off) { Remove-Item -LiteralPath $off -Force }
                Rename-Item -LiteralPath $live -NewName ((Split-Path -Leaf $live) + '.off')
                $changed++
            }
        }
    }
    if ($comp.RpfInternal) {
        if (-not $comp.Rpf) { Say ERR 'This component has no archive recorded.'; return }
        $rpf = InGame $comp.Rpf
        if ($On) {
            if (-not $comp.RpfSource -or -not (Test-Path -LiteralPath $comp.RpfSource)) {
                Say ERR "Cannot restore $($comp.RpfInternal): its source file is missing."
                return
            }
            if (-not (Invoke-RpfBridge 'put' $rpf @($comp.RpfInternal, $comp.RpfSource))) { return }
        } else {
            if (-not (Invoke-RpfBridge 'remove' $rpf @($comp.RpfInternal))) { return }
        }
        $changed++
    }
    if ($comp.ToggleLines -and @($comp.Packs).Count) {
        if ($comp.Rpf) {
            $rpf = InGame $comp.Rpf
            $ok = if ($On) { Set-RpfDlcItems -RpfPath $rpf -Add $comp.Packs }
                  else { Set-RpfDlcItems -RpfPath $rpf -Remove $comp.Packs }
            if (-not $ok) { return }
            $changed++
        } elseif ($comp.DlcList) {
            $list = InGame $comp.DlcList
            if ($On) { if (Set-DlcItems -ListPath $list -Add $comp.Packs) { $changed++ } }
            else { if (Set-DlcItems -ListPath $list -Remove $comp.Packs) { $changed++ } }
        }
    }
    if (-not $Transient) {
        $comp.Enabled = $On
        Save-State
    }
    $state = if ($On) { 'ON' } else { 'OFF' }
    Say OK "$(Get-CompLabel $Key) is now $state ($changed change(s))."
}

function Set-AllEnabled {
    param([bool]$On, [switch]$Transient)
    if (Test-GameRunning) { Say ERR 'Close GTA V before changing mods.'; return }
    foreach ($key in @(Get-ComponentsTable)) {
        if (Get-Comp $key) { Set-CompEnabled $key $On -Transient:$Transient }
    }
}

# One path for the window's badge, the console menu and -Toggle.
function Switch-Comp([string]$Key) {
    $comp = Get-Comp $Key
    if (-not $comp) { Say WARN "$Key is not installed."; return $false }
    if (Test-GameRunning) { Say WARN 'Close GTA V first.'; return $false }
    $want = -not (Test-PluginLive $comp)
    Set-CompEnabled $Key $want
    $now = Get-Comp $Key
    $ok = ($now -and ((Test-PluginLive $now) -eq $want))
    if (-not $ok) { Say ERR "Could not switch $(Get-CompLabel $Key)." }
    $ok
}

function Show-Status {
    $setup = Get-Setup
    $mode = if ($setup.Nve) { "NVE / onigiri (packs: onigiri\dlcpacks)" } else { 'OpenRPF (packs: mods\update\x64\dlcpacks)' }
    Write-Host ''
    Write-Host "Game:  $script:Game$script:GameVersion" -ForegroundColor Cyan
    Write-Host "Mode:  $mode" -ForegroundColor Cyan
    Write-Host ''
    foreach ($key in @(Get-ComponentsTable)) {
        $comp = Get-Comp $key
        $label = Get-CompLabel $key
        if (-not $comp) {
            Write-Host ('  {0,-26} not installed' -f $label) -ForegroundColor DarkGray
            continue
        }
        $state = 'OFF'
        if (Test-PluginLive $comp) { $state = 'ON ' }
        $color = 'Yellow'
        if ($state -eq 'ON ') { $color = 'Green' }
        $extra = ''
        if (@($comp.Packs).Count) { $extra += ' packs: ' + (@($comp.Packs) -join ', ') }
        if ($comp.Density) { $extra += " ($($comp.Density))" }
        Write-Host ('  {0,-26} {1}{2}' -f $label, $state, $extra) -ForegroundColor $color
    }
    Write-Host ''
}
function Test-PluginLive($Comp) {
    # A stray ReShade add-on must not make ReShade look ON when its ASI is off.
    if (@($Comp.Files) -contains 'ReShade.asi') {
        return (Test-Path -LiteralPath (InGame 'ReShade.asi'))
    }
    foreach ($rel in @($Comp.Files)) { if (Test-Path -LiteralPath (InGame $rel)) { return $true } }
    if ($Comp.RpfInternal -or ($Comp.Rpf -and @($Comp.Packs).Count)) { return [bool]$Comp.Enabled }
    if (@($Comp.Files).Count -eq 0) {
        # A line-only mod (LWE) is ON only while its dlclist entries are registered.
        if (@($Comp.Packs).Count -and $Comp.DlcList) {
            $list = InGame $Comp.DlcList
            if (-not (Test-Path -LiteralPath $list)) { return $false }
            $xml = Get-Content -LiteralPath $list -Raw -ErrorAction SilentlyContinue
            if (-not $xml) { return $false }
            foreach ($pack in @($Comp.Packs)) {
                if ($xml -match [regex]::Escape("/$pack/")) { return $true }
            }
            return $false
        }
        return [bool]$Comp.Enabled
    }
    $false
}

# Components that are still enabled by their dlclist lines (HUD, LWE). A pack
# folder on disk does not count: Online leaves the packs in place.
function Get-StillEnabled {
    $names = @()
    foreach ($key in @(Get-ComponentsTable)) {
        $comp = Get-Comp $key
        if ($comp -and $comp.ToggleLines -and (Test-PluginLive $comp)) { $names += (Get-CompLabel $key) }
    }
    @($names)
}

function Get-ComponentsTable {
    $keys = @($script:ComponentNames.Keys | Where-Object { Get-Comp $_ })
    foreach ($key in @($script:C.Keys)) {
        if ($key -eq 'TOOLS') { continue }
        $comp = $script:C[$key]
        if (-not ($comp -is [hashtable])) { continue }
        if (-not $comp.ContainsKey('Label') -or -not $comp.Label) { continue }
        if ($keys -notcontains $key) { $keys += $key }
    }
    @($keys)
}
function Get-CompLabel([string]$Key) {
    $comp = Get-Comp $Key
    if ($comp -and $comp.Label) { return $comp.Label }
    if ($script:ComponentNames.Contains($Key)) { return $script:ComponentNames[$Key] }
    $Key
}
function Get-CompMark([string]$Key) {
    $comp = Get-Comp $Key
    if (-not $comp) { return '' }
    if (Test-PluginLive $comp) { return '   [ON]' }
    '   [OFF]'
}

function Remove-Comp {
    param([string]$Key)
    $comp = Get-Comp $Key
    if (-not $comp) { Say WARN "$Key is not installed."; return }
    if (Test-GameRunning) { Say WARN 'Close GTA V first.'; return }
    $label = Get-CompLabel $Key
    if ($Key -eq 'NVE' -and ((Get-Comp 'HUD') -or (Get-Comp 'LWE') -or (Get-Comp 'NGE'))) {
        Say ERR 'The HUD, LWE, and NextGen Euphoria files live inside onigiri, so NVE cannot be removed first.'
        Say INFO 'Remove the GTA VI HUD, Lively World Expansion, and NextGen Euphoria (menu 4), then NVE.'
        return
    }
    if (-not (Ask-YesNo "Remove $label from the game folder? (files go to the quarantine folder, nothing is deleted)")) { return }

    Set-CompEnabled $Key $false

    $setup = Get-Setup
    if (@($comp.AllFiles).Count -eq 0) { $comp.AllFiles = @($comp.Files) }
    foreach ($rel in @($comp.AllFiles)) {
        if ($rel -match '(?i)\.rpf$') { continue }  # RPF-backed mods remove their internal files above
        $path = InGame $rel
        # A mod that was OFF is stored as "<file>.off"; uninstall must take that too.
        foreach ($candidate in @($path, "$path.off")) {
            if (Test-Path -LiteralPath $candidate) { Move-ToQuarantine $candidate }
        }
    }
    foreach ($dir in @($comp.Dirs)) {
        $path = InGame $dir
        if (Test-Path -LiteralPath $path) { Move-ToQuarantine $path }
    }
    if (@($comp.Packs).Count) {
        $packsDir = $setup.Dlc
        if ($comp.PacksDir) { $packsDir = InGame $comp.PacksDir }
        foreach ($pack in @($comp.Packs)) {
            $path = Join-Path $packsDir $pack
            if (Test-Path -LiteralPath $path) { Move-ToQuarantine $path }
        }
        if ($comp.Rpf) { }  # lines were removed by Set-CompEnabled
        elseif ($setup.DlcList) { Set-DlcItems -ListPath $setup.DlcList -Remove $comp.Packs | Out-Null }
    }
    $script:C.Remove($Key)
    Save-State
    Say OK "$label removed. Files are in _ModManager_Quarantine\$script:Session\ (delete that folder to free the space)."
}

# ============================ installers ============================
function Copy-DirectoryInto([string]$From, [string]$To) {
    Ensure-Dir $To
    foreach ($item in @(Get-ChildItem -LiteralPath $From -Force)) {
        Copy-Item -LiteralPath $item.FullName -Destination (Join-Path $To $item.Name) -Recurse -Force
    }
}

function Install-Shv {
    if (Test-GameRunning) { Say WARN 'Close GTA V first.'; return }
    $src = Find-Download @('*ScriptHookV_*.zip', '*ScriptHookV*.7z', '*ScriptHookV*.rar') 'Script Hook V download'
    if (-not $src) { return }
    $stage = Join-Path $script:Store "staging\shv-$script:Session"
    if (Test-Path -LiteralPath $stage) { Remove-Item -LiteralPath $stage -Recurse -Force }
    Expand-SourceTo $src $stage

    $dll = Get-ChildItem -LiteralPath $stage -Recurse -File -Filter 'ScriptHookV.dll' -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $dll) { Say ERR 'No ScriptHookV.dll in that download.'; return }
    $bin = $dll.DirectoryName
    $added = @()
    foreach ($name in @('ScriptHookV.dll', 'xinput1_4.dll')) {
        $from = Join-Path $bin $name
        if (Test-Path -LiteralPath $from) {
            Copy-Item -LiteralPath $from -Destination (InGame $name) -Force
            $added += $name
        }
    }
    if (-not (Test-Path -LiteralPath (InGame 'args.txt'))) {
        Set-Content -LiteralPath (InGame 'args.txt') -Value '-nobattleye -noBE'
        $added += 'args.txt'
    }
    if (@($added) -notcontains 'xinput1_4.dll') {
        Say ERR 'xinput1_4.dll (the Enhanced ASI loader) was not in the download. Get the official Script Hook V zip.'
    }
    Save-Component 'SHV' @{
        Enabled = $true; Files = @('ScriptHookV.dll', 'xinput1_4.dll', 'args.txt'); AllFiles = @($added)
        Packs = @(); Dirs = @(); PacksDir = ''; DlcList = ''; ToggleLines = $false; Density = ''
        Installed = (Get-Date -Format 'yyyy-MM-dd HH:mm'); Note = 'Script Hook V'
    }
    foreach ($junk in @('NativeTrainer.asi', 'dinput8.dll')) {
        if (Test-Path -LiteralPath (InGame $junk)) {
            Say WARN "$junk is part of the Legacy setup; not needed on Enhanced."
        }
    }
    Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue
    Say OK 'Script Hook V installed (ScriptHookV.dll + xinput1_4.dll + args.txt).'
}

function Install-Shvdne {
    if (Test-GameRunning) { Say WARN 'Close GTA V first.'; return }
    $src = Find-Download @('*ScriptHookVDotNet*.zip', '*ScriptHookVDotNet*.7z', '*ScriptHookVDotNet*.rar') 'SHVDNE download'
    if (-not $src) { return }
    $stage = Join-Path $script:Store "staging\shvdne-$script:Session"
    if (Test-Path -LiteralPath $stage) { Remove-Item -LiteralPath $stage -Recurse -Force }
    Expand-SourceTo $src $stage

    $asi = Get-ChildItem -LiteralPath $stage -Recurse -File -Filter 'ScriptHookVDotNet.asi' -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $asi) { Say ERR 'No ScriptHookVDotNet.asi in that download.'; return }
    $info = $asi.VersionInfo
    if ("$($info.ProductName) $($info.FileDescription)" -notmatch '(?i)enhanced') {
        Say ERR 'That is the normal Script Hook V .NET, not the Enhanced build (SHVDNE). The normal one closes Enhanced about 20 seconds after loading.'
        Say INFO 'Get SHVDNE: https://github.com/Chiheb-Bacha/ScriptHookVDotNetEnhanced/releases/latest'
        return
    }
    $dir = $asi.DirectoryName
    $needed = @('ScriptHookVDotNet.asi', 'ScriptHookVDotNet.ini', 'ScriptHookVDotNet2.dll', 'ScriptHookVDotNet3.dll', 'MinHook.x64.dll')
    $missing = @($needed | Where-Object { -not (Test-Path -LiteralPath (Join-Path $dir $_)) })
    if ($missing.Count) { Say ERR ('Missing from the download: ' + ($missing -join ', ')); return }
    foreach ($name in $needed) { Copy-Item -LiteralPath (Join-Path $dir $name) -Destination (InGame $name) -Force }
    foreach ($old in @('ScriptHookVDotNet-Loader.asi', 'ScriptHookVDotNet.dll')) {
        if (Test-Path -LiteralPath (InGame $old)) { Move-ToQuarantine (InGame $old) }
    }
    Ensure-Dir (InGame 'scripts')
    Save-Component 'SHVDNE' @{
        Enabled = $true; Files = $needed; AllFiles = $needed
        Packs = @(); Dirs = @(); PacksDir = ''; DlcList = ''; ToggleLines = $false; Density = ''
        Installed = (Get-Date -Format 'yyyy-MM-dd HH:mm'); Note = "SHVDNE $($info.ProductVersion)"
    }
    Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue
    Say OK "ScriptHookVDotNet Enhanced $($info.ProductVersion) installed."
}

function Install-Nve {
    if (Test-GameRunning) { Say WARN 'Close GTA V first.'; return }
    $src = Find-Download @('*NVE*.zip', '*NVE*.7z', '*NVE*.rar', '*NaturalVision*.zip') 'NaturalVision Enhanced download'
    if (-not $src) { return }
    $script:LastNveSource = $src
    $stage = Join-Path $script:Store "staging\nve-$script:Session"
    if (Test-Path -LiteralPath $stage) { Remove-Item -LiteralPath $stage -Recurse -Force }
    Say STEP 'Unpacking NVE (a few GB, one time)...'
    Expand-SourceTo $src $stage

    $main = Get-ChildItem -LiteralPath $stage -Recurse -Directory -ErrorAction SilentlyContinue |
            Where-Object {
                (Test-Path -LiteralPath (Join-Path $_.FullName 'onigiri')) -and
                ((Test-Path -LiteralPath (Join-Path $_.FullName 'NVE.asi')) -or (Test-Path -LiteralPath (Join-Path $_.FullName 'onigiri.asi')))
            } | Sort-Object { $_.FullName.Length } | Select-Object -First 1
    if (-not $main) { Say ERR 'Could not find NVE''s "Main Package" folder (the one with onigiri and NVE.asi) in that download.'; return }
    Say STEP "Copying $($main.FullName) into the game folder (a few GB, be patient)..."
    Copy-DirectoryInto $main.FullName $script:Game

    $files = @('NVE.asi', 'onigiri.asi', 'NVE.bin', 'NVE.ini', 'onigiri.ini') | Where-Object { Has $_ }
    Save-Component 'NVE' @{
        Enabled = $true; Files = @('NVE.asi', 'onigiri.asi'); AllFiles = @($files)
        Packs = @(); Dirs = @('onigiri'); PacksDir = ''; DlcList = ''
        ToggleLines = $false; Density = ''; Installed = (Get-Date -Format 'yyyy-MM-dd HH:mm'); Note = 'NaturalVision Enhanced'
    }
    Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue
    if (Has 'OpenRPF.asi') { Say WARN 'OpenRPF.asi is still there - NVE warns about it. Use "Scan and fix" to quarantine it.' }
    Say OK 'NaturalVision Enhanced installed. Mods now load through onigiri\dlcpacks.'
}

function Install-Menyoo {
    if (Test-GameRunning) { Say WARN 'Close GTA V first.'; return }
    $src = Find-Download @('*Menyoo*.zip', '*Menyoo*.7z', '*Menyoo*.rar') 'Menyoo download'
    if (-not $src) { return }
    $stage = Join-Path $script:Store "staging\menyoo-$script:Session"
    if (Test-Path -LiteralPath $stage) { Remove-Item -LiteralPath $stage -Recurse -Force }
    Expand-SourceTo $src $stage

    $asi = Get-ChildItem -LiteralPath $stage -Recurse -File -Filter 'Menyoo.asi' -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $asi) { Say ERR 'No Menyoo.asi in that download.'; return }
    Copy-Item -LiteralPath $asi.FullName -Destination (InGame 'Menyoo.asi') -Force

    $stuff = Join-Path $asi.DirectoryName 'menyooStuff'
    $dirs = @()
    if (Test-Path -LiteralPath $stuff) {
        if (Test-Path -LiteralPath (InGame 'menyooStuff')) {
            Say INFO 'menyooStuff is already there - keeping your Menyoo settings and vehicles.'
        } else {
            Copy-DirectoryInto $stuff (InGame 'menyooStuff')
            $dirs += 'menyooStuff'
        }
    }
    Save-Component 'MENYOO' @{
        Enabled = $true; Files = @('Menyoo.asi'); AllFiles = @('Menyoo.asi'); Packs = @(); Dirs = $dirs
        PacksDir = ''; DlcList = ''; ToggleLines = $false; Density = ''
        Installed = (Get-Date -Format 'yyyy-MM-dd HH:mm'); Note = 'Menyoo'; Label = 'Menyoo'
    }
    Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue
    Say OK 'Menyoo installed (Menyoo.asi + menyooStuff). F8 opens its menu in game.'
}

function Install-Xtreme {
    if (Test-GameRunning) { Say WARN 'Close GTA V first.'; return }
    $src = Find-Download @('*XtremeTool*.zip', '*Xtreme*.zip', '*XtremeTool*.7z', '*XtremeTool*.rar') 'XtremeTool download'
    if (-not $src) { return }
    $stage = Join-Path $script:Store "staging\xtreme-$script:Session"
    if (Test-Path -LiteralPath $stage) { Remove-Item -LiteralPath $stage -Recurse -Force }
    Expand-SourceTo $src $stage

    $asi = Get-ChildItem -LiteralPath $stage -Recurse -File -Filter 'XtremeTool.asi' -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $asi) { Say ERR 'No XtremeTool.asi in that download.'; return }
    $added = @()
    foreach ($file in @(Get-ChildItem -LiteralPath $asi.DirectoryName -File)) {
        if ($file.Extension -in @('.asi', '.ini')) {
            Copy-Item -LiteralPath $file.FullName -Destination (InGame $file.Name) -Force
            $added += $file.Name
        }
    }
    Save-Component 'XTREME' @{
        Enabled = $true; Files = @('XtremeTool.asi'); AllFiles = $added; Packs = @(); Dirs = @()
        PacksDir = ''; DlcList = ''; ToggleLines = $false; Density = ''
        Installed = (Get-Date -Format 'yyyy-MM-dd HH:mm'); Note = 'XtremeTool'; Label = 'XtremeTool'
    }
    Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue
    Say OK "XtremeTool installed ($($added -join ', '))."
}

# Reads a Windows "tree /f" listing (the tree.txt made next to a mod) into relative paths.
function Get-TreePaths([string]$TreePath) {
    if (-not (Test-Path -LiteralPath $TreePath)) { return @() }
    $text = [IO.File]::ReadAllText($TreePath)
    $lines = $text -split "`r?`n"
    $stack = @()
    $paths = @()
    foreach ($line in $lines) {
        if ($line -match '^(?<pre>(?:[| ]   )*)(?<marker>[+\\]---)(?<name>\S.*?)\s*$') {
            $pre = $Matches.pre
            $dirName = $Matches.name.Trim()
            $depth = [int](($pre.Length + 4) / 4) - 1
            $parents = @()
            if ($depth -gt 0) { $parents = @($stack | Select-Object -First $depth) }
            $stack = @($parents + $dirName)
        } elseif ($line -match '^(?<pre>(?:[| ]   )*)(?<name>[^|+\\].*?)\s*$') {
            $pre = $Matches.pre
            $name = $Matches.name.Trim()
            if ($name -notmatch '\.[A-Za-z0-9]{1,5}$') { continue }
            if ($name -match '(?i)^(Folder PATH listing|Volume serial)') { continue }
            $depth = [int]($pre.Length / 4) - 1
            if ($depth -lt 0) { continue }
            $parents = @()
            if ($depth -gt 0) { $parents = @($stack | Select-Object -First $depth) }
            $paths += (@($parents + $name) -join '\')
        }
    }
    @($paths)
}

function Get-CustomPlan([string]$Root) {
    $plan = @()
    $packDirs = @(Get-ChildItem -LiteralPath $Root -Recurse -File -Filter 'dlc.rpf' -ErrorAction SilentlyContinue |
                  ForEach-Object { $_.DirectoryName } | Sort-Object -Unique)
    foreach ($packDir in $packDirs) {
        $plan += [pscustomobject]@{ Kind = 'pack'; Source = $packDir; Name = (Split-Path -Leaf $packDir) }
    }
    foreach ($oiv in @(Get-ChildItem -LiteralPath $Root -Recurse -File -Filter '*.oiv' -ErrorAction SilentlyContinue)) {
        $plan += [pscustomobject]@{ Kind = 'oiv'; Source = $oiv.FullName; Name = $oiv.Name }
    }
    foreach ($asi in @(Get-ChildItem -LiteralPath $Root -Recurse -File -Filter '*.asi' -ErrorAction SilentlyContinue)) {
        $insidePack = @($packDirs | Where-Object { $asi.FullName.StartsWith($_, [StringComparison]::OrdinalIgnoreCase) }).Count -gt 0
        if ($insidePack) { continue }
        $plan += [pscustomobject]@{ Kind = 'file'; Source = $asi.FullName; Name = $asi.Name }
        foreach ($ext in @('.ini', '.dll', '.dat', '.json', '.xml')) {
            $sibling = Join-Path $asi.DirectoryName ($asi.BaseName + $ext)
            if (Test-Path -LiteralPath $sibling) {
                $plan += [pscustomobject]@{ Kind = 'file'; Source = $sibling; Name = (Split-Path -Leaf $sibling) }
            }
        }
    }
    foreach ($name in @('scripts', 'menyooStuff')) {
        $dir = Join-Path $Root $name
        if (-not (Test-Path -LiteralPath $dir)) {
            $found = @(Get-ChildItem -LiteralPath $Root -Recurse -Directory -Filter $name -ErrorAction SilentlyContinue | Select-Object -First 1)
            if ($found.Count) { $dir = $found[0].FullName }
        }
        if ($dir -and (Test-Path -LiteralPath $dir)) {
            $plan += [pscustomobject]@{ Kind = 'dir'; Source = $dir; Name = $name }
        }
    }
    @($plan)
}

function Install-CustomMod {
    if (Test-GameRunning) { Say WARN 'Close GTA V first.'; return }
    $cli = [bool]$Source
    if ($cli) {
        if (-not (Test-Path -LiteralPath $Source)) { Say ERR "Source not found: $Source"; return }
        $src = (Get-Item -LiteralPath $Source).FullName
    } else {
        $src = Pick-File 'Pick the mod download (Cancel = pick an extracted folder)' 'Mod archives (*.zip;*.7z;*.rar;*.oiv)|*.zip;*.7z;*.rar;*.oiv|All files (*.*)|*.*'
        if (-not $src) { $src = Pick-Folder 'Pick the extracted mod folder'; if (-not $src) { return } }
    }
    if (Test-Path -LiteralPath $src -PathType Container) { $defaultName = Split-Path -Leaf $src }
    else { $defaultName = [IO.Path]::GetFileNameWithoutExtension($src) }
    if (-not $defaultName) { $defaultName = Split-Path -Leaf $src }
    $name = $defaultName
    if (-not $cli) {
        $answer = (Read-Host "Name for this mod (Enter = $defaultName)").Trim()
        if ($answer) { $name = $answer }
    }

    $stage = Join-Path $script:Store "staging\custom-$script:Session"
    if (Test-Path -LiteralPath $stage) { Remove-Item -LiteralPath $stage -Recurse -Force }
    Expand-SourceTo $src $stage

    $densityDirs = @(Get-ChildItem -LiteralPath $stage -Recurse -Directory -ErrorAction SilentlyContinue | Where-Object {
        $_.Name -match '(?i)(high|medium|low)' -and
        @(Get-ChildItem -LiteralPath $_.FullName -Filter '*.oiv' -File -ErrorAction SilentlyContinue).Count -gt 0
    })
    if ($densityDirs.Count -gt 1) {
        Say ERR 'That folder holds several densities of the same mod (for example LWE High, Medium and Low).'
        Say INFO 'Install one at a time: "Install mods > 5 LWE" lists them and installs the one you pick.'
        return
    }

    $root = $stage
    foreach ($candidate in @('Put in main folder', 'Main folder', 'Game folder', 'Root')) {
        $found = @(Get-ChildItem -LiteralPath $stage -Recurse -Directory -Filter $candidate -ErrorAction SilentlyContinue |
                   Sort-Object { $_.FullName.Length } | Select-Object -First 1)
        if ($found.Count) { $root = $found[0].FullName; break }
    }
    $tree = @(Get-ChildItem -LiteralPath $stage -Recurse -File -ErrorAction SilentlyContinue |
              Where-Object { $_.Name -match '(?i)tree.*\.txt$' } | Select-Object -First 1)
    if ($tree.Count) {
        $entries = @(Get-TreePaths $tree[0].FullName)
        Say INFO ("Its tree.txt lists $($entries.Count) files (e.g. " + (($entries | Select-Object -First 3) -join ', ') + ')')
    }
    $plan = @(Get-CustomPlan $root)
    if (-not $plan.Count) {
        Say ERR 'Nothing installable found (no .asi, no scripts folder, no dlc.rpf). The files may be laid out differently.'
        return
    }
    if (@($plan | Where-Object { $_.Kind -eq 'pack' -and $_.Name -eq 'dlc' }).Count) {
        Say ERR 'That is an extracted .oiv (its DLC sits at content\dlc\dlc.rpf, so the pack name is lost).'
        Say INFO 'Pick the original .oiv file instead; its assembly.xml names the real DLC pack.'
        return
    }
    Say STEP "Plan for '$name':"
    foreach ($item in $plan) { Write-Host ('  {0,-6} {1}' -f $item.Kind, $item.Name) }
    if (-not $cli -and -not (Ask-YesNo 'Install exactly this?')) { return }

    $setup = Get-Setup
    $files = @()
    $packs = @()
    $dirs = @()
    foreach ($item in $plan) {
        if ($item.Kind -eq 'file') {
            Copy-Item -LiteralPath $item.Source -Destination (InGame $item.Name) -Force
            $files += $item.Name
        } elseif ($item.Kind -eq 'pack') {
            $dest = Join-Path $setup.Dlc $item.Name
            if (Test-Path -LiteralPath $dest) { Move-ToQuarantine $dest }
            Copy-Item -LiteralPath $item.Source -Destination $dest -Recurse -Force
            $packs += $item.Name
        } elseif ($item.Kind -eq 'oiv') {
            $result = Install-OivDirect $item.Source $setup.Dlc
            $files += @($result.Files)
            $packs += @($result.Packs)
            if (-not @($result.Packs).Count) { Say ERR "$($item.Name) has no DLC pack inside (assembly.xml)." }
        } else {
            $dest = InGame $item.Name
            if (Test-Path -LiteralPath $dest) { Copy-DirectoryInto $item.Source $dest }
            else { Copy-Item -LiteralPath $item.Source -Destination $dest -Recurse -Force }
            $dirs += $item.Name
            if ($item.Name -eq 'scripts') {
                foreach ($dll in @(Get-ChildItem -LiteralPath $item.Source -Filter '*.dll' -File -Recurse -ErrorAction SilentlyContinue)) {
                    $rel = 'scripts\' + $dll.FullName.Substring($item.Source.Length).TrimStart('\')
                    $files += $rel
                }
            }
        }
    }
    if (-not $files.Count -and -not $packs.Count) {
        Say ERR 'Nothing was installed: this package only changes files inside update.rpf, which needs the OIV installer.'
        Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue
        return
    }
    $packs = @($packs | Select-Object -Unique)
    $files = @($files | Select-Object -Unique)
    if ($packs.Count -and $setup.DlcList) { Set-DlcItems -ListPath $setup.DlcList -Add $packs | Out-Null }
    if ($packs.Count -and -not $setup.Nve) {
        Say WARN 'OpenRPF mode: the packs were copied, but their dlclist.xml lines live inside mods\update\update.rpf.'
        Say INFO 'If they do not show up in game, install the .oiv with the CodeWalker OIV installer.'
    }

    $key = 'X_' + ($name -replace '[^A-Za-z0-9]', '')
    if (-not $key -or $key -eq 'X_') { $key = 'X_Mod' + [guid]::NewGuid().ToString('N').Substring(0, 6) }
    $base = $key
    $n = 2
    while ($script:C.ContainsKey($key)) { $key = "$base$n"; $n++ }
    $toggle = @($files | Where-Object { $_ -match '(?i)^[^\\]+\.asi$' -or $_ -match '(?i)^scripts\\.+\.dll$' })
    Save-Component $key @{
        Enabled = $true; Files = $toggle; AllFiles = $files; Packs = $packs; Dirs = @()
        PacksDir = (Get-RelPath $setup.Dlc); DlcList = (Get-RelPath $setup.DlcList)
        ToggleLines = ($packs.Count -gt 0); Density = ''
        Installed = (Get-Date -Format 'yyyy-MM-dd HH:mm'); Note = $name; Label = $name
    }
    Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue
    Say OK "'$name' installed. Menu 3 turns it off/on, menu 4 removes it."
    if ($dirs.Count) { Say INFO ('Shared folders left in place on uninstall: ' + ($dirs -join ', ')) }
}

function Find-OivInstaller {
    $saved = $script:C['TOOLS']
    if ($saved -and (Test-Path -LiteralPath $saved.Value)) { return $saved.Value }
    $roots = @([Environment]::GetFolderPath('Desktop'), (Join-Path $env:USERPROFILE 'Downloads'), $script:ModsDir) |
             Where-Object { $_ -and (Test-Path -LiteralPath $_) }
    $hit = @($roots | ForEach-Object {
        Get-ChildItem -LiteralPath $_ -Filter 'CodeWalker.OIVInstaller.exe' -File -Recurse -Depth 4 -ErrorAction SilentlyContinue
    }) | Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if ($hit) { $path = $hit.FullName } else {
        Say WARN 'OIV Package Installer not found - point me to CodeWalker.OIVInstaller.exe.'
        $path = Pick-File 'Find CodeWalker.OIVInstaller.exe' 'OIV installer (CodeWalker.OIVInstaller.exe)|CodeWalker.OIVInstaller.exe|Programs (*.exe)|*.exe'
        if (-not $path) { return $null }
    }
    $script:C['TOOLS'] = @{ Value = $path }
    Say INFO "OIV Package Installer: $path"
    $path
}

function Install-OivViaInstaller {
    param([string[]]$OivFiles, [string]$Label)
    $setup = Get-Setup
    $exe = Find-OivInstaller
    if (-not $exe) {
        Say ERR 'Download it: https://www.gta5-mods.com/tools/oiv-package-installer'
        return $false
    }
    $n = 0
    Say STEP "Install $Label with the OIV Package Installer:"
    foreach ($file in $OivFiles) { $n++; Write-Host "     $n. $(Split-Path -Leaf $file)" }
    Write-Host "  For each: drag it in (or Browse) -> game folder: $script:Game -> Install -> wait."
    Write-Host '  Close the installer when all are done; the manager verifies afterwards.'
    Start-Process explorer.exe -ArgumentList "/select,`"$($OivFiles[0])`""
    Start-Process -FilePath $exe -WorkingDirectory (Split-Path -Parent $exe) -Wait
    $packs = @()
    foreach ($file in $OivFiles) { $packs += (Read-Oiv $file).Packs }
    $packs = @($packs | Select-Object -Unique)
    $missing = @($packs | Where-Object { -not (Test-Path -LiteralPath (Join-Path $setup.Dlc "$_\dlc.rpf")) })
    if ($missing.Count) { Say ERR ('Not installed: ' + ($missing -join ', ')); return $false }
    Say OK ('Installed: ' + ($packs -join ', '))
    $true
}

# The HUD page offers a .oiv; Nexus also hands out a zip that contains it.
# Both work: a zip is unpacked into the store and its Enhanced .oiv is used,
# so a fresh download installs without the OIV Package Installer.
function Expand-HudOivFromZip([string]$ZipPath) {
    if (-not $ZipPath -or $ZipPath -notmatch '(?i)\.zip$') { return $null }
    $archive = [IO.Compression.ZipFile]::OpenRead($ZipPath)
    try {
        $entry = @($archive.Entries | Where-Object {
            $_.FullName -match '(?i)(?:^|/)GTA.?VI.?Inspired.?HUD[^/]*Enhanced\.oiv$' -and
            $_.FullName -notmatch '(?i)Legacy|LoadingScreens|Uninstall'
        } | Sort-Object Length -Descending | Select-Object -First 1)
        if (-not $entry.Count) { return $null }
        $out = Join-Path $script:Store ("staging\hud-$script:Session.oiv")
        Ensure-Dir (Split-Path -Parent $out)
        [IO.Compression.ZipFileExtensions]::ExtractToFile($entry[0], (Get-LongPath $out), $true)
        $script:HudStagedOiv = $out
        Say INFO "Using the HUD .oiv inside $([IO.Path]::GetFileName($ZipPath))."
        return $out
    } finally { $archive.Dispose() }
}

function Remove-HudStagedOiv {
    if ($script:HudStagedOiv -and (Test-Path -LiteralPath $script:HudStagedOiv)) {
        Remove-Item -LiteralPath $script:HudStagedOiv -Force -ErrorAction SilentlyContinue
    }
    $script:HudStagedOiv = ''
}

function Get-HudOiv {
    if ($Source -and (Test-Path -LiteralPath $Source)) {
        if ($Source -match '(?i)\.oiv$') { return $Source }
        if ($Source -match '(?i)\.zip$') {
            $fromZip = Expand-HudOivFromZip $Source
            if ($fromZip) { return $fromZip }
        }
    }
    if (-not (Test-Path -LiteralPath $script:ModsDir)) { return $null }
    $oiv = @(Get-ChildItem -LiteralPath $script:ModsDir -Recurse -File -Filter '*.oiv' -ErrorAction SilentlyContinue |
             Where-Object {
                 $_.Name -match '(?i)^GTA.?VI.?Inspired.?HUD.*Enhanced\.oiv$' -and
                 $_.Name -notmatch '(?i)Legacy|LoadingScreens|Uninstall'
             } | Sort-Object LastWriteTime -Descending | Select-Object -First 1)
    if ($oiv.Count) { return $oiv[0].FullName }
    $zip = @(Get-ChildItem -LiteralPath $script:ModsDir -Recurse -File -Filter '*.zip' -ErrorAction SilentlyContinue |
             Where-Object { $_.Name -match '(?i)(GTA.?VI.?Inspired.?HUD|GTA.?VI.?HUD)' } |
             Sort-Object LastWriteTime -Descending | Select-Object -First 1)
    if ($zip.Count) { return (Expand-HudOivFromZip $zip[0].FullName) }
    $null
}

function Install-Hud {
    $setup = Get-Setup

    $oiv = Get-HudOiv
    if (-not $oiv) { $oiv = Find-Download @('GTA-VI-Inspired-HUD-*-Enhanced.oiv') 'GTA VI-Inspired HUD .oiv' 'Legacy|Uninstall|LoadingScreens' }
    if (-not $oiv) { return }
    if ($oiv -match '(?i)legacy') { Say ERR 'That is the Legacy package; it crashes Enhanced.'; return }
    if ($oiv -match '(?i)uninstall') { Say ERR 'That is an uninstaller, not the HUD.'; return }
    if ($oiv -match '(?i)loading') { Say ERR 'That is the optional LoadingScreens package, not the HUD. Pick GTA-VI-Inspired-HUD-<version>-Enhanced.oiv.'; return }
    $info = Read-Oiv $oiv
    if (-not $info.HasAssembly) { Say ERR "$oiv is not a valid .oiv (no assembly.xml)."; return }

    if (-not $setup.Nve) {
        $installed = Install-OivViaInstaller @($oiv) 'the GTA VI-Inspired HUD'
        if (-not $installed) { return }
        $packs = @($info.Packs)
        Save-Component 'HUD' @{
            Enabled = $true; Files = @('ViMinimap.asi', 'ViPreload.asi', 'scripts\GTA6Hud.dll', 'scripts\ViMinimap.dll')
            AllFiles = @(); Packs = $packs; Dirs = @()
            PacksDir = 'mods\update\x64\dlcpacks'; DlcList = ''; ToggleLines = $false; Density = ''
            Installed = (Get-Date -Format 'yyyy-MM-dd HH:mm'); Note = 'GTA VI HUD (OIV installer)'
        }
        Remove-HudStagedOiv
        return
    }

    Say STEP "Installing $($info.Name) into NVE's loader (scripts + packs, no OIV installer needed)..."
    $result = Install-OivDirect $oiv $setup.Dlc
    if (-not (Test-Path -LiteralPath (Join-Path $setup.Dlc 'vihud\dlc.rpf'))) {
        Say ERR 'The vihud pack did not install. Nothing was registered; check free disk space.'
        return
    }
    Set-DlcItems -ListPath $setup.DlcList -Add $result.Packs | Out-Null

    $toggle = @($result.Files | Where-Object { $_ -match '(?i)^[^\\]+\.asi$' -or $_ -match '(?i)^scripts\\[^\\]+\.dll$' })
    Save-Component 'HUD' @{
        Enabled = $true; Files = $toggle; AllFiles = $result.Files; Packs = $result.Packs; Dirs = @()
        PacksDir = 'onigiri\dlcpacks'; DlcList = 'onigiri\common\data\dlclist.xml'; ToggleLines = $true
        Density = ''; Installed = (Get-Date -Format 'yyyy-MM-dd HH:mm'); Note = "GTA VI HUD ($($result.Files.Count) files)"
    }
    foreach ($file in @('ViMinimap.asi', 'ViPreload.asi', 'scripts\GTA6Hud.dll')) {
        if (-not (Has $file)) { Say ERR "$file is missing after the install." }
    }
    Say OK ("HUD installed: $($result.Packs -join ', ') + $($result.Files.Count) files, listed in NVE's dlclist.xml.")
    Say INFO 'In game: Settings > Graphics > Screen Type = Windowed Borderless. Keep F5/F6/F7 free of trainer keys.'
    Say INFO 'Optional loading screens need the manual CodeWalker step in the HUD''s INSTALL-ENHANCED.md.'
    Remove-HudStagedOiv
}

# ============================ ReShade ============================
function Get-ReshadePresets {
    $list = @()
    if (-not (Test-Path -LiteralPath $script:Game)) { return @() }
    foreach ($ini in @(Get-ChildItem -LiteralPath $script:Game -Filter '*.ini' -File -ErrorAction SilentlyContinue | Sort-Object Name)) {
        if ($ini.Name -ieq 'ReShade.ini') { continue }
        $head = @(Get-Content -LiteralPath $ini.FullName -TotalCount 60 -ErrorAction SilentlyContinue)
        if (@($head | Where-Object { $_ -match '^\s*Techniques\s*=' }).Count) { $list += $ini.Name }
    }
    @($list)
}

function Get-ReshadeKeyName([string]$Combo) {
    $code = 0
    if (-not $Combo -or -not [int]::TryParse(($Combo -split ',')[0], [ref]$code)) { return 'not set' }
    $names = @{ 36 = 'Home'; 35 = 'End'; 45 = 'Insert'; 46 = 'Delete'; 33 = 'Page Up'; 34 = 'Page Down'
                121 = 'F10'; 122 = 'F11'; 123 = 'F12'; 192 = 'tilde' }
    if ($names.ContainsKey($code)) { return "$($names[$code]) ($code)" }
    "key code $code"
}

function Get-ReshadeState {
    $comp = Get-Comp 'RESHADE'
    if (-not $comp) { return 'not tracked' }
    if (Test-PluginLive $comp) { return 'ON' }
    'OFF'
}

function Show-ReshadeDetails {
    $ini = InGame 'ReShade.ini'
    $state = Get-ReshadeState
    $asi = 'missing'
    if (Has 'ReShade.asi') { $asi = 'present' } elseif (Has 'ReShade.asi.off') { $asi = 'present (OFF)' }
    Write-Host ''
    Write-Host 'ReShade' -ForegroundColor Cyan
    Write-Host "  State:        $state"
    Write-Host "  ReShade.asi:  $asi"
    if (Test-Path -LiteralPath $ini) {
        Write-Host "  Preset:       $(Get-IniValue $ini 'GENERAL' 'PresetPath')"
        Write-Host "  Overlay key:  $(Get-ReshadeKeyName (Get-IniValue $ini 'INPUT' 'KeyOverlay'))"
        $perf = Get-IniValue $ini 'GENERAL' 'PerformanceMode'
        $perfText = 'off'
        if ($perf -eq '1') { $perfText = 'on' }
        Write-Host "  Performance:  $perfText"
        $fx = Get-IniValue $ini 'GENERAL' 'EffectSearchPaths'
        if ($fx -notlike '*reshade-shaders\Shaders*') { Write-Host '  WARNING: EffectSearchPaths does not include .\reshade-shaders\Shaders' -ForegroundColor Yellow }
    } else {
        Write-Host '  ReShade.ini is missing (ReShade cannot start).' -ForegroundColor Yellow
    }
    $shaderDir = InGame 'reshade-shaders\Shaders'
    $count = 0
    if (Test-Path -LiteralPath $shaderDir) {
        $count = @(Get-ChildItem -LiteralPath $shaderDir -Recurse -File -Filter '*.fx' -ErrorAction SilentlyContinue).Count
    }
    Write-Host "  Shaders:      $count .fx files in reshade-shaders\Shaders"
    $addons = @(Get-ChildItem -LiteralPath $script:Game -Filter '*.addon64' -File -ErrorAction SilentlyContinue)
    if ($addons.Count) { Write-Host ('  Add-ons:      ' + (($addons | ForEach-Object Name) -join ', ')) }
    Write-Host ''
}

function Get-ReshadeAddons {
    # Include add-ons the manager already switched off, so ReShade ON can restore
    # them even when state.json was written before add-ons were tracked.
    @(Get-ChildItem -LiteralPath $script:Game -Filter '*.addon64*' -File -ErrorAction SilentlyContinue |
      Where-Object { $_.Name -match '(?i)\.addon64(\.off)?$' } |
      ForEach-Object { $_.Name -replace '(?i)\.off$', '' } |
      Sort-Object -Unique)
}

function Register-Reshade {
    if (-not (Has 'ReShade.asi') -and -not (Has 'ReShade.asi.off')) {
        Say ERR 'No ReShade.asi in the game folder.'
        Say INFO 'Install ReShade from https://reshade.me (the ASI build), then run this again.'
        return $null
    }
    $addons = @(Get-ReshadeAddons)
    $files = @(@('ReShade.asi') + $addons)
    $comp = Get-Comp 'RESHADE'
    if ($comp) {
        $missing = @($files | Where-Object { @($comp.Files) -notcontains $_ })
        if ($missing.Count) {
            $comp.Files = @(@($comp.Files) + $missing | Where-Object { $_ } | Select-Object -Unique)
            $comp.AllFiles = @(@($comp.AllFiles) + $missing | Where-Object { $_ } | Select-Object -Unique)
            Save-Component 'RESHADE' $comp
            Say OK ('ReShade now also tracks: ' + ($missing -join ', '))
        } else { Say INFO 'ReShade is already tracked.' }
        return $comp
    }
    $live = Has 'ReShade.asi'
    $version = ''
    if ($live) {
        $vi = (Get-Item -LiteralPath (InGame 'ReShade.asi')).VersionInfo
        if ($vi.FileVersion) { $version = " $($vi.FileVersion)" }
    }
    Save-Component 'RESHADE' @{
        Enabled = $live; Files = $files; AllFiles = $files
        Packs = @(); Dirs = @(); PacksDir = ''; DlcList = ''; ToggleLines = $false; Density = ''
        Installed = (Get-Date -Format 'yyyy-MM-dd HH:mm'); Note = "ReShade$version"; Label = 'ReShade'
    }
    Say OK 'ReShade tracked. Menu 3 turns it ON/OFF; menu 2 > 10 sets the preset and overlay key.'
    Get-Comp 'RESHADE'
}

function Repair-ReshadePaths {
    $ini = InGame 'ReShade.ini'
    if (-not (Test-Path -LiteralPath $ini)) { Say WARN 'ReShade.ini not found.'; return }
    $changed = $false
    $fx = Get-IniValue $ini 'GENERAL' 'EffectSearchPaths'
    if ($fx -notlike '*reshade-shaders\Shaders*') {
        if ($fx) { $fx = '.\reshade-shaders\Shaders,' + $fx } else { $fx = '.\reshade-shaders\Shaders' }
        if (Set-IniValue $ini 'GENERAL' 'EffectSearchPaths' $fx) { $changed = $true }
    }
    $tx = Get-IniValue $ini 'GENERAL' 'TextureSearchPaths'
    if ($tx -notlike '*reshade-shaders\Textures*') {
        if ($tx) { $tx = '.\reshade-shaders\Textures,' + $tx } else { $tx = '.\reshade-shaders\Textures' }
        if (Set-IniValue $ini 'GENERAL' 'TextureSearchPaths' $tx) { $changed = $true }
    }
    if (-not (Test-Path -LiteralPath (InGame 'reshade-shaders\Shaders'))) {
        Say WARN 'reshade-shaders\Shaders is missing. Install the ReShade shaders again.'
    }
    if ($changed) { Say OK 'ReShade.ini now searches .\reshade-shaders\Shaders and .\reshade-shaders\Textures.' }
    else { Say OK 'ReShade.ini already searches the shader and texture folders.' }
}

function Set-ReshadeConfig {
    $ini = InGame 'ReShade.ini'
    while ($true) {
        Show-ReshadeDetails
        Write-Host ' 1  Choose the preset (the .ini look)'
        Write-Host ' 2  Change the overlay key'
        Write-Host ' 3  Turn performance mode on/off'
        Write-Host ' 4  Repair the shader / texture search paths'
        Write-Host ' 0  Back'
        switch ((Read-Host 'Choose').Trim()) {
            '1' {
                if (-not (Test-Path -LiteralPath $ini)) { Say WARN 'ReShade.ini not found.'; continue }
                $presets = @(Get-ReshadePresets)
                if (-not $presets.Count) { Say WARN 'No preset found (a preset is a .ini with a Techniques= line; NVE.ini is one).'; continue }
                $current = Get-IniValue $ini 'GENERAL' 'PresetPath'
                $i = 0
                foreach ($p in $presets) {
                    $i++
                    $mark = ''
                    if ($current -and (($current -replace '^[.\\]+', '') -ieq $p)) { $mark = '   (current)' }
                    Write-Host ('  {0}  {1}{2}' -f $i, $p, $mark)
                }
                $pick = 0
                if (-not [int]::TryParse((Read-Host 'Preset number (0 = cancel)'), [ref]$pick) -or $pick -lt 0 -or $pick -gt $presets.Count) { continue }
                if ($pick -eq 0) { continue }
                if (Set-IniValue $ini 'GENERAL' 'PresetPath' ('.\' + $presets[$pick - 1])) {
                    Say OK "ReShade preset set to $($presets[$pick - 1]). It reloads at the next game start."
                } else { Say WARN 'Could not write PresetPath in ReShade.ini.' }
            }
            '2' {
                if (-not (Test-Path -LiteralPath $ini)) { Say WARN 'ReShade.ini not found.'; continue }
                $codes = @{ 'insert' = 45; 'home' = 36; 'end' = 35; 'delete' = 46; 'del' = 46
                            'f10' = 121; 'f11' = 122; 'f12' = 123; 'pageup' = 33; 'pagedown' = 34; 'tilde' = 192 }
                $answer = (Read-Host 'Overlay key (Insert, Home, End, Delete, F10-F12, PageUp/PageDown, Tilde, or a key code)').Trim().ToLower()
                $code = 0
                if (-not [int]::TryParse($answer, [ref]$code)) {
                    if (-not $codes.ContainsKey($answer)) { Say ERR "Unknown key '$answer'."; continue }
                    $code = $codes[$answer]
                }
                if (Set-IniValue $ini 'INPUT' 'KeyOverlay' "$code,0,0,0") { Say OK "ReShade overlay key set to $(Get-ReshadeKeyName "$code,0,0,0")." }
                else { Say WARN 'Could not write KeyOverlay in ReShade.ini.' }
            }
            '3' {
                if (-not (Test-Path -LiteralPath $ini)) { Say WARN 'ReShade.ini not found.'; continue }
                $cur = Get-IniValue $ini 'GENERAL' 'PerformanceMode'
                $new = '1'
                if ($cur -eq '1') { $new = '0' }
                if (Set-IniValue $ini 'GENERAL' 'PerformanceMode' $new) {
                    $text = 'off'
                    if ($new -eq '1') { $text = 'on' }
                    Say OK "ReShade performance mode is $text."
                } else { Say WARN 'Could not write PerformanceMode in ReShade.ini.' }
            }
            '4' { Repair-ReshadePaths }
            '0' { return }
        }
    }
}

function Show-ReshadeMenu {
    while ($true) {
        Show-Header
        Write-Host "ReShade: $(Get-ReshadeState)"
        Write-Host ''
        Write-Host ' 1  Track the ReShade already in the game folder'
        Write-Host ' 2  Turn ReShade ON'
        Write-Host ' 3  Turn ReShade OFF'
        Write-Host ' 4  Configure (preset, overlay key, performance mode, shader paths)'
        Write-Host ' 5  Show details'
        Write-Host ' 6  Fix the NVE look (copy its shaders, shadow-safe graphics settings)'
        Write-Host ' 0  Back'
        switch ((Read-Host 'Choose').Trim()) {
            '1' { Register-Reshade | Out-Null }
            '2' { if (Get-Comp 'RESHADE') { Set-CompEnabled 'RESHADE' $true } else { Say WARN 'Track it first (option 1).' } }
            '3' { if (Get-Comp 'RESHADE') { Set-CompEnabled 'RESHADE' $false } else { Say WARN 'Track it first (option 1).' } }
            '4' { Set-ReshadeConfig }
            '5' { Show-ReshadeDetails; Read-Host 'Enter' }
            '6' { Repair-NveLook; Read-Host 'Enter' }
            '0' { return }
        }
    }
}

function Install-Reshade {
    Register-Reshade | Out-Null
    if ($Install) { Show-ReshadeDetails; return }   # -Install reshade: no prompts
    Show-ReshadeMenu
}

# settings.xml stores floats as 1.000000; compare numbers as numbers.
function Test-ValueMatch([string]$Actual, [string]$Wanted) {
    if ($Actual -eq $Wanted) { return $true }
    $a = 0.0
    $w = 0.0
    if ([double]::TryParse($Actual, [ref]$a) -and [double]::TryParse($Wanted, [ref]$w)) { return ($a -eq $w) }
    $false
}

# Applies the tested, maximum-quality profile to the game's settings.xml.
# Kept separate from the ReShade shader repair so -ApplyGraphics works without
# the NVE zip (and can be re-applied after the game rewrites its settings).
function Apply-QualitySettings {
    $settings = Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'Rockstar Games\GTAV Enhanced\settings.xml'
    if (-not (Test-Path -LiteralPath $settings)) {
        Say WARN 'settings.xml was not found. Start the game once, then apply the profile again.'
        return $false
    }
    try {
        [xml]$xml = Get-Content -LiteralPath $settings -Raw
        $graphics = $xml.Settings.graphics
        $presets = $xml.Settings.Presets
        if (-not $graphics) { Say ERR 'settings.xml has no <graphics> section.'; return $false }

        $wanted = [ordered]@{
            ShaderQuality             = '2'      # Very High
            ShadowQuality             = '3'      # Very High (2 is only High)
            Tessellation              = '3'      # Very High
            Shadow_LongShadows        = 'false'
            Shadow_SoftShadows        = '2'      # Softer
            DoF                       = '1'      # Normal (NVE recommendation)
            RTShadows_Enabled         = 'false'  # Enhanced's RT shadow denoiser flickers
            RTCharacterShadow_Enabled = 'false'
            Shadow_Distance           = '1'      # Extended Shadows Distance: 1.0 = 0/10 in the menu
            MaxLodScale               = '0'      # Extended Distance Scaling
        }
        $changed = 0
        foreach ($name in $wanted.Keys) {
            $node = $graphics.$name
            if (-not $node) { continue }
            if (-not (Test-ValueMatch ([string]$node.value) $wanted[$name])) {
                $node.value = $wanted[$name]
                $changed++
            }
        }
        if ($presets -and $presets.RTShadowQuality -and [string]$presets.RTShadowQuality.value -ne '2') {
            $presets.RTShadowQuality.value = '2'
            $changed++
        }
        if ($changed) {
            Backup-File $settings
            $xml.Save($settings)
            Say OK "Graphics profile applied ($changed value(s) updated); a backup was made."
        } else {
            Say OK 'Graphics profile was already set - nothing to change.'
        }
        Say INFO 'Shader Very High, Shadows Very High, Tessellation Very High, DoF Normal, Long Shadows Off, Soft Shadows Softer.'
        Say INFO 'RT Shadows Off, Extended Shadows Distance 1.0, Extended Distance Scaling 0.'
        return $true
    } catch {
        Say ERR ('Could not edit settings.xml: ' + $_.Exception.Message)
        return $false
    }
}

# NVE ships its own ReShade shaders and a preset. Without them ReShade loads no
# effects at all, and the game's "Shader Quality: Normal" makes NVE's custom
# shaders produce the blocky / vanishing shadows people report. This repairs both.
function Repair-NveLook {
    if (Test-GameRunning) { Say WARN 'Close GTA V first: it rewrites settings.xml when it exits.'; return }
    $src = $Source
    if (-not $src) { $src = $script:LastNveSource }
    if ($src -and -not (Test-Path -LiteralPath $src)) { $src = $null }
    if (-not $src) {
        $src = Find-Download @('*NVE*.zip', '*NaturalVision*.zip') 'NaturalVision Enhanced zip (its Main Package has the ReShade shaders)'
    }
    if (-not $src) { return }
    if (-not (Test-Path -LiteralPath $src)) { Say ERR "Not found: $src"; return }

    $copied = 0
    if (Test-Path -LiteralPath $src -PathType Container) {
        $found = @(Get-ChildItem -LiteralPath $src -Recurse -Directory -Filter 'reshade-shaders' -ErrorAction SilentlyContinue | Select-Object -First 1)
        if (-not $found.Count) { Say ERR 'That folder has no reshade-shaders folder.'; return }
        Copy-DirectoryInto $found[0].FullName (InGame 'reshade-shaders')
        $copied = @(Get-ChildItem -LiteralPath (InGame 'reshade-shaders') -Recurse -File -ErrorAction SilentlyContinue).Count
    } elseif ($src -match '(?i)\.zip$') {
        $zip = [IO.Compression.ZipFile]::OpenRead($src)
        try {
            foreach ($entry in $zip.Entries) {
                if ($entry.FullName.EndsWith('/')) { continue }
                $marker = 'reshade-shaders/'
                $at = $entry.FullName.IndexOf($marker, [StringComparison]::OrdinalIgnoreCase)
                if ($at -lt 0) { continue }
                $rel = $entry.FullName.Substring($at) -replace '/', '\'
                $dest = Join-Path $script:Game $rel
                Ensure-Dir (Split-Path -Parent $dest)
                [IO.Compression.ZipFileExtensions]::ExtractToFile($entry, (Get-LongPath $dest), $true)
                $copied++
            }
        } finally { $zip.Dispose() }
    } else {
        Say ERR 'Point -Source at the NVE .zip, or at its extracted Main Package folder.'
        return
    }
    if (-not $copied) { Say ERR 'No reshade-shaders files were found in that download.'; return }

    $ini = InGame 'ReShade.ini'
    if (Test-Path -LiteralPath $ini) {
        Set-IniValue $ini 'GENERAL' 'EffectSearchPaths' '.\reshade-shaders\Shaders' | Out-Null
        Set-IniValue $ini 'GENERAL' 'TextureSearchPaths' '.\reshade-shaders\Textures' | Out-Null
        if (Has 'NVE.ini') { Set-IniValue $ini 'GENERAL' 'PresetPath' '.\NVE.ini' | Out-Null }
    } else {
        Say WARN 'ReShade.ini was not found; install ReShade first (menu 2 > 10).'
    }

    # NVE.ini also lists rain/cloud effects that are not in the shipped package.
    # ReShade only loads .fx; drop references whose file is absent so the log stays clean.
    $preset = InGame 'NVE.ini'
    if (Test-Path -LiteralPath $preset) {
        $shaderDir = InGame 'reshade-shaders\Shaders'
        $lines = [IO.File]::ReadAllLines($preset)
        $dropped = 0
        for ($i = 0; $i -lt $lines.Count; $i++) {
            if ($lines[$i] -match '^(Techniques|TechniqueSorting)=(.*)$') {
                $key = $Matches[1]
                $refs = @($Matches[2] -split ',' | Where-Object { $_ })
                $keep = @($refs | Where-Object {
                    $file = ($_ -split '@')[-1]
                    Test-Path -LiteralPath (Join-Path $shaderDir $file)
                })
                $dropped += ($refs.Count - $keep.Count)
                $lines[$i] = $key + '=' + ($keep -join ',')
            }
        }
        if ($dropped) {
            Backup-File $preset
            [IO.File]::WriteAllLines($preset, $lines)
            Say INFO "NVE.ini: dropped $dropped effect reference(s) whose .fx file is not in the package."
        }
    }

    Apply-QualitySettings | Out-Null

    Say OK "NVE's ReShade shaders installed ($copied files); preset is NVE.ini."
    Say INFO 'Insert opens ReShade in game. Check the look at Del Perro Pier, 13:00, ExtraSunny.'
}

function Get-LweDensity([string]$Text) {
    if ($Text -and $Text -match '(?i)(high|medium|low)') { return $Matches[1].ToLower() }
    ''
}
function Get-LweRoot {
    if ($Source -and (Test-Path -LiteralPath $Source -PathType Container)) { return (Get-Item -LiteralPath $Source).FullName }
    if (Test-Path -LiteralPath $script:ModsDir) {
        $auto = Get-ChildItem -LiteralPath $script:ModsDir -Directory -Filter 'LWE*' -ErrorAction SilentlyContinue |
                Sort-Object LastWriteTime -Descending | Select-Object -First 1
        if ($auto) { return $auto.FullName }

        # A fresh download is a zip. Unpack it once so the density folders can be
        # listed and installed exactly like an extracted package.
        $zip = @(Get-ChildItem -LiteralPath $script:ModsDir -File -Filter 'LWE*.zip' -ErrorAction SilentlyContinue |
                 Sort-Object LastWriteTime -Descending | Select-Object -First 1)
        if ($zip.Count) {
            $stage = Join-Path $script:Store ("staging\lwe-package-$script:Session")
            if (Test-Path -LiteralPath $stage) { Remove-Item -LiteralPath $stage -Recurse -Force }
            Say STEP "Unpacking $($zip[0].Name) so its density options can be read (one time)..."
            Expand-SourceTo $zip[0].FullName $stage
            $script:LweStagedRoot = $stage
            $density = @(Get-ChildItem -LiteralPath $stage -Directory -Recurse -ErrorAction SilentlyContinue |
                         Where-Object {
                             $_.Name -match '(?i)(high|medium|low)' -and
                             @(Get-ChildItem -LiteralPath $_.FullName -Filter '*.oiv' -File -ErrorAction SilentlyContinue).Count
                         } | Sort-Object { $_.FullName.Length } | Select-Object -First 1)
            if ($density.Count) { return $density[0].Parent.FullName }
            $oivDir = @(Get-ChildItem -LiteralPath $stage -Directory -Recurse -ErrorAction SilentlyContinue |
                        Where-Object { @(Get-ChildItem -LiteralPath $_.FullName -Filter '*.oiv' -File -ErrorAction SilentlyContinue).Count } |
                        Sort-Object { $_.FullName.Length } | Select-Object -First 1)
            if ($oivDir.Count) { return $oivDir[0].FullName }
            return $stage
        }
    }
    if ($script:NoPromptDownloads) { return $null }
    $picked = Pick-Folder 'Pick the unzipped LWE package, or one of its High / Medium / Low folders'
    if ($picked) { return (Get-Item -LiteralPath $picked).FullName }
    $null
}

function Get-LweOptions([string]$Root) {
    $options = @()
    if (-not (Test-Path -LiteralPath $Root)) { return @() }

    # A picked density folder ("LWE Enhanced - High Density") is already one complete option.
    $here = @(Get-ChildItem -LiteralPath $Root -Filter '*.oiv' -File -ErrorAction SilentlyContinue)
    if ($here.Count) {
        $options += [pscustomobject]@{
            Name  = (Split-Path -Leaf $Root)
            Path  = $Root
            Src   = $Root
            Kind  = 'oiv'
            Packs = @()
            Size  = [int64](($here | Measure-Object -Property Length -Sum).Sum)
        }
    }

    # The package root: one option per "LWE Enhanced - ... Density" folder.
    foreach ($dir in @(Get-ChildItem -LiteralPath $Root -Directory -ErrorAction SilentlyContinue |
                       Where-Object { $_.Name -match '(?i)(high|medium|low)' } |
                       Sort-Object @{Expression = { if ($_.Name -match '(?i)high') { 0 } elseif ($_.Name -match '(?i)medium') { 1 } elseif ($_.Name -match '(?i)low') { 2 } else { 3 } }}, Name)) {
        $oivs = @(Get-ChildItem -LiteralPath $dir.FullName -Filter '*.oiv' -File -ErrorAction SilentlyContinue)
        if (-not $oivs.Count) { continue }
        if (@($options | Where-Object { $_.Path -eq $dir.FullName }).Count) { continue }
        $options += [pscustomobject]@{
            Name  = $dir.Name
            Path  = $dir.FullName
            Src   = $dir.FullName
            Kind  = 'oiv'
            Packs = @()
            Size  = [int64](($oivs | Measure-Object -Property Length -Sum).Sum)
        }
    }

    # LWE's own NVE package: the packs are already unpacked in onigiri\dlcpacks.
    foreach ($candidate in @((Join-Path $Root 'onigiri\dlcpacks'), $Root)) {
        # Only real DLC packs count: the density option folders are also named "LWE ...".
        $packs = @(Get-LwePacks $candidate | Where-Object { $_.HasRpf })
        if (-not $packs.Count) { continue }
        $label = 'NVE package (onigiri\dlcpacks)'
        if ($candidate -eq $Root) { $label = (Split-Path -Leaf $Root) + ' (dlcpacks)' }
        $options += [pscustomobject]@{
            Name  = $label
            Path  = $candidate
            Src   = $candidate
            Kind  = 'nve'
            Packs = @($packs | ForEach-Object Name)
            Size  = 0
        }
        break
    }

    @($options)
}

# Installs every .oiv in one LWE density folder and returns its pack names.
function Install-LweOivPacks([string]$Path, $Setup) {
    $packs = @()
    $oivs = @(Get-ChildItem -LiteralPath $Path -Filter '*.oiv' -File -ErrorAction SilentlyContinue | Sort-Object Name)
    if (-not $oivs.Count) { Say ERR "No .oiv files in $Path."; return @() }
    foreach ($oiv in $oivs) {
        $result = Install-OivDirect $oiv.FullName $Setup.Dlc
        if (-not @($result.Packs).Count) { Say ERR "$($oiv.Name) has no DLC pack inside (assembly.xml)." }
        $packs += @($result.Packs)
    }
    @($packs)
}

function Install-Lwe {
    $setup = Get-Setup
    if (Test-GameRunning) { Say WARN 'Close GTA V first.'; return }
    $root = Get-LweRoot
    if (-not $root) { return }
    $options = @(Get-LweOptions $root)
    if (-not $options.Count) {
        Say ERR "No LWE packs found in '$root'."
        Say INFO 'Pick the package folder (it holds "LWE Enhanced - High/Medium/Low Density"), or one of those folders.'
        return
    }

    $want = $Density
    if (-not $want) {
        $leafDensity = Get-LweDensity (Split-Path -Leaf $root)
        if ($leafDensity) { $want = $leafDensity; Say INFO "Using the $leafDensity density you picked." }
    }

    $current = Get-Comp 'LWE'
    $choice = $null
    if ($want) {
        $match = @($options | Where-Object { $_.Name -match ('(?i)' + $want) } | Select-Object -First 1)
        if ($match.Count) { $choice = $match[0] }
        elseif ($Density) {
            Say ERR ("No '$Density' option in '$root'. Available: " + (($options | ForEach-Object Name) -join ', '))
            return
        }
    }
    if (-not $choice) {
        if ($options.Count -eq 1) {
            $choice = $options[0]
            Say INFO "LWE option: $($choice.Name)"
        } else {
            Write-Host ''
            for ($i = 0; $i -lt $options.Count; $i++) {
                $size = ''
                if ($options[$i].Size -gt 0) { $size = ' - {0:N2} GB' -f ($options[$i].Size / 1GB) }
                $mark = ''
                if ($current -and $current.Density -and ($options[$i].Name -match $current.Density)) { $mark = '   (installed)' }
                Write-Host ('  {0}  {1}{2}{3}' -f ($i + 1), $options[$i].Name, $size, $mark)
            }
            $answer = (Read-Host 'Which option? (number, or high/medium/low - ONE only)').Trim()
            if (-not $answer) { return }
            $pick = 0
            if ([int]::TryParse($answer, [ref]$pick)) {
                if ($pick -lt 1 -or $pick -gt $options.Count) { return }
                $choice = $options[$pick - 1]
            } else {
                $match = @($options | Where-Object { $_.Name -match ('(?i)' + [regex]::Escape($answer)) } | Select-Object -First 1)
                if (-not $match.Count) { Say ERR "No option named '$answer'."; return }
                $choice = $match[0]
            }
        }
    }

    $densityName = Get-LweDensity $choice.Name
    if (-not $densityName) {
        foreach ($pack in @($choice.Packs)) {
            $densityName = Get-LweDensity $pack
            if ($densityName) { break }
        }
    }
    if (-not $densityName) { $densityName = 'custom' }
    $oldPacks = @(Get-LwePacks $setup.Dlc | ForEach-Object Name)
    $newPacks = @()

    if ($choice.Kind -eq 'nve') {
        if (-not $setup.Nve) {
            Say ERR "That is LWE's NVE package, but NVE is not installed. Use one of the .oiv density folders instead."
            return
        }
        $srcDlc = $choice.Src
        if (-not $srcDlc) { $srcDlc = Join-Path $root 'onigiri\dlcpacks' }
        if ($srcDlc -eq $setup.Dlc) {
            $newPacks = @(Get-LwePacks $srcDlc | Where-Object { $_.HasRpf } | ForEach-Object Name)
        } else {
            foreach ($pack in @(Get-LwePacks $srcDlc)) {
                $dest = Join-Path $setup.Dlc $pack.Name
                if (Test-Path -LiteralPath $dest) { Move-ToQuarantine $dest }
                Copy-Item -LiteralPath $pack.Path -Destination $dest -Recurse -Force
                if (Test-Path -LiteralPath (Join-Path $dest 'dlc.rpf')) { $newPacks += $pack.Name }
                else { Say ERR "$($pack.Name) copied without a dlc.rpf." }
            }
        }
        Say OK ("Copied LWE's NVE packs: " + ($newPacks -join ', '))
    } elseif ($setup.Nve) {
        Ensure-Dir $setup.Dlc
        foreach ($pack in @(Get-LwePacks $setup.Dlc | Where-Object { $_.Density -ne 'any' -and $_.Density -ne $densityName })) {
            Say WARN "Removing the other density: $($pack.Name)"
            Move-ToQuarantine $pack.Path
        }
        $newPacks = @(Install-LweOivPacks $choice.Path $setup)
        if (-not $newPacks.Count) { return }
        Say OK ("Installed the $densityName packs: " + (($newPacks | Select-Object -Unique) -join ', '))
        Say INFO "LWE's own NVE package is the officially supported variant; this .oiv build is the same packs through onigiri."
    } else {
        if (-not $setup.OpenRpf) { Say ERR 'OpenRPF.asi is missing; the mods folder is ignored. Install OpenRPF first.'; return }
        if (-not (Get-RpfBridge)) { Say ERR 'Run tools\Build-RpfBridge.ps1 once to build the local RPF bridge.'; return }
        if (-not (Ensure-ModsRpf)) { return }
        Ensure-Dir $setup.Dlc
        foreach ($pack in @(Get-LwePacks $setup.Dlc | Where-Object { $_.Density -ne 'any' -and $_.Density -ne $densityName })) {
            Say WARN "Removing the other density: $($pack.Name)"
            Move-ToQuarantine $pack.Path
        }
        $newPacks = @(Install-LweOivPacks $choice.Path $setup)
        if (-not $newPacks.Count) { return }
        Say OK ("Installed the $densityName packs: " + (($newPacks | Select-Object -Unique) -join ', '))
        Say INFO 'OpenRPF mode: packs are in mods\update\x64\dlcpacks; their dlclist lines are added next.'
    }

    $newPacks = @($newPacks | Select-Object -Unique)
    if (-not $newPacks.Count) { Say ERR 'Nothing was installed.'; return }
    $missing = @($newPacks | Where-Object { -not (Test-Path -LiteralPath (Join-Path (Join-Path $setup.Dlc $_) 'dlc.rpf')) })
    if ($missing.Count) { Say ERR ('These packs have no dlc.rpf after the install: ' + ($missing -join ', ')); return }
    $stale = @($oldPacks | Where-Object { $newPacks -notcontains $_ })
    if ($setup.Nve) {
        if ($setup.DlcList) { Set-DlcItems -ListPath $setup.DlcList -Add $newPacks -Remove $stale | Out-Null }
    } else {
        if (-not (Get-RpfBridge)) { Say ERR 'Run tools\Build-RpfBridge.ps1 once to build the local RPF bridge.'; return }
        if (-not (Set-RpfDlcItems -RpfPath $setup.ModsRpf -Add $newPacks -Remove $stale)) { return }
    }
    if ($stale.Count) { Say INFO ("Dropped these old packs from the list: " + ($stale -join ', ')) }
    $rpfRel = ''
    if (-not $setup.Nve) { $rpfRel = Get-RelPath $setup.ModsRpf }
    Save-Component 'LWE' @{
        Enabled = $true; Files = @(); AllFiles = @(); Packs = $newPacks; Dirs = @()
        PacksDir = (Get-RelPath $setup.Dlc); DlcList = (Get-RelPath $setup.DlcList); ToggleLines = $true
        Rpf = $rpfRel; RpfInternal = ''; RpfSource = ''
        Density = $densityName; Installed = (Get-Date -Format 'yyyy-MM-dd HH:mm')
        Note = "LWE $densityName"; Label = 'Lively World Expansion'
    }
    foreach ($conflict in @('forest_n', 'forest_s', 'vremastered')) {
        if (Test-Path -LiteralPath (Join-Path $setup.Dlc $conflict)) {
            Say WARN "$conflict (Forests of San Andreas / V Remastered) is installed too: trees inside trees. Use one or the other."
        }
    }
    Say OK "Lively World Expansion ($densityName) is installed. Switch density any time by picking another option."
    if ($script:LweStagedRoot -and (Test-Path -LiteralPath $script:LweStagedRoot)) {
        Remove-Item -LiteralPath $script:LweStagedRoot -Recurse -Force -ErrorAction SilentlyContinue
        $script:LweStagedRoot = ''
    }
}
function Install-Nge {
    $setup = Get-Setup
    $src = Find-Download @('physicstasks.ymt', '*NextGen*Euphoria*.rar', '*NextGen*Euphoria*.zip', '*NextGen*Euphoria*.7z') 'NextGen Euphoria physicstasks.ymt'
    if (-not $src) { return }
    $stage = ''
    $ymt = $src
    if ($src -notmatch '(?i)physicstasks\.ymt$') {
        $stage = Join-Path $script:Store "staging\nge-$script:Session"
        if (Test-Path -LiteralPath $stage) { Remove-Item -LiteralPath $stage -Recurse -Force }
        Say STEP "Unpacking $([IO.Path]::GetFileName($src))..."
        Expand-SourceTo $src $stage
        $hit = Get-ChildItem -LiteralPath $stage -Recurse -File -Filter 'physicstasks.ymt' -ErrorAction SilentlyContinue | Select-Object -First 1
        if (-not $hit) { Say ERR 'No physicstasks.ymt in that download.'; return }
        $ymt = $hit.FullName
    }

    if ($setup.Nve) {
        $rel = 'onigiri\platform\data\tune\physicstasks.ymt'
        $dest = InGame $rel
        Ensure-Dir (Split-Path -Parent $dest)
        foreach ($old in @($dest, "$dest.off")) {
            if (Test-Path -LiteralPath $old) { Move-ToQuarantine $old }
        }
        Copy-Item -LiteralPath $ymt -Destination $dest -Force
        Save-Component 'NGE' @{
            Enabled = $true; Files = @($rel); AllFiles = @($rel); Packs = @(); Dirs = @()
            PacksDir = ''; DlcList = ''; Rpf = ''; RpfInternal = ''; RpfSource = ''
            ToggleLines = $false; Density = ''
            Installed = (Get-Date -Format 'yyyy-MM-dd HH:mm'); Note = 'NextGen Euphoria (NVE / onigiri)'; Label = 'NextGen Euphoria'
        }
        Say OK 'NextGen Euphoria installed in onigiri\platform\data\tune.'
        Say INFO 'It now works alongside NVE; menu 3 turns it off/on, menu 4 removes it.'
        if ($stage -and (Test-Path -LiteralPath $stage)) { Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue }
        return
    }

    if (-not (Has 'OpenRPF.asi')) { Say ERR 'OpenRPF.asi is missing - the mods folder is ignored.'; return }
    if (-not (Ensure-ModsRpf)) { return }
    if (-not (Get-RpfBridge)) { Say ERR 'Run tools\Build-RpfBridge.ps1 once to build the local RPF bridge.'; return }
    $internal = 'x64\data\tune\physicstasks.ymt'
    if (-not (Invoke-RpfBridge 'put' $setup.ModsRpf @($internal, $ymt))) { return }
    Save-Component 'NGE' @{
        Enabled = $true; Files = @(); AllFiles = @(); Packs = @(); Dirs = @()
        PacksDir = ''; DlcList = ''; Rpf = (Get-RelPath $setup.ModsRpf); RpfInternal = $internal; RpfSource = $ymt
        ToggleLines = $false; Density = ''
        Installed = (Get-Date -Format 'yyyy-MM-dd HH:mm'); Note = 'NextGen Euphoria (OpenRPF)'; Label = 'NextGen Euphoria'
    }
    Say OK 'NextGen Euphoria installed in mods\update\update.rpf\x64\data\tune.'
    if ($stage -and (Test-Path -LiteralPath $stage)) { Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue }
}

# Finds a download without ever opening a file picker (used by -Install all).
function Get-InstallDownload {
    param([string[]]$Patterns, [string]$ExcludePattern)
    if (-not (Test-Path -LiteralPath $script:ModsDir)) { return $null }
    $hits = New-Object System.Collections.Generic.List[object]
    foreach ($pattern in @($Patterns)) {
        foreach ($hit in @(Get-ChildItem -LiteralPath $script:ModsDir -Filter $pattern -File -Recurse -ErrorAction SilentlyContinue)) {
            if ($ExcludePattern -and $hit.Name -match $ExcludePattern) { continue }
            $hits.Add($hit)
        }
    }
    if (-not $hits.Count) { return $null }
    ($hits | Sort-Object LastWriteTime -Descending | Select-Object -First 1).FullName
}

# One command for a fresh setup: installs what it finds, in the order that works,
# never prompts, never touches a mod that is already tracked, then applies the look.
function Install-Everything {
    if (Test-GameRunning) { Say WARN 'Close GTA V first.'; return }
    Say STEP 'Full setup - installing in the tested order. Existing mods are left alone.'
    $script:NoPromptDownloads = $true
    $results = New-Object System.Collections.Generic.List[object]
    try {
        $steps = @(
            @{ Key = 'SHV';    Name = 'Script Hook V';              Action = { Install-Shv } },
            @{ Key = 'SHVDNE'; Name = 'ScriptHookVDotNet Enhanced'; Action = { Install-Shvdne } },
            @{ Key = 'NVE';    Name = 'NaturalVision Enhanced';     Action = { Install-Nve } },
            @{ Key = 'HUD';    Name = 'GTA VI-Inspired HUD';        Action = { Install-Hud } },
            @{ Key = 'LWE';    Name = 'Lively World Expansion';     Action = { Install-Lwe } },
            @{ Key = 'NGE';    Name = 'NextGen Euphoria';           Action = { Install-Nge } },
            @{ Key = 'MENYOO'; Name = 'Menyoo';                     Action = { Install-Menyoo } },
            @{ Key = 'XTREME'; Name = 'XtremeTool';                 Action = { Install-Xtreme } }
        )
        $n = 0
        foreach ($step in $steps) {
            $n++
            Write-Host ''
            Say STEP ("[$n/$($steps.Count)] " + $step.Name)
            if (Get-Comp $step.Key) {
                Say INFO "$($step.Name) is already tracked - left as it is."
                $results.Add([pscustomobject]@{ Name = $step.Name; State = 'already installed' })
                continue
            }
            try { & $step.Action }
            catch { Say ERR "$($step.Name): $($_.Exception.Message)" }
            if (Get-Comp $step.Key) { $results.Add([pscustomobject]@{ Name = $step.Name; State = 'installed' }) }
            else { $results.Add([pscustomobject]@{ Name = $step.Name; State = 'skipped (no download)' }) }
        }

        # ReShade installs itself from reshade.me; the manager tracks and configures it.
        if (-not (Get-Comp 'RESHADE') -and ((Test-Path -LiteralPath (InGame 'ReShade.asi')) -or (Test-Path -LiteralPath (InGame 'ReShade.asi.off')))) {
            Register-Reshade | Out-Null
            $results.Add([pscustomobject]@{ Name = 'ReShade'; State = 'tracked' })
        } elseif (Get-Comp 'RESHADE') {
            $results.Add([pscustomobject]@{ Name = 'ReShade'; State = 'already installed' })
        } else {
            $results.Add([pscustomobject]@{ Name = 'ReShade'; State = 'not found - install it from reshade.me' })
        }

        Write-Host ''
        $nveZip = Get-InstallDownload @('*NVE*.zip', '*NaturalVision*.zip')
        if ($nveZip) {
            $script:LastNveSource = $nveZip
            Say STEP 'NVE look: ReShade shaders + quality profile'
            Repair-NveLook
        } else {
            Apply-QualitySettings | Out-Null
        }
    } finally {
        $script:NoPromptDownloads = $false
    }

    Write-Host ''
    Say STEP 'Setup summary'
    foreach ($r in $results) {
        $color = 'Yellow'
        if ($r.State -eq 'installed') { $color = 'Green' }
        elseif ($r.State -in @('already installed', 'tracked')) { $color = 'Gray' }
        Write-Host ('  {0,-26} {1}' -f $r.Name, $r.State) -ForegroundColor $color
    }
    Say INFO 'Run -Verify for the file-by-file check, then launch Story Mode.'
}

function Find-CodeWalker {
    $saved = $script:C['TOOLS']
    if ($saved -and $saved.Walker -and (Test-Path -LiteralPath $saved.Walker)) { return $saved.Walker }
    $roots = @([Environment]::GetFolderPath('Desktop'), (Join-Path $env:USERPROFILE 'Downloads'), $script:ModsDir) |
             Where-Object { $_ -and (Test-Path -LiteralPath $_) }
    $hit = @($roots | ForEach-Object {
        Get-ChildItem -LiteralPath $_ -Filter 'CodeWalker*RPF*Explorer*.exe' -File -Recurse -Depth 4 -ErrorAction SilentlyContinue
    }) | Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if ($hit) { return $hit.FullName }
    Say WARN 'CodeWalker RPF Explorer not found - point me to it.'
    Pick-File 'Find CodeWalker RPF Explorer' 'RPF Explorer (*.exe)|*RPF*Explorer*.exe|Programs (*.exe)|*.exe'
}

function Get-RelPath([string]$Path) {
    if (-not $Path) { return '' }
    $Path.Substring($script:Game.Length).TrimStart('\')
}
function Get-FileState([string]$Rel) {
    if (Test-Path -LiteralPath (InGame $Rel)) { return 'ON' }
    if (Test-Path -LiteralPath (InGame ($Rel + '.off'))) { return 'OFF' }
    'missing'
}

function New-CheckRow([string]$Name, [string]$Level, [string]$Detail) {
    [pscustomobject]@{ Name = $Name; Level = $Level; Detail = $Detail }
}

# File-by-file health check. Returns the number of blocking problems.
function Test-Install {
    $setup = Get-Setup
    $rows = New-Object System.Collections.Generic.List[object]

    # Script Hook V
    $shvMissing = @()
    $shvOn = 0
    foreach ($name in @('ScriptHookV.dll', 'xinput1_4.dll')) {
        $state = Get-FileState $name
        if ($state -eq 'missing') { $shvMissing += $name } elseif ($state -eq 'ON') { $shvOn++ }
    }
    if ($shvMissing.Count) { $rows.Add((New-CheckRow 'Script Hook V' 'ERR' ('missing: ' + ($shvMissing -join ', ')))) }
    else { $rows.Add((New-CheckRow 'Script Hook V' 'OK' "ScriptHookV.dll + xinput1_4.dll ($shvOn/2 active)")) }

    $argsState = Get-FileState 'args.txt'
    if ($argsState -eq 'ON') {
        $argsText = [IO.File]::ReadAllText((InGame 'args.txt'))
        if ($argsText -match '(?i)-nobattleye') { $rows.Add((New-CheckRow 'Story Mode launch args' 'OK' 'args.txt contains -nobattleye')) }
        else { $rows.Add((New-CheckRow 'Story Mode launch args' 'WARN' 'args.txt has no -nobattleye (the game may refuse mods)')) }
    } elseif ($argsState -eq 'OFF') {
        $rows.Add((New-CheckRow 'Story Mode launch args' 'OK' 'args.txt is off with Script Hook V'))
    } else {
        $rows.Add((New-CheckRow 'Story Mode launch args' 'WARN' 'args.txt is missing'))
    }

    # SHVDNE
    $needed = @('ScriptHookVDotNet.asi', 'ScriptHookVDotNet.ini', 'ScriptHookVDotNet2.dll', 'ScriptHookVDotNet3.dll', 'MinHook.x64.dll')
    $missing = @($needed | Where-Object { (Get-FileState $_) -eq 'missing' })
    if ($missing.Count) {
        $rows.Add((New-CheckRow 'SHVDNE' 'ERR' ('missing: ' + ($missing -join ', '))))
    } elseif (Test-Path -LiteralPath (InGame 'ScriptHookVDotNet.asi')) {
        $vi = (Get-Item -LiteralPath (InGame 'ScriptHookVDotNet.asi')).VersionInfo
        if ("$($vi.ProductName) $($vi.FileDescription)" -match '(?i)enhanced') {
            $rows.Add((New-CheckRow 'SHVDNE' 'OK' "Enhanced build $($vi.ProductVersion)"))
        } else {
            $rows.Add((New-CheckRow 'SHVDNE' 'ERR' 'the normal ScriptHookVDotNet build is installed (needs SHVDNE)'))
        }
    } else {
        $rows.Add((New-CheckRow 'SHVDNE' 'WARN' 'installed but switched off'))
    }

    # NaturalVision Enhanced
    if (-not $setup.Nve) {
        $rows.Add((New-CheckRow 'NaturalVision Enhanced' 'ERR' 'onigiri loader not installed'))
    } else {
        $bad = @()
        foreach ($rel in @('NVE.asi', 'onigiri.asi')) {
            if ((Get-FileState $rel) -eq 'missing') { $bad += $rel }
        }
        if (-not (Test-Path -LiteralPath (InGame 'onigiri\common\data\dlclist.xml'))) { $bad += 'onigiri\common\data\dlclist.xml' }
        if ($bad.Count) { $rows.Add((New-CheckRow 'NaturalVision Enhanced' 'ERR' ('missing: ' + ($bad -join ', ')))) }
        else {
            $loader = if ((Get-FileState 'NVE.asi') -eq 'ON' -or (Get-FileState 'onigiri.asi') -eq 'ON') { 'ON' } else { 'OFF' }
            $rows.Add((New-CheckRow 'NaturalVision Enhanced' 'OK' "onigiri loader + dlclist.xml present ($loader)"))
        }
    }

    # GTA VI-Inspired HUD
    if (-not (Get-Comp 'HUD')) {
        $rows.Add((New-CheckRow 'GTA VI-Inspired HUD' 'WARN' 'not installed'))
    } else {
        $packOk = Test-Path -LiteralPath (Join-Path $setup.Dlc 'vihud\dlc.rpf')
        $scriptState = Get-FileState 'scripts\GTA6Hud.dll'
        if ($packOk -and $scriptState -ne 'missing') { $rows.Add((New-CheckRow 'GTA VI-Inspired HUD' 'OK' "vihud pack + scripts\GTA6Hud.dll ($scriptState)")) }
        else { $rows.Add((New-CheckRow 'GTA VI-Inspired HUD' 'ERR' ("vihud pack: $(if ($packOk) {'yes'} else {'no'}); GTA6Hud.dll: $(if ($scriptState -eq 'missing') {'no'} else {$scriptState})"))) }
    }

    # Lively World Expansion
    $lweComp = Get-Comp 'LWE'
    $packs = @(Get-LwePacks $setup.Dlc | Where-Object { $_.HasRpf })
    if (-not $lweComp) {
        $rows.Add((New-CheckRow 'Lively World Expansion' 'WARN' 'not installed'))
    } elseif (-not $packs.Count) {
        $rows.Add((New-CheckRow 'Lively World Expansion' 'ERR' 'no lwe* pack with dlc.rpf found'))
    } else {
        $listText = ''
        if ($setup.DlcList -and (Test-Path -LiteralPath $setup.DlcList)) { $listText = [IO.File]::ReadAllText($setup.DlcList) }
        $unlisted = @($packs | Where-Object { $listText -notmatch [regex]::Escape("/$($_.Name)/") })
        if ($unlisted.Count -eq 0) {
            $densityText = 'density not recorded'
            if ($lweComp.Density) { $densityText = "$($lweComp.Density) density" }
            $rows.Add((New-CheckRow 'Lively World Expansion' 'OK' "$densityText - $($packs.Count) packs listed"))
        } elseif ($setup.DlcList -and $unlisted.Count -eq $packs.Count) {
            $rows.Add((New-CheckRow 'Lively World Expansion' 'OK' "$($packs.Count) packs on disk, switched OFF (no dlclist.xml lines)"))
        } else {
            $rows.Add((New-CheckRow 'Lively World Expansion' 'ERR' ('not in dlclist.xml: ' + (($unlisted | ForEach-Object Name) -join ', '))))
        }
    }

    # NextGen Euphoria
    $ngeRel = 'onigiri\platform\data\tune\physicstasks.ymt'
    if (Get-Comp 'NGE') {
        $ngeState = Get-FileState $ngeRel
        if ($ngeState -eq 'missing') { $rows.Add((New-CheckRow 'NextGen Euphoria' 'ERR' 'tracked, but physicstasks.ymt is missing')) }
        else { $rows.Add((New-CheckRow 'NextGen Euphoria' 'OK' "physicstasks.ymt ($ngeState)")) }
    } else {
        $rows.Add((New-CheckRow 'NextGen Euphoria' 'WARN' 'not installed'))
    }

    # Menyoo / XtremeTool
    foreach ($pair in @(@{ Name = 'Menyoo'; File = 'Menyoo.asi' }, @{ Name = 'XtremeTool'; File = 'XtremeTool.asi' })) {
        $state = Get-FileState $pair.File
        if ($state -eq 'missing') { $rows.Add((New-CheckRow $pair.Name 'WARN' 'not installed')) }
        else { $rows.Add((New-CheckRow $pair.Name 'OK' "$($pair.File) ($state)")) }
    }

    # ReShade
    $rsState = Get-FileState 'ReShade.asi'
    if ($rsState -eq 'missing') {
        $rows.Add((New-CheckRow 'ReShade' 'WARN' 'not installed (reshade.me)'))
    } else {
        $shaders = Test-Path -LiteralPath (InGame 'reshade-shaders\Shaders')
        $preset = ''
        if (Test-Path -LiteralPath (InGame 'ReShade.ini')) { $preset = [string](Get-IniValue (InGame 'ReShade.ini') 'GENERAL' 'PresetPath') }
        $addons = @(Get-ReshadeAddons).Count
        if ($shaders -and $preset) {
            $rows.Add((New-CheckRow 'ReShade' 'OK' "$rsState - preset $preset, shaders present, $addons add-on(s)"))
        } else {
            $rows.Add((New-CheckRow 'ReShade' 'WARN' "$rsState - shaders: $(if ($shaders) {'yes'} else {'no'}); preset: $(if ($preset) {$preset} else {'not set'})"))
        }
    }

    # Crash risks
    $conflicts = @()
    if (Test-Path -LiteralPath (InGame 'OpenIV.asi')) { $conflicts += 'OpenIV.asi (NVE exits at startup)' }
    if ($setup.Nve -and (Test-Path -LiteralPath (InGame 'OpenRPF.asi'))) { $conflicts += 'OpenRPF.asi next to NVE' }
    $zero = @(Get-ChildItem -LiteralPath $script:Game -Filter '*.asi' -File -ErrorAction SilentlyContinue | Where-Object { $_.Length -eq 0 })
    foreach ($z in $zero) { $conflicts += "$($z.Name) is 0 bytes" }
    if ($conflicts.Count) { $rows.Add((New-CheckRow 'Crash risks' 'ERR' ($conflicts -join '; '))) }
    else { $rows.Add((New-CheckRow 'Crash risks' 'OK' 'no OpenIV.asi, no competing loader, no 0-byte plugins')) }

    # Graphics profile
    $settings = Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'Rockstar Games\GTAV Enhanced\settings.xml'
    if (Test-Path -LiteralPath $settings) {
        try {
            [xml]$xml = Get-Content -LiteralPath $settings -Raw
            $g = $xml.Settings.graphics
            $want = [ordered]@{ ShaderQuality = '2'; ShadowQuality = '3'; Tessellation = '3'; Shadow_SoftShadows = '2'; DoF = '1'; Shadow_Distance = '1'; MaxLodScale = '0' }
            $diff = @()
            foreach ($name in $want.Keys) {
                $node = $g.$name
                if ($node -and -not (Test-ValueMatch ([string]$node.value) $want[$name])) { $diff += "$name=$($node.value) (want $($want[$name]))" }
            }
            if ($g.RTShadows_Enabled -and [string]$g.RTShadows_Enabled.value -eq 'true') { $diff += 'RT Shadows are ON' }
            if ($diff.Count) { $rows.Add((New-CheckRow 'Graphics profile' 'WARN' ($diff -join '; '))) }
            else { $rows.Add((New-CheckRow 'Graphics profile' 'OK' 'Very High shadows/shaders, RT shadows off, shadows distance 1.0')) }
        } catch {
            $rows.Add((New-CheckRow 'Graphics profile' 'WARN' 'settings.xml could not be read'))
        }
    } else {
        $rows.Add((New-CheckRow 'Graphics profile' 'WARN' 'settings.xml not found (start the game once)'))
    }

    Write-Host ''
    Write-Host 'Install check' -ForegroundColor Cyan
    Write-Host ('  ' + ('-' * 78)) -ForegroundColor DarkGray
    $fail = 0
    $warnCount = 0
    foreach ($row in $rows) {
        $color = @{ OK = 'Green'; WARN = 'Yellow'; ERR = 'Red' }[$row.Level]
        if ($row.Level -eq 'ERR') { $fail++ }
        if ($row.Level -eq 'WARN') { $warnCount++ }
        Write-Host ('  [{0,-4}] {1,-26} {2}' -f $row.Level, $row.Name, $row.Detail) -ForegroundColor $color
    }
    Write-Host ''
    if ($fail) { Say ERR "$fail blocking problem(s), $warnCount warning(s)."; return $fail }
    if ($warnCount) { Say OK "No blocking problems; $warnCount warning(s)."; return 0 }
    Say OK 'Everything checks out.'
    0
}

function Show-Links {
    $file = Join-Path $PSScriptRoot 'links.json'
    if (-not (Test-Path -LiteralPath $file)) { Say ERR 'links.json is missing next to the manager.'; return }
    try { $items = @((Get-Content -LiteralPath $file -Raw | ConvertFrom-Json).Items) }
    catch { Say ERR ('links.json could not be read: ' + $_.Exception.Message); return }
    Write-Host ''
    Write-Host 'Mod pages - open these in a browser, download, then put the archives in mods\' -ForegroundColor Cyan
    Write-Host ('  ' + ('-' * 78)) -ForegroundColor DarkGray
    foreach ($item in $items) {
        Write-Host ''
        Write-Host ('  {0,-28} {1}' -f $item.Name, $item.Version) -ForegroundColor White
        Write-Host ('    ' + $item.Page) -ForegroundColor Gray
        if ($item.Note) { Write-Host ('    ' + $item.Note) -ForegroundColor DarkGray }
    }
    Write-Host ''
    Say INFO 'The manager never downloads mods itself; these are the authors'' own pages.'
}

# ============================ scan ============================
$FixQuarantine = { param($Paths) foreach ($p in @($Paths)) { Move-ToQuarantine $p } }
$FixMakeMods   = { Ensure-Dir (InGame 'mods'); Say OK 'Created the mods folder.' }
$FixReshade    = { Register-Reshade | Out-Null }
$FixLucia      = { param($Ini) if (Set-IniValue $Ini 'Lucia' 'Enabled' 'False') { Say OK 'GTA6Hud.ini: [Lucia] Enabled = False' } }
$FixTimeout    = {
    param($Ini)
    Backup-File $Ini
    $text = ''
    if (Test-Path -LiteralPath $Ini) { $text = [IO.File]::ReadAllText($Ini) }
    if ($text -match '(?im)^[ \t]*ScriptTimeoutThreshold[ \t]*=') {
        $text = [regex]::Replace($text, '(?im)^([ \t]*ScriptTimeoutThreshold[ \t]*=[ \t]*)\d+', '${1}30000')
        [IO.File]::WriteAllText($Ini, $text)
        Say OK 'ScriptHookVDotNet.ini: ScriptTimeoutThreshold=30000'
    } else {
        Say WARN 'ScriptHookVDotNet.ini has no ScriptTimeoutThreshold line - install SHVDNE first.'
    }
}
$FixArgs = {
    param($Ini)
    Backup-File $Ini
    $text = ''
    if (Test-Path -LiteralPath $Ini) { $text = [IO.File]::ReadAllText($Ini) }
    if ($text -notmatch '(?i)-nobattleye') {
        if ($text -and -not $text.EndsWith("`n")) { $text += "`r`n" }
        $text += '-nobattleye -noBE'
        [IO.File]::WriteAllText($Ini, $text)
    }
    Say OK 'args.txt now contains -nobattleye (Story Mode mods need BattlEye off).'
}
$FixSyncHud = {
    $setup = Get-Setup
    if (-not $setup.Nve) { Say WARN 'Only needed with NVE.'; return }
    foreach ($p in $script:HudPacks) {
        $from = Join-Path $script:Game "mods\update\x64\dlcpacks\$p"
        $to = Join-Path $setup.Dlc $p
        if (Test-Path -LiteralPath $from) {
            if (Test-Path -LiteralPath $to) { Move-ToQuarantine $to }
            Copy-Item -LiteralPath $from -Destination $to -Recurse -Force
            Say OK "Copied $p to onigiri\dlcpacks."
        }
    }
    Set-DlcItems -ListPath $setup.DlcList -Add $script:HudPacks | Out-Null
    Say OK "NVE's dlclist.xml lists the HUD packs."
}
$FixOnigiriList = {
    param($Change)
    Set-DlcItems -ListPath (Get-Setup).DlcList -Add $Change.Add -Remove $Change.Remove | Out-Null
    Say OK "Updated NVE's dlclist.xml (backup next to it)."
}
$FixRebuildRpf = {
    $setup = Get-Setup
    $old = $setup.ModsRpf + '.old'
    if (Test-Path -LiteralPath $old) { Move-ToQuarantine $old }
    Rename-Item -LiteralPath $setup.ModsRpf -NewName 'update.rpf.old'
    $nge = Get-Comp 'NGE'
    if ($nge) { $script:C.Remove('NGE'); Save-State }
    Say OK 'Renamed to mods\update\update.rpf.old.'
    Say STEP 'Now reinstall the HUD (menu 2) so update.rpf is built fresh, then NextGen Euphoria (menu 4).'
}

function Add-Finding {
    param(
        [string]$Level, [string]$Mod, [string]$Text,
        [scriptblock]$Fix, $FixArg, [string]$FixText, [switch]$Manual
    )
    $script:Findings.Add([pscustomobject]@{
        Level = $Level; Mod = $Mod; Text = $Text; Fix = $Fix; FixArg = $FixArg
        FixText = $FixText; Manual = [bool]$Manual; Num = 0
    })
}

function Invoke-Scan {
    $script:Findings.Clear()
    $setup = Get-Setup

    $exe = Get-Item -LiteralPath (InGame $script:ExeName)
    $mode = 'OpenRPF (packs: mods\update\x64\dlcpacks)'
    if ($setup.Nve) { $mode = 'NVE / onigiri (packs: onigiri\dlcpacks)' }
    Add-Finding INFO 'Game' ("$($script:ExeName) $($exe.VersionInfo.FileVersion) - loader: $mode")

    # ---- the crash: OpenIV.asi / leftover loaders / zero-byte plugins ----
    if (Has 'OpenIV.asi') {
        $size = (Get-Item -LiteralPath (InGame 'OpenIV.asi')).Length
        $detail = ''
        if ($size -eq 0) { $detail = ' It is 0 bytes, so it is a broken leftover, not a working plugin.' }
        Add-Finding ERR 'Crash' ("OpenIV.asi is in the game folder.$detail NVE stops the game at startup: 'OpenIV.asi is not supported in Enhanced. Please remove the file. The game will exit now.'") `
            $FixQuarantine (InGame 'OpenIV.asi') 'Quarantine OpenIV.asi (this is the startup crash)'
    }
    $zeroAsi = @(Get-ChildItem -LiteralPath $script:Game -Filter '*.asi' -File -ErrorAction SilentlyContinue |
                 Where-Object { $_.Length -eq 0 -and $_.Name -ne 'OpenIV.asi' })
    foreach ($z in $zeroAsi) {
        Add-Finding ERR 'Crash' "$($z.Name) is 0 bytes (a broken leftover). The ASI loader will try to load it." $FixQuarantine $z.FullName "Quarantine $($z.Name)"
    }
    if (Has 'dsound.dll') {
        Add-Finding WARN 'Crash' 'dsound.dll is an old OpenIV loader. xinput1_4.dll already loads .asi files; two loaders crash the game.' $FixQuarantine (InGame 'dsound.dll') 'Quarantine dsound.dll'
    }
    if (Has 'dinput8.dll') {
        Add-Finding WARN 'Crash' 'dinput8.dll here is the 2015 Legacy ASI loader. Enhanced does not need it (xinput1_4.dll does the job) and loading two loaders can crash the game.' $FixQuarantine (InGame 'dinput8.dll') 'Quarantine the Legacy dinput8.dll'
    }
    if ($setup.Nve -and (Has 'OpenRPF.asi')) {
        Add-Finding ERR 'Crash' 'OpenRPF.asi is next to NVE. NVE''s onigiri loader replaces it, and NVE warns about it at startup.' $FixQuarantine (InGame 'OpenRPF.asi') 'Quarantine OpenRPF.asi'
    }
    if (Has 'NativeTrainer.asi') {
        Add-Finding WARN 'Extra' 'NativeTrainer.asi is the Legacy cheat menu; the HUD guide says not to copy it, and it can clash with Menyoo on the same keys.' $FixQuarantine (InGame 'NativeTrainer.asi') 'Quarantine NativeTrainer.asi' -Manual
    }
    if (Has 'VStancer.asi') {
        Add-Finding WARN 'Extra' 'VStancer 0.4.0 is built for game 1.0.1013; on 1.0.1158 it can close the game as soon as you drive. Move it out until an update lists your version.'
    }
    if ((Has 'ReShade.asi') -or (Has 'ReShade.asi.off')) {
        if (Get-Comp 'RESHADE') {
            Add-Finding OK 'ReShade' 'Tracked: menu 3 turns it ON/OFF, and PLAY GTA ONLINE switches it off with the other mods.'
        } else {
            Add-Finding WARN 'ReShade' 'ReShade.asi is in the game folder but not tracked, so PLAY GTA ONLINE would leave it loaded.' $FixReshade $null 'Track ReShade so Online switches it off' -Manual
        }
    }
    if ((Has 'GTA5.exe') -and (Has $script:ExeName)) {
        Add-Finding INFO 'Extra' 'GTA5.exe is a copy made by LWE''s z_OpenIV_Enhanced_Compatibility.bat. Enhanced uses GTA5_Enhanced.exe; that same bat creates OpenIV.asi, which makes NVE exit at startup.'
    }

    # ---- Script Hook V ----
    foreach ($file in @('ScriptHookV.dll', 'xinput1_4.dll')) {
        if (-not (Has $file)) {
            Add-Finding ERR 'Script Hook V' "$file is missing (it is in the bin folder of the Script Hook V zip). Nothing loads without it."
        }
    }
    if (Has 'args.txt') {
        $argsText = [IO.File]::ReadAllText((InGame 'args.txt'))
        if ($argsText -notmatch '(?i)-nobattleye') {
            Add-Finding WARN 'Script Hook V' 'args.txt does not turn BattlEye off, so the game may refuse mods.' $FixArgs (InGame 'args.txt') 'Add -nobattleye to args.txt'
        }
    }
    $shvLog = InGame 'ScriptHookV.log'
    if (Test-Path -LiteralPath $shvLog) {
        $line = @(Get-Content -LiteralPath $shvLog | Where-Object { $_ -match '(?i)game version' }) | Select-Object -Last 1
        if ($line -match '(?i)unknown') {
            Add-Finding ERR 'Script Hook V' "ScriptHookV.log: $($line.Trim()) - wait for a Script Hook V update for this game patch."
        } elseif ($line) {
            Add-Finding OK 'Script Hook V' "ScriptHookV.log: $($line.Trim())"
        }
        if ((Test-Path -LiteralPath (InGame $script:ExeName)) -and
            ((Get-Item -LiteralPath (InGame $script:ExeName)).LastWriteTimeUtc -gt (Get-Item -LiteralPath $shvLog).LastWriteTimeUtc.AddMinutes(1))) {
            Add-Finding INFO 'Script Hook V' 'GTA5_Enhanced.exe is newer than the last ScriptHookV.log, so the game was updated. Launch Story Mode once and rescan; if the log says "unknown game version", wait for a Script Hook V update.'
        }
    }

    # ---- SHVDNE ----
    $needed = @('ScriptHookVDotNet.asi', 'ScriptHookVDotNet.ini', 'ScriptHookVDotNet2.dll', 'ScriptHookVDotNet3.dll', 'MinHook.x64.dll')
    $missing = @($needed | Where-Object { -not (Has $_) })
    if ($missing.Count) {
        Add-Finding ERR 'SHVDNE' ("Missing: " + ($missing -join ', ') + '. Get SHVDNE: https://github.com/Chiheb-Bacha/ScriptHookVDotNetEnhanced/releases/latest')
    } else {
        $vi = (Get-Item -LiteralPath (InGame 'ScriptHookVDotNet.asi')).VersionInfo
        if ("$($vi.ProductName) $($vi.FileDescription)" -notmatch '(?i)enhanced') {
            Add-Finding ERR 'SHVDNE' 'ScriptHookVDotNet.asi is the normal build, not SHVDNE. The normal one closes Enhanced about 20 seconds after loading.'
        } else { Add-Finding OK 'SHVDNE' "Enhanced build $($vi.ProductVersion)" }
    }
    foreach ($old in @('ScriptHookVDotNet-Loader.asi', 'ScriptHookVDotNet.dll')) {
        if (Has $old) { Add-Finding ERR 'SHVDNE' "$old is from the normal Script Hook V .NET and loads alongside SHVDNE." $FixQuarantine (InGame $old) "Quarantine $old" }
    }
    $ini = InGame 'ScriptHookVDotNet.ini'
    $threshold = 0
    if (Test-Path -LiteralPath $ini) {
        $m = Select-String -LiteralPath $ini -Pattern '^\s*ScriptTimeoutThreshold\s*=\s*(\d+)' | Select-Object -First 1
        if ($m) { $threshold = [int]$m.Matches[0].Groups[1].Value }
    }
    $dnLog = InGame 'ScriptHookVDotNet.log'
    $blocked = (Test-Path -LiteralPath $dnLog) -and (Select-String -LiteralPath $dnLog -Pattern 'Blocking script' -SimpleMatch -Quiet)
    if ($threshold -gt 0 -and $threshold -lt 30000 -and $blocked) {
        Add-Finding WARN 'SHVDNE' 'ScriptHookVDotNet.log shows "Blocking script!" and the timeout is only 5000 ms; the HUD needs 30000.' $FixTimeout $ini 'Set ScriptTimeoutThreshold=30000'
    } elseif ($threshold -gt 0 -and $threshold -lt 30000) {
        Add-Finding INFO 'SHVDNE' "ScriptTimeoutThreshold is $threshold ms; the HUD recommends 30000." $FixTimeout $ini 'Set ScriptTimeoutThreshold=30000' -Manual
    }

    # ---- ASI loader log ----
    $asiLog = InGame 'asiloader.log'
    if (Test-Path -LiteralPath $asiLog) {
        foreach ($line in @(Select-String -LiteralPath $asiLog -Pattern 'failed to load' | ForEach-Object { $_.Line.Trim() })) {
            Add-Finding WARN 'ASI loader' "asiloader.log: $line"
        }
    }

    # ---- loader mode ----
    if (-not $setup.Nve) {
        if (-not (Has 'OpenRPF.asi')) {
            Add-Finding ERR 'OpenRPF' 'OpenRPF.asi is missing, so the game ignores the mods folder (HUD packs, LWE, NextGen Euphoria). https://www.gta5-mods.com/tools/openrpf-openiv-asi-for-gta-v-enhanced'
        }
        if (-not (Has 'mods')) { Add-Finding WARN 'OpenRPF' 'No mods folder.' $FixMakeMods $null 'Create the mods folder' }
    } else {
        if (-not (Test-Path -LiteralPath $setup.DlcList)) {
            Add-Finding ERR 'NVE' 'onigiri\common\data\dlclist.xml is missing - copy NVE''s Main Package again.'
        }
        if (-not (Has 'onigiri.asi')) {
            Add-Finding ERR 'NVE' 'onigiri.asi is missing, so onigiri\dlcpacks is never read.'
        }
    }
    if ((Test-Path -LiteralPath $setup.ModsRpf) -and (Test-Path -LiteralPath $setup.GameRpf)) {
        $mods = Get-Item -LiteralPath $setup.ModsRpf
        $game = Get-Item -LiteralPath $setup.GameRpf
        if ($game.LastWriteTimeUtc -gt $mods.CreationTimeUtc.AddMinutes(5)) {
            Add-Finding WARN 'mods\update.rpf' ("The game's update.rpf changed ({0:d}) after the mods copy was made ({1:d}); a stale copy is a common loading crash." -f $game.LastWriteTime, $mods.CreationTime) $FixRebuildRpf $null 'Rename the stale copy to update.rpf.old' -Manual
        }
    }

    # ---- GTA VI HUD ----
    $hudCore = Has 'scripts\GTA6Hud.dll'
    $inMods = @($script:HudPacks | Where-Object { Test-Path -LiteralPath (Join-Path (Join-Path $script:Game 'mods\update\x64\dlcpacks') "$_\dlc.rpf") })
    $inOnigiri = @($script:HudPacks | Where-Object { Test-Path -LiteralPath (Join-Path $setup.Dlc "$_\dlc.rpf") })
    if ($hudCore) {
        $vlog = InGame 'scripts\ViExtras.log'
        $version = ''
        if (Test-Path -LiteralPath $vlog) { $version = ' - ' + (Get-Content -LiteralPath $vlog -TotalCount 1) }
        Add-Finding OK 'GTA VI HUD' "installed$version"
        foreach ($file in @('ViMinimap.asi', 'ViPreload.asi')) {
            if (-not (Has $file)) {
                Add-Finding ERR 'GTA VI HUD' "$file is missing next to GTA5_Enhanced.exe. ViPreload.asi is what stops the crash a few seconds after loading in; reinstall the HUD (menu 2)."
            }
        }
        $packsHere = $inOnigiri
        if (-not $setup.Nve) { $packsHere = $inMods }
        if ($packsHere.Count -lt 3) {
            $gone = @($script:HudPacks | Where-Object { $packsHere -notcontains $_ })
            Add-Finding ERR 'GTA VI HUD' ("Packs missing from " + (Get-RelPath $setup.Dlc) + ': ' + ($gone -join ', ') + '. Reinstall (menu 2).')
        }
        if ($setup.Nve) {
            $items = @(Get-DlcItems $setup.DlcList)
            $unlisted = @($script:HudPacks | Where-Object { $items -notcontains $_ })
            $stale = @($script:HudPacks | Where-Object {
                (Test-Path -LiteralPath (Join-Path (Join-Path $script:Game 'mods\update\x64\dlcpacks') $_)) -and
                -not (Test-PackSame (Join-Path $script:Game "mods\update\x64\dlcpacks\$_") (Join-Path $setup.Dlc $_))
            })
            if ($unlisted.Count -or $stale.Count) {
                $text = @()
                if ($unlisted.Count) { $text += 'not registered in NVE''s dlclist.xml: ' + ($unlisted -join ', ') }
                if ($stale.Count) { $text += 'an older copy sits in mods\update\x64\dlcpacks: ' + ($stale -join ', ') }
                Add-Finding ERR 'GTA VI HUD' ('NVE loads packs from onigiri, not mods. ' + ($text -join '; ') + '.') $FixSyncHud $null 'Copy the HUD packs to onigiri and register them'
            } else {
                Add-Finding OK 'GTA VI HUD' 'packs are in onigiri\dlcpacks and listed in NVE''s dlclist.xml'
            }
            if (-not (Has 'onigiri\platform\data\cdimages\scaleform_frontend.rpf')) {
                Add-Finding INFO 'GTA VI HUD' 'Optional with NVE: loading screens and the notification fix need the manual CodeWalker step 6 in INSTALL-ENHANCED.md.'
            }
        }
        foreach ($dup in @('MiniMap.asi', 'MiniMapHudPresent.asi', 'scripts\MiniMap.dll')) {
            if (Has $dup) { Add-Finding ERR 'GTA VI HUD' "$dup is the standalone minimap plugin; the HUD has its own (ViMinimap) and two copies fight." $FixQuarantine (InGame $dup) "Quarantine $dup" }
        }
        $hudIni = InGame 'scripts\GTA6Hud.ini'
        if ((Get-IniValue $hudIni 'Lucia' 'Enabled') -match '(?i)^true$' -and
            -not (Test-Path -LiteralPath (Join-Path $setup.Dlc 'luciaped'))) {
            Add-Finding INFO 'GTA VI HUD' 'Lucia is enabled but no luciaped pack is installed (you get "Lucia is not registered").' $FixLucia $hudIni 'Set [Lucia] Enabled = False'
        }
        Add-Finding INFO 'GTA VI HUD' 'Reminders: Screen Type = Windowed Borderless; game language English; keep F5/F6/F7 free of trainer keys.'
    } elseif ($inMods.Count -or $inOnigiri.Count) {
        Add-Finding WARN 'GTA VI HUD' 'HUD packs exist but scripts\GTA6Hud.dll is missing (partial install). Reinstall (menu 2).'
    } else {
        Add-Finding INFO 'GTA VI HUD' 'not installed'
    }

    # ---- Lively World Expansion ----
    $lweMods = @(Get-LwePacks (Join-Path $script:Game 'mods\update\x64\dlcpacks'))
    $lweOnigiri = @(Get-LwePacks (Join-Path $script:Game 'onigiri\dlcpacks'))
    $active = $lweMods
    if ($setup.Nve) { $active = $lweOnigiri }
    $inactive = $lweOnigiri
    if ($setup.Nve) { $inactive = $lweMods }
    $all = @($lweMods + $lweOnigiri)
    if (-not $all.Count) {
        Add-Finding INFO 'LWE' 'not installed'
    } else {
        foreach ($pack in @($all | Where-Object { -not $_.HasRpf })) {
            Add-Finding ERR 'LWE' "$($pack.Name) has no dlc.rpf (half-copied folder)." $FixQuarantine $pack.Path "Quarantine $($pack.Name)"
        }
        if ($inactive.Count) {
            $names = ($inactive | ForEach-Object Name) -join ', '
            if ($setup.Nve) {
                Add-Finding WARN 'LWE' "LWE packs in mods\update\x64\dlcpacks ($names) never load under NVE (that is the OpenRPF build)." $FixQuarantine @($inactive | ForEach-Object Path) 'Quarantine the unused LWE packs in mods'
            } else {
                Add-Finding INFO 'LWE' "Leftover LWE packs in onigiri\dlcpacks ($names) are not loaded without NVE."
            }
        }
        $good = @($active | Where-Object { $_.HasRpf })
        $densities = @($good | Where-Object { $_.Density -ne 'any' } | ForEach-Object Density | Select-Object -Unique)
        if ($densities.Count -gt 1) {
            Add-Finding ERR 'LWE' ("More than one density installed ($($densities -join ', ')). Keep one: install the density you want again and the manager quarantines the others.") $null $null '' -Manual
        } elseif ($densities.Count -eq 1) {
            $d = $densities[0]
            $missing = @()
            foreach ($area in @('city', 'desert', 'forest', 'mountains')) {
                if (-not @($good | Where-Object { $_.Name -eq "lwe$area$d" }).Count) { $missing += $area }
            }
            if (-not @($good | Where-Object { $_.Name -like 'lweprops*' }).Count) { $missing += 'props' }
            if ($missing.Count) { Add-Finding WARN 'LWE' "Density '$d' is incomplete, missing: $($missing -join ', '). Install the rest (menu 2 > LWE)." }
            else { Add-Finding OK 'LWE' "density '$d', all 5 packs present" }
        }
        if ($setup.Nve -and $good.Count) {
            $items = @(Get-DlcItems $setup.DlcList)
            $present = @($good | ForEach-Object Name)
            $toAdd = @($present | Where-Object { $items -notcontains $_ })
            $toDrop = @($items | Where-Object { $_ -like 'lwe*' -and $present -notcontains $_ })
            if ($toAdd.Count -or $toDrop.Count) {
                Add-Finding ERR 'LWE' ("NVE's dlclist.xml does not match the LWE packs (add: $($toAdd -join ', '); listed but missing: $($toDrop -join ', ')).") $FixOnigiriList ([pscustomobject]@{ Add = $toAdd; Remove = $toDrop }) 'Fix the LWE lines in NVE''s dlclist.xml'
            }
        }
        foreach ($conflict in @('forest_n', 'forest_s', 'vremastered')) {
            if (Test-Path -LiteralPath (Join-Path $setup.Dlc $conflict)) {
                Add-Finding WARN 'LWE' "$conflict (Forests of San Andreas / V Remastered) plus LWE = trees inside trees. Use one or the other."
            }
        }
    }

    # ---- NextGen Euphoria ----
    $nge = Get-Comp 'NGE'
    $ngeRel = 'onigiri\platform\data\tune\physicstasks.ymt'
    $ngeLive = InGame $ngeRel
    if ($setup.Nve) {
        if ($nge) {
            if (Test-Path -LiteralPath $ngeLive) { Add-Finding OK 'NextGen Euphoria' 'installed in onigiri\platform\data\tune (works alongside NVE).' }
            elseif (Test-Path -LiteralPath "$ngeLive.off") { Add-Finding INFO 'NextGen Euphoria' 'installed but switched OFF; menu 3 turns it on.' }
            else { Add-Finding WARN 'NextGen Euphoria' 'tracked, but onigiri\platform\data\tune\physicstasks.ymt is missing. Re-add (menu 2).' }
        } elseif (Test-Path -LiteralPath $ngeLive) {
            Add-Finding WARN 'NextGen Euphoria' 'physicstasks.ymt is in onigiri but not tracked; restart the manager to adopt it.'
        } else { Add-Finding INFO 'NextGen Euphoria' 'not installed' }
    } elseif (-not (Test-Path -LiteralPath $setup.ModsRpf)) {
        if ($nge) { Add-Finding WARN 'NextGen Euphoria' 'mods\update\update.rpf is gone, and physicstasks.ymt with it. Re-add (menu 2).' }
        else { Add-Finding INFO 'NextGen Euphoria' 'not installed' }
    } elseif ($nge -and $nge.RpfInternal) {
        if (Test-RpfEntry $setup.ModsRpf $nge.RpfInternal) { Add-Finding OK 'NextGen Euphoria' 'installed inside mods\update\update.rpf (OpenRPF).' }
        else { Add-Finding WARN 'NextGen Euphoria' 'recorded in mods\update\update.rpf, but physicstasks.ymt is missing from the archive. Re-add (menu 2).' }
    } elseif ($nge) {
        Add-Finding WARN 'NextGen Euphoria' 'state says it is installed, but no archive entry is recorded. Re-add (menu 2).'
    } else {
        Add-Finding INFO 'NextGen Euphoria' 'mods\update\update.rpf exists but NextGen Euphoria is not installed. Menu 2 installs it.'
    }

    # ---- standalone trainers / tools ----
    foreach ($pair in @(@('MENYOO', 'Menyoo.asi'), @('XTREME', 'XtremeTool.asi'))) {
        $comp = Get-Comp $pair[0]
        if ($comp) {
            $state = 'OFF'
            if (Test-PluginLive $comp) { $state = 'ON' }
            Add-Finding OK (Get-CompLabel $pair[0]) "tracked, $state"
        } elseif (Has $pair[1]) {
            Add-Finding WARN (Get-CompLabel $pair[0]) "$($pair[1]) is installed but not tracked; restart the manager to adopt it."
        } else {
            Add-Finding INFO (Get-CompLabel $pair[0]) 'not installed'
        }
    }

    # ---- leftovers ----
    $strayFiles = @('*.oiv', '*.url', 'z_OpenIV_Enhanced_Compatibility.bat', 'INSTALL-ENHANCED.md', 'QUICK-START.md')
    $strayDirs = @('Guides-Multi-Language', 'LWE Enhanced - High Density', 'LWE Enhanced - Medium Density', 'LWE Enhanced - Low Density')
    foreach ($place in @('', 'mods', 'mods\update', 'mods\update\x64', 'mods\update\x64\dlcpacks', 'scripts')) {
        $dir = $script:Game
        if ($place) { $dir = InGame $place }
        if (-not (Test-Path -LiteralPath $dir)) { continue }
        foreach ($pattern in $strayFiles) {
            foreach ($file in @(Get-ChildItem -LiteralPath $dir -Filter $pattern -File -ErrorAction SilentlyContinue)) {
                $rel = Get-RelPath $file.FullName
                $msg = "$rel does nothing there."
                if ($file.Name -ieq 'z_OpenIV_Enhanced_Compatibility.bat') {
                    $msg = 'That bat copies GTA5_Enhanced.exe to GTA5.exe and creates a 0-byte OpenIV.asi - exactly what made NVE exit at startup.'
                }
                Add-Finding WARN 'Leftovers' $msg $FixQuarantine $file.FullName "Quarantine $rel"
            }
        }
        foreach ($name in $strayDirs) {
            $path = Join-Path $dir $name
            if (Test-Path -LiteralPath $path -PathType Container) {
                Add-Finding WARN 'Leftovers' "Folder '$name' copied into the game. It does nothing." $FixQuarantine $path "Quarantine '$name'"
            }
        }
    }
    foreach ($place in @('', 'mods', 'mods\update', 'mods\update\x64', 'mods\update\x64\data', 'mods\update\x64\data\tune')) {
        $path = InGame 'physicstasks.ymt'
        if ($place) { $path = InGame "$place\physicstasks.ymt" }
        if (Test-Path -LiteralPath $path) {
            Add-Finding WARN 'NextGen Euphoria' "Loose physicstasks.ymt at '$place\' is not loaded; it must be inside update.rpf." $FixQuarantine $path 'Quarantine the loose physicstasks.ymt'
        }
    }
}

function Show-Findings {
    $num = 0
    foreach ($f in $script:Findings) {
        $tag = ''
        if ($f.Fix) { $num++; $f.Num = $num; $tag = " [fix #$num]" }
        Say $f.Level ('{0}: {1}{2}' -f $f.Mod, $f.Text, $tag)
    }
}

function Invoke-Fixes {
    param([switch]$All)
    $fixable = @($script:Findings | Where-Object { $_.Fix })
    if (-not $fixable.Count) { Say OK 'Nothing to fix automatically.'; return }
    Write-Host ''
    foreach ($f in $fixable) {
        $manual = ''
        if ($f.Manual) { $manual = '  (manual)' }
        Write-Host ('  #{0}  {1}{2}' -f $f.Num, $f.FixText, $manual)
    }
    if ($All) {
        $pick = @($fixable | Where-Object { -not $_.Manual })
    } else {
        $selection = Read-Host 'Fix which? (e.g. 1,3)  A = all safe ones  Enter = none'
        if ($selection -match '^\s*(a|all)\s*$') { $pick = @($fixable | Where-Object { -not $_.Manual }) }
        else {
            $nums = @($selection -split '[,\s]+' | Where-Object { $_ -match '^\d+$' } | ForEach-Object { [int]$_ })
            $pick = @($fixable | Where-Object { $nums -contains $_.Num })
        }
    }
    if (-not $pick.Count) { return }
    foreach ($f in $pick) {
        try { & $f.Fix $f.FixArg } catch { Say ERR "Fix #$($f.Num) failed: $($_.Exception.Message)" }
    }
    Say STEP 'Re-scanning...'
    Invoke-Scan
    $left = @($script:Findings | Where-Object { $_.Level -eq 'ERR' -or $_.Level -eq 'WARN' })
    if ($left.Count) { foreach ($f in $left) { Say $f.Level "$($f.Mod): $($f.Text)" } }
    else { Say OK 'No errors or warnings left.' }
}
# ============================ launch ============================
function Get-Leftovers {
    # Files the game will load even when the manager has no record of them.
    # .off copies are ignored: those are exactly what disabling does.
    $patterns = @('*.asi', '*.addon64', 'xinput1_4.dll', 'ScriptHookV.dll', 'args.txt', 'OpenRPF.asi',
                  'NVE.asi', 'onigiri.asi', 'dinput8.dll', 'dsound.dll', 'ReShade.asi',
                  'd3d11.dll', 'dxgi.dll', 'VStancer.asi')
    $names = New-Object System.Collections.Generic.List[string]
    foreach ($pattern in $patterns) {
        foreach ($item in @(Get-ChildItem -LiteralPath $script:Game -Filter $pattern -File -Force -ErrorAction SilentlyContinue)) {
            if ($item.Name -match '(?i)\.off$') { continue }
            if (-not $names.Contains($item.Name)) { $names.Add($item.Name) }
        }
    }
    @($names | Sort-Object)
}
function Apply-SavedState {
    foreach ($key in @(Get-ComponentsTable)) {
        $comp = Get-Comp $key
        if ($comp) { Set-CompEnabled $key ([bool]$comp.Enabled) }
    }
}
function Start-Game {
    foreach ($name in @('PlayGTAV.exe', $script:ExeName, 'GTAVLauncher.exe')) {
        $exe = InGame $name
        if (Test-Path -LiteralPath $exe) {
            Start-Process -FilePath $exe -WorkingDirectory $script:Game
            return
        }
    }
    Say ERR 'Could not find PlayGTAV.exe or GTA5_Enhanced.exe in the game folder.'
}

function Start-StoryMode {
    if (Test-GameRunning) { Say WARN 'GTA V is already running.'; return }
    Say STEP 'Turning your mods ON...'
    Apply-SavedState
    $left = @(Get-Leftovers)
    if ($left.Count) {
        Say WARN ('Still in the game folder (not managed here): ' + ($left -join ', '))
        Say INFO 'Any .asi left here can crash the game; check "Scan and fix".'
    }
    Say OK 'Starting GTA V (Story Mode).'
    Start-Game
}

function Start-OnlineMode {
    if (Test-GameRunning) { Say WARN 'GTA V is already running.'; return }
    Say STEP 'Turning every mod OFF (Online-safe)...'
    Set-AllEnabled $false -Transient
    $still = @(Get-StillEnabled)
    if ($still.Count) {
        Say ERR ('These are still enabled: ' + ($still -join ', '))
        Say INFO 'Check write access to dlclist.xml, then try again.'
        return
    }
    $left = @(Get-Leftovers)
    if ($left.Count) {
        Say WARN ('Mod files still in the game folder: ' + ($left -join ', '))
        if (-not (Ask-YesNo 'Launch anyway? BattlEye can refuse or ban you with mod files present.')) { return }
    }
    Say OK 'Game folder clean. Starting GTA V with BattlEye ON.'
    Say INFO 'Your selection is remembered; "PLAY STORY MODE" turns the same mods back on after Online.'
    Start-Game
}

function Start-StoryModeAll {
    if (Test-GameRunning) { Say WARN 'GTA V is already running.'; return }
    Say STEP 'Turning every installed mod ON...'
    Set-AllEnabled $true
    Start-StoryMode
}

function Save-Profile {
    $name = (Read-Host 'Profile name (e.g. Story, Online, Graphics only)').Trim()
    if (-not $name) { return }
    if ($name -match '[\\/:*?"<>|]') { Say ERR 'Use a simple name (no \\ / : * ? " < > |).'; return }
    $on = @(Get-ComponentsTable | Where-Object { $c = Get-Comp $_; $c -and [bool]$c.Enabled })
    $script:Profiles[$name] = $on
    Save-State
    Say OK "Profile '$name' saved ($($on.Count) mod(s) ON)."
}

function Show-Profiles {
    if ($script:Profiles.Count -eq 0) { Say INFO 'No profiles yet. Press S to save the current ON set.'; return }
    Write-Host ''
    foreach ($name in @($script:Profiles.Keys | Sort-Object)) {
        $keys = @($script:Profiles[$name])
        $labels = @($keys | ForEach-Object { Get-CompLabel $_ })
        Write-Host ("  $name  ($($keys.Count) ON)") -ForegroundColor Cyan
        if ($labels.Count) { Write-Host ('    ' + ($labels -join ', ')) -ForegroundColor DarkGray }
    }
    Write-Host ''
}

function Load-Profile {
    if ($script:Profiles.Count -eq 0) { Say WARN 'No profiles saved yet (menu 3 > S saves one).'; return }
    $names = @($script:Profiles.Keys | Sort-Object)
    $i = 0
    foreach ($name in $names) { $i++; Write-Host ('  {0}  {1,-24} {2} ON' -f $i, $name, @($script:Profiles[$name]).Count) }
    $answer = (Read-Host 'Profile number or name').Trim()
    if (-not $answer) { return }
    $name = $null
    $n = 0
    if ([int]::TryParse($answer, [ref]$n) -and $n -ge 1 -and $n -le $names.Count) { $name = $names[$n - 1] }
    elseif ($script:Profiles.ContainsKey($answer)) { $name = $answer }
    if (-not $name) { Say ERR "No profile '$answer'."; return }
    $wanted = @($script:Profiles[$name])
    foreach ($key in @(Get-ComponentsTable)) { Set-CompEnabled $key ($wanted -contains $key) }
    Say OK "Profile '$name' applied."
}

function Delete-Profile {
    if ($script:Profiles.Count -eq 0) { Say WARN 'No profiles saved yet.'; return }
    $name = (Read-Host 'Profile to delete').Trim()
    if (-not $script:Profiles.ContainsKey($name)) { Say ERR "No profile '$name'."; return }
    if (-not (Ask-YesNo "Delete profile '$name'? (this only forgets the saved set)")) { return }
    $script:Profiles.Remove($name)
    Save-State
    Say OK "Profile '$name' deleted."
}

# ============================ menus ============================
function Show-Header {
    $setup = Get-Setup
    $keys = @(Get-ComponentsTable)
    $on = 0
    foreach ($key in $keys) { if (Test-PluginLive (Get-Comp $key)) { $on++ } }
    Write-Host ''
    Write-Host '  GTA V ENHANCED' -ForegroundColor Yellow
    Write-Host '  MOD MANAGER  /  STORY MODE GRAPHICS STACK' -ForegroundColor Cyan
    Write-Host ('  ' + ('-' * 68)) -ForegroundColor DarkGray
    Write-Host "  Game    $script:Game$script:GameVersion" -ForegroundColor Gray
    if ($setup.Nve) { Write-Host '  Loader  NaturalVision / onigiri  (packs: onigiri\dlcpacks)' -ForegroundColor Gray }
    else { Write-Host '  Loader  OpenRPF  (packs: mods\update\x64\dlcpacks)' -ForegroundColor Gray }
    if ($keys.Count) {
        $color = 'Yellow'
        if ($on -eq 0) { $color = 'DarkGreen' } elseif ($on -eq $keys.Count) { $color = 'Green' }
        Write-Host "  Mods    $on/$($keys.Count) ON" -ForegroundColor $color
    } else {
        Write-Host '  Mods    none installed yet' -ForegroundColor DarkGray
    }
    Write-Host ''
}

function Show-InstallMenu {
    while ($true) {
        Show-Header
        $customCount = @($script:C.Keys | Where-Object { $_ -like 'X_*' }).Count
        $customMark = ''
        if ($customCount) { $customMark = "   ($customCount installed)" }
        Write-Host (' 1  Script Hook V (+ ASI loader)' + (Get-CompMark 'SHV'))
        Write-Host (' 2  ScriptHookVDotNet Enhanced (SHVDNE)' + (Get-CompMark 'SHVDNE'))
        Write-Host (' 3  NaturalVision Enhanced (NVE)' + (Get-CompMark 'NVE'))
        Write-Host (' 4  GTA VI-Inspired HUD (.oiv)' + (Get-CompMark 'HUD'))
        Write-Host (' 5  Lively World Expansion (.oiv packs, one density)' + (Get-CompMark 'LWE'))
        Write-Host (' 6  NextGen Euphoria (physicstasks.ymt)' + (Get-CompMark 'NGE'))
        Write-Host (' 7  Menyoo' + (Get-CompMark 'MENYOO'))
        Write-Host (' 8  XtremeTool' + (Get-CompMark 'XTREME'))
        Write-Host (' 9  Other mod from a folder/zip (tree.txt, .oiv packs)' + $customMark)
        Write-Host (' 10 ReShade (track, configure, toggle)' + (Get-CompMark 'RESHADE'))
        Write-Host ' 0  Back'
        $choice = (Read-Host 'Install what').Trim()
        try {
            switch ($choice) {
                '1' { Install-Shv }
                '2' { Install-Shvdne }
                '3' { Install-Nve }
                '4' { Install-Hud }
                '5' { Install-Lwe }
                '6' { Install-Nge }
                '7' { Install-Menyoo }
                '8' { Install-Xtreme }
                '9' { Install-CustomMod }
                '10' { Install-Reshade }
                '0' { return }
            }
        } catch { Say ERR $_.Exception.Message }
    }
}

function Show-ToggleMenu {
    while ($true) {
        Show-Header
        $keys = @(Get-ComponentsTable)
        if (-not $keys.Count) { Say WARN 'Nothing installed yet - use "Install mods".'; Read-Host 'Enter'; return }
        $i = 0
        foreach ($key in $keys) {
            $i++
            $comp = Get-Comp $key
            $state = 'OFF'
            if (Test-PluginLive $comp) { $state = 'ON ' }
            Write-Host ('  {0}  {1,-26} {2}' -f $i, (Get-CompLabel $key), $state)
        }
        Write-Host '  A  turn ALL off      O  turn ALL on      0  back'
        Write-Host '  S  save current ON set as profile    L  load a profile'
        Write-Host '  P  list profiles                     D  delete a profile'
        $answer = (Read-Host 'Number to toggle').Trim()
        if ($answer -eq '0') { return }
        if ($answer -match '^(?i)a$') { Set-AllEnabled $false; continue }
        if ($answer -match '^(?i)o$') { Set-AllEnabled $true; continue }
        if ($answer -match '^(?i)s$') { Save-Profile; continue }
        if ($answer -match '^(?i)l$') { Load-Profile; continue }
        if ($answer -match '^(?i)p$') { Show-Profiles; continue }
        if ($answer -match '^(?i)d$') { Delete-Profile; continue }
        $n = 0
        if ([int]::TryParse($answer, [ref]$n) -and $n -ge 1 -and $n -le $keys.Count) {
            [void](Switch-Comp $keys[$n - 1])
        }
    }
}

function Show-RemoveMenu {
    while ($true) {
        Show-Header
        $keys = @(Get-ComponentsTable)
        if (-not $keys.Count) { Say WARN 'Nothing installed yet.'; Read-Host 'Enter'; return }
        $i = 0
        foreach ($key in $keys) {
            $i++
            $state = 'OFF'
            if (Test-PluginLive (Get-Comp $key)) { $state = 'ON ' }
            Write-Host ('  {0}  {1,-26} {2}' -f $i, (Get-CompLabel $key), $state)
        }
        Write-Host '  0  back'
        $answer = (Read-Host 'Remove which').Trim()
        if ($answer -eq '0') { return }
        $n = 0
        if ([int]::TryParse($answer, [ref]$n) -and $n -ge 1 -and $n -le $keys.Count) {
            try { Remove-Comp $keys[$n - 1] } catch { Say ERR $_.Exception.Message }
            if ($keys.Count -le 1) { return }
        }
    }
}

function Show-LaunchMenu {
    while ($true) {
        Show-Header
        Write-Host ' 1  PLAY STORY MODE   (turns your saved ON mods on)'
        Write-Host ' 2  PLAY GTA ONLINE   (turns every mod off first, remembered for later)'
        Write-Host ' 3  PLAY STORY MODE   (turns ALL installed mods on first)'
        Write-Host ' 0  Back'
        switch ((Read-Host 'Choose').Trim()) {
            '1' { Start-StoryMode; return }
            '2' { Start-OnlineMode; return }
            '3' { Start-StoryModeAll; return }
            '0' { return }
        }
    }
}

# ============================ adopt existing installs ============================
# Mods that were copied by hand before this manager existed still get ON/OFF and uninstall.
function Import-Detected {
    if (-not (Get-Comp 'SHV') -and (Has 'ScriptHookV.dll')) {
        $files = @('ScriptHookV.dll', 'xinput1_4.dll', 'args.txt') | Where-Object { Has $_ }
        Save-Component 'SHV' @{
            Enabled = $true; Files = @('ScriptHookV.dll', 'xinput1_4.dll', 'args.txt'); AllFiles = @($files)
            Packs = @(); Dirs = @(); PacksDir = ''; DlcList = ''; ToggleLines = $false; Density = ''
            Installed = (Get-Date -Format 'yyyy-MM-dd HH:mm'); Note = 'Script Hook V (found on disk)'
        }
        Say INFO 'Script Hook V was already in the game folder - now tracked.'
    }
    if (-not (Get-Comp 'SHVDNE') -and (Has 'ScriptHookVDotNet.asi')) {
        $files = @('ScriptHookVDotNet.asi', 'ScriptHookVDotNet.ini', 'ScriptHookVDotNet2.dll', 'ScriptHookVDotNet3.dll', 'MinHook.x64.dll') |
                 Where-Object { Has $_ }
        Save-Component 'SHVDNE' @{
            Enabled = $true; Files = @('ScriptHookVDotNet.asi'); AllFiles = @($files)
            Packs = @(); Dirs = @(); PacksDir = ''; DlcList = ''; ToggleLines = $false; Density = ''
            Installed = (Get-Date -Format 'yyyy-MM-dd HH:mm'); Note = 'SHVDNE (found on disk)'
        }
        Say INFO 'ScriptHookVDotNet was already installed - now tracked.'
    }
    if (-not (Get-Comp 'NVE') -and (Has 'onigiri')) {
        $files = @('NVE.asi', 'onigiri.asi', 'NVE.bin', 'NVE.ini', 'onigiri.ini') | Where-Object { Has $_ }
        Save-Component 'NVE' @{
            Enabled = $true; Files = @('NVE.asi', 'onigiri.asi'); AllFiles = @($files); Packs = @()
            Dirs = @('onigiri'); PacksDir = ''; DlcList = ''; ToggleLines = $false; Density = ''
            Installed = (Get-Date -Format 'yyyy-MM-dd HH:mm'); Note = 'NaturalVision Enhanced (found on disk)'; Label = 'NaturalVision Enhanced'
        }
        Say INFO 'NaturalVision Enhanced was already installed - now tracked.'
    }
    if (-not (Get-Comp 'NGE') -and ((Has 'onigiri\platform\data\tune\physicstasks.ymt') -or (Has 'onigiri\platform\data\tune\physicstasks.ymt.off'))) {
        $rel = 'onigiri\platform\data\tune\physicstasks.ymt'
        $live = Has $rel
        Save-Component 'NGE' @{
            Enabled = $live; Files = @($rel); AllFiles = @($rel); Packs = @(); Dirs = @()
            PacksDir = ''; DlcList = ''; Rpf = ''; RpfInternal = ''; RpfSource = ''
            ToggleLines = $false; Density = ''
            Installed = (Get-Date -Format 'yyyy-MM-dd HH:mm'); Note = 'NextGen Euphoria (found on disk)'; Label = 'NextGen Euphoria'
        }
        Say INFO 'NextGen Euphoria was already in onigiri - now tracked.'
    }
    if (-not (Get-Comp 'MENYOO') -and (Has 'Menyoo.asi')) {
        Save-Component 'MENYOO' @{
            Enabled = $true; Files = @('Menyoo.asi'); AllFiles = @('Menyoo.asi'); Packs = @(); Dirs = @()
            PacksDir = ''; DlcList = ''; ToggleLines = $false; Density = ''
            Installed = (Get-Date -Format 'yyyy-MM-dd HH:mm'); Note = 'Menyoo (found on disk)'; Label = 'Menyoo'
        }
        Say INFO 'Menyoo was already installed - now tracked.'
    }
    if (-not (Get-Comp 'XTREME') -and (Has 'XtremeTool.asi')) {
        Save-Component 'XTREME' @{
            Enabled = $true; Files = @('XtremeTool.asi'); AllFiles = @('XtremeTool.asi'); Packs = @(); Dirs = @()
            PacksDir = ''; DlcList = ''; ToggleLines = $false; Density = ''
            Installed = (Get-Date -Format 'yyyy-MM-dd HH:mm'); Note = 'XtremeTool (found on disk)'; Label = 'XtremeTool'
        }
        Say INFO 'XtremeTool was already installed - now tracked.'
    }
    if (-not (Get-Comp 'RESHADE') -and ((Has 'ReShade.asi') -or (Has 'ReShade.asi.off'))) {
        $live = Has 'ReShade.asi'
        $version = ''
        if ($live) {
            $vi = (Get-Item -LiteralPath (InGame 'ReShade.asi')).VersionInfo
            if ($vi.FileVersion) { $version = " $($vi.FileVersion)" }
        }
        $files = @(@('ReShade.asi') + @(Get-ReshadeAddons))
        Save-Component 'RESHADE' @{
            Enabled = $live; Files = $files; AllFiles = $files
            Packs = @(); Dirs = @(); PacksDir = ''; DlcList = ''; ToggleLines = $false; Density = ''
            Installed = (Get-Date -Format 'yyyy-MM-dd HH:mm'); Note = "ReShade$version"; Label = 'ReShade'
        }
        Say INFO 'ReShade was already installed - now tracked (menu 3 toggles it).'
    }
    if (-not (Get-Comp 'HUD') -and (Has 'scripts\GTA6Hud.dll')) {
        $setup = Get-Setup
        $packs = @($script:HudPacks | Where-Object { Test-Path -LiteralPath (Join-Path $setup.Dlc "$_\dlc.rpf") })
        Save-Component 'HUD' @{
            Enabled = $true; Files = @('ViMinimap.asi', 'ViPreload.asi', 'scripts\GTA6Hud.dll', 'scripts\ViMinimap.dll')
            AllFiles = @('ViMinimap.asi', 'ViPreload.asi', 'scripts\GTA6Hud.dll', 'scripts\GTA6Hud.ini', 'scripts\ViMinimap.dll')
            Packs = $packs; Dirs = @(); PacksDir = (Get-RelPath $setup.Dlc); DlcList = (Get-RelPath $setup.DlcList)
            ToggleLines = [bool]$setup.DlcList; Density = ''
            Installed = (Get-Date -Format 'yyyy-MM-dd HH:mm'); Note = 'GTA VI HUD (found on disk)'
        }
        Say INFO 'The GTA VI HUD was already installed - now tracked.'
    }
    # Older records did not switch the HUD's dlclist lines with the HUD itself.
    $hudComp = Get-Comp 'HUD'
    if ($hudComp -and -not $hudComp.ToggleLines -and $hudComp.DlcList) {
        $hudComp.ToggleLines = $true
        Save-State
    }
    if (-not (Get-Comp 'LWE')) {
        $setup = Get-Setup
        $packs = @(Get-LwePacks $setup.Dlc | ForEach-Object Name)
        if ($packs.Count) {
            $tight = @(Get-LwePacks $setup.Dlc | Where-Object { $_.Density -ne 'any' } | ForEach-Object Density | Select-Object -Unique)
            $density = ''
            if ($tight.Count -eq 1) { $density = $tight[0] }
            Save-Component 'LWE' @{
                Enabled = $true; Files = @(); AllFiles = @(); Packs = $packs; Dirs = @()
                PacksDir = (Get-RelPath $setup.Dlc); DlcList = (Get-RelPath $setup.DlcList); ToggleLines = $true
                Density = $density; Installed = (Get-Date -Format 'yyyy-MM-dd HH:mm'); Note = 'LWE (found on disk)'
            }
            Say INFO 'Lively World Expansion was already installed - now tracked.'
        }
    }
}

# ============================ main ============================
if ($Links) { Show-Links; return }
try { $Host.UI.RawUI.WindowTitle = 'GTA V Enhanced Mod Manager' } catch { }
Load-State
$script:Game = Find-GamePath
try {
    $vi = (Get-Item -LiteralPath (InGame $script:ExeName)).VersionInfo
    if ($vi.FileVersion) { $script:GameVersion = " ($($vi.FileVersion))" }
} catch { }
Ensure-WriteAccess $script:Game
$script:Store = Get-StoreDir $script:Game
Save-State
Say INFO "Game folder: $script:Game"
Say INFO "Mod store:   $script:Store"
Import-Detected

if ($FixLook) { Repair-NveLook; return }
if ($ApplyGraphics) { Apply-QualitySettings | Out-Null; return }
if ($Verify) { $problems = Test-Install; if ($problems -gt 0) { exit 1 }; return }
if ($PrepareOnline) {
    Set-AllEnabled $false -Transient
    Show-Status
    $still = @(Get-StillEnabled)
    if ($still.Count) {
        Say WARN ('These mods are still enabled: ' + ($still -join ', '))
        Say INFO 'Check write access to dlclist.xml, then try again.'
        exit 1
    }
    $left = @(Get-Leftovers)
    if ($left.Count) {
        Say WARN 'GTA Online was not started: these mod files are still active in the game folder:'
        foreach ($name in $left) { Write-Host "    $name" -ForegroundColor Yellow }
        Say INFO 'Move them out (or use "Scan and fix"), then try again.'
        exit 1
    }
    Say OK 'No active mod files left. The game folder is clean for GTA Online.'
    Say INFO 'Your selection is remembered; PLAY STORY MODE turns the same mods back on.'
    exit 0
}
if ($Clean) {
    Set-AllEnabled $false -Transient
    Show-Status
    Say INFO 'Run this again with -Restore (or PLAY STORY MODE) to bring the same mods back.'
    return
}
if ($Restore) { Apply-SavedState; Show-Status; return }
if ($Toggle) { if (Switch-Comp $Toggle) { exit 0 }; exit 1 }
if ($Status) { Show-Status; return }
if ($ScanOnly) { Invoke-Scan; Show-Findings; return }
if ($Fix) { Invoke-Scan; Show-Findings; Invoke-Fixes -All; return }
if ($Install) {
    switch ($Install) {
        'shv'    { Install-Shv }
        'shvdne' { Install-Shvdne }
        'menyoo' { Install-Menyoo }
        'xtreme' { Install-Xtreme }
        'nve'    { Install-Nve }
        'hud'    { Install-Hud }
        'lwe'    { Install-Lwe }
        'nge'     { Install-Nge }
        'reshade' { Install-Reshade }
        'custom'  { Install-CustomMod }
        'all'     { Install-Everything }
    }
    return
}

while ($true) {
    Show-Header
    Write-Host ' 1  Scan and fix (startup crashes, wrong installs, leftovers)'
    Write-Host ' 2  Install mods'
    Write-Host ' 3  Turn mods ON / OFF'
    Write-Host ' 4  Uninstall / delete mods'
    Write-Host ' 5  Launch (Story Mode / GTA Online)'
    Write-Host ' 6  Open game folder'
    Write-Host ' R  Re-scan the game folder (adopt mods copied by hand)'
    Write-Host ' Q  Quit'
    $choice = (Read-Host 'Choose').Trim().ToUpper()
    try {
        switch ($choice) {
            '1' { Invoke-Scan; Show-Findings; Invoke-Fixes }
            '2' { Show-InstallMenu }
            '3' { Show-ToggleMenu }
            '4' { Show-RemoveMenu }
            '5' { Show-LaunchMenu }
            '6' { Start-Process explorer.exe $script:Game }
            'R' {
                $before = @(Get-ComponentsTable).Count
                Import-Detected
                $after = @(Get-ComponentsTable).Count
                if ($after -eq $before) { Say INFO 'No new mods found.' }
                else { Say OK "Adopted $($after - $before) mod(s)." }
                Read-Host 'Enter'
            }
            'Q' { return }
        }
    } catch { Say ERR $_.Exception.Message }
}
