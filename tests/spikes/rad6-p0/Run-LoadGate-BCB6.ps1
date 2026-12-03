# Run-LoadGate-BCB6.ps1
#
# Phase 0 gate: load every BCB6 package (the IDE/design packages in Bin and the
# runtime/third-party packages in SysWOW64) once against Borland's runtime BPLs
# and once against the rebuilt ones. A package that loads with the originals but
# not with the rebuild is a regression.
#
# The host exe is copied into each package directory: LoadPkgs.exe imports
# rtl60/vcl60 itself, and Windows resolves a package's dependencies from the
# executable's directory first. That makes "baseline" and "rebuilt" actually
# test what they say.

param(
  [Parameter(Mandatory = $true)][string]$RebuiltDir,
  [Parameter(Mandatory = $true)][string]$OutDir,
  [string]$DelphiBin = 'C:\Program Files (x86)\Borland\CBuilder6\Bin',
  [string]$RuntimeBplDir = "$env:WINDIR\SysWOW64",
  [string]$Dcc32 = 'C:\Program Files (x86)\Borland\CBuilder6\Bin\dcc32.exe',
  # the modernised RTL's memory manager is FastMM4, so the rebuilt packages need
  # the FastMM4-based borlndmm.dll (tools/pkg, Build-ExtraUnits.ps1): with
  # Borland's memory manager, blocks the RTL's FastMM4 handed out reach a
  # different heap and designide60.bpl dies in its initialization.
  [string]$RebuiltBorlndmm = '',
  [int]$TimeoutSec = 60
)

$ErrorActionPreference = 'Stop'
$here = $PSScriptRoot
$testsRoot = Split-Path -Parent (Split-Path -Parent $here)
$dpr = Join-Path $testsRoot 'compat\LoadPkgs.dpr'
if (-not (Test-Path -LiteralPath $dpr)) { throw "Missing $dpr" }

$delphiRoot = Split-Path -Parent $DelphiBin

# cgdide60.bpl imports BORLNDMM.DLL by ordinal 2; without the right
# borlndmm.dll next to the host Windows resolves a different one and the load
# fails with "procedure entry point not found" (127). The design packages also
# use bcbmm.dll. Copy the BCB6 versions into every test directory.
$supportDlls = @('borlndmm.dll', 'bcbmm.dll', 'cc3260.dll', 'cc3260mt.dll')

function Prepare-Dir([string]$dir, [string[]]$runtimeBpls) {
  if (Test-Path -LiteralPath $dir) { Remove-Item -LiteralPath $dir -Recurse -Force }
  New-Item -ItemType Directory -Path $dir -Force | Out-Null
  Copy-Item "$DelphiBin\*.bpl" $dir -Force
  foreach ($p in $runtimeBpls) { Copy-Item $p $dir -Force }
  foreach ($d in $supportDlls) {
    $src = Join-Path $DelphiBin $d
    if (Test-Path -LiteralPath $src) { Copy-Item $src $dir -Force }
  }
}

function Invoke-Package {
  param([string]$dir, [string]$exe, [string]$bpl, [string]$logPath)

  if (Test-Path -LiteralPath $logPath) { Remove-Item -LiteralPath $logPath -Force }

  $psi = New-Object System.Diagnostics.ProcessStartInfo
  $psi.FileName = $exe
  $psi.Arguments = '/log="' + $logPath + '" "' + $bpl + '"'
  $psi.WorkingDirectory = $dir
  $psi.UseShellExecute = $false
  $psi.RedirectStandardOutput = $true
  $psi.RedirectStandardError = $true
  $psi.CreateNoWindow = $true
  $psi.EnvironmentVariables['DELPHI'] = $delphiRoot

  $sw = [Diagnostics.Stopwatch]::StartNew()
  $proc = [System.Diagnostics.Process]::Start($psi)
  $timedOut = -not $proc.WaitForExit($TimeoutSec * 1000)
  if ($timedOut) {
    try { $proc.Kill() } catch { }
    try { $proc.WaitForExit(5000) | Out-Null } catch { }
  }
  $sw.Stop()

  $exitCode = if ($timedOut) { -1 } else { $proc.ExitCode }
  $log = ''
  if (Test-Path -LiteralPath $logPath) { $log = Get-Content -LiteralPath $logPath -Raw }
  $notes = ''
  if (-not $log) {
    if ($timedOut) { $notes = 'timed out and wrote no log' }
    elseif ($exitCode -ne 0) { $notes = 'died before writing a log' }
  }
  if ($timedOut) { $notes = 'TIMEOUT after ' + [int]($sw.Elapsed.TotalSeconds) + 's' }
  $status = if ($timedOut) { 'TIMEOUT' } elseif ($exitCode -eq 0) { 'OK' } else { 'FAIL' }

  return [pscustomobject]@{
    Status = $status; ExitCode = $exitCode; DurationMs = [int]$sw.Elapsed.TotalMilliseconds
    Log = $log; Notes = $notes
  }
}

