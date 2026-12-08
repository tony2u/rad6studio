# New-Rad6IconRes.ps1
#
# Makes RAD Studio's project resource: D6Studio.res (the program icon MAINICON
# and the version information the IDE's Project | Options writes) with its icon
# replaced by RAD_Logo.ico and its FileDescription, ProductName and
# OriginalFilename - the file's "file description", "product name" and
# "original filename" in Explorer - set to RAD Studio's. The result is linked
# instead of D6Studio.res when the IDE is built with -DRAD6, so the D6 Studio
# build keeps its own icon and name.
#
# Usage:
#   .\New-Rad6IconRes.ps1 -SourceRes ..\..\source\D6Studio.res `
#     -Icon ..\..\source\RAD_Logo.ico -OutRes ..\..\work\p2\ide\RAD6Studio.res `
#     -OriginalFilename RAD6Studio.exe

param(
  [Parameter(Mandatory = $true)][string]$SourceRes,
  [Parameter(Mandatory = $true)][string]$Icon,
  [Parameter(Mandatory = $true)][string]$OutRes,
  [string]$OriginalFilename = ''
)

$ErrorActionPreference = 'Stop'

function Get-ResourceEntries([byte[]]$Bytes) {
  $list = New-Object System.Collections.Generic.List[object]
  $p = 0
  while ($p + 16 -le $Bytes.Length) {
    $dataSize = [BitConverter]::ToUInt32($Bytes, $p)
    $headerSize = [BitConverter]::ToUInt32($Bytes, $p + 4)
    if ($headerSize -lt 16 -or [int64]$p + $headerSize + $dataSize -gt $Bytes.Length) {
      throw "Invalid .res entry at $p"
    }
    $q = $p + 8
    $typeWord = [BitConverter]::ToUInt16($Bytes, $q); $q += 2
    if ($typeWord -eq 0xFFFF) {
      $typeId = [BitConverter]::ToUInt16($Bytes, $q); $q += 2
      $typeName = ''
    } else {
      $start = $q - 2
      $end = $start
      while ($end + 1 -lt $Bytes.Length -and ($Bytes[$end] -ne 0 -or $Bytes[$end + 1] -ne 0)) { $end += 2 }
      $typeId = -1
      $typeName = [Text.Encoding]::Unicode.GetString($Bytes, $start, $end - $start)
      $q = $end + 2
    }
    $nameWord = [BitConverter]::ToUInt16($Bytes, $q); $q += 2
    if ($nameWord -eq 0xFFFF) {
      $nameId = [BitConverter]::ToUInt16($Bytes, $q); $q += 2
      $name = ''
    } else {
      $start = $q - 2
      $end = $start
      while ($end + 1 -lt $Bytes.Length -and ($Bytes[$end] -ne 0 -or $Bytes[$end + 1] -ne 0)) { $end += 2 }
      $nameId = -1
      $name = [Text.Encoding]::Unicode.GetString($Bytes, $start, $end - $start)
      $q = $end + 2
    }
    $total = [int]$headerSize + [int]$dataSize
    $padded = $total
    if ($padded % 4 -ne 0) { $padded += 4 - ($padded % 4) }
    $raw = New-Object byte[] $padded
    [Array]::Copy($Bytes, $p, $raw, 0, $total)
    $list.Add([pscustomobject]@{
      TypeId = $typeId; TypeName = $typeName; NameId = $nameId; Name = $name; Raw = $raw
    })
    $p += $padded
  }
  return ,$list
}

function New-ResourceEntry([int]$TypeId, [int]$NameId, [string]$NameStr, [int]$Flags, [byte[]]$Data) {
  $nameBytes = if ($NameStr -ne '') { [Text.Encoding]::Unicode.GetByteCount($NameStr) + 2 } else { 4 }
  $headerSize = 8 + 4 + $nameBytes
  if ($headerSize % 4 -ne 0) { $headerSize += 4 - ($headerSize % 4) }
  $headerSize += 16

  $ms = New-Object IO.MemoryStream
  $w = New-Object IO.BinaryWriter($ms)
  try {
    $w.Write([uint32]$Data.Length)
    $w.Write([uint32]$headerSize)
    $w.Write([uint16]0xFFFF)
    $w.Write([uint16]$TypeId)
    if ($NameStr -ne '') {
      $w.Write([Text.Encoding]::Unicode.GetBytes($NameStr))
      $w.Write([uint16]0)
    } else {
      $w.Write([uint16]0xFFFF)
      $w.Write([uint16]$NameId)
    }
    while ($ms.Length % 4 -ne 0) { $w.Write([byte]0) }
    $w.Write([uint32]0)          # data version
    $w.Write([uint16]$Flags)     # memory flags
    $w.Write([uint16]0)          # language: neutral
    $w.Write([uint32]0)          # version
    $w.Write([uint32]0)          # characteristics
    if ($ms.Length -ne $headerSize) { throw "Entry header $($ms.Length), expected $headerSize" }
    $w.Write($Data)
    while ($ms.Length % 4 -ne 0) { $w.Write([byte]0) }
    $w.Flush()
    return $ms.ToArray()
  }
  finally {
    $w.Dispose()
    $ms.Dispose()
  }
}

