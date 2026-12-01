program TD32Probe;

{$APPTYPE CONSOLE}

uses
  Windows, SysUtils, SdDbgTD32;

function SideFile(const FileName: string): string;
begin
  Result := ChangeFileExt(FileName, '.tds');
  if not FileExists(Result) then Result := '';
end;

var
  Info: TTD32Info;
  I, P: Integer;

begin
  if ParamCount < 1 then
  begin
    Writeln('usage: TD32Probe <exe>');
    Halt(2);
  end;

  TD32SideFile := SideFile;
  Info := TTD32Info.Create;
  try
    if not Info.LoadAny(ParamStr(1)) then
    begin
      Writeln('load failed');
      Halt(1);
    end;

    Writeln('file       : ', Info.FileName);
    Writeln('hasTD32    : ', Info.HasTD32);
    Writeln('isMap      : ', Info.IsMap);
    Writeln('imageBase  : ', IntToHex(Info.ImageBase, 8));
    Writeln('modules    : ', Info.ModuleCount);
    Writeln('procs      : ', Info.ProcCount);

    for I := 0 to Info.ModuleCount - 1 do
      Writeln(Format('  module[%d] %s  rva=%s size=%d',
        [I, Info.Modules[I].Name, IntToHex(Info.Modules[I].CodeRVA, 8),
         Info.Modules[I].CodeSize]));

    for I := 0 to 5 do
    begin
      case I of
        0: P := Info.FindProcByName('Button1Click');
        1: P := Info.FindProcByName('TForm1.Button1Click');
        2: P := Info.FindProcByName('TForm1::Button1Click');
        3: P := Info.FindProcByName('Unit1.TForm1.Button1Click');
        4: P := Info.FindProcByName('.\Unit1.cpp.TForm1.Button1Click');
        5: P := Info.FindProcByName('@TForm1@Button1Click$qqrp14System@TObject');
      end;
      if P >= 0 then
        Writeln(Format('candidate[%d]: proc[%d] rva=%s size=%d',
          [I, P, IntToHex(Info.Procs[P].Start, 8), Info.Procs[P].Size]));
    end;
  finally
    Info.Free;
  end;
end.
