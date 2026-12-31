<#
  Assembles the payload of RAD Studio's Setup (for C++Builder 6) and compiles it.

  RAD6Studio.iss installs what this script copies into installer\payload-bcb6 and
  lists in installer\payload-files-bcb6.iss: the IDE (RAD6Studio.exe and the DLLs
  beside it), its documents and default settings. The patch (patch\Update4) and
  its applier (tools\pkg\Apply-PatchBCB6.ps1) are copied as they are; Setup runs
  the applier at the end of the installation and with -Restore at uninstall.

  The IDE comes from a build made by tools\port\Build-IdeBCB6.ps1.

  Usage:  .\Make-InstallerBCB6.ps1 [-IdeDir <folder>] [-Cb6BuildExe <file>] [-BugReportExe <file>] [-MaterialDir <folder>] [-W11Dir <folder>] [-Compile] [-Iscc <ISCC.exe>]

  Without -Compile the payload is assembled only. The command-line build is
  built by tools\port\Build-CB6Build.ps1; without -Cb6BuildExe it is taken from
  work\cb6build\cb6build.exe.
#>
param(
  [string]$IdeDir = '',
  [string]$Cb6BuildExe = '',
  [string]$BugReportExe = '',
  [string]$MaterialDir = '',
  # the Windows 11 components' packages and units (W11Components.dpk and dclW11Components.dpk compiled)
  [string]$W11Dir = '',
  [switch]$Compile,
  [string]$Iscc = ''
)
$ErrorActionPreference = 'Stop'

$repo = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
if (-not $IdeDir) { $IdeDir = Join-Path $repo 'work\p2\ide' }
if (-not $Cb6BuildExe) { $Cb6BuildExe = Join-Path $repo 'work\cb6build\cb6build.exe' }
if (-not $BugReportExe) { $BugReportExe = Join-Path $repo 'work\bugreport\bugreport.exe' }
if (-not $MaterialDir) { $MaterialDir = Join-Path $repo 'work\material' }
if (-not $W11Dir) { $W11Dir = Join-Path $repo 'work\w11' }
$installer = Join-Path $repo 'installer'
$payload = Join-Path $installer 'payload-bcb6'

function Need([string]$Path, [string]$What) {
  if (-not (Test-Path -LiteralPath $Path)) { throw "$What not found: $Path" }
  Get-Item -LiteralPath $Path
}

function CopyTo([string]$From, [string]$ToDir, [string]$Name = '') {
  if ($Name -eq '') { $Name = Split-Path $From -Leaf }
  New-Item -ItemType Directory $ToDir -Force | Out-Null
  Copy-Item -LiteralPath $From -Destination (Join-Path $ToDir $Name) -Force
}

# ---- the payload ----
if (Test-Path -LiteralPath $payload) { Remove-Item -LiteralPath $payload -Recurse -Force }
New-Item -ItemType Directory $payload -Force | Out-Null
$bin = Join-Path $payload 'Bin'
$patch = Join-Path $payload 'patch'
$demos = Join-Path $payload 'Demos'
$androidsrc = Join-Path $payload 'Source\Android'
$androidinc = Join-Path $payload 'Include\Android'
foreach ($d in $bin, $patch, $demos, $androidsrc, $androidinc) { New-Item -ItemType Directory $d -Force | Out-Null }

# the IDE, with RAD Studio's name
$exePath = Join-Path $IdeDir 'RAD6Studio.exe'
if (-not (Test-Path -LiteralPath $exePath)) { $exePath = Join-Path $IdeDir 'D6Studio.exe' }
$exe = Need $exePath 'RAD6Studio.exe'
CopyTo $exe.FullName $bin 'RAD6Studio.exe'
$mapPath = Join-Path $IdeDir 'RAD6Studio.map'
if (-not (Test-Path -LiteralPath $mapPath)) { $mapPath = Join-Path $IdeDir 'D6Studio.map' }
if (Test-Path -LiteralPath $mapPath) { CopyTo $mapPath $bin 'RAD6Studio.map' }

