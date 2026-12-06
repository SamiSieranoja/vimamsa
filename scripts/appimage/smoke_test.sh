#!/bin/bash
# Run an AppImage on a clean Ubuntu 24.04 (no GTK, no Ruby, no typelibs) in
# Docker, with only the libraries any desktop provides (the ones the bundle
# leaves to the host), and run a few test files with it.
#   scripts/appimage/smoke_test.sh build/appimage-gtk-new/Vimamsa-0.1.27-gtk4.22-x86_64.AppImage
# Without an argument: the newest AppImage in build/appimage-gtk-new.
# SMOKE_BASE=ubuntu:22.04 tests on 22.04 instead (the oldest the default gtk-new
# AppImage runs on, glibc >= 2.35; doc/done/appimage.md).
set -euo pipefail
REPO="$(git -C "$(dirname "$0")" rev-parse --show-toplevel)"
if [ $# -ge 1 ]; then
  APPIMAGE="$1"
else
  APPIMAGE="$(ls -t "$REPO"/build/appimage-gtk-new/*.AppImage 2>/dev/null | head -1 || true)"
  if [ -z "$APPIMAGE" ]; then
    echo "usage: $0 FILE.AppImage   (none built in build/appimage-gtk-new: scripts/appimage/build.sh)" >&2
    exit 2
  fi
  echo ">> $APPIMAGE"
fi
[ -f "$APPIMAGE" ] || { echo "$0: no such file: $APPIMAGE" >&2; exit 2; }
APPIMAGE="$(realpath "$APPIMAGE")"
TESTS="${SMOKE_TESTS:-tests/test_basic_editing.rb tests/test_bundling.rb}"
BASE="${SMOKE_BASE:-ubuntu:24.04}"
# 24.04 renamed the ALSA library package (64-bit time_t)
ALSA=libasound2t64
[ "$BASE" = ubuntu:22.04 ] && ALSA=libasound2

docker run --rm -v "$APPIMAGE:/app/Vimamsa.AppImage:ro" -v "$REPO/tests:/src/tests:ro" \
  -v "$REPO/exe:/src/exe:ro" -v "$REPO/lib:/src/lib:ro" -e TESTS="$TESTS" -e ALSA="$ALSA" "$BASE" bash -c '
set -e
apt-get update -qq >/dev/null
DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --no-install-recommends \
  xvfb xauth fonts-dejavu-core libfontconfig1 libfreetype6 libharfbuzz0b libgl1 libegl1 \
  libgles2 libx11-6 libx11-xcb1 libxcb1 libwayland-client0 libwayland-cursor0 \
  libwayland-egl1 $ALSA libpulse0 >/dev/null
if ls /usr/lib/x86_64-linux-gnu/libgtk-4* >/dev/null 2>&1 || command -v ruby >/dev/null; then
  echo "!! test box is not clean (GTK or Ruby installed)"; exit 1
fi
cd /tmp && cp /app/Vimamsa.AppImage . && ./Vimamsa.AppImage --appimage-extract >/dev/null
files=$(for t in $TESTS; do echo /src/$t; done)
timeout 600 xvfb-run -a ./squashfs-root/AppRun --user-dir /tmp/ud --test $files > run.log 2>&1 || true
grep -E "^  (FAIL|ERROR|SKIP)|Results" run.log || { tail -30 run.log; exit 1; }
grep -qE "Results: [0-9]+ passed, 0 failed" run.log
'
