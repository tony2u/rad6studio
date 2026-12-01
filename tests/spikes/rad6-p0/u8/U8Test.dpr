program U8Test;

{$APPTYPE CONSOLE}

uses
  Windows, SysUtils, U8Unit;

var
  H: THandle;
  N: DWORD;
  S: WideString;

begin
  S := W;
  H := CreateFile('wide.bin', GENERIC_WRITE, 0, nil, CREATE_ALWAYS, 0, 0);
  if H <> INVALID_HANDLE_VALUE then
  begin
    WriteFile(H, S[1], Length(S) * SizeOf(WideChar), N, nil);
    CloseHandle(H);
  end;
end.
