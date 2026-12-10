unit SdCppDecl;
{ M0 prototype (not for trunk): a declaration parser for the shape the VCL headers
  have - classes and their members, access sections, base classes, __property,
  qualified names. It is not a C++ grammar: a class body is cut into declarations at
  its semicolons and inline bodies, and each piece is interpreted. }

interface

uses Classes, SysUtils, SdCppLex, SdCppPrep;

type
  TCppAccess = (caPublic, caProtected, caPrivate, caPublished);

  TCppDeclKind = (dkClass, dkStruct, dkUnion, dkEnum, dkTypedef, dkNamespace);

  TCppMemberKind = (mkField, mkMethod, mkConstructor, mkDestructor, mkOperator,
    mkProperty, mkEnum, mkTypedef, mkUnknown);

  TCppMember = class
  public
    Kind: TCppMemberKind;
    Name: string;
    TypeName: string;        // '' for an inherited __property
    Params: string;
    Access: TCppAccess;
    Line: Integer;
    IsVirtual, IsStatic: Boolean;
  end;

  TCppType = class
  public
    Kind: TCppDeclKind;
    Name: string;            // without its qualification
    Prefix: string;          // namespace or enclosing class ('' at top level)
    FileName: string;
    Line: Integer;
    Bases: TStringList;
    Members: TList;
    IsForward: Boolean;
    IsTemplate: Boolean;
    constructor Create;
    destructor Destroy; override;
    function QualName: string;
    function MemberCount: Integer;
    function CountKind(K: TCppMemberKind): Integer;
  end;

  TCppTypes = class
  private
    FList: TList;
    function GetCount: Integer;
    function GetItem(Index: Integer): TCppType;
  public
    constructor Create;
    destructor Destroy; override;
    procedure Clear;
    procedure Add(T: TCppType);
    { the definition of Name, else its first forward declaration; Name may be qualified }
    function Find(const AName: string): TCppType;
    property Count: Integer read GetCount;
    property Items[Index: Integer]: TCppType read GetItem; default;
  end;

  TCppParser = class
  private
    FTypes: TCppTypes;
    FText: TCppText;
    FToks: array of TCppToken;
    FCount: Integer;         // tokens, with an EOF token after them
    FPos: Integer;           // 0-based index into FToks
    procedure Tokenize;
    function Tok(Index: Integer): TCppToken;
    function Cur: TCppToken;
    function TextRange(A, B: Integer): string;
    function CleanTypeText(A, B: Integer): string;
    procedure SkipBalanced(const Open, Close: string);
    procedure SkipAngle;
    procedure SkipToSemicolon;
    procedure SkipClassModifiers;
    function ReadQualified: string;
    procedure ParseScope(const Prefix: string; StopAtBrace: Boolean);
    procedure ParseClass(const Prefix: string);
    procedure ParseClassBody(D: TCppType);
    procedure ParseMember(D: TCppType; Access: TCppAccess);
    procedure Interpret(AFrom, ATo: Integer; D: TCppType; Access: TCppAccess);
    procedure AddMember(D: TCppType; Access: TCppAccess; Kind: TCppMemberKind;
      const AName, AType, AParams: string; LineNo: Integer);
  public
    constructor Create(Types: TCppTypes);
    procedure Parse(const TextRef: TCppText);
  end;

function SplitQualified(const Name: string; out Prefix, Simple: string): Boolean;
function LastQualified(const Name: string): string;
function AccessName(A: TCppAccess): string;
function KindName(K: TCppMemberKind): string;
function IsAccessLabel(const S: string): Boolean;
function AccessOf(const S: string): TCppAccess;
function IsTypeModifier(const S: string): Boolean;
function IsClassModifier(const S: string): Boolean;
function JoinPrefix(const Prefix, Name: string): string;

implementation

function IsAccessLabel(const S: string): Boolean;
begin
  Result := SameText(S, 'public') or SameText(S, 'private') or
    SameText(S, 'protected') or SameText(S, '__published');
