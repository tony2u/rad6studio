# Run-VclModern.ps1
#
# Builds tests/compat/vcl-modern as a normal C++Builder 6 VCL application
# against the rebuilt headers, the rebuilt packages (.bpi) and the rebuilt
# runtime BPLs, runs it, and reads the results.txt the form writes.
#
# It is the application-level check: TForm/TControl/TLabel come from the
# rebuilt vcl60.bpl, UTF8Encode/UTF8Decode from the rebuilt System, and
# Themes::ThemeServices from the unit only the rebuilt VCL exports.
#
# Example:
#   .\Run-VclModern.ps1
#   .\Run-VclModern.ps1 -HppDir ..\..\work\p1\libs\hpp -LibDir ..\..\work\p1\libs\lib `
#                       -BplDir ..\..\work\p1\build -Borlndmm ..\..\work\p1\extra\borlndmm.dll

param(
  [string]$HppDir,
  [string]$LibDir,
  [string]$BpiDir,
  [string]$BplDir,
  [string]$Borlndmm,
  [string]$OutDir,
  [string]$BcbRoot = 'C:\Program Files (x86)\Borland\CBuilder6'
)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSScriptRoot))
if (-not $HppDir) { $HppDir = Join-Path $repoRoot 'work\p1\libs\hpp' }
if (-not $LibDir) { $LibDir = Join-Path $repoRoot 'work\p1\libs\lib' }
if (-not $BpiDir) { $BpiDir = Join-Path $repoRoot 'work\p1\libs\bpi' }
if (-not $BplDir) { $BplDir = Join-Path $repoRoot 'work\p1\build' }
if (-not $Borlndmm) { $Borlndmm = Join-Path $repoRoot 'work\p1\extra\borlndmm.dll' }
if (-not $OutDir) { $OutDir = Join-Path $repoRoot 'work\p1\vcl-modern' }
foreach ($p in @($HppDir, $LibDir, $BpiDir, $BplDir, $Borlndmm)) {
  if (-not (Test-Path -LiteralPath $p)) { throw "Missing $p" }
}
if (Test-Path -LiteralPath $OutDir) { Remove-Item -LiteralPath $OutDir -Recurse -Force }
New-Item -ItemType Directory -Path $OutDir -Force | Out-Null
$OutDir = (Resolve-Path -LiteralPath $OutDir).Path

# the sources and the .bpr with the rebuilt directories filled in
foreach ($f in @('Project1.cpp', 'Project1.res', 'Unit1.cpp', 'Unit1.h', 'Unit1.dfm')) {
  Copy-Item -LiteralPath (Join-Path $PSScriptRoot $f) $OutDir -Force
}
$template = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'VclModern.bpr.in') -Raw
$bpr = $template.Replace('@HPP@', $HppDir).Replace('@LIB@', $LibDir).Replace('@BPI@', $BpiDir)
Set-Content -LiteralPath (Join-Path $OutDir 'VclModern.bpr') -Value $bpr -Encoding ASCII

$bin = Join-Path $BcbRoot 'Bin'
# Borland's make cannot handle paths with spaces: it gets the 8.3 name
$fso = New-Object -ComObject Scripting.FileSystemObject
$bcbShort = $fso.GetFolder($BcbRoot).ShortPath
$env:BCB = $bcbShort

Push-Location $OutDir
try {
  $log = & (Join-Path $bin 'bpr2mak.exe') 'VclModern.bpr' 2>&1 | Out-String
  if ($LASTEXITCODE -ne 0) { Write-Output $log; throw "bpr2mak failed ($LASTEXITCODE)" }
  $log = & (Join-Path $bin 'make.exe') '-f' 'VclModern.mak' 2>&1 | Out-String
  $code = $LASTEXITCODE
}
finally { Pop-Location }
Write-Output $log
if ($code -ne 0 -or -not (Test-Path -LiteralPath (Join-Path $OutDir 'VclModern.exe'))) {
  throw "make failed ($code)"
}

# run it with the rebuilt runtime: the five BPLs and the FastMM4 borlndmm next
# to the program, so Windows resolves them first
$run = Join-Path $OutDir 'run'
New-Item -ItemType Directory -Path $run -Force | Out-Null
Copy-Item -LiteralPath (Join-Path $OutDir 'VclModern.exe') $run -Force
foreach ($p in 'rtl', 'vcl', 'dbrtl', 'vcldb', 'vclx') {
  $bpl = Get-ChildItem -LiteralPath $BplDir -Recurse -Filter "${p}60.bpl" -File | Select-Object -First 1
  if (-not $bpl) { throw "No $p`60.bpl under $BplDir" }
  Copy-Item -LiteralPath $bpl.FullName $run -Force
}
Copy-Item -LiteralPath $Borlndmm (Join-Path $run 'borlndmm.dll') -Force
foreach ($d in @('cc3260.dll', 'cc3260mt.dll', 'bcbmm.dll')) {
  $from = Join-Path $bin $d
  if (Test-Path -LiteralPath $from) { Copy-Item -LiteralPath $from $run -Force }
}

$proc = Start-Process -FilePath (Join-Path $run 'VclModern.exe') -WorkingDirectory $run -PassThru
if (-not $proc.WaitForExit(30000)) { Stop-Process -Id $proc.Id -Force; throw 'the test program did not end' }

$results = Join-Path $run 'results.txt'
if (-not (Test-Path -LiteralPath $results)) { throw "No results.txt (exit $($proc.ExitCode))" }
$text = Get-Content -LiteralPath $results -Raw
Write-Output $text
if ($text -notmatch 'PASS') { exit 1 }