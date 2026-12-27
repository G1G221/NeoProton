#!/bin/sh
# Graphics for NeoProton 11 VAC (Windows Steam for VAC games): DXMT for D3D10/11, DXVK for D3D9, the
# KosmicKrisp Vulkan driver. neovac sources it only when NEO_LEGACY=1, and it uses neovac's variables and helpers (NH, R, WINEPREFIX, place, say).
export VK_DRIVER_FILES="${VK_DRIVER_FILES:-$NH/vulkan/kosmickrisp_icd.json}"
export DXVK_STATE_CACHE_PATH="${DXVK_STATE_CACHE_PATH:-$HOME/Library/Caches/NeoGameCache/neovac}" DXVK_LOG_PATH=none
export DXMT_METAL4="${DXMT_METAL4:-1}" DXMT_VRAM_MB="${DXMT_VRAM_MB:-2048}"
mkdir -p "$DXVK_STATE_CACHE_PATH"
for f in "$NH/conf/defaults"; do   # NotProton's DXMT options from the global defaults
  [ -f "$f" ] || continue
  while IFS= read -r line || [ -n "$line" ]; do
    k=${line%%=*}; v=${line#*=}
    case "$k" in DXMT_ENABLE_NVEXT|DXMT_METALFX_SPATIAL_SWAPCHAIN|DXMT_CONFIG) ;; *) continue ;; esac
    eval "cur=\${$k+set}"; [ -n "$cur" ] || export "$k=$v"
  done < "$f"; break
done
M4="$NH/dll/metal4"
legacy_vac_prepare() {
  D64="${NEO_VAC_DXMT64:-$NH/dll/dxmt/dxmt-a64ec/aarch64-windows}"   # ARM64EC DXMT: runs natively, not through FEX
  for f in d3d11 dxgi d3d10core; do place "$D64/$f.dll" "$s32/$f.dll"; done
  place "$M4/dxmt/aarch64-windows/nvapi64.dll" "$s32/nvapi64.dll"
  for f in d3d11 dxgi d3d10core; do place "$M4/dxmt/i386-windows/$f.dll" "$w64/$f.dll"; done
  place "$NH/dll/dxvk-a64ec/aarch64-windows/d3d9.dll" "$s32/d3d9.dll"
  place "$NH/dll/dxvk/i386-windows/d3d9.dll" "$w64/d3d9.dll"
  place "$R/lib/wine/aarch64-windows/winemetal.dll" "$s32/winemetal.dll" keepmark
  place "$R/lib/wine/i386-windows/winemetal.dll" "$w64/winemetal.dll" keepmark
  reg="$NH/legacy/neovac-appdefaults.reg"
}
