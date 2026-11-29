# Vimamsa as an AppImage

Done 2026-11-19 (`24a1a88` code changes, `bc43676` the build, `1192898` CI and
release), plus the optional GTK 4.22 build on Ubuntu 22.04 (2026-11-24,
`6e1015b`..`b9c0999`). Code: `scripts/appimage/`, `.github/workflows/appimage.yml`,
`lib/vimamsa/appimage_env.rb`. Tests: `tests/test_bundling.rb`,
`scripts/appimage/smoke_test.sh`.

Open: running on non-Ubuntu distros (terminal command, install commands per distro)
and the follow-ups below are in TODO.md, "AppImage on non-Ubuntu distros".

## What users get

One file, `Vimamsa-x86_64.AppImage`: download, `chmod +x`, run. No Ruby, gems, `-dev`
packages or compiling. On the first start the editor installs its launcher and icon
into `~/.local/share` (`desktop_install.rb`), pointing at the AppImage, and updates it
if the file moves. The static type-2 runtime needs no `libfuse2`. README links to
`releases/latest/download/Vimamsa-x86_64.AppImage`.

Bundled: Ruby and all gems (`ruby-lsp` and `rufo` too, so Ruby LSP and auto-format
work out of the box), GTK 4, GtkSourceView 5, VTE, GStreamer base and good plugins,
the typelibs and data files. From the host: glibc, the GPU driver (Mesa / NVIDIA),
fonts and fontconfig, the sound server. Not bundled, as before: ack, clang-format,
clangd, git, the terminal program, ollama, piper, the dictation worker.

### Which distros it runs on

The default build is made on Ubuntu 24.04, so it needs **glibc ≥ 2.39**:

| Distro | Runs? |
|---|---|
| Ubuntu 24.04+, Mint 22+, Pop!_OS 24.04, elementary OS 8, KDE neon | ✅ |
| Fedora 40+ (also Silverblue / Kinoite), Debian 13, openSUSE Leap 16, RHEL / Alma / Rocky 10 | ✅ |
| Arch, Manjaro, EndeavourOS, openSUSE Tumbleweed, Gentoo, Void (glibc) | ✅ |
| Ubuntu 22.04, Debian 12, Leap 15.6, RHEL 9 | ❌ (the gtk-new build below, or `gem install`) |
| NixOS | needs `appimage-run` |
| musl distros (Alpine, Void-musl) | ❌ |

On a too-old glibc it stops at once with `version 'GLIBC_2.39' not found`.

## How the build works

`scripts/appimage/build.sh` (host, Docker) runs `build_in_container.sh` in the
Ubuntu 24.04 image from `scripts/appimage/Dockerfile`. Output:
`build/appimage/Vimamsa-<version>-x86_64.AppImage`, about 92 MB (249 MB unpacked). It
builds the committed `HEAD` (`VMA_REF` picks another ref, `VMA_REF=WORKTREE` includes
uncommitted changes). Ruby and appimagetool are cached in `build/appimage/cache`, so a
rebuild takes about 3 minutes.

- **Ruby:** the newest 3.x release by default (`RUBY_VERSION` pins one,
  `resolve_ruby.sh`, checked against the ruby-lang.org SHA-256 index), built with
  `--enable-load-relative`. The gems are installed with it.
- **Libraries, without linuxdeploy:** the list starts from `ruby`, every gem and
  stdlib `.so`, the GStreamer plugins, the gdk-pixbuf loaders, the dconf GIO module
  and the `.so` named in each typelib (Ruby-GNOME loads most libraries through
  GObject Introspection, which `ldd` can't see). The script follows `ldd` from
  there and copies everything except an excludelist (glibc, libstdc++, GL / DRM /
  Vulkan, X11 / xcb / Wayland client, fontconfig, freetype, harfbuzz, sound servers,
  zlib, expat). `patchelf` gives every bundled ELF file an `$ORIGIN` RUNPATH, so
  AppRun sets no `LD_LIBRARY_PATH`. The build fails if a bundled file has an
  unresolved library.
- **Data:** all typelibs of the build host, `share/gtksourceview-5`, the compiled
  GSettings schemas, the icons and the MIME database (without it gdk-pixbuf can't
  detect PNG files on a host without shared-mime-info).
- **`ruby-lsp` / `rufo`** are reached through wrappers in `usr/lib/vimamsa/bin` on
  `PATH`, not by putting the bundled `ruby` first on `PATH`.

### Programs the editor starts get the user's environment

AppRun lists every variable it changes in `VMA_APPIMAGE_ENV` and keeps the old values
in `VMA_HOST_<name>`. At the end of `Editor#start`, `restore_host_env` puts them back,
so a terminal, git or a shell command doesn't see the bundle's paths. Before that it
initializes what reads its variables lazily: the gdk-pixbuf loaders, the GSettings
schema source, the GIO modules (and the MIME database), and GStreamer (initialized
even with audio off, so a module enabled later finds the plugins). A second editor
started from the AppImage (restart, tests) goes through AppRun
(`vma_editor_command`).

### Code changes for running from a bundle

- `exe/vimamsa` and `exe/run_tests.rb` load `lib/` and `ext/` next to the script, not
  from the current directory.
- The desktop launcher runs `$APPIMAGE` when it's set (quoted as the Desktop Entry
  spec wants).
