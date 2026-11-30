# Builds the local-only RPF bridge used for LWE lines in OpenRPF mode.
# CodeWalker.Core is unlicensed source; it is cloned/built under LOCALAPPDATA,
# and neither CodeWalker nor the bridge binary is placed in this project.
$ErrorActionPreference = 'Stop'
$root = Join-Path $env:LOCALAPPDATA 'GTAVEnhancedModManager'
$src = Join-Path $root 'codewalker-src'
$out = Join-Path $root 'tools\rpfbridge'

if (-not (Get-Command dotnet -ErrorAction SilentlyContinue)) {
    throw 'The .NET SDK is required to build the RPF bridge (dotnet not found).'
}
if (-not (Test-Path -LiteralPath (Join-Path $src 'CodeWalker.Core\CodeWalker.Core.csproj'))) {
    if (-not (Get-Command git -ErrorAction SilentlyContinue)) { throw 'git is required to fetch CodeWalker.' }
    Write-Host "Cloning CodeWalker into $src ..."
    New-Item -ItemType Directory -Path (Split-Path $src -Parent) -Force | Out-Null
    git clone --depth 1 https://github.com/dexyfex/CodeWalker $src
    if ($LASTEXITCODE -ne 0) { throw 'git clone failed.' }
}

$core = Join-Path $src 'CodeWalker.Core\CodeWalker.Core.csproj'
$coreDll = Join-Path $src 'CodeWalker.Core\bin\Release\netstandard2.0\CodeWalker.Core.dll'
dotnet build $core -c Release
if ($LASTEXITCODE -ne 0) { throw 'CodeWalker.Core build failed.' }

$project = Join-Path $PSScriptRoot 'RpfBridge\RpfBridge.csproj'
dotnet build $project -c Release -o $out -p:CodeWalkerCoreDll="$coreDll"
if ($LASTEXITCODE -ne 0) { throw 'RpfBridge build failed.' }

Write-Host "RpfBridge: $out\RpfBridge.exe"
