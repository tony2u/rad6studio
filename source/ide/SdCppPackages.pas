{**********************************************************}
{                                                          }
{     RAD Studio                                           }
{                                                          }
{     Copyright (c) 2026 iznoguuud                         }
{     Licensed under the MIT License: see LICENSE.txt      }
{                                                          }
{**********************************************************}

unit SdCppPackages;

{ RAD Studio - the C++Builder run-time packages behind the units a C++ project's
  sources include.

  A C++Builder 6 program links against the .bpi of every run-time package whose
  components it uses: a TChart on a form needs tee.bpi, a TDBGrid vcldb.bpi. The
  form's #include <Chart.hpp> names only the unit; the IDE puts the package into
  the project's PACKAGES (and its .lib into SPARELIBS) as C++Builder's own IDE
  does. Which package holds which unit is read from the packages loaded in this
  process (GetPackageInfo): a design package (dcl*.bpl) says nothing is linked,
  the run-time package it needs does. }

interface

uses
  Classes;

{ the units of the run-time packages loaded in this process, one "unit=bpi" line
  each: the unit's name in lower case and the .bpi as the .bpr names it
  ("chart=tee.bpi"); design packages left out }
procedure CppRuntimePackageUnits(Units: TStrings);

{ the packages in Packages and every package they require themselves, directly or
  through another, added to it: webdsnap.bpi brings inetdb.bpi and inet.bpi (WebConst)
  as C++Builder's own IDE links them; .bpi names as the .bpr has them }
procedure CppAddRequiredPackages(Packages: TStrings);

{ the .bpi of the run-time package that unit UnitName ("Chart", as a header or a
  source names it) belongs to; '' when no loaded package holds it }
function CppRuntimePackageOfUnit(const UnitName: string): string;

{ the units a C++ source or header includes, in lower case: "#include <Chart.hpp>"
  gives "chart", #include "Unit1.h" "unit1" (a path in the name is left out;
  only .h, .hpp, .hh and .hxx files) }
procedure CppIncludedUnits(const Text: string; Units: TStrings);

implementation

uses
  Windows, SysUtils, PsAPI;

type
  TPackageScan = record
    Bpi: string;
    Units: TStringList;
  end;
  PPackageScan = ^TPackageScan;

procedure ScanPackageInfo(const Name: string; NameType: TNameType; Flags: Byte; Param: Pointer);
var
  S: PPackageScan;
begin
  S := PPackageScan(Param);
  case NameType of
    ntContainsUnit:
      if S^.Units <> nil then S^.Units.Add(Name);
    ntDcpBpiName:
      S^.Bpi := Name;
  end;
end;

{ the whole of a file; '' when it cannot be read }
function ReadWholeFile(const FileName: string): AnsiString;
var
  FS: TFileStream;
begin
  Result := '';
  try
    FS := TFileStream.Create(FileName, fmOpenRead or fmShareDenyWrite);
    try
      SetLength(Result, FS.Size);
      if FS.Size > 0 then FS.ReadBuffer(Result[1], FS.Size);
    finally
      FS.Free;
    end;
  except
    Result := '';
  end;
end;

