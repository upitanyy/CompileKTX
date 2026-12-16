#! /usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0

# Combines the per-target static library archives made by
# scripts/package_static_libs.sh into one ZIP laid out as
#
#   vendors/<platform>/<architecture>/include/
#   vendors/<platform>/<architecture>/lib/
#   vendors/<platform>/<architecture>/BUILD-INFO.txt
#   LICENSE.md, NOTICE.md, LICENSES/
#
# The platform and architecture come from the archive's label (the part after
# "-static-" in its name): the text up to the first "-" is the platform, the
# rest the architecture. For example
#
#   linux-x86_64         -> vendors/linux/x86_64
#   macos-universal      -> vendors/macos/universal
#   windows-x64-msvc     -> vendors/windows/x64-msvc
#   android-arm64-v8a    -> vendors/android/arm64-v8a
#
# usage: make_vendors_zip.sh INPUT_DIR OUTPUT_DIR
#   INPUT_DIR   holds the *.tar.gz / *.zip archives of all targets
#   OUTPUT_DIR  receives the ZIP and its SHA-256 file
#
# Environment:
#   CONFIG   Release or Debug, only used in the file name (default: Release)

set -euo pipefail

if [[ $# -ne 2 ]]; then
  echo "usage: $0 INPUT_DIR OUTPUT_DIR" >&2
  exit 2
fi

CONFIG=${CONFIG:-Release}

# cd repo root for the license files. Resolve the arguments first.
in_dir=$(cd -- "$1" && pwd)
mkdir -p "$2"
out_dir=$(cd -- "$2" && pwd)
cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.."

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/extract" "$work/bundle/vendors"

version=""
count=0
shopt -s nullglob
for archive in "$in_dir"/KTX-Software-*-static-*-"$CONFIG".tar.gz \
               "$in_dir"/KTX-Software-*-static-*-"$CONFIG".zip; do
  base=$(basename "$archive")
  base=${base%.tar.gz}
  base=${base%.zip}
  # KTX-Software-<version>-static-<label>-<config>
  rest=${base#KTX-Software-}
  ver=${rest%%-static-*}
  label=${rest#*-static-}
  label=${label%-"$CONFIG"}

  if [[ -z "$version" ]]; then
    version=$ver
  elif [[ "$ver" != "$version" ]]; then
    echo "Archives have different versions: $version and $ver ($base)" >&2
    exit 1
  fi

  platform=${label%%-*}
  arch=${label#*-}
  if [[ "$platform" == "$label" || -z "$arch" ]]; then
    echo "Cannot split label '$label' of $base into platform and architecture" >&2
    exit 1
  fi

  rm -rf "$work/extract/$base"
  mkdir -p "$work/extract/$base"
  (cd "$work/extract/$base" && cmake -E tar xf "$archive")
  src="$work/extract/$base/$base"
  if [[ ! -d "$src" ]]; then
    echo "$base does not contain the directory $base" >&2
    exit 1
  fi

  dest="$work/bundle/vendors/$platform/$arch"
  if [[ -e "$dest" ]]; then
    echo "Two archives map to vendors/$platform/$arch" >&2
    exit 1
  fi
  mkdir -p "$dest"
  cp -R "$src/include" "$dest/include"
  cp -R "$src/lib" "$dest/lib"
  cp "$src/BUILD-INFO.txt" "$dest/"

  # Every target must have both libraries and the main header.
  [[ -f "$dest/include/ktx.h" ]] || { echo "vendors/$platform/$arch: include/ktx.h missing" >&2; exit 1; }
  n=$(find "$dest/lib" -maxdepth 1 -type f \( -name 'libktx.a' -o -name 'ktx.lib' \) | wc -l)
  r=$(find "$dest/lib" -maxdepth 1 -type f \( -name 'libktx_read.a' -o -name 'ktx_read.lib' \) | wc -l)
  if [[ "$n" -ne 1 || "$r" -ne 1 ]]; then
    echo "vendors/$platform/$arch: libktx or libktx_read missing" >&2
    find "$dest" -type f
    exit 1
  fi

  echo "vendors/$platform/$arch  <-  $base"
  count=$((count + 1))
done

if [[ "$count" -eq 0 ]]; then
  echo "No $CONFIG archives found in $in_dir" >&2
  ls -l "$in_dir" >&2
  exit 1
fi

cp LICENSE.md NOTICE.md "$work/bundle/"
cp -R LICENSES "$work/bundle/LICENSES"

name="KTX-Software-${version}-static-vendors-${CONFIG}"
rm -f "$out_dir/$name.zip" "$out_dir/$name.zip.sha256"
(
  cd "$work/bundle"
  cmake -E tar cf "$out_dir/$name.zip" --format=zip vendors LICENSE.md NOTICE.md LICENSES
)
(cd "$out_dir" && cmake -E sha256sum "$name.zip" > "$name.zip.sha256")

echo "Created $out_dir/$name.zip with $count targets"
if [[ -n "${GITHUB_STEP_SUMMARY:-}" ]]; then
  {
    echo "### $name.zip"
    echo
    echo '```'
    (cd "$work/bundle" && find vendors -mindepth 2 -maxdepth 2 -type d | sort)
    echo '```'
  } >> "$GITHUB_STEP_SUMMARY"
fi

# vim:ai:ts=4:sts=2:sw=2:expandtab
