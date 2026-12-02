# RAD6 Studio release notes

RAD6 Studio is the C++Builder 6 port of [D6 Studio](https://github.com/iznoguuud/d6studio). This
file lists the port's own changes. The shared IDE's features and changes are in
[RELEASE-NOTES.md](RELEASE-NOTES.md) and [source/FEATURES.md](source/FEATURES.md).

The newest version comes first. The version is the one *Help | About* shows and the setup's file
name carries.

## [1.1.0.2] - 2026-12-02

The first public RAD6 Studio build, built with C++Builder 6's `dcc32` against the modernized
RTL/VCL.

### Added

- **C++Builder 6 projects**: open `.bpr` projects, the Project Manager, Add/Remove source files,
  resource scripts, *Project | Compile* and *Project | Build* through `bpr2mak` and `make`, Run, and
  the compiler progress dialog with the C++ compiler's messages.
- **C++ forms**: *File | New | C++ Application*, *Form* and *Unit*; the form designer, palette and
  Object Inspector work with C++ forms; event handlers are written to the `.h`/`.cpp` files.
- **C++ debugging**: breakpoints, stepping, Local Variables, Call Stack, Program Reset and TD32
  debug information.
- **Setup**: `RAD6Studio-1.1.0.2-setup.exe` installs the IDE into C++Builder 6's `Bin`, creates a
  desktop shortcut, applies the modernized RTL/VCL patch to the installed C++Builder 6, keeps a
  backup and restores it at uninstall.

### Changed

- The product is **RAD6 Studio**, with the red RAD logo, a new start-up screen and the RAD6
  workspace background.
- The About box says **RAD Studio for Delphi 6 and C++Builder 6** and links to this repository.
- File | New now names **Delphi Application** and **C++ Application**; the import dialog names
  C++Builder 6 settings.

### Fixed

- New C++ applications use RAD6 Studio's icon: the form's design-time icon and the generated
  `Project1.res`/`.exe` carry the red RAD icon.
- New C++ forms no longer contain the template `Label1`.
- *Show Compiler Progress* now shows the compiler dialog for C++Builder builds too, and counts
  bcc32's `Error E...`/`Warning W...` messages.
- The desktop shortcut is removed by uninstall; upgrades no longer reuse an old installation
  folder when C++Builder 6 is elsewhere.

### Known limitations

- C++Builder 6 is 32-bit only: no 64-bit target, and no C++11 or later (bcc32 5.6).
- C++ debugging reads C++Builder's TD32 information; it is not a replacement for a modern
  debugger.
- The optional D6 Studio AI assistant, Git expert and Windows 11 components are in the shared
  sources but are not installed by this setup.
