#!/bin/bash
# build.sh <folder>: builds waitfix.obj (std::atomic::wait of a program) and Qt6CoreWait.dll (for patch-qt.py) there, for Windows ARM64.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"; T=${VITA_WIN_TOOLCHAIN:-$HOME/windows/work/toolchain}; o=${1:?output folder}; mkdir -p "$o"
cc=("$T/arm64/clang-cl" /nologo /c /O2 /MD /GS- /W3 /clang:-march=armv8-a /clang:-mtune=cortex-a72)
"${cc[@]}" "/Fo$o/waitfix.obj" -- "$here/waitfix.c"
"${cc[@]}" /DWAITFIX_DLL "/Fo$o/waitfix-dll.obj" -- "$here/waitfix.c"
/usr/lib/llvm-22/bin/lld-link /nologo /dll /noentry /nodefaultlib /machine:arm64 /Brepro "/out:$o/Qt6CoreWait.dll" "/implib:$o/waitfix-dll.lib" \
  "$o/waitfix-dll.obj" "$T/sdklib/c/um/arm64/kernel32.lib"
rm -f "$o"/waitfix-dll.*