function Get-KeyLine([string]$log) {
  if (-not $log) { return '' }
  $lines = $log -split "`r?`n" | Where-Object { $_.Trim() -ne '' }
  $fail = $lines |
    Where-Object { $_ -match '\bFAIL\b|TIMEOUT|module could not be found|not be loaded' } |
    Select-Object -First 1
  if (-not $fail) { $fail = ($lines | Select-Object -Last 2) -join ' | ' }
  return (($fail -replace '^\d{4}-\d\d-\d\d \d\d:\d\d:\d\d\.\d{3}\s*', '') -replace '\s+', ' ')
}

$logsDir = Join-Path $OutDir 'logs'
foreach ($d in @($OutDir, $logsDir)) {
  if (-not (Test-Path -LiteralPath $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
}
$OutDir = (Resolve-Path -LiteralPath $OutDir).Path
$logsDir = Join-Path $OutDir 'logs'

# --- build the host -------------------------------------------------------
$work = Join-Path $OutDir 'host'
if (Test-Path -LiteralPath $work) { Remove-Item -LiteralPath $work -Recurse -Force }
New-Item -ItemType Directory -Path $work -Force | Out-Null

Push-Location $work
try {
  $buildLog = & $Dcc32 -Q '-LUrtl;vcl' "-E$work" "-N$work" "-U$work" $dpr 2>&1 | Out-String
}
finally {
  Pop-Location
}
$hostExe = Join-Path $work 'LoadPkgs.exe'
if (-not (Test-Path -LiteralPath $hostExe)) {
  Write-Output $buildLog
  throw "Failed to build $hostExe"
}

# --- package list ---------------------------------------------------------
$runtimeNames = @('rtl60.bpl', 'vcl60.bpl', 'dbrtl60.bpl', 'vcldb60.bpl', 'vclx60.bpl')
$names = @()
$names += Get-ChildItem "$DelphiBin\*.bpl" -File | Select-Object -ExpandProperty Name
$names += Get-ChildItem "$RuntimeBplDir\*60.bpl" -File | Select-Object -ExpandProperty Name
# The five runtime packages are already loaded as dependencies of the host;
# loading them again by their original path is a duplicate-package error, not a
# gate result.
$names = $names | Sort-Object -Unique |
  Where-Object { $_ -ne 'LoadPkgs.exe' -and $runtimeNames -notcontains $_ }
if (@($names).Count -eq 0) { throw 'No packages selected' }
$rebuilt = @(Get-ChildItem (Join-Path $RebuiltDir '*\*60.bpl') -File |
  Select-Object -ExpandProperty FullName)
if ($rebuilt.Count -eq 0) { throw "No rebuilt BPLs under $RebuiltDir" }

$baseDir = Join-Path $OutDir 'baseline'
$stock = @($runtimeNames | ForEach-Object { Join-Path $RuntimeBplDir $_ })
Prepare-Dir $baseDir $stock
Copy-Item $hostExe $baseDir -Force

$newDir = Join-Path $OutDir 'rebuilt'
$rebuiltByName = @{}
foreach ($r in $rebuilt) { $rebuiltByName[[IO.Path]::GetFileName($r).ToLowerInvariant()] = $r }
$candidate = @()
foreach ($n in $runtimeNames) {
  if ($rebuiltByName.ContainsKey($n.ToLowerInvariant())) { $candidate += $rebuiltByName[$n.ToLowerInvariant()] }
  else { $candidate += (Join-Path $RuntimeBplDir $n) }
}
Prepare-Dir $newDir $candidate
Copy-Item $hostExe $newDir -Force
if ($RebuiltBorlndmm) {
  if (-not (Test-Path -LiteralPath $RebuiltBorlndmm)) { throw "Missing $RebuiltBorlndmm" }
  Copy-Item -LiteralPath $RebuiltBorlndmm (Join-Path $newDir 'borlndmm.dll') -Force
}

Write-Output "host: $hostExe"
Write-Output ("baseline runtime: " + (($stock | ForEach-Object { [IO.Path]::GetFileName($_) }) -join ', '))
Write-Output ("rebuilt runtime:  " + (($candidate | ForEach-Object { [IO.Path]::GetFileName($_) }) -join ', '))
Write-Output ("packages: " + $names.Count)
Write-Output ''

$rows = New-Object System.Collections.Generic.List[object]
foreach ($n in $names) {
  $src = if (Test-Path (Join-Path $DelphiBin $n)) { Join-Path $DelphiBin $n } else { Join-Path $RuntimeBplDir $n }
  $a = Invoke-Package $baseDir (Join-Path $baseDir 'LoadPkgs.exe') $src (Join-Path $logsDir "base-$n.log")
  $b = Invoke-Package $newDir (Join-Path $newDir 'LoadPkgs.exe') $src (Join-Path $logsDir "new-$n.log")

  $verdict =
    if ($a.Status -eq 'OK' -and $b.Status -eq 'OK') { 'same-ok' }
    elseif ($a.Status -ne 'OK' -and $b.Status -ne 'OK') { 'same-fail' }
    elseif ($a.Status -eq 'OK') { 'REGRESSION' }
    else { 'improved' }

  $bDetail = Get-KeyLine $b.Log
  if ($b.Log -match 'done:\s*1 ok,\s*0 failed') {
    $bDetail = "loaded, then process exit $($b.ExitCode); $bDetail"
  }
  $aDetail = Get-KeyLine $a.Log
  if ($a.Log -match 'done:\s*1 ok,\s*0 failed') {
    $aDetail = "loaded, then process exit $($a.ExitCode); $aDetail"
  }

  $rows.Add([pscustomobject]@{
      Package = $n; Baseline = $a.Status; Rebuilt = $b.Status; Verdict = $verdict
      BaseExit = $a.ExitCode; NewExit = $b.ExitCode
      BaseMs = $a.DurationMs; NewMs = $b.DurationMs
      Detail = $(if ($verdict -eq 'REGRESSION' -or $verdict -eq 'improved') {
                   (($b.Notes + ' ' + $bDetail).Trim())
                 } elseif ($verdict -eq 'same-fail') {
                   (($bDetail + ' | baseline: ' + $aDetail).Trim())
                 } else { '' })
    })
}

$rows | Select-Object Package, Baseline, Rebuilt, Verdict, Detail |
  Format-Table -AutoSize | Out-String -Width 180 | Write-Output
$rows | Export-Csv -LiteralPath (Join-Path $OutDir 'load-gate.csv') -Encoding UTF8

# keep the exact loader/exception text, so "procedure entry point not found"
# can be tied to a package without reading 126 per-package logs
$rows | Where-Object { $_.Verdict -ne 'same-ok' } |
  ForEach-Object { "{0}`t{1}`t{2}`t{3}" -f $_.Package, $_.Baseline, $_.Rebuilt, $_.Detail } |
  Set-Content -LiteralPath (Join-Path $OutDir 'failures.txt') -Encoding UTF8

$regressions = @($rows | Where-Object Verdict -EQ 'REGRESSION')
Write-Output ("packages: {0}  same-ok: {1}  same-fail: {2}  regressions: {3}" -f `
  $rows.Count,
  @($rows | Where-Object Verdict -EQ 'same-ok').Count,
  @($rows | Where-Object Verdict -EQ 'same-fail').Count,
  $regressions.Count)

if ($regressions.Count -gt 0) {
  Write-Output ''
  Write-Output 'regressions:'
  foreach ($r in $regressions) { Write-Output ("  {0}: {1}" -f $r.Package, $r.Detail) }
  exit 1
}
