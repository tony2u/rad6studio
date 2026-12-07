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

procedure CppRuntimePackageUnits(Units: TStrings);
var
  Mods: array[0..1023] of HMODULE;
  Need: Cardinal;
  I, J, Flags: Integer;
  Info: TPackageScan;
  Bpi: string;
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
      { a Delphi package exports its table; other DLLs - the IDE's own, an expert's - do not }
      if GetProcAddress(Mods[I], '@GetPackageInfoTable') = nil then Continue;
      Info.Bpi := '';
      Info.Units := TStringList.Create;
      try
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
