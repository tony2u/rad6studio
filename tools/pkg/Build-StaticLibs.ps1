# Build-StaticLibs.ps1
#
# Rebuilds what a C++Builder project links against when it does not use the
# runtime packages, from the sources of the modernisation:
#
#   <OutDir>\lib\<pkg>.lib          Borland's library, with the members this
#                                   tree recompiled replaced (new units added);
#                                   with -DebugInfo the base is Borland's debug
#                                   library ($(BCB)\lib\debug), for the debug
#                                   library set the linker uses with "Use debug
#                                   libraries"
#   <OutDir>\hpp\<unit>.hpp         the C++ header of every unit of the packages
#   <OutDir>\bpi\<pkg>.bpi, .lsp    the import library of the package
#
# A package's .dpk compiled with -JPHNE writes the .hpp of every unit it
# contains and its .bpi/.lsp; that is where the headers and the .bpi come from.
# The .lib stays Borland's: only the members whose source the modernisation
# changes are replaced, so the objects it does not touch - and the C++ helpers
# Borland linked beside them - stay as they are. That also keeps the exports
# Borland's binary has and the shipped sources do not (rtl60.bpl's 41
# Variants/VarUtils ones): no member is dropped.
#
# A unit compiled with -J writes its .obj beside its .pas, whatever -N and -O
# say; the script copies the .obj out after each unit, so the two
# configurations (release, debug) can share one source tree.
#
# The objects are compiled with -JPN, not with the -JPHNE of the .dpk: -JPHNE
# adds the C++ records the headers need (every object about a quarter larger),
# and TLIB 4.5 cannot write a library over 2,097,152 bytes ("library was too
# large for page size, rebuilt with page size 32" then "Permission denied") -
# with -JPHNE, vcl.lib crossed it after six objects. -JP alone is not enough
# either: without the N, the C++ namespaces are written with the unit name as
# declared (SysUtils::) instead of as Borland's objects and headers have them
# (Sysutils::), and the objects the library already had stay unresolved.
#
# TLIB 4.5 cannot take a path with spaces, so it runs in a scratch directory
# with the library and the objects copied into it.
#
# Example:
#   .\Build-StaticLibs.ps1 -OutDir ..\..\work\p1\libs -CompiledDir ..\..\work\p1\build
#   .\Build-StaticLibs.ps1 -OutDir ..\..\work\p1\libs-dbg `
#     -CompiledDir ..\..\work\p1\build-dbg -DebugInfo

param(
  [Parameter(Mandatory = $true)][string]$OutDir,
  # the output of Build-RtlPackages.ps1: the packages' .dcu and their .dpk
  [Parameter(Mandatory = $true)][string]$CompiledDir,
  [string]$SourceRoot,
  # the units to recompile, "<package>|<unit>" lines
  [string]$UnitsFile,
  # Borland's library to start from (default: Lib\Release, or Lib\Debug with
  # -DebugInfo), and the .dcu of the units not rebuilt
  [string]$ShippedLibDir = '',
  [string]$BcbLib = 'C:\Program Files (x86)\Borland\CBuilder6\Lib',
  [string]$BcbInclude = 'C:\Program Files (x86)\Borland\CBuilder6\Include\vcl',
  [string[]]$Packages = @('rtl', 'vcl', 'dbrtl', 'vcldb', 'vclx'),
  [string]$Dcc32 = 'C:\Program Files (x86)\Borland\CBuilder6\Bin\dcc32.exe',
  [string]$Tlib = 'C:\Program Files (x86)\Borland\CBuilder6\Bin\tlib.exe',
  # the debug objects and the debug libraries (Lib\Debug)
  [switch]$DebugInfo
)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
if (-not $ShippedLibDir) {
  $ShippedLibDir = Join-Path $BcbLib $(if ($DebugInfo) { 'Debug' } else { 'Release' })
}
if (-not $SourceRoot) { $SourceRoot = Join-Path $repoRoot 'work\p1\src-bcb6-full' }
if (-not $UnitsFile) { $UnitsFile = Join-Path $PSScriptRoot 'static-units-bcb6.txt' }
foreach ($p in @($CompiledDir, $SourceRoot, $ShippedLibDir, $UnitsFile, $Dcc32, $Tlib)) {
  if (-not (Test-Path -LiteralPath $p)) { throw "Missing $p" }
}
$CompiledDir = (Resolve-Path -LiteralPath $CompiledDir).Path
$SourceRoot = (Resolve-Path -LiteralPath $SourceRoot).Path

