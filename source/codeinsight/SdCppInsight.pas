unit SdCppInsight;
{ C++ code insight: the TCodeInsight entry points for C++ files, on the IDE's own index.

  M1: completion (after '.', '->', '::' and a plain prefix), parameter hints, Find Declaration
  and the tooltip. Error Insight, the structure views and the Code Explorer come next. }

interface

uses
  Windows, Classes, ExtCtrls, SysUtils, SdCodeInsight, SdDocComment, SdCppDecl, SdCppPrep,
  SdCppLex, SdCppModel, SdCppIndex, SdCppDiag, SdCppNav;

type
  TCppCppInsight = class(TCICppInsight)
  private
    FIndex: TCppIndex;
    FDiag: TCppDiag;
    FNav: TCppNav;
    FNavHash: Cardinal;
    FNavHeaderHash: Cardinal;
    FNavFile: string;
    FWarm: TTimer;
    FPump: TTimer;
    FWarmTries: Integer;
    FWarned: Boolean;                     // the index's degradation is in the status bar
    procedure WarnOnce(const Text: string);
    procedure NoteIndexState;
    procedure IndexReady(Sender: TObject);
    procedure WarmTimer(Sender: TObject);
    procedure PumpTimer(Sender: TObject);
    function NavFor(const FileName, Source: string): TCppNav;
    function GetIndex: TCppIndex;
    function Model(const FileName, Source: string): TCppModel;
  public
    constructor Create; override;
    destructor Destroy; override;
    function Handles(const FileName: string): Boolean; override;
    function GetCompletions(const FileName, Source: string; Pos: Integer;
      List: TCIItemList; out PrefixStart: Integer): Boolean; override;
    function GetParamHints(const FileName, Source: string; Pos: Integer;
      out Hints: TCIParamHintArray; out ActiveParam: Integer): Boolean; override;
    function FindDeclaration(const FileName, Source: string; Pos: Integer;
      out Item: TCIItem): Boolean; override;
    function GetHintDoc(const FileName, Source: string; Pos: Integer; out HintText: string;
      out Doc: TDocComment; WithDoc: Boolean = True): Boolean; override;
    function GetStructure(const FileName, Source: string): TCIStructNode; override;
    function GetExplorer(const FileName, Source: string): TCIExpNode; override;
    function GetNavigation(const FileName, Source: string): TCINavigation; override;
    function Diagnose(const FileName, Source: string; out Errors: TCIErrors;
      out Count: Integer): Boolean; override;
    procedure InvalidateFile(const FileName: string); override;
  end;

implementation

uses
  SdEditorPage;

{ the 1-based start of the identifier that ends right before the caret (Pos: 0-based) }
function IdentStartAt(const S: string; Pos: Integer): Integer;
var
  I: Integer;
begin
  I := Pos;
  while (I >= 1) and (I <= Length(S)) and IsIdentChar(S[I]) do
    Dec(I);
  Result := I + 1;
end;

function KindOf(const M: TCppMemberKind): TCIKind;
begin
  case M of
    mkField: Result := ckField;
    mkProperty: Result := ckProperty;
    mkMethod: Result := ckFunction;
    mkConstructor: Result := ckConstructor;
    mkDestructor: Result := ckDestructor;
    mkOperator: Result := ckFunction;
    mkEnum: Result := ckEnum;
  else
    Result := ckUnknown;
  end;
end;

{ the type of the expression that ends before the operator at Start (0-based offset of the
  identifier being typed); '' when there is no qualifier there }
function QualifierType(M: TCppModel; const Source: string; Start: Integer;
  out HasQualifier: Boolean): string;
var
  P: Integer;
