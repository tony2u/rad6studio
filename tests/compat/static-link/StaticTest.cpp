// StaticTest.cpp
//
// Links against the rebuilt rtl.lib (no runtime packages) - the statically
// linked half of the modernisation. Uses classes.hpp/sysutils.hpp from the
// rebuilt headers, so it also proves the regenerated C++ headers and the
// objects agree.
//
// What it checks:
//   - UTF8Encode writes a surrogate pair as one 4-byte sequence (F0 9F 98 80
//     for U+1F600), which the modernised System does and Borland's does not;
//   - TStringList/AnsiString work, i.e. the rtl.lib objects it linked are the
//     rebuilt ones and hold together with the C++ RTL.
//
// Build (tests/compat/static-link/Run-StaticLink.ps1 does this):
//   bcc32 -I<hpp> -I<BCB Include\vcl> -L<lib> -L<BCB Lib\Release> StaticTest.cpp rtl.lib

#include <stdio.h>
#include <sysutils.hpp>
#include <classes.hpp>

int main()
{
  int failures = 0;

  // U+1F600 in UTF-16 is the surrogate pair D83D DE00
  WideString ws(L"\uD83D\uDE00");
  AnsiString utf8 = UTF8Encode(ws);   // System::UTF8Encode, from system.hpp
  printf("UTF8Encode: %d bytes:", utf8.Length());
  for (int i = 1; i <= utf8.Length(); i++)
    printf(" %02X", (unsigned char)utf8[i]);
  printf("\n");
  if (utf8.Length() != 4 ||
      (unsigned char)utf8[1] != 0xF0 || (unsigned char)utf8[2] != 0x9F ||
      (unsigned char)utf8[3] != 0x98 || (unsigned char)utf8[4] != 0x80)
  {
    printf("FAIL: UTF8Encode did not write one 4-byte sequence\n");
    failures++;
  }

  TStringList *list = new TStringList;
  try
  {
    list->Add("alpha");
    list->Add("beta");
    printf("TStringList: %d items, first=%s\n", list->Count, list->Strings[0].c_str());
    if (list->Count != 2 || list->Strings[0] != AnsiString("alpha"))
    {
      printf("FAIL: TStringList\n");
      failures++;
    }
  }
  __finally
  {
    delete list;
  }

  printf(failures == 0 ? "PASS\n" : "FAILURES: %d\n", failures);
  return failures;
}
