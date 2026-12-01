# Apply-PatchBCB6.ps1
#
# Applies patch\Update4 (the payload Build-PatchBCB6.ps1 assembles) to a
# C++Builder 6 installation, and takes it out again:
#
#   Apply-PatchBCB6.ps1 -BcbRoot 'C:\Program Files (x86)\Borland\CBuilder6'
#   Apply-PatchBCB6.ps1 -BcbRoot ... -Restore
#   Apply-PatchBCB6.ps1 -BcbRoot ... -WhatIf
#
# Replaced files go to <BcbRoot>\RAD6Studio\backup\<path> before they are
# overwritten, and state.txt there remembers which files the patch added, so
# -Restore puts the installation back exactly. The manifest (sha256|size|path)
# is checked before anything is copied.
#
# Close bcb.exe first: it keeps .bpl, .dcu and .lib files open and the copy
# would fail half way.

param(
  [Parameter(Mandatory = $true)][string]$BcbRoot,
  [string]$PayloadDir,
  [string]$BackupDir,
  # where System\<name> goes: the 32-bit system folder C++Builder 6 keeps its
  # run-time packages in
  [string]$SystemDir,
  [switch]$Restore,
  [switch]$WhatIf,
  [switch]$Force
)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
if (-not $PayloadDir) { $PayloadDir = Join-Path $repoRoot 'patch\Update4' }
if (-not (Test-Path -LiteralPath $BcbRoot)) { throw "Missing $BcbRoot" }
$BcbRoot = (Resolve-Path -LiteralPath $BcbRoot).Path
if (-not $BackupDir) { $BackupDir = Join-Path $BcbRoot 'RAD6Studio\backup' }
if (-not $SystemDir) { $SystemDir = Join-Path $env:WINDIR 'SysWOW64' }

# System\rtl60.bpl is not below the C++Builder 6 folder: it goes to the 32-bit
# system folder
function Get-Target([string]$rel) {
  if ($rel -like 'System\*') { return (Join-Path $SystemDir $rel.Substring(7)) }
  return (Join-Path $BcbRoot $rel)
}
$stateFile = Join-Path $BackupDir 'state.txt'

if (-not $Restore) {
  $manifest = Join-Path $PayloadDir 'manifest.txt'
  if (-not (Test-Path -LiteralPath $manifest)) { throw "Missing $manifest - run Build-PatchBCB6.ps1" }
  if (-not $Force) {
    $running = @(Get-Process -Name bcb -ErrorAction SilentlyContinue)
    if ($running.Count -gt 0) { throw 'bcb.exe is running; close the IDE first (or -Force)' }
  }

  $entries = @(Get-Content -LiteralPath $manifest | Where-Object { $_ -match '\|' } | ForEach-Object {
      $p = $_ -split '\|'
      [pscustomobject]@{ Sha = $p[0]; Size = [int]$p[1]; Path = $p[2] }
    })

  # check every source file against the manifest before touching the install
  foreach ($e in $entries) {
    $src = Join-Path (Join-Path $PayloadDir 'Files') $e.Path
    if (-not (Test-Path -LiteralPath $src)) { throw "Payload file missing: $src" }
    if ((Get-FileHash -LiteralPath $src -Algorithm SHA256).Hash.ToLowerInvariant() -ne $e.Sha) {
      throw "Payload file does not match the manifest: $src"
    }
  }

  if (-not (Test-Path -LiteralPath $BackupDir)) { New-Item -ItemType Directory -Path $BackupDir -Force | Out-Null }
  $state = New-Object System.Collections.Generic.List[string]
  $replaced = 0; $added = 0
  foreach ($e in $entries) {
    $target = Get-Target $e.Path
    $src = Join-Path (Join-Path $PayloadDir 'Files') $e.Path
    $had = Test-Path -LiteralPath $target
    if ($WhatIf) {
      Write-Output ("{0} {1}" -f $(if ($had) { 'replace' } else { 'add    ' }), $e.Path)
      continue
    }
    $dir = Split-Path -Parent $target
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    if ($had) {
      $backup = Join-Path $BackupDir $e.Path
      if (-not (Test-Path -LiteralPath $backup)) {
        $bdir = Split-Path -Parent $backup
        if (-not (Test-Path -LiteralPath $bdir)) { New-Item -ItemType Directory -Path $bdir -Force | Out-Null }
        Copy-Item -LiteralPath $target -Destination $backup -Force
        $state.Add("replaced|$($e.Path)")
      }
      $replaced++
    }
    else {
      $state.Add("added|$($e.Path)")
      $added++
    }
    Copy-Item -LiteralPath $src -Destination $target -Force
  }
  if (-not $WhatIf) {
    $old = @()
    if (Test-Path -LiteralPath $stateFile) { $old = Get-Content -LiteralPath $stateFile }
    Set-Content -LiteralPath $stateFile -Value (@($old) + $state) -Encoding ASCII
    Copy-Item -LiteralPath $manifest (Join-Path $BackupDir 'installed-manifest.txt') -Force
    Write-Output ("applied: {0} files replaced, {1} added; backups in {2}" -f $replaced, $added, $BackupDir)
  }
  Write-Output 'Apply-PatchBCB6.ps1: done'
}
else {
  if (-not (Test-Path -LiteralPath $stateFile)) {
    Write-Output 'Nothing to restore: the patch was not applied (no state.txt).'
    Write-Output 'Apply-PatchBCB6.ps1: done'
    return
  }
  $restored = 0; $removed = 0
  $lines = @(Get-Content -LiteralPath $stateFile)
  foreach ($line in $lines) {
    $p = $line -split '\|', 2
    if ($p.Count -ne 2) { continue }
    $kind = $p[0]; $rel = $p[1]
    $target = Get-Target $rel
    if ($kind -eq 'replaced') {
      $backup = Join-Path $BackupDir $rel
      if (Test-Path -LiteralPath $backup) {
        if ($WhatIf) { Write-Output "restore $rel" } else { Copy-Item -LiteralPath $backup -Destination $target -Force; $restored++ }
      }
    }
    elseif ($kind -eq 'added') {
      if ($WhatIf) { Write-Output "remove  $rel" }
      elseif (Test-Path -LiteralPath $target) { Remove-Item -LiteralPath $target -Force; $removed++ }
    }
  }
  if (-not $WhatIf) {
    Write-Output ("restored: {0} files back, {1} removed" -f $restored, $removed)
    Write-Output 'state.txt and the backups are kept; delete them by hand if the installation is sold.'
  }
  Write-Output 'Apply-PatchBCB6.ps1: done'
}