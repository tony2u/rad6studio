# Build-ExtraUnits.ps1
#
# Compiles the units of the modernisation that are in no runtime package, and
# the two DLLs it brings. The Delphi 7 units the modernisation adds ship as
# .dcu only (see tools/pkg/extra-units.txt for the ones that are in rtl/vcl): a
# program that uses one links it in, nothing else needs it, so they are not in
# a package.
#
#   units : BCrypt, PowrProf, ShLwApi, UserEnv, WinSock2, WtsApi32,
#           FastMM4, FastMM4Messages, ModernMan, ModernManUtf8
#   DLLs  : borlndmm.dpr           -> borlndmm.dll
#           FastMM_FullDebugMode.dpr -> FastMM_FullDebugMode.dll
#
# Each unit is compiled on its own, by its bare name, so the .dcu records
# 'ShLwApi.pas' and not this machine's absolute path (the same reason
# New-DpkFromBpl.ps1 writes bare names). The units are compiled against the
# packages built by Build-RtlPackages.ps1 - those .dcu, about to be installed,
# not the ones still in C++Builder 6's Lib\Obj - so that a unit that uses
# System or Windows gets the patched ones.
#
# ModernMan.pas links ModernMan.res ({$R ModernMan.res}), which
# Build-PatchResources.ps1 makes; it and C++Builder 6's resources (Controls.res
# and so on) have to be in -ResourceDirs.
#
# borlndmm.dll keeps Borland's export ordinals (cgdide60.bpl imports it by
# ordinal 2), which C++Builder 6 needs and Delphi 6 did not: see the exports
# clause of borlndmm.dpr.
#
# Example:
#   .\Build-ExtraUnits.ps1 -OutDir ..\..\work\p1\extra -CompiledDir ..\..\work\p1\build
#   .\Build-ExtraUnits.ps1 -OutDir ..\..\work\p1\extra-dbg -CompiledDir ..\..\work\p1\build -DebugInfo -UnitsOnly

param(
  [Parameter(Mandatory = $true)][string]$OutDir,
  # the output of Build-RtlPackages.ps1: the patched System.dcu and the
  # packages' .dcu are taken from here
  [Parameter(Mandatory = $true)][string]$CompiledDir,
  [string]$SourceRoot,
  [string]$Dcc32 = 'C:\Program Files (x86)\Borland\CBuilder6\Bin\dcc32.exe',
  # the .dcu the modernisation does not rebuild are in Lib\Obj; the .res the
  # units link are in Lib and Lib\Obj
  [string]$BcbLib = 'C:\Program Files (x86)\Borland\CBuilder6\Lib',
  [string[]]$ResourceDirs,
  [string[]]$Defines = @(),
  [string[]]$Units = @(
    'BCrypt', 'PowrProf', 'ShLwApi', 'UserEnv', 'WinSock2', 'WtsApi32',
    'FastMM4', 'FastMM4Messages',
    'ModernMan', 'ModernManUtf8',
    # These two are in no runtime package - ActnMan is in dclact60.bpl (design
    # time) and dblookup in no package at all - but they have a DCU in Lib\Obj,
    # which a project links when it uses them: the patch ships the modernised
    # one the same way d7studio ships ActnMan's.
    'ActnMan', 'dblookup'
  ),
  [string[]]$Projects = @('borlndmm.dpr', 'FastMM_FullDebugMode.dpr'),
  # debug information in the units: the Lib\Debug set of the patch
  [switch]$DebugInfo,
  # units only, no DLLs (the DLLs are the same in both sets)
  [switch]$UnitsOnly
)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
if (-not $SourceRoot) { $SourceRoot = Join-Path $repoRoot 'work\p1\src-bcb6-full' }
if (-not $ResourceDirs) {
  $ResourceDirs = @($BcbLib, (Join-Path $BcbLib 'Obj'), (Join-Path $repoRoot 'work\res\Lib'))
}

if (-not (Test-Path -LiteralPath $SourceRoot)) { throw "Missing source tree: $SourceRoot" }
if (-not (Test-Path -LiteralPath $Dcc32)) { throw "Missing compiler: $Dcc32" }
$CompiledDir = (Resolve-Path -LiteralPath $CompiledDir).Path

# Borland's RTL/VCL switch set, the one the packages are built with: assertions
# off, no range/overflow checking, optimised. The Debug set is the same with
# the two debug switches on, which is what Lib\Debug holds.
$flags = @('-B', '-Q', '-$A8', '-$C-', '-$D-', '-$L-', '-$O+', '-$Q-', '-$R-', '-$T-', '-$J-', '-$H+', '-$X+')
if ($DebugInfo) {
  $flags = @($flags | Where-Object { $_ -ne '-$D-' -and $_ -ne '-$L-' })
  $flags += @('-$D+', '-$L+')
}

