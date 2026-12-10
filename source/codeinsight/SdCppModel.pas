unit SdCppModel;
{ The C++ code model: the types of the file being edited, the VCL headers' types behind them,
  and the two questions the insight asks them - what a name's type is, and what a type has.

  M1 scope: classes and their members, base classes (the closure), and the type of a simple
  identifier chain (a, a->b, a.b, A::B). }

interface

uses
  Classes, SysUtils, SdCppLex, SdCppPrep, SdCppDecl;

type
  { what a member of a class is shown as in the completion list }
  TCppMemberInfo = record
    Name: string;
    Signature: string;       // 'void Click(void)', 'bool Default', 'Caption'
    TypeName: string;
    Params: string;
    Kind: TCppMemberKind;
    Access: TCppAccess;
    DeclaredIn: string;
    FileName: string;
    Line: Integer;
  end;
  PTCppMemberInfo = ^TCppMemberInfo;

  TCppModel = class
  private
    FGlobal: TCppTypes;          // the headers' types (not owned: the index's)
    FFile: TCppTypes;            // the file's own (owned)
    FFileName: string;
    FText: string;
    procedure Reparse;
    function TypeOfCall(const Text: string; Pos: Integer; const Callee: string): string;
  public
    constructor Create(Global: TCppTypes);
    destructor Destroy; override;
    { the text of the file the questions are about; parsed when it changed }
    procedure SetFile(const FileName, Text: string);
    { another text of the same file's translation unit (its header): its types join the file's }
    procedure AddFile(const FileName, Text: string);
    function FindType(const Name: string): TCppType;
    { the name's type as the text before Pos declares it ('TButton' for 'TButton *b;'), '' when
      it is not found }
    function TypeOfName(const Text: string; Pos: Integer; const Name: string): string;
    { the type of the expression that ends at Pos (Pos: where the operator after it starts) }
    function TypeOfExprBefore(const Text: string; Pos: Integer): string;
    { the class whose member the text at Pos is in ('' at file scope): a method's body is in
      its class, a class body's members in the class }
    function EnclosingClass(const Text: string; Pos: Integer): string;
    { the public (and published) members of a type and of its bases, in declaration order }
    function MembersOf(const TypeName: string; List: TList): Boolean;   // of TCppMemberInfo
    { the members a text in class Enclosing may use: public and published everywhere, protected
      in the class and its descendants, private in the class alone }
    function MembersOfIn(const TypeName, Enclosing: string; List: TList): Boolean;
    { the types whose name starts with Prefix, the file's first (TCppType, not owned) }
    procedure TypesStartingWith(const Prefix: string; List: TList);
    property FileTypes: TCppTypes read FFile;
    property GlobalTypes: TCppTypes read FGlobal;
  end;

implementation

function AccessChar(A: TCppAccess): Char;
begin
  case A of
    caPublic: Result := '+';
    caProtected: Result := '#';
    caPrivate: Result := '-';
  else
    Result := '~';
  end;
end;

{ 'Menus :: TPopupMenu *' -> 'Menus::TPopupMenu' - what FindType and MembersOf take }
function NormalizeTypeName(const S: string): string;
var
  I, N: Integer;
begin
  Result := '';
  N := Length(S);
  I := 1;
  while I <= N do
  begin
    if S[I] in [' ', #9] then
      Inc(I)
    else if (S[I] = '*') or (S[I] = '&') then
      Inc(I)
    else if (S[I] = ':') and (I < N) and (S[I + 1] = ':') then
    begin
      { take out the spaces around '::' }
      while (Result <> '') and (Result[Length(Result)] = ' ') do
        Delete(Result, Length(Result), 1);
      Result := Result + '::';
      Inc(I, 2);
      while (I <= N) and (S[I] = ' ') do
        Inc(I);
    end
    else
    begin
      Result := Result + S[I];
      Inc(I);
    end;
  end;
  while (Result <> '') and ((Result[Length(Result)] = ' ') or (Result[Length(Result)] = '*') or
    (Result[Length(Result)] = '&')) do
    Delete(Result, Length(Result), 1);
end;

constructor TCppModel.Create(Global: TCppTypes);
begin
  inherited Create;
  FGlobal := Global;
  FFile := TCppTypes.Create;
end;

destructor TCppModel.Destroy;
begin
  FFile.Free;
  inherited Destroy;
end;

procedure TCppModel.Reparse;
var
  Parser: TCppParser;
  T: TCppText;
begin
  FFile.Clear;
  if FText = '' then Exit;
  T := TCppText.Create(FFileName);
  try
    T.SetRawText(FText);
    Parser := TCppParser.Create(FFile);
    try
      Parser.Parse(T);
    finally
      Parser.Free;
    end;
  finally
    T.Free;
  end;
end;

procedure TCppModel.SetFile(const FileName, Text: string);
begin
  if (FileName = FFileName) and (Text = FText) then Exit;
  FFileName := FileName;
  FText := Text;
  Reparse;
end;

{ another text of the file's translation unit (its header): its types join the file's }
procedure TCppModel.AddFile(const FileName, Text: string);
var
  Parser: TCppParser;
  T: TCppText;
begin
  if Text = '' then Exit;
  T := TCppText.Create(FileName);
  try
    T.SetRawText(Text);
    Parser := TCppParser.Create(FFile);
    try
      Parser.Parse(T);
    finally
      Parser.Free;
    end;
  finally
    T.Free;
  end;
end;

function TCppModel.FindType(const Name: string): TCppType;
begin
  Result := FFile.Find(Name);
  if Result = nil then
    Result := FGlobal.Find(Name);
end;

{ the type named by the tokens A .. B-1 (idents and '::'), '' when that is no type }
function TokensTypeName(Toks: array of TCppToken; A, B: Integer): string;

  function Piece(I: Integer): string;
  begin
    Result := Toks[I].S;
  end;

var
  I: Integer;
begin
  Result := '';
  for I := A to B - 1 do
  begin
    if Toks[I].Kind <> tkIdent then Exit;
    if Result <> '' then
      Result := Result + '::';
    Result := Result + Piece(I);
  end;
end;

function IsDelimiter(const T: TCppToken): Boolean;
begin
  Result := (T.Kind = tkPunct) and ((T.S = ';') or (T.S = '{') or (T.S = '}') or
    (T.S = '(') or (T.S = ')') or (T.S = ',') or (T.S = '='));
end;

{ a parenthesized expression that begins as a cast - '((TButton *)Sender)': TButton }
function CastTypeInParens(const Text: string; RParen: Integer; out OpenPos: Integer): string;
var
  Lex: TCppLexer;
  Toks: array of TCppToken;
  T: TCppToken;
  N, J, K: Integer;
  Inner: string;
begin
  Result := '';
  OpenPos := 0;
  { the matching '(' }
  J := RParen;
  K := 0;
  while J >= 1 do
  begin
    if Text[J] = ')' then
      Inc(K)
    else if Text[J] = '(' then
    begin
      Dec(K);
      if K = 0 then Break;
    end;
    Dec(J);
  end;
  if J < 1 then Exit;
  OpenPos := J;
  Inner := Copy(Text, J + 1, RParen - J - 1);

  Lex := TCppLexer.Create(Inner);
  try
    N := 0;
    SetLength(Toks, 64);
    while Lex.Next(T) do
    begin
      if N >= Length(Toks) then
        SetLength(Toks, Length(Toks) * 2);
      Toks[N] := T;
      Inc(N);
    end;
  finally
    Lex.Free;
  end;
  { '(Type *)' or '(Type &)' at its start }
  if (N < 4) or (Toks[0].S <> '(') or (Toks[1].Kind <> tkIdent) then Exit;
  Result := Toks[1].S;
  K := 2;
  while (K + 1 < N) and (Toks[K].S = '::') and (Toks[K + 1].Kind = tkIdent) do
  begin
    Result := Result + '::' + Toks[K + 1].S;
    Inc(K, 2);
  end;
  if (K + 1 < N) and ((Toks[K].S = '*') or (Toks[K].S = '&')) and (Toks[K + 1].S = ')') then
    Result := Result
  else
    Result := '';
end;

{ the field of a class (or of its bases) that is called Name: its type }
function MemberType(Model: TCppModel; const TypeName, Name: string; Depth: Integer): string; forward;

function TCppModel.TypeOfCall(const Text: string; Pos: Integer; const Callee: string): string;
var
  Lex: TCppLexer;
  Toks: array of TCppToken;
  T: TCppToken;
  N, I, J, A, S1, E1: Integer;
  Ty: TCppType;
  S: string;
begin
  Result := '';
  if (Pos <= 1) or (Callee = '') then Exit;
  Lex := TCppLexer.Create(Copy(Text, 1, Pos - 1));
  try
    N := 0;
    SetLength(Toks, 512);
    while Lex.Next(T) do
    begin
      if N >= Length(Toks) then
        SetLength(Toks, Length(Toks) * 2);
      Toks[N] := T;
      Inc(N);
    end;
  finally
    Lex.Free;
  end;
  { the 'Callee (' that is a declaration: a method ('Class::Callee') or one with a type before
    it. The call itself has neither, so the last one that does is where it is declared }
  for J := N - 1 downto 0 do
    if (Toks[J].Kind = tkIdent) and (Toks[J].S = Callee) and (J + 1 < N) and
       (Toks[J + 1].S = '(') then
    begin
      if (J >= 2) and (Toks[J - 1].S = '::') and (Toks[J - 2].Kind = tkIdent) then
      begin
        Ty := FindType(Toks[J - 2].S);
        if Ty <> nil then
        begin
          Result := MemberType(Self, Ty.QualName, Callee, 0);
          if Result <> '' then Exit;
        end;
      end;
      A := J - 1;
      while (A >= 0) and ((Toks[A].Kind = tkIdent) or (Toks[A].S = '::') or
            (Toks[A].S = '*') or (Toks[A].S = '&')) do
        Dec(A);
      if (A + 1 < J) and (Toks[A + 1].Kind = tkIdent) then
      begin
        S1 := Toks[A + 1].Start;
        E1 := Toks[J - 1].Start + Toks[J - 1].Len;
        Result := NormalizeTypeName(Copy(Text, S1, E1 - S1));
        if Result <> '' then Exit;
      end;
    end;

  { a method of the class the caret is in }
  S1 := 0;
  S := EnclosingClass(Text, Pos);
  if S <> '' then
    Result := MemberType(Self, S, Callee, 0);
end;

function TCppModel.EnclosingClass(const Text: string; Pos: Integer): string;
var
  Lex: TCppLexer;
  Toks: array of TCppToken;
  T: TCppToken;
  N, J, K, Limit, Open, Depth: Integer;

  { the '{' that opens the block the text at From is in (scanning back) }
  function BraceBefore(From: Integer; out At: Integer): Boolean;
  var
    I, D: Integer;
  begin
    At := -1;
    D := 0;
    I := From;
    while I >= 0 do
    begin
      if Toks[I].Kind = tkPunct then
      begin
        if Toks[I].S = '}' then Inc(D)
        else if Toks[I].S = '{' then
        begin
          if D = 0 then
          begin
            At := I;
            Result := True;
            Exit;
          end;
          Dec(D);
        end;
      end;
      Dec(I);
    end;
    Result := False;
  end;

begin
  Result := '';
  if Pos <= 1 then Exit;
  Lex := TCppLexer.Create(Copy(Text, 1, Pos - 1));
  try
    N := 0;
    SetLength(Toks, 512);
    while Lex.Next(T) do
    begin
      if N >= Length(Toks) then
        SetLength(Toks, Length(Toks) * 2);
      Toks[N] := T;
      Inc(N);
    end;
  finally
    Lex.Free;
  end;
  { the innermost block, then the ones around it: a method's body is in its class's }
  Limit := N - 1;
  while Limit >= 0 do
  begin
    if not BraceBefore(Limit, Open) then Exit;
    { the heading before that '{': 'class TForm1 : public TForm' or 'void TForm1::Foo(...)' }
    J := Open - 1;
    if (J >= 0) and (Toks[J].S = ')') then
    begin
      Depth := 0;
      while J >= 0 do
      begin
        if Toks[J].S = ')' then Inc(Depth)
        else if Toks[J].S = '(' then
        begin
          Dec(Depth);
          if Depth = 0 then
          begin
            Dec(J);
            Break;
          end;
        end;
        Dec(J);
      end;
    end;
    { the heading starts after the last semicolon or closing brace }
    K := J;
    while (K >= 0) and not ((Toks[K].Kind = tkPunct) and
      ((Toks[K].S = ';') or (Toks[K].S = '}'))) do Dec(K);
    Inc(K);
    { a class body: its keyword names it }
    while K <= J do
    begin
      if (Toks[K].Kind = tkIdent) and (SameText(Toks[K].S, 'class') or
        SameText(Toks[K].S, 'struct') or SameText(Toks[K].S, 'union')) then
      begin
        Inc(K);
        while (K <= J) and (Toks[K].Kind <> tkIdent) do Inc(K);
        if K <= J then
          Result := Toks[K].S;
        Exit;
      end;
      Inc(K);
    end;
    { a method's body: 'TForm1::Foo' names its class }
    if (J >= 2) and (Toks[J].Kind = tkIdent) and (Toks[J - 1].S = '::') and
      (Toks[J - 2].Kind = tkIdent) then
    begin
      Result := Toks[J - 2].S;
      Exit;
    end;
    { a plain routine or another block: the class may be around it }
    Limit := Open - 1;
  end;
end;

function TCppModel.TypeOfName(const Text: string; Pos: Integer; const Name: string): string;
var
  Lex: TCppLexer;
  Toks: array of TCppToken;
  T: TCppToken;
  N, I, Last, A: Integer;
  PrevOk: Boolean;
  S: string;
begin
  Result := '';
  if (Pos <= 1) or (Name = '') then Exit;
  if Name = 'this' then
  begin
    Result := EnclosingClass(Text, Pos);
    Exit;
  end;
  Lex := TCppLexer.Create(Copy(Text, 1, Pos - 1));
  try
    N := 0;
    SetLength(Toks, 1024);
    while Lex.Next(T) do
    begin
      if N >= Length(Toks) then
        SetLength(Toks, Length(Toks) * 2);
      Toks[N] := T;
      Inc(N);
    end;
  finally
    Lex.Free;
  end;
  if N = 0 then Exit;

  { the last place that declares the name: '<type> *name ;' or '<type> name ;' - a use
    ('name =', 'name->', 'name)') does not count }
  for I := N - 1 downto 1 do
  begin
    if (Toks[I].Kind <> tkIdent) or (Toks[I].S <> Name) then Continue;
    if not ((I + 1 >= N) or IsDelimiter(Toks[I + 1]) or (Toks[I + 1].S = '[')) then Continue;
    PrevOk := (Toks[I - 1].Kind = tkIdent) or
      ((Toks[I - 1].Kind = tkPunct) and ((Toks[I - 1].S = '*') or (Toks[I - 1].S = '&')));
    if not PrevOk then Continue;
    if (Toks[I - 1].Kind = tkPunct) and ((Toks[I - 1].S = '*') or (Toks[I - 1].S = '&')) then
      Last := I - 2
    else
      Last := I - 1;
    if Last < 0 then Continue;
    if Toks[Last].Kind <> tkIdent then Continue;
    { the type: the identifiers and '::' before it, back to a delimiter }
    A := Last;
    while (A - 2 >= 0) and (Toks[A - 1].S = '::') and (Toks[A - 2].Kind = tkIdent) do
      Dec(A, 2);
    Result := NormalizeTypeName(TokensTypeName(Toks, A, Last + 1));
    if Result <> '' then Exit;
  end;
  { a member of the class whose method this text is in: 'Button1->' inside TForm1::Click }
  S := EnclosingClass(Text, Pos);
  if S <> '' then
    Result := MemberType(Self, S, Name, 0);
end;

{ the field of a class (or of its bases) that is called Name: its type }
function MemberType(Model: TCppModel; const TypeName, Name: string; Depth: Integer): string;
var
  Ty: TCppType;
  I, J: Integer;
  M: TCppMember;
begin
  Result := '';
  if Depth > 12 then Exit;
  Ty := Model.FindType(TypeName);
  if Ty = nil then Exit;
  for I := 0 to Ty.Members.Count - 1 do
  begin
    M := TCppMember(Ty.Members[I]);
    if M.Name <> Name then Continue;
    if M.TypeName <> '' then
    begin
      Result := NormalizeTypeName(M.TypeName);
      Exit;
    end;
    { an inherited __property: its base's }
  end;
  for J := 0 to Ty.Bases.Count - 1 do
  begin
    Result := MemberType(Model, Ty.Bases[J], Name, Depth + 1);
    if Result <> '' then Exit;
  end;
end;

function TCppModel.TypeOfExprBefore(const Text: string; Pos: Integer): string;
{ Reads the expression back from Pos (the operator after it) and resolves it left to right:
  'b', 'this', 'GetForm()', '((TButton *)Sender)', then '->'/'.'/'::' hops. }
var
  I, Base, OpenPos: Integer;
  S, Op, CastT, Entry: string;
  Names, Ops: TStringList;
  K: Integer;
  Cur: string;

  function KindOf(const Entry: string): Char;
  begin
    Result := Entry[1];
  end;

  function BodyOf(const Entry: string): string;
  begin
    Result := Copy(Entry, 3, MaxInt);
  end;

begin
  Result := '';
  if Pos <= 1 then Exit;
  Names := TStringList.Create;    // leftmost first: 'v:name', 'c:type' (a cast), 'f:call'
  Ops := TStringList.Create;      // Ops[K]: the operator between Names[K] and Names[K+1]
  try
    I := Pos;
    Op := '';
    while I > 1 do
    begin
      while (I > 1) and (Text[I - 1] in [' ', #9, #10, #13]) do
        Dec(I);
      if (I > 1) and (Text[I - 1] = ')') then
      begin
        { a cast of something, or a call: '(Type *)x' / 'Foo()' }
        CastT := CastTypeInParens(Text, I - 1, OpenPos);
        if CastT <> '' then
        begin
          Entry := 'c:' + CastT;
          I := OpenPos;
        end
        else
        begin
          I := OpenPos;
          while (I > 1) and (Text[I - 1] in [' ', #9]) do
            Dec(I);
          Base := I;
          while (I > 1) and IsIdentChar(Text[I - 1]) do
            Dec(I);
          if I = Base then Break;
          Entry := 'f:' + Copy(Text, I, Base - I);
        end;
      end
      else
      begin
        Base := I;
        while (I > 1) and IsIdentChar(Text[I - 1]) do
          Dec(I);
        if I = Base then Break;
        Entry := 'v:' + Copy(Text, I, Base - I);
      end;
      Names.Insert(0, Entry);
      if Names.Count > 1 then
        Ops.Insert(0, Op);
      { the operator before this name }
      while (I > 1) and (Text[I - 1] in [' ', #9]) do
        Dec(I);
      if (I > 2) and (Text[I - 1] = '>') and (Text[I - 2] = '-') then
      begin
        Op := '->';
        Dec(I, 2);
      end
      else if (I > 2) and (Text[I - 1] = ':') and (Text[I - 2] = ':') then
      begin
        Op := '::';
        Dec(I, 2);
      end
      else if (I > 1) and (Text[I - 1] = '.') then
      begin
        Op := '.';
        Dec(I);
      end
      else
        Break;
    end;
    if Names.Count = 0 then Exit;
    K := 0;
    case KindOf(Names[0]) of
      'c': Cur := BodyOf(Names[0]);
      'f': Cur := TypeOfCall(Text, Pos, BodyOf(Names[0]))
    else
      Cur := TypeOfName(Text, Pos, BodyOf(Names[0]));
    end;
    if Cur = '' then Exit;
    for K := 1 to Names.Count - 1 do
    begin
      if Ops[K - 1] = '::' then
        Cur := Cur + '::' + BodyOf(Names[K])
      else
        Cur := MemberType(Self, Cur, BodyOf(Names[K]), 0);
      if Cur = '' then Exit;
    end;
    Result := Cur;
  finally
    Ops.Free;
    Names.Free;
  end;
end;

function TCppModel.MembersOf(const TypeName: string; List: TList): Boolean;
begin
  Result := MembersOfIn(TypeName, '', List);
end;

function TCppModel.MembersOfIn(const TypeName, Enclosing: string; List: TList): Boolean;
var
  Seen: TStringList;
  Info: ^TCppMemberInfo;
  Base, Encl: string;

  { 'Controls::TWinControl' -> 'TWinControl' }
  function Simple(const Name: string): string;
  var
    P: Integer;
  begin
    P := LastDelimiter('::', Name);
    if P > 0 then
      Result := Copy(Name, P + 2, MaxInt)
    else
      Result := Name;
  end;

  { Base is Cls or one of its ancestors }
  function AncestorOf(const Base, Cls: string; Depth: Integer): Boolean;
  var
    Ty: TCppType;
    I: Integer;
  begin
    Result := False;
    if (Cls = '') or (Depth > 16) then Exit;
    if SameText(Base, Cls) then
    begin
      Result := True;
      Exit;
    end;
    Ty := FindType(Cls);
    if Ty = nil then Exit;
    for I := 0 to Ty.Bases.Count - 1 do
      if AncestorOf(Base, Simple(Ty.Bases[I]), Depth + 1) then
      begin
        Result := True;
        Exit;
      end;
  end;

{ a signature as it is compared: '()' and '(void)' are the same, spaces do not count }
  function SigKey(const M: TCppMember): string;
  var
    P: string;
    I: Integer;
  begin
    P := M.Params;
    for I := 1 to Length(P) do
      if P[I] = ' ' then P[I] := #0;
    P := StringReplace(P, #0, '', [rfReplaceAll]);
    if (P = '()') or (P = '(void)') then
      P := '';
    Result := M.Name + P;
  end;

  procedure Add(const Ty: TCppType; const Level: Integer);
  var
    I: Integer;
    M: TCppMember;
    P: ^TCppMemberInfo;
  begin
    for I := 0 to Ty.Members.Count - 1 do
    begin
      M := TCppMember(Ty.Members[I]);
      { what a text in that class may use: C++'s rules, as far as they show in a list }
      case M.Access of
        caPublic, caPublished: ;
        caProtected:
          if not AncestorOf(Simple(Ty.QualName), Encl, 0) then Continue;
      else
        if not SameText(Simple(Ty.QualName), Encl) then Continue;
      end;
      if M.Kind = mkUnknown then Continue;
      if M.Name = '' then Continue;
      { an overload is a member of its own: one name, one parameter list each }
      if M.Kind in [mkMethod, mkConstructor, mkOperator] then
      begin
        if Seen.IndexOf(SigKey(M)) >= 0 then Continue;
        Seen.Add(SigKey(M));
      end
      else
      begin
        if Seen.IndexOf(M.Name) >= 0 then Continue;
        Seen.Add(M.Name);
      end;
      New(P);
      P.Name := M.Name;
      P.TypeName := M.TypeName;
      P.Params := M.Params;
      P.Kind := M.Kind;
      P.Access := M.Access;
      P.DeclaredIn := Ty.QualName;
      P.FileName := Ty.FileName;
      P.Line := M.Line;
      if M.Kind = mkField then
        P.Signature := M.TypeName + ' ' + M.Name
      else if M.Kind = mkProperty then
        P.Signature := M.TypeName + ' ' + M.Name
      else
        P.Signature := M.TypeName + ' ' + M.Name + M.Params;
      if P.Signature <> '' then
        P.Signature := Trim(P.Signature);
      List.Add(P);
    end;
  end;

  procedure Walk(const Name: string; const Level: Integer);
  var
    Ty: TCppType;
    I: Integer;
  begin
    if Level > 16 then Exit;
    Ty := FindType(Name);
    if Ty = nil then Exit;
    if Seen.IndexOf('@' + Ty.QualName) >= 0 then Exit;
    Seen.Add('@' + Ty.QualName);
    Add(Ty, Level);
    for I := 0 to Ty.Bases.Count - 1 do
      Walk(Ty.Bases[I], Level + 1);
  end;

begin
  List.Clear;
  Encl := Simple(Enclosing);
  Seen := TStringList.Create;
  try
    Walk(TypeName, 0);
    Result := List.Count > 0;
  finally
    Seen.Free;
  end;
end;

procedure TCppModel.TypesStartingWith(const Prefix: string; List: TList);
var
  I, Len: Integer;
  Ty: TCppType;
  Lower, Sought: string;

  procedure AddFrom(Types: TCppTypes);
  var
    K: Integer;
    T: TCppType;
  begin
    for K := 0 to Types.Count - 1 do
    begin
      T := Types[K];
      if T.IsForward or (T.Name = '') then Continue;
      if Len > 0 then
      begin
        Lower := LowerCase(Copy(T.Name, 1, Len));
        if Lower <> Sought then Continue;
      end;
      List.Add(T);
    end;
  end;

begin
  List.Clear;
  Len := Length(Prefix);
  Sought := LowerCase(Prefix);
  AddFrom(FFile);
  AddFrom(FGlobal);
end;

end.