- The gemspec says `required_ruby_version >= 3.2`.
- Nothing writes into the app directory, which is read-only in an AppImage.

### CI and release

`.github/workflows/appimage.yml`: on a `vX.Y.Z` tag (matching `version.rb`) it
builds, runs `smoke_test.sh` in a clean `ubuntu:24.04` container (no GTK or Ruby, only
what a desktop has), signs a build provenance attestation and attaches
`Vimamsa-x86_64.AppImage` and its `.sha256` to the release. Run by hand it only builds
and tests. appimagetool and the type-2 runtime are pinned by SHA-256.

## Optional build: GTK 4.22 on Ubuntu 22.04

`scripts/appimage/build.sh --gtk-new` (or `VMA_APPIMAGE_VARIANT=gtk-new`) builds a
second AppImage, `build/appimage-gtk-new/Vimamsa-<version>-gtk4.22-x86_64.AppImage`
(about 103 MB). It needs only **glibc ≥ 2.35** (Ubuntu 22.04+, Debian 12+, Fedora
36+). The default build is unchanged, and CI builds only the default one.

- **Base Ubuntu 22.04**, with the GTK stack built from source into `/opt/gtk`
  (`Dockerfile.gtk-new`, `build_gtk_stack.sh`, its own cached Docker stage, 30–60 min
  the first time): wayland 1.26, wayland-protocols 1.50, glib 2.84.4,
  gobject-introspection 1.86, fontconfig 2.17.1, harfbuzz 12.3.2, cairo 1.18.6, pango
  1.56.4, **GTK 4.22.5**, GtkSourceView 5.18.0, VTE 0.80.5. The rest (gdk-pixbuf,
  graphene, librsvg, GStreamer 1.20, …) stays from 22.04.
- **GTK 4.22, not 4.24:** 4.24 needs glib 2.89+. The build was first made with GTK
  4.24.2 and passed, then moved to 4.22 with the glib and pango of its time, a stack
  in use longer.
- **VTE 0.80, not 0.84:** 0.82+ needs C++23 features that 22.04's g++ 12 doesn't
  have; a newer g++ would mean bundling a newer `libstdc++`.
- **No GStreamer backend in GTK and no Vulkan** (`glslc` is missing on 22.04). Audio
  playback (`Gtk::MediaFile`) says it isn't available in this build; dictation uses
  GStreamer directly and works.
- `build_in_container.sh` takes its stack-specific steps only when `VMA_GTK_PREFIX`
  is set: typelibs and data from `/opt/gtk` first; wayland, harfbuzz and fontconfig
  taken off the excludelist (a 22.04 host's copies are too old). AppRun puts those in
  a `compat/` directory and uses each one only when it's newer than the host's, so
  newer hosts keep their own (for Mesa).
- `smoke_test.sh` with `SMOKE_BASE=ubuntu:22.04` tests it on 22.04.

Found and fixed while building it:
- GTK newer than 4.14 crashed at exit, when Ruby's GC finalizers disposed text views
  after GTK had shut down. `exe/vimamsa` leaves with `exit!` after the other
  `at_exit` handlers there.
- Closed buffers' views could crash GTK 4.24 when GC freed a removed gesture before
  its view (`6e1015b`: removed controllers are kept in `$removed_controllers`).

## Decisions

- **AppImage first:** no sandbox, so the external programs the editor runs (ack, git,
  clang-format, a terminal, `bash -c`) work as they do without it. Flatpak would
  need a `flatpak-spawn --host` wrapper around every command; not planned now.
- **Default build on Ubuntu 24.04** (2026-11-19): it bundles the GTK (4.14) the
  editor is developed and tested with, and fractional scaling works. 22.04 users have
  the gtk-new build or `gem install`.

## Tests

- `tests/test_bundling.rb`: the code changes above, and that programs started by
  the editor get no variable pointing into the image (except `PATH`, `APPDIR`,
  `APPIMAGE`) while VTE, `playbin`, pixbuf loading and `ruby-lsp` still work.
- `smoke_test.sh` in a clean container (24.04, or 22.04 for gtk-new).
- The full suite on the AppImage in the VM (`run_tests_vm.rb --appimage`): 605
  passed, 0 failed for the gtk-new build.
