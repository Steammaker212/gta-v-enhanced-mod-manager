#Requires -Version 5.1
<#
  GTAV-Enhanced-Gui.ps1 - the window over GTAV-Enhanced-ModManager.ps1.

  One source of truth: the window reads the manager's state.json and runs the
  manager for every action. It never copies or deletes mod files itself.

    Overview       every tracked mod, its real ON/OFF state, and a page shortcut
    Install mods   one mod, any archive/folder, LWE density, full setup, verify
    Downloads      the authors' official pages (links.json)
    Graphics       apply the tested quality profile or repair NVE's ReShade look

  The launcher starts this script in its own hidden PowerShell, so the console
  the user launched it from is never hidden or closed.

  -Screenshot <path> renders the finished window to a PNG and exits. It is used
  to keep docs/screenshot.png current, not by normal launches.
#>
[CmdletBinding()]
param(
    [string]$GamePath,
    [string]$Screenshot,
    [ValidateSet('Overview', 'Install', 'Downloads', 'Graphics')]
    [string]$ScreenshotPage = 'Overview'
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[Windows.Forms.Application]::EnableVisualStyles()

# A dark title bar finishes the window on Windows 10/11. Failure is harmless:
# the window simply keeps the normal title bar.
if (-not ('Native.Dwm' -as [type])) {
    try {
        Add-Type -Namespace 'Native' -Name 'Dwm' -MemberDefinition '[DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int attrValue, int attrSize);' -ErrorAction Stop
    } catch { }
}

$Title     = 'GTA V Enhanced Mod Manager'
$Manager   = Join-Path $PSScriptRoot 'GTAV-Enhanced-ModManager.ps1'
$StateFile = Join-Path $env:LOCALAPPDATA 'GTAVEnhancedModManager\state.json'
$ModsDir   = Join-Path $PSScriptRoot 'mods'
$Densities = @('high', 'medium', 'low')

$script:Game     = $GamePath
$script:State    = $null
$script:Busy     = $false
$script:Proc     = $null
$script:OutTask  = $null
$script:ErrTask  = $null
$script:JobStart = $null
$script:OnDone   = $null
$script:LogBox   = $null
$script:JobControls = @()
$script:GameVersion = ''

# ---------------------------------------------------------------- theme
function C([string]$Hex) { [Drawing.ColorTranslator]::FromHtml($Hex) }

$script:Pal = @{
    Bg          = C '#0E1014'
    Surface     = C '#161A22'
    Surface2    = C '#1D2330'
    Surface3    = C '#232936'
    Border      = C '#2A3140'
    Text        = C '#ECEFF4'
    Muted       = C '#98A2B3'
    Dim         = C '#6E7889'
    Accent      = C '#F0B429'
    AccentHover = C '#FFC94D'
    Good        = C '#3DDC84'
    Warn        = C '#F5B942'
    Bad         = C '#FF6B6B'
    Ghost       = C '#232936'
    GhostHover  = C '#2E3546'
}

$script:FH1       = New-Object Drawing.Font('Segoe UI', 21, [Drawing.FontStyle]::Bold)
$script:FH2       = New-Object Drawing.Font('Segoe UI', 13, [Drawing.FontStyle]::Bold)
$script:FH3       = New-Object Drawing.Font('Segoe UI', 10, [Drawing.FontStyle]::Bold)
$script:FBold     = New-Object Drawing.Font('Segoe UI', 9.75, [Drawing.FontStyle]::Bold)
$script:FBoldSmall= New-Object Drawing.Font('Segoe UI', 8.75, [Drawing.FontStyle]::Bold)
$script:FUi       = New-Object Drawing.Font('Segoe UI', 9.5)
$script:FSmall    = New-Object Drawing.Font('Segoe UI', 8.5)
$script:FNum      = New-Object Drawing.Font('Segoe UI', 19, [Drawing.FontStyle]::Bold)
$script:FMono     = New-Object Drawing.Font('Consolas', 8.5)
$script:FDot      = New-Object Drawing.Font('Segoe UI', 13, [Drawing.FontStyle]::Bold)
$script:Tip       = New-Object Windows.Forms.ToolTip

# ---------------------------------------------------------------- link catalog
$script:Links = @()
$linksFile = Join-Path $PSScriptRoot 'links.json'
if (Test-Path -LiteralPath $linksFile) {
    try { $script:Links = @((Get-Content -LiteralPath $linksFile -Raw | ConvertFrom-Json).Items) } catch { }
}
function Get-Page([string]$Key) {
    $hit = @($script:Links | Where-Object { $_.Key -eq $Key } | Select-Object -First 1)
    if ($hit.Count) { return [string]$hit[0].Page }
    ''
}

# ---------------------------------------------------------------- catalog
# One catalog for the overview and the install picker, so the two can never
# drift apart or list the mods in a different order.
$script:Catalog = @(
    @{ Key = 'SHV';     Install = 'shv';     Name = 'Script Hook V';              Detail = 'ScriptHookV.dll + xinput1_4.dll' },
    @{ Key = 'SHVDNE';  Install = 'shvdne';  Name = 'ScriptHookVDotNet Enhanced';  Detail = 'the Enhanced .NET script host' },
    @{ Key = 'MENYOO';  Install = 'menyoo';  Name = 'Menyoo';                      Detail = 'F8 menu + menyooStuff' },
    @{ Key = 'XTREME';  Install = 'xtreme';  Name = 'XtremeTool';                  Detail = 'crowd, heap and stream limits' },
    @{ Key = 'NVE';     Install = 'nve';     Name = 'NaturalVision Enhanced';      Detail = 'onigiri loader + NVE look' },
    @{ Key = 'HUD';     Install = 'hud';     Name = 'GTA VI-Inspired HUD';         Detail = 'HUD, 3D minimap, character wheel' },
    @{ Key = 'LWE';     Install = 'lwe';     Name = 'Lively World Expansion';      Detail = 'world density packs' },
    @{ Key = 'NGE';     Install = 'nge';     Name = 'NextGen Euphoria';            Detail = 'physics overhaul' },
    @{ Key = 'RESHADE'; Install = 'reshade'; Name = 'ReShade';                      Detail = 'NVE preset + RenoDX add-on'; InstallName = 'ReShade (track the installed copy)' }
)
$script:Installable = @($script:Catalog | ForEach-Object {
    $label = $_.Name
    if ($_.InstallName) { $label = $_.InstallName }
    @{ Key = $_.Install; Name = $label }
})

# ---------------------------------------------------------------- small helpers
function Ensure-Dir([string]$Path) {
    if ($Path -and -not (Test-Path -LiteralPath $Path)) { New-Item -ItemType Directory -Path $Path -Force | Out-Null }
}
function Msg([string]$Text) {
    [void][Windows.Forms.MessageBox]::Show($Text, $Title)
}
function Ask([string]$Text) {
    [Windows.Forms.MessageBox]::Show($Text, $Title, 'YesNo', 'Question') -eq 'Yes'
}
function Test-GameRunning {
    [bool](Get-Process -Name 'GTA5_Enhanced', 'GTA5_Enhanced_BE', 'PlayGTAV' -ErrorAction SilentlyContinue)
}
function Test-WriteAccess([string]$Dir) {
    try {
        $probe = Join-Path $Dir ('.gui_probe_' + [guid]::NewGuid().ToString('N') + '.tmp')
        [IO.File]::WriteAllText($probe, 'x')
        Remove-Item -LiteralPath $probe -Force
        $true
    } catch { $false }
}
function Format-Size([int64]$Bytes) {
    if ($Bytes -le 0) { return '' }
    if ($Bytes -ge 1GB) { return ('{0:N2} GB' -f ($Bytes / 1GB)) }
    ('{0:N0} MB' -f ($Bytes / 1MB))
}
function New-Text([string]$Text, [int]$X, [int]$Y, [int]$W, [int]$H, $Font, $Fore, [string]$Anchor = 'Top,Left') {
    $label = New-Object Windows.Forms.Label
    $label.Text = $Text
    $label.Location = New-Object Drawing.Point($X, $Y)
    $label.Size = New-Object Drawing.Size($W, $H)
    if ($Font) { $label.Font = $Font }
    if ($Fore) { $label.ForeColor = $Fore }
    $label.BackColor = [Drawing.Color]::Transparent
    $label.AutoSize = $false
    if ($Anchor) { $label.Anchor = $Anchor }
    $label
}
function New-Dot([int]$X, [int]$Y, $Fore) {
    $dot = New-Object Windows.Forms.Panel
    $dot.Location = New-Object Drawing.Point($X, $Y)
    $dot.Size = New-Object Drawing.Size(12, 12)
    $dot.BackColor = [Drawing.Color]::Transparent
    $dot.ForeColor = $Fore
    $dot.Add_Paint({
        param($sender, $e)
        $e.Graphics.SmoothingMode = [Drawing.Drawing2D.SmoothingMode]::AntiAlias
        $brush = New-Object Drawing.SolidBrush($sender.ForeColor)
        $e.Graphics.FillEllipse($brush, 0, 0, 10, 10)
        $brush.Dispose()
    })
    $dot
}

function New-Button([string]$Text, [int]$Width, [int]$Height, [string]$Kind = 'ghost') {
    $button = New-Object Windows.Forms.Button
    $button.Text = $Text
    $button.Size = New-Object Drawing.Size($Width, $Height)
    $button.FlatStyle = 'Flat'
    $button.FlatAppearance.BorderSize = 0
    $button.TextAlign = 'MiddleCenter'
    $button.Font = $script:FBoldSmall
    $button.Cursor = [Windows.Forms.Cursors]::Hand
    $button.UseVisualStyleBackColor = $false
    $hover = $script:Pal.GhostHover
    switch ($Kind) {
        'primary' {
            $button.BackColor = $script:Pal.Accent
            $button.ForeColor = [Drawing.Color]::FromArgb(20, 22, 26)
            $hover = $script:Pal.AccentHover
        }
        'success' {
            $button.BackColor = $script:Pal.Good
            $button.ForeColor = [Drawing.Color]::FromArgb(8, 20, 13)
            $hover = [Drawing.Color]::FromArgb(78, 222, 150)
        }
        'danger' {
            $button.BackColor = $script:Pal.Bad
            $button.ForeColor = [Drawing.Color]::White
            $hover = [Drawing.Color]::FromArgb(255, 132, 132)
        }
        default {
            $button.BackColor = $script:Pal.Ghost
            $button.ForeColor = $script:Pal.Text
            $hover = $script:Pal.GhostHover
        }
    }
    $button.FlatAppearance.MouseOverBackColor = $hover
    $button.FlatAppearance.MouseDownBackColor = $hover
    $button
}

# A dark replacement for ComboBox: the native control ignores BackColor with
# visual styles, which leaves a white box in the middle of the window.
function New-Picker([int]$X, [int]$Y, [int]$Width, [int]$Height, [string[]]$Items) {
    $list = New-Object Windows.Forms.ListBox
    $list.Location = New-Object Drawing.Point($X, $Y)
    $list.Size = New-Object Drawing.Size($Width, $Height)
    $list.BorderStyle = 'None'
    $list.BackColor = $script:Pal.Surface3
    $list.ForeColor = $script:Pal.Text
    $list.Font = $script:FUi
    $list.ItemHeight = 19
    $list.IntegralHeight = $false
    $list.DrawMode = 'OwnerDrawFixed'
    foreach ($item in @($Items)) { [void]$list.Items.Add($item) }
    $list.Add_DrawItem({
        param($sender, $e)
        if ($e.Index -lt 0) { return }
        $isSelected = (($e.State -band [Windows.Forms.DrawItemState]::Selected) -eq [Windows.Forms.DrawItemState]::Selected)
        $back = $script:Pal.Surface3
        $fore = $script:Pal.Text
        if ($isSelected) { $back = $script:Pal.Surface2; $fore = $script:Pal.Accent }
        $brush = New-Object Drawing.SolidBrush($back)
        $e.Graphics.FillRectangle($brush, $e.Bounds)
        $brush.Dispose()
        $textBrush = New-Object Drawing.SolidBrush($fore)
        $e.Graphics.DrawString([string]$sender.Items[$e.Index], $sender.Font, $textBrush, [single]($e.Bounds.X + 8), [single]($e.Bounds.Y + 2))
        $textBrush.Dispose()
    })
    $list.SelectedIndex = 0
    $list
}

function Read-State {
    $script:State = $null
    if (Test-Path -LiteralPath $StateFile) {
        for ($i = 0; $i -lt 5; $i++) {
            try {
                $script:State = (Get-Content -LiteralPath $StateFile -Raw -ErrorAction Stop) | ConvertFrom-Json
                break
            } catch { Start-Sleep -Milliseconds 150 }
        }
    }
    if (-not $script:Game) {
        if ($script:State -and $script:State.GamePath) {
            $script:Game = [string]$script:State.GamePath
        } else {
            $cfg = Join-Path $PSScriptRoot 'GTAV-Enhanced-ModManager.json'
            if (Test-Path -LiteralPath $cfg) {
                try { $script:Game = [string](Get-Content -LiteralPath $cfg -Raw | ConvertFrom-Json).GamePath } catch { }
            }
        }
    }
    if (-not $script:Game) {
        $script:Game = 'C:\Program Files (x86)\Steam\steamapps\common\Grand Theft Auto V Enhanced'
    }
    $script:Game = ([string]$script:Game).TrimEnd('\')
}

function Get-Comp([string]$Key) {
    if (-not $script:State -or -not $script:State.Components) { return $null }
    $prop = $script:State.Components.PSObject.Properties[$Key]
    if ($prop) { return $prop.Value }
    $null
}

function Test-Live($Comp) {
    # Keep this identical to the manager's Test-PluginLive. A pack folder is not
    # "ON": HUD and LWE load only while their lines are in dlclist.xml, and
    # Online removes those lines while leaving the big packs on disk.
    if (-not $Comp -or -not $Comp.Enabled) { return $false }
    if (@($Comp.Files) -contains 'ReShade.asi') {
        return (Test-Path -LiteralPath (Join-Path $script:Game 'ReShade.asi'))
    }
    foreach ($rel in @($Comp.Files)) {
        if ($rel -and (Test-Path -LiteralPath (Join-Path $script:Game $rel))) { return $true }
    }
    if ($Comp.RpfInternal -or ($Comp.Rpf -and @($Comp.Packs).Count)) { return [bool]$Comp.Enabled }
    if (@($Comp.Files).Count -eq 0 -and @($Comp.Packs).Count -and $Comp.DlcList) {
        $list = Join-Path $script:Game $Comp.DlcList
        if (-not (Test-Path -LiteralPath $list)) { return $false }
        $xml = Get-Content -LiteralPath $list -Raw -ErrorAction SilentlyContinue
        if (-not $xml) { return $false }
        foreach ($pack in @($Comp.Packs)) {
            if ($xml -match ('(?i)/' + [regex]::Escape($pack) + '/')) { return $true }
        }
        return $false
    }
    $false
}

function Get-LweDensity {
    $lwe = Get-Comp 'LWE'
    if ($lwe -and $lwe.Density) { return ([string]$lwe.Density).ToLower() }
    if ($lwe -and $lwe.Note -and ([string]$lwe.Note -match '(?i)(high|medium|low)')) { return $Matches[1].ToLower() }
    ''
}
function Get-LweRoot {
    if (-not (Test-Path -LiteralPath $ModsDir)) { return $null }
    $root = @(Get-ChildItem -LiteralPath $ModsDir -Directory -Filter 'LWE*' -ErrorAction SilentlyContinue |
              Sort-Object LastWriteTime -Descending | Select-Object -First 1)
    if ($root.Count) { return $root[0].FullName }
    $null
}
function Get-LweZip {
    if (-not (Test-Path -LiteralPath $ModsDir)) { return $null }
    $zip = @(Get-ChildItem -LiteralPath $ModsDir -File -Filter 'LWE*.zip' -ErrorAction SilentlyContinue |
             Sort-Object LastWriteTime -Descending | Select-Object -First 1)
    if ($zip.Count) { return $zip[0].FullName }
    $null
}
function Find-LweSource {
    $root = Get-LweRoot
    if ($root) {
        if (@(Get-ChildItem -LiteralPath $root -Directory -ErrorAction SilentlyContinue |
               Where-Object { $_.Name -match '(?i)(high|medium|low)' }).Count) { return $true }
        if (@(Get-ChildItem -LiteralPath $root -Filter '*.oiv' -File -ErrorAction SilentlyContinue).Count) { return $true }
    }
    [bool](Get-LweZip)
}
function Get-LweSizes {
    $map = @{}
    $root = Get-LweRoot
    if (-not $root) { return $map }
    foreach ($name in $Densities) {
        $dir = @(Get-ChildItem -LiteralPath $root -Directory -ErrorAction SilentlyContinue |
                 Where-Object { $_.Name -match ('(?i)' + $name) } | Select-Object -First 1)
        if (-not $dir.Count) { continue }
        $sum = @(Get-ChildItem -LiteralPath $dir[0].FullName -Filter '*.oiv' -File -ErrorAction SilentlyContinue |
                 Measure-Object -Property Length -Sum).Sum
        if ($sum) { $map[$name] = [int64]$sum }
    }
    $map
}

function Append-Log([string]$Text) {
    if (-not $script:LogBox -or -not $Text) { return }
    $script:LogBox.AppendText(('[{0:HH:mm:ss}] {1}' -f (Get-Date), $Text) + "`r`n")
    $script:LogBox.SelectionStart = $script:LogBox.TextLength
    $script:LogBox.ScrollToCaret()
}
function Append-Raw([string]$Text) {
    if (-not $script:LogBox -or -not $Text) { return }
    $script:LogBox.AppendText($Text.TrimEnd() + "`r`n")
    $script:LogBox.SelectionStart = $script:LogBox.TextLength
    $script:LogBox.ScrollToCaret()
}

function Open-Url([string]$Url) {
    if (-not $Url) { Msg 'No page is recorded for this mod.'; return }
    try { Start-Process $Url } catch { Msg ("Could not open the page:`r`n`r`n" + $Url) }
}
function Open-Doc([string]$Name) {
    $path = Join-Path $PSScriptRoot $Name
    if (-not (Test-Path -LiteralPath $path)) { Msg "$Name was not found next to the launcher."; return }
    try { Start-Process -FilePath $path } catch { try { Start-Process -FilePath 'notepad.exe' -ArgumentList "`"$path`"" } catch { } }
}
function Start-Game {
    foreach ($name in @('PlayGTAV.exe', 'GTA5_Enhanced.exe', 'GTAVLauncher.exe')) {
        $exe = Join-Path $script:Game $name
        if (Test-Path -LiteralPath $exe) {
            try {
                Start-Process -FilePath $exe -WorkingDirectory $script:Game
                Append-Log "Launched $name."
            } catch {
                Msg ("Could not launch ${name}:`r`n`r`n" + $_.Exception.Message)
            }
            return
        }
    }
    Msg 'Could not find PlayGTAV.exe or GTA5_Enhanced.exe in the game folder.'
}

function New-StatTile([string]$Caption, [bool]$Last = $false) {
    $panel = New-Object Windows.Forms.Panel
    $panel.Dock = 'Fill'
    $panel.BackColor = $script:Pal.Surface
    $margin = 10
    if ($Last) { $margin = 0 }
    $panel.Margin = New-Object Windows.Forms.Padding(0, 0, $margin, 0)
    $value = New-Text '-' 16 8 200 32 $script:FNum $script:Pal.Accent
    $captionLabel = New-Text $Caption 17 44 220 16 $script:FSmall $script:Pal.Muted
    $panel.Controls.AddRange(@($value, $captionLabel))
    [pscustomobject]@{ Panel = $panel; Value = $value }
}

function New-Card([int]$Height) {
    $card = New-Object Windows.Forms.Panel
    $card.Height = $Height
    $card.Width = 760
    $card.BackColor = $script:Pal.Surface
    $card.Margin = New-Object Windows.Forms.Padding(0, 0, 0, 12)
    $card
}

function New-Section([string]$SectionTitle, [string]$Subtitle) {
    $panel = New-Object Windows.Forms.Panel
    $panel.Dock = 'Fill'
    $panel.Margin = New-Object Windows.Forms.Padding(0)
    $panel.BackColor = $script:Pal.Bg
    $panel.Visible = $false

    $sectionBody = New-Object Windows.Forms.Panel
    $sectionBody.Dock = 'Fill'
    $sectionBody.Margin = New-Object Windows.Forms.Padding(0)
    $sectionBody.BackColor = $script:Pal.Bg
    $panel.Controls.Add($sectionBody)

    $head = New-Object Windows.Forms.Panel
    $head.Dock = 'Top'
    $head.Height = 58
    $head.Margin = New-Object Windows.Forms.Padding(0)
    $head.BackColor = $script:Pal.Bg
    $head.Controls.AddRange(@(
        (New-Text $SectionTitle 0 0 780 28 $script:FH2 $script:Pal.Text 'Top,Left'),
        (New-Text $Subtitle 0 30 800 18 $script:FSmall $script:Pal.Muted 'Top,Left')
    ))
    $panel.Controls.Add($head)
    [pscustomobject]@{ Panel = $panel; Body = $sectionBody }
}

# ---------------------------------------------------------------- window
$form = New-Object Windows.Forms.Form
$form.Text = $Title
$form.ClientSize = New-Object Drawing.Size(1120, 860)
$form.MinimumSize = New-Object Drawing.Size(1060, 740)
$form.StartPosition = 'CenterScreen'
$form.BackColor = $script:Pal.Bg
$form.ForeColor = $script:Pal.Text
$form.Font = $script:FUi
$form.MaximizeBox = $true

$root = New-Object Windows.Forms.TableLayoutPanel
$root.Dock = 'Fill'
$root.ColumnCount = 1
$root.RowCount = 4
$root.BackColor = $script:Pal.Bg
$root.Margin = New-Object Windows.Forms.Padding(0)
foreach ($height in @(104, 0, 138, 34)) {
    $style = New-Object Windows.Forms.RowStyle
    if ($height -eq 0) { $style.SizeType = 'Percent'; $style.Height = 100 }
    else { $style.SizeType = 'Absolute'; $style.Height = $height }
    [void]$root.RowStyles.Add($style)
}
$form.Controls.Add($root)

# ---- header
$header = New-Object Windows.Forms.Panel
$header.Dock = 'Fill'
$header.Margin = New-Object Windows.Forms.Padding(0)
$header.BackColor = $script:Pal.Bg
$header.Add_Paint({
    param($sender, $e)
    $rect = New-Object Drawing.Rectangle(0, 0, $sender.Width, $sender.Height)
    $brush = New-Object Drawing.Drawing2D.LinearGradientBrush($rect, (C '#1C2333'), (C '#101319'), 0)
    $e.Graphics.FillRectangle($brush, $rect)
    $brush.Dispose()
    $pen = New-Object Drawing.Pen($script:Pal.Accent, 2)
    $e.Graphics.DrawLine($pen, 0, $sender.Height - 1, $sender.Width, $sender.Height - 1)
    $pen.Dispose()
})

$lblTitle = New-Text 'GTA V Enhanced' 28 14 520 40 $script:FH1 $script:Pal.Text
$lblSub = New-Text 'MOD MANAGER   /   STORY MODE GRAPHICS STACK' 30 54 520 18 $script:FBoldSmall $script:Pal.Accent
$lblGame = New-Text 'Game' 30 76 720 18 $script:FSmall $script:Pal.Muted 'Top,Left'
$lblGame.AutoEllipsis = $true
$header.Controls.AddRange(@($lblTitle, $lblSub, $lblGame))

$script:PillFill = $script:Pal.Surface2
$script:PillEdge = $script:Pal.Border
$pnlStatus = New-Object Windows.Forms.Panel
$pnlStatus.Size = New-Object Drawing.Size(252, 60)
$pnlStatus.Location = New-Object Drawing.Point(840, 22)
$pnlStatus.BackColor = [Drawing.Color]::Transparent
$pnlStatus.Add_Paint({
    param($sender, $e)
    $g = $e.Graphics
    $g.SmoothingMode = [Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $r = New-Object Drawing.Rectangle(0, 0, ($sender.Width - 1), ($sender.Height - 1))
    $d = 18
    $path = New-Object Drawing.Drawing2D.GraphicsPath
    $path.AddArc($r.X, $r.Y, $d, $d, 180, 90)
    $path.AddArc(($r.Right - $d), $r.Y, $d, $d, 270, 90)
    $path.AddArc(($r.Right - $d), ($r.Bottom - $d), $d, $d, 0, 90)
    $path.AddArc($r.X, ($r.Bottom - $d), $d, $d, 90, 90)
    $path.CloseFigure()
    $fill = New-Object Drawing.SolidBrush($script:PillFill)
    $edge = New-Object Drawing.Pen($script:PillEdge, 1)
    $g.FillPath($fill, $path)
    $g.DrawPath($edge, $path)
    $fill.Dispose(); $edge.Dispose(); $path.Dispose()
})
$lblStatus = New-Text 'LOADING' 18 9 218 24 $script:FH3 $script:Pal.Muted
$lblStatusSub = New-Text '' 18 33 218 18 $script:FSmall $script:Pal.Muted
$pnlStatus.Controls.AddRange(@($lblStatus, $lblStatusSub))
$header.Controls.Add($pnlStatus)
$root.Controls.Add($header, 0, 0)

# ---- body: sidebar + pages
$body = New-Object Windows.Forms.Panel
$body.Dock = 'Fill'
$body.Margin = New-Object Windows.Forms.Padding(0)
$body.BackColor = $script:Pal.Bg

$content = New-Object Windows.Forms.Panel
$content.Dock = 'Fill'
$content.Margin = New-Object Windows.Forms.Padding(0)
$content.Padding = New-Object Windows.Forms.Padding(24, 14, 24, 6)
$content.BackColor = $script:Pal.Bg

$sidebar = New-Object Windows.Forms.Panel
$sidebar.Dock = 'Left'
$sidebar.Width = 216
$sidebar.Margin = New-Object Windows.Forms.Padding(0)
$sidebar.BackColor = $script:Pal.Surface
$sidebar.Add_Paint({
    param($sender, $e)
    $pen = New-Object Drawing.Pen($script:Pal.Border, 1)
    $e.Graphics.DrawLine($pen, ($sender.Width - 1), 0, ($sender.Width - 1), $sender.Height)
    $pen.Dispose()
})

$lblWorkspace = New-Text 'WORKSPACE' 22 18 160 16 $script:FBoldSmall $script:Pal.Dim
$sidebar.Controls.Add($lblWorkspace)

function New-NavButton([string]$Text, [int]$Top) {
    $button = New-Object Windows.Forms.Button
    $button.Text = $Text
    $button.Location = New-Object Drawing.Point(0, $Top)
    $button.Size = New-Object Drawing.Size(216, 44)
    $button.FlatStyle = 'Flat'
    $button.FlatAppearance.BorderSize = 0
    $button.TextAlign = 'MiddleLeft'
    $button.Padding = New-Object Windows.Forms.Padding(24, 0, 0, 0)
    $button.Font = $script:FBold
    $button.Cursor = [Windows.Forms.Cursors]::Hand
    $button.UseVisualStyleBackColor = $false
    $button.BackColor = $script:Pal.Surface
    $button.ForeColor = $script:Pal.Muted
    $button.FlatAppearance.MouseOverBackColor = $script:Pal.Surface2
    $button.FlatAppearance.MouseDownBackColor = $script:Pal.Surface2
    $button
}
$btnNavOverview = New-NavButton 'Overview' 44
$btnNavInstall = New-NavButton 'Install mods' 92
$btnNavLinks = New-NavButton 'Downloads' 140
$btnNavGraphics = New-NavButton 'Graphics' 188
$sidebar.Controls.AddRange(@($btnNavOverview, $btnNavInstall, $btnNavLinks, $btnNavGraphics))

$tools = New-Object Windows.Forms.Panel
$tools.Dock = 'Bottom'
$tools.Height = 204
$tools.BackColor = $script:Pal.Surface
$lblTools = New-Text 'TOOLS' 22 4 160 16 $script:FBoldSmall $script:Pal.Dim
$btnConsole = New-Button 'Open full manager' 176 34 'ghost'
$btnConsole.Location = New-Object Drawing.Point(20, 26)
$btnGameFolder = New-Button 'Open game folder' 176 34 'ghost'
$btnGameFolder.Location = New-Object Drawing.Point(20, 66)
$btnReadme = New-Button 'Open README' 176 34 'ghost'
$btnReadme.Location = New-Object Drawing.Point(20, 106)
$btnRefresh = New-Button 'Refresh state' 176 34 'ghost'
$btnRefresh.Location = New-Object Drawing.Point(20, 146)
$lblVersion = New-Text 'v3.2  -  reads the manager state' 22 182 180 16 $script:FSmall $script:Pal.Dim
$tools.Controls.AddRange(@($lblTools, $btnConsole, $btnGameFolder, $btnReadme, $btnRefresh, $lblVersion))
$sidebar.Controls.Add($tools)

$body.Controls.Add($content)
$body.Controls.Add($sidebar)
$root.Controls.Add($body, 0, 1)

# ---- Overview
$ov = New-Section 'Installed mods' 'Click the ON/OFF badge to switch a mod; double-click its row for its page.'
$content.Controls.Add($ov.Panel)

$stats = New-Object Windows.Forms.TableLayoutPanel
$stats.Dock = 'Top'
$stats.Height = 76
$stats.Margin = New-Object Windows.Forms.Padding(0)
$stats.BackColor = $script:Pal.Bg
$stats.ColumnCount = 3
$stats.RowCount = 1
foreach ($i in 0..2) {
    $col = New-Object Windows.Forms.ColumnStyle
    $col.SizeType = 'Percent'
    $col.Width = 33.34
    [void]$stats.ColumnStyles.Add($col)
}
$rowStyle = New-Object Windows.Forms.RowStyle
$rowStyle.SizeType = 'Percent'
$rowStyle.Height = 100
[void]$stats.RowStyles.Add($rowStyle)

$statMods = New-StatTile 'MODS INSTALLED'
$statOn = New-StatTile 'TURNED ON'
$statLwe = New-StatTile 'LWE DENSITY' $true
$stats.Controls.Add($statMods.Panel, 0, 0)
$stats.Controls.Add($statOn.Panel, 1, 0)
$stats.Controls.Add($statLwe.Panel, 2, 0)

$flowMods = New-Object Windows.Forms.FlowLayoutPanel
$flowMods.Dock = 'Fill'
$flowMods.FlowDirection = 'TopDown'
$flowMods.WrapContents = $false
$flowMods.AutoScroll = $true
$flowMods.Margin = New-Object Windows.Forms.Padding(0)
$flowMods.Padding = New-Object Windows.Forms.Padding(0, 4, 4, 0)
$flowMods.BackColor = $script:Pal.Bg
$ov.Body.Controls.Add($flowMods)
$ov.Body.Controls.Add($stats)

$playBar = New-Object Windows.Forms.Panel
$playBar.Dock = 'Top'
$playBar.Height = 54
$playBar.Margin = New-Object Windows.Forms.Padding(0)
$playBar.BackColor = $script:Pal.Bg
$btnStory = New-Button 'PLAY STORY MODE' 330 40 'success'
$btnStory.Location = New-Object Drawing.Point(0, 6)
$btnStory.Font = $script:FBold
$btnOnline = New-Button 'PLAY GTA ONLINE' 300 40 'ghost'
$btnOnline.Location = New-Object Drawing.Point(340, 6)
$btnOnline.Font = $script:FBold
$playBar.Controls.AddRange(@($btnStory, $btnOnline))
$ov.Body.Controls.Add($playBar)

# ---- Install
$ins = New-Section 'Install mods' 'The launcher runs the manager. Downloads in mods\ are found automatically.'
$content.Controls.Add($ins.Panel)

$flowInstall = New-Object Windows.Forms.FlowLayoutPanel
$flowInstall.Dock = 'Fill'
$flowInstall.FlowDirection = 'TopDown'
$flowInstall.WrapContents = $false
$flowInstall.AutoScroll = $true
$flowInstall.Margin = New-Object Windows.Forms.Padding(0)
$flowInstall.Padding = New-Object Windows.Forms.Padding(0, 4, 4, 0)
$flowInstall.BackColor = $script:Pal.Bg
$ins.Body.Controls.Add($flowInstall)

$btnInstallAll = New-Button 'Install everything' 178 36 'primary'
$btnInstallAll.Location = New-Object Drawing.Point(18, 84)
$btnVerify = New-Button 'Verify installs' 148 36 'ghost'
$btnVerify.Location = New-Object Drawing.Point(206, 84)

$cardAll = New-Card 136
$cardAll.Controls.AddRange(@(
    (New-Text 'Recommended setup' 18 13 420 24 $script:FH3 $script:Pal.Text),
    (New-Text 'Installs every download it finds in mods\, in the tested order:' 18 38 700 16 $script:FSmall $script:Pal.Muted 'Top,Left,Right'),
    (New-Text 'Script Hook V  >  SHVDNE  >  NVE  >  HUD  >  LWE  >  Euphoria  >  Menyoo  >  XtremeTool' 18 55 760 16 $script:FSmall $script:Pal.Dim 'Top,Left,Right'),
    (New-Text 'Existing mods are left alone; missing downloads are skipped.' 18 70 700 16 $script:FSmall $script:Pal.Dim 'Top,Left,Right'),
    $btnInstallAll,
    $btnVerify
))
$flowInstall.Controls.Add($cardAll)

$listMod = New-Picker 18 60 340 174 ($script:Installable | ForEach-Object { $_.Name })

$btnInstall = New-Button 'Install selected' 150 34 'primary'
$btnInstall.Location = New-Object Drawing.Point(376, 60)
$btnFile = New-Button 'From file...' 150 34 'ghost'
$btnFile.Location = New-Object Drawing.Point(376, 100)
$btnFolder = New-Button 'From folder...' 150 34 'ghost'
$btnFolder.Location = New-Object Drawing.Point(376, 140)

$cardOne = New-Card 254
$cardOne.Controls.AddRange(@(
    (New-Text 'Install one mod' 18 13 420 24 $script:FH3 $script:Pal.Text),
    (New-Text 'Pick a mod, or install any .zip / .7z / .rar / .oiv / extracted folder.' 18 38 700 16 $script:FSmall $script:Pal.Muted 'Top,Left,Right'),
    $listMod, $btnInstall, $btnFile, $btnFolder,
    (New-Text ("The newest matching download in mods\ is used." + "`r`n" + "LWE installs the density chosen below." + "`r`n" + "Any .zip / .7z / .rar / .oiv / folder works.") 548 64 200 96 $script:FSmall $script:Pal.Muted)
))
$flowInstall.Controls.Add($cardOne)

$listDensity = New-Picker 78 56 150 62 @('High', 'Medium', 'Low')
$listDensity.Enabled = $false
$btnApply = New-Button 'Apply density' 128 34 'ghost'
$btnApply.Location = New-Object Drawing.Point(242, 60)
$btnApply.Enabled = $false
$lblSizes = New-Text '' 386 70 350 18 $script:FSmall $script:Pal.Muted 'Top,Left'
$lblSizes.AutoEllipsis = $true

$cardLwe = New-Card 132
$cardLwe.Controls.AddRange(@(
    (New-Text 'Lively World Expansion density' 18 13 420 24 $script:FH3 $script:Pal.Text),
    (New-Text 'Switching moves the old packs to _ModManager_Quarantine; nothing is deleted.' 18 38 740 16 $script:FSmall $script:Pal.Muted 'Top,Left,Right'),
    (New-Text 'Density' 18 66 56 20 $script:FUi $script:Pal.Muted),
    $listDensity, $btnApply, $lblSizes
))
$flowInstall.Controls.Add($cardLwe)

# ---- Downloads
$dl = New-Section 'Downloads and pages' 'Official author pages. The launcher never downloads mods by itself.'
$content.Controls.Add($dl.Panel)

$flowLinks = New-Object Windows.Forms.FlowLayoutPanel
$flowLinks.Dock = 'Fill'
$flowLinks.FlowDirection = 'TopDown'
$flowLinks.WrapContents = $false
$flowLinks.AutoScroll = $true
$flowLinks.Margin = New-Object Windows.Forms.Padding(0)
$flowLinks.Padding = New-Object Windows.Forms.Padding(0, 4, 4, 0)
$flowLinks.BackColor = $script:Pal.Bg

$dlBar = New-Object Windows.Forms.Panel
$dlBar.Dock = 'Top'
$dlBar.Height = 42
$dlBar.Margin = New-Object Windows.Forms.Padding(0)
$dlBar.BackColor = $script:Pal.Bg
$btnModsFolder = New-Button 'Open mods folder' 148 32 'ghost'
$btnModsFolder.Location = New-Object Drawing.Point(0, 0)
$btnDocs = New-Button 'Open MODS.md' 132 32 'ghost'
$btnDocs.Location = New-Object Drawing.Point(158, 0)
$btnReadme2 = New-Button 'Open README' 122 32 'ghost'
$btnReadme2.Location = New-Object Drawing.Point(300, 0)
$dlBar.Controls.AddRange(@($btnModsFolder, $btnDocs, $btnReadme2))
$dl.Body.Controls.Add($flowLinks)
$dl.Body.Controls.Add($dlBar)

# ---- Graphics
$gr = New-Section 'Graphics profile' 'The tested maximum-quality setup for this NVE stack; nothing is guessed.'
$content.Controls.Add($gr.Panel)

$flowGraphics = New-Object Windows.Forms.FlowLayoutPanel
$flowGraphics.Dock = 'Fill'
$flowGraphics.FlowDirection = 'TopDown'
$flowGraphics.WrapContents = $false
$flowGraphics.AutoScroll = $true
$flowGraphics.Margin = New-Object Windows.Forms.Padding(0)
$flowGraphics.Padding = New-Object Windows.Forms.Padding(0, 4, 4, 0)
$flowGraphics.BackColor = $script:Pal.Bg
$gr.Body.Controls.Add($flowGraphics)

$btnApplyGraphics = New-Button 'Apply quality profile' 184 36 'primary'
$btnApplyGraphics.Location = New-Object Drawing.Point(18, 206)
$btnFixLook = New-Button 'Repair NVE look' 168 36 'ghost'
$btnFixLook.Location = New-Object Drawing.Point(212, 206)

$cardGraphics = New-Card 258
$cardGraphics.Controls.AddRange(@(
    (New-Text 'Very High, flicker-free' 18 13 420 24 $script:FH3 $script:Pal.Text),
    (New-Text 'Shadow Quality - Very High (3, not 2)' 18 40 700 17 $script:FUi $script:Pal.Text 'Top,Left,Right'),
    (New-Text 'Shader Quality - Very High   /   Tessellation - Very High' 18 62 700 17 $script:FUi $script:Pal.Text 'Top,Left,Right'),
    (New-Text 'Soft Shadows - Softer   /   Long Shadows - Off' 18 84 700 17 $script:FUi $script:Pal.Text 'Top,Left,Right'),
    (New-Text 'RT Shadows - Off (the Enhanced denoiser flickers)' 18 106 700 17 $script:FUi $script:Pal.Text 'Top,Left,Right'),
    (New-Text 'Extended Shadows Distance - 1.0 (0/10 in the menu)' 18 128 700 17 $script:FUi $script:Pal.Text 'Top,Left,Right'),
    (New-Text 'DLSS - Quality   /   Sharpening 0.8   /   179 Hz' 18 150 700 17 $script:FUi $script:Pal.Text 'Top,Left,Right'),
    (New-Text 'Reflex - On + Boost   /   VSync and Frame Gen - Off' 18 172 700 17 $script:FUi $script:Pal.Text 'Top,Left,Right'),
    $btnApplyGraphics, $btnFixLook
))
$flowGraphics.Controls.Add($cardGraphics)

$cardGraphicsHelp = New-Card 112
$cardGraphicsHelp.Controls.AddRange(@(
    (New-Text 'What the buttons do' 18 13 420 24 $script:FH3 $script:Pal.Text),
    (New-Text 'Apply quality profile writes settings.xml (a backup is made first). GTA V must be closed.' 18 40 740 17 $script:FSmall $script:Pal.Muted 'Top,Left,Right'),
    (New-Text 'Repair NVE look copies NVE''s ReShade shaders from the NVE zip, points ReShade at NVE.ini,' 18 60 740 17 $script:FSmall $script:Pal.Muted 'Top,Left,Right'),
    (New-Text 'and applies the same profile. Use it once after installing NVE and ReShade.' 18 78 740 17 $script:FSmall $script:Pal.Muted 'Top,Left,Right')
))
$flowGraphics.Controls.Add($cardGraphicsHelp)

# ---- activity log
$logPanel = New-Object Windows.Forms.Panel
$logPanel.Dock = 'Fill'
$logPanel.Margin = New-Object Windows.Forms.Padding(0)
$logPanel.BackColor = $script:Pal.Bg
$logPanel.Add_Paint({
    param($sender, $e)
    $pen = New-Object Drawing.Pen($script:Pal.Border, 1)
    $e.Graphics.DrawLine($pen, 0, 0, $sender.Width, 0)
    $pen.Dispose()
})
$logHead = New-Object Windows.Forms.Panel
$logHead.Dock = 'Top'
$logHead.Height = 30
$logHead.BackColor = $script:Pal.Bg
$lblActivity = New-Text 'ACTIVITY' 24 9 160 16 $script:FBoldSmall $script:Pal.Dim
$btnClear = New-Button 'Clear' 62 22 'ghost'
$btnClear.Location = New-Object Drawing.Point(1020, 4)
$btnClear.Font = $script:FSmall
$logHead.Controls.AddRange(@($lblActivity, $btnClear))
$logHost = New-Object Windows.Forms.Panel
$logHost.Dock = 'Fill'
$logHost.BackColor = C '#0A0C10'
$logHost.Padding = New-Object Windows.Forms.Padding(24, 0, 24, 8)
$logBox = New-Object Windows.Forms.TextBox
$logBox.Dock = 'Fill'
$logBox.Multiline = $true
$logBox.ReadOnly = $true
$logBox.BorderStyle = 'None'
$logBox.ScrollBars = 'Vertical'
$logBox.BackColor = C '#0A0C10'
$logBox.ForeColor = C '#C7D0DC'
$logBox.Font = $script:FMono
$logBox.TabStop = $false
$script:LogBox = $logBox
$logHost.Controls.Add($logBox)
$logPanel.Controls.Add($logHost)
$logPanel.Controls.Add($logHead)
$root.Controls.Add($logPanel, 0, 2)

# ---- footer
$footer = New-Object Windows.Forms.Panel
$footer.Dock = 'Fill'
$footer.Margin = New-Object Windows.Forms.Padding(0)
$footer.BackColor = $script:Pal.Surface
$footer.Add_Paint({
    param($sender, $e)
    $pen = New-Object Drawing.Pen($script:Pal.Border, 1)
    $e.Graphics.DrawLine($pen, 0, 0, $sender.Width, 0)
    $pen.Dispose()
})
$lblWorking = New-Text 'Ready' 24 8 620 18 $script:FSmall $script:Pal.Muted 'Top,Left'
$footer.Controls.AddRange(@($lblWorking))
$root.Controls.Add($footer, 0, 3)

# ---------------------------------------------------------------- page state
$script:Pages = @{
    Overview  = $ov.Panel
    Install   = $ins.Panel
    Downloads = $dl.Panel
    Graphics  = $gr.Panel
}
$script:NavButtons = @{
    Overview  = $btnNavOverview
    Install   = $btnNavInstall
    Downloads = $btnNavLinks
    Graphics  = $btnNavGraphics
}
function Set-Page([string]$Name) {
    foreach ($key in $script:NavButtons.Keys) {
        $button = $script:NavButtons[$key]
        if ($key -eq $Name) {
            $button.BackColor = $script:Pal.Surface2
            $button.ForeColor = $script:Pal.Accent
        } else {
            $button.BackColor = $script:Pal.Surface
            $button.ForeColor = $script:Pal.Muted
        }
    }
    foreach ($key in $script:Pages.Keys) {
        $script:Pages[$key].Visible = ($key -eq $Name)
    }
}


# ---------------------------------------------------------------- state -> window
function Set-Status([string]$Main, [string]$Sub, [string]$Kind) {
    switch ($Kind) {
        'good'    { $script:PillFill = C '#143326'; $script:PillEdge = C '#2A6B47'; $lblStatus.ForeColor = C '#4ADE80' }
        'warn'    { $script:PillFill = C '#3A2E14'; $script:PillEdge = C '#6B5420'; $lblStatus.ForeColor = C '#F5B942' }
        'bad'     { $script:PillFill = C '#391A1D'; $script:PillEdge = C '#6E2B32'; $lblStatus.ForeColor = C '#FF7B7B' }
        default   { $script:PillFill = $script:Pal.Surface2; $script:PillEdge = $script:Pal.Border; $lblStatus.ForeColor = $script:Pal.Muted }
    }
    $lblStatus.Text = $Main
    $lblStatusSub.Text = $Sub
    $pnlStatus.Invalidate()
}

function Get-ModDetail($Entry, $Comp) {
    if (-not $Comp) { return [string]$Entry.Detail }
    switch ($Entry.Key) {
        'HUD' {
            if (@($Comp.Packs).Count) { return ((@($Comp.Packs) -join ' + ') + '  /  scripts\GTA6Hud.dll') }
        }
        'LWE' {
            $text = ''
            $density = Get-LweDensity
            if ($density) { $text = $density.Substring(0, 1).ToUpper() + $density.Substring(1) + ' density' }
            if (@($Comp.Packs).Count) {
                if ($text) { $text += '  /  ' }
                $text += @($Comp.Packs).Count.ToString() + ' packs'
            }
            if ($text) { return $text }
        }
        'NVE'  { return 'onigiri loader  /  packs in onigiri\dlcpacks' }
        'NGE'  { return 'physicstasks.ymt  /  onigiri' }
        'SHVDNE' { if ($Comp.Note) { return [string]$Comp.Note } }
        'RESHADE' { if ($Comp.Note) { return [string]$Comp.Note + '  /  NVE preset' } }
    }
    [string]$Entry.Detail
}

function Update-ModList {
    foreach ($control in @($flowMods.Controls)) { $control.Dispose() }
    $flowMods.Controls.Clear()
    $width = [int]([Math]::Max(420, ($flowMods.ClientSize.Width - 26)))
    $on = 0
    $total = 0

    foreach ($entry in $script:Catalog) {
        $comp = Get-Comp $entry.Key
        $live = Test-Live $comp
        if ($comp) { $total++ }
        if ($live) { $on++ }

        if (-not $comp) { $text = 'NOT INSTALLED'; $bg = $script:Pal.Surface2; $fg = $script:Pal.Dim; $dot = $script:Pal.Border }
        elseif ($live) { $text = 'ON'; $bg = C '#143326'; $fg = C '#4ADE80'; $dot = $script:Pal.Good }
        else { $text = 'OFF'; $bg = C '#3A2E14'; $fg = $script:Pal.Warn; $dot = $script:Pal.Warn }

        $row = New-Object Windows.Forms.Panel
        $row.Size = New-Object Drawing.Size($width, 62)
        $row.BackColor = $script:Pal.Surface
        $row.Margin = New-Object Windows.Forms.Padding(0, 0, 0, 8)
        $row.Cursor = [Windows.Forms.Cursors]::Hand

        $dotLabel = New-Dot 20 25 $dot
        $name = New-Text ([string]$entry.Name) 42 8 ($width - 186) 22 $script:FBold $script:Pal.Text 'Top,Left,Right'
        $detail = New-Text (Get-ModDetail $entry $comp) 42 30 ($width - 186) 18 $script:FSmall $script:Pal.Muted 'Top,Left,Right'
        $detail.AutoEllipsis = $true
        $badge = New-Text $text ($width - 124) 17 104 28 $script:FBoldSmall $fg
        $badge.TextAlign = 'MiddleCenter'
        $badge.BackColor = $bg
        $badge.Anchor = 'Top,Right'

        $url = Get-Page $entry.Key
        foreach ($control in @($row, $dotLabel, $name, $detail)) {
            $control.Tag = $url
            $control.Add_DoubleClick($script:OpenTag)
        }
        $badge.Tag = $entry.Key
        $badge.Cursor = [Windows.Forms.Cursors]::Hand
        $badge.Add_Click($script:ToggleBadge)
        if ($comp) {
            $tip = 'Click to turn this mod ON'
            if ($live) { $tip = 'Click to turn this mod OFF' }
            $script:Tip.SetToolTip($badge, $tip)
        } else {
            $script:Tip.SetToolTip($badge, 'Not installed - use Install mods')
        }
        $row.Controls.AddRange(@($dotLabel, $name, $detail, $badge))
        $flowMods.Controls.Add($row)
    }

    if ($total -eq 0) {
        $empty = New-Object Windows.Forms.Panel
        $empty.Size = New-Object Drawing.Size($width, 96)
        $empty.BackColor = $script:Pal.Surface
        $empty.Margin = New-Object Windows.Forms.Padding(0, 0, 0, 8)
        $empty.Controls.AddRange(@(
            (New-Text 'Nothing tracked yet' 20 16 420 24 $script:FH3 $script:Pal.Text),
            (New-Text 'Open Downloads for the authors'' pages, then Install mods > Install everything.' 20 48 ($width - 40) 18 $script:FSmall $script:Pal.Muted 'Top,Left'),
            (New-Text 'The launcher installs in the tested order and applies the quality profile.' 20 66 ($width - 40) 18 $script:FSmall $script:Pal.Dim 'Top,Left')
        ))
        $flowMods.Controls.Add($empty)
    }

    [pscustomobject]@{ Total = $total; On = $on }
}

function Refresh-Ui {
    try { Refresh-Ui-Core }
    catch { Append-Log ('Could not refresh the window: ' + $_.Exception.Message) }
}

function Refresh-Ui-Core {
    Read-State
    $gameExists = Test-Path -LiteralPath (Join-Path $script:Game 'GTA5_Enhanced.exe')
    $lblGame.Text = 'Game   ' + $script:Game
    $lblGame.ForeColor = if ($gameExists) { $script:Pal.Muted } else { $script:Pal.Bad }

    $counts = Update-ModList
    $statMods.Value.Text = [string]$counts.Total
    $statOn.Value.Text = [string]$counts.On

    $density = Get-LweDensity
    if ($density) { $statLwe.Value.Text = $density.Substring(0, 1).ToUpper() + $density.Substring(1) }
    else { $statLwe.Value.Text = [char]0x2014 }

    $idx = $Densities.IndexOf($density)
    if ($idx -ge 0) { $listDensity.SelectedIndex = $idx }
    elseif ($listDensity.SelectedIndex -lt 0 -and $listDensity.Items.Count) { $listDensity.SelectedIndex = 0 }

    $hasLwe = [bool](Get-Comp 'LWE')
    $listDensity.Enabled = $hasLwe -and -not $script:Busy
    $btnApply.Enabled = $hasLwe -and -not $script:Busy

    if (-not $gameExists) {
        Set-Status 'NO GAME' 'GTA5_Enhanced.exe was not found' 'bad'
    } elseif ($counts.Total -eq 0) {
        Set-Status 'READY' 'No mods tracked yet' 'neutral'
    } elseif ($counts.On -gt 0) {
        $sub = "$($counts.On) of $($counts.Total) mods on"
        if ($density) { $sub += '  /  LWE ' + $density.Substring(0, 1).ToUpper() + $density.Substring(1) }
        Set-Status 'MODDED' $sub 'good'
    } else {
        Set-Status 'ONLINE READY' "$($counts.Total) installed, all off" 'warn'
    }

    $sizes = Get-LweSizes
    $parts = @()
    foreach ($name in $Densities) {
        if ($sizes[$name]) {
            $label = $name.Substring(0, 1).ToUpper() + $name.Substring(1)
            $parts += ('{0} {1}' -f $label, (Format-Size $sizes[$name]))
        }
    }
    if ($parts.Count) { $lblSizes.Text = 'Downloads: ' + ($parts -join '   -   ') }
    elseif (Get-LweZip) { $lblSizes.Text = 'LWE zip found - Install everything unpacks it.' }
    else { $lblSizes.Text = 'LWE download folder not found in mods\' }
}

function Build-LinkRows {
    foreach ($control in @($flowLinks.Controls)) { $control.Dispose() }
    $flowLinks.Controls.Clear()
    if (-not $script:Links.Count) {
        $flowLinks.Controls.Add((New-Text 'links.json was not found next to the launcher.' 4 10 640 30 $script:FBold $script:Pal.Warn))
        return
    }
    $width = [int]([Math]::Max(460, ($flowLinks.ClientSize.Width - 26)))
    foreach ($link in $script:Links) {
        $row = New-Object Windows.Forms.Panel
        $row.Size = New-Object Drawing.Size($width, 64)
        $row.BackColor = $script:Pal.Surface
        $row.Margin = New-Object Windows.Forms.Padding(0, 0, 0, 8)
        $name = New-Text ([string]$link.Name) 18 7 ($width - 150) 22 $script:FBold $script:Pal.Text 'Top,Left,Right'
        $version = New-Text ([string]$link.Version) 18 27 ($width - 150) 16 $script:FSmall $script:Pal.Accent 'Top,Left,Right'
        $note = New-Text ([string]$link.Note) 18 44 ($width - 150) 16 $script:FSmall $script:Pal.Muted 'Top,Left,Right'
        $note.AutoEllipsis = $true
        $open = New-Button 'Open page' 92 30 'ghost'
        $open.Anchor = 'Top,Right'
        $open.Location = New-Object Drawing.Point(($width - 110), 17)
        $open.Tag = [string]$link.Page
        $open.Add_Click($script:OpenTagButton)
        $row.Controls.AddRange(@($name, $version, $note, $open))
        $flowLinks.Controls.Add($row)
    }
}

# ---------------------------------------------------------------- background job
function Set-Busy([bool]$Busy) {
    $script:Busy = $Busy
    $form.UseWaitCursor = $Busy
    foreach ($control in $script:JobControls) {
        if ($control) { $control.Enabled = -not $Busy }
    }
    if ($Busy) {
        $lblWorking.ForeColor = $script:Pal.Accent
        $lblWorking.Text = 'Working...'
    } else {
        $lblWorking.ForeColor = $script:Pal.Muted
        $lblWorking.Text = 'Ready'
    }
}

function Quote-Arg([string]$Value) {
    if ($Value -match '[\s"]') { return '"' + $Value.Replace('"', '\"') + '"' }
    $Value
}

function Start-ManagerJob([string[]]$ManagerArgs, [string]$Label, [scriptblock]$OnDone) {
    if ($script:Busy) { return }
    if (Test-GameRunning) { Msg 'Close GTA V completely first.'; return }
    if (-not (Test-Path -LiteralPath $Manager)) {
        Msg 'GTAV-Enhanced-ModManager.ps1 is missing next to this window.'
        return
    }
    if (-not (Test-Path -LiteralPath $script:Game)) {
        Msg 'The game folder was not found. Use Open full manager to set the game path.'
        return
    }
    if (-not (Test-WriteAccess $script:Game)) {
        Msg 'This Windows user cannot change files in the game folder. Open the full manager and choose option 1 to grant write access, then try again.'
        return
    }
    # Keep the window and the manager on the same game folder, including when the
    # window was started with -GamePath before that path was ever saved.
    $jobArgs = @($ManagerArgs) + @('-GamePath', $script:Game)
    $argText = (@($jobArgs) | ForEach-Object { Quote-Arg ([string]$_) }) -join ' '
    $argLine = '-NoProfile -ExecutionPolicy Bypass -File "{0}" {1}' -f $Manager, $argText
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = 'powershell.exe'
    $psi.Arguments = $argLine
    $psi.WorkingDirectory = $PSScriptRoot
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $proc = New-Object System.Diagnostics.Process
    $proc.StartInfo = $psi
    try {
        [void]$proc.Start()
        $script:OutTask = $proc.StandardOutput.ReadToEndAsync()
        $script:ErrTask = $proc.StandardError.ReadToEndAsync()
    } catch {
        Msg ("Could not start the manager:`r`n`r`n" + $_.Exception.Message)
        return
    }
    $script:Proc = $proc
    $script:JobStart = Get-Date
    $script:OnDone = $OnDone
    Append-Log ''
    Append-Log "--- $Label ---"
    Set-Busy $true
}

function Complete-Job {
    if (-not $script:Proc) { return }
    if (-not $script:Proc.HasExited) {
        if ($script:JobStart) {
            $lblWorking.Text = ('Working... {0:N0}s' -f ((Get-Date) - $script:JobStart).TotalSeconds)
        }
        return
    }
    $script:Proc.WaitForExit()
    $code = $script:Proc.ExitCode
    $text = ''
    foreach ($task in @($script:OutTask, $script:ErrTask)) {
        if ($task) {
            try {
                $part = [string]$task.Result
                if ($part.Trim()) { $text += $part.TrimEnd() + "`r`n" }
            } catch { }
        }
    }
    if ($text.Trim()) { Append-Raw $text.TrimEnd() }
    if ($code -ne 0) { Append-Log "Manager exit code: $code." }

    $done = $script:OnDone
    try { $script:Proc.Dispose() } catch { }
    $script:Proc = $null
    $script:OutTask = $null
    $script:ErrTask = $null
    $script:JobStart = $null
    $script:OnDone = $null
    Set-Busy $false
    Refresh-Ui
    if ($done) { & $done $code }
}

$script:JobControls = @($listMod, $btnInstall, $btnFile, $btnFolder, $listDensity, $btnApply,
                        $btnStory, $btnOnline, $btnInstallAll, $btnVerify, $btnApplyGraphics, $btnFixLook,
                        $btnConsole, $btnGameFolder, $btnRefresh)

# ---------------------------------------------------------------- handlers
$script:OpenTag = {
    param($sender, $eventArgs)
    $url = [string]$sender.Tag
    if ($url) { Open-Url $url } else { Msg 'No page is recorded for this mod.' }
}
$script:OpenTagButton = {
    param($sender, $eventArgs)
    Open-Url ([string]$sender.Tag)
}
$script:ToggleBadge = {
    param($sender, $eventArgs)
    if ($script:Busy) { return }
    $key = [string]$sender.Tag
    $comp = Get-Comp $key
    if (-not $comp) { return }
    $entry = @($script:Catalog | Where-Object { $_.Key -eq $key } | Select-Object -First 1)
    $name = $key
    if ($entry.Count) { $name = $entry[0].Name }
    $verb = 'Turning ON'
    if (Test-Live $comp) { $verb = 'Turning OFF' }
    Start-ManagerJob @('-Toggle', $key) "$verb $name" $null
}

$btnNavOverview.Add_Click({ Set-Page 'Overview' })
$btnNavInstall.Add_Click({ Set-Page 'Install' })
$btnNavLinks.Add_Click({ Set-Page 'Downloads' })
$btnNavGraphics.Add_Click({ Set-Page 'Graphics' })


$btnInstall.Add_Click({
    if ($script:Busy -or $listMod.SelectedIndex -lt 0) { return }
    $item = $script:Installable[$listMod.SelectedIndex]
    $key = $item.Key
    if ($key -eq 'reshade' -and -not (Test-Path -LiteralPath (Join-Path $script:Game 'ReShade.asi')) -and
        -not (Test-Path -LiteralPath (Join-Path $script:Game 'ReShade.asi.off'))) {
        Msg 'ReShade.asi was not found in the game folder. Install ReShade from reshade.me first, then track it here.'
        return
    }
    $jobArgs = @('-Install', $key)
    $extra = ''
    if ($key -eq 'lwe') {
        $density = 'high'
        if ($listDensity.SelectedIndex -ge 0) { $density = $Densities[$listDensity.SelectedIndex] }
        $jobArgs += @('-Density', $density)
        $extra = "`r`n`r`nDensity: $density"
    }
    if (-not (Ask ("Install $($item.Name)?$extra`r`n`r`nThe manager uses the newest matching download in mods\; if none is found it asks for the file."))) { return }
    Start-ManagerJob $jobArgs ("Installing " + $item.Name) $null
})

$btnFile.Add_Click({
    if ($script:Busy) { return }
    $dialog = New-Object Windows.Forms.OpenFileDialog
    $dialog.Title = 'Pick a mod download'
    $dialog.Filter = 'Mod downloads (*.zip;*.7z;*.rar;*.oiv;*.asi)|*.zip;*.7z;*.rar;*.oiv;*.asi|All files (*.*)|*.*'
    if (Test-Path -LiteralPath $ModsDir) { $dialog.InitialDirectory = $ModsDir }
    if ($dialog.ShowDialog() -ne 'OK') { return }
    Start-ManagerJob @('-Install', 'custom', '-Source', $dialog.FileName) ('Installing ' + [IO.Path]::GetFileName($dialog.FileName)) $null
})

$btnFolder.Add_Click({
    if ($script:Busy) { return }
    $dialog = New-Object Windows.Forms.FolderBrowserDialog
    $dialog.Description = 'Pick the extracted mod folder (or one LWE density folder)'
    if (Test-Path -LiteralPath $ModsDir) { $dialog.SelectedPath = $ModsDir }
    if ($dialog.ShowDialog() -ne 'OK') { return }
    Start-ManagerJob @('-Install', 'custom', '-Source', $dialog.SelectedPath) ('Installing ' + [IO.Path]::GetFileName($dialog.SelectedPath)) $null
})

$btnApply.Add_Click({
    if ($script:Busy -or $listDensity.SelectedIndex -lt 0) { return }
    $density = $Densities[$listDensity.SelectedIndex]
    $current = Get-LweDensity
    if (-not (Get-Comp 'LWE')) {
        Msg 'Lively World Expansion is not installed yet. Pick it in "Install one mod" above.'
        return
    }
    if ($density -eq $current) {
        Msg "LWE is already on the $density density."
        return
    }
    if (-not (Find-LweSource)) {
        Msg "No LWE package or LWE zip was found in mods\.`r`n`r`nDownload the LWE package first, then apply the density."
        return
    }
    $bytes = (Get-LweSizes)[$density]
    $size = if ($bytes) { ' (' + (Format-Size $bytes) + ' of packs)' } else { '' }
    $question = "Switch LWE from '$current' to '$density'?$size`r`n`r`n" +
                'The old density is moved to _ModManager_Quarantine and the dlclist lines are rewritten. Nothing is deleted.'
    if (-not (Ask $question)) { return }
    Start-ManagerJob @('-Install', 'lwe', '-Density', $density) "Switching LWE to $density" $null
})

$btnInstallAll.Add_Click({
    if ($script:Busy) { return }
    $question = "Install everything it can find in mods\?`r`n`r`n" +
                "It installs in the tested order (Script Hook V, SHVDNE, NVE, HUD, LWE, Euphoria, Menyoo, XtremeTool), " +
                "skips missing downloads, leaves existing mods alone, then applies the quality profile.`r`n`r`n" +
                'The first full setup can take a while (NVE is several GB).'
    if (-not (Ask $question)) { return }
    Start-ManagerJob @('-Install', 'all') 'Installing every available mod' $null
})

$btnVerify.Add_Click({
    if ($script:Busy) { return }
    Start-ManagerJob @('-Verify') 'Checking every installed mod' {
        param($code)
        if ($code -ne 0) {
            Msg "The install check found blocking problems.`r`n`r`nThe details are in the activity log. Open the full manager > 1 Scan and fix to repair them."
        }
    }
})

$btnApplyGraphics.Add_Click({
    if ($script:Busy) { return }
    $question = "Apply the maximum-quality graphics profile?`r`n`r`n" +
                'GTA V must be closed. settings.xml is backed up first. This sets Very High shadows/shaders, ' +
                'Softer soft shadows, RT Shadows off, DLSS-friendly sharpening and the minimum shadow distance.'
    if (-not (Ask $question)) { return }
    Start-ManagerJob @('-ApplyGraphics') 'Applying the quality graphics profile' $null
})

$btnFixLook.Add_Click({
    if ($script:Busy) { return }
    $question = "Repair the NVE look?`r`n`r`n" +
                "Copies NVE's ReShade shaders from the NVE zip in mods\, points ReShade at NVE.ini, " +
                'and applies the quality graphics profile. GTA V must be closed.'
    if (-not (Ask $question)) { return }
    Start-ManagerJob @('-FixLook') "Repairing NVE's ReShade shaders and settings" $null
})

$btnStory.Add_Click({
    if ($script:Busy) { return }
    if (Test-GameRunning) { Msg 'GTA V is already running.'; return }
    Start-ManagerJob @('-Restore') 'Turning your saved mods ON for Story Mode' {
        param($code)
        if ($code -eq 0) { Start-Game } else { Msg 'The mods could not be restored. See the log for the manager output.' }
    }
})

$btnOnline.Add_Click({
    if ($script:Busy) { return }
    if (Test-GameRunning) { Msg 'GTA V is already running.'; return }
    $question = "Play GTA Online?`r`n`r`nEvery managed mod is turned OFF, then the game folder is checked for leftover .asi / .addon64 / loader files. If anything is still active, the game is NOT started."
    if (-not (Ask $question)) { return }
    Start-ManagerJob @('-PrepareOnline') 'Turning every mod OFF and checking for leftovers' {
        param($code)
        if ($code -ne 0) {
            Msg "GTA Online was NOT started: leftover mod files are still active in the game folder.`r`n`r`nThe list is in the log below. Open the full manager > 1 Scan and fix, then try again."
            return
        }
        Start-Game
    }
})

$btnConsole.Add_Click({
    if ($script:Busy) { return }
    if (-not (Test-Path -LiteralPath $Manager)) { Msg 'GTAV-Enhanced-ModManager.ps1 is missing.'; return }
    # cmd's start asks Windows for a brand-new console. A plain Start-Process can
    # attach to the hidden console this GUI was started with, which stays invisible.
    $cmdLine = '/c start "GTA V Enhanced Mod Manager" powershell.exe -NoProfile -ExecutionPolicy Bypass -NoExit -File "{0}"' -f $Manager
    Start-Process -FilePath 'cmd.exe' -ArgumentList $cmdLine -WorkingDirectory $PSScriptRoot -WindowStyle Hidden
})

$btnGameFolder.Add_Click({
    if (Test-Path -LiteralPath $script:Game) { Start-Process explorer.exe $script:Game }
    else { Msg 'Game folder not found.' }
})

$btnReadme.Add_Click({ Open-Doc 'README.md' })
$btnReadme2.Add_Click({ Open-Doc 'README.md' })
$btnDocs.Add_Click({ Open-Doc 'MODS.md' })
$btnModsFolder.Add_Click({
    Ensure-Dir $ModsDir
    Start-Process explorer.exe $ModsDir
})
$btnClear.Add_Click({ if ($script:LogBox) { $script:LogBox.Clear() } })
$btnRefresh.Add_Click({
    Refresh-Ui
    Append-Log 'Refreshed from the manager state.'
})

# ---------------------------------------------------------------- layout refits
$header.Add_Resize({
    $x = $header.ClientSize.Width - $pnlStatus.Width - 28
    if ($x -gt 600) { $pnlStatus.Location = New-Object Drawing.Point($x, 22) }
})
$logHead.Add_Resize({
    $btnClear.Location = New-Object Drawing.Point(($logHead.ClientSize.Width - $btnClear.Width - 24), 4)
})
$flowMods.Add_SizeChanged({
    $width = [int]([Math]::Max(420, ($flowMods.ClientSize.Width - 26)))
    foreach ($control in @($flowMods.Controls)) {
        if ($control -is [Windows.Forms.Panel]) { $control.Width = $width }
    }
})
$flowInstall.Add_SizeChanged({
    $width = [int]([Math]::Max(700, ($flowInstall.ClientSize.Width - 26)))
    foreach ($control in @($flowInstall.Controls)) {
        if ($control -is [Windows.Forms.Panel]) { $control.Width = $width }
    }
})
$flowLinks.Add_SizeChanged({
    $width = [int]([Math]::Max(460, ($flowLinks.ClientSize.Width - 26)))
    foreach ($control in @($flowLinks.Controls)) {
        if ($control -is [Windows.Forms.Panel]) { $control.Width = $width }
    }
})
$flowGraphics.Add_SizeChanged({
    $width = [int]([Math]::Max(700, ($flowGraphics.ClientSize.Width - 26)))
    foreach ($control in @($flowGraphics.Controls)) {
        if ($control -is [Windows.Forms.Panel]) { $control.Width = $width }
    }
})

# ---------------------------------------------------------------- timer / lifecycle
$timer = New-Object Windows.Forms.Timer
$timer.Interval = 400
$timer.Add_Tick({
    try { Complete-Job }
    catch {
        Append-Log ('Front-end error: ' + $_.Exception.Message)
        try { if ($script:Proc) { $script:Proc.Dispose() } } catch { }
        $script:Proc = $null
        $script:OnDone = $null
        Set-Busy $false
    }
})
$timer.Start()

if ($Screenshot) {
    $form.StartPosition = 'Manual'
    $form.Location = New-Object Drawing.Point(-5000, -5000)
    $form.ShowInTaskbar = $false
}

$form.Add_Shown({
    try {
    Set-Page $ScreenshotPage
    $script:GameVersion = ''
    try {
        $vi = (Get-Item -LiteralPath (Join-Path $script:Game 'GTA5_Enhanced.exe')).VersionInfo
        if ($vi.FileVersion) { $script:GameVersion = " ($($vi.FileVersion))" }
    } catch { }

    if ('Native.Dwm' -as [type]) {
        try {
            $dark = 1
            if ([Native.Dwm]::DwmSetWindowAttribute($form.Handle, 20, [ref]$dark, 4) -ne 0) {
                [void][Native.Dwm]::DwmSetWindowAttribute($form.Handle, 19, [ref]$dark, 4)
            }
        } catch { }
    }

    Build-LinkRows
    Refresh-Ui
    Append-Log "Game: $($script:Game)$($script:GameVersion)"
    Append-Log "State: $StateFile"
    Append-Log 'Install everything follows the tested order; Verify installs checks every file.'
    if (-not (Test-Path -LiteralPath (Join-Path $script:Game 'GTA5_Enhanced.exe'))) {
        Append-Log 'WARNING: GTA5_Enhanced.exe was not found in that game folder.'
    }
    if ((Test-Path -LiteralPath (Join-Path $script:Game 'ReShade.asi')) -and
        -not (Test-Path -LiteralPath (Join-Path $script:Game 'reshade-shaders\Shaders'))) {
        Append-Log "ReShade has no shaders. Graphics > Repair NVE look installs NVE's shaders and fixes shadows."
    }

    if ($Screenshot) {
        [Windows.Forms.Application]::DoEvents()
        Start-Sleep -Milliseconds 600
        $path = $Screenshot
        if (-not [IO.Path]::IsPathRooted($path)) { $path = Join-Path $PSScriptRoot $path }
        Ensure-Dir (Split-Path -Parent $path)
        $bitmap = New-Object Drawing.Bitmap($root.ClientSize.Width, $root.ClientSize.Height)
        $root.DrawToBitmap($bitmap, (New-Object Drawing.Rectangle(0, 0, $root.ClientSize.Width, $root.ClientSize.Height)))
        $bitmap.Save($path, [Drawing.Imaging.ImageFormat]::Png)
        $bitmap.Dispose()
        $form.Close()
    }
    } catch {
        $message = $_.Exception.Message + "`r`n" + $_.ScriptStackTrace
        if ($script:LogBox) { $script:LogBox.AppendText($message + "`r`n") }
        Write-Host ('GUI error: ' + $message)
        if ($Screenshot) { $form.Close() } else { Msg ("The window hit an error:`r`n`r`n" + $message) }
    }
})

$form.Add_FormClosing({
    param($sender, $eventArgs)
    if ($script:Busy -or $script:Proc) {
        $eventArgs.Cancel = $true
        Msg 'Wait for the current task to finish, then close this window.'
    }
})
$form.Add_FormClosed({ $timer.Stop() })

try {
    [void]$form.ShowDialog()
} catch {
    if ($Screenshot) {
        Write-Host ('GUI error: ' + $_.Exception.Message)
        exit 1
    }
    [void][Windows.Forms.MessageBox]::Show(
        ("The front-end could not start:`r`n`r`n" + $_.Exception.Message +
         "`r`n`r`nThe console manager still works: GTAV-Enhanced-ModManager.ps1"),
        $Title, 'OK', 'Error')
    exit 1
}