# the command-line build, beside the IDE (it links the patched packages too), and Help | Create Bug Report's tool
$cb6 = Need $Cb6BuildExe 'cb6build.exe'
CopyTo $cb6.FullName $bin 'cb6build.exe'
$bug = Need $BugReportExe 'bugreport.exe'
CopyTo $bug.FullName $bin 'bugreport.exe'

# Scintilla and its license
CopyTo (Join-Path $repo 'scintilla\Scintilla.dll') $bin
CopyTo (Join-Path $repo 'scintilla\Lexilla.dll') $bin
CopyTo (Join-Path $repo 'scintilla\License.txt') $bin 'Scintilla-License.txt'

# the default settings (Setup keeps an installation's own D6Studio.ini)
CopyTo (Join-Path $repo 'source\D6Studio.default.ini') $bin 'D6Studio.ini'

# the UTF-8 compilers' manifests: Setup makes bcc32u8.exe beside bcc32.exe and dcc32u8.exe beside dcc32.exe
# (hard links, else copies)
CopyTo (Join-Path $installer 'static\bcc32u8.exe.manifest') $bin
CopyTo (Join-Path $installer 'static\dcc32u8.exe.manifest') $bin

# the documents
foreach ($d in @(
    @('README.md', 'README.md'),
    @('source\FEATURES.md', 'FEATURES.md'),
    @('source\ANDROID.md', 'ANDROID.md'),
    @('source\CB6BUILD.md', 'CB6BUILD.md'),
    @('RELEASE-NOTES-RAD6.md', 'RELEASE-NOTES.md'),
    @('patch\MODERNIZATION.md', 'MODERNIZATION.md'),
    @('source\THIRD-PARTY-NOTICES.md', 'THIRD-PARTY-NOTICES.md'),
    @('LICENSE.txt', 'LICENSE.txt'))) {
  $f = Join-Path $repo $d[0]
  if (Test-Path -LiteralPath $f) { CopyTo $f $bin $d[1] }
}

# the experts D6 Studio's Setup installs into Delphi 6: RAD Studio loads them
# as its design packages (View | AI Assistant, View | Git)
$experts = Join-Path $payload 'Projects\Bpl'
New-Item -ItemType Directory $experts -Force | Out-Null
foreach ($e in 'source\experts\aiharness\AiHarness.bpl', 'source\experts\git\GitExpert.bpl') {
  $f = Need (Join-Path $repo $e) (Split-Path $e -Leaf)
  CopyTo $f.FullName $experts
}
$f = Need (Join-Path $repo 'components\ImageCollection\dclImageCollection60.bpl') 'dclImageCollection60.bpl'
CopyTo $f.FullName $experts

# the Material controls: their run-time and design-time packages (MaterialControls.dpk, dclMaterialControls.dpk
# compiled for Windows) and the two units a Windows program uses, into Components\Android (the library path)
$w11units = Join-Path $payload 'Components\W11'
New-Item -ItemType Directory $w11units -Force | Out-Null
$androidcomponents = Join-Path $payload 'Components\Android'
New-Item -ItemType Directory $androidcomponents -Force | Out-Null
foreach ($n in 'MaterialControls60.bpl', 'MaterialControls.dcp', 'dclMaterialControls60.bpl', 'dclMaterialControls.dcp') {
  $f = Need (Join-Path $MaterialDir $n) $n
  CopyTo $f.FullName $experts
}
foreach ($n in 'MaterialRoles.dcu', 'MaterialCtrls.dcu') {
  $f = Join-Path (Join-Path $MaterialDir 'units') $n
  if (-not (Test-Path -LiteralPath $f)) { $f = Join-Path $MaterialDir $n }
  $f = Need $f $n
  CopyTo $f.FullName $androidcomponents
}

# the Windows 11 components: their run-time and design-time packages, and the units a Windows program uses,
# into Components\W11 (the library path)
foreach ($n in 'W11Components60.bpl', 'W11Components.dcp', 'dclW11Components60.bpl') {
  $f = Need (Join-Path $W11Dir $n) $n
  CopyTo $f.FullName $experts
}
$dcus = @(Get-ChildItem -LiteralPath $W11Dir -Filter '*.dcu' -File |
  Where-Object { $_.Name -like 'W11*.dcu' -and $_.Name -ne 'W11Components.dcu' })
