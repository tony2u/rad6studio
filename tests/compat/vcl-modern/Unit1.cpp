// Unit1.cpp
//
// The VCL runtime test: the form is the ordinary C++Builder form of
// tests/compat/vcl-modern (its .dfm/.res are the ones the IDE made, so the
// resource loading path is the real one), and the constructor runs the checks
// against the packages this program was linked with - the rebuilt vcl60.bpl /
// rtl60.bpl. Everything it touches comes from them: TForm/TButton, System's
// UTF-8 functions and the Themes unit that only the modernised VCL exports.

#include <vcl.h>
#pragma hdrstop

#include <stdio.h>
#include <themes.hpp>

#include "Unit1.h"
#pragma package(smart_init)
#pragma resource "*.dfm"

TForm1 *Form1;

static int failures = 0;

static void Check(FILE *f, const char *what, bool ok)
{
  fprintf(f, "  %-56s %s\n", what, ok ? "ok" : "FAIL");
  if (!ok) failures++;
}

__fastcall TForm1::TForm1(TComponent* Owner)
  : TForm(Owner)
{
  RunChecks();
}

void TForm1::RunChecks()
{
  FILE *f = fopen("results.txt", "w");
  if (!f) { Application->Terminate(); return; }

  fprintf(f, "RAD6 Studio: VCL application on the rebuilt packages\n\n");
  fprintf(f, "Screen->PixelsPerInch: %d\n", Screen->PixelsPerInch);

  // DPI scaling through TControl.ScaleBy (the modernised Controls.pas)
  Button1->Width = 100;
  Button1->Height = 40;
  Button1->ScaleBy(3, 2);
  Check(f, "TControl::ScaleBy(3, 2): 100x40 -> 150x60",
        Button1->Width == 150 && Button1->Height == 60);

  // System's UTF-8 functions: U+4E2D U+6587 is 6 bytes in UTF-8
  WideString ws(L"\u4E2D\u6587");
  AnsiString u8 = UTF8Encode(ws);
  Check(f, "UTF8Encode(U+4E2D U+6587) is 6 bytes", u8.Length() == 6);
  Check(f, "UTF8Decode(UTF8Encode(s)) == s", UTF8Decode(u8) == ws);

  // the Themes unit is new in the modernised VCL (vcl60.bpl exports it)
  TThemeServices *services = Themes::ThemeServices();
  Check(f, "Themes::ThemeServices() returns an object", services != NULL);
  if (services != NULL)
    fprintf(f, "  ThemesAvailable: %d, ThemesEnabled: %d\n",
            services->ThemesAvailable, services->ThemesEnabled);

  fprintf(f, "\n%s\n", failures == 0 ? "PASS" : "FAILURES");
  fclose(f);
  Application->Terminate();
}

void __fastcall TForm1::Button1Click(TObject *Sender)
{
  Button1->Caption = "Clicked";
}