# the version information (RT_VERSION, type 16) is a tree of VS_VERSIONINFO nodes: wLength,
# wValueLength (characters for text), wType, key, value and children. A node's length ends with
# its value; the padding that puts the next node at a multiple of 4 is its parent's. The two
# names are longer than the ones D6 Studio has, so the tree is read, changed and written again.
function Get-VersionNode([byte[]]$d, [int]$off) {
  $len = [BitConverter]::ToUInt16($d, $off)
  $valLen = [BitConverter]::ToUInt16($d, $off + 2)
  $type = [BitConverter]::ToUInt16($d, $off + 4)
  $k = $off + 6
  $e = $k
  while ($e + 1 -lt $off + $len -and ($d[$e] -ne 0 -or $d[$e + 1] -ne 0)) { $e += 2 }
  $key = [Text.Encoding]::Unicode.GetString($d, $k, $e - $k)
  $vo = $e + 2
  while ($vo % 4 -ne 0) { $vo++ }
  $vb = if ($type -eq 1) { $valLen * 2 } else { $valLen }
  $value = New-Object byte[] $vb
  [Array]::Copy($d, $vo, $value, 0, $vb)
  $co = $vo + $vb
  while ($co % 4 -ne 0) { $co++ }
  $children = @()
  $p = $co
  while ($p + 6 -le $off + $len) {
    $cl = [BitConverter]::ToUInt16($d, $p)
    if ($cl -le 0) { break }
    $children += , (Get-VersionNode $d $p)
    $np = $p + $cl
    while ($np % 4 -ne 0) { $np++ }
    $p = $np
  }
  [pscustomobject]@{ Len = $len; ValLen = $valLen; Type = $type; Key = $key; Value = $value; Children = $children }
}

function Write-VersionNode($n) {
  $ms = New-Object IO.MemoryStream
  $w = New-Object IO.BinaryWriter($ms)
  try {
    $w.Write([uint16]0)              # wLength, set below
    $w.Write([uint16]$n.ValLen)
    $w.Write([uint16]$n.Type)
    $w.Write([Text.Encoding]::Unicode.GetBytes($n.Key))
    $w.Write([uint16]0)
    while ($ms.Length % 4 -ne 0) { $w.Write([byte]0) }
    $w.Write($n.Value)
    if ($n.Children.Count -gt 0) {
      while ($ms.Length % 4 -ne 0) { $w.Write([byte]0) }
      for ($i = 0; $i -lt $n.Children.Count; $i++) {
        if ($i -gt 0) { while ($ms.Length % 4 -ne 0) { $w.Write([byte]0) } }
        $w.Write((Write-VersionNode $n.Children[$i]))
      }
    }
    $w.Flush()
    $bytes = $ms.ToArray()
    $len = $bytes.Length
    $bytes[0] = [byte]($len -band 0xFF)
    $bytes[1] = [byte](($len -shr 8) -band 0xFF)
    return , $bytes
  } finally {
    $w.Dispose()
    $ms.Dispose()
  }
}

# the node called Name gets Text as its value (wValueLength in characters, the terminating NUL
# included): False when there is no such node
function Set-VersionName($n, [string]$Name, [string]$Text) {
  foreach ($c in $n.Children) {
    if ($c.Type -eq 1 -and $c.Key -eq $Name) {
      $c.Value = [Text.Encoding]::Unicode.GetBytes($Text + [char]0)
      $c.ValLen = $Text.Length + 1
      return $true
    }
    if (Set-VersionName $c $Name $Text) { return $true }
  }
  return $false
}

$sourceBytes = [IO.File]::ReadAllBytes((Resolve-Path -LiteralPath $SourceRes).Path)
$iconBytes = [IO.File]::ReadAllBytes((Resolve-Path -LiteralPath $Icon).Path)
if ([BitConverter]::ToUInt16($iconBytes, 0) -ne 0 -or [BitConverter]::ToUInt16($iconBytes, 2) -ne 1) {
  throw "$Icon is not an .ico file"
}
$imageCount = [BitConverter]::ToUInt16($iconBytes, 4)
if ($imageCount -eq 0) { throw "$Icon has no images" }

