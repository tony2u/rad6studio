unit SdCppPrep;
{ M0 prototype (not for trunk): run cpp32, then split its output back into one text
  per source file, with the source line numbers preserved.

  cpp32 writes each source line as
      /* <path> <line>: */<text>
  Macro expansions produce several such lines for one source line; they are appended
  to it, so the line numbering stays that of the original header. }

interface

uses Windows, SysUtils, Classes;

type
  { the text of one source file, by source line }
  TCppText = class
  private
    FName: string;
    FLines: array of string;
    FCount: Integer;
    FText: string;
    FLineOfs: array of Integer;
    procedure Build;
    function GetText: string;
    function GetLineCount: Integer;
  public
    constructor Create(const AName: string);
    procedure AddLine(LineNo: Integer; const Text: string);
    procedure SetRawText(const AText: string);
    function LineOf(Offset: Integer): Integer;      // 1-based line of a 1-based offset
    function Slice(Start, Len: Integer): string;
    property Name: string read FName;
    property Text: string read GetText;
    property LineCount: Integer read GetLineCount;
  end;

  { every file cpp32 reported on, in the order of their first line }
  TCppSources = class
  private
    FList: TList;
    FIndex: TStringList;
    function GetCount: Integer;
    function GetItem(Index: Integer): TCppText;
    function AddText(const AName: string): TCppText;
  public
    constructor Create;
    destructor Destroy; override;
    procedure Clear;
    procedure LoadPreprocessed(const FileName: string);
    function Find(const AName: string): TCppText;
    property Count: Integer read GetCount;
    property Items[Index: Integer]: TCppText read GetItem; default;
  end;

{ run a console tool, no window, stdout and stderr merged (ASCIZ output) }
function RunTool(const Exe, Params, WorkDir: string; out Output: string): Integer;

{ read a preprocessing output, but keep only the lines of one file }
procedure LoadPreprocessedOne(const FileName, OnlyFile: string; Text: TCppText);

{ cpp32 -I<root>\Include -I<root>\Include\vcl -o<OutFile> <SourceFile> }
function Preprocess(const Cpp32, BcbRoot, SourceFile, OutFile: string;
  out Output: string): Integer;

function LastPathName(const Path: string): string;

implementation

{ TCppText }

procedure LoadPreprocessedOne(const FileName, OnlyFile: string; Text: TCppText);
var
  F: TFileStream;
  Buf: PChar;
  Size, I, LineStart, LineEnd, P, Q, K, PathStart, PathLen, BodyStart: Integer;
  LineNo: Integer;
  S: string;
  OnlyName: string;
  OnlyLen: Integer;
  Ok: Boolean;
