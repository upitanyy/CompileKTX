#! /usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0

# Helper for .github/workflows/static-libs.yml. Runs on Linux, macOS and
# Windows (Git Bash).
#
#   package_static_libs.sh package   Install the static libktx build into a
#                                    staging directory, add libktx_read, the
#                                    licenses and a BUILD-INFO.txt, and make an
#                                    archive plus a SHA-256 file in $OUT_DIR.
#   package_static_libs.sh smoke     Build scripts/static-lib-smoke against the
#                                    staged package and, if $SMOKE_RUN is "true",
#                                    run it.
#
# Environment:
#   BUILD_DIR       CMake build tree                          (default: build)
#   OUT_DIR         Where staging dir and archive are made    (default: dist)
#   CONFIG          Release or Debug                          (default: Release)
#   LABEL           Platform label used in file names, e.g. linux-x86_64 (required)
#   ARCHIVE_FORMAT  tar.gz or zip                             (default: tar.gz)
#   LINK_NOTES      Text for the "Linking" section of BUILD-INFO.txt
#   GENERATOR, PLATFORM_ARGS   Used by "smoke" so the test is built with the same
#                              generator and toolchain as the library.
#   SMOKE_RUN       "true" to run the smoke executable        (default: false)
#   STRIP_TOOL      Tool that removes debug info from Release libraries. Needed for
#                   cross builds (the Android jobs set it to the NDK's llvm-strip).
#                   Default: strip -S on macOS, GNU strip --strip-debug elsewhere.

set -euo pipefail

mode=${1:-}
BUILD_DIR=${BUILD_DIR:-build}
OUT_DIR=${OUT_DIR:-dist}
CONFIG=${CONFIG:-Release}
ARCHIVE_FORMAT=${ARCHIVE_FORMAT:-tar.gz}
LINK_NOTES=${LINK_NOTES:-}
SMOKE_RUN=${SMOKE_RUN:-false}

# cd repo root so the script works from any current directory.
cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.."

# Absolute path that native Windows tools (cmake.exe) understand as well.
# `pwd -W` exists only in Git Bash.
abspath() {
  mkdir -p "$1"
  (cd "$1" && (pwd -W 2>/dev/null || pwd))
}

if [[ -z "${LABEL:-}" ]]; then
  echo "LABEL must be set" >&2
  exit 1
fi
if [[ ! -f "$BUILD_DIR/ktx.version" ]]; then
  echo "$BUILD_DIR/ktx.version not found. Was the project configured in $BUILD_DIR?" >&2
  exit 1
fi

version=$(cat "$BUILD_DIR/ktx.version")
name="KTX-Software-${version}-static-${LABEL}-${CONFIG}"
stage="$OUT_DIR/$name"

# Both naming schemes: Unix archives and MSVC import/static libraries.
if [[ "$ARCHIVE_FORMAT" == "zip" ]]; then
  ktx_lib=ktx.lib
  ktx_read_lib=ktx_read.lib
else
  ktx_lib=libktx.a
  ktx_read_lib=libktx_read.a
fi

# Remove debug info from the static libraries of a Release package. Some
# toolchains put it in Release builds as well (the Android NDK adds -g), which
# makes the archives about four times larger. Debug packages keep their symbols.
# Windows static libraries do not hold debug info (it goes to separate .pdb
# files), so there is nothing to strip for them.
strip_debug_info() {
  if [[ "$CONFIG" != "Release" || "$ARCHIVE_FORMAT" == "zip" ]]; then
    return 0
  fi

  local tool=() lib before after
  if [[ -n "${STRIP_TOOL:-}" ]]; then
    tool=("$STRIP_TOOL" --strip-debug)        # llvm-strip from the NDK
  elif [[ "$(uname -s)" == "Darwin" ]]; then
    tool=(strip -S)                           # also handles universal archives
  else
    tool=(strip --strip-debug)                # GNU binutils
  fi

  for lib in "$stage/lib/$ktx_lib" "$stage/lib/$ktx_read_lib"; do
    before=$(wc -c < "$lib" | tr -d ' ')
    "${tool[@]}" "$lib"
    after=$(wc -c < "$lib" | tr -d ' ')
    echo "Stripped debug info from $(basename "$lib"): $before -> $after bytes"
    if [[ ! -s "$lib" ]]; then
      echo "$lib is empty after stripping" >&2
      exit 1
    fi
  done
}