end;

function AccessOf(const S: string): TCppAccess;
begin
  if SameText(S, 'private') then
    Result := caPrivate
  else if SameText(S, 'protected') then
    Result := caProtected
  else if SameText(S, '__published') then
    Result := caPublished
  else
    Result := caPublic;
end;

function IsTypeModifier(const S: string): Boolean;
begin
  Result :=
    SameText(S, 'virtual') or SameText(S, 'static') or SameText(S, 'inline') or
    SameText(S, '__inline') or SameText(S, '__forceinline') or
    SameText(S, '__fastcall') or SameText(S, '__cdecl') or SameText(S, '__pascal') or
    SameText(S, '__stdcall') or SameText(S, '__usercall') or
    SameText(S, 'explicit') or SameText(S, 'mutable') or SameText(S, 'register') or
    SameText(S, 'extern') or SameText(S, 'constexpr') or SameText(S, 'friend') or
    SameText(S, '__declspec') or SameText(S, '__attribute__');
end;

function IsClassModifier(const S: string): Boolean;
begin
  Result :=
    SameText(S, 'DELPHICLASS') or SameText(S, 'PASCALIMPLEMENTATION') or
    SameText(S, 'PACKAGE') or SameText(S, '_PACKED') or SameText(S, 'RTL_DELPHICLASS') or
    SameText(S, 'RTL_PASCALIMPLEMENTATION') or SameText(S, 'DELPHIREQUIRED');
end;

function JoinPrefix(const Prefix, Name: string): string;
begin
  if Prefix = '' then
    Result := Name
  else if Name = '' then
    Result := Prefix
  else
    Result := Prefix + '::' + Name;
end;

function SplitQualified(const Name: string; out Prefix, Simple: string): Boolean;
var
  P: Integer;
begin
  P := LastDelimiter(':', Name);
  if (P > 1) and (Name[P - 1] = ':') then
  begin
    Prefix := Copy(Name, 1, P - 2);
    Simple := Copy(Name, P + 1, MaxInt);
    Result := True;
  end
  else
  begin
    Prefix := '';
    Simple := Name;
    Result := False;
  end;
end;

function LastQualified(const Name: string): string;
var
  P: string;
  S: string;
begin
  SplitQualified(Name, P, S);
  Result := S;
end;

function AccessName(A: TCppAccess): string;
begin
  case A of
    caPublic: Result := 'public';
    caProtected: Result := 'protected';
    caPrivate: Result := 'private';
  else
    Result := 'published';
  end;
end;

function KindName(K: TCppMemberKind): string;
begin
  case K of
    mkField: Result := 'field';
    mkMethod: Result := 'method';
    mkConstructor: Result := 'constructor';
    mkDestructor: Result := 'destructor';
    mkOperator: Result := 'operator';
    mkProperty: Result := 'property';
    mkEnum: Result := 'enum';
    mkTypedef: Result := 'typedef';
  else
    Result := 'unknown';
  end;
end;

{ TCppType }

constructor TCppType.Create;
begin
  inherited Create;
  Bases := TStringList.Create;
  Members := TList.Create;
end;

destructor TCppType.Destroy;
var
  I: Integer;
begin
  for I := 0 to Members.Count - 1 do
    TCppMember(Members[I]).Free;
  Members.Free;
  Bases.Free;
  inherited Destroy;
end;

function TCppType.QualName: string;
begin
  if Prefix <> '' then
    Result := Prefix + '::' + Name
  else
    Result := Name;
end;

function TCppType.MemberCount: Integer;
begin
  Result := Members.Count;
end;

function TCppType.CountKind(K: TCppMemberKind): Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to Members.Count - 1 do
    if TCppMember(Members[I]).Kind = K then
      Inc(Result);
end;

{ TCppTypes }

constructor TCppTypes.Create;
begin
  inherited Create;
  FList := TList.Create;
end;

destructor TCppTypes.Destroy;
begin
  Clear;
  FList.Free;
  inherited Destroy;
