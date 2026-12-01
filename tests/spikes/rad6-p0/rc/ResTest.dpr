program ResTest;

{$APPTYPE CONSOLE}
{$R 'res.res'}

uses
  Windows, SysUtils;

var
  Buf: array[0..255] of WideChar;
  H: THandle;
  N: DWORD;
  Len: Integer;

begin
  Len := LoadStringW(HInstance, 1, @Buf[0], Length(Buf));
  H := CreateFile('res.bin', GENERIC_WRITE, 0, nil, CREATE_ALWAYS, 0, 0);
  if H <> INVALID_HANDLE_VALUE then
  begin
    if Len > 0 then
      WriteFile(H, Buf[0], Len * SizeOf(WideChar), N, nil);
    CloseHandle(H);
  end;
end.
