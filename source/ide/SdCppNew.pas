{**********************************************************}
{                                                          }
{     RAD6 Studio                                          }
{                                                          }
{     Copyright (c) 2026 iznoguuud                         }
{     Licensed under the MIT License: see LICENSE.txt      }
{                                                          }
{**********************************************************}

unit SdCppNew;

{ RAD6 Studio - the files of a new C++Builder application: the .bpr, the
  project's .cpp (WinMain), and one VCL form unit (.h, .cpp, .dfm).

  The templates are the ones C++Builder 6 writes for File | New | Application,
  with the project and unit names replaced. They are plain ASCII: bcc32 5.6
  reads the system code page unless the source has a BOM or a #pragma.

  WriteCppApplication is the whole writer, so the IDE and the tests make the
  same files. }

interface

uses
  Classes;

{ writes <Dir><ProjName>.bpr, <ProjName>.cpp, <UnitName>.h, <UnitName>.cpp
  and <UnitName>.dfm (FormName is the form's name, "Form1") }
procedure WriteCppApplication(const Dir, ProjName, UnitName, FormName: string);

{ writes <Dir><UnitName>.h/.cpp/.dfm: a new form unit of an open project (the
  .bpr is added to by TSdProject.AddCppUnit) }
procedure WriteCppFormUnit(const Dir, UnitName, FormName, ClassName: string);

{ writes <Dir><UnitName>.h/.cpp: a new unit without a form }
procedure WriteCppPlainUnit(const Dir, UnitName: string);
function CppPlainHeader(const UnitName: string): string;
function CppPlainSource(const UnitName: string): string;

(* the texts, for the tests and for later code generation *)
function CppProjectBpr(const ProjName, UnitName: string): string;
function CppMainSource(const ProjName, UnitName, FormName: string): string;
function CppUnitHeader(const UnitName, FormName, ClassName: string): string;
function CppUnitSource(const UnitName, FormName, ClassName: string): string;
function CppFormDfm(const FormName, ClassName: string): string;

{ the .bpr text with a unit in it: its .obj after OBJFILES, its .dfm after
  RESDEPEN (a unit with a form) and its <FILE> line in FILELIST (added once);
  RelFile is the file's name relative to the .bpr ('' - UnitName.cpp) }
function CppBprAddUnit(const Text, UnitName, FormName: string;
  const RelFile: string = ''): string;

{ the .bpr text without a unit: its .obj from OBJFILES, its .dfm from RESDEPEN
  and its <FILE> line }
function CppBprRemoveUnit(const Text, RelFile: string): string;

implementation

uses
  SysUtils;

const
  { the form of a new application: one label, so that the designer has
    something to show and to move }
  LabelCaption = 'Hello, RAD6 Studio';

function CppProjectBpr(const ProjName, UnitName: string): string;
begin
  Result :=
    '<?xml version=''1.0'' encoding=''utf-8'' ?>'#13#10 +
    '<!-- C++Builder XML Project - made by RAD6 Studio -->'#13#10 +
    '<PROJECT>'#13#10 +
    '  <MACROS>'#13#10 +
    '    <VERSION value="BCB.06.00"/>'#13#10 +
    '    <PROJECT value="' + ProjName + '.exe"/>'#13#10 +
    '    <OBJFILES value="' + ProjName + '.obj ' + UnitName + '.obj"/>'#13#10 +
    '    <RESFILES value=""/>'#13#10 +
    '    <IDLFILES value=""/>'#13#10 +
    '    <IDLGENFILES value=""/>'#13#10 +
    '    <DEFFILE value=""/>'#13#10 +
    '    <RESDEPEN value="$(RESFILES) ' + UnitName + '.dfm"/>'#13#10 +
    '    <LIBFILES value=""/>'#13#10 +
    '    <LIBRARIES value=""/>'#13#10 +
    '    <SPARELIBS value="vcl.lib rtl.lib"/>'#13#10 +
    '    <PACKAGES value="vcl.bpi rtl.bpi"/>'#13#10 +
    '    <PATHCPP value=".;"/>'#13#10 +
    '    <PATHPAS value=".;"/>'#13#10 +
    '    <PATHRC value=".;"/>'#13#10 +
    '    <PATHASM value=".;"/>'#13#10 +
    '    <DEBUGLIBPATH value="$(BCB)\lib\debug"/>'#13#10 +
    '    <RELEASELIBPATH value="$(BCB)\lib\release"/>'#13#10 +
    '    <LINKER value="ilink32"/>'#13#10 +
    '    <USERDEFINES value="_DEBUG"/>'#13#10 +
    '    <SYSDEFINES value="_RTLDLL;NO_STRICT;USEPACKAGES"/>'#13#10 +
    '    <MAINSOURCE value="' + ProjName + '.cpp"/>'#13#10 +
    '    <INCLUDEPATH value="$(BCB)\include;$(BCB)\include\vcl"/>'#13#10 +
    '    <LIBPATH value="$(BCB)\lib\obj;$(BCB)\lib\release"/>'#13#10 +
    '    <WARNINGS value="-w-par"/>'#13#10 +
    '    <OTHERFILES value=""/>'#13#10 +
    '  </MACROS>'#13#10 +
    '  <OPTIONS>'#13#10 +
    '    <IDLCFLAGS value="-src_suffix cpp -I$(BCB)\include -I$(BCB)\include\vcl -boa"/>'#13#10 +
    '    <CFLAG1 value="-Od -Hc -Vx -Ve -X- -r- -a8 -b- -k -y -v -vi- -c -tW -tWM"/>'#13#10 +
    '    <PFLAGS value="-$YD -$W -$O- -$A8 -v -JPHNE -M"/>'#13#10 +
    '    <RFLAGS value=""/>'#13#10 +
    '    <AFLAGS value="/mx /w2 /zd"/>'#13#10 +
    '    <LFLAGS value="-D&quot;&quot; -aa -Tpe -x -Gn -v"/>'#13#10 +
    '    <OTHERFILES value=""/>'#13#10 +
    '  </OPTIONS>'#13#10 +
    '  <LINKER>'#13#10 +
    '    <ALLOBJ value="c0w32.obj $(PACKAGES) Memmgr.Lib sysinit.obj $(OBJFILES)"/>'#13#10 +
    '    <ALLRES value="$(RESFILES)"/>'#13#10 +
    '    <ALLLIB value="$(LIBFILES) $(LIBRARIES) import32.lib cp32mti.lib"/>'#13#10 +
    '    <OTHERFILES value=""/>'#13#10 +
    '  </LINKER>'#13#10 +
    '  <FILELIST>'#13#10 +
    '      <FILE FILENAME="' + ProjName + '.cpp" FORMNAME="" UNITNAME="' + ProjName +
      '" CONTAINERID="CCompiler" DESIGNCLASS="" LOCALCOMMAND=""/>'#13#10 +
    '      <FILE FILENAME="' + UnitName + '.cpp" FORMNAME="Form1" UNITNAME="' + UnitName +
      '" CONTAINERID="CCompiler" DESIGNCLASS="" LOCALCOMMAND=""/>'#13#10 +
    '  </FILELIST>'#13#10 +
    '  <BUILDTOOLS>'#13#10 +
    '  </BUILDTOOLS>'#13#10 +
    '</PROJECT>'#13#10;
end;

function CppMainSource(const ProjName, UnitName, FormName: string): string;
begin
  Result :=
    '//---------------------------------------------------------------------------'#13#10 +
    ''#13#10 +
    '#include <vcl.h>'#13#10 +
    '#pragma hdrstop'#13#10 +
    ''#13#10 +
    'USEFORM("' + UnitName + '.cpp", ' + FormName + ');'#13#10 +
    '//---------------------------------------------------------------------------'#13#10 +
    'WINAPI WinMain(HINSTANCE, HINSTANCE, LPSTR, int)'#13#10 +
    '{'#13#10 +
    '  try'#13#10 +
    '  {'#13#10 +
    '    Application->Initialize();'#13#10 +
    '    Application->CreateForm(__classid(T' + FormName + '), &' + FormName + ');'#13#10 +
    '    Application->Run();'#13#10 +
    '  }'#13#10 +
    '  catch (Exception &exception)'#13#10 +
    '  {'#13#10 +
    '    Application->ShowException(&exception);'#13#10 +
    '  }'#13#10 +
    '  return 0;'#13#10 +
    '}'#13#10;
end;

function CppUnitHeader(const UnitName, FormName, ClassName: string): string;
begin
  Result :=
    '//---------------------------------------------------------------------------'#13#10 +
    ''#13#10 +
    '#ifndef ' + UnitName + 'H'#13#10 +
    '#define ' + UnitName + 'H'#13#10 +
    '//---------------------------------------------------------------------------'#13#10 +
    '#include <Classes.hpp>'#13#10 +
    '#include <Controls.hpp>'#13#10 +
    '#include <StdCtrls.hpp>'#13#10 +
    '#include <Forms.hpp>'#13#10 +
    '//---------------------------------------------------------------------------'#13#10 +
    'class ' + ClassName + ' : public TForm'#13#10 +
    '{'#13#10 +
    '__published:'#9'// IDE-managed Components'#13#10 +
    '  TLabel *Label1;'#13#10 +
    'private:'#9'// User declarations'#13#10 +
    'public:'#9#9'// User declarations'#13#10 +
    '  __fastcall ' + ClassName + '(TComponent* Owner);'#13#10 +
    '};'#13#10 +
    '//---------------------------------------------------------------------------'#13#10 +
    'extern PACKAGE ' + ClassName + ' *' + FormName + ';'#13#10 +
    '//---------------------------------------------------------------------------'#13#10 +
    '#endif'#13#10;
end;

function CppUnitSource(const UnitName, FormName, ClassName: string): string;
begin
  Result :=
    '//---------------------------------------------------------------------------'#13#10 +
    ''#13#10 +
    '#include <vcl.h>'#13#10 +
    '#pragma hdrstop'#13#10 +
    ''#13#10 +
    '#include "' + UnitName + '.h"'#13#10 +
    '//---------------------------------------------------------------------------'#13#10 +
    '#pragma package(smart_init)'#13#10 +
    '#pragma resource "*.dfm"'#13#10 +
    ClassName + ' *' + FormName + ';'#13#10 +
    '//---------------------------------------------------------------------------'#13#10 +
    '__fastcall ' + ClassName + '::' + ClassName + '(TComponent* Owner)'#13#10 +
    '  : TForm(Owner)'#13#10 +
    '{'#13#10 +
    '}'#13#10 +
    '//---------------------------------------------------------------------------'#13#10;
end;

function CppPlainHeader(const UnitName: string): string;
begin
  Result :=
    '//---------------------------------------------------------------------------'#13#10 +
    ''#13#10 +
    '#ifndef ' + UnitName + 'H'#13#10 +
    '#define ' + UnitName + 'H'#13#10 +
    '//---------------------------------------------------------------------------'#13#10 +
    '#endif'#13#10;
end;

function CppPlainSource(const UnitName: string): string;
begin
  Result :=
    '//---------------------------------------------------------------------------'#13#10 +
    ''#13#10 +
    '#include <vcl.h>'#13#10 +
    '#pragma hdrstop'#13#10 +
    ''#13#10 +
    '#include "' + UnitName + '.h"'#13#10 +
    '//---------------------------------------------------------------------------'#13#10 +
    '#pragma package(smart_init)'#13#10 +
    '//---------------------------------------------------------------------------'#13#10;
end;

function CppFormDfm(const FormName, ClassName: string): string;
begin
  Result :=
    'object ' + FormName + ': ' + ClassName + #13#10 +
    '  Left = 192'#13#10 +
    '  Top = 108'#13#10 +
    '  Width = 320'#13#10 +
    '  Height = 240'#13#10 +
    '  Caption = ''' + FormName + ''''#13#10 +
    '  Color = clBtnFace'#13#10 +
    '  Font.Charset = DEFAULT_CHARSET'#13#10 +
    '  Font.Color = clWindowText'#13#10 +
    '  Font.Height = -11'#13#10 +
    '  Font.Name = ''MS Sans Serif'''#13#10 +
    '  Font.Style = []'#13#10 +
    '  OldCreateOrder = False'#13#10 +
    '  PixelsPerInch = 96'#13#10 +
    '  TextHeight = 13'#13#10 +
    '  object Label1: TLabel'#13#10 +
    '    Left = 24'#13#10 +
    '    Top = 24'#13#10 +
    '    Width = 44'#13#10 +
    '    Height = 13'#13#10 +
    '    Caption = ''' + LabelCaption + ''''#13#10 +
    '  end'#13#10 +
    'end'#13#10;
end;

procedure WriteText(const FileName, Text: string);
var
  L: TStringList;
begin
  L := TStringList.Create;
  try
    L.Text := Text;
    L.SaveToFile(FileName);
  finally
    L.Free;
  end;
end;

procedure WriteCppApplication(const Dir, ProjName, UnitName, FormName: string);
var
  D: string;
begin
  D := IncludeTrailingPathDelimiter(Dir);
  ForceDirectories(D);
  WriteText(D + ProjName + '.bpr', CppProjectBpr(ProjName, UnitName));
  WriteText(D + ProjName + '.cpp', CppMainSource(ProjName, UnitName, FormName));
  WriteText(D + UnitName + '.h', CppUnitHeader(UnitName, FormName, 'T' + FormName));
  WriteText(D + UnitName + '.cpp', CppUnitSource(UnitName, FormName, 'T' + FormName));
  WriteText(D + UnitName + '.dfm', CppFormDfm(FormName, 'T' + FormName));
end;

procedure WriteCppFormUnit(const Dir, UnitName, FormName, ClassName: string);
var
  D: string;
begin
  D := IncludeTrailingPathDelimiter(Dir);
  ForceDirectories(D);
  WriteText(D + UnitName + '.h', CppUnitHeader(UnitName, FormName, ClassName));
  WriteText(D + UnitName + '.cpp', CppUnitSource(UnitName, FormName, ClassName));
  WriteText(D + UnitName + '.dfm', CppFormDfm(FormName, ClassName));
end;

procedure WriteCppPlainUnit(const Dir, UnitName: string);
var
  D: string;
begin
  D := IncludeTrailingPathDelimiter(Dir);
  ForceDirectories(D);
  WriteText(D + UnitName + '.h', CppPlainHeader(UnitName));
  WriteText(D + UnitName + '.cpp', CppPlainSource(UnitName));
end;

function CppBprAddUnit(const Text, UnitName, FormName: string;
  const RelFile: string = ''): string;
var
  S, Entry, Rel: string;
  I: Integer;

  { " Add" after the macro's value, unless the value already names it }
  procedure AppendMacro(const Name, Add: string);
  var
    A, B: Integer;
    Old: string;
  begin
    A := Pos(UpperCase('<' + Name + ' value="'), UpperCase(S));
    if A = 0 then Exit;
    Inc(A, Length(Name) + 9);
    B := A;
    while (B <= Length(S)) and (S[B] <> '"') do Inc(B);
    Old := Copy(S, A, B - A);
    if Pos(LowerCase(Add), LowerCase(Old)) > 0 then Exit;
    S := Copy(S, 1, B - 1) + ' ' + Add + Copy(S, B, MaxInt);
  end;

begin
  S := Text;
  if RelFile = '' then Rel := UnitName + '.cpp' else Rel := RelFile;
  AppendMacro('OBJFILES', ChangeFileExt(Rel, '.obj'));
  if FormName <> '' then AppendMacro('RESDEPEN', ChangeFileExt(Rel, '.dfm'));
  Entry := '      <FILE FILENAME="' + Rel + '" FORMNAME="' + FormName +
    '" UNITNAME="' + UnitName + '" CONTAINERID="CCompiler" DESIGNCLASS="" LOCALCOMMAND=""/>'#13#10;
  I := Pos('</FILELIST>', UpperCase(S));
  if (I > 0) and (Pos(UpperCase('FILENAME="' + Rel + '"'), UpperCase(S)) = 0) then
    S := Copy(S, 1, I - 1) + Entry + Copy(S, I, MaxInt);
  Result := S;
end;

function CppBprRemoveUnit(const Text, RelFile: string): string;
var
  S, Obj, Dfm: string;
  P, Q, R: Integer;

  { the item out of the macro's space-separated value }
  procedure RemoveFromMacro(const Name, Item: string);
  var
    A, B: Integer;
    Value: string;
  begin
    A := Pos(UpperCase('<' + Name + ' value="'), UpperCase(S));
    if A = 0 then Exit;
    Inc(A, Length(Name) + 9);
    B := A;
    while (B <= Length(S)) and (S[B] <> '"') do Inc(B);
    Value := ' ' + Copy(S, A, B - A) + ' ';
    if Pos(' ' + LowerCase(Item) + ' ', LowerCase(Value)) = 0 then Exit;
    Value := StringReplace(Value, ' ' + LowerCase(Item) + ' ', ' ', [rfReplaceAll, rfIgnoreCase]);
    Value := Trim(Value);
    S := Copy(S, 1, A - 1) + Value + Copy(S, B, MaxInt);
  end;

begin
  S := Text;
  Obj := ChangeFileExt(RelFile, '.obj');
  Dfm := ChangeFileExt(RelFile, '.dfm');
  RemoveFromMacro('OBJFILES', Obj);
  RemoveFromMacro('RESDEPEN', Dfm);
  { the <FILE> line }
  P := Pos(UpperCase('FILENAME="' + RelFile + '"'), UpperCase(S));
  if P > 0 then
  begin
    Q := P;
    while (Q > 1) and (S[Q - 1] <> #10) do Dec(Q);
    R := P;
    while (R <= Length(S)) and (S[R] <> #10) and (S[R] <> #13) do Inc(R);
    if (R <= Length(S)) and (S[R] = #13) then Inc(R);
    if (R <= Length(S)) and (S[R] = #10) then Inc(R);
    Delete(S, Q, R - Q);
  end;
  Result := S;
end;

end.