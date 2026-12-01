# Run-ModernApi.ps1
#
# Builds tests/compat/modern-api/ModernApiTest.cpp against the rebuilt rtl.lib
# (no runtime packages) and runs it: the modernisation's new units - Utf8Mode,
# ShellScaling, DwmApi, WindowsEx, UxTheme - are in no Borland binary, so a
# PASS means those units, their regenerated headers and the rebuilt static
# library all agree and work on this machine.
#
# Example:
#   .\Run-ModernApi.ps1 -LibDir ..\..\work\p1\libs\lib -HppDir ..\..\work\p1\libs\hpp

param(
  [string]$LibDir,
  [string]$HppDir,
  [string]$OutDir,
  [string]$BcbRoot = 'C:\Program Files (x86)\Borland\CBuilder6',
  [string]$Bcc32
)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSScriptRoot))
if (-not $LibDir) { $LibDir = Join-Path $repoRoot 'work\p1\libs\lib' }
if (-not $HppDir) { $HppDir = Join-Path $repoRoot 'work\p1\libs\hpp' }
if (-not $OutDir) { $OutDir = Join-Path $repoRoot 'work\p1\modern-api' }
if (-not $Bcc32) { $Bcc32 = Join-Path $BcbRoot 'Bin\bcc32.exe' }
foreach ($p in @($LibDir, $HppDir, $Bcc32)) {
  if (-not (Test-Path -LiteralPath $p)) { throw "Missing $p" }
}
if (-not (Test-Path -LiteralPath $OutDir)) { New-Item -ItemType Directory -Path $OutDir -Force | Out-Null }

$src = Join-Path $PSScriptRoot 'ModernApiTest.cpp'
$exe = Join-Path $OutDir 'ModernApiTest.exe'
$includeDir = Join-Path $BcbRoot 'Include\vcl'
$bcbLib = Join-Path $BcbRoot 'Lib\Release'

Push-Location $OutDir
try {
  $log = & $Bcc32 "-I$HppDir" "-I$includeDir" "-L$LibDir" "-L$bcbLib" "-E$OutDir" $src 'rtl.lib' 2>&1 | Out-String
  $code = $LASTEXITCODE
}
finally { Pop-Location }
Write-Output $log
if ($code -ne 0 -or -not (Test-Path -LiteralPath $exe)) { throw "bcc32 failed ($code)" }

foreach ($d in @('cc3260.dll', 'cc3260mt.dll', 'bcbmm.dll', 'borlndmm.dll')) {
  $from = Join-Path $BcbRoot "Bin\$d"
  if (Test-Path -LiteralPath $from) { Copy-Item -LiteralPath $from $OutDir -Force }
}

$run = & $exe 2>&1 | Out-String
Write-Output $run
if ($run -notmatch 'PASS') { throw 'ModernApiTest did not pass' }