end;

procedure TCppTypes.Clear;
var
  I: Integer;
begin
  for I := 0 to FList.Count - 1 do
    TCppType(FList[I]).Free;
  FList.Clear;
end;

procedure TCppTypes.Add(T: TCppType);
begin
  FList.Add(T);
end;

function TCppTypes.Find(const AName: string): TCppType;
var
  I: Integer;
  Simple: string;
  P: string;
  T: TCppType;
begin
  Result := nil;
  if AName = '' then Exit;
  Simple := LastQualified(AName);
  for I := 0 to FList.Count - 1 do
  begin
    T := TCppType(FList[I]);
    if (T.Name = Simple) and not T.IsForward then
    begin
      Result := T;
      Exit;
    end;
  end;
  for I := 0 to FList.Count - 1 do
  begin
    T := TCppType(FList[I]);
    if T.Name = Simple then
    begin
      Result := T;
      Exit;
    end;
  end;
end;

function TCppTypes.GetCount: Integer;
begin
  Result := FList.Count;
end;

function TCppTypes.GetItem(Index: Integer): TCppType;
begin
  Result := TCppType(FList[Index]);
end;

{ TCppParser }

constructor TCppParser.Create(Types: TCppTypes);
begin
  inherited Create;
  FTypes := Types;
end;

procedure TCppParser.Tokenize;
var
  Lex: TCppLexer;
  T: TCppToken;
  N: Integer;
begin
  Lex := TCppLexer.Create(FText.Text);
  try
    N := 0;
    SetLength(FToks, 4096);
    while Lex.Next(T) do
    begin
      if N >= Length(FToks) then
        SetLength(FToks, Length(FToks) * 2);
      FToks[N] := T;
      Inc(N);
    end;
    if N >= Length(FToks) then
      SetLength(FToks, N + 1);
    FToks[N].Kind := tkEOF;
    FToks[N].Start := Length(FText.Text) + 1;
    FToks[N].Len := 0;
    FToks[N].S := '';
    FCount := N;
  finally
    Lex.Free;
  end;
end;

function TCppParser.Tok(Index: Integer): TCppToken;
begin
  if (Index >= 0) and (Index < FCount) then
    Result := FToks[Index]
  else
  begin
    Result.Kind := tkEOF;
    Result.Start := 0;
    Result.Len := 0;
    Result.S := '';
  end;
end;

function TCppParser.Cur: TCppToken;
begin
  Result := Tok(FPos);
end;

function TCppParser.TextRange(A, B: Integer): string;
var
  S, E: Integer;
begin
  Result := '';
  if (A < 0) or (B <= A) or (A >= FCount) then Exit;
  if B > FCount then B := FCount;
  S := FToks[A].Start;
  E := FToks[B - 1].Start + FToks[B - 1].Len;
  if E > S then
    Result := Trim(FText.Slice(S, E - S));
end;

function TCppParser.CleanTypeText(A, B: Integer): string;
var
  I: Integer;
  S: string;
  Depth: Integer;
begin
  Result := '';
  I := A;
  while I < B do
  begin
    S := FToks[I].S;
    if FToks[I].Kind = tkIdent then
    begin
      if (S = '__declspec') or (S = '__attribute__') or (S = 'alignas') then
      begin
        Inc(I);
        if (I < B) and (FToks[I].S = '(') then
        begin
          Depth := 0;
          repeat
            if FToks[I].S = '(' then Inc(Depth)
            else if FToks[I].S = ')' then Dec(Depth);
            Inc(I);
          until (I >= B) or (Depth <= 0);
        end;
        Continue;
      end;
      if IsTypeModifier(S) then
      begin
        Inc(I);
        Continue;
      end;
    end;
    if Result <> '' then
      Result := Result + ' ';
    Result := Result + FToks[I].S;
    Inc(I);
  end;
end;

procedure TCppParser.SkipBalanced(const Open, Close: string);
var
  Depth: Integer;