begin
  Result := '';
  HasQualifier := False;
  P := Start;
  while (P > 0) and (Source[P] in [' ', #9, #13, #10]) do
    Dec(P);
  if P <= 0 then Exit;
  if (Source[P] = '>') and (P > 1) and (Source[P - 1] = '-') then
  begin
    HasQualifier := True;
    Result := M.TypeOfExprBefore(Source, P - 1);     // the '-' of '->'
  end
  else if (Source[P] = ':') and (P > 1) and (Source[P - 1] = ':') then
  begin
    HasQualifier := True;
    Result := M.TypeOfExprBefore(Source, P - 1);     // the first ':' of '::'
  end
  else if Source[P] = '.' then
  begin
    HasQualifier := True;
    Result := M.TypeOfExprBefore(Source, P);         // the '.'
  end;
end;

{ the distinct method names of the current file and of the VCL headers, for a plain prefix }

destructor TCppCppInsight.Destroy;
begin
  FPump.Free;
  FWarm.Free;
  FNav.Free;
  FDiag.Free;
  FIndex.Free;
  inherited Destroy;
end;

constructor TCppCppInsight.Create;
begin
  inherited Create;
  { the header index is built while the IDE is idle (WarmTimer), not on the first completion }
  FWarm := TTimer.Create(nil);
  FWarm.Interval := 2000;
  FWarm.OnTimer := WarmTimer;
  FWarm.Enabled := True;
  { Error Insight: a bcc32 run is followed a few times a second while it lasts }
  FPump := TTimer.Create(nil);
  FPump.Interval := 120;
  FPump.OnTimer := PumpTimer;
  FPump.Enabled := False;
end;

{ the VCL header index is built while the IDE is idle, so that the first completion in a C++
  file does not pay for it: every 2 s, at the first moment the user is not typing or moving the
  mouse (a cold build blocks the UI for about a second) }
function UserActive: Boolean;
var
  Info: TLastInputInfo;
begin
  Info.cbSize := SizeOf(Info);
  Result := GetLastInputInfo(Info) and (Cardinal(GetTickCount - Info.dwTime) < 1200);
end;

procedure TCppCppInsight.WarmTimer(Sender: TObject);
begin
  Inc(FWarmTries);
  if FWarmTries > 900 then             // half an hour of typing: not now
  begin
    FWarm.Enabled := False;
    Exit;
  end;
  if (IDE = nil) or UserActive then Exit;
  FWarm.Enabled := False;
  try
    GetIndex;
  except
    { the first completion tries again }
  end;
end;

{ a bcc32 run for Error Insight: its output is read here, and the page is told when it is done }
{ a bcc32 run for Error Insight: its output is read here, and the page is told when it is done }
procedure TCppCppInsight.PumpTimer(Sender: TObject);
begin
  if FDiag = nil then
  begin
    FPump.Enabled := False;
    Exit;
  end;
  if FDiag.Pump then
  begin
    FPump.Enabled := False;
    if Assigned(OnDiagnosticsReady) then
      OnDiagnosticsReady(FDiag.FileName);
  end;
end;

function TCppCppInsight.GetIndex: TCppIndex;
var
  Dirs, Defines: TStringList;
  Root: string;
begin
  if FIndex = nil then
  begin
    FIndex := TCppIndex.Create;
    FIndex.OnReady := IndexReady;
  end;
  Dirs := TStringList.Create;
  Defines := TStringList.Create;
  try
    Root := '';
    if IDE <> nil then
    begin
      IDE.CppIndexDirs(Dirs);
      IDE.CppIndexDefines(Defines);
      Root := IDE.CppToolRoot;
    end;
    FIndex.Configure(Dirs, Defines, Root);
  finally
    Defines.Free;
    Dirs.Free;
  end;
  { the cache is read here at once; a cold index is built in the background, so this never waits }
  FIndex.StartBuild;
  NoteIndexState;
  Result := FIndex;
end;

{ what the index's state means for the user: said once, in the status bar - never a dialog }
procedure TCppCppInsight.NoteIndexState;
begin
  if FIndex = nil then Exit;
  case FIndex.State of
    isReady:
      if FIndex.Partial then
        WarnOnce('C++ insight: the VCL header index is partial (a simpler header set was indexed).');
    isFailed:
      WarnOnce('C++ insight: the VCL headers could not be indexed; only the open file''s own types are used.');
  end;
end;

{ the background build ended (the index's timer): what it means for the user, and nothing else -
  the next completion asks the index again }
procedure TCppCppInsight.IndexReady(Sender: TObject);
begin
  NoteIndexState;
end;

{ a note in the status bar, the first time only }
procedure TCppCppInsight.WarnOnce(const Text: string);
begin
  if FWarned then Exit;
  FWarned := True;
  if IDE <> nil then
    IDE.ShowStatus(Text);       // the status bar, not a dialog nor the Messages view
end;

function TCppCppInsight.Model(const FileName, Source: string): TCppModel;
var
  Idx: TCppIndex;
  Hdr, HdrText: string;
  L: TStringList;

  procedure Merge(const H: string);
  begin
    if (H = '') or SameText(H, FileName) or not FileExists(H) then Exit;
    HdrText := '';
    if Assigned(OnGetSource) and OnGetSource(H, HdrText) then
      Result.AddFile(H, HdrText)          // the editor's text, unsaved changes too
    else
    begin
      L := TStringList.Create;
      try
        try
          L.LoadFromFile(H);
          Result.AddFile(H, L.Text);
        except
          { unreadable: the file adds nothing }
        end;
      finally
        L.Free;
      end;
    end;
  end;

begin
  Idx := GetIndex;
  Result := TCppModel.Create(Idx.Types);
  try
    Result.SetFile(FileName, Source);
    { a C++ form's class is in its header, not in the .cpp: without it Form1->Button1->
      cannot be answered }
    Hdr := ChangeFileExt(FileName, '.h');
    if not FileExists(Hdr) then
      Hdr := ChangeFileExt(FileName, '.hpp');
    Merge(Hdr);
  except
    Result.Free;
    raise;
  end;
end;

function TCppCppInsight.Handles(const FileName: string): Boolean;
begin
  Result := IsCppInsightFile(FileName);
end;

function TCppCppInsight.GetCompletions(const FileName, Source: string; Pos: Integer;
  List: TCIItemList; out PrefixStart: Integer): Boolean;
var
  M: TCppModel;
  Start1, I: Integer;
  TypeName, Prefix, Encl: string;
  HasQualifier: Boolean;
  Infos, LocalTypes: TList;
  Info: PTCppMemberInfo;
  Item: PCIItem;
  Ty: TCppType;
  SeenNames: TStringList;
begin
  Result := False;
  PrefixStart := Pos;
  if not Handles(FileName) or (List = nil) then Exit;
  if (Pos < 0) or (Pos > Length(Source)) then Exit;
  List.Clear;

  Start1 := IdentStartAt(Source, Pos);          // 1-based
  PrefixStart := Start1 - 1;                    // 0-based, as the popup takes it
  Prefix := Copy(Source, Start1, Pos - Start1 + 1);

  M := Model(FileName, Source);
  try
    TypeName := QualifierType(M, Source, PrefixStart, HasQualifier);
    if HasQualifier and (TypeName = '') then Exit;    // the type is not known: no list
    { the class the caret is in: its protected and private members are usable }
    Encl := M.EnclosingClass(Source, Pos);

    if HasQualifier then
    begin
      Infos := TList.Create;
      try
        if not M.MembersOfIn(TypeName, Encl, Infos) then Exit;
        for I := 0 to Infos.Count - 1 do
        begin
          Info := Infos[I];
          Item := List.Add;
          Item.Name := Info.Name;
          Item.Kind := KindOf(Info.Kind);
          Item.Decl := Info.Signature;
          Item.TypeName := Info.TypeName;
          Item.Params := Info.Params;
          Item.Scope := Info.DeclaredIn;
          case Info.Access of
            caPrivate: Item.Visibility := cvPrivate;
            caProtected: Item.Visibility := cvProtected;
            caPublished: Item.Visibility := cvPublished;
          else
            Item.Visibility := cvPublic;
          end;
          Item.FileName := '';        // a C++ item: no Pascal unit to parse for a doc comment
          Item.Line := Info.Line;
        end;
      finally
        for I := 0 to Infos.Count - 1 do
          Dispose(PTCppMemberInfo(Infos[I]));
        Infos.Free;
      end;
    end
    else
    begin
      { a plain prefix: the types whose name starts with it }
      SeenNames := TStringList.Create;
      LocalTypes := TList.Create;
      try
        M.TypesStartingWith(Prefix, LocalTypes);
        for I := 0 to LocalTypes.Count - 1 do
        begin
          Ty := TCppType(LocalTypes[I]);
          if SeenNames.IndexOf(Ty.Name) >= 0 then Continue;
          SeenNames.Add(Ty.Name);
          Item := List.Add;
          Item.Name := Ty.Name;
          Item.Kind := ckClass;
          Item.Decl := 'class ' + Ty.QualName;
          Item.Scope := Ty.Prefix;
          Item.Visibility := cvPublic;
          Item.FileName := '';        // a C++ item: no Pascal unit to parse for a doc comment
          Item.Line := Ty.Line;
        end;
      finally
        LocalTypes.Free;
        SeenNames.Free;
      end;
    end;
    Result := List.Count > 0;
  finally
    M.Free;
  end;
end;

{ the parameter list of a heading '(...)', split at its top level commas }
procedure SplitParams(const Params: string; Names, Types, Texts: TStrings);
var
  I, Depth: Integer;
  Cur, P: string;

  procedure Flush;
  var
    J, K: Integer;
    N, Q: string;
  begin
    P := Trim(Cur);
    Cur := '';
    if (P = '') or (P = 'void') then Exit;
    { what the hint shows: the parameter as written, its name in it }
    Texts.Add(P);
    { a default value is not part of the type }
    Q := P;
    for J := 1 to Length(Q) do
      if Q[J] = '=' then
      begin
        Q := Trim(Copy(Q, 1, J - 1));
        Break;
      end;
    { the name is the last identifier }
    J := Length(Q);
    while (J > 0) and not IsIdentChar(Q[J]) do Dec(J);
    K := J;
    while (K > 0) and IsIdentChar(Q[K]) do Dec(K);
    N := Copy(Q, K + 1, J - K);
    if (N <> '') and (K > 0) then
    begin
      Names.Add(N);
      Types.Add(Trim(Copy(Q, 1, K)));
    end
    else
    begin
      { a type alone: no name }
      Names.Add('');
      Types.Add(Q);
    end;
  end;

begin
  Cur := '';
  Depth := 0;
  for I := 1 to Length(Params) do
  begin
    case Params[I] of
      '(', '<', '[': Inc(Depth);
      ')', '>', ']': if Depth > 0 then Dec(Depth);
      ',':
        if Depth = 0 then
        begin
          Flush;
          Continue;
        end;
    end;
    Cur := Cur + Params[I];
  end;
  Flush;
end;

function TCppCppInsight.GetParamHints(const FileName, Source: string; Pos: Integer;
  out Hints: TCIParamHintArray; out ActiveParam: Integer): Boolean;
var
  M: TCppModel;
  I, Depth, Open, NameStart, NameEnd, Commas: Integer;
  Callee, TypeName: string;
  HasQualifier: Boolean;
  Infos: TList;
  Info: PTCppMemberInfo;
  K, J: Integer;
  Names, Types, Texts: TStringList;
  Hint: TCIParamHint;
  SigParams, Encl: string;
begin
  Result := False;
  Hints := nil;
  ActiveParam := 0;
  if not Handles(FileName) or (Pos <= 0) or (Pos > Length(Source)) then Exit;

  { the '(' of the call whose arguments the caret is in }
  Depth := 0;
  Open := 0;
  Commas := 0;
  for I := Pos downto 1 do
  begin
    if Source[I] = ')' then
      Inc(Depth)
    else if Source[I] = '(' then
    begin
      if Depth = 0 then
      begin
        Open := I;
        Break;
      end;
      Dec(Depth);
    end;
  end;
  if Open = 0 then Exit;

  NameEnd := Open - 1;
  while (NameEnd >= 1) and (Source[NameEnd] in [' ', #9, #13, #10]) do
    Dec(NameEnd);
  NameStart := NameEnd;
  while (NameStart >= 1) and IsIdentChar(Source[NameStart]) do
    Dec(NameStart);
  Inc(NameStart);
  if NameStart > NameEnd then Exit;
  Callee := Copy(Source, NameStart, NameEnd - NameStart + 1);

  { the arguments before the caret: how many commas at the top level }
  Depth := 0;
  for I := Open + 1 to Pos - 1 do
  begin
    case Source[I] of
      '(', '[', '<': Inc(Depth);
      ')', ']', '>': if Depth > 0 then Dec(Depth);
      ',':
        if Depth = 0 then
          Inc(Commas);
    end;
  end;
  ActiveParam := Commas;

  M := Model(FileName, Source);
  try
    TypeName := QualifierType(M, Source, NameStart - 1, HasQualifier);
    Encl := M.EnclosingClass(Source, Pos);
    Infos := TList.Create;
    try
      if HasQualifier and (TypeName <> '') then
      begin
        if not M.MembersOfIn(TypeName, Encl, Infos) then Exit;
      end
      else
      begin
        { a method of a class the file declares }
        for K := 0 to M.FileTypes.Count - 1 do
          M.MembersOfIn(M.FileTypes[K].QualName, Encl, Infos);
      end;
      for K := 0 to Infos.Count - 1 do
      begin
        Info := Infos[K];
        if not SameText(Info.Name, Callee) then Continue;
        if not (Info.Kind in [mkMethod, mkConstructor, mkOperator]) then Continue;
        SetLength(Hints, Length(Hints) + 1);
        Hint := Hints[High(Hints)];
        SigParams := Info.Params;
        if (Length(SigParams) >= 2) and (SigParams[1] = '(') then
          SigParams := Copy(SigParams, 2, Length(SigParams) - 2);
        Hint.Signature := Info.TypeName + ' ' + Info.Name + Info.Params;
        if Hint.Signature <> '' then
          Hint.Signature := Trim(Hint.Signature);
        Names := TStringList.Create;
        Types := TStringList.Create;
        Texts := TStringList.Create;
        try
          SplitParams(SigParams, Names, Types, Texts);
          SetLength(Hint.Params, Texts.Count);
          SetLength(Hint.Names, Texts.Count);
          for J := 0 to Texts.Count - 1 do
          begin
            { 'bool Immediate' - the type alone would leave the parameter unnamed }
            Hint.Params[J] := Texts[J];
            Hint.Names[J] := Names[J];
          end;
        finally
          Texts.Free;
          Types.Free;
          Names.Free;
        end;
        Hint.FileName := '';
        Hint.Line := Info.Line;
        Hints[High(Hints)] := Hint;
      end;
    finally
      for K := 0 to Infos.Count - 1 do
        Dispose(PTCppMemberInfo(Infos[K]));
      Infos.Free;
    end;
    Result := Length(Hints) > 0;
  finally
    M.Free;
  end;
end;

function TCppCppInsight.FindDeclaration(const FileName, Source: string; Pos: Integer;
  out Item: TCIItem): Boolean;
var
  M: TCppModel;
  Start1, I: Integer;
  Name, TypeName, Encl: string;
  HasQualifier: Boolean;
  Infos: TList;
  Info: PTCppMemberInfo;
  Ty: TCppType;
begin
  Result := False;
  if not Handles(FileName) or (Pos < 0) or (Pos > Length(Source)) then Exit;

  { the word at the caret (or right before it) }
  Start1 := IdentStartAt(Source, Pos);
  I := Start1;
  while (I <= Length(Source)) and IsIdentChar(Source[I]) do
    Inc(I);
  Name := Copy(Source, Start1, I - Start1);
  if Name = '' then Exit;

  Item.Name := Name;
  M := Model(FileName, Source);
  try
    TypeName := QualifierType(M, Source, Start1 - 1, HasQualifier);
    Encl := M.EnclosingClass(Source, Pos);
    if HasQualifier and (TypeName <> '') then
    begin
      Infos := TList.Create;
      try
        if M.MembersOfIn(TypeName, Encl, Infos) then
          for I := 0 to Infos.Count - 1 do
          begin
            Info := Infos[I];
            if not SameText(Info.Name, Name) then Continue;
            Item.Kind := KindOf(Info.Kind);
            Item.Decl := Info.Signature;
            Item.TypeName := Info.TypeName;
            Item.Params := Info.Params;
            Item.Scope := Info.DeclaredIn;
            Item.FileName := Info.FileName;
            Item.Line := Info.Line;
            Item.Visibility := cvPublic;
            Result := Item.FileName <> '';
            Break;
          end;
      finally
        for I := 0 to Infos.Count - 1 do
          Dispose(PTCppMemberInfo(Infos[I]));
        Infos.Free;
      end;
      Exit;
    end;

    { a type's name }
    Ty := M.FindType(Name);
    if Ty <> nil then
    begin
      Item.Kind := ckClass;
      Item.Decl := 'class ' + Ty.QualName;
      Item.Scope := Ty.Prefix;
      Item.FileName := Ty.FileName;
      Item.Line := Ty.Line;
      Item.Visibility := cvPublic;
      Result := Ty.FileName <> '';
    end;
  finally
    M.Free;
  end;
end;

function TCppCppInsight.GetHintDoc(const FileName, Source: string; Pos: Integer;
  out HintText: string; out Doc: TDocComment; WithDoc: Boolean = True): Boolean;
var
  Item: TCIItem;
begin
  HintText := '';
  Doc := NoDocComment;
  Result := FindDeclaration(FileName, Source, Pos, Item);
  if not Result then Exit;
  HintText := Item.Decl;
  if Item.FileName <> '' then
    if HintText <> '' then
      HintText := HintText + #13#10 + ExtractFileName(Item.FileName) + ' (line ' +
        IntToStr(Item.Line) + ')'
    else
      HintText := ExtractFileName(Item.FileName) + ' (line ' + IntToStr(Item.Line) + ')';
end;

{ the file's classes, methods and functions, one walk over its tokens: kept for the text it was
  made from (the navigation bar asks at every caret move) }
{ the project's header of a C++ source (Unit1.cpp -> Unit1.h): '' for a header itself, or none }
function CppHeaderOf(const FileName: string): string;
var
  E: string;
begin
  Result := '';
  E := LowerCase(ExtractFileExt(FileName));
  if not ((E = '.cpp') or (E = '.c') or (E = '.cc') or (E = '.cxx')) then Exit;
  Result := ChangeFileExt(FileName, '.h');
  if not FileExists(Result) then
    Result := ChangeFileExt(FileName, '.hpp');
  if not FileExists(Result) then
    Result := '';
end;

function ReadCppFileText(const FileName: string): string;
var
  F: TFileStream;
begin
  Result := '';
  try
    F := TFileStream.Create(FileName, fmOpenRead or fmShareDenyNone);
    try
      SetLength(Result, F.Size);
      if F.Size > 0 then
        F.ReadBuffer(Result[1], F.Size);
    finally
      F.Free;
    end;
  except
    Result := '';                         // a file another program holds: no merge, not an error
  end;
end;

function TCppCppInsight.NavFor(const FileName, Source: string): TCppNav;
var
  H: Cardinal;
  HF, HT: string;
  HH: Cardinal;
begin
  { the header's classes join the file's own (the fields, properties and bases it does not write) }
  HF := CppHeaderOf(FileName);
  if HF <> '' then HT := ReadCppFileText(HF) else HT := '';
  H := CppTextHash(Source);
  HH := CppTextHash(HT);
  if (FNav = nil) or (H <> FNavHash) or (HH <> FNavHeaderHash) or not SameText(FileName, FNavFile) then
  begin
    FNav.Free;
    FNav := TCppNav.Create(FileName, Source);
    FNav.Scan;
    if HT <> '' then
      FNav.MergeHeader(HF, HT);
    FNavHash := H;
    FNavHeaderHash := HH;
    FNavFile := FileName;
  end;
  Result := FNav;
end;

function TCppCppInsight.GetStructure(const FileName, Source: string): TCIStructNode;
begin
  Result := nil;
  if not Handles(FileName) or (Source = '') then Exit;
  Result := NavFor(FileName, Source).Structure;
end;

function TCppCppInsight.GetExplorer(const FileName, Source: string): TCIExpNode;
begin
  Result := nil;
  if not Handles(FileName) or (Source = '') then Exit;
  Result := NavFor(FileName, Source).Explorer;
end;

function TCppCppInsight.GetNavigation(const FileName, Source: string): TCINavigation;
begin
  { not nil, ever: the navigation bar takes it for granted }
  Result := nil;
  if not Handles(FileName) or (Source = '') then
  begin
    Result := TCINavigation.Create;
    Exit;
  end;
  Result := NavFor(FileName, Source).Navigation;
end;

function TCppCppInsight.Diagnose(const FileName, Source: string; out Errors: TCIErrors;
  out Count: Integer): Boolean;
var
  Dirs, Defines: TStringList;
begin
  Errors := nil;
  Count := 0;
  Result := False;
  if not Handles(FileName) then Exit;
  if FDiag = nil then
    FDiag := TCppDiag.Create;
  Dirs := TStringList.Create;
  Defines := TStringList.Create;
  try
    if IDE <> nil then
    begin
      IDE.CppIndexDirs(Dirs);
      IDE.CppIndexDefines(Defines);
    end;
    FDiag.Configure(Dirs, Defines, IDE.CppToolRoot);
    Result := FDiag.Diagnose(FileName, Source, Errors, Count);
    if FDiag.Running then
      FPump.Enabled := True;
  finally
    Defines.Free;
    Dirs.Free;
  end;
end;

procedure TCppCppInsight.InvalidateFile(const FileName: string);
begin
  { the file's own types are parsed per call; the header index is invalidated when the project's
    includes or defines change (GetIndex.Configure does that) }
end;

initialization
  CppInsightAvailable := True;
  CICppInsightFactory := TCppCppInsight;

finalization
  CICppInsightFactory := nil;

end.













