unit SdCppIndex;
{ The VCL headers' types, as one index: cpp32 preprocesses an umbrella unit once (vcl.h with
  the full-header macros, the project's include folders and defines), the declaration parser
  reads every file of that output, and the types stay in memory for the insight to ask.

  The result is cached on disk, keyed by the parser version, the include folders, the macros and
  the C++Builder root: the first session of a project pays the build, the following ones load
  the cache (a fraction of the time) instead. }

interface

uses
  Windows, SysUtils, Classes, ExtCtrls, SdCppPrep, SdCppDecl;

type
  { where the index is: not started, being built in the background, there, or impossible }
  TCppIndexState = (isNone, isBuilding, isReady, isFailed);

  TCppIndex = class
  private
    FTypes: TCppTypes;          // what the insight reads (the UI thread's)
    FLocal: TCppTypes;          // the worker's, taken over when it is done
    FWorker: TThread;
    FWatch: TTimer;             // looks every 100 ms whether the worker is done
    FDone: Integer;             // the worker's flag: 1 when it left its results
    FOK: Boolean;               // ... and they are an index
    FState: TCppIndexState;
    FKey: string;
    FOnReady: TNotifyEvent;
    FDirs: TStringList;
    FDefines: TStringList;
    FRoot: string;
    FFiles: Integer;
    FBuildMs: Integer;
    FError: string;
    FCacheUsed: Boolean;
    FPartial: Boolean;
    procedure Work;
    procedure WatchTick(Sender: TObject);
    procedure TakeOverIfDone;
    function Run(const Umbrella, OutFile, Defines: string): Integer;
    function BuildInto(Target: TCppTypes): Boolean;
    function CacheKey: string;
    function CacheFile: string;
    function LoadCache(const FileName, Key: string): Boolean;
    procedure SaveCache(Target: TCppTypes; const FileName, Key: string);
  public
    constructor Create;
    destructor Destroy; override;
    { what to preprocess with: the include folders, the macros, and where cpp32 is }
    procedure Configure(const Dirs, Defines: TStrings; const CppRoot: string);
    { the index if it is here already (the disk cache is read at once); otherwise a build in a
      worker thread starts and False comes back - the UI thread is never held }
    function StartBuild: Boolean;
    { the same, then waits for the worker: a caller that must have the index now }
    function EnsureBuilt: Boolean;
    procedure Invalidate;
    { the UI thread, once a build ended (State says how it ended) }
    property OnReady: TNotifyEvent read FOnReady write FOnReady;
    property State: TCppIndexState read FState;
    property Types: TCppTypes read FTypes;
    property Files: Integer read FFiles;
    property BuildMs: Integer read FBuildMs;
    property Error: string read FError;
    { the types came from the disk cache, not from cpp32 }
    property CacheUsed: Boolean read FCacheUsed;
    { not every header could be preprocessed: the index is of less than the full VCL (or none) }
    property Partial: Boolean read FPartial;
  end;

implementation

const
  { the full VCL: every header of the two extensions too }
  UmbrellaText = '#pragma hdrstop'#13#10 +
    '#define INC_VCLEXT_HEADERS'#13#10 +
    '#define INC_VCLDB_HEADERS'#13#10 +
    '#include <vcl.h>'#13#10;
  UmbrellaDefs = '-DINC_VCLEXT_HEADERS -DINC_VCLDB_HEADERS';

  { what a full umbrella that fails leaves: vcl.h as it comes, then even only Windows' own types }
  UmbrellaPlain = '#pragma hdrstop'#13#10 +
    '#include <vcl.h>'#13#10;
  UmbrellaCore = '#pragma hdrstop'#13#10 +
    '#include <windows.h>'#13#10;

constructor TCppIndex.Create;
begin
  inherited Create;
  FTypes := TCppTypes.Create;
  FDirs := TStringList.Create;
  FDefines := TStringList.Create;
  FWatch := TTimer.Create(nil);
  FWatch.Interval := 100;
  FWatch.OnTimer := WatchTick;
  FWatch.Enabled := False;
  FState := isNone;
end;

destructor TCppIndex.Destroy;
begin
  FWatch.Enabled := False;
  FWatch.Free;
  { a build cannot be interrupted safely: it ends before the index goes }
  if FWorker <> nil then
  begin
    FWorker.WaitFor;
    FWorker.Free;
    FWorker := nil;
  end;
  FLocal.Free;
  FTypes.Free;
  FDirs.Free;
  FDefines.Free;
  inherited Destroy;
end;

type
  { the index's build, in a thread of its own: cpp32, the preprocessing output and the declaration
    parser take about a second, and the IDE stays usable meanwhile }
  TCppIndexWorker = class(TThread)
  private
    FIndex: TCppIndex;
  protected
    procedure Execute; override;
  public
    constructor Create(AIndex: TCppIndex);
  end;

constructor TCppIndexWorker.Create(AIndex: TCppIndex);
begin
  inherited Create(True);              // started when the index says so
  FreeOnTerminate := False;
  FIndex := AIndex;
end;

procedure TCppIndexWorker.Execute;
begin
  FIndex.Work;
end;

{ the worker: the build into FTypes of its own, then the flags the UI thread looks at }
procedure TCppIndex.Work;
var
  T: TCppTypes;
  Ok: Boolean;
begin
  T := TCppTypes.Create;
  try
    Ok := BuildInto(T);
    if Ok then
    begin
      SaveCache(T, CacheFile, FKey);    // the file, from this thread: it owns T here
      FLocal := T;
      T := nil;
    end;
  finally
    T.Free;
  end;
  FOK := Ok and (FLocal <> nil);
  if not FOK then
  begin
    FLocal.Free;
    FLocal := nil;
  end;
  InterlockedExchange(FDone, 1);
end;

procedure TCppIndex.WatchTick(Sender: TObject);
begin
  TakeOverIfDone;
end;

{ the UI thread: the worker's results become the index, then OnReady says so }
procedure TCppIndex.TakeOverIfDone;
var
  Ready: Boolean;
begin
  if (FState <> isBuilding) or (FDone = 0) then Exit;
  FDone := 0;
  FWatch.Enabled := False;
  if FWorker <> nil then
  begin
    FWorker.WaitFor;
    FWorker.Free;
    FWorker := nil;
  end;
  Ready := FOK;
  if Ready then
  begin
    FTypes.Free;
    FTypes := FLocal;
    FLocal := nil;
    FState := isReady;
  end
  else
    FState := isFailed;
  if Assigned(FOnReady) then
    FOnReady(Self);
end;

function TCppIndex.StartBuild: Boolean;
begin
  Result := False;
  if FState = isReady then
  begin
    Result := True;
    Exit;
  end;
  if FState in [isBuilding, isFailed] then Exit;
  if FRoot = '' then
  begin
    FError := 'no C++Builder root';
    FPartial := True;
    FState := isFailed;
    if Assigned(FOnReady) then
      FOnReady(Self);
    Exit;
  end;
  FKey := CacheKey;
  if LoadCache(CacheFile, FKey) then
  begin
    FCacheUsed := True;
    FPartial := False;
    FState := isReady;
    Result := True;
    Exit;
  end;
  FCacheUsed := False;
  FLocal := nil;
  FOK := False;
  FDone := 0;
  FWorker := TCppIndexWorker.Create(Self);
  FState := isBuilding;
  FWatch.Enabled := True;
  FWorker.Resume;
end;

function TCppIndex.EnsureBuilt: Boolean;
begin
  Result := StartBuild;
  if Result then Exit;
  { the caller must have it: the worker's results are taken here as they come }
  while FState = isBuilding do
  begin
    Sleep(5);
    TakeOverIfDone;
  end;
  Result := FState = isReady;
end;

procedure TCppIndex.Configure(const Dirs, Defines: TStrings; const CppRoot: string);
var
  I: Integer;
  Same: Boolean;
begin
  Same := SameText(FRoot, CppRoot) and (FDirs.Count = Dirs.Count) and
    (FDefines.Count = Defines.Count);
  if Same then
    for I := 0 to Dirs.Count - 1 do
      if not SameText(FDirs[I], Dirs[I]) then
      begin
        Same := False;
        Break;
      end;
  if Same then
    for I := 0 to Defines.Count - 1 do
      if FDefines[I] <> Defines[I] then
      begin
        Same := False;
        Break;
      end;
  if Same then Exit;
  FRoot := CppRoot;
  FDirs.Assign(Dirs);
  FDefines.Assign(Defines);
  Invalidate;
end;

procedure TCppIndex.Invalidate;
begin
  FWatch.Enabled := False;
  if FWorker <> nil then
  begin
    FWorker.WaitFor;
    FWorker.Free;
    FWorker := nil;
  end;
  FLocal.Free;
  FLocal := nil;
  FDone := 0;
  FOK := False;
  FState := isNone;
  FFiles := 0;
  FBuildMs := 0;
  FError := '';
  FPartial := False;
  FTypes.Clear;
end;

function TCppIndex.Run(const Umbrella, OutFile, Defines: string): Integer;
var
  P: string;
  I: Integer;
  D: string;
  Output: string;
begin
  P := Defines;
  for I := 0 to FDirs.Count - 1 do
  begin
    D := Trim(FDirs[I]);
    if D <> '' then
      P := P + ' -I"' + ExcludeTrailingPathDelimiter(D) + '"';
  end;
  for I := 0 to FDefines.Count - 1 do
    if Trim(FDefines[I]) <> '' then
      P := P + ' -D' + Trim(FDefines[I]);
  P := P + ' -o"' + OutFile + '" "' + Umbrella + '"';
  Result := RunTool(FRoot + '\Bin\cpp32.exe', P, ExtractFileDir(Umbrella), Output);
  if Result <> 0 then
    FError := Trim(Output);
end;

function TCppIndex.BuildInto(Target: TCppTypes): Boolean;
var
  Dir, Umbrella, OutFile: string;
  L: TStringList;
  Sources: TCppSources;
  Parser: TCppParser;
  I, Attempt: Integer;
  Texts: array[0..2] of string;
  Defs: array[0..2] of string;
  T0: Cardinal;
  Buf: array[0..MAX_PATH] of Char;
  N: DWORD;
begin
  Result := False;
  N := GetTempPath(SizeOf(Buf), Buf);
  Dir := IncludeTrailingPathDelimiter(Copy(Buf, 1, N)) + 'r6cpp';
  ForceDirectories(Dir);
  Umbrella := Dir + '\umbrella.cpp';
  OutFile := Dir + '\vcl.i';
  { the full VCL, then less: a project whose headers fail on the extension macros still gets an
    index of the rest, and one that fails on vcl.h entirely of the system headers }
  Texts[0] := UmbrellaText; Defs[0] := UmbrellaDefs;
  Texts[1] := UmbrellaPlain; Defs[1] := '';
  Texts[2] := UmbrellaCore; Defs[2] := '';
  T0 := GetTickCount;
  Attempt := -1;
  for I := 0 to High(Texts) do
  begin
    L := TStringList.Create;
    try
      L.Text := Texts[I];
      L.SaveToFile(Umbrella);
    finally
      L.Free;
    end;
    if FileExists(OutFile) then
      DeleteFile(OutFile);
    if Run(Umbrella, OutFile, Defs[I]) = 0 then
    begin
      Attempt := I;
      Break;
    end;
    { the error stays in FError: the next attempt may still work }
  end;
  if Attempt < 0 then
  begin
    FBuildMs := GetTickCount - T0;
    FPartial := True;
    Exit;
  end;
  Sources := TCppSources.Create;
  try
    try
      Sources.LoadPreprocessed(OutFile);
    except
      { a preprocessing that wrote what cannot be read: no index, as if it had failed }
      FPartial := True;
      Exit;
    end;
    Parser := TCppParser.Create(Target);
    try
      for I := 0 to Sources.Count - 1 do
        Parser.Parse(Sources[I]);
    finally
      Parser.Free;
    end;
    FFiles := Sources.Count;
  finally
    Sources.Free;
    DeleteFile(OutFile);
  end;
  FBuildMs := GetTickCount - T0;
  Result := Target.Count > 0;
  FPartial := (Attempt > 0) or not Result;
end;


{ the cache }

function KeyHash(const S: string): Cardinal;
var
  I: Integer;
begin
  Result := 2166136261;
  for I := 1 to Length(S) do
  begin
    Result := Result xor Cardinal(Ord(S[I]));
    Result := Result * 16777619;
  end;
end;

function TCppIndex.CacheKey: string;
var
  I: Integer;
begin
  Result := 'v2'#1 + FRoot;
  for I := 0 to FDirs.Count - 1 do
    Result := Result + #1 + LowerCase(Trim(FDirs[I]));
  for I := 0 to FDefines.Count - 1 do
    Result := Result + #2 + Trim(FDefines[I]);
end;

function TCppIndex.CacheFile: string;
var
  Dir: string;
  Buf: array[0..MAX_PATH] of Char;
  N: DWORD;
begin
  Dir := GetEnvironmentVariable('LOCALAPPDATA');
  if Dir = '' then
  begin
    N := GetTempPath(SizeOf(Buf), Buf);
    Dir := IncludeTrailingPathDelimiter(Copy(Buf, 1, N));
  end;
  Dir := IncludeTrailingPathDelimiter(Dir) + 'RADStudio\CppIndex';
  ForceDirectories(Dir);
  Result := Dir + '\' + IntToHex(KeyHash(CacheKey), 8) + '.bin';
end;

procedure PutInt(S: TStream; V: Integer);
begin
  S.WriteBuffer(V, SizeOf(V));
end;

function GetInt(S: TStream): Integer;
begin
  S.ReadBuffer(Result, SizeOf(Result));
end;

procedure PutStr(S: TStream; const V: string);
var
  N: Integer;
begin
  N := Length(V);
  S.WriteBuffer(N, SizeOf(N));
  if N > 0 then
    S.WriteBuffer(V[1], N);
end;

function GetStr(S: TStream): string;
var
  N: Integer;
begin
  Result := '';
  S.ReadBuffer(N, SizeOf(N));
  if (N < 0) or (N > 10000000) then
    raise Exception.Create('bad cache');
  if N > 0 then
  begin
    SetLength(Result, N);
    S.ReadBuffer(Result[1], N);
  end;
end;

function TCppIndex.LoadCache(const FileName, Key: string): Boolean;
var
  F: TMemoryStream;
  Magic: array[0..3] of Char;
  K: string;
  I, J, N, M: Integer;
  T: TCppType;
  Mem: TCppMember;
  T0: Cardinal;
begin
  Result := False;
  FTypes.Clear;
  FFiles := 0;
  if not FileExists(FileName) then Exit;
  T0 := GetTickCount;
  F := TMemoryStream.Create;
  F.LoadFromFile(FileName);
  F.Position := 0;
  try
    try
      F.ReadBuffer(Magic, SizeOf(Magic));
      if (Magic[0] <> 'R') or (Magic[1] <> '6') or (Magic[2] <> 'C') or (Magic[3] <> 'I') then Exit;
      K := GetStr(F);
      if K <> Key then Exit;
      N := GetInt(F);
      if (N < 0) or (N > 100000) then Exit;
      FFiles := GetInt(F);
      for I := 0 to N - 1 do
      begin
        T := TCppType.Create;
        try
          T.Kind := TCppDeclKind(GetInt(F));
          T.Name := GetStr(F);
          T.Prefix := GetStr(F);
          T.FileName := GetStr(F);
          T.Line := GetInt(F);
          T.IsForward := GetInt(F) <> 0;
          T.IsTemplate := GetInt(F) <> 0;
          M := GetInt(F);
          for J := 0 to M - 1 do
            T.Bases.Add(GetStr(F));
          M := GetInt(F);
          if (M < 0) or (M > 100000) then Exit;
          for J := 0 to M - 1 do
          begin
            Mem := TCppMember.Create;
            Mem.Kind := TCppMemberKind(GetInt(F));
            Mem.Name := GetStr(F);
            Mem.TypeName := GetStr(F);
            Mem.Params := GetStr(F);
            Mem.Access := TCppAccess(GetInt(F));
            Mem.Line := GetInt(F);
            T.Members.Add(Mem);
          end;
          FTypes.Add(T);
        except
          T.Free;
          raise;
        end;
      end;
      Result := FTypes.Count > 0;
    except
      FTypes.Clear;
      FFiles := 0;
      Result := False;
    end;
  finally
    F.Free;
    FBuildMs := GetTickCount - T0;
    if not Result then
      FBuildMs := 0;
  end;
end;

procedure TCppIndex.SaveCache(Target: TCppTypes; const FileName, Key: string);
var
  F: TMemoryStream;
  Magic: array[0..3] of Char;
  I, J: Integer;
  T: TCppType;
  Mem: TCppMember;
begin
  if Target.Count = 0 then Exit;
  F := TMemoryStream.Create;
  try
    try
      Magic[0] := 'R'; Magic[1] := '6'; Magic[2] := 'C'; Magic[3] := 'I';
      F.WriteBuffer(Magic, SizeOf(Magic));
      PutStr(F, Key);
      PutInt(F, Target.Count);
      PutInt(F, FFiles);
      for I := 0 to Target.Count - 1 do
      begin
        T := Target[I];
        PutInt(F, Ord(T.Kind));
        PutStr(F, T.Name);
        PutStr(F, T.Prefix);
        PutStr(F, T.FileName);
        PutInt(F, T.Line);
        PutInt(F, Ord(T.IsForward));
        PutInt(F, Ord(T.IsTemplate));
        PutInt(F, T.Bases.Count);
        for J := 0 to T.Bases.Count - 1 do
          PutStr(F, T.Bases[J]);
        PutInt(F, T.Members.Count);
        for J := 0 to T.Members.Count - 1 do
        begin
          Mem := TCppMember(T.Members[J]);
          PutInt(F, Ord(Mem.Kind));
          PutStr(F, Mem.Name);
          PutStr(F, Mem.TypeName);
          PutStr(F, Mem.Params);
          PutInt(F, Ord(Mem.Access));
          PutInt(F, Mem.Line);
        end;
      end;
      F.SaveToFile(FileName);
    except
      { a cache that cannot be written is only slower next time }
    end;
  finally
    F.Free;
  end;
end;

end.











