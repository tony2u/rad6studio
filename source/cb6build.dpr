{**********************************************************}
{                                                          }
{     RAD Studio                                            }
{                                                          }
{     Copyright (c) 2026 iznoguuud                         }
{     Licensed under the MIT License: see LICENSE.txt      }
{                                                          }
{**********************************************************}

program cb6build;

{ RAD Studio's command-line build: Delphi 6 projects and project groups built as RAD Studio builds them, their DUnit
  tests run, the results for a build server (SdCiBuild). It links RAD Studio's resources: the version, the manifest
  (UTF-8 as the program's code page, as RAD Studio's), the units a compile links into a program. }

{$APPTYPE CONSOLE}

uses
  SdCiBuild in 'cb6build\SdCiBuild.pas',
  SdCppBuild in 'cb6build\SdCppBuild.pas',
  SdCiTests in 'cb6build\SdCiTests.pas',
  SdCiReport in 'cb6build\SdCiReport.pas';

{$R RAD6Studio.res}
{$R D6StudioRes.res}

begin
  ExitCode := RunCommandLine;
end.