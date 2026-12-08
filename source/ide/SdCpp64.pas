{**********************************************************}
{                                                          }
{     RAD Studio                                            }
{                                                          }
{     Copyright (c) 2026 iznoguuud                         }
{     Licensed under the MIT License: see LICENSE.txt      }
{                                                          }
{**********************************************************}

unit SdCpp64;

{ A C++Builder 6 project built for Win64 with RAD Studio XE3 or later: bcc64, C++Builder's
  64-bit compiler, compiles its .cpp files and links them with ilink64. The program and its
  objects go to the Win64 subfolder of the project's. The VCL and its headers are RAD Studio's:
  the port writes the aliases of the unit-scoped headers (Chart.hpp -> VCLTee.Chart.hpp), turns
  the forms' .dfm files into the .res files ilink64 takes, and maps the packages of SPARELIBS
  (tee.lib ...) to RAD Studio's Win64 libraries (Tee.a ...). }

interface

uses
  SdProject;

type
  { a message of the compile: where it is ('' no file) and what it says }
  TSdCpp64Kind = (c64Info, c64Warning, c64Error);
  TSdCpp64Message = procedure(Kind: TSdCpp64Kind; const FileName: string; Line, Col: Integer;
    const Text: string) of object;

{ builds P for Win64: False when a tool failed or the program is not there }
function BuildCpp64(P: TSdProject; Build: Boolean; Message: TSdCpp64Message): Boolean;

implementation

uses
  Windows, SysUtils, Classes, SdEnvOptions, SdFileNames, SdDelphiDir;

const
  { the run-time and VCL libraries every Win64 program links }
  BaseLibs: array[0..8] of string = ('rtl', 'vcl', 'vclx', 'vcldb', 'vclimg', 'vclwinx',
    'memmgr', 'cp64mt', 'import64');

function Quote(const S: string): string;
begin
  Result := '"' + S + '"';
end;

{ the short (8.3) form: bcc64 splits a -I path with spaces again in its response file }
function ShortPathOf(const Path: string): string;
var
  Buf: array[0..MAX_PATH - 1] of Char;
begin
  if GetShortPathName(PChar(ExcludeTrailingPathDelimiter(Path)), Buf, MAX_PATH) > 0 then
    Result := Buf
  else
    Result := ExcludeTrailingPathDelimiter(Path);
end;

{ a header for every unit-scoped header of RAD Studio: <Chart.hpp> is <VCLTee.Chart.hpp> there,
  <Forms.hpp> is <Vcl.Forms.hpp> (a C++Builder 6 project includes the first names) }
function HeaderAliases(const RadRoot, RadVersion: string): string;
var
  Dirs: TStringList;
  R: TSearchRec;
  I, P: Integer;
  Base, Alias, Target: string;
  L: TStringList;
begin
  Result := IncludeTrailingPathDelimiter(GetEnvironmentVariable('LOCALAPPDATA') +
    '\RAD Studio\Win64 include\' + RadVersion);
  ForceDirectories(Result);
  Dirs := TStringList.Create;
  L := TStringList.Create;
  try
    Dirs.Add(RadRoot + 'include\windows\vcl');
    Dirs.Add(RadRoot + 'include\windows\rtl');
    Dirs.Add(RadRoot + 'include\windows');
    for I := 0 to Dirs.Count - 1 do
    begin
      if FindFirst(Dirs[I] + '\*.hpp', faAnyFile, R) <> 0 then Continue;
      try
        repeat
          Base := ChangeFileExt(R.Name, '');
          P := LastDelimiter('.', Base);
          if P = 0 then Continue;
          Alias := Copy(Base, P + 1, MaxInt) + '.hpp';
          Target := Result + Alias;
          if FileExists(Target) then Continue;
          L.Clear;
          L.Add('#include <' + R.Name + '>');
          L.SaveToFile(Target);
        until FindNext(R) <> 0;
      finally
        FindClose(R);
      end;
    end;
  finally
    L.Free;
    Dirs.Free;
  end;
end;

{ the class of the form a .dfm holds: its first text line, or T<Name> }
function FormClassOf(const Dfm, Name: string): string;
var
  S: string;
  F: TextFile;
  P: Integer;
begin
  Result := 'T' + Name;
  AssignFile(F, Dfm);
  try
    Reset(F);
    if not Eof(F) then
    begin
      ReadLn(F, S);
      S := Trim(S);
      if Pos('object ', LowerCase(S)) = 1 then
      begin
        P := Pos(': ', S);
        if P > 0 then
        begin
          Result := Trim(Copy(S, P + 2, MaxInt));
          P := Pos(' ', Result);
          if P > 0 then Result := Copy(Result, 1, P - 1);
        end;
      end;
    end;
  finally
    CloseFile(F);
  end;
end;

function BuildCpp64(P: TSdProject; Build: Boolean; Message: TSdCpp64Message): Boolean;
var
  RadRoot, Ver, Bcc, Brcc, Alias, OutDir, LibDir, Cmd, OutText, S, Name, Objs, Res, Libs: string;
  Code: Cardinal;
  I, J, P2: Integer;
  U: TProjectUnit;
  L, LibNames: TStringList;

  { clang's "Unit1.cpp:12:5: error: text", ilink64's "Error: ..." }
  procedure Write(const Text: string);
  var
    Lines: TStringList;
    I, A, C, Ln, Col: Integer;
    S, Pre, Body, F: string;
    Kind: TSdCpp64Kind;
  begin
    Lines := TStringList.Create;
    try
      Lines.Text := Text;
      for I := 0 to Lines.Count - 1 do
      begin
        S := Trim(Lines[I]);
        if S = '' then Continue;
        if (Pos('Embarcadero C++', S) = 1) or (Pos('Copyright (c)', S) = 1) or
          (Pos('Turbo Incremental Link', S) = 1) or (Pos('argument unused during compilation', S) > 0) then
          Continue;
        Kind := c64Info;
        A := Pos(': error: ', S);
        if A > 0 then Kind := c64Error
        else
        begin
          A := Pos(': warning: ', S);
          if A > 0 then Kind := c64Warning
          else A := Pos(': note: ', S);
        end;
        if A > 0 then
        begin
          Pre := Copy(S, 1, A - 1);
          if Kind = c64Error then Body := Trim(Copy(S, A + 8, MaxInt))
          else if Kind = c64Warning then Body := Trim(Copy(S, A + 10, MaxInt))
          else Body := Trim(Copy(S, A + 7, MaxInt));
          Col := 0;
          Ln := 0;
          C := LastDelimiter(':', Pre);
          if C > 0 then
          begin
            Col := StrToIntDef(Copy(Pre, C + 1, MaxInt), 0);
            Pre := Copy(Pre, 1, C - 1);
            C := LastDelimiter(':', Pre);
            if C > 0 then
            begin
              Ln := StrToIntDef(Copy(Pre, C + 1, MaxInt), 0);
              Pre := Copy(Pre, 1, C - 1);
            end;
          end;
          F := Pre;
          if (F <> '') and not IsAbsolutePath(F) then F := ExpandFileName(P.Dir + F);
          if Kind = c64Info then
          begin
            if F <> '' then Message(c64Info, F, Ln, Col, Body) else Message(c64Info, P.FileName, 0, 0, S);
          end
          else Message(Kind, F, Ln, Col, Body);
          Continue;
        end;
        if (Pos('Fatal:', S) = 1) or (Pos('Error:', S) = 1) then
          Message(c64Error, '', 0, 0, S)
        else Message(c64Info, '', 0, 0, S);
      end;
    finally
      Lines.Free;
    end;
  end;

  function Run(const CmdLine, Dir: string): Integer;
  begin
    if not RunConsoleTool(CmdLine, Dir, OutText, Code) then
    begin
      Message(c64Error, '', 0, 0, 'Cannot run ' + CmdLine);
      Result := -1;
      Exit;
    end;
    Write(OutText);
    Result := Integer(Code);
  end;

begin
  Result := False;
  RadRoot := RadStudioRoot;
  Ver := RadStudioVersion;
  Bcc := Bcc64Exe;
  if Bcc = '' then
  begin
    Message(c64Error, P.FileName, 0, 0, RadStudioMissing + '. A Win64 build cannot be compiled.');
    Exit;
  end;
  Brcc := RadRoot + 'bin\brcc32.exe';
  Alias := ShortPathOf(HeaderAliases(RadRoot, Ver));
  OutDir := ShortPathOf(IncludeTrailingPathDelimiter(P.Dir + PlatformNames[spWin64]));
  ForceDirectories(OutDir);
  P.MakeOutputDirs;

  { the project's own resources: the .res its .rc files were compiled to }
  Res := '';
  for I := 0 to P.ResScriptCount - 1 do
    if FileExists(P.ResScripts[I].ResFileName) then
      Res := Res + ' ' + Quote(P.ResScripts[I].ResFileName);

  { the forms: TFORM1 RCDATA "Unit1.dfm" -> Unit1.res }
  for I := 0 to P.UnitCount - 1 do
  begin
    U := P.Units[I];
    if not U.HasForm or not FileExists(U.FormFileName) then Continue;
    Name := ChangeFileExt(ExtractFileName(U.FormFileName), '');
    L := TStringList.Create;
    try
      L.Add(FormClassOf(U.FormFileName, U.FormName) + ' RCDATA ' + Quote(U.FormFileName));
      L.SaveToFile(OutDir + Name + '.rc');
    finally
      L.Free;
    end;
    if FileExists(Brcc) then
      Run(Quote(Brcc) + ' -fo' + Quote(OutDir + Name + '.res') + ' ' + Quote(OutDir + Name + '.rc'),
        ExtractFilePath(U.FormFileName));
    if FileExists(OutDir + Name + '.res') then Res := Res + ' ' + Quote(OutDir + Name + '.res');
  end;

  { the includes: the project's folder, the aliases, the C++ Library page's own (Delphi 6's
    $(BCB) ones are Borland's 32-bit headers and stay out) }
  S := ' -I' + Quote(ShortPathOf(P.Dir)) + ' -I' + Quote(Alias);
  L := TStringList.Create;
  try
    L.Delimiter := ';';
    L.DelimitedText := EnvOptions.CppIncludePath;
    for I := 0 to L.Count - 1 do
    begin
      Name := Trim(L[I]);
      if (Name = '') or (Pos('$(', Name) > 0) then Continue;
      S := S + ' -I' + Quote(ShortPathOf(ExcludeTrailingPathDelimiter(Name)));
    end;
  finally
    L.Free;
  end;

  { the sources }
  Objs := '';
  for I := 0 to P.UnitCount - 1 do
  begin
    U := P.Units[I];
    if not FileExists(U.FileName) then Continue;
    Name := ChangeFileExt(ExtractFileName(U.FileName), '');
    Cmd := Quote(Bcc) + ' -c -tWM' + S + ' -o ' + Quote(OutDir + Name + '.obj') + ' ' + Quote(ShortPathOf(U.FileName));
    if Run(Cmd, OutDir) <> 0 then Exit;
    Objs := Objs + ' ' + Quote(OutDir + Name + '.obj');
  end;

  { the libraries: RAD Studio's Win64 ones, and the packages the project names }
  LibDir := RadRoot + 'lib\win64\release\';
  Libs := '';
  for I := Low(BaseLibs) to High(BaseLibs) do
    Libs := Libs + ' ' + Quote(ShortPathOf(LibDir + BaseLibs[I] + '.a'));
  LibNames := TStringList.Create;
  try
    LibNames.Text := StringReplace(P.CppMacro('SPARELIBS'), ' ', #13#10, [rfReplaceAll]);
    for I := 0 to LibNames.Count - 1 do
    begin
      Name := ChangeFileExt(Trim(LibNames[I]), '.a');
      if Name = '.a' then Continue;
      if Pos(UpperCase(Quote(LibDir + Name)), UpperCase(Libs)) > 0 then Continue;
      if FileExists(LibDir + Name) then
      begin
        Libs := Libs + ' ' + Quote(ShortPathOf(LibDir + Name));
        { TeeChart's chart needs its editors' library too }
        if SameText(Name, 'tee.a') and FileExists(LibDir + 'TeeUI.a') then
          Libs := Libs + ' ' + Quote(ShortPathOf(LibDir + 'TeeUI.a'));
      end;
    end;
  finally
    LibNames.Free;
  end;

  Cmd := Quote(Bcc) + ' -tWM -o ' + Quote(ShortPathOf(P.ExeName)) + ' ' + Objs + Res + Libs;
  if Run(Cmd, OutDir) <> 0 then Exit;
  Result := FileExists(P.ExeName);
  if not Result then
    Message(c64Error, P.FileName, 0, 0, 'bcc64 reported success, but ' + P.ExeName + ' is not there');
end;

end.


