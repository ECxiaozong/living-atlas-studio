#!/usr/bin/env bash
set -euo pipefail

root="$(cd -- "$(dirname -- "$0")/.." && pwd)"
if [[ $# -lt 1 || ! -f "$1" ]]; then
  printf 'Usage: %s /path/to/sqlite3.c [aarch64|x86_64] [--debug]\n' "$0" >&2
  exit 2
fi
source="$(cd -- "$(dirname -- "$1")" && pwd)/$(basename -- "$1")"
shift
arch="${1:-aarch64}"
if [[ $# -gt 0 ]]; then shift; fi

: "${ANDROID_HOME:?Set ANDROID_HOME to the Android SDK}"
: "${NDK_HOME:?Set NDK_HOME to a side-by-side Android NDK}"
: "${JAVA_HOME:?Set JAVA_HOME to the JDK used by Android Studio}"
case "$arch" in
  aarch64) clang_target=aarch64-linux-android ;;
  x86_64) clang_target=x86_64-linux-android ;;
  *) printf 'Unsupported Android architecture %s\n' "$arch" >&2; exit 2 ;;
esac
case "$(uname -s)" in
  Darwin) host=darwin-x86_64 ;;
  Linux) host=linux-x86_64 ;;
  *) printf 'Use the Android script on macOS or Linux.\n' >&2; exit 2 ;;
esac
ndk_bin="$NDK_HOME/toolchains/llvm/prebuilt/$host/bin"
out="$root/native/android-$arch"
mkdir -p "$out"
"$ndk_bin/${clang_target}24-clang" -O2 -fPIC -DSQLITE_THREADSAFE=1 -DSQLITE_ENABLE_FTS5 -DSQLITE_ENABLE_RTREE -DSQLITE_OMIT_LOAD_EXTENSION \
  -c "$source" -o "$out/sqlite3.o"
"$ndk_bin/llvm-ar" rcs "$out/libsqlite3.a" "$out/sqlite3.o"
export ATLAS_SQLITE_LIB_DIR="$out"
export ATLAS_SQLITE_LINK_KIND=static
cd "$root"
if [[ ! -f src-tauri/gen/android/gradlew ]]; then cargo tauri android init; fi
android_package=src-tauri/gen/android/app/src/main/java/studio/livingatlas/crossplatform
mkdir -p "$android_package"
cp src-tauri/android/AtlasFiles.kt "$android_package/"
for size in mdpi hdpi xhdpi xxhdpi xxxhdpi; do
  launcher="src-tauri/gen/android/app/src/main/res/mipmap-$size"
  mkdir -p "$launcher"
  cp src-tauri/icons/icon.png "$launcher/ic_launcher.png"
  cp src-tauri/icons/icon.png "$launcher/ic_launcher_round.png"
  if [[ -f "$launcher/ic_launcher_foreground.png" ]]; then
    cp src-tauri/icons/icon.png "$launcher/ic_launcher_foreground.png"
  fi
done
cargo tauri android build --apk --target "$arch" "$@"
