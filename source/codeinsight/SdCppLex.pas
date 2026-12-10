unit SdCppLex;
{ M0 prototype (not for trunk): a C/C++ token scanner, enough for the declarations
  the VCL headers contain. Comments are skipped, preprocessor lines are reported as
  one token so the parser can skip them. }

interface

type
  TCppTokKind = (tkEOF, tkIdent, tkNumber, tkString, tkChar, tkPunct, tkDirective);

  TCppToken = record
    Kind: TCppTokKind;
    Start: Integer;     // 1-based offset in the text
    Len: Integer;
    S: string;          // the text of the token (identifiers, numbers, punctuation)
  end;

  TCppLexer = class
  private
    FText: string;
    FPos: Integer;
    function AtLineStart(Pos: Integer): Boolean;
  public
    constructor Create(const AText: string);
    function Next(out Tok: TCppToken): Boolean;
    property Text: string read FText;
  end;

function IsIdentStart(C: Char): Boolean;
function IsIdentChar(C: Char): Boolean;

implementation

function IsIdentStart(C: Char): Boolean;
begin
  Result := (C in ['A'..'Z', 'a'..'z', '_', '$']) or (Ord(C) > 127);
end;

function IsIdentChar(C: Char): Boolean;
begin
  Result := (C in ['A'..'Z', 'a'..'z', '0'..'9', '_', '$']) or (Ord(C) > 127);
end;

constructor TCppLexer.Create(const AText: string);
begin
  inherited Create;
  FText := AText;
  FPos := 1;
end;

function TCppLexer.AtLineStart(Pos: Integer): Boolean;
var
  I: Integer;
begin
  I := Pos - 1;
  while (I >= 1) and (FText[I] in [' ', #9, #13]) do
    Dec(I);
  Result := (I < 1) or (FText[I] = #10);
end;

function TCppLexer.Next(out Tok: TCppToken): Boolean;
var
  N, Start: Integer;
  C, Quote: Char;

  function Ch(Offset: Integer): Char;
  begin
    if FPos + Offset <= N then
      Result := FText[FPos + Offset]
    else
      Result := #0;
  end;

const
  Puncts: array[0..17] of string = (
    '...', '<<=', '>>=',
    '::', '->', '&&', '||', '==', '!=', '<=', '>=', '++', '--', '<<', '>>',
    '+=', '-=', '*=');
var
  I: Integer;
begin
  N := Length(FText);
  Tok.Kind := tkEOF;
  Tok.Start := FPos;
  Tok.Len := 0;
  Tok.S := '';
  Result := False;
  { skip white space and comments }
  while FPos <= N do
  begin
    C := FText[FPos];
    if C in [' ', #9, #10, #13] then
    begin
      Inc(FPos);
      Continue;
    end;
    if (C = '/') and (Ch(1) = '/') then
    begin
      while (FPos <= N) and not (FText[FPos] in [#10, #13]) do
        Inc(FPos);
      Continue;
    end;
    if (C = '/') and (Ch(1) = '*') then
    begin
      Inc(FPos, 2);
      while (FPos < N) and not ((FText[FPos] = '*') and (FText[FPos + 1] = '/')) do
        Inc(FPos);
      Inc(FPos, 2);
      Continue;
    end;
    Break;
  end;
  if FPos > N then
  begin
    Tok.Kind := tkEOF;
    Tok.Start := N + 1;
    Exit;
  end;

  C := FText[FPos];
  Start := FPos;

  { a preprocessor line: cpp32 keeps #pragma }
  if (C = '#') and AtLineStart(FPos) then
  begin
    while (FPos <= N) and not (FText[FPos] in [#10, #13]) do
      Inc(FPos);
    Tok.Kind := tkDirective;
    Tok.Start := Start;
    Tok.Len := FPos - Start;
    Tok.S := Copy(FText, Start, Tok.Len);
    Result := True;
    Exit;
  end;

  if IsIdentStart(C) then
  begin
    while (FPos <= N) and IsIdentChar(FText[FPos]) do
      Inc(FPos);
    { L"..." and L'...' are one literal, not an identifier and a string }
    if (FPos - Start = 1) and (UpCase(FText[Start]) = 'L') and (FPos <= N) and
       (FText[FPos] in ['"', '''']) then
    begin
      Inc(FPos);
      Quote := FText[FPos];
      Inc(FPos);
      while (FPos <= N) and (FText[FPos] <> Quote) do
      begin
        if FText[FPos] = '\' then
          Inc(FPos);
        Inc(FPos);
      end;
      Inc(FPos);
      Tok.Kind := tkString;
      Tok.Start := Start;
      Tok.Len := FPos - Start;
      Tok.S := Quote;
      Result := True;
      Exit;
    end;
    Tok.Kind := tkIdent;
    Tok.Start := Start;
    Tok.Len := FPos - Start;
    Tok.S := Copy(FText, Start, Tok.Len);
    Result := True;
    Exit;
  end;

  if C = '"' then
  begin
    Inc(FPos);
    while (FPos <= N) and (FText[FPos] <> '"') do
    begin
      if FText[FPos] = '\' then
        Inc(FPos);
      Inc(FPos);
    end;
    Inc(FPos);
    Tok.Kind := tkString;
    Tok.Start := Start;
    Tok.Len := FPos - Start;
    Tok.S := '"';
    Result := True;
    Exit;
  end;

  if C = '''' then
  begin
    Inc(FPos);
    while (FPos <= N) and (FText[FPos] <> '''') do
    begin
      if FText[FPos] = '\' then
        Inc(FPos);
      Inc(FPos);
    end;
    Inc(FPos);
    Tok.Kind := tkChar;
    Tok.Start := Start;
    Tok.Len := FPos - Start;
    Tok.S := '''';
    Result := True;
    Exit;
  end;

  if (C in ['0'..'9']) or ((C = '.') and (Ch(1) in ['0'..'9'])) then
  begin
    while (FPos <= N) and (FText[FPos] in ['0'..'9', 'A'..'Z', 'a'..'z', '_', '.']) do
      Inc(FPos);
    { exponent sign }
    if (FPos <= N) and (FText[FPos] in ['+', '-']) and (FPos > Start) and
       (FText[FPos - 1] in ['e', 'E', 'p', 'P']) then
    begin
      Inc(FPos);
      while (FPos <= N) and (FText[FPos] in ['0'..'9']) do
        Inc(FPos);
    end;
    Tok.Kind := tkNumber;
    Tok.Start := Start;
    Tok.Len := FPos - Start;
    Tok.S := Copy(FText, Start, Tok.Len);
    Result := True;
    Exit;
  end;

  { punctuation, longest match first }
  for I := Low(Puncts) to High(Puncts) do
    if Copy(FText, FPos, Length(Puncts[I])) = Puncts[I] then
    begin
      Tok.Kind := tkPunct;
      Tok.Start := FPos;
      Tok.Len := Length(Puncts[I]);
      Tok.S := Puncts[I];
      Inc(FPos, Tok.Len);
      Result := True;
      Exit;
    end;

  Tok.Kind := tkPunct;
  Tok.Start := FPos;
  Tok.Len := 1;
  Tok.S := C;
  Inc(FPos);
  Result := True;
end;

end.