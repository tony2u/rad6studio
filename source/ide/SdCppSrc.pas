{**********************************************************}
{                                                          }
{     RAD6 Studio                                          }
{                                                          }
{     Copyright (c) 2026 iznoguuud                         }
{     Licensed under the MIT License: see LICENSE.txt      }
{                                                          }
{**********************************************************}

unit SdCppSrc;

{ RAD6 Studio - the C++ side of the form designer: a form unit's header and
  source are edited as text, the way the Pascal side (SdFormSrc) edits a unit.

  The header declares the form class with its components in __published and its
  event handlers; the source defines the handlers. The functions here change
  one of them and give the whole text back, so a caller writes the file (or the
  editor page) only when the text changed. }

interface

{ the form class a header declares: "class TForm1 : public TForm" -> TForm1 }
function CppClassOf(const Header: string): string;

{ "  TButton *Button1;" after __published (once) }
function CppAddField(const Header, TypeName, Name: string): string;
{ the line declaring *Name removed }
function CppRemoveField(const Header, Name: string): string;
{ "*OldName;" -> "*NewName;" }
function CppRenameField(const Header, OldName, NewName: string): string;

{ "Name(" in the text: a method of the header or the source }
function CppHasMethod(const Text, Name: string): Boolean;
{ "  void __fastcall Name(Params);" after __published (once) }
function CppAddDecl(const Header, Name, Params: string): string;
{ the implementation appended to the source (once): the class's method with an empty body }
function CppAddBody(const Source, ClassName, Name, Params: string): string;
{ Name( -> NewName( in every method (header and source) }
function CppRenameMethod(const Text, OldName, NewName: string): string;
{ OldClass -> NewClass (header and source) }
function CppRenameClass(const Text, OldClass, NewClass: string): string;

{ the 1-based line of "Class::Name(" in the source, 0 when it is not there }
function CppMethodLine(const Source, ClassName, Name: string): Integer;

{ the value of a .bpr macro: <NAME value="..."> }
function CppMacroValue(const Text, Name: string): string;
{ the .bpr text with the macro's value replaced (the macro is made when it is
  not there) }
function CppSetMacro(const Text, Name, Value: string): string;

implementation

uses
  Classes, SysUtils;

function EolOf(const Text: string): string;
begin
  if Pos(#13#10, Text) > 0 then Result := #13#10 else Result := #10;
end;

{ the position just after the line that holds P }
function AfterLine(const Text: string; P: Integer): Integer;
begin
  while (P <= Length(Text)) and (Text[P] <> #10) do Inc(P);
  if P > Length(Text) then Result := Length(Text) + 1 else Result := P + 1;
end;

function CppClassOf(const Header: string): string;
var
  P, Q: Integer;
begin
  Result := '';
  P := Pos('CLASS ', UpperCase(Header));
  if P = 0 then Exit;
  Inc(P, Length('class '));
  while (P <= Length(Header)) and (Header[P] = ' ') do Inc(P);
  Q := P;
  while (Q <= Length(Header)) and (Header[Q] in ['A'..'Z', 'a'..'z', '0'..'9', '_']) do Inc(Q);
  Result := Copy(Header, P, Q - P);
end;

function CppAddField(const Header, TypeName, Name: string): string;
var
  P: Integer;
  Line: string;
begin
  Result := Header;
  if (Name = '') or (Pos('*' + Name + ';', Header) > 0) then Exit;
  Line := '  ' + TypeName + ' *' + Name + ';' + EolOf(Header);
  P := Pos('__PUBLISHED:', UpperCase(Header));
  if P > 0 then
  begin
    P := AfterLine(Header, P);
    Result := Copy(Header, 1, P - 1) + Line + Copy(Header, P, MaxInt);
  end
  else
  begin
    { a header without __published: the field goes before the class's end }
    P := Pos(#10 + '};', Header);
    if P > 0 then
      Result := Copy(Header, 1, P) + Line + Copy(Header, P + 1, MaxInt);
  end;
end;

function CppRemoveField(const Header, Name: string): string;
var
  Lines: TStringList;
  I: Integer;
  Needle: string;
begin
  Needle := '*' + LowerCase(Name) + ';';
  Lines := TStringList.Create;
  try
    Lines.Text := Header;
    for I := Lines.Count - 1 downto 0 do
      if Pos(Needle, LowerCase(Lines[I])) > 0 then Lines.Delete(I);
    Result := Lines.Text;
  finally
    Lines.Free;
  end;
end;

function CppRenameField(const Header, OldName, NewName: string): string;
begin
  Result := StringReplace(Header, '*' + OldName + ';', '*' + NewName + ';', []);
end;

function CppHasMethod(const Text, Name: string): Boolean;
begin
  Result := Pos(Name + '(', Text) > 0;
end;

function CppAddDecl(const Header, Name, Params: string): string;
var
  P: Integer;
  Line: string;
begin
  Result := Header;
  if CppHasMethod(Header, Name) then Exit;
  Line := '  void __fastcall ' + Name + '(' + Params + ');' + EolOf(Header);
  P := Pos('__PUBLISHED:', UpperCase(Header));
  if P > 0 then
  begin
    P := AfterLine(Header, P);
    Result := Copy(Header, 1, P - 1) + Line + Copy(Header, P, MaxInt);
  end;
end;

function CppAddBody(const Source, ClassName, Name, Params: string): string;
var
  Eol: string;
begin
  Result := Source;
  if CppHasMethod(Source, ClassName + '::' + Name) then Exit;
  Eol := EolOf(Source);
  Result := Source + Eol +
    'void __fastcall ' + ClassName + '::' + Name + '(' + Params + ')' + Eol +
    '{' + Eol + '}' + Eol;
end;

function CppRenameMethod(const Text, OldName, NewName: string): string;
begin
  Result := StringReplace(Text, OldName + '(', NewName + '(', [rfReplaceAll]);
end;

function CppRenameClass(const Text, OldClass, NewClass: string): string;
begin
  Result := StringReplace(Text, OldClass, NewClass, [rfReplaceAll]);
end;

function CppMethodLine(const Source, ClassName, Name: string): Integer;
var
  P, I: Integer;
  Needle: string;
begin
  Result := 0;
  Needle := LowerCase(ClassName + '::' + Name + '(');
  P := Pos(Needle, LowerCase(Source));
  if P = 0 then Exit;
  Result := 1;
  for I := 1 to P - 1 do
    if Source[I] = #10 then Inc(Result);
end;

function CppMacroValue(const Text, Name: string): string;
var
  P, Q: Integer;
begin
  Result := '';
  P := Pos(UpperCase('<' + Name + ' value="'), UpperCase(Text));
  if P = 0 then Exit;
  Inc(P, Length(Name) + 9);
  Q := P;
  while (Q <= Length(Text)) and (Text[Q] <> '"') do Inc(Q);
  Result := Copy(Text, P, Q - P);
end;

function CppSetMacro(const Text, Name, Value: string): string;
var
  P, Q: Integer;
  Tag: string;
begin
  Result := Text;
  P := Pos(UpperCase('<' + Name + ' value="'), UpperCase(Text));
  if P = 0 then
  begin
    { a macro the file has not: after <MACROS> }
    P := Pos(UpperCase('<MACROS>'), UpperCase(Text));
    if P = 0 then Exit;
    Inc(P, Length('<MACROS>'));
    Tag := EolOf(Text) + '    <' + Name + ' value="' + Value + '"/>';
    Result := Copy(Text, 1, P - 1) + Tag + Copy(Text, P, MaxInt);
    Exit;
  end;
  Inc(P, Length(Name) + 9);
  Q := P;
  while (Q <= Length(Text)) and (Text[Q] <> '"') do Inc(Q);
  Result := Copy(Text, 1, P - 1) + Value + Copy(Text, Q, MaxInt);
end;

end.