begin
  if Cur.S <> Open then
  begin
    Inc(FPos);
    Exit;
  end;
  Depth := 0;
  while FPos < FCount do
  begin
    if Cur.S = Open then
      Inc(Depth)
    else if Cur.S = Close then
    begin
      Dec(Depth);
      if Depth = 0 then
      begin
        Inc(FPos);
        Exit;
      end;
    end;
    Inc(FPos);
  end;
end;

procedure TCppParser.SkipAngle;
var
  Depth: Integer;
begin
  Depth := 0;
  while FPos < FCount do
  begin
    if Cur.S = '<' then
      Inc(Depth)
    else if Cur.S = '>' then
    begin
      Dec(Depth);
      if Depth <= 0 then
      begin
        Inc(FPos);
        Exit;
      end;
    end
    else if Cur.S = '>>' then
    begin
      Dec(Depth, 2);
      if Depth <= 0 then
      begin
        Inc(FPos);
        Exit;
      end;
    end;
    Inc(FPos);
  end;
end;

procedure TCppParser.SkipToSemicolon;
var
  Paren, Bracket: Integer;
  Advanced: Boolean;
begin
  Paren := 0;
  Bracket := 0;
  while FPos < FCount do
  begin
    Advanced := True;
    if FToks[FPos].Kind = tkPunct then
    begin
      if Cur.S = '(' then
        Inc(Paren)
      else if Cur.S = ')' then
      begin
        if Paren > 0 then Dec(Paren);
      end
      else if Cur.S = '[' then
        Inc(Bracket)
      else if Cur.S = ']' then
      begin
        if Bracket > 0 then Dec(Bracket);
      end
      else if (Paren = 0) and (Bracket = 0) and (Cur.S = ';') then
      begin
        Inc(FPos);
        Exit;
      end
      else if (Paren = 0) and (Bracket = 0) and (Cur.S = '}') then
        Exit
      else if (Paren = 0) and (Bracket = 0) and (Cur.S = '{') then
      begin
        SkipBalanced('{', '}');
        Advanced := False;
      end;
    end;
    if Advanced then
      Inc(FPos);
  end;
end;

procedure TCppParser.SkipClassModifiers;
begin
  while FPos < FCount do
  begin
    if FToks[FPos].Kind = tkDirective then
    begin
      Inc(FPos);
      Continue;
    end;
    if FToks[FPos].Kind <> tkIdent then Exit;
    if (Cur.S = '__declspec') or (Cur.S = '__attribute__') then
    begin
      Inc(FPos);
      if Cur.S = '(' then
        SkipBalanced('(', ')');
      Continue;
    end;
    if IsClassModifier(Cur.S) then
    begin
      Inc(FPos);
      Continue;
    end;
    Exit;
  end;
end;

function TCppParser.ReadQualified: string;
begin
  Result := '';
  while FPos < FCount do
  begin
    if FToks[FPos].Kind <> tkIdent then Exit;
    if Result <> '' then
      Result := Result + '::';
    Result := Result + FToks[FPos].S;
    Inc(FPos);
    if not ((FPos < FCount) and (FToks[FPos].Kind = tkPunct) and
      (FToks[FPos].S = '::')) then
      Exit;
    Inc(FPos);
  end;
end;

procedure TCppParser.Parse(const TextRef: TCppText);
begin
  FText := TextRef;
  FPos := 0;
  Tokenize;
  ParseScope('', False);
end;

procedure TCppParser.ParseScope(const Prefix: string; StopAtBrace: Boolean);
var
  T: TCppToken;
  NsName: string;
