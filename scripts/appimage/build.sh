#!/bin/bash
# Build the Vimamsa AppImage in a container (needs Docker).
#   scripts/appimage/build.sh            # builds HEAD
#   VMA_REF=v0.1.26 scripts/appimage/build.sh
#   VMA_REF=WORKTREE scripts/appimage/build.sh   # include uncommitted changes
#   RUBY_VERSION=3.4.9 scripts/appimage/build.sh # pin Ruby (default: newest 3.x, or
#                                                # a prefix like 3.4; resolve_ruby.sh)
# Default (the released one): Ubuntu 22.04 with GTK 4.22 built from source
# (Dockerfile.gtk-new; the bundle needs glibc >= 2.35; the GTK stack stage takes
# 30-60 min the first time, then Docker caches it). Output:
# build/appimage-gtk-new/Vimamsa-<version>-gtk4.22-x86_64.AppImage, the Ruby build
# and appimagetool cached in build/appimage-gtk-new/cache. --gtk-new is accepted
# and means the same.
#
# --gtk-system (or VMA_APPIMAGE_VARIANT=system): Ubuntu 24.04 with its own GTK
# 4.14 (Dockerfile; needs glibc >= 2.39). Output and cache in build/appimage/ (a
# Ruby cached there needs glibc 2.39, so the two can't share a cache).
#
# VMA_DOCKER_CACHE=gha: build the image with buildx and keep its layers in the
# GitHub Actions cache (the workflow sets it up). See doc/done/appimage.md.
set -euo pipefail
VARIANT="${VMA_APPIMAGE_VARIANT:-gtk-new}"
for a in "$@"; do
  case "$a" in
    --gtk-new) VARIANT=gtk-new ;;
    --gtk-system) VARIANT=system ;;
    *) echo "unknown option: $a" >&2; exit 2 ;;
  esac
done
REPO="$(git -C "$(dirname "$0")" rev-parse --show-toplevel)"
if [ "$VARIANT" = gtk-new ]; then
  OUT="$REPO/build/appimage-gtk-new"
  IMAGE=vimamsa-appimage-build-gtk-new
  DOCKERFILE="$REPO/scripts/appimage/Dockerfile.gtk-new"
elif [ "$VARIANT" = system ]; then
  OUT="$REPO/build/appimage"
  IMAGE=vimamsa-appimage-build
  DOCKERFILE="$REPO/scripts/appimage/Dockerfile"
else
  echo "unknown VMA_APPIMAGE_VARIANT: $VARIANT (gtk-new or system)" >&2; exit 2
fi
mkdir -p "$OUT"
if [ "${VMA_DOCKER_CACHE:-}" = gha ]; then
  docker buildx build --load -t "$IMAGE" -f "$DOCKERFILE" \
    --cache-from "type=gha,scope=$IMAGE" --cache-to "type=gha,mode=max,scope=$IMAGE" \
    "$REPO/scripts/appimage"
else
  docker build -q -t "$IMAGE" -f "$DOCKERFILE" "$REPO/scripts/appimage" >/dev/null
fi
docker run --rm \
  -v "$REPO:/src:ro" -v "$OUT:/build" \
  -e VMA_REF="${VMA_REF:-HEAD}" -e RUBY_VERSION="${RUBY_VERSION:-3}" \
  "$IMAGE" bash /src/scripts/appimage/build_in_container.sh
# Files written in the container belong to root
docker run --rm -v "$OUT:/build" "$IMAGE" chown -R "$(id -u):$(id -g)" /build