if ($dcus.Count -lt 40) { throw "not a Windows 11 units folder (few .dcu): $W11Dir" }
foreach ($d in $dcus) { CopyTo $d.FullName $w11units }

# the Android runtime's units, into C++Builder 6's Source\Android (the compiler compiles them)
Get-ChildItem -LiteralPath (Join-Path $repo 'source\android\rtl') -File -Filter '*.pas' |
  ForEach-Object { CopyTo $_.FullName $androidsrc }

# the Android runtime's C++ headers (SdHppGen's Android.hpp and the units'), into C++Builder 6's Include\Android, so a
# C++ program's sources can include them (code insight and a reader)
Get-ChildItem -LiteralPath (Join-Path $repo 'Include\Android') -File -Filter '*.hpp' |
  ForEach-Object { CopyTo $_.FullName $androidinc }

# the demos, sources only, in Demos\RAD6Studio: a folder each - the Android programs of AndroidDemos.bpg, the C++
# Android demo, the modernized components' gallery and the OTA wizard's demo
$studioDemos = Join-Path $demos 'RAD6Studio'
$modernDemo = Join-Path $studioDemos 'ModernDemo'
$otaDemo = Join-Path $studioDemos 'OtaDemo'
$demoSkip = '.dcu', '.exe', '.dll', '.bpl', '.map', '.dcp', '.identcache', '.local', '.forms', '.apk', '.aar', '.cfg', '.key', '.dex'
function Copy-Demo([string]$From, [string]$Name) {
  $to = Join-Path $studioDemos $Name
  New-Item -ItemType Directory $to -Force | Out-Null
  Get-ChildItem -LiteralPath $From -File | Where-Object { $_.Extension -notin $demoSkip } |
    ForEach-Object { CopyTo $_.FullName $to }
}
Copy-Demo (Join-Path $repo 'demos\modern') 'ModernDemo'
Copy-Demo (Join-Path $repo 'demos\ota') 'OtaDemo'
Copy-Demo (Join-Path $repo 'components\W11\demo') 'W11Demo'
$androidDemo = Join-Path $studioDemos 'AndroidDemo'
$w11Demo = Join-Path $studioDemos 'W11Demo'
New-Item -ItemType Directory $androidDemo -Force | Out-Null
Get-ChildItem -LiteralPath (Join-Path $repo 'demos\android') -Recurse -File | Where-Object {
  $_.Extension -notin $demoSkip
} | ForEach-Object {
  $rel = $_.FullName.Substring((Join-Path $repo 'demos\android').Length + 1)
  $parent = Split-Path $rel -Parent
  $to = if ($parent -eq '') { $androidDemo } else { Join-Path $androidDemo $parent }
  CopyTo $_.FullName $to
}

# the C++ Android demo, sources only (its .cpp, README and build.ps1)
$androidCppDemo = Join-Path $studioDemos 'AndroidDemoCpp'
New-Item -ItemType Directory $androidCppDemo -Force | Out-Null
Get-ChildItem -LiteralPath (Join-Path $repo 'demos\androidcpp') -File | Where-Object {
  $_.Extension -notin $demoSkip
} | ForEach-Object { CopyTo $_.FullName $androidCppDemo }

# the patch (the payload of tools\pkg\Build-PatchBCB6.ps1) and its applier
$patchSrc = Join-Path $repo 'patch\Update4'
Need $patchSrc 'patch\Update4' | Out-Null
Copy-Item -LiteralPath (Join-Path $patchSrc 'Files') -Destination $patch -Recurse -Force
foreach ($n in 'manifest.txt', 'README.md') {
  $f = Join-Path $patchSrc $n
  if (Test-Path -LiteralPath $f) { CopyTo $f $patch }
}
CopyTo (Join-Path $repo 'tools\pkg\Apply-PatchBCB6.ps1') $payload

