# Test-Headers.ps1
#
# Compiles every .hpp Build-StaticLibs.ps1 generated, on its own, with the
# C++Builder 6 compiler: a generated header that does not compile is not a
# header a C++ project can use.
#
# Three headers are expected to fail: UxTheme.hpp, DwmApi.hpp and Windowsex.hpp
# name Windows SDK types that are newer than the ones C++Builder 6 ships
# (DTTOPTS, BP_PAINTPARAMS, TOUCHINPUT, ...), so dcc32 only emits typedefs and
# not the types. -Known lists them; they do not fail the run, anything else
# does.
#
# Example:
#   .\Test-Headers.ps1 -HppDir ..\..\work\p1\libs\hpp
#   .\Test-Headers.ps1 -HppDir ..\..\work\p1\libs\hpp -Known ''

param(
  [string]$HppDir,
  [string]$WorkDir,
  [string]$BcbRoot = 'C:\Program Files (x86)\Borland\CBuilder6',
  [string]$Bcc32,
  [string[]]$Known = @('UxTheme.hpp', 'DwmApi.hpp', 'Windowsex.hpp')
)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSScriptRoot))
if (-not $HppDir) { $HppDir = Join-Path $repoRoot 'work\p1\libs\hpp' }
if (-not $WorkDir) { $WorkDir = Join-Path $repoRoot 'work\p1\headers' }
if (-not $Bcc32) { $Bcc32 = Join-Path $BcbRoot 'Bin\bcc32.exe' }
foreach ($p in @($HppDir, $Bcc32)) {
  if (-not (Test-Path -LiteralPath $p)) { throw "Missing $p" }
}
if (-not (Test-Path -LiteralPath $WorkDir)) { New-Item -ItemType Directory -Path $WorkDir -Force | Out-Null }

$includeDir = Join-Path $BcbRoot 'Include\vcl'
$knownKeys = @{}
foreach ($k in $Known) { if ($k) { $knownKeys[$k.ToLowerInvariant()] = $true } }

$rows = New-Object System.Collections.Generic.List[object]
foreach ($h in (Get-ChildItem -LiteralPath $HppDir -Filter '*.hpp' -File)) {
  $name = $h.Name
  $cpp = Join-Path $WorkDir 'test.cpp'
  $obj = Join-Path $WorkDir 'test.obj'
  if (Test-Path -LiteralPath $obj) { Remove-Item -LiteralPath $obj -Force }
  $text = '#include <windows.h>' + [Environment]::NewLine +
    ('#include "' + $name + '"') + [Environment]::NewLine + 'int main(){return 0;}'
  Set-Content -LiteralPath $cpp -Value $text -Encoding ASCII
  $log = & $Bcc32 '-c' ("-I" + $HppDir) ("-I" + $includeDir) ("-o" + $WorkDir) $cpp 2>&1 | Out-String
  $errors = @($log -split "`r?`n" | Where-Object { $_ -match '^(Error|Fatal) E\d+|\(\d+\) (Error|Fatal): ' })
  $first = if ($errors.Count -gt 0) { ($errors[0] -replace '^(Error|Fatal) E\d+|\(\d+\) (Error|Fatal): ', '') } else { '' }
  $rows.Add([pscustomobject]@{
      Header = $name
      Ok = ($errors.Count -eq 0)
      Known = $knownKeys.ContainsKey($name.ToLowerInvariant())
      Errors = $errors.Count
      First = $first
    })
}

$failed = @($rows | Where-Object { -not $_.Ok })
$unexpected = @($failed | Where-Object { -not $_.Known })

Write-Output ("headers: {0}  compile: {1}  fail: {2}  known: {3}  unexpected: {4}" -f
  $rows.Count,
  @($rows | Where-Object Ok).Count,
  $failed.Count,
  @($failed | Where-Object Known).Count,
  $unexpected.Count)
if ($failed.Count -gt 0) {
  Write-Output ''
  $failed | Sort-Object Known, Header |
    Format-Table Header, Known, Errors, First -AutoSize | Out-String -Width 160 | Write-Output
}
if ($unexpected.Count -gt 0) { exit 1 }