# The install rules only cover ktx.h, ktxvulkan.h and KHR/khr_df.h. Consumers
# also need the VkFormat enum (to fill ktxTextureCreateInfo::vkFormat without a
# Vulkan SDK) and the dfdutils API that libktx.a exports. dfd.h includes the
# enum header through a path that only exists in the source tree, so the copy
# shipped here includes it from its own directory instead.
install_extra_headers() {
  local inc="$stage/include"
  cp lib/src/vkformat_enum.h "$inc/vkformat_enum.h"
  python3 - external/dfdutils/dfd.h "$inc/dfd.h" <<'PY'
import re, sys
src = open(sys.argv[1], encoding="utf-8").read()
pattern = re.compile(
    r'#if !defined\(LIBKTX\)\s*\n#include <vulkan/vulkan_core.h>\s*\n#else\s*\n'
    r'#include "\.\./\.\./lib/src/vkformat_enum\.h"\s*\n#endif')
out, n = pattern.subn('#include "vkformat_enum.h"', src)
if n != 1:
    sys.exit("dfd.h: expected include block not found")
open(sys.argv[2], "w", encoding="utf-8", newline="\n").write(out)
PY
  local f
  for f in ktx.h ktxvulkan.h KHR/khr_df.h vkformat_enum.h dfd.h; do
    if [[ ! -s "$inc/$f" ]]; then
      echo "Public header $f missing from $inc" >&2
      exit 1
    fi
  done
}

package() {
  rm -rf "$stage"
  mkdir -p "$OUT_DIR"

  # Installs libktx, the public headers and the CMake package files.
  cmake --install "$BUILD_DIR" --config "$CONFIG" --prefix "$stage"

  # The install rules do not cover libktx_read when the full library is built,
  # so take it from the build tree. Only one configuration was built, so there
  # is exactly one match.
  local found
  found=$(find "$BUILD_DIR" -type f -name "$ktx_read_lib" | head -n 1)
  if [[ -z "$found" ]]; then
    echo "$ktx_read_lib not found under $BUILD_DIR" >&2
    exit 1
  fi
  mkdir -p "$stage/lib"
  cp "$found" "$stage/lib/"

  for f in "$ktx_lib" "$ktx_read_lib"; do
    if [[ ! -s "$stage/lib/$f" ]]; then
      echo "Expected $stage/lib/$f is missing or empty" >&2
      find "$stage" -type f
      exit 1
    fi
  done

  strip_debug_info

  install_extra_headers

  cp LICENSE.md NOTICE.md "$stage/"
  cp -R LICENSES "$stage/LICENSES"

  local commit="unknown" cmake_args="unknown"
  commit=$(git rev-parse HEAD 2>/dev/null || echo unknown)
  if [[ -f "$BUILD_DIR/configure-args.txt" ]]; then
    cmake_args=$(cat "$BUILD_DIR/configure-args.txt")
  fi
  cat > "$stage/BUILD-INFO.txt" <<EOF
KTX-Software static libraries
=============================
Version:        $version
Platform:       $LABEL
Configuration:  $CONFIG
Source commit:  $commit
Built (UTC):    $(date -u +%Y-%m-%dT%H:%M:%SZ)

Contents
--------
lib/$ktx_lib        full library: reading, writing, Basis Universal / ASTC
                    encoding and transcoding. Basis Universal, ASTC encoder
                    and dfdutils are merged into this single archive.
lib/$ktx_read_lib   read-only library (no writing / encoding API).
include/            public headers (ktx.h, ktxvulkan.h, KHR/khr_df.h, vkformat_enum.h, dfd.h).
lib/cmake/ktx/      CMake package. find_package(Ktx CONFIG REQUIRED) provides
                    KTX::ktx, which already defines KHRONOS_STATIC.

Linking without the CMake package
---------------------------------
Define KHRONOS_STATIC when compiling code that includes ktx.h.
${LINK_NOTES}

Configure command
-----------------
$cmake_args
EOF

  # Archive. cmake -E tar behaves the same on every platform.
  rm -f "$OUT_DIR/$name.$ARCHIVE_FORMAT" "$OUT_DIR/$name.$ARCHIVE_FORMAT.sha256"
  (
    cd "$OUT_DIR"
    if [[ "$ARCHIVE_FORMAT" == "zip" ]]; then
      cmake -E tar cf "$name.zip" --format=zip "$name"
    else
      cmake -E tar czf "$name.tar.gz" "$name"
    fi
    cmake -E sha256sum "$name.$ARCHIVE_FORMAT" > "$name.$ARCHIVE_FORMAT.sha256"
  )

  echo "Created $OUT_DIR/$name.$ARCHIVE_FORMAT"
  if [[ -n "${GITHUB_STEP_SUMMARY:-}" ]]; then
    size=$(wc -c < "$OUT_DIR/$name.$ARCHIVE_FORMAT" | tr -d ' ')
    echo "- \`$name.$ARCHIVE_FORMAT\` ($size bytes)" >> "$GITHUB_STEP_SUMMARY"
  fi
}

