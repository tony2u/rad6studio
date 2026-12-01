# Merge-D6ToBCB6.ps1
#
# Builds a BCB6 source tree with d6studio's modernisation applied:
#   base   = d6studio\work\orig\Source        (Delphi 6 original)
#   ours   = CBuilder6\Source\vcl            (BCB6 U4 source)
#   theirs = d6studio\work\src\Source         (d6studio's modernised D6 source)
#
# For every unit the D6 patch changes, git merge-file does a 3-way merge into
# <OutDir>\<unit>. For the new units it copies d6studio's source. A conflict is
# reported in merge-report.csv and left in the file with conflict markers.
#
# This is a Phase 0/1 tool: it does not touch any installed file.

param(
  [Parameter(Mandatory = $true)][string]$OutDir,
  [string]$RepoRoot = (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)),
  [string]$D6Work = 'D:\Soft\DevTools\Cpp\Merge\d6studio\work',
  [string]$BcbSource = 'C:\Program Files (x86)\Borland\CBuilder6\Source\vcl'
)

$ErrorActionPreference = 'Stop'
if (-not (Test-Path -LiteralPath $OutDir)) { New-Item -ItemType Directory -Path $OutDir -Force | Out-Null }

$baseRoot = Join-Path $D6Work 'orig\Source'
$theirRoot = Join-Path $D6Work 'src\Source'
if (-not (Test-Path $baseRoot)) { throw "Missing $baseRoot" }
if (-not (Test-Path $theirRoot)) { throw "Missing $theirRoot" }

# index both source trees by file name (case-insensitive)
function Index-Tree([string]$root) {
  $h = @{}
  Get-ChildItem -LiteralPath $root -Recurse -File | ForEach-Object {
    $k = $_.Name.ToLowerInvariant()
    if (-not $h.ContainsKey($k)) { $h[$k] = $_.FullName }
  }
  return $h
}
$baseIndex = Index-Tree $baseRoot
$theirIndex = Index-Tree $theirRoot
$oursIndex = Index-Tree $BcbSource

$report = New-Object System.Collections.Generic.List[object]

# --- changed units: 3-way merge ------------------------------------------
$deltaDir = Join-Path $RepoRoot 'patch\Update2\Delta\Source'
$deltas = Get-ChildItem -LiteralPath $deltaDir -Recurse -File -Filter '*.delta'
foreach ($d in $deltas) {
  $name = $d.Name.Substring(0, $d.Name.Length - '.delta'.Length)   # e.g. Classes.pas
  $key = $name.ToLowerInvariant()
  $outFile = Join-Path $OutDir $name
  if ($key -eq 'getmem.inc') {
    if ($theirIndex.ContainsKey($key)) {
      Copy-Item $theirIndex[$key] $outFile -Force
      $report.Add([pscustomobject]@{ Unit = $name; Kind = 'copy'; Conflicts = 0 })
    } else {
      $report.Add([pscustomobject]@{ Unit = $name; Kind = 'missing-theirs'; Conflicts = -1 })
    }
    continue
  }
  if (-not $baseIndex.ContainsKey($key) -or -not $theirIndex.ContainsKey($key) -or -not $oursIndex.ContainsKey($key)) {
    $report.Add([pscustomobject]@{ Unit = $name; Kind = 'missing'; Conflicts = -1 })
    continue
  }
  Copy-Item $oursIndex[$key] $outFile -Force
  & git merge-file --diff3 $outFile $baseIndex[$key] $theirIndex[$key]
  $conflicts = $LASTEXITCODE
  $report.Add([pscustomobject]@{ Unit = $name; Kind = 'merge'; Conflicts = $conflicts })
}

