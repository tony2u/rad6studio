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
  objects go to the project's output folder (the active build configuration's, with Win64
  under it). The VCL and its headers are RAD Studio's:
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
  BaseLibs: array[0..9] of string = ('rtl', 'vcl', 'vclx', 'dbrtl', 'vcldb', 'vclimg', 'vclwinx',
    'memmgr', 'cp64mt', 'import64');
  { the names the static C++ run-time has had: the first the RAD Studio has }
  CppRuntimeLibs: array[0..3] of string = ('cc64', 'cg64', 'cp64', 'cp64mti');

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

{ the C++ Library | Win64 page's folders: RAD Studio's macros in them ($(BDS) and its include and
  library folders) }
function ExpandWin64(const Text, RadRoot: string): string;
var
  Root: string;
begin
  Root := ExcludeTrailingPathDelimiter(RadRoot);
  Result := StringReplace(Text, '$(BDS)', Root, [rfReplaceAll, rfIgnoreCase]);
  Result := StringReplace(Result, '$(BDSINCLUDE)', Root + '\include', [rfReplaceAll, rfIgnoreCase]);
  Result := StringReplace(Result, '$(BDSLIB)', Root + '\lib\win64\release', [rfReplaceAll, rfIgnoreCase]);
  { newer RAD Studio's 64-bit C++ headers live in dinkumware64 and refuse dinkumware }
  if DirectoryExists(Root + '\include\dinkumware64') then
  begin
    Root := Root + '\include\dinkumware';
    Result := StringReplace(Result, Root + ';', Root + '64;', [rfReplaceAll, rfIgnoreCase]);
    if (Length(Result) >= Length(Root)) and SameText(Copy(Result, Length(Result) - Length(Root) + 1, Length(Root)), Root) then
      Result := Copy(Result, 1, Length(Result) - Length(Root)) + Root + '64';
  end;
end;

{ the path of Target seen from the folder BaseDir: relative when both share a drive
  ("..\..\Unit1.cpp"), so the 64-bit compiler gets ASCII paths when the project folder has
  characters outside ASCII (it reads its command line as UTF-8); Target itself otherwise }
function RelPathFrom(const BaseDir, Target: string): string;
var
  BaseParts, DestParts: TStringList;
  Common, I: Integer;

  procedure SplitPath(const Path: string; Parts: TStringList);
  var
    S, Part: string;
    P: Integer;
  begin
    Parts.Clear;
    S := Path;
    if (Length(S) >= 2) and (S[2] = ':') then
    begin
      Parts.Add(Copy(S, 1, 2));
      Delete(S, 1, 2);
    end
    else if Copy(S, 1, 2) = '\\' then
    begin
      Parts.Add('\\');
      Delete(S, 1, 2);
    end;
    while S <> '' do
    begin
      P := Pos('\', S);
      if P = 0 then
      begin
        Part := S;
        S := '';
      end
      else
      begin
        Part := Copy(S, 1, P - 1);
        Delete(S, 1, P);
      end;
      if Part <> '' then Parts.Add(Part);
    end;
  end;

begin
  Result := Target;
  BaseParts := TStringList.Create;
  DestParts := TStringList.Create;
  try
    SplitPath(ExpandFileName(IncludeTrailingPathDelimiter(BaseDir)), BaseParts);
    SplitPath(ExpandFileName(Target), DestParts);
    if (BaseParts.Count = 0) or (DestParts.Count = 0) or
      (AnsiCompareText(BaseParts[0], DestParts[0]) <> 0) then Exit;
    Common := 1;
    while (Common < BaseParts.Count) and (Common < DestParts.Count) and
      (AnsiCompareText(BaseParts[Common], DestParts[Common]) = 0) do Inc(Common);
    Result := '';
    for I := Common to BaseParts.Count - 1 do Result := Result + '..\';
    for I := Common to DestParts.Count - 1 do
    begin
      if (Result <> '') and (Result[Length(Result)] <> '\') then Result := Result + '\';
      Result := Result + DestParts[I];
    end;
    if Result = '' then Result := '.';
  finally
    DestParts.Free;
    BaseParts.Free;
  end;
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
  RadRoot, Ver, Bcc, Brcc, Alias, Compat, OutDir, LibDir, Cmd, OutText, S, Name, Objs, Res, Libs, W64, Dfm,
  RelProject, RelSrc: string;
  Code: Cardinal;
  I, J, P2: Integer;
  HasCppRt: Boolean;
  Forms: Integer;
  U: TProjectUnit;
  L, LibNames, LibDirs: TStringList;
  R: TSearchRec;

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
  { the output folder of the active build configuration (the Win64 subfolder of its output
    directory, or of the project's): the objects, resources and the program go there }
  OutDir := IncludeTrailingPathDelimiter(ShortPathOf(IncludeTrailingPathDelimiter(P.OutputDir)));
  ForceDirectories(OutDir);
  P.MakeOutputDirs;
  { C++Builder 6's application template writes "WINAPI WinMain(...)" with no return type;
    the 64-bit compiler's headers define WINAPI empty and refuse the implicit int. A forced
    header includes the VCL headers and then gives WINAPI the missing int, for old and new
    projects alike; it sits beside the objects, so its name on the command line is ASCII }
  Compat := 'Rad6Compat.hpp';
  WriteFileU(OutDir + Compat,
    '#ifndef RAD6_BCC64_COMPAT_HPP'#13#10 +
    '#define RAD6_BCC64_COMPAT_HPP'#13#10 +
    '#include <vcl.h>'#13#10 +
    '#undef WINAPI'#13#10 +
    '#define WINAPI int'#13#10 +
    '#endif'#13#10);

  { the project's own resources: the .res its .rc files were compiled to }
  Res := '';
  for I := 0 to P.ResScriptCount - 1 do
    if FileExists(P.ResScripts[I].ResFileName) then
      begin
        CopyFile(PChar(P.ResScripts[I].ResFileName), PChar(OutDir + ExtractFileName(P.ResScripts[I].ResFileName)), False);
        Res := Res + ' ' + ExtractFileName(P.ResScripts[I].ResFileName);
      end;

  { the forms: TFORM1 RCDATA "Unit1.dfm" -> Unit1.res; the .dfm beside the unit counts even
    when the .bpr names no form for it (ilink64 takes no .dfm) }
  for I := 0 to P.UnitCount - 1 do
  begin
    U := P.Units[I];
    Dfm := ChangeFileExt(U.FileName, '.dfm');
    if not FileExists(Dfm) then Continue;
    Name := ChangeFileExt(ExtractFileName(Dfm), '');
    { brcc32 cannot open a .dfm named by an absolute path with non-ASCII characters
      (8.3 names are off on many disks): copy it beside the .rc and name it relatively }
    CopyFile(PChar(Dfm), PChar(OutDir + ExtractFileName(Dfm)), False);
    L := TStringList.Create;
    try
      if U.FormName <> '' then
        L.Add(FormClassOf(Dfm, U.FormName) + ' RCDATA ' + Quote(ExtractFileName(Dfm)))
      else
        L.Add(FormClassOf(Dfm, Name) + ' RCDATA ' + Quote(ExtractFileName(Dfm)));
      L.SaveToFile(OutDir + Name + '.rc');
    finally
      L.Free;
    end;
    if FileExists(Brcc) then
      Run(Quote(ShortPathOf(Brcc)) + ' -fo' + Name + '.res ' + Quote(Name + '.rc'), OutDir);
    if not FileExists(OutDir + Name + '.res') then
    begin
      Message(c64Error, Dfm, 0, 0, 'the form''s resource could not be compiled: ' + OutDir + Name + '.res');
      Exit;
    end;
    Res := Res + ' ' + Name + '.res';
  end;

  { the .dfm files of the project: a project whose .bpr lists no form still has them; each is
    copied into the Win64 folder too - ilink64 asks for the .dfm a unit's .obj names }
  Forms := 0;
  if FindFirst(P.Dir + '*.dfm', faAnyFile, R) = 0 then
  try
    repeat
      Dfm := P.Dir + R.Name;
      Name := ChangeFileExt(R.Name, '');
      Inc(Forms);
      CopyFile(PChar(Dfm), PChar(OutDir + R.Name), False);
      if Pos(LowerCase(' ' + Name + '.res'), LowerCase(Res)) > 0 then Continue;
      L := TStringList.Create;
      try
        L.Add(FormClassOf(Dfm, Name) + ' RCDATA ' + Quote(R.Name));
        L.SaveToFile(OutDir + Name + '.rc');
      finally
        L.Free;
      end;
      if FileExists(Brcc) then
        Run(Quote(ShortPathOf(Brcc)) + ' -fo' + Name + '.res ' + Quote(Name + '.rc'), OutDir);
      if not FileExists(OutDir + Name + '.res') then
      begin
        Message(c64Error, Dfm, 0, 0, 'the form''s resource could not be compiled: ' + OutDir + Name + '.res');
        Exit;
      end;
      Res := Res + ' ' + Name + '.res';
    until FindNext(R) <> 0;
  finally
    FindClose(R);
  end;
  if Forms = 0 then
    Message(c64Info, '', 0, 0, '[Hint] no .dfm file found in ' + P.Dir);

  { the includes: the project's folder (seen relatively from the output folder, so the
    compiler gets ASCII names when the project folder has non-ASCII characters), the aliases,
    and the C++ Library | Win64 page's }
  RelProject := ExcludeTrailingPathDelimiter(RelPathFrom(P.OutputDir, P.Dir));
  S := ' -I' + Quote(RelProject) + ' -I' + Quote(Alias);
  W64 := ExpandWin64(EnvOptions.CppWin64IncludePath, RadRoot);
  L := TStringList.Create;
  try
    L.Delimiter := ';';
    L.DelimitedText := W64;
    for I := 0 to L.Count - 1 do
    begin
      Name := Trim(L[I]);
      if Name = '' then Continue;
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
    RelSrc := RelPathFrom(P.OutputDir, U.FileName);
    Cmd := Quote(Bcc) + ' -c -tWM -include ' + Quote(Compat) + S + ' -o ' + Quote(Name + '.obj') + ' ' + Quote(RelSrc);
    if Run(Cmd, OutDir) <> 0 then Exit;
    Objs := Objs + ' ' + Name + '.obj';
  end;

  { the libraries: the C++ Library | Win64 page's folders and RAD Studio's, and the packages the
    project names (tee.lib -> Tee.a) }
  LibDir := RadRoot + 'lib\win64\release\';
  Libs := '';
  LibDirs := TStringList.Create;
  LibNames := TStringList.Create;
  try
    W64 := ExpandWin64(EnvOptions.CppWin64LibraryPath, RadRoot);
    L := TStringList.Create;
    try
      L.Delimiter := ';';
      L.DelimitedText := W64;
      for I := 0 to L.Count - 1 do
        if Trim(L[I]) <> '' then
        begin
          Name := IncludeTrailingPathDelimiter(Trim(L[I]));
          LibDirs.Add(Name);
          Libs := Libs + ' -L' + Quote(ShortPathOf(ExcludeTrailingPathDelimiter(Name)));
        end;
    finally
      L.Free;
    end;
    LibDirs.Add(LibDir);
    HasCppRt := False;
    { the base libraries, each only where this RAD Studio has it: newer versions split the VCL
      into more libraries (vclwinx, vclimg ...), XE3's fewer }
    for I := Low(BaseLibs) to High(BaseLibs) do
      for J := 0 to LibDirs.Count - 1 do
        if FileExists(LibDirs[J] + BaseLibs[I] + '.a') then
        begin
          Libs := Libs + ' ' + Quote(ShortPathOf(LibDirs[J] + BaseLibs[I] + '.a'));
          if SameText(BaseLibs[I], 'cp64mt') then HasCppRt := True;
          Break;
        end;
    { the C++ run-time's: an older RAD Studio has no cp64mt, its static C++ run-time under
      another name (cc64, cg64, cp64 ...) }
    if not HasCppRt then
      for I := 0 to High(CppRuntimeLibs) do
        for J := 0 to LibDirs.Count - 1 do
          if FileExists(LibDirs[J] + CppRuntimeLibs[I] + '.a') then
          begin
            Libs := Libs + ' ' + Quote(ShortPathOf(LibDirs[J] + CppRuntimeLibs[I] + '.a'));
            Break;
          end;
    LibNames.Text := StringReplace(P.CppMacro('SPARELIBS'), ' ', #13#10, [rfReplaceAll]);
    for I := 0 to LibNames.Count - 1 do
    begin
      Name := ChangeFileExt(Trim(LibNames[I]), '.a');
      if Name = '.a' then Continue;
      if Pos(UpperCase(Quote(LibDir + Name)), UpperCase(Libs)) > 0 then Continue;
      for J := 0 to LibDirs.Count - 1 do
        if FileExists(LibDirs[J] + Name) then
        begin
          Libs := Libs + ' ' + Quote(ShortPathOf(LibDirs[J] + Name));
          { TeeChart's chart needs its editors' library too }
          if SameText(Name, 'tee.a') and FileExists(LibDirs[J] + 'TeeUI.a') then
            Libs := Libs + ' ' + Quote(ShortPathOf(LibDirs[J] + 'TeeUI.a'));
          Break;
        end;
    end;
  finally
    LibNames.Free;
    LibDirs.Free;
  end;

  Cmd := Quote(Bcc) + ' -tWM -o ' + Quote(ExtractFileName(P.ExeName)) + ' ' + Objs + Res + Libs;
  if Run(Cmd, OutDir) <> 0 then Exit;
  Result := FileExists(P.ExeName);
  if not Result then
    Message(c64Error, P.FileName, 0, 0, 'bcc64 reported success, but ' + P.ExeName + ' is not there');
end;

end.



