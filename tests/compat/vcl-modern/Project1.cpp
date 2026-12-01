// Project1.cpp
//
// The program of the VCL runtime test (tests/compat/vcl-modern): a normal
// C++Builder VCL application, built against the rebuilt headers and linked
// against the rebuilt packages (no static VCL), with the checks in Unit1.

#include <vcl.h>
#pragma hdrstop

USEFORM("Unit1.cpp", Form1);

WINAPI WinMain(HINSTANCE, HINSTANCE, LPSTR, int)
{
  try
  {
    Application->Initialize();
    Application->CreateForm(__classid(TForm1), &Form1);
    Application->Run();
  }
  catch (Exception &exception)
  {
    Application->ShowException(&exception);
  }
  return 0;
}