begin
  OnlyName := ExtractFileName(OnlyFile);
  OnlyLen := Length(OnlyName);
  if (OnlyLen = 0) or not FileExists(FileName) then Exit;
  F := TFileStream.Create(FileName, fmOpenRead or fmShareDenyNone);
  try
    Size := F.Size;
    if Size <= 0 then Exit;
    GetMem(Buf, Size + 1);
    try
      F.ReadBuffer(Buf^, Size);
      Buf[Size] := #0;
      LineStart := 0;
      for I := 0 to Size do
      begin
        if (I < Size) and (Buf[I] <> #10) then Continue;
        LineEnd := I;
        if (LineEnd > LineStart) and (Buf[LineEnd - 1] = #13) then
          Dec(LineEnd);
        if (LineEnd - LineStart > 8) and (Buf[LineStart] = '/') and
           (Buf[LineStart + 1] = '*') and (Buf[LineStart + 2] = ' ') then
        begin
          P := -1;
          Q := LineStart + 3;
          while Q + 3 < LineEnd do
          begin
            if (Buf[Q] = ':') and (Buf[Q + 1] = ' ') and (Buf[Q + 2] = '*') and
               (Buf[Q + 3] = '/') then
            begin
              P := Q;
              Break;
            end;
            Inc(Q);
          end;
          if P > LineStart + 4 then
          begin
            Q := P - 1;
            LineNo := 0;
            K := 0;
            while (Q > LineStart + 3) and (Buf[Q] in ['0'..'9']) do
            begin
              Inc(K);
              Dec(Q);
            end;
            if K > 0 then
            begin
              PathStart := LineStart + 3;
              PathLen := Q - PathStart;
              Ok := False;
              if PathLen >= OnlyLen then
              begin
                if (PathLen = OnlyLen) or (Buf[PathStart + PathLen - OnlyLen - 1] = '\') or
                   (Buf[PathStart + PathLen - OnlyLen - 1] = '/') then
                begin
                  Ok := True;
                  for K := 0 to OnlyLen - 1 do
                    if UpCase(Buf[PathStart + PathLen - OnlyLen + K]) <> UpCase(OnlyName[K + 1]) then
                    begin
                      Ok := False;
                      Break;
                    end;
                end;
              end;
              if Ok then
              begin
                { the line number: the digits before ': */' }
                K := Q + 1;
                while (K < P) and (Buf[K] = ' ') do
                  Inc(K);
                LineNo := 0;
                while (K < P) and (Buf[K] in ['0'..'9']) do
                begin
                  LineNo := LineNo * 10 + (Ord(Buf[K]) - Ord('0'));
                  Inc(K);
                end;
                if LineNo > 0 then
                begin
                  BodyStart := P + 4;
                  if BodyStart < LineEnd then
                  begin
                    SetString(S, Buf + BodyStart, LineEnd - BodyStart);
                    Text.AddLine(LineNo, S);
                  end
                  else
                    Text.AddLine(LineNo, '');
                end;
              end;
            end;
          end;
        end;
        LineStart := I + 1;
      end;
    finally
      FreeMem(Buf);
    end;
  finally
    F.Free;
  end;
end;

constructor TCppText.Create(const AName: string);
begin
  inherited Create;
  FName := AName;
end;

procedure TCppText.AddLine(LineNo: Integer; const Text: string);
var
  I: Integer;
begin
  if LineNo < 1 then Exit;
  if LineNo > FCount then
  begin
    if LineNo > Length(FLines) then
    begin
      I := Length(FLines);
      if I = 0 then
        I := 64;
      while I < LineNo do
        I := I * 2;
      SetLength(FLines, I);
    end;
    I := FCount;
    while I < LineNo do
    begin
      FLines[I] := '';
      Inc(I);
    end;
    FCount := LineNo;
  end;
  FLines[LineNo - 1] := FLines[LineNo - 1] + Text + ' ';
  FText := '';
end;

procedure TCppText.SetRawText(const AText: string);
var
  I, Start, N: Integer;
begin
  FCount := 0;
  SetLength(FLines, 0);
  FText := '';
  Start := 1;
  N := Length(AText);
  for I := 1 to N + 1 do
    if (I > N) or (AText[I] = #10) then
    begin
      if (I > Start) and (AText[I - 1] = #13) then
        AddLine(FCount + 1, Copy(AText, Start, I - 1 - Start))
      else
        AddLine(FCount + 1, Copy(AText, Start, I - Start));
      Start := I + 1;
    end;
end;

procedure TCppText.Build;
var
  I, Total, Off, L: Integer;
begin
  if FText <> '' then Exit;
  Total := 0;
  for I := 0 to FCount - 1 do
    Inc(Total, Length(FLines[I]) + 1);
  SetLength(FText, Total);
  SetLength(FLineOfs, FCount);
  Off := 1;
  for I := 0 to FCount - 1 do
  begin
    FLineOfs[I] := Off;
    L := Length(FLines[I]);
    if L > 0 then
      Move(FLines[I][1], FText[Off], L);
    FText[Off + L] := #10;
    Inc(Off, L + 1);
  end;
end;

function TCppText.GetText: string;
begin
  Build;
  Result := FText;
end;

function TCppText.GetLineCount: Integer;
begin
  Result := FCount;
end;

function TCppText.LineOf(Offset: Integer): Integer;
var
  Lo, Hi, Mid: Integer;
begin
  Build;
  if FCount = 0 then
  begin
    Result := 1;
    Exit;
  end;
  if Offset < FLineOfs[0] then
  begin
    Result := 1;
    Exit;
  end;
  Lo := 0;
  Hi := FCount - 1;
  while Lo < Hi do
  begin
    Mid := (Lo + Hi + 1) div 2;
    if FLineOfs[Mid] <= Offset then
      Lo := Mid
    else
      Hi := Mid - 1;
  end;
  Result := Lo + 1;
end;

function TCppText.Slice(Start, Len: Integer): string;
begin
  Result := Copy(Text, Start, Len);
end;

{ TCppSources }

constructor TCppSources.Create;
begin
  inherited Create;
  FList := TList.Create;
  FIndex := TStringList.Create;
  FIndex.CaseSensitive := False;
end;

destructor TCppSources.Destroy;
begin
  Clear;
  FIndex.Free;
  FList.Free;
  inherited Destroy;
end;

procedure TCppSources.Clear;
var
  I: Integer;
begin
  for I := 0 to FList.Count - 1 do
    TCppText(FList[I]).Free;
  FList.Clear;
  FIndex.Clear;
end;

function TCppSources.GetCount: Integer;
begin
  Result := FList.Count;
end;

function TCppSources.GetItem(Index: Integer): TCppText;
begin
  Result := TCppText(FList[Index]);
end;

function TCppSources.AddText(const AName: string): TCppText;
begin
  Result := TCppText.Create(AName);
  FList.Add(Result);
  FIndex.AddObject(LowerCase(AName), Result);
end;

function TCppSources.Find(const AName: string): TCppText;
var
  I: Integer;
begin
  Result := nil;
  if AName = '' then Exit;
  I := FIndex.IndexOf(LowerCase(AName));
  if I >= 0 then
    Result := TCppText(FIndex.Objects[I]);
end;

procedure TCppSources.LoadPreprocessed(const FileName: string);
var
  L: TStringList;
  I, P, Q, LineNo: Integer;
  S, Head, Path, Body: string;
  T: TCppText;
begin
  Clear;
  L := TStringList.Create;
  try
    L.LoadFromFile(FileName);
    T := nil;
    for I := 0 to L.Count - 1 do
    begin
      S := L[I];
      if Copy(S, 1, 3) <> '/* ' then Continue;
      P := Pos(': */', S);
      if P < 5 then Continue;
      Head := Copy(S, 4, P - 4);            // '<path> <line>'
      Body := Copy(S, P + 4, MaxInt);
      Q := LastDelimiter(' ', Head);
      if Q < 2 then Continue;
      Path := Copy(Head, 1, Q - 1);
      LineNo := StrToIntDef(Copy(Head, Q + 1, MaxInt), 0);
      if LineNo < 1 then Continue;
      if (T = nil) or not SameText(T.Name, Path) then
      begin
        T := Find(Path);
        if T = nil then
          T := AddText(Path);
      end;
      T.AddLine(LineNo, Body);
    end;
  finally
    L.Free;
  end;
end;

{ RunTool }

function RunTool(const Exe, Params, WorkDir: string; out Output: string): Integer;
var
  SA: TSecurityAttributes;
  SI: TStartupInfo;
  PI: TProcessInformation;
  ReadPipe, WritePipe: THandle;
  Cmd: string;
  Buf: array[0..8191] of Char;
  N, Avail: DWORD;
  Code: DWORD;
  Done: Boolean;

  procedure Drain;
  begin
    while PeekNamedPipe(ReadPipe, nil, 0, nil, @Avail, nil) and (Avail > 0) do
    begin
      N := 0;
      if not ReadFile(ReadPipe, Buf, SizeOf(Buf) - 1, N, nil) then Break;
      if N = 0 then Break;
      Buf[N] := #0;
      Output := Output + Copy(Buf, 1, N);
    end;
  end;

begin
  Result := -1;
  Output := '';
  FillChar(SA, SizeOf(SA), 0);
  SA.nLength := SizeOf(SA);
  SA.bInheritHandle := True;
  if not CreatePipe(ReadPipe, WritePipe, @SA, 0) then Exit;
  try
    FillChar(SI, SizeOf(SI), 0);
    SI.cb := SizeOf(SI);
    SI.dwFlags := STARTF_USESHOWWINDOW or STARTF_USESTDHANDLES;
    SI.wShowWindow := SW_HIDE;
    SI.hStdOutput := WritePipe;
    SI.hStdError := WritePipe;
    SI.hStdInput := GetStdHandle(STD_INPUT_HANDLE);
    Cmd := '"' + Exe + '" ' + Params;
    if not CreateProcess(nil, PChar(Cmd), nil, nil, True, $08000000, nil,
      PChar(WorkDir), SI, PI) then
      Exit;
    CloseHandle(WritePipe);
    WritePipe := 0;
    Done := False;
    while not Done do
    begin
      Drain;
      Done := WaitForSingleObject(PI.hProcess, 20) <> WAIT_TIMEOUT;
    end;
    Drain;
    Code := 0;
    if GetExitCodeProcess(PI.hProcess, Code) then
      Result := Integer(Code);
    CloseHandle(PI.hProcess);
    CloseHandle(PI.hThread);
  finally
    if WritePipe <> 0 then
      CloseHandle(WritePipe);
    CloseHandle(ReadPipe);
  end;
end;

function Preprocess(const Cpp32, BcbRoot, SourceFile, OutFile: string;
  out Output: string): Integer;
var
  P: string;
begin
  P := '-I"' + BcbRoot + '\Include" -I"' + BcbRoot + '\Include\vcl"';
  P := P + ' -o"' + OutFile + '" "' + SourceFile + '"';
  Result := RunTool(Cpp32, P, ExtractFileDir(SourceFile), Output);
end;

function LastPathName(const Path: string): string;
var
  I: Integer;
begin
  I := Length(Path);
  while (I > 0) and (Path[I] <> '\') and (Path[I] <> '/') do
    Dec(I);
  Result := Copy(Path, I + 1, MaxInt);
end;

end.
