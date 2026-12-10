unit SdCppNav;
{ C++ navigation: one walk over a file's tokens gives the editor's navigation bar (the classes and
  their methods, the plain functions), the structure view and the Code Explorer. Less than a C++
  grammar: a class body is cut at its semicolons and bodies, as SdCppDecl does for the headers.
  Lines are 1-based; columns as code insight counts them (bytes + 1). }

interface

uses Classes, SysUtils, SdCodeInsight, SdCppLex;

type
  TCppNavKind = (nkUnknown, nkClass, nkStruct, nkUnion, nkEnum, nkTypedef, nkNamespace,
    nkMethod, nkConstructor, nkDestructor, nkOperator, nkFunction,
    nkField, nkProperty, nkEnumItem, nkVariable);

  { what a file declares, with the lines it covers }
  TCppNavSym = class
  public
    Kind: TCppNavKind;
    Name: string;             // the name alone (a destructor: without its '~')
    Params: string;           // a routine's: 'int A, const char *S'
    RetType: string;          // a routine's result ('': none)
    Bases: string;            // a class's: 'public TButton, public IInterface'
    TypeName: string;         // a field's or property's type
    Access: TCIVisibility;    // of a member
    Line, Col: Integer;       // a class's or a routine's name (a routine: its heading)
    First, Last: Integer;     // the lines it covers (a body, a class's declaration; 0: none)
    FileName: string;         // where it is declared ('' - the file scanned: a class's declaration
                              // is in the project's header, or a member's in it)
    ImplLine: Integer;        // a method's implementation in this file (0: none)
    ImplFirst, ImplLast: Integer;
    Parent: TCppNavSym;
    Children: TList;          // a class's members, an enum's items
    constructor Create;
    destructor Destroy; override;
    function IsRoutine: Boolean;
    function SigText: string;            // 'Click(TObject *Sender)' / 'Left: int'
    function Clone(const AFileName: string): TCppNavSym;
  end;

  TCppNav = class
  private
    FFileName: string;
    FText: string;
    FToks: array of TCppToken;
    FCount: Integer;
    FPos: Integer;
    FLines: array of Integer;            // 1-based offsets of the lines' starts
    FSyms: TList;                        // the top level's, in source order
    FImplicit: TList;                    // the classes the file only implements (TForm1)
    FInTypedef: Boolean;                 // a class body met in a typedef: its alias is the name
    function TokAt(Index: Integer): TCppToken;
    function LineOf(Offset: Integer): Integer;
    function ColOf(Offset: Integer): Integer;
    function SkipBalancedFrom(Index: Integer): Integer;
    function SkipAngleFrom(Index: Integer): Integer;
    function SkipToSemicolonAt(Index: Integer): Integer;
    function ClassBodyFollows(Index: Integer): Boolean;
    procedure ParseScope(Parent: TCppNavSym; Access: TCIVisibility);
    procedure ParseClass(Parent: TCppNavSym; Access: TCIVisibility);
    procedure ParseEnum(Parent: TCppNavSym; Access: TCIVisibility);
    procedure ParseTypedef(Parent: TCppNavSym; Access: TCIVisibility);
    procedure ParseDecl(Parent: TCppNavSym; Access: TCIVisibility);
    function FindClass(const Name: string): TCppNavSym;
    function FindImplicitClass(const Name: string): TCppNavSym;
    procedure AttachImpl(const Owner: string; S: TCppNavSym);
    procedure AddSym(S: TCppNavSym; Parent: TCppNavSym);
    function BuildNav: TCINavigation;
    function BuildStruct: TCIStructNode;
    function BuildExplorer: TCIExpNode;
    procedure MergeHeaderClass(Dest, Src: TCppNavSym; const HeaderFile: string);
  public
    constructor Create(const FileName, AText: string);
    destructor Destroy; override;
    procedure Scan;
    { the classes of a C++ source's project header (Unit1.h) join the ones the file only
      implements: their fields, properties and bases, and the methods without a body here; the
      header's lines are marked with its name, so that a jump opens it }
    procedure MergeHeader(const HeaderFile, HeaderText: string);
    function Navigation: TCINavigation;
    function Structure: TCIStructNode;
    function Explorer: TCIExpNode;
    property Syms: TList read FSyms;
  end;

function CppNavKindOf(Kind: TCppNavKind): TCIKind;

implementation

type
  TIntArray = array of Integer;

const
  CppModifiers: array[0..20] of string = ('virtual', 'static', 'inline', '__inline',
    '__forceinline', '__fastcall', '__cdecl', '__pascal', '__stdcall', '__usercall',
    'explicit', 'mutable', 'register', 'extern', 'constexpr', 'friend',
    'PASCALIMPLEMENTATION', 'DELPHICLASS', 'PACKAGE', '_PACKED', 'RTL_DELPHICLASS');

function IsModifier(const S: string): Boolean;
var
  I: Integer;
begin
  Result := False;
  for I := Low(CppModifiers) to High(CppModifiers) do
    if SameText(S, CppModifiers[I]) then
    begin
      Result := True;
      Exit;
    end;
end;

function IsAccessWord(const S: string; out V: TCIVisibility): Boolean;
begin
  Result := True;
  if SameText(S, 'public') then V := cvPublic
  else if SameText(S, 'private') then V := cvPrivate
  else if SameText(S, 'protected') then V := cvProtected
  else if SameText(S, '__published') then V := cvPublished
  else Result := False;
end;

function AccessOfNav(A: TCIVisibility): TCIExpAccess;
begin
  case A of
    cvPrivate: Result := xaPrivate;
    cvProtected: Result := xaProtected;
    cvPublished: Result := xaPublished;
  else
    Result := xaPublic;
  end;
end;

function CppNavKindOf(Kind: TCppNavKind): TCIKind;
begin
  case Kind of
    nkClass: Result := ckClass;
    nkStruct, nkUnion: Result := ckRecord;
    nkEnum, nkTypedef, nkNamespace: Result := ckType;
    nkConstructor: Result := ckConstructor;
    nkDestructor: Result := ckDestructor;
    nkMethod, nkOperator: Result := ckProcedure;
    nkFunction: Result := ckFunction;
    nkProperty: Result := ckProperty;
    nkField, nkEnumItem: Result := ckField;
    nkVariable: Result := ckVar;
  else
    Result := ckUnknown;
  end;
end;

{ Tokens joined as C++ writes them: 'int A, const char *S' }
function TokText(const T: array of TCppToken; const Index: TIntArray;
  AFrom, ATo: Integer): string;
var
  K: Integer;
  Cur, Prev: string;
  Space: Boolean;
begin
  Result := '';
  Prev := '';
  for K := AFrom to ATo do
  begin
    if (K < 0) or (K > High(Index)) then Continue;
    Cur := T[Index[K]].S;
    if Cur = '' then Continue;
    Space := Result <> '';
    if (Cur = ')') or (Cur = ']') or (Cur = ',') or (Cur = ';') or (Cur = '::') or
      (Cur = '>') or (Cur = '(') or (Cur = '[') or (Cur = '*') or (Cur = '&') or (Cur = ':') then
      Space := False;
    if (Prev = '(') or (Prev = '[') or (Prev = '::') or (Prev = '<') or (Prev = '*') or
      (Prev = '&') or (Prev = '~') or (Prev = '!') or (Prev = '-') or (Prev = '::') then
      Space := False;
    if Space then Result := Result + ' ';
    Result := Result + Cur;
    Prev := Cur;
  end;
end;

{ the type text of the tokens: the modifiers ('virtual', '__fastcall') left out }
function TypeText(const T: array of TCppToken; const Index: TIntArray;
  AFrom, ATo: Integer): string;
var
  K: Integer;
  Only: TIntArray;
  N: Integer;
begin
  N := 0;
  SetLength(Only, ATo - AFrom + 1);
  for K := AFrom to ATo do
  begin
    if (K < 0) or (K > High(Index)) then Continue;
    if IsModifier(T[Index[K]].S) then Continue;
    Only[N] := Index[K];
    Inc(N);
  end;
  SetLength(Only, N);
  Result := TokText(T, Only, 0, N - 1);
end;

{ the tokens of [AFrom, ATo) without the brace groups (an initializer's) }
function CollectHeads(const T: array of TCppToken; AFrom, ATo: Integer): TIntArray;
var
  I, N, Depth: Integer;
begin
  SetLength(Result, ATo - AFrom);
  N := 0;
  Depth := 0;
  I := AFrom;
  while I < ATo do
  begin
    if T[I].Kind = tkPunct then
    begin
      if T[I].S = '{' then
      begin
        Inc(Depth);
        Inc(I);
        Continue;
      end;
      if T[I].S = '}' then
      begin
        if Depth > 0 then Dec(Depth);
        Inc(I);
        Continue;
      end;
    end;
    if Depth = 0 then
    begin
      Result[N] := I;
      Inc(N);
    end;
    Inc(I);
  end;
  SetLength(Result, N);
end;

{ TCppNavSym }

constructor TCppNavSym.Create;
begin
  inherited Create;
  Children := TList.Create;
  Access := cvNone;
end;

destructor TCppNavSym.Destroy;
var
  I: Integer;
begin
  for I := 0 to Children.Count - 1 do
    TCppNavSym(Children[I]).Free;
  Children.Free;
  inherited Destroy;
end;

function TCppNavSym.IsRoutine: Boolean;
begin
  Result := Kind in [nkMethod, nkConstructor, nkDestructor, nkOperator, nkFunction];
end;

function TCppNavSym.SigText: string;
begin
  if Kind = nkDestructor then
    Result := '~' + Name
  else
    Result := Name;
  if IsRoutine then
  begin
    Result := Result + '(' + Params + ')';
    if (RetType <> '') and not (Kind in [nkConstructor, nkDestructor]) then
      Result := Result + ': ' + RetType;
  end
  else if TypeName <> '' then
    Result := Result + ': ' + TypeName;
end;

{ a copy whose lines belong to another file: they never describe a range of this one (First and
  Last stay 0), so the editor's caret here never takes a header's member for its own }
function TCppNavSym.Clone(const AFileName: string): TCppNavSym;
var
  I: Integer;
  C: TCppNavSym;
begin
  Result := TCppNavSym.Create;
  Result.Kind := Kind;
  Result.Name := Name;
  Result.Params := Params;
  Result.RetType := RetType;
  Result.Bases := Bases;
  Result.TypeName := TypeName;
  Result.Access := Access;
  Result.Line := Line;
  Result.Col := Col;
  Result.FileName := AFileName;
  for I := 0 to Children.Count - 1 do
  begin
    C := TCppNavSym(Children[I]).Clone(AFileName);
    C.Parent := Result;
    Result.Children.Add(C);
  end;
end;

{ TCppNav }

constructor TCppNav.Create(const FileName, AText: string);
begin
  inherited Create;
  FFileName := FileName;
  FText := AText;
  FSyms := TList.Create;
  FImplicit := TList.Create;
end;

destructor TCppNav.Destroy;
var
  I: Integer;
begin
  for I := 0 to FSyms.Count - 1 do
    TCppNavSym(FSyms[I]).Free;
  FSyms.Free;
  for I := 0 to FImplicit.Count - 1 do
    TCppNavSym(FImplicit[I]).Free;
  FImplicit.Free;
  inherited Destroy;
end;

function TCppNav.TokAt(Index: Integer): TCppToken;
begin
  if (Index >= 0) and (Index < FCount) then
    Result := FToks[Index]
  else
  begin
    Result.Kind := tkEOF;
    Result.Start := Length(FText) + 1;
    Result.Len := 0;
    Result.S := '';
  end;
end;

function TCppNav.LineOf(Offset: Integer): Integer;
var
  Lo, Hi, Mid: Integer;
begin
  Lo := 0;
  Hi := High(FLines);
  Result := 1;
  while Lo <= Hi do
  begin
    Mid := (Lo + Hi) div 2;
    if FLines[Mid] <= Offset then
    begin
      Result := Mid + 1;
      Lo := Mid + 1;
    end
    else
      Hi := Mid - 1;
  end;
end;

function TCppNav.ColOf(Offset: Integer): Integer;
begin
  Result := Offset - FLines[LineOf(Offset) - 1] + 1;
  if Result < 1 then Result := 1;
end;

function TCppNav.SkipBalancedFrom(Index: Integer): Integer;
var
  Depth: Integer;
begin
  Depth := 0;
  Result := Index;
  while Result < FCount do
  begin
    if FToks[Result].Kind = tkPunct then
    begin
      if FToks[Result].S = '{' then Inc(Depth)
      else if FToks[Result].S = '}' then
      begin
        Dec(Depth);
        if Depth <= 0 then
        begin
          Inc(Result);
          Exit;
        end;
      end;
    end;
    Inc(Result);
  end;
end;

function TCppNav.SkipAngleFrom(Index: Integer): Integer;
var
  Depth: Integer;
begin
  Depth := 0;
  Result := Index;
  while Result < FCount do
  begin
    if FToks[Result].Kind = tkPunct then
    begin
      if FToks[Result].S = '<' then Inc(Depth)
      else if FToks[Result].S = '>' then
      begin
        Dec(Depth);
        if Depth <= 0 then
        begin
          Inc(Result);
          Exit;
        end;
      end
      else if (FToks[Result].S = ';') or (FToks[Result].S = '{') then
        Exit;
    end;
    Inc(Result);
  end;
end;

function TCppNav.SkipToSemicolonAt(Index: Integer): Integer;
begin
  Result := Index;
  while (Result < FCount) and (FToks[Result].Kind <> tkEOF) do
  begin
    if (FToks[Result].Kind = tkPunct) and (FToks[Result].S = ';') then
    begin
      Inc(Result);
      Exit;
    end;
    if (FToks[Result].Kind = tkPunct) and (FToks[Result].S = '{') then
      Result := SkipBalancedFrom(Result)
    else
      Inc(Result);
  end;
end;

function TCppNav.ClassBodyFollows(Index: Integer): Boolean;
var
  I: Integer;
begin
  Result := False;
  I := Index + 1;
  while I < FCount do
  begin
    if FToks[I].Kind = tkEOF then Exit;
    if (FToks[I].Kind = tkPunct) and (FToks[I].S = '{') then
    begin
      Result := True;
      Exit;
    end;
    if (FToks[I].Kind = tkPunct) and (FToks[I].S = ';') then Exit;
    if (FToks[I].Kind = tkPunct) and (FToks[I].S = '<') then
      I := SkipAngleFrom(I)
    else
      Inc(I);
  end;
end;

procedure TCppNav.AddSym(S: TCppNavSym; Parent: TCppNavSym);
begin
  if Parent <> nil then
    Parent.Children.Add(S)
  else
    FSyms.Add(S);
end;

function TCppNav.FindClass(const Name: string): TCppNavSym;
var
  I: Integer;
  S: TCppNavSym;
begin
  Result := nil;
  for I := 0 to FSyms.Count - 1 do
  begin
    S := TCppNavSym(FSyms[I]);
    if (S.Kind in [nkClass, nkStruct, nkUnion]) and SameText(S.Name, Name) then
    begin
      Result := S;
      Exit;
    end;
  end;
end;

{ the class the file only implements (its declaration is in the header) }
function TCppNav.FindImplicitClass(const Name: string): TCppNavSym;
var
  I: Integer;
  S: TCppNavSym;
begin
  Result := nil;
  for I := 0 to FImplicit.Count - 1 do
  begin
    S := TCppNavSym(FImplicit[I]);
    if SameText(S.Name, Name) then
    begin
      Result := S;
      Exit;
    end;
  end;
end;

{ the base names of a class as the Diagram lists them: 'public TBar, private IBaz' becomes
  'TBar,IBaz' (the access words and 'virtual' are about the derivation, not the name) }
function CppBaseNames(const Bases: string): string;
var
  I, J: Integer;
  Part, W: string;

  function CleanPart(const S: string): string;
  var
    R: string;
    Q: Integer;
  begin
    R := Trim(S);
    while True do
    begin
      Q := Pos(' ', R);
      if Q = 0 then Break;
      W := LowerCase(Copy(R, 1, Q - 1));
      if (W <> 'public') and (W <> 'protected') and (W <> 'private') and (W <> 'virtual') then Break;
      R := Trim(Copy(R, Q + 1, MaxInt));
    end;
    Result := R;
  end;

begin
  Result := '';
  I := 1;
  while I <= Length(Bases) do
  begin
    J := I;
    while (J <= Length(Bases)) and (Bases[J] <> ',') do Inc(J);
    Part := CleanPart(Copy(Bases, I, J - I));
    if Part <> '' then
    begin
      if Result <> '' then Result := Result + ',';
      Result := Result + Part;
    end;
    I := J + 1;
  end;
end;

{ what names a routine's parameters: the spaces and a default value (only the declaration has
  it) do not, so that a declaration and its definition meet }
function CppParamsKey(const Params: string): string;
var
  I, Depth: Integer;
  C: Char;
begin
  Result := '';
  Depth := 0;
  I := 1;
  while I <= Length(Params) do
  begin
    C := Params[I];
    if (C = '=') and (Depth = 0) then
    begin
      while (I <= Length(Params)) and (Params[I] <> ',') do
      begin
        if (Params[I] = '(') or (Params[I] = '[') or (Params[I] = '<') then Inc(Depth)
        else if (Params[I] = ')') or (Params[I] = ']') or (Params[I] = '>') then
        begin
          if Depth > 0 then Dec(Depth);
        end;
        Inc(I);
      end;
      Continue;
    end;
    if (C = '(') or (C = '[') or (C = '<') then Inc(Depth)
    else if (C = ')') or (C = ']') or (C = '>') then
    begin
      if Depth > 0 then Dec(Depth);
    end;
    if not ((C = ' ') or (C = #9) or (C = #13) or (C = #10)) then
      Result := Result + C;
    Inc(I);
  end;
  if Result = 'void' then Result := '';
end;

procedure TCppNav.AttachImpl(const Owner: string; S: TCppNavSym);
var
  C: TCppNavSym;
  I, J: Integer;
  M: TCppNavSym;
  Simple: string;
begin
  Simple := Owner;
  J := LastDelimiter('::', Owner);
  if J > 0 then
    Simple := Copy(Owner, J + 2, MaxInt);
  C := FindClass(Simple);
  if C = nil then
  begin
    { a namespace's function: the file's own declaration of it }
    for I := 0 to FSyms.Count - 1 do
    begin
      M := TCppNavSym(FSyms[I]);
      if (M.Kind = nkFunction) and SameText(M.Name, S.Name) then
      begin
        M.ImplLine := S.ImplLine;
        M.ImplFirst := S.ImplFirst;
        M.ImplLast := S.ImplLast;
        S.Free;
        Exit;
      end;
    end;
    { a class the file does not declare (TForm1): its methods make a row of their own }
    C := nil;
    for I := 0 to FImplicit.Count - 1 do
      if SameText(TCppNavSym(FImplicit[I]).Name, Simple) then
        C := TCppNavSym(FImplicit[I]);
    if C = nil then
    begin
      C := TCppNavSym.Create;
      C.Kind := nkClass;
      C.Name := Simple;
      FImplicit.Add(C);
    end;
    S.Parent := C;
    if S.ImplFirst > 0 then
    begin
      C.Line := S.ImplLine;
      C.Col := S.Col;
      C.First := S.ImplFirst;
      C.Last := S.ImplLast;
    end;
    C.Children.Add(S);
    Exit;
  end;
  for I := 0 to C.Children.Count - 1 do
  begin
    M := TCppNavSym(C.Children[I]);
    if SameText(M.Name, S.Name) and M.IsRoutine then
    begin
      M.ImplLine := S.ImplLine;
      M.ImplFirst := S.ImplFirst;
      M.ImplLast := S.ImplLast;
      S.Free;
      Exit;
    end;
  end;
  { the class does not declare it: it is the file's own row }
  S.Parent := C;
  C.Children.Add(S);
end;

procedure TCppNav.Scan;
var
  I, P, N: Integer;
  Lex: TCppLexer;
  T: TCppToken;
  Buf: array of TCppToken;
begin
  SetLength(FLines, 1);
  FLines[0] := 1;
  N := 0;
  for I := 1 to Length(FText) do
    if FText[I] = #10 then
    begin
      Inc(N);
      SetLength(FLines, N + 1);
      FLines[N] := I + 1;
    end;

  Lex := TCppLexer.Create(FText);
  try
    SetLength(Buf, 1024);
    N := 0;
    while Lex.Next(T) do
    begin
      if N >= Length(Buf) then
        SetLength(Buf, Length(Buf) * 2);
      Buf[N] := T;
      Inc(N);
    end;
  finally
    Lex.Free;
  end;
  { the directives are one token each: they never declare, and their braces are not ours }
  SetLength(FToks, N + 1);
  P := 0;
  for I := 0 to N - 1 do
    if Buf[I].Kind <> tkDirective then
    begin
      FToks[P] := Buf[I];
      Inc(P);
    end;
  FToks[P].Kind := tkEOF;
  FToks[P].Start := Length(FText) + 1;
  FToks[P].Len := 0;
  FToks[P].S := '';
  FCount := P + 1;
  FPos := 0;
  ParseScope(nil, cvNone);
end;

procedure TCppNav.ParseScope(Parent: TCppNavSym; Access: TCIVisibility);
var
  T: TCppToken;
  V: TCIVisibility;
  Before: Integer;
begin
  while FPos < FCount do
  begin
    T := FToks[FPos];
    if T.Kind = tkEOF then Exit;
    if T.Kind = tkPunct then
    begin
      if T.S = '}' then Exit;              // the caller eats it
      if T.S = ';' then
      begin
        Inc(FPos);
        Continue;
      end;
      if T.S = '{' then
      begin
        FPos := SkipBalancedFrom(FPos);    // a block that is not ours
        Continue;
      end;
      Inc(FPos);
      Continue;
    end;
    if T.Kind = tkIdent then
    begin
      if IsAccessWord(T.S, V) and (TokAt(FPos + 1).S = ':') then
      begin
        Access := V;
        Inc(FPos, 2);
        Continue;
      end;
      if SameText(T.S, 'template') then
      begin
        Inc(FPos);
        if TokAt(FPos).S = '<' then FPos := SkipAngleFrom(FPos);
        Continue;
      end;
      if SameText(T.S, 'namespace') then
      begin
        Inc(FPos);
        if TokAt(FPos).Kind = tkIdent then Inc(FPos);
        if TokAt(FPos).S = '{' then
        begin
          Inc(FPos);
          ParseScope(Parent, Access);
          if TokAt(FPos).S = '}' then Inc(FPos);
        end
        else
          FPos := SkipToSemicolonAt(FPos);
        Continue;
      end;
      if SameText(T.S, 'enum') then
      begin
        ParseEnum(Parent, Access);
        Continue;
      end;
      if SameText(T.S, 'typedef') then
      begin
        ParseTypedef(Parent, Access);
        Continue;
      end;
      if SameText(T.S, 'using') or SameText(T.S, 'static_assert') then
      begin
        FPos := SkipToSemicolonAt(FPos);
        Continue;
      end;
      if (SameText(T.S, 'class') or SameText(T.S, 'struct') or SameText(T.S, 'union')) and
        ClassBodyFollows(FPos) then
      begin
        ParseClass(Parent, Access);
        Continue;
      end;
    end;
    Before := FPos;
    ParseDecl(Parent, Access);
    if FPos <= Before then
      Inc(FPos);                          // never spin
  end;
end;

procedure TCppNav.ParseClass(Parent: TCppNavSym; Access: TCIVisibility);
var
  Kw: string;
  S: TCppNavSym;
  T: TCppToken;
begin
  Kw := FToks[FPos].S;
  S := TCppNavSym.Create;
  S.Parent := Parent;
  S.Access := Access;
  if SameText(Kw, 'class') then S.Kind := nkClass
  else if SameText(Kw, 'union') then S.Kind := nkUnion
  else S.Kind := nkStruct;
  S.Line := LineOf(FToks[FPos].Start);
  S.Col := ColOf(FToks[FPos].Start);
  Inc(FPos);
  while FPos < FCount do
  begin
    T := TokAt(FPos);
    if T.Kind = tkEOF then Break;
    if SameText(T.S, '__declspec') or SameText(T.S, '__attribute__') then
    begin
      Inc(FPos);
      if TokAt(FPos).S = '(' then FPos := SkipBalancedFrom(FPos);
      Continue;
    end;
    if (T.Kind = tkIdent) and IsModifier(T.S) then
    begin
      Inc(FPos);
      Continue;
    end;
    Break;
  end;
  if TokAt(FPos).Kind = tkIdent then
  begin
    S.Name := TokAt(FPos).S;
    S.Line := LineOf(TokAt(FPos).Start);
    S.Col := ColOf(TokAt(FPos).Start);
    Inc(FPos);
    while TokAt(FPos).S = '<' do
      FPos := SkipAngleFrom(FPos);
  end;
  if TokAt(FPos).S = ':' then
  begin
    Inc(FPos);
    S.Bases := '';
    while FPos < FCount do
    begin
      if TokAt(FPos).Kind = tkEOF then Break;
      if TokAt(FPos).S = '{' then Break;
      if TokAt(FPos).S = ';' then Break;
      if TokAt(FPos).S = ',' then
        S.Bases := S.Bases + ','        // one base ends, the next begins
      else if TokAt(FPos).Kind = tkIdent then
      begin
        if (S.Bases <> '') and (S.Bases[Length(S.Bases)] <> ',') then S.Bases := S.Bases + ' ';
        S.Bases := S.Bases + TokAt(FPos).S;
      end;
      Inc(FPos);
    end;
  end;
  if TokAt(FPos).S <> '{' then
  begin
    FPos := SkipToSemicolonAt(FPos);
    S.Free;
    Exit;
  end;
  Inc(FPos);
  if S.Kind = nkClass then
    ParseScope(S, cvPrivate)
  else
    ParseScope(S, cvPublic);
  if TokAt(FPos).S = '}' then
  begin
    S.Last := LineOf(TokAt(FPos).Start);
    Inc(FPos);
  end;
  { a typedef's alias after the body is the type's name (typedef struct tagX X;) }
  if FInTypedef and (TokAt(FPos).Kind = tkIdent) then
  begin
    S.Name := TokAt(FPos).S;
    S.Line := LineOf(TokAt(FPos).Start);
    S.Col := ColOf(TokAt(FPos).Start);
    Inc(FPos);
  end;
  AddSym(S, Parent);
end;

procedure TCppNav.ParseEnum(Parent: TCppNavSym; Access: TCIVisibility);
var
  S, Item: TCppNavSym;
begin
  S := TCppNavSym.Create;
  S.Kind := nkEnum;
  S.Parent := Parent;
  S.Access := Access;
  S.Line := LineOf(FToks[FPos].Start);
  S.Col := ColOf(FToks[FPos].Start);
  Inc(FPos);
  if SameText(TokAt(FPos).S, 'class') or SameText(TokAt(FPos).S, 'struct') then Inc(FPos);
  if TokAt(FPos).Kind = tkIdent then
  begin
    S.Name := TokAt(FPos).S;
    S.Line := LineOf(TokAt(FPos).Start);
    S.Col := ColOf(TokAt(FPos).Start);
    Inc(FPos);
  end;
  if TokAt(FPos).S = ':' then
    while (FPos < FCount) and (TokAt(FPos).Kind <> tkEOF) and
      (TokAt(FPos).S <> '{') and (TokAt(FPos).S <> ';') do Inc(FPos);
  if TokAt(FPos).S <> '{' then
  begin
    FPos := SkipToSemicolonAt(FPos);
    S.Free;
    Exit;
  end;
  Inc(FPos);
  while (FPos < FCount) and (TokAt(FPos).Kind <> tkEOF) and (TokAt(FPos).S <> '}') do
  begin
    if TokAt(FPos).Kind = tkIdent then
    begin
      Item := TCppNavSym.Create;
      Item.Kind := nkEnumItem;
      Item.Parent := S;
      Item.Access := Access;
      Item.Name := TokAt(FPos).S;
      Item.Line := LineOf(TokAt(FPos).Start);
      Item.Col := ColOf(TokAt(FPos).Start);
      S.Children.Add(Item);
      Inc(FPos);
      while (FPos < FCount) and (TokAt(FPos).Kind <> tkEOF) and
        (TokAt(FPos).S <> ',') and (TokAt(FPos).S <> '}') do
      begin
        if TokAt(FPos).S = '{' then
          FPos := SkipBalancedFrom(FPos)
        else
          Inc(FPos);
      end;
      if TokAt(FPos).S = ',' then Inc(FPos);
      Continue;
    end;
    Inc(FPos);
  end;
  if TokAt(FPos).S = '}' then
  begin
    S.Last := LineOf(TokAt(FPos).Start);
    Inc(FPos);
  end;
  AddSym(S, Parent);
end;

procedure TCppNav.ParseTypedef(Parent: TCppNavSym; Access: TCIVisibility);
var
  S: TCppNavSym;
  I, K, Start, Depth, LastIdent, NameIdx, Stop: Integer;
  Heads: TIntArray;
begin
  Inc(FPos);
  if (SameText(TokAt(FPos).S, 'class') or SameText(TokAt(FPos).S, 'struct') or
      SameText(TokAt(FPos).S, 'union')) and ClassBodyFollows(FPos) then
  begin
    FInTypedef := True;
    try
      ParseClass(Parent, Access);         // its name is the alias after the body
    finally
      FInTypedef := False;
    end;
    Exit;
  end;
  if SameText(TokAt(FPos).S, 'enum') then
  begin
    ParseEnum(Parent, Access);
    Exit;
  end;

  Start := FPos;
  Depth := 0;
  LastIdent := -1;
  NameIdx := -1;
  I := Start;
  while I < FCount do
  begin
    if FToks[I].Kind = tkEOF then Break;
    if FToks[I].Kind = tkPunct then
    begin
      if FToks[I].S = '(' then
      begin
        Inc(Depth);
        { 'typedef void (*TNotify)(...)': the name is in the parentheses }
        if (Depth = 1) and (TokAt(I + 1).S = '*') and (TokAt(I + 2).Kind = tkIdent) then
          NameIdx := I + 2;
      end
      else if FToks[I].S = ')' then
      begin
        if Depth > 0 then Dec(Depth);
      end
      else if (Depth = 0) and (FToks[I].S = ';') then
        Break
      else if (Depth = 0) and (FToks[I].S = '{') then
      begin
        I := SkipBalancedFrom(I);
        Continue;
      end;
    end;
    if (FToks[I].Kind = tkIdent) and (Depth = 0) then
      LastIdent := I;
    Inc(I);
  end;
  Stop := I;
  if (NameIdx < 0) and (LastIdent >= Start) then
    NameIdx := LastIdent;
  if NameIdx < 0 then
  begin
    FPos := SkipToSemicolonAt(Start);
    Exit;
  end;
  Heads := CollectHeads(FToks, Start, Stop);
  K := 0;
  while (K <= High(Heads)) and (Heads[K] <= NameIdx) do Inc(K);
  S := TCppNavSym.Create;
  S.Kind := nkTypedef;
  S.Parent := Parent;
  S.Access := Access;
  S.Name := FToks[NameIdx].S;
  S.Line := LineOf(FToks[NameIdx].Start);
  S.Col := ColOf(FToks[NameIdx].Start);
  S.TypeName := TypeText(FToks, Heads, 0, K - 2);
  AddSym(S, Parent);
  FPos := SkipToSemicolonAt(Stop);
end;

procedure TCppNav.ParseDecl(Parent: TCppNavSym; Access: TCIVisibility);
var
  Start, I, K, Depth, Term, NameIdx, NameEnd, ArgsEnd, RetEnd, Lim: Integer;
  HasParen, InBody: Boolean;
  Heads: TIntArray;
  S: TCppNavSym;
  Owner: string;
  ImplFirst, ImplLast: Integer;
begin
  Start := FPos;
  Depth := 0;
  HasParen := False;
  Term := -1;
  I := Start;
  while I < FCount do
  begin
    if FToks[I].Kind = tkEOF then Break;
    if FToks[I].Kind = tkPunct then
    begin
      if FToks[I].S = '(' then
      begin
        HasParen := True;
        Inc(Depth);
      end
      else if FToks[I].S = ')' then
      begin
        if Depth > 0 then Dec(Depth);
      end
      else if Depth = 0 then
      begin
        if FToks[I].S = ';' then
        begin
          Term := I;
          Break;
        end;
        if FToks[I].S = '{' then
        begin
          if HasParen then
          begin
            Term := I;                    // a body
            Break;
          end;
          I := SkipBalancedFrom(I);        // an initializer: its braces are not ours
          Continue;
        end;
      end;
    end;
    Inc(I);
  end;
  if Term < 0 then Term := FCount;

  Heads := CollectHeads(FToks, Start, Term);

  InBody := (Term < FCount) and (FToks[Term].Kind = tkPunct) and (FToks[Term].S = '{');
  ImplFirst := 0;
  ImplLast := 0;
  if InBody then
  begin
    I := SkipBalancedFrom(Term);
    ImplFirst := 0;
    FPos := I;
    if TokAt(FPos).S = ';' then Inc(FPos);
    ImplLast := LineOf(FToks[I - 1].Start);
    ImplFirst := LineOf(FToks[Term].Start);
  end
  else if Term < FCount then
    FPos := Term + 1
  else
    FPos := FCount;

  if High(Heads) < 0 then Exit;

  NameIdx := -1;
  NameEnd := -1;
  ArgsEnd := -1;
  RetEnd := -1;
  K := 0;
  while K <= High(Heads) do
  begin
    if FToks[Heads[K]].S = '(' then
    begin
      NameEnd := K - 1;
      Depth := 0;
      while K <= High(Heads) do
      begin
        if FToks[Heads[K]].S = '(' then Inc(Depth)
        else if FToks[Heads[K]].S = ')' then
        begin
          Dec(Depth);
          if Depth = 0 then Break;
        end;
        Inc(K);
      end;
      ArgsEnd := K;
      Break;
    end;
    Inc(K);
  end;

  S := TCppNavSym.Create;
  S.Parent := Parent;
  S.Access := Access;
  S.Kind := nkUnknown;
  Owner := '';

  if ArgsEnd >= 0 then
  begin
    K := NameEnd;
    if (K >= 0) and (FToks[Heads[K]].S = '>') then
    begin
      while (K >= 0) and (FToks[Heads[K]].S <> '<') do Dec(K);
      Dec(K);
    end;
    if (K >= 1) and SameText(FToks[Heads[K - 1]].S, 'operator') then
    begin
      S.Kind := nkOperator;
      S.Name := 'operator' + FToks[Heads[K]].S;
      NameIdx := K - 1;
      RetEnd := K - 2;
    end
    else if (K >= 0) and (FToks[Heads[K]].Kind = tkIdent) then
    begin
      NameIdx := K;
      S.Name := FToks[Heads[K]].S;
      Dec(K);
      if (K >= 0) and (FToks[Heads[K]].S = '~') then
      begin
        S.Kind := nkDestructor;
        Dec(K);
      end;
      while (K >= 1) and (FToks[Heads[K]].S = '::') and
        (FToks[Heads[K - 1]].Kind = tkIdent) do
      begin
        if Owner = '' then
          Owner := FToks[Heads[K - 1]].S
        else
          Owner := FToks[Heads[K - 1]].S + '::' + Owner;
        Dec(K, 2);
      end;
      RetEnd := K;
      if S.Kind = nkUnknown then
      begin
        if (Owner <> '') or (Parent <> nil) then
          S.Kind := nkMethod
        else
          S.Kind := nkFunction;
        if (Parent <> nil) and SameText(S.Name, Parent.Name) then
          S.Kind := nkConstructor;
      end;
    end
    else
    begin
      { no name: a cast or a macro's remnant }
      S.Free;
      Exit;
    end;

    S.Line := LineOf(FToks[Heads[NameIdx]].Start);
    S.Col := ColOf(FToks[Heads[NameIdx]].Start);
    S.Params := TokText(FToks, Heads, NameEnd + 2, ArgsEnd - 1);
    S.RetType := TypeText(FToks, Heads, 0, RetEnd);
    if InBody then
    begin
      S.First := S.Line;
      S.Last := ImplLast;
    end
    else
    begin
      S.First := S.Line;
      S.Last := S.Line;
    end;
    if Owner <> '' then
    begin
      { its declaration is elsewhere: its class's, or a class the file only implements }
      if InBody then
      begin
        S.ImplLine := S.Line;
        S.ImplFirst := S.Line;            // from its heading to its end
        S.ImplLast := ImplLast;
      end;
      AttachImpl(Owner, S);
      Exit;
    end;
  end
  else
  begin
    { a field, a property or a variable: the last name before its "= value" }
    NameIdx := -1;
    Lim := High(Heads);
    for K := High(Heads) downto 0 do
      if FToks[Heads[K]].S = '=' then
      begin
        Lim := K - 1;
        Break;
      end;
    for K := Lim downto 0 do
      if (FToks[Heads[K]].Kind = tkIdent) and not IsModifier(FToks[Heads[K]].S) then
      begin
        NameIdx := K;
        Break;
      end;
    if NameIdx < 0 then
    begin
      S.Free;
      Exit;
    end;
    S.Name := FToks[Heads[NameIdx]].S;
    S.Line := LineOf(FToks[Heads[NameIdx]].Start);
    S.Col := ColOf(FToks[Heads[NameIdx]].Start);
    S.First := S.Line;
    S.Last := S.Line;
    S.TypeName := TypeText(FToks, Heads, 0, NameIdx - 1);
    if SameText(FToks[Heads[0]].S, '__property') then
    begin
      S.Kind := nkProperty;
      if Pos('__property ', S.TypeName) = 1 then
        Delete(S.TypeName, 1, 11);
    end
    else if Parent <> nil then
      S.Kind := nkField
    else
      S.Kind := nkVariable;
  end;

  AddSym(S, Parent);
end;

{ the classes of the source's header: what they declare joins the class the file only implements -
  its bases, its fields and properties, and the methods no body here implements; a member the file
  implements keeps the line of its implementation, and takes the declaration's access level }
procedure TCppNav.MergeHeaderClass(Dest, Src: TCppNavSym; const HeaderFile: string);
var
  I, J: Integer;
  M, D: TCppNavSym;
  Used: TList;
  Key: string;
begin
  if Dest.Bases = '' then
    Dest.Bases := Src.Bases;
  { the class's declaration is the header's: the class item opens it (Dest.First and Dest.Last stay
    this file's implementations, what the caret's place is found by) }
  Dest.FileName := HeaderFile;
  Dest.Line := Src.Line;
  Dest.Col := Src.Col;
  Used := TList.Create;
  try
    for I := 0 to Src.Children.Count - 1 do
    begin
      M := TCppNavSym(Src.Children[I]);
      if M.IsRoutine then Key := CppParamsKey(M.Params) else Key := '';
      { the same signature here: its implementation is what a jump should find }
      D := nil;
      for J := 0 to Dest.Children.Count - 1 do
      begin
        D := TCppNavSym(Dest.Children[J]);
        if (Used.IndexOf(D) >= 0) or not SameText(D.Name, M.Name) or (D.IsRoutine <> M.IsRoutine) then
        begin
          D := nil;
          Continue;
        end;
        if M.IsRoutine then
        begin
          if CppParamsKey(D.Params) <> Key then D := nil;
        end
        else if D.Kind <> M.Kind then
          D := nil;
        if D <> nil then Break;
      end;
      { a default value (only the declaration writes it) or other parameter names }
      if (D = nil) and M.IsRoutine then
        for J := 0 to Dest.Children.Count - 1 do
        begin
          D := TCppNavSym(Dest.Children[J]);
          if (Used.IndexOf(D) >= 0) or not D.IsRoutine or not SameText(D.Name, M.Name) or
            (D.ImplFirst = 0) then
          begin
            D := nil;
            Continue;
          end;
          Break;
        end;
      if D <> nil then
      begin
        Used.Add(D);
        D.Access := M.Access;
        if D.RetType = '' then D.RetType := M.RetType;
      end
      else
      begin
        D := M.Clone(HeaderFile);
        D.Parent := Dest;
        Dest.Children.Add(D);
      end;
    end;
  finally
    Used.Free;
  end;
end;

procedure TCppNav.MergeHeader(const HeaderFile, HeaderText: string);
var
  H: TCppNav;
  I: Integer;
  HS, C: TCppNavSym;
begin
  if (HeaderFile = '') or (HeaderText = '') then Exit;
  H := TCppNav.Create(HeaderFile, HeaderText);
  try
    H.Scan;
    for I := 0 to H.Syms.Count - 1 do
    begin
      HS := TCppNavSym(H.Syms[I]);
      if not (HS.Kind in [nkClass, nkStruct, nkUnion]) then Continue;
      C := FindImplicitClass(HS.Name);
      if C <> nil then
        MergeHeaderClass(C, HS, HeaderFile);
    end;
  finally
    H.Free;
  end;
end;

function NavItemOf(Nav: TCINavigation; From: TCppNavSym; To_: TCINavItem): TCINavItem;
begin
  Result := TCINavItem.Create;
  Result.Name := From.Name;
  Result.Caption := From.SigText;
  Result.Kind := CppNavKindOf(From.Kind);
  Result.Col := From.Col;
  Result.FileName := From.FileName;
  if From.ImplFirst > 0 then
  begin
    Result.Line := From.ImplLine;
    Result.FirstLine := From.ImplFirst;
    Result.LastLine := From.ImplLast;
    Result.DeclFirst := From.Line;
    Result.DeclLast := From.Last;
  end
  else
  begin
    Result.Line := From.Line;
    Result.FirstLine := From.First;
    Result.LastLine := From.Last;
  end;
  Result.Owner := To_;
end;

procedure AddNavMembers(Nav: TCINavigation; From: TCppNavSym; To_: TCINavItem);
var
  J: Integer;
  W: TCppNavSym;
begin
  for J := 0 to From.Children.Count - 1 do
  begin
    W := TCppNavSym(From.Children[J]);
    if not W.IsRoutine then Continue;
    Nav.Routines.Add(NavItemOf(Nav, W, To_));
  end;
end;

function TCppNav.BuildNav: TCINavigation;
var
  I, K: Integer;
  S, M: TCppNavSym;
  C, It: TCINavItem;
begin
  Result := TCINavigation.Create;
  for I := 0 to FSyms.Count - 1 do
  begin
    S := TCppNavSym(FSyms[I]);
    if not (S.Kind in [nkClass, nkStruct, nkUnion]) then Continue;
    C := TCINavItem.Create;
    C.Name := S.Name;
    C.Caption := S.Name;
    C.Kind := CppNavKindOf(S.Kind);
    C.Line := S.Line;
    C.Col := S.Col;
    C.FileName := S.FileName;
    C.FirstLine := S.First;
    C.LastLine := S.Last;
    Result.Classes.Add(C);
    AddNavMembers(Result, S, C);
  end;
  { the classes the file only implements: their methods }
  for I := 0 to FImplicit.Count - 1 do
  begin
    S := TCppNavSym(FImplicit[I]);
    C := TCINavItem.Create;
    C.Name := S.Name;
    C.Caption := S.Name;
    C.Kind := ckClass;
    C.Line := S.Line;
    C.Col := S.Col;
    C.FileName := S.FileName;
    C.FirstLine := S.First;
    C.LastLine := S.Last;
    Result.Classes.Add(C);
    AddNavMembers(Result, S, C);
  end;
  for I := 0 to FSyms.Count - 1 do
  begin
    S := TCppNavSym(FSyms[I]);
    if S.Kind <> nkFunction then Continue;
    It := TCINavItem.Create;
    It.Name := S.Name;
    It.Caption := S.SigText;
    It.Kind := ckFunction;
    It.Col := S.Col;
    It.FileName := S.FileName;
    if S.ImplFirst > 0 then
    begin
      It.Line := S.ImplLine;
      It.FirstLine := S.ImplFirst;
      It.LastLine := S.ImplLast;
      It.DeclFirst := S.Line;
      It.DeclLast := S.Last;
    end
    else
    begin
      It.Line := S.Line;
      It.FirstLine := S.First;
      It.LastLine := S.Last;
    end;
    Result.Routines.Add(It);
  end;
end;

procedure AddStructChildren(N: TCIStructNode; S: TCppNavSym);
var
  I: Integer;
  M: TCppNavSym;
  C: TCIStructNode;
begin
  for I := 0 to S.Children.Count - 1 do
  begin
    M := TCppNavSym(S.Children[I]);
    C := N.AddChild(M.SigText, CppNavKindOf(M.Kind), M.Line, M.Col);
    C.Plain := M.Name;
    C.Visibility := Ord(M.Access);
    C.FileName := M.FileName;
    if M.Children.Count > 0 then
      AddStructChildren(C, M);
  end;
end;

function TCppNav.BuildStruct: TCIStructNode;
var
  I: Integer;
  S: TCppNavSym;
  N: TCIStructNode;
  Cap: string;
begin
  Result := TCIStructNode.Create;
  Result.Caption := ExtractFileName(FFileName);
  Result.Kind := ckUnit;
  Result.Line := 1;
  Result.Col := 1;
  for I := 0 to FSyms.Count - 1 do
  begin
    S := TCppNavSym(FSyms[I]);
    case S.Kind of
      nkClass: Cap := 'class ' + S.Name;
      nkStruct: Cap := 'struct ' + S.Name;
      nkUnion: Cap := 'union ' + S.Name;
      nkEnum: Cap := 'enum ' + S.Name;
      nkTypedef: Cap := S.Name;
      nkNamespace: Continue;
    else
      Cap := S.SigText;
    end;
    N := Result.AddChild(Cap, CppNavKindOf(S.Kind), S.Line, S.Col);
    N.Plain := S.Name;
    N.Visibility := Ord(S.Access);
    N.Ancestors := CppBaseNames(S.Bases);
    N.FileName := S.FileName;
    AddStructChildren(N, S);
  end;
  { the classes the file only implements: the header's declaration, with what the file adds }
  for I := 0 to FImplicit.Count - 1 do
  begin
    S := TCppNavSym(FImplicit[I]);
    N := Result.AddChild(S.Name, ckClass, S.Line, S.Col);
    N.Plain := S.Name;
    N.Ancestors := CppBaseNames(S.Bases);
    N.FileName := S.FileName;
    AddStructChildren(N, S);
  end;
end;

function TCppNav.BuildExplorer: TCIExpNode;
var
  I, K: Integer;
  S, M: TCppNavSym;
  N, C: TCIExpNode;
  UName: string;

  procedure SetPlace(Target: TCIExpNode; From: TCppNavSym);
  begin
    Target.Line := From.Line;
    Target.Col := From.Col;
    Target.TopLine := From.Line;
    Target.LastLine := From.Last;
    Target.SortPos := From.Line;
  end;

begin
  UName := ExtractFileName(FFileName);
  if ExtractFileExt(UName) <> '' then
    UName := Copy(UName, 1, Length(UName) - Length(ExtractFileExt(UName)));
  Result := TCIExpNode.Create;
  Result.Kind := xkUnit;
  Result.Group := xgNone;
  Result.Name := UName;
  Result.Line := 1;
  Result.Col := 1;
  for I := 0 to FSyms.Count - 1 do
  begin
    S := TCppNavSym(FSyms[I]);
    case S.Kind of
      nkClass, nkStruct, nkUnion:
        begin
          C := Result.Add(xkClass, xgClasses, S.Name);
          if S.Bases <> '' then
            C.Syntax := '(' + S.Bases + ')';
          SetPlace(C, S);
          for K := 0 to S.Children.Count - 1 do
          begin
            M := TCppNavSym(S.Children[K]);
            case M.Kind of
              nkProperty: N := C.Add(xkProperty, xgProperties, M.Name);
              nkField: N := C.Add(xkField, xgFields, M.Name);
              nkEnum: N := C.Add(xkType, xgTypes, M.Name);
            else
              N := C.Add(xkProcedure, xgMethods, M.Name);
            end;
            N.Access := AccessOfNav(M.Access);
            if M.IsRoutine then
            begin
              N.Syntax := '(' + M.Params + ')';
              if (M.RetType <> '') and not (M.Kind in [nkConstructor, nkDestructor]) then
                N.Syntax := N.Syntax + ': ' + M.RetType;
            end
            else if M.TypeName <> '' then
              N.Syntax := ': ' + M.TypeName;
            SetPlace(N, M);
            N.DeclLine := 0;
          end;
        end;
      nkEnum, nkTypedef:
        begin
          N := Result.Add(xkType, xgTypes, S.Name);
          SetPlace(N, S);
        end;
      nkFunction:
        begin
          N := Result.Add(xkProcedure, xgProcedures, S.Name);
          N.Syntax := '(' + S.Params + ')';
          if S.RetType <> '' then
            N.Syntax := N.Syntax + ': ' + S.RetType;
          SetPlace(N, S);
        end;
      nkVariable:
        begin
          N := Result.Add(xkField, xgVariables, S.Name);
          N.Syntax := ': ' + S.TypeName;
          SetPlace(N, S);
        end;
    end;
  end;
end;

function TCppNav.Navigation: TCINavigation;
begin
  Result := BuildNav;
end;

function TCppNav.Structure: TCIStructNode;
begin
  Result := BuildStruct;
end;

function TCppNav.Explorer: TCIExpNode;
begin
  Result := BuildExplorer;
end;

end.