$images = New-Object System.Collections.Generic.List[object]
for ($i = 0; $i -lt $imageCount; $i++) {
  $o = 6 + $i * 16
  $size = [BitConverter]::ToUInt32($iconBytes, $o + 8)
  $offset = [BitConverter]::ToUInt32($iconBytes, $o + 12)
  $data = New-Object byte[] $size
  [Array]::Copy($iconBytes, [int]$offset, $data, 0, [int]$size)
  $images.Add([pscustomobject]@{
    Width = $iconBytes[$o]; Height = $iconBytes[$o + 1]; Colors = $iconBytes[$o + 2]
    Planes = [BitConverter]::ToUInt16($iconBytes, $o + 4)
    BitCount = [BitConverter]::ToUInt16($iconBytes, $o + 6)
    Size = $size; Data = $data
  })
}

$entries = Get-ResourceEntries $sourceBytes
$kept = New-Object System.Collections.Generic.List[object]
foreach ($e in $entries) {
  # the program icon and its images go; everything else stays
  if ($e.TypeId -eq 3) { continue }
  if ($e.TypeId -eq 14 -and $e.Name -eq 'MAINICON') { continue }
  # the version information: RAD Studio's name for the file's description and product name
  if ($e.TypeId -eq 16) {
    $size = [BitConverter]::ToUInt32($e.Raw, 0)
    $header = [BitConverter]::ToUInt32($e.Raw, 4)
    $data = New-Object byte[] $size
    [Array]::Copy($e.Raw, [int]$header, $data, 0, [int]$size)
    $root = Get-VersionNode $data 0
    if (-not (Set-VersionName $root 'FileDescription' 'RAD Studio')) { throw "No FileDescription in $SourceRes" }
    if (-not (Set-VersionName $root 'ProductName' 'RAD Studio')) { throw "No ProductName in $SourceRes" }
    if ($OriginalFilename -ne '' -and -not (Set-VersionName $root 'OriginalFilename' $OriginalFilename)) { throw "No OriginalFilename in $SourceRes" }
    $flags = [BitConverter]::ToUInt16($e.Raw, [int]$header - 12)
    $kept.Add([pscustomobject]@{ Raw = [byte[]](New-ResourceEntry 16 ([int]$e.NameId) '' $flags ([byte[]](Write-VersionNode $root))) })
    continue
  }
  $kept.Add($e)
}

# the images first, then the group that names them
$newRaw = New-Object System.Collections.Generic.List[byte[]]
foreach ($e in $kept) { $newRaw.Add($e.Raw) }
for ($i = 0; $i -lt $images.Count; $i++) {
  $newRaw.Add((New-ResourceEntry 3 ($i + 1) '' 0x1010 $images[$i].Data))
}

$group = New-Object byte[] (6 + 14 * $images.Count)
[BitConverter]::GetBytes([uint16]0).CopyTo($group, 0)
[BitConverter]::GetBytes([uint16]1).CopyTo($group, 2)
[BitConverter]::GetBytes([uint16]$images.Count).CopyTo($group, 4)
for ($i = 0; $i -lt $images.Count; $i++) {
  $o = 6 + 14 * $i
  $group[$o] = $images[$i].Width
  $group[$o + 1] = $images[$i].Height
  $group[$o + 2] = $images[$i].Colors
  $group[$o + 3] = 0
  [BitConverter]::GetBytes([uint16]$images[$i].Planes).CopyTo($group, $o + 4)
  [BitConverter]::GetBytes([uint16]$images[$i].BitCount).CopyTo($group, $o + 6)
  [BitConverter]::GetBytes([uint32]$images[$i].Size).CopyTo($group, $o + 8)
  [BitConverter]::GetBytes([uint16]($i + 1)).CopyTo($group, $o + 12)
}
$newRaw.Add((New-ResourceEntry 14 0 'MAINICON' 0x1030 $group))

$outDir = Split-Path -Parent $OutRes
if ($outDir -and -not (Test-Path -LiteralPath $outDir)) {
  New-Item -ItemType Directory -Path $outDir -Force | Out-Null
}
$out = New-Object IO.MemoryStream
foreach ($raw in $newRaw) { $out.Write($raw, 0, $raw.Length) }
[IO.File]::WriteAllBytes($OutRes, $out.ToArray())
Write-Output ("icon resource: {0} ({1} bytes, {2} image(s))" -f $OutRes, $out.Length, $images.Count)
