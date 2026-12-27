#!/bin/sh
# Legacy graphics routing for NeoProton: third-party layers (DXVK, DXMT, the KosmicKrisp Vulkan driver,
# vkd3d-proton, dgVoodoo, cnc-ddraw, d3d8to9, Wine's WineD3D). Personal use only: this file is not part of
# NeoProton and is not in its payload. NeoProton's run script sources it only when NEO_LEGACY=1 (a game's
# launch options, or a NEO_LEGACY=1 line in NeoProton/conf/defaults). It runs inside that script and uses
# its variables and helpers (NH, R, WINE, WINEPREFIX, sys32, wow, id, over, extra_over, place, say).
export VK_DRIVER_FILES="${VK_DRIVER_FILES:-$NH/vulkan/kosmickrisp_icd.json}"
for f in "$NH/conf/defaults"; do   # NotProton's DXMT options from the global defaults
  [ -f "$f" ] || continue
  while IFS= read -r line || [ -n "$line" ]; do
    k=${line%%=*}; v=${line#*=}
    case "$k" in DXMT_ENABLE_NVEXT|DXMT_METALFX_SPATIAL_SWAPCHAIN|DXMT_CONFIG) ;; *) continue ;; esac
    eval "cur=\${$k+set}"; [ -n "$cur" ] || export "$k=$v"
  done < "$f"; break