# every unit path that exists: the patched System first (it is staged in its
# own directory so that -U cannot pick the one in Lib\Obj), then the packages,
# then C++Builder 6's own .dcu for the units the modernisation does not change
$unitDirs = New-Object System.Collections.Generic.List[string]
$systemDir = Join-Path $CompiledDir '_system'
if (-not (Test-Path -LiteralPath (Join-Path $systemDir 'System.dcu'))) {
  throw "No System.dcu in $systemDir - run Build-RtlPackages.ps1 into this directory first"
}
$unitDirs.Add($systemDir)
foreach ($p in @('rtl', 'vcl', 'dbrtl', 'vcldb', 'vclx')) {
  $d = Join-Path $CompiledDir $p
  if (Test-Path -LiteralPath $d) { $unitDirs.Add($d) }
}
$unitDirs.Add((Resolve-Path -LiteralPath (Join-Path $BcbLib 'Obj')).Path)
# source directories, so that a unit the compiler has to compile along the way
# (no .dcu anywhere) is found: the whole tree, like the package build does
foreach ($d in (Get-ChildItem -LiteralPath $SourceRoot -Recurse -Directory | Select-Object -ExpandProperty FullName)) {
  $unitDirs.Add($d)
}
$unitPath = $unitDirs -join ';'

$resDirs = @($ResourceDirs | Where-Object { Test-Path -LiteralPath $_ } | ForEach-Object { (Resolve-Path -LiteralPath $_).Path })
if ($resDirs.Count -eq 0) { throw 'No resource directory found: ' + ($ResourceDirs -join ', ') }
$resPath = $resDirs -join ';'

if (-not (Test-Path -LiteralPath $OutDir)) { New-Item -ItemType Directory -Path $OutDir -Force | Out-Null }
$OutDir = (Resolve-Path -LiteralPath $OutDir).Path

$defines = @()
if ($Defines.Count -gt 0) { $defines = @('-D' + ($Defines -join ';')) }

$summary = New-Object System.Collections.Generic.List[object]

foreach ($unit in $Units) {
  $file = Join-Path $SourceRoot ($unit + '.pas')
  if (-not (Test-Path -LiteralPath $file)) { throw "Missing source: $file" }
  $name = Split-Path -Leaf $unit
  $dcu = Join-Path $OutDir "$name.dcu"

  $dccArgs = @(
    ('-N' + $OutDir)
    ('-I' + $unitPath)
    ('-U' + $unitPath)
    ('-R' + $resPath)
  ) + $flags + $defines
  Push-Location (Split-Path -Parent $file)
  try {
    $log = & $Dcc32 @dccArgs "$name.pas" 2>&1 | Out-String
    $code = $LASTEXITCODE
  }
  finally { Pop-Location }

  $errors = @($log -split "`r?`n" | Where-Object { $_ -match '^(Error|Fatal) E\d+|\(\d+\) (Error|Fatal): ' })
  if ($code -ne 0 -or $errors.Count -gt 0 -or -not (Test-Path -LiteralPath $dcu)) {
    Write-Output (($log -split "`r?`n" | Select-Object -Last 15) -join "`n")
  }
  $summary.Add([pscustomobject]@{
      Item = $name; Kind = 'unit'; Built = (Test-Path -LiteralPath $dcu)
      ExitCode = $code; Errors = $errors.Count; Size = (Get-Item -LiteralPath $dcu -ErrorAction SilentlyContinue).Length
    })
}

if (-not $UnitsOnly) {
  foreach ($proj in $Projects) {
    $file = Join-Path $SourceRoot $proj
    if (-not (Test-Path -LiteralPath $file)) { throw "Missing project: $file" }
    $name = [IO.Path]::GetFileNameWithoutExtension($proj)
    $dll = Join-Path $OutDir "$name.dll"

    $dccArgs = @(
      ('-E' + $OutDir)
      ('-N' + $OutDir)
      ('-I' + $unitPath)
      ('-U' + $unitPath)
      ('-R' + $resPath)
    ) + $flags + $defines
    Push-Location (Split-Path -Parent $file)
    try {
      $log = & $Dcc32 @dccArgs ([IO.Path]::GetFileName($proj)) 2>&1 | Out-String
      $code = $LASTEXITCODE
    }
    finally { Pop-Location }

    $errors = @($log -split "`r?`n" | Where-Object { $_ -match '^(Error|Fatal) E\d+|\(\d+\) (Error|Fatal): ' })
    if ($code -ne 0 -or $errors.Count -gt 0 -or -not (Test-Path -LiteralPath $dll)) {
      Write-Output (($log -split "`r?`n" | Select-Object -Last 15) -join "`n")
    }
    $summary.Add([pscustomobject]@{
        Item = $name; Kind = 'dll'; Built = (Test-Path -LiteralPath $dll)
        ExitCode = $code; Errors = $errors.Count; Size = (Get-Item -LiteralPath $dll -ErrorAction SilentlyContinue).Length
      })
  }
}

Write-Output ''
$summary | Format-Table Item, Kind, Built, ExitCode, Errors, Size -AutoSize | Out-String -Width 80

$failed = @($summary | Where-Object { -not $_.Built -or $_.Errors -gt 0 -or $_.ExitCode -ne 0 })
if ($failed.Count -gt 0) { exit 1 }
