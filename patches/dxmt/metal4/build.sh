#!/bin/bash
# Builds the Metal 4 layer and puts it over an official DXMT 0.81. Output: resources/variants/dxmt-metal4 and dxmt-metal4-x64.
set -e
D=$(cd "$(dirname "$0")"; pwd); V=$D/../../resources/variants; NP="$HOME/Library/Application Support/notproton"
W="$NP/runners/crossover-27.0.0.41073-fex/CrossOver/lib/wine/aarch64-unix"; WINE=("-Wl,-needed_library,$W/winemac.so" "-Wl,-needed_library,$W/ntdll.so")   # loaded the way the original does it
for v in "" -x64; do
  src=$V/dxmt-081$v; out=$V/dxmt-metal4$v; mkdir -p "$out"; cp -R "$src/" "$out/"; u=$out/aarch64-unix
  cp "$src/aarch64-unix/winemetal.so" "$u/winemetal-base.so"
  install_name_tool -id @loader_path/winemetal-base.so "$u/winemetal-base.so" 2>/dev/null; codesign -f -s - "$u/winemetal-base.so" 2>/dev/null
  clang -O2 -arch arm64 -mmacosx-version-min=26.0 -dynamiclib -fvisibility=hidden -Wall -Wno-unused-function "$D/dxmt_metal4.m" -o "$u/winemetal.so" -install_name @rpath/winemetal.so \
    "${WINE[@]}" -Wl,-rpath,@loader_path/ -Wl,-rpath,@loader_path/../../ -framework Foundation -framework Metal -framework MetalFX -framework QuartzCore
  mkdir -p "$NP/dxmt-variants/dxmt-metal4$v"; cp -R "$out/" "$NP/dxmt-variants/dxmt-metal4$v/"
  printf '%s\n' "# DXMT 0.81 on Metal 4. Off unless a game asks for it." "[dxmt-metal4$v]" "label = DXMT 0.81, Metal 4" "src = $NP/dxmt-variants/dxmt-metal4$v" "dst = lib/dxmt" > "$NP/variants/dxmt-metal4$v.conf"
done
# The same with the Black Ops II patch
if [ -d "$V/dxmt-bo2-081" ]; then
  v=dxmt-bo2-metal4; mkdir -p "$V/$v"; cp -R "$V/dxmt-bo2-081/" "$V/$v/"; cp "$V/dxmt-metal4/aarch64-unix/"* "$V/$v/aarch64-unix/"
  mkdir -p "$NP/dxmt-variants/$v"; cp -R "$V/$v/" "$NP/dxmt-variants/$v/"
  printf '%s\n' "# DXMT 0.81 on Metal 4 with the Black Ops II patch. Off unless a game asks for it." "[$v]" "label = DXMT 0.81, Metal 4, for Black Ops II" "src = $NP/dxmt-variants/$v" "dst = lib/dxmt" > "$NP/variants/$v.conf"
fi
echo built