# TLIB 4.5 parses its own command line, starting with the program name: an
# executable path with spaces or parentheses breaks it ("unexpected char '('"),
# so it is started through its 8.3 name
function Get-ShortPath([string]$path) {
  try {
    $fso = New-Object -ComObject Scripting.FileSystemObject
    return $fso.GetFile((Resolve-Path -LiteralPath $path).Path).ShortPath
  }
  catch { return $path }
}
$Tlib = Get-ShortPath $Tlib

foreach ($d in @($OutDir, (Join-Path $OutDir 'lib'), (Join-Path $OutDir 'hpp'),
    (Join-Path $OutDir 'bpi'), (Join-Path $OutDir 'obj'), (Join-Path $OutDir '_scratch'),
    (Join-Path $OutDir '_scratch\dcu'))) {
  if (-not (Test-Path -LiteralPath $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
}
$OutDir = (Resolve-Path -LiteralPath $OutDir).Path

# Borland's switches, the ones Build-RtlPackages.ps1 uses
$flags = @('-Q', '-$A8', '-$C-', '-$D-', '-$L-', '-$O+', '-$Q-', '-$R-', '-$T-', '-$J-', '-$H+', '-$X+')
if ($DebugInfo) {
  $flags = @($flags | Where-Object { $_ -ne '-$D-' -and $_ -ne '-$L-' })
  $flags += @('-$D+', '-$L+')
}
$flags += '-JPN'

# the patched System first (staged by Build-RtlPackages.ps1 so that -U cannot
# pick Lib\Obj's), then the packages, then Borland's .dcu, then the sources
$unitDirs = New-Object System.Collections.Generic.List[string]
$unitDirs.Add((Join-Path $CompiledDir '_system'))
foreach ($p in $Packages) {
  $d = Join-Path $CompiledDir $p
  if (Test-Path -LiteralPath $d) { $unitDirs.Add($d) }
}
$unitDirs.Add((Join-Path $BcbLib 'Obj'))
$unitDirs.Add($SourceRoot)
foreach ($d in (Get-ChildItem -LiteralPath $SourceRoot -Recurse -Directory | Select-Object -ExpandProperty FullName)) {
  $unitDirs.Add($d)
}
$unitPath = ($unitDirs | Where-Object { Test-Path -LiteralPath $_ }) -join ';'
$resPath = @($BcbLib, (Join-Path $BcbLib 'Obj'), $BcbInclude) |
  Where-Object { Test-Path -LiteralPath $_ } | ForEach-Object { (Resolve-Path -LiteralPath $_).Path }
$resPath = $resPath -join ';'

function Invoke-Dcc([string[]]$arguments) {
  $log = & $Dcc32 @arguments 2>&1 | Out-String
  $errors = @($log -split "`r?`n" | Where-Object { $_ -match '^(Error|Fatal) E\d+|\(\d+\) (Error|Fatal): ' })
  [pscustomobject]@{ ExitCode = $LASTEXITCODE; Errors = $errors.Count; Log = $log }
}

# --- the headers and the .bpi: every package's .dpk with -JPHNE -------------
$summary = New-Object System.Collections.Generic.List[object]
foreach ($pkg in $Packages) {
  $dpk = Join-Path $CompiledDir "$pkg\$pkg.dpk"
  if (-not (Test-Path -LiteralPath $dpk)) { continue }
  $scratch = Join-Path $OutDir "_scratch\$pkg"
  if (Test-Path -LiteralPath $scratch) { Remove-Item -LiteralPath $scratch -Recurse -Force }
  New-Item -ItemType Directory -Path $scratch -Force | Out-Null
  Copy-Item -LiteralPath $dpk $scratch
  Push-Location $scratch
  try {
    $argv = @(('-E' + $scratch), ('-N' + $scratch), ('-I' + $unitPath), ('-U' + $unitPath),
      ('-R' + $resPath)) + $flags + @('-JPHNE', [IO.Path]::GetFileName($dpk))
    $r = Invoke-Dcc $argv
  }
  finally { Pop-Location }

  $hpp = @(Get-ChildItem -LiteralPath $scratch -Filter '*.hpp' -File)
  foreach ($h in $hpp) { Copy-Item -LiteralPath $h.FullName (Join-Path $OutDir 'hpp') -Force }
  $bpi = Join-Path $scratch "$pkg.bpi"
  $lsp = Join-Path $scratch "$pkg.lsp"
  if (Test-Path -LiteralPath $bpi) { Copy-Item -LiteralPath $bpi (Join-Path $OutDir 'bpi') -Force }
  if (Test-Path -LiteralPath $lsp) { Copy-Item -LiteralPath $lsp (Join-Path $OutDir 'bpi') -Force }
  if ($r.Errors -gt 0 -or -not (Test-Path -LiteralPath $bpi)) {
    Write-Output (($r.Log -split "`r?`n" | Select-Object -Last 15) -join "`n")
  }
  $summary.Add([pscustomobject]@{
      Item = $pkg; Kind = 'bpi'; Ok = (Test-Path -LiteralPath $bpi)
      Units = $hpp.Count; Replaced = 0; Added = 0; Errors = $r.Errors
    })
}

# --- the objects: only the units the modernisation changes ------------------
$units = @(Get-Content -LiteralPath $UnitsFile |
  Where-Object { $_ -match '\|' -and $_ -notmatch '^\s*#' } |
  ForEach-Object {
    $p = $_ -split '\|'
    [pscustomobject]@{ Pkg = $p[0].Trim(); Unit = $p[1].Trim() }
  })

foreach ($u in $units) {
  $pas = Join-Path $SourceRoot ($u.Unit + '.pas')
  if (-not (Test-Path -LiteralPath $pas)) { throw "Missing source: $pas" }
  $obj = Join-Path $SourceRoot ($u.Unit + '.obj')
  if (Test-Path -LiteralPath $obj) { Remove-Item -LiteralPath $obj -Force }

  if ($u.Unit -eq 'System') {
    # dcc32 refuses a unit named System unless -Y says "this file is System"
    # (and with -Y set no other unit compiles), the same way
    # Build-RtlPackages.ps1 compiles it
    $stage = Join-Path $OutDir '_scratch\system'
    if (-not (Test-Path -LiteralPath $stage)) { New-Item -ItemType Directory -Path $stage -Force | Out-Null }
    # System uses SysInit: it must be compiled from source with this System, not
    # Borland's precompiled SysInit.dcu (Lib\Obj is on dcc32's own path)
    Copy-Item -LiteralPath (Join-Path $SourceRoot 'SysInit.pas') -Destination $stage -Force
    # twice: -JPHNE writes System.hpp (it is in no .dpk, so nothing else makes
    # it) but its .obj carries the extra C++ records that make the library too
    # large for TLIB; -JPN writes the .obj Borland's library has, with the
    # System:: prefix on the symbols (-JP alone leaves it off when compiling
    # with -Y, and then every other object in rtl.lib is unresolved)
    foreach ($j in @('-JPHNE', '-JPN')) {
      # the second compile must not see the SysInit.dcu of the first: it was
      # compiled against that System interface (the two -J modes differ), and
      # the release SysInit in _system is no better. Compile System without
      # _system on the path, so dcc32 makes SysInit with this System.
      Get-ChildItem -LiteralPath $stage -File -Filter '*.dcu' -ErrorAction SilentlyContinue |
        Remove-Item -Force
      # sources only: a precompiled SysInit (Borland's in Lib\Obj, the release
      # one in _system) was compiled against another System.@RunError
      $sysUnitDirs = @($SourceRoot, $stage) + @(Get-ChildItem -LiteralPath $SourceRoot -Recurse -Directory |
        Select-Object -ExpandProperty FullName)
      $sysUnitPath = $sysUnitDirs -join ';'
      Push-Location $stage
      try {
        $argv = @('-B', '-Q', '-Y', ('-N' + $stage), ('-U' + $sysUnitPath), ('-I' + $sysUnitPath),
          ('-R' + $resPath)) + $flags + @($j, $pas)
        $r = Invoke-Dcc $argv
      }
      finally { Pop-Location }
      if ($j -eq '-JPHNE') {
        $sysHpp = Join-Path (Split-Path -Parent $pas) 'system.hpp'
        if (Test-Path -LiteralPath $sysHpp) { Copy-Item -LiteralPath $sysHpp (Join-Path $OutDir 'hpp') -Force }
      }
    }
  }
  else {
    Push-Location $SourceRoot
    try {
      $argv = @(('-N' + (Join-Path $OutDir '_scratch\dcu')), ('-I' + $unitPath), ('-U' + $unitPath),
        ('-R' + $resPath)) + $flags + @([IO.Path]::GetFileName($pas))
      $r = Invoke-Dcc $argv
    }
    finally { Pop-Location }
  }

  # -J writes the .obj beside the .pas, whatever -N and -O say
  if (-not (Test-Path -LiteralPath $obj)) {
    $found = Get-ChildItem -LiteralPath $SourceRoot -Filter ($u.Unit + '.obj') -File -ErrorAction SilentlyContinue |
      Select-Object -First 1
    if ($found) { $obj = $found.FullName }
  }
  $built = Test-Path -LiteralPath $obj
  if ($built) { Copy-Item -LiteralPath $obj (Join-Path $OutDir 'obj') -Force }
  if ($r.Errors -gt 0 -or -not $built) {
    Write-Output (($r.Log -split "`r?`n" | Select-Object -Last 15) -join "`n")
  }
  $summary.Add([pscustomobject]@{
      Item = $u.Unit; Kind = 'obj'; Ok = $built
      Units = 0; Replaced = 0; Added = 0; Errors = $r.Errors
    })
}

# --- repair what dcc32 6.0 writes malformed in the headers ------------------
# System.hpp (the unit compiled with -Y) gets two forms that are not C++:
#   extern PACKAGE #pragma option push -b-   for an enum a parameter list needs
#   extern PACKAGE struct TMemoryManagerState;   a forward declaration
# The prefix is left over from the declaration before; a plain forward
# declaration is what Borland's own system.hpp has (it never defines System's
# records either: THeapStatus is only referenced there).
$repaired = 0
foreach ($h in (Get-ChildItem -LiteralPath (Join-Path $OutDir 'hpp') -Filter '*.hpp' -File)) {
  $lines = [IO.File]::ReadAllLines($h.FullName)
  $changed = $false
  for ($i = 0; $i -lt $lines.Count; $i++) {
    $line = $lines[$i]
    $new = $line -replace 'extern PACKAGE #pragma', '#pragma'
    $new = $new -replace 'extern PACKAGE struct (\w+);', 'struct $1;'
    # dcc32 6.0 writes TCurrencyField.Currency as "__property Currency  =
    # {default=1};", which C++ reads as the type System::Currency; Borland's
    # own db.hpp has it lowercased, which compiles
    $new = $new -replace '__property Currency(\s+= \{default=)', '__property currency$1'
    # dcc32 writes an interface threadvar as "extern DELPHITHREAD int X;", and
    # C++Builder 6 defines no DELPHITHREAD. ThemePaintDpi is the only one; its
    # C++ API is the unit's GetThemePaintDpi/SetThemePaintDpi.
    if ($new -match '^extern DELPHITHREAD\b') { $new = '' }
    if ($new -cne $line) { $lines[$i] = $new; $changed = $true }
  }
  if ($changed) {
    [IO.File]::WriteAllLines($h.FullName, $lines, [Text.Encoding]::ASCII)
    $repaired++
  }
}
# UxTheme.hpp: the source marks the uxtheme types {$EXTERNALSYM} so that the
# package exports their names unqualified, as D6 Studio's and Borland's do (a
# Windows 11 components package imports BeginBufferedPaint that way). dcc32
# then leaves the type definitions out of the header and expects uxtheme.h,
# whose C++Builder 6 copy does not compile. Put the declarations back: the
# template holds what the same units generate without those directives.
$ux = Join-Path (Join-Path $OutDir 'hpp') 'UxTheme.hpp'
$uxTypes = Join-Path $PSScriptRoot 'header-fixups\UxTheme.types'
if ((Test-Path -LiteralPath $ux) -and (Test-Path -LiteralPath $uxTypes)) {
  $text = [IO.File]::ReadAllText($ux).Replace("`r`n", "`n")
  if ($text.Contains('"uxtheme.h"')) {
    $lines = New-Object System.Collections.Generic.List[string]
    $inTypes = $false
    $typeLines = @([IO.File]::ReadAllLines($uxTypes))
    foreach ($line in ($text -split "`n")) {
      if ($line -match '^#include "uxtheme\.h"') { continue }
      if ($line -match '^//-- type declarations') {
        $lines.Add($line)
        foreach ($tl in $typeLines) { $lines.Add($tl) }
        $inTypes = $true
        continue
      }
      if ($inTypes -and $line -match '^//-- var, const, procedure') { $inTypes = $false }
      if (-not $inTypes) { $lines.Add($line) }
    }
    [IO.File]::WriteAllText($ux, ($lines -join "`r`n"), [Text.Encoding]::ASCII)
    $repaired++
  }
}
if ($repaired -gt 0) { Write-Output ("repaired {0} generated header(s)" -f $repaired) }

# --- the libraries: Borland's, with those objects replaced ------------------
function Get-Members([string]$libPath, [string]$work) {
  $libName = [IO.Path]::GetFileName($libPath)
  $target = Join-Path $work $libName
  if ($libPath -ne $target) { Copy-Item -LiteralPath $libPath $target -Force }
  $listFile = Join-Path $work 'members.txt'
  if (Test-Path -LiteralPath $listFile) { Remove-Item -LiteralPath $listFile -Force }
  Push-Location $work
  try {
    & $Tlib "$libName,members.txt" 2>&1 | Out-Null
  }
  finally { Pop-Location }
  if (-not (Test-Path -LiteralPath $listFile)) { throw "tlib wrote no member list for $libName" }
  @(Get-Content -LiteralPath $listFile |
    Where-Object { $_ -match '^\S+\s+size\s*=' } |
    ForEach-Object { ($_ -split '\s+')[0] })
}

foreach ($pkg in $Packages) {
  $lib = Join-Path $ShippedLibDir "$pkg.lib"
  if (-not (Test-Path -LiteralPath $lib)) { continue }
  $work = Join-Path $OutDir "_scratch\lib-$pkg"
  if (Test-Path -LiteralPath $work) { Remove-Item -LiteralPath $work -Recurse -Force }
  New-Item -ItemType Directory -Path $work -Force | Out-Null
  $members = Get-Members $lib $work
  $memberKeys = @{}
  foreach ($m in $members) { $memberKeys[$m.ToLowerInvariant()] = $true }

  $libName = [IO.Path]::GetFileName($lib)
  # every run works on a fresh copy of the library: TLIB renames the library to
  # .BAK as it writes and a leftover (or a scanner holding it) makes the next
  # rename fail with "Permission denied"
  $current = Join-Path $work 'current.lib'
  Copy-Item -LiteralPath (Join-Path $work $libName) $current -Force
  $replaced = 0; $added = 0; $missing = 0; $errors = 0
  foreach ($u in ($units | Where-Object { $_.Pkg -eq $pkg })) {
    $obj = Join-Path $OutDir ("obj\" + $u.Unit + '.obj')
    if (-not (Test-Path -LiteralPath $obj)) { $missing++; continue }
    $step = Join-Path $work 'step'
    if (Test-Path -LiteralPath $step) { Remove-Item -LiteralPath $step -Recurse -Force }
    New-Item -ItemType Directory -Path $step -Force | Out-Null
    Copy-Item -LiteralPath $current (Join-Path $step $libName) -Force
    Copy-Item -LiteralPath $obj (Join-Path $step ([IO.Path]::GetFileName($obj))) -Force
    Push-Location $step
    try {
      $log = & $Tlib $libName ('-+' + [IO.Path]::GetFileName($obj)) 2>&1 | Out-String
    }
    finally { Pop-Location }
    if ($log -match 'Error') {
      Write-Output ("{0} {1}: {2}" -f $libName, $u.Unit,
        (($log -split "`r?`n" | Where-Object { $_ -match 'Error' } | Select-Object -First 1)))
      $errors++
      continue
    }
    Copy-Item -LiteralPath (Join-Path $step $libName) $current -Force
    if ($memberKeys.ContainsKey($u.Unit.ToLowerInvariant())) { $replaced++ } else { $added++ }
  }

  # every object must be in the library now
  $after = @(Get-Members $current $work)
  $afterKeys = @{}
  foreach ($m in $after) { $afterKeys[$m.ToLowerInvariant()] = $true }
  foreach ($u in ($units | Where-Object { $_.Pkg -eq $pkg })) {
    if (-not $afterKeys.ContainsKey($u.Unit.ToLowerInvariant())) {
      Write-Output ("{0}: {1} is not in the library" -f $libName, $u.Unit)
      $errors++
    }
  }
  $outLib = Join-Path $OutDir ("lib\" + $libName)
  Copy-Item -LiteralPath $current $outLib -Force
  $summary.Add([pscustomobject]@{
      Item = $pkg; Kind = 'lib'; Ok = (Test-Path -LiteralPath $outLib)
      Units = $after.Count; Replaced = $replaced; Added = $added; Errors = $errors
    })
  Write-Output ("{0}: {1} -> {2} members, {3} replaced, {4} added, {5} skipped" -f
    $libName, $members.Count, $after.Count, $replaced, $added, $missing)
}

Write-Output ''
$summary | Format-Table Item, Kind, Ok, Units, Replaced, Added, Errors -AutoSize | Out-String -Width 100 | Write-Output
$failed = @($summary | Where-Object { -not $_.Ok -or $_.Errors -gt 0 })
if ($failed.Count -gt 0) {
  Write-Output ('failed: ' + (($failed | ForEach-Object { $_.Kind + ':' + $_.Item }) -join ', '))
  exit 1
}