done
put_tree() {   # put_tree <tree with <arch>-windows/*.dll>: into the prefix as native DLLs
  for a in i386-windows:syswow64 x86_64-windows:system32 aarch64-windows:system32; do
    [ -d "$1/${a%%:*}" ] || continue
    for d in "$1/${a%%:*}"/*.dll; do
      [ -f "$d" ] || continue; n=${d##*/}; n=${n%.dll}
      place "$d" "$WINEPREFIX/drive_c/windows/${a#*:}/$n.dll"
      case ",$extra_over," in *",$n,"*) ;; *) extra_over="$extra_over${extra_over:+,}$n" ;; esac
    done
  done
}
dxmt_pick=""
# DirectX 12 (64-bit): vkd3d-proton next to DXMT. Our dxgi.dll serves both, so DXMT's own goes in as dxgi_dxmt.dll.
V12="$NH/dll/vkd3d/x86_64-windows"
[ "${NEO_DX12:-1}" != 0 ] && [ -f "$V12/d3d12core.dll" ] && [ -f "$V12/dxgi.dll" ] || V12=""
place64() {   # <DXMT dll> <name>
  if [ "$2" = dxgi ] && [ -n "$V12" ]; then
    place "$1" "$sys32/dxgi_dxmt.dll"
    for f12 in dxgi dxgi_vk d3d12 d3d12core; do place "$V12/$f12.dll" "$sys32/$f12.dll"; done
  else place "$1" "$sys32/$2.dll"; fi
}
legacy_variant() {   # a NOTPROTON_RUNNER_VARIANT part that is not ours
  case "$1" in
    dxmt*) dxmt_pick=$1 ;;
    *) conf="$NH/conf/variants/$1.conf"; src=$(sed -n 's/^src = //p' "$conf" 2>/dev/null | head -1)
       if [ -n "$src" ] && [ -d "$src" ]; then put_tree "$src"; say "variant $1"; else say "variant $1 not found, skipped"; fi ;;
  esac
}
legacy_plugins() {
  # Panel ticks (NOTPROTON_NEO_*): a staged DLL set, or a variant
  for k in $(env | LC_ALL=C sed -nE 's/^(NOTPROTON_NEO_[A-Z0-9_]+)=1$/\1/p'); do
    conf="$NH/conf/neogame.conf"
    sec=$(awk -v s="[$k]" '$0==s{on=1;next} /^\[/{on=0} on' "$conf" 2>/dev/null)
    st=$(printf '%s\n' "$sec" | sed -n 's/^stage = //p'); vv=$(printf '%s\n' "$sec" | sed -n 's/^variants = //p')
    if [ -n "$st" ] && [ -d "$st" ]; then
      for d in "$st"/*.dll; do n=${d##*/}; n=${n%.dll}; place "$d" "$sys32/$n.dll"; extra_over="$extra_over${extra_over:+,}$n"; done
      say "plugin $k"
    fi
    for v in $vv; do src=$(sed -n 's/^src = //p' "$NH/conf/variants/$v.conf" 2>/dev/null | head -1); [ -d "$src" ] && put_tree "$src" && say "plugin $k ($v)"; done
  done
}
legacy_graphics() {
  gfx="${NEO_GRAPHICS:-${CX_GRAPHICS_BACKEND:-dxvk}}"
  case "${NOTPROTON_RUNNER_VARIANT:-}" in *dxmt4*|*metal4*) [ "$gfx" = dxmt ] && gfx=dxmt4 ;; esac

  over="steam.exe=b;lsteamclient=b;mscoree,mshtml="
  case "$gfx" in
    dxvk*)
      dx="${NEO_DXVK_DIR:-$NH/dll/dxvk}"
      a64="${NEO_DXVK64:-$NH/dll/dxvk-a64ec/aarch64-windows}"
      [ "${NEO_DXVK64:-}" != off ] && [ -f "$a64/d3d9.dll" ] || a64=""
      if [ "${NEO_DXVK_D3D11:-0}" = 1 ]; then
        # old behaviour: DXVK for D3D10/11 too (KosmicKrisp has no feature level 10+, so devices fail)
        for a in x86_64-windows:system32 i386-windows:syswow64; do
          for f in d3d9 d3d10core d3d11; do
            [ -f "$dx/${a%%:*}/$f.dll" ] && place "$dx/${a%%:*}/$f.dll" "$WINEPREFIX/drive_c/windows/${a#*:}/$f.dll"
          done
        done
        if [ -n "$a64" ] && [ -f "$a64/d3d11.dll" ]; then
          for f in d3d9 d3d10core d3d11 dxgi; do place "$a64/$f.dll" "$sys32/$f.dll"; done
          over="$over;d3d9,d3d10core,d3d11=n;dxgi=n,b"
        else
          place "$R/lib/wine/aarch64-windows/dxgi.dll" "$sys32/dxgi.dll" keepmark
          over="$over;d3d9,d3d10core,d3d11=n"
        fi
      else
        # DXVK only for D3D9. DXVK's D3D11 can't create a device on KosmicKrisp (no feature level 10_0) and
        # Wine's wined3d can't either on macOS GL, which broke helpers such as the Rockstar launcher.
        # D3D10/11 and DXGI come from DXMT (Metal), the same as in dxmt mode.
        [ -f "$dx/i386-windows/d3d9.dll" ] && place "$dx/i386-windows/d3d9.dll" "$wow/d3d9.dll"
        if [ -n "$a64" ]; then place "$a64/d3d9.dll" "$sys32/d3d9.dll"
        elif [ -f "$dx/x86_64-windows/d3d9.dll" ]; then place "$dx/x86_64-windows/d3d9.dll" "$sys32/d3d9.dll"; fi
        v="$NH/dll/dxmt/dxmt-metal4"; export DXMT_METAL4="${DXMT_METAL4:-0}"
        for f in d3d11 dxgi d3d10core; do
          [ -f "$v/i386-windows/$f.dll" ] && place "$v/i386-windows/$f.dll" "$wow/$f.dll"
          x="${NEO_DXMT64:-$NH/dll/dxmt/dxmt-a64ec/aarch64-windows}/$f.dll"
          [ -f "$x" ] || x="$NH/dll/dxmt/dxmt-metal4-x64/aarch64-windows/$f.dll"; [ -f "$x" ] || x="$NH/dll/metal4/dxmt/aarch64-windows/$f.dll"
          [ -f "$x" ] && place64 "$x" "$f"
        done
        place "$R/lib/wine/i386-windows/winemetal.dll" "$wow/winemetal.dll" keepmark
        place "$R/lib/wine/aarch64-windows/winemetal.dll" "$sys32/winemetal.dll" keepmark
        # D3D11 through the registry, not WINEDLLOVERRIDES (that would win over per-app settings): the
        # Rockstar/Social Club web UI (CEF) needs a cross-process swapchain that DXMT lacks, so its
        # SocialClubHelper.exe keeps Wine's D3D11 and falls back to software drawing.
        d3s="${WINEPREFIX%/pfx}/.neo-d3d-reg"
        if [ "$(cat "$d3s" 2>/dev/null)" != 2 ]; then
          rf="${WINEPREFIX%/pfx}/.neo-d3d.reg"
          printf '%s\r\n' 'Windows Registry Editor Version 5.00' '' '[HKEY_CURRENT_USER\Software\Wine\DllOverrides]' \
            '"d3d11"="native"' '"dxgi"="native"' '"d3d10core"="native"' '' \
            '[HKEY_CURRENT_USER\Software\Wine\AppDefaults\SocialClubHelper.exe\DllOverrides]' \
            '"d3d11"="builtin"' '"dxgi"="builtin"' '"d3d10core"="builtin"' '' \
            '[HKEY_CURRENT_USER\Software\Wine\AppDefaults\UplayWebCore.exe\DllOverrides]' \
            '"d3d11"="builtin"' '"dxgi"="builtin"' '"d3d10core"="builtin"' '' > "$rf"
          "$WINE" regedit /S "$(printf '%s' "$rf" | sed 's|/|\\|g; s|^|Z:|')" >/dev/null 2>&1 && echo 2 > "$d3s"
        fi
        over="$over;d3d9=n"
      fi ;;
    dxmt*)
      # BO2 has its own patched DXMT; Metal 4 unless plain dxmt was picked
      case "$id" in 202970|202990|212910) base=dxmt-bo2 ;; *) base=dxmt ;; esac
      v="$NH/dll/dxmt/$base-metal4"
      case "$dxmt_pick" in dxmt-*-x64|"") ;; *) [ -d "$NH/dll/dxmt/$dxmt_pick" ] && v="$NH/dll/dxmt/$dxmt_pick" ;; esac
      case "$dxmt_pick" in *metal4*) gfx=dxmt4 ;; esac
      [ "${NEO_FAST:-0}" = 1 ] || gfx=dxmt   # plain Metal unless NEO_FAST=1
      if [ "$gfx" = dxmt4 ]; then export DXMT_METAL4=1; else export DXMT_METAL4=0; fi
      for a in i386-windows:syswow64; do
        for f in d3d11 dxgi d3d10core; do
          [ -f "$v/${a%%:*}/$f.dll" ] && place "$v/${a%%:*}/$f.dll" "$WINEPREFIX/drive_c/windows/${a#*:}/$f.dll"
        done
      done
      # 64-bit: x86-64 DLLs (FEX ARM64EC); dxgi comes from the full Metal 4 build
      M4="$NH/dll/metal4/dxmt/aarch64-windows"
      for f in d3d11 dxgi d3d10core; do
        x="${NEO_DXMT64:-$NH/dll/dxmt/dxmt-a64ec/aarch64-windows}/$f.dll"   # ARM64EC build: native, not through FEX
        [ -f "$x" ] || x="$NH/dll/dxmt/dxmt-metal4-x64/aarch64-windows/$f.dll"; [ -f "$x" ] || x="$M4/$f.dll"
        [ -f "$x" ] && place64 "$x" "$f"
      done
      # winemetal is a builtin of our runner; the prefix needs its marked placeholder
      place "$R/lib/wine/i386-windows/winemetal.dll" "$wow/winemetal.dll" keepmark
      place "$R/lib/wine/aarch64-windows/winemetal.dll" "$sys32/winemetal.dll" keepmark
      over="$over;d3d11,dxgi,d3d10core=n" ;;
    wined3d) over="$over;d3d11,dxgi,d3d10core=b" ;;
  esac
  if [ -n "$V12" ] && [ "$gfx" != wined3d ]; then over="$over;d3d12,d3d12core=n"
    export VKD3D_SHADER_CACHE_PATH="${VKD3D_SHADER_CACHE_PATH:-Z:$HOME/Library/Caches/NeoGameCache/neoproton}"
  else over="$over;d3d12,d3d12core=b"; fi
  # NEO_D3D9=metal: NeoD3D9 on our own NeoMetal core (nmd3d11 + neometal), no DXMT at all.
  if [ "${NEO_D3D9:-}" = metal ] && [ -f "$NH/dll/neometal/i386-windows/nmd3d11.dll" ]; then
    place "$NH/dll/neod3d9/i386-windows/d3d9.dll" "$wow/d3d9.dll"
    place "$NH/dll/neometal/i386-windows/nmd3d11.dll" "$wow/nmd3d11.dll"
    place "$NH/dll/neometal/i386-windows/neometal.dll" "$wow/neometal.dll" keepmark
    case "$over" in *"d3d9=n"*|*"d3d9,"*) ;; *) over="$over;d3d9=n" ;; esac
    export NEO_D3D9_D3D11=nmd3d11.dll
    export NEO_D3D9_LOG="${NEO_D3D9_LOG:-Z:${HOME//\//\\}\\Library\\Logs\\NeoD3D9.log}"
    export NEOMETAL_LOG="${NEOMETAL_LOG:-$HOME/Library/Logs/NeoMetal.log}"
    export NEOMETAL_D3D11_LOG="${NEOMETAL_D3D11_LOG:-Z:${HOME//\//\\}\\Library\\Logs\\NeoMetalD3D11.log}"
    gfx="$gfx+neometal"
  fi
  # NEO_D3D9=neo: our own D3D9 on DXMT (NeoD3D9, test). Needs DXMT's d3d11/dxgi, which both dxvk and dxmt modes place.
  if [ "${NEO_D3D9:-}" = neo ] && [ -f "$NH/dll/neod3d9/i386-windows/d3d9.dll" ]; then
    place "$NH/dll/neod3d9/i386-windows/d3d9.dll" "$wow/d3d9.dll"
    place "$NH/dll/neod3d9/aarch64-windows/d3d9.dll" "$sys32/d3d9.dll"
    # 32-bit DXMT built from our tree: it has the pipeline library (records pipelines, warms them up next launch)
    for f in d3d11 dxgi d3d10core; do
      [ -f "$NH/dll/dxmt/dxmt-neo/i386-windows/$f.dll" ] && place "$NH/dll/dxmt/dxmt-neo/i386-windows/$f.dll" "$wow/$f.dll"
    done
    case "$over" in *"d3d9=n"*|*"d3d9,"*) ;; *) over="$over;d3d9=n" ;; esac
    export NEO_D3D9_LOG="${NEO_D3D9_LOG:-Z:${HOME//\//\\}\\Library\\Logs\\NeoD3D9.log}"
    export DXMT_METAL4="${NEO_D3D9_METAL4:-1}"   # Metal 4 by default; NEO_D3D9_METAL4=0 for plain Metal
    gfx="$gfx+neod3d9"
  fi
  : "${DXVK_STATE_CACHE_PATH:=$HOME/Library/Caches/NeoGameCache/neoproton}"; export DXVK_STATE_CACHE_PATH
  export DXVK_LOG_PATH="${DXVK_LOG_PATH:-none}"
}
legacy_debug() {   # <Windows path of the debug folder> <info.txt>
  export DXVK_LOG_PATH="$1" DXVK_LOG_LEVEL=info DXMT_LOG_PATH="$1" DXMT_LOG_LEVEL=info
  env | grep -E '^(DXVK|DXMT|VK)[A-Z0-9_]*=' | sort >> "$2"
}