smoke() {
  if [[ ! -d "$stage" ]]; then
    echo "$stage does not exist. Run '$0 package' first." >&2
    exit 1
  fi
  local stage_abs smoke_dir
  stage_abs=$(abspath "$stage")
  smoke_dir="$BUILD_DIR-smoke"
  rm -rf "$smoke_dir"

  # shellcheck disable=SC2206  # PLATFORM_ARGS is a list of options.
  local args=(-S scripts/static-lib-smoke -B "$smoke_dir" -G "${GENERATOR:-Ninja}"
              "-DKtx_DIR=$stage_abs/lib/cmake/ktx"
              "-DCMAKE_PREFIX_PATH=$stage_abs"
              ${PLATFORM_ARGS:-})
  if [[ "${GENERATOR:-Ninja}" == Ninja* && "${GENERATOR:-Ninja}" != "Ninja Multi-Config" ]]; then
    args+=("-DCMAKE_BUILD_TYPE=$CONFIG")
  fi
  cmake "${args[@]}"
  cmake --build "$smoke_dir" --config "$CONFIG"

  # A macOS archive for one architecture can only run on a matching host. This
  # matters when the jobs use an Intel runner (macos-*-intel) for arm64 or the
  # other way round. Universal archives run on either.
  local host_arch need_arch=""
  host_arch=$(uname -m)
  case "$LABEL" in
    macos-arm64*)  need_arch=arm64 ;;
    macos-x86_64*) need_arch=x86_64 ;;
  esac
  if [[ "$SMOKE_RUN" == "true" && -n "$need_arch" && "$host_arch" != "$need_arch" ]]; then
    echo "Host is $host_arch but this archive is $need_arch: building the smoke test only."
    SMOKE_RUN=false
  fi

  if [[ "$SMOKE_RUN" == "true" ]]; then
    local exe
    exe=$(find "$smoke_dir" -type f \( -name smoke -o -name smoke.exe \) | head -n 1)
    if [[ -z "$exe" ]]; then
      echo "smoke executable not found in $smoke_dir" >&2
      exit 1
    fi
    "$exe"
  else
    echo "Smoke test built and linked; not run because this target cannot run on the build machine."
  fi
}

case "$mode" in
  package) package ;;
  smoke) smoke ;;
  *)
    echo "usage: $0 package|smoke" >&2
    exit 2
    ;;
esac

# vim:ai:ts=4:sts=2:sw=2:expandtab