# --- new units: copy ------------------------------------------------------
$newDir = Join-Path $RepoRoot 'patch\Update2\New\Source'
$newLib = Join-Path $RepoRoot 'patch\Update2\New\Lib'
foreach ($f in (Get-ChildItem -LiteralPath $newDir -Recurse -File)) {
  $key = $f.Name.ToLowerInvariant()
  $outFile = Join-Path $OutDir $f.Name
  if ($f.Extension -in '.res', '.RES') { Copy-Item $f.FullName $outFile -Force; continue }
  if ($theirIndex.ContainsKey($key)) {
    Copy-Item $theirIndex[$key] $outFile -Force
    $report.Add([pscustomobject]@{ Unit = $f.Name; Kind = 'new'; Conflicts = 0 })
  } else {
    Copy-Item $f.FullName $outFile -Force
    $report.Add([pscustomobject]@{ Unit = $f.Name; Kind = 'new-from-patch'; Conflicts = 0 })
  }
}
# the .res files the new .pas units link (ModernMan.res, ModernManUtf8.res)
if (Test-Path $newLib) {
  foreach ($r in Get-ChildItem $newLib -Filter '*.res' -File) {
    Copy-Item $r.FullName (Join-Path $OutDir $r.Name) -Force
  }
}

# --- BCB6 fixup: Borland's export ordinals in borlndmm.dll -----------------
# cgdide60.bpl imports BORLNDMM.DLL by ordinal - ordinal 2 is GetAllocMemCount -
# where Delphi 6's modules import by name only, so for BCB6 the names alone are
# not enough. The Delphi linker gives the exports their ordinals in the reverse
# order of the exports clause, so Borland's twelve appear in reverse and the
# three exports FastMM4's borlndmm.dll adds come first, above Borland's 1..12.
$mmDpr = Join-Path $OutDir 'borlndmm.dpr'
if (Test-Path -LiteralPath $mmDpr) {
  $exports = @'
{ The exports are in Borland's ordinals, and by name as well: cgdide60.bpl,
  for one, imports BORLNDMM.DLL by ordinal (ordinal 2 is GetAllocMemCount), so
  the names alone are not enough. The Delphi linker gives the exports the
  ordinals in the reverse order of this list, so Borland's twelve exports are
  listed in reverse - HeapAddRef is 12 ... GetAllocMemSize is 1 - and the three
  exports FastMM4's borlndmm.dll adds come first, above Borland's 12. }
exports
  SysAllocMem name '@Borlndmm@SysAllocMem$qqri',
  SysRegisterExpectedMemoryLeak name '@Borlndmm@SysRegisterExpectedMemoryLeak$qqrpi',
  SysUnregisterExpectedMemoryLeak name '@Borlndmm@SysUnregisterExpectedMemoryLeak$qqrpi',
  HeapAddRef name '@Borlndmm@HeapAddRef$qqrv',
  HeapRelease name '@Borlndmm@HeapRelease$qqrv',
  SysGetMem name '@Borlndmm@SysGetMem$qqri',
  SysFreeMem name '@Borlndmm@SysFreeMem$qqrpv',
  SysReallocMem name '@Borlndmm@SysReallocMem$qqrpvi',
  GetMemory,
  FreeMemory,
  ReallocMemory,
  DumpBlocks,
  GetHeapStatus,
  GetAllocMemCount,
  GetAllocMemSize;
'@
  $text = Get-Content -LiteralPath $mmDpr -Raw
  # keep the file's line endings and its end: Set-Content would add a final
  # newline and the here-string has LF where the source has CRLF
  $nl = if ($text.Contains("`r`n")) { "`r`n" } else { "`n" }
  $block = $exports.TrimEnd() -replace "`r?`n", $nl
  $fixed = [regex]::Replace($text, '(?s)exports\r?\n.*?;', $block)
  if ($fixed -eq $text) { throw "borlndmm.dpr: no exports clause to fix" }
  [IO.File]::WriteAllText($mmDpr, $fixed, [Text.Encoding]::ASCII)
}

$report | Export-Csv -LiteralPath (Join-Path $OutDir 'merge-report.csv') -Encoding UTF8
$conflicted = @($report | Where-Object { $_.Conflicts -gt 0 })
Write-Output ("merged {0} files; conflicts in {1}" -f $report.Count, $conflicted.Count)
$report | Group-Object Kind | Select-Object Count, Name | Format-Table -AutoSize
if ($conflicted.Count -gt 0) {
  Write-Output 'conflicts:'
  $conflicted | ForEach-Object { "  $($_.Unit): $($_.Conflicts)" }
}