begin
  while FPos < FCount do
  begin
    T := Cur;
    if T.Kind = tkPunct then
    begin
      if (T.S = '}') and StopAtBrace then
        Exit;
      if T.S = '{' then
      begin
        { an initializer or a block that is not a class: skip it, its braces are
          not ours }
        SkipBalanced('{', '}');
        Continue;
      end;
      Inc(FPos);
      Continue;
    end;
    if T.Kind = tkDirective then
    begin
      Inc(FPos);
      Continue;
    end;
    if T.Kind = tkIdent then
    begin
      if T.S = 'namespace' then
      begin
        Inc(FPos);
        NsName := '';
        if Cur.Kind = tkIdent then
          NsName := ReadQualified;
        if Cur.S = '{' then
        begin
          Inc(FPos);
          ParseScope(JoinPrefix(Prefix, NsName), True);
          if Cur.S = '}' then
            Inc(FPos);
        end
        else
          SkipToSemicolon;
        Continue;
      end;
      if T.S = 'template' then
      begin
        Inc(FPos);
        if Cur.S = '<' then
          SkipAngle;
        Continue;
      end;
      if (T.S = 'class') or (T.S = 'struct') or (T.S = 'union') then
      begin
        ParseClass(Prefix);
        Continue;
      end;
      if (T.S = 'enum') or (T.S = 'typedef') or (T.S = 'using') or
         (T.S = 'static_assert') then
      begin
        { 'typedef struct X ... Y;' declares a class: step over the keyword and
          let the loop reach it }
        Inc(FPos);
        Continue;
      end;
      if T.S = 'extern' then
      begin
        Inc(FPos);
        if Cur.Kind = tkString then
          Inc(FPos);
        if Cur.S = '{' then
          Inc(FPos);          // its declarations are parsed as top level
        Continue;
      end;
    end;
    Inc(FPos);
  end;
end;

procedure TCppParser.ParseClass(const Prefix: string);
var
  KindToken: string;
  D: TCppType;
  QName, Q: string;
  LineNo, StartPos: Integer;
begin
  KindToken := Cur.S;
  StartPos := FPos;
  LineNo := FText.LineOf(FToks[FPos].Start);
  Inc(FPos);
  SkipClassModifiers;
  QName := '';
  if Cur.Kind = tkIdent then
    QName := ReadQualified;
  if QName = '' then
  begin
    { anonymous: skip whatever body it has }
    SkipToSemicolon;
    Exit;
  end;

  D := TCppType.Create;
  D.Kind := dkClass;
  if KindToken = 'struct' then D.Kind := dkStruct
  else if KindToken = 'union' then D.Kind := dkUnion;
  SplitQualified(QName, Q, D.Name);
  if Q <> '' then
    D.Prefix := Q
  else
    D.Prefix := Prefix;
  D.FileName := FText.Name;
  D.Line := LineNo;

  if Cur.S = ':' then
  begin
    Inc(FPos);
    while (FPos < FCount) and (Cur.S <> '{') and (Cur.S <> ';') do
    begin
      if Cur.Kind = tkIdent then
      begin
        if (Cur.S = 'public') or (Cur.S = 'private') or (Cur.S = 'protected') or
           (Cur.S = 'virtual') then
          Inc(FPos)
        else
          D.Bases.Add(ReadQualified);
      end
      else
        Inc(FPos);
    end;
  end;

  if Cur.S = ';' then
  begin
    D.IsForward := True;
    Inc(FPos);
    FTypes.Add(D);
    Exit;
  end;
  if Cur.S = '{' then
  begin
    FTypes.Add(D);
    ParseClassBody(D);
  end
  else
  begin
    D.Free;
    SkipToSemicolon;
  end;
end;

procedure TCppParser.ParseClassBody(D: TCppType);
var
  Access: TCppAccess;