{ the units a C++ package gives: each unit's initialization is an export at "@@<unit>@Initialize"
  (an imported unit's names have a single @), the package's own one is "@@<package>@Initialize" }
procedure ScanCppPackageUnits(const ModuleFile: string; Units: TStringList);
var
  S: AnsiString;
  I, J: Integer;
  Name: string;
begin
  S := ReadWholeFile(ModuleFile);
  I := 1;
  while I < Length(S) do
  begin
    if (S[I] = '@') and (S[I + 1] = '@') then
    begin
      J := I + 2;
      while (J <= Length(S)) and (S[J] in ['A'..'Z', 'a'..'z', '0'..'9', '_']) do Inc(J);
      if (J > I + 2) and (Copy(S, J, Length('@Initialize')) = '@Initialize') then
      begin
        Name := Copy(S, I + 2, J - I - 2);
        if Units.IndexOf(Name) < 0 then Units.Add(Name);
        I := J;
        Continue;
      end;
    end;
    Inc(I);
  end;
end;

function ModuleFileOf(Module: HMODULE): string;
var
  Buf: array[0..MAX_PATH - 1] of Char;
  N: Cardinal;
begin
  N := GetModuleFileName(Module, Buf, MAX_PATH);
  if N = 0 then Result := '' else Result := Copy(Buf, 1, N);
end;

{ the .bpi of a C++Builder package that has no package info table (the sample controls'
  bcbsmp60.bpl, a C++ package of a project's): beside the .bpl, or in the C++ library
  folders, under the package's name without the version - bcbsmp60.bpl, bcbsmp.bpi }
function CppPackageBpiOfFile(const FileName: string): string;
var
  Dir, Base: string;
  Dirs: TStringList;
  I: Integer;

  function BpiIn(const D: string): string;
  var
    P: string;
  begin
    P := IncludeTrailingPathDelimiter(D) + Base + '.bpi';
    if FileExists(P) then Result := P else Result := '';
  end;

begin
  Result := '';
  if not SameText(ExtractFileExt(FileName), '.bpl') then Exit;
  Dir := ExtractFilePath(FileName);
  Base := ChangeFileExt(ExtractFileName(FileName), '');
  Result := BpiIn(Dir);
  if Result <> '' then Exit;
  if (Length(Base) > 2) and (Copy(Base, Length(Base) - 1, 2) = '60') then
    Base := Copy(Base, 1, Length(Base) - 2);
  Dirs := TStringList.Create;
  try
    { the package's folder and the C++ library next to it, where the IDE's folder is as well;
      then Delphi's/C++Builder's own, from the environment (SdDelphiDir sets DELPHI) }
    Dirs.Add(Dir);
    Dirs.Add(Dir + '..\lib');
    Dirs.Add(Dir + '..\lib\obj');
    Dirs.Add(Dir + '..\lib\release');
    Dirs.Add(ExtractFilePath(ParamStr(0)) + '..\lib');
    Dirs.Add(ExtractFilePath(ParamStr(0)) + '..\lib\obj');
    Dirs.Add(ExtractFilePath(ParamStr(0)) + '..\lib\release');
    for I := 0 to 1 do
    begin
      if I = 0 then
        Dir := GetEnvironmentVariable('BCB')
      else
        Dir := GetEnvironmentVariable('DELPHI');
      if Dir <> '' then
      begin
        Dirs.Add(Dir + '\lib');
        Dirs.Add(Dir + '\lib\obj');
        Dirs.Add(Dir + '\lib\release');
      end;
    end;
    for I := 0 to Dirs.Count - 1 do
    begin
      Result := BpiIn(Dirs[I]);
      if Result <> '' then Exit;
    end;
  finally
    Dirs.Free;
  end;
end;

{ test scan: a package's .bpi name and the packages it requires (as .bpl names) }
type
  TRequiresScan = record
    Bpi: string;
    Requires: TStringList;
  end;

procedure ScanPackageRequires(const Name: string; NameType: TNameType; Flags: Byte; Param: Pointer);
var
  S: ^TRequiresScan;
begin
  S := Param;
  case NameType of
    ntRequiresPackage:
      if S^.Requires <> nil then S^.Requires.Add(Name);
    ntDcpBpiName:
      S^.Bpi := Name;
  end;
end;

procedure CppAddRequiredPackages(Packages: TStrings);
var
  Mods: array[0..1023] of HMODULE;
  Need: Cardinal;
  I, K: Integer;
  Flags: Integer;
  Scan: TRequiresScan;
  Bpl, Bpi, Item, Part, S: string;
  BplToBpi, Requires, Deps, Seen: TStringList;
begin
  if (Packages = nil) or (Packages.Count = 0) then Exit;
  BplToBpi := TStringList.Create;
  Requires := TStringList.Create;
  Deps := TStringList.Create;
  Seen := TStringList.Create;
  try
    BplToBpi.CaseSensitive := False;
    Requires.CaseSensitive := False;
    Seen.CaseSensitive := False;
    for I := 0 to Packages.Count - 1 do
      Seen.Add(LowerCase(ExtractFileName(Packages[I])));
    if not EnumProcessModules(GetCurrentProcess, @Mods, SizeOf(Mods), Need) then Exit;
    { each loaded package's .bpi, its .bpl's name, and what it requires }
    for I := 0 to Integer(Need div SizeOf(HMODULE)) - 1 do
    begin
      if Mods[I] = 0 then Continue;
      { a package's table is its PACKAGEINFO resource, which Delphi and C++Builder packages
        both have; the '@GetPackageInfoTable' export is not in a C++ package's (bcbsmp60.bpl) }
      if FindResource(Mods[I], 'PACKAGEINFO', RT_RCDATA) = 0 then Continue;
      Scan.Bpi := '';
      Scan.Requires := TStringList.Create;
      try
        Flags := 0;
        try
          GetPackageInfo(Mods[I], @Scan, Flags, ScanPackageRequires);
        except
          Continue;
        end;
        { a design package is loaded into the IDE, never linked into a program }
        if (Flags and pfDesignOnly) <> 0 then Continue;
        Bpi := Scan.Bpi;
        if Bpi = '' then Continue;
        if not SameText(ExtractFileExt(Bpi), '.bpi') then Bpi := Bpi + '.bpi';
        BplToBpi.Values[LowerCase(ExtractFileName(ModuleFileOf(Mods[I])))] := Bpi;
        Item := '';
        for K := 0 to Scan.Requires.Count - 1 do
          Item := Item + LowerCase(ExtractFileName(Scan.Requires[K])) + ';';
        Requires.Values[LowerCase(Bpi)] := Item;
      finally
        Scan.Requires.Free;
      end;
    end;
    { their closure, one that is not there yet added }
    I := 0;
    while I < Packages.Count do
    begin
      Bpi := LowerCase(ExtractFileName(Packages[I]));
      K := Requires.IndexOfName(Bpi);
      if K >= 0 then
      begin
        Deps.Text := StringReplace(Requires.Values[Requires.Names[K]], ';', #13#10, [rfReplaceAll]);
        for K := 0 to Deps.Count - 1 do
        begin
          Part := Trim(Deps[K]);
          if Part = '' then Continue;
          S := BplToBpi.Values[Part];
          if (S = '') or (Seen.IndexOf(S) >= 0) then Continue;
          Seen.Add(S);
          Packages.Add(S);
        end;
      end;
      Inc(I);
    end;
  finally
    Seen.Free;
    Deps.Free;
    Requires.Free;
    BplToBpi.Free;
  end;
end;

procedure CppRuntimePackageUnits(Units: TStrings);
var
  Mods: array[0..1023] of HMODULE;
  Need: Cardinal;
  I, J, Flags: Integer;
  Info: TPackageScan;
  Bpi, BpiPath: string;
  Seen, UnitKeys: TStringList;
begin
  Units.Clear;
  if not EnumProcessModules(GetCurrentProcess, @Mods, SizeOf(Mods), Need) then Exit;
  Seen := TStringList.Create;
  UnitKeys := TStringList.Create;
  try
    Seen.CaseSensitive := False;
    UnitKeys.CaseSensitive := False;
    for I := 0 to Integer(Need div SizeOf(HMODULE)) - 1 do
    begin
      if Mods[I] = 0 then Continue;
      Info.Bpi := '';
      Info.Units := TStringList.Create;
      try
        if GetProcAddress(Mods[I], '@GetPackageInfoTable') <> nil then
        begin
          { a Delphi package exports its table; other DLLs - the IDE's own, an expert's - do not }
          Flags := 0;
          try
            GetPackageInfo(Mods[I], @Info, Flags, ScanPackageInfo);
          except
            Continue;
          end;
          { a design package (dcl*.bpl) is loaded into the IDE, never linked into a program }
          if (Flags and pfDesignOnly) <> 0 then Continue;
          Bpi := Info.Bpi;
          if Bpi = '' then Continue;
          if not SameText(ExtractFileExt(Bpi), '.bpi') then Bpi := Bpi + '.bpi';
        end
        else
        begin
          { a C++Builder package has no package info table: its .bpi names the package, and
            its exports name the units - the sample controls' bcbsmp60.bpl among them }
          BpiPath := CppPackageBpiOfFile(ModuleFileOf(Mods[I]));
          if BpiPath = '' then Continue;
          Bpi := ExtractFileName(BpiPath);
          ScanCppPackageUnits(ModuleFileOf(Mods[I]), Info.Units);
        end;
        Bpi := ExtractFileName(Bpi);
        { one package once: the same run-time package can be loaded twice (two folders) }
        if Seen.IndexOf(Bpi) >= 0 then Continue;
        Seen.Add(Bpi);
        for J := 0 to Info.Units.Count - 1 do
          if UnitKeys.IndexOf(Info.Units[J]) < 0 then
          begin
            UnitKeys.Add(Info.Units[J]);
            Units.Add(LowerCase(Info.Units[J]) + '=' + Bpi);
          end;
      finally
        Info.Units.Free;
      end;
    end;
  finally
    Seen.Free;
    UnitKeys.Free;
  end;
end;

function CppRuntimePackageOfUnit(const UnitName: string): string;
var
  Map: TStringList;
  K: Integer;
begin
  Result := '';
  if UnitName = '' then Exit;
  Map := TStringList.Create;
  try
    CppRuntimePackageUnits(Map);
    K := Map.IndexOfName(LowerCase(UnitName));
    if K >= 0 then Result := Map.Values[Map.Names[K]];
  finally
    Map.Free;
  end;
end;

procedure CppIncludedUnits(const Text: string; Units: TStrings);
var
  Lines: TStringList;
  I, Q: Integer;
  S, Name, Ext: string;

  function IsBlank(C: Char): Boolean;
  begin
    Result := (C = ' ') or (C = #9);
  end;

  { the offset of the character that closes a name opened at S[1] ('<' or '"') }
  function EndOfName(const S: string; Opening: Char): Integer;
  var
    K: Integer;
    Closing: Char;
  begin
    if Opening = '<' then Closing := '>' else Closing := '"';
    K := 2;
    while (K <= Length(S)) and (S[K] <> Closing) do Inc(K);
    Result := K;
  end;

begin
  Lines := TStringList.Create;
  try
    Lines.Text := Text;
    for I := 0 to Lines.Count - 1 do
    begin
      S := TrimLeft(Lines[I]);
      if (S = '') or (S[1] <> '#') then Continue;
      S := TrimLeft(Copy(S, 2, MaxInt));
      if UpperCase(Copy(S, 1, 7)) <> 'INCLUDE' then Continue;
      Delete(S, 1, 7);
      if (S <> '') and not IsBlank(S[1]) then Continue;     // "#included"
      S := TrimLeft(S);
      if S = '' then Continue;
      if not ((S[1] = '<') or (S[1] = '"')) then Continue;
      Q := EndOfName(S, S[1]);
      if Q > Length(S) then Continue;
      Name := StringReplace(Copy(S, 2, Q - 2), '/', '\', [rfReplaceAll]);
      Name := ExtractFileName(Name);
      Ext := LowerCase(ExtractFileExt(Name));
      if (Ext <> '.h') and (Ext <> '.hpp') and (Ext <> '.hh') and (Ext <> '.hxx') then Continue;
      Name := LowerCase(ChangeFileExt(Name, ''));
      if (Name = '') or (Units.IndexOf(Name) >= 0) then Continue;
      Units.Add(Name);
    end;
  finally
    Lines.Free;
  end;
end;

end.