# ---- the [Files] entries ----
$lines = New-Object System.Collections.Generic.List[string]
Get-ChildItem -LiteralPath $bin -File | Sort-Object Name | ForEach-Object {
  $flags = 'ignoreversion'
  if ($_.Name -eq 'D6Studio.ini') { $flags = 'onlyifdoesntexist' }
  $lines.Add('Source: "payload-bcb6\Bin\' + $_.Name + '"; DestDir: "{app}\Bin"; Flags: ' + $flags)
}
# the Android runtime's units and the demos, into C++Builder 6's own folders
Get-ChildItem -LiteralPath $androidsrc -File | Sort-Object Name | ForEach-Object {
  $lines.Add('Source: "payload-bcb6\Source\Android\' + $_.Name + '"; DestDir: "{app}\Source\Android"; Flags: ignoreversion')
}
# the Material controls' units, into C++Builder 6's Components\Android (on the library path)
Get-ChildItem -LiteralPath $androidcomponents -File | Sort-Object Name | ForEach-Object {
  $lines.Add('Source: "payload-bcb6\Components\Android\' + $_.Name + '"; DestDir: "{app}\Components\Android"; Flags: ignoreversion; Tasks: material')
}
# the Windows 11 components' units, into C++Builder 6's Components\W11 (on the library path)
Get-ChildItem -LiteralPath $w11units -File | Sort-Object Name | ForEach-Object {
  $lines.Add('Source: "payload-bcb6\Components\W11\' + $_.Name + '"; DestDir: "{app}\Components\W11"; Flags: ignoreversion; Tasks: w11')
}
foreach ($d in @(@($modernDemo, 'ModernDemo', ''), @($otaDemo, 'OtaDemo', ''), @($androidDemo, 'AndroidDemo', ''), @($androidCppDemo, 'AndroidDemoCpp', ''), @($w11Demo, 'W11Demo', '; Tasks: w11'))) {
  $from = $d[0]; $name = $d[1]; $task = $d[2]
  Get-ChildItem -LiteralPath $from -Recurse -File | Sort-Object FullName | ForEach-Object {
    $rel = $_.FullName.Substring($from.Length + 1)
    $dir = Split-Path $rel -Parent
    $dest = '{app}\Demos\RAD6Studio\' + $name
    if ($dir -ne '') { $dest = $dest + '\' + $dir }
    $lines.Add('Source: "payload-bcb6\Demos\RAD6Studio\' + $name + '\' + $rel + '"; DestDir: "' + $dest + '"; Flags: ignoreversion' + $task)
  }
}
# the Android runtime's C++ headers, into C++Builder 6's own Include\Android
Get-ChildItem -LiteralPath $androidinc -File | Sort-Object Name | ForEach-Object {
  $lines.Add('Source: "payload-bcb6\Include\Android\' + $_.Name + '"; DestDir: "{app}\Include\Android"; Flags: ignoreversion')
}

$filesIss = Join-Path $installer 'payload-files-bcb6.iss'
[IO.File]::WriteAllText($filesIss,
  "; Generated by tools\release\Make-InstallerBCB6.ps1: the files Setup installs." + [Environment]::NewLine +
  ($lines -join [Environment]::NewLine) + [Environment]::NewLine,
  (New-Object -TypeName Text.UTF8Encoding -ArgumentList $false))

"payload: $payload"
"  {0} files in Bin, {1} entries in payload-files-bcb6.iss" -f (Get-ChildItem $bin -File).Count, $lines.Count

if (-not $Compile) { return }

if ($Iscc -eq '') {
  foreach ($p in "$env:LOCALAPPDATA\Programs\Inno Setup 6\ISCC.exe", 'C:\Program Files (x86)\Inno Setup 6\ISCC.exe') {
    if (Test-Path -LiteralPath $p) { $Iscc = $p; break }
  }
}
if ($Iscc -eq '') { throw 'ISCC.exe not found: pass -Iscc <ISCC.exe> (Inno Setup 6).' }
& $Iscc (Join-Path $installer 'RAD6Studio.iss')
if ($LASTEXITCODE -ne 0) { throw "ISCC.exe ended with $LASTEXITCODE." }
Get-ChildItem -LiteralPath (Join-Path $repo 'dist') -Filter 'RAD6Studio-*.exe' | Select-Object Name, Length