begin
  if D.Kind = dkClass then
    Access := caPrivate
  else
    Access := caPublic;
  Inc(FPos);                       // '{'
  while FPos < FCount do
  begin
    if Cur.Kind = tkDirective then
    begin
      Inc(FPos);
      Continue;
    end;
    if Cur.S = '}' then
    begin
      Inc(FPos);
      Exit;
    end;
    if Cur.Kind = tkIdent then
    begin
      if IsAccessLabel(Cur.S) and (Tok(FPos + 1).S = ':') then
      begin
        Access := AccessOf(Cur.S);
        Inc(FPos, 2);
        Continue;
      end;
      if (Cur.S = 'class') or (Cur.S = 'struct') or (Cur.S = 'union') then
      begin
        ParseClass(D.QualName);
        Continue;
      end;
      if (Cur.S = 'enum') or (Cur.S = 'typedef') or (Cur.S = 'friend') or
         (Cur.S = 'using') or (Cur.S = 'static_assert') then
      begin
        SkipToSemicolon;
        Continue;
      end;
      if Cur.S = 'template' then
      begin
        Inc(FPos);
        if Cur.S = '<' then
          SkipAngle;
        Continue;
      end;
    end;
    ParseMember(D, Access);
  end;
end;

procedure TCppParser.ParseMember(D: TCppType; Access: TCppAccess);
var
  StartIdx, Paren, Bracket: Integer;
  IsProp: Boolean;
begin
  StartIdx := FPos;
  Paren := 0;
  Bracket := 0;
  IsProp := Cur.S = '__property';
  while FPos < FCount do
  begin
    if Cur.Kind = tkDirective then
    begin
      Inc(FPos);
      Continue;
    end;
    if Cur.Kind = tkPunct then
    begin
      if Cur.S = '(' then
        Inc(Paren)
      else if Cur.S = ')' then
      begin
        if Paren > 0 then Dec(Paren);
      end
      else if Cur.S = '[' then
        Inc(Bracket)
      else if Cur.S = ']' then
      begin
        if Bracket > 0 then Dec(Bracket);
      end
      else if (Paren = 0) and (Bracket = 0) and (Cur.S = '{') then
      begin
        if IsProp or ((FPos > StartIdx) and (Tok(FPos - 1).S = '=')) then
        begin
          SkipBalanced('{', '}');
          Continue;
        end;
        Interpret(StartIdx, FPos, D, Access);       // an inline body: the heading only
        SkipBalanced('{', '}');
        Exit;
      end
      else if (Paren = 0) and (Bracket = 0) and (Cur.S = ';') then
      begin
        Interpret(StartIdx, FPos, D, Access);
        Inc(FPos);
        Exit;
      end
      else if (Paren = 0) and (Bracket = 0) and (Cur.S = '}') then
      begin
        if FPos > StartIdx then
          Interpret(StartIdx, FPos, D, Access);
        Exit;                                        // the body ends; caller closes it
      end;
    end;
    Inc(FPos);
  end;
end;

procedure TCppParser.AddMember(D: TCppType; Access: TCppAccess; Kind: TCppMemberKind;
  const AName, AType, AParams: string; LineNo: Integer);
var
  M: TCppMember;
begin
  if AName = '' then Exit;
  M := TCppMember.Create;
  M.Kind := Kind;
  M.Name := AName;
  M.TypeName := AType;
  M.Params := AParams;
  M.Access := Access;
  M.Line := LineNo;
  D.Members.Add(M);
end;

procedure TCppParser.Interpret(AFrom, ATo: Integer; D: TCppType; Access: TCppAccess);
var
  P, I, NameIdx, Limit, Lo, Hi: Integer;
  Name, TypeText, Params: string;
  Kind: TCppMemberKind;
