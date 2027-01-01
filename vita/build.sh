#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
# Cross-build Dolphin (Qt) for Windows ARM64 on the RG Vita Pro (ARMv8.0,
# Cortex-A72) and stage a portable folder in build-vita/out/Dolphin-arm64.
#   ./build.sh            configure + build (ThinLTO) + stage + ARMv8.0 scan
#   ./build.sh --no-lto   same without LTO (switching rebuilds everything)
#   ./build.sh -- <ninja args>   pass extra args to ninja
# Compiler flags live in clang-cl, link fixes in lld-link.
# Inputs: this source tree (submodules are fetched if missing), the clang-cl/MSVC/SDK
# toolchain in $VITA_WIN_TOOLCHAIN (see README.md) and the Linux host tools of Qt 6.8.3
# (fetched with aqtinstall). Everything is built in $VITA_BUILD_DIR, default ../build-vita.
set -euo pipefail
: "${VITA_WIN_TOOLCHAIN:?set it to the folder with the clang-cl wrapper, MSVC 14.44 and SDK 10.0.26100, see vita/README.md}"
here="$(cd "$(dirname "$0")" && pwd)"
src="$(cd "$here/.." && pwd)"
top="${VITA_BUILD_DIR:-$src/build-vita}"; mkdir -p "$top"; top="$(cd "$top" && pwd)"
export VITA_WIN_TOOLCHAIN VITA_BUILD_DIR="$top"
b="$top/build"; tc="$here"
qh="$top/qt/6.8.3/gcc_64"
qa="$src/Externals/Qt/Qt6.8.3/ARM64"
lto=ON
while [ $# -gt 0 ]; do case "$1" in --no-lto) lto=OFF; shift;; --) shift; break;; *) break;; esac; done

[ -d "$src/Externals/Qt/Qt6.8.3" ] || git -C "$src" submodule update --init --recursive --depth 1 --jobs 8
# clang-cl fixes for submodules (idempotent): patches/<name>.patch
# applies in the submodule listed here.
for p in miniupnpc:Externals/miniupnpc/miniupnp zlib-ng:Externals/zlib-ng/zlib-ng; do
  f="$tc/patches/${p%%:*}-clang-cl.patch"; m="$src/${p#*:}"
  git -C "$m" apply --check "$f" 2>/dev/null && git -C "$m" apply "$f"
  git -C "$m" apply --check -R "$f" 2>/dev/null || { echo "patch $f does not apply"; exit 1; }
done
[ -f "$top/cppwinrt-overlay.yaml" ] || python3 -I "$tc/mkoverlay.py" \
  "$top/cppwinrt-overlay.yaml" "$VITA_WIN_TOOLCHAIN/sdkinc/10.0.26100.0/cppwinrt"
[ -x "$qh/libexec/moc" ] || python3 -m aqt install-qt linux desktop 6.8.3 linux_gcc_64 --outputdir "$top/qt"

# POWERSHELL_EXE only fills build_info.txt (auto-update). The host Qt
# matches Externals/Qt (moc output must match the target Qt version).
cmake -S "$src" -B "$b" -G Ninja -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_TOOLCHAIN_FILE="$tc/arm64-windows.cmake" \
  -DQT_HOST_PATH="$qh" -DCMAKE_FIND_ROOT_PATH="$qa;$src" \
  -DUSE_SYSTEM_LIBS=OFF -DPKG_CONFIG_EXECUTABLE=/bin/false \
  -DENABLE_AUTOUPDATE=OFF -DENABLE_TESTS=OFF -DENABLE_LLVM=OFF -DENABLE_LTO=$lto \
  -DPOWERSHELL_EXE=/bin/true \
  -DGETTEXT_MSGFMT_EXECUTABLE="$tc/msgfmt" -DGETTEXT_MSGMERGE_EXECUTABLE=/bin/true
# std::atomic::wait of the program and Qt's locks sleep without WaitOnAddress, which can miss a wake-up on
# ARMv8.0 (waitfix): an object lld-link adds to Dolphin.exe, and a DLL for Qt6Core below.
"$here/waitfix/build.sh" "$b/waitfix.new"
cmp -s "$b/waitfix.new/waitfix.obj" "$b/waitfix/waitfix.obj" || rm -f "$b/Binaries/Dolphin.exe"   # links again
rm -rf "$b/waitfix"; mv "$b/waitfix.new" "$b/waitfix"
ninja -C "$b" dolphin-emu "$@"

# Stage like the official package: Dolphin.exe, qt.conf, Qt DLLs + plugins
# in QtPlugins/, Sys/, Languages/, Licenses. No Updater.exe. The VC++ ARM64
# runtime is not shipped (the Vita image installs it, as for the official build).
bin="$b/Binaries"
o="$top/out/Dolphin-arm64"
rm -rf "$o"; mkdir -p "$o/QtPlugins"
cp "$bin/Dolphin.exe" "$o/"
cp "$src/Source/Core/DolphinQt/qt.conf.win" "$o/qt.conf"
for d in Qt6Core Qt6Gui Qt6Widgets Qt6Svg Qt6SvgWidgets; do cp "$qa/bin/$d.dll" "$o/"; done
# Qt6Core QBitArray::count has two unguarded ARMv8.2 FP16 "fmov h16, w" (fault on the A72/A53):
# rewrite them as "fmov s16, w" (same low bits, the value is only counted).
python3 - "$o/Qt6Core.dll" <<'PY'
import sys
p = sys.argv[1]; d = bytearray(open(p, 'rb').read())
for off, old, new in ((0x1DED9C, '3001e71e', '3001271e'), (0x1DEDBC, '1001e71e', '1001271e')):
    assert d[off:off + 4] == bytes.fromhex(old), (hex(off), d[off:off + 4].hex())
    d[off:off + 4] = bytes.fromhex(new)
open(p, 'wb').write(d)
print('Qt6Core: 2 FP16 moves patched')
PY
python3 -I "$here/waitfix/patch-qt.py" "$o/Qt6Core.dll"; cp "$b/waitfix/Qt6CoreWait.dll" "$o/"
for p in platforms/qwindows styles/qmodernwindowsstyle iconengines/qsvgicon imageformats/qsvg; do
  mkdir -p "$o/QtPlugins/$(dirname "$p")"; cp "$qa/plugins/$p.dll" "$o/QtPlugins/$p.dll"
done
cp -rL "$bin/Sys" "$o/Sys"
[ -d "$bin/Languages" ] && cp -r "$bin/Languages" "$o/"
cp -rL "$src/LICENSES" "$o/Licenses"
find "$bin" -maxdepth 1 -iname '*.dll' -exec cp {} "$o/" \;
# Symbols for profiling stay out of the deployed folder: out/Dolphin-arm64-symbols holds the
# PDB (public symbols; the PE's debug directory names it) and the linker map (also local symbols).
sy="$top/out/Dolphin-arm64-symbols"
rm -rf "$sy"; mkdir -p "$sy"
cp "$b/pdb/Dolphin.pdb" "$bin/Dolphin.map" "$sy/"
echo "staged $o ($(du -sh "$o" | cut -f1)), symbols in $sy"
"$tc/scan-v8.sh" "$o/Dolphin.exe"
