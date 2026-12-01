// ModernApiTest.cpp
//
// Links against the rebuilt rtl.lib (no runtime packages) and calls units the
// modernisation adds: Utf8Mode and ShellScaling. Neither is in any Borland
// binary, so every line here runs new code; running it also proves the
// regenerated headers (utf8mode.hpp, shellscaling.hpp) and the rebuilt rtl.lib
// agree.
//
// (UxTheme.hpp, DwmApi.hpp and Windowsex.hpp are not included yet: their
// declarations name Windows SDK types newer than the ones C++Builder 6 ships,
// so their generated headers do not compile as they stand. See PLAN.md 10.8.)
//
// Build: tests/compat/modern-api/Run-ModernApi.ps1

#include <stdio.h>
#include <windows.h>
#include <system.hpp>
#include <shellscaling.hpp>
#include <utf8mode.hpp>

static int failures = 0;

static void Check(const char *what, bool ok)
{
  printf("  %-46s %s\n", what, ok ? "ok" : "FAIL");
  if (!ok) failures++;
}

int main()
{
  printf("RAD6 Studio: modernised RTL, static link\n\n");

  // ShellScaling: the per-monitor DPI entry points, bound at run time
  unsigned dpi = GetDpiForSystem();
  printf("GetDpiForSystem: %u\n", dpi);
  Check("GetDpiForSystem is at least 96", dpi >= 96);
  Check("GetSystemMetricsForDpi(SM_CXDRAG, dpi) > 0",
        GetSystemMetricsForDpi(SM_CXDRAG, dpi) > 0);

  unsigned context = GetThreadDpiAwarenessContext();
  printf("GetThreadDpiAwarenessContext: 0x%08X\n", context);
  Check("GetThreadDpiAwarenessContext returns a context", context != 0);

  // Utf8Mode: UTF-8 helpers
  char good[] = { char(0xF0), char(0x9F), char(0x98), char(0x80), 0 };  // U+1F600
  char bad[] = { char(0xF0), char(0x9F), char(0x98), 0 };               // truncated
  Check("IsValidUtf8 accepts U+1F600", IsValidUtf8(good, 4));
  Check("IsValidUtf8 rejects a truncated sequence", !IsValidUtf8(bad, 3));
  Check("IsValidUtf8(AnsiString) overload", IsValidUtf8(AnsiString(good)));
  Check("Utf8SequenceLength(0xF0) == 4", Utf8SequenceLength(char(0xF0)) == 4);
  Check("Utf8SequenceLength(0xC3) == 2", Utf8SequenceLength(char(0xC3)) == 2);
  Check("Utf8OffsetToUtf16 counts the 4-byte char as 2", Utf8OffsetToUtf16(AnsiString(good), 4) == 2);

  printf("IsUtf8Mode: %d\n", IsUtf8Mode());
  printf("\n%s\n", failures == 0 ? "PASS" : "FAILURES");
  return failures;
}