begin
  Lo := AFrom;
  Hi := ATo;
  if Hi <= Lo then Exit;
  while (Lo < Hi) and (FToks[Lo].Kind = tkDirective) do
    Inc(Lo);
  if Hi <= Lo then Exit;

  if FToks[Lo].Kind = tkIdent then
  begin
    if FToks[Lo].S = '__property' then
    begin
      Limit := Hi;
      for I := Lo + 1 to Hi - 1 do
        if (FToks[I].Kind = tkPunct) and ((FToks[I].S = '=') or (FToks[I].S = '[')) then
        begin
          Limit := I;
          Break;
        end;
      NameIdx := -1;
      for I := Limit - 1 downto Lo + 1 do
        if FToks[I].Kind = tkIdent then
        begin
          NameIdx := I;
          Break;
        end;
      if NameIdx > 0 then
      begin
        Name := FToks[NameIdx].S;
        TypeText := CleanTypeText(Lo + 1, NameIdx);   // '' = inherited property
        AddMember(D, Access, mkProperty, Name, TypeText, '',
          FText.LineOf(FToks[Lo].Start));
      end;
      Exit;
    end;
    if (FToks[Lo].S = 'typedef') or (FToks[Lo].S = 'using') or
       (FToks[Lo].S = 'friend') or (FToks[Lo].S = 'static_assert') then
      Exit;
    if FToks[Lo].S = 'enum' then
    begin
      Name := '';
      for I := Lo + 1 to Hi - 1 do
        if FToks[I].Kind = tkIdent then
        begin
          Name := FToks[I].S;
          Break;
        end;
      AddMember(D, Access, mkEnum, Name, '', '', FText.LineOf(FToks[Lo].Start));
      Exit;
    end;
  end;

  { a method if there is a '(' that follows a name }
  P := -1;
  I := Lo;
  while I < Hi do
  begin
    if (FToks[I].Kind = tkIdent) and
       ((FToks[I].S = '__declspec') or (FToks[I].S = '__attribute__')) and
       (I + 1 < Hi) and (FToks[I + 1].S = '(') then
    begin
      { skip the group, its parentheses are not a parameter list }
      Inc(I);
      while (I < Hi) and (FToks[I].S <> ')') do
        Inc(I);
      Inc(I);
      Continue;
    end;
    if (FToks[I].Kind = tkPunct) and (FToks[I].S = '(') then
    begin
      P := I;
      Break;
    end;
    Inc(I);
  end;

  if (P > Lo) and (FToks[P - 1].Kind = tkIdent) then
  begin
    NameIdx := P - 1;
    Name := FToks[NameIdx].S;
    if (NameIdx > Lo) and (FToks[NameIdx - 1].S = '~') then
    begin
      Kind := mkDestructor;
      TypeText := '';
      Name := '~' + Name;
    end
    else if (NameIdx > Lo) and (FToks[NameIdx - 1].S = 'operator') then
    begin
      Kind := mkOperator;
      TypeText := '';
      Name := 'operator ' + FToks[NameIdx].S;
    end
    else if Name = D.Name then
    begin
      Kind := mkConstructor;
      TypeText := '';
    end
    else
    begin
      Kind := mkMethod;
      TypeText := CleanTypeText(Lo, NameIdx);
    end;
    Params := TextRange(P, Hi);
    AddMember(D, Access, Kind, Name, TypeText, Params,
      FText.LineOf(FToks[Lo].Start));
    Exit;
  end;

  if (P > Lo + 1) and (FToks[P - 1].Kind = tkPunct) and
     (FToks[P - 2].S = 'operator') then
  begin
    Name := 'operator ' + FToks[P - 1].S;
    AddMember(D, Access, mkOperator, Name, '', TextRange(P, Hi),
      FText.LineOf(FToks[Lo].Start));
    Exit;
  end;

  { a field: the last identifier before '[', '=' or the end }
  Limit := Hi;
  for I := Lo to Hi - 1 do
    if (FToks[I].Kind = tkPunct) and ((FToks[I].S = '=') or (FToks[I].S = '[')) then
    begin
      Limit := I;
      Break;
    end;
  NameIdx := -1;
  for I := Limit - 1 downto Lo do
    if FToks[I].Kind = tkIdent then
    begin
      NameIdx := I;
      Break;
    end;
  if NameIdx < 0 then Exit;
  Name := FToks[NameIdx].S;
  if IsTypeModifier(Name) or (Name = '__property') then Exit;
  TypeText := CleanTypeText(Lo, NameIdx);
  if TypeText = '' then Exit;
  AddMember(D, Access, mkField, Name, TypeText, '',
    FText.LineOf(FToks[Lo].Start));
end;

end.
