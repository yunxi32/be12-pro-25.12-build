#!/usr/bin/env bash
# Run from a clean checkout of the 25.12-dev-wifi7 source.
set -euo pipefail
export LC_ALL=C
test "$(git rev-parse HEAD)" = "$SOURCE_COMMIT"
git fetch --no-tags --depth=1 origin "$SECURITY_COMMIT"
gen=target/linux/generic
soc=target/linux/mediatek
echo "54a10a2debfd00f1a246fd46206c2c7b08b014dcf0c6e693adbb2a33e6df3fad  $soc/dts-ext/mt7987a-tenda-be12-pro.dts" | sha256sum -c -
# Sync stable fixes without replacing the Wi-Fi 7 SDK, its WEXT settings,
# target DTS or image format. Use the matched WED and TTL backports.
git restore --source="$SECURITY_COMMIT" --worktree -- \
  "$gen"/{kernel-6.12,config-6.12,backport-6.12,pending-6.12,hack-6.12} \
  ":(exclude)$gen/hack-6.12/299-add-wext-kconfig.patch" \
  "$soc"/patches-6.12/{432-,700-,701-,901-,944-,999-ppe-38-,999-wed-03-,999-wed-04-,999-wed-07-,999-wed-16-}*.patch \
  package/network/services/{dnsmasq,odhcpd,uhttpd,dropbear} \
  package/system/procd package/utils/busybox
# Since 6.12.119 the kernel provides sk_requests_wifi_status(). Bring in
# just the matching backports guard without changing the Wi-Fi 7 SDK.
wifi_guard=package/kernel/mac80211/patches/build/310-backports-handle-sk_requests_wifi_status-upstream-backport.patch
git restore --source="$SECURITY_COMMIT" --worktree -- "$wifi_guard"
test "$(git hash-object "$wifi_guard")" = 02dd22c088691a9f2946f1a13f439461b398fc86
sed -i -E 's/^(CONFIG_WEXT_(CORE|PRIV|PROC|SPY)|CONFIG_WIRELESS_EXT)=y$/# \1 is not set/' "$gen/config-6.12"
grep -q '^LINUX_VERSION-6.12 = .122$' "$gen/kernel-6.12"
grep -q '^PKG_SOURCE_VERSION:=93b05e0b' package/network/services/uhttpd/Makefile
grep -q '^PKG_RELEASE:=6$' package/network/services/dnsmasq/Makefile
mkdir -p dl
# Refresh only context lines in the SDK patches for 6.12.123.
# Keep the upstream DMA address reset inside the receive loop.
refresh_rx_context() {
    python3 - "$1" "$soc/patches-6.12" <<'PY'
from pathlib import Path
import sys
driver = Path(sys.argv[1], 'drivers/net/ethernet/mediatek/mtk_eth_soc.c').read_text()
patches = Path(sys.argv[2])
block = driver.split('\t\t/* The release paths below hand the descriptor',1)
assert len(block) == 2
block = '\t\t/* The release paths below hand the descriptor' + block[1].split('\t\tring = mtk_get_rx_ring(eth);',1)[0]
assert block.endswith('\t\tdma_addr = DMA_MAPPING_ERROR;\n\n') and len(block.splitlines()) == 6
context = ''.join(' '+line+'\n' for line in block.splitlines())
for prefix, old, new, anchor in [
    ('999-eth-09-', '-2439,16 +2407,15', '-2439,22 +2407,21', '-\t\tring = mtk_get_rx_ring(eth);'),
    ('999-eth-46-', '', '', ''),
    ('999-eth-58-', '-2842,6 +2844,7', '-2842,12 +2844,13', ' \t\tidx = NEXT_DESP_IDX(ring->calc_idx, ring->dma_size);'),
    ('999-zzz-5110-', '-2855,16 +2858,21', '-2855,22 +2858,27', ' \t\tidx = NEXT_DESP_IDX(ring->calc_idx, ring->dma_size);')
]:
    path, = patches.glob(prefix+'*.patch')
    original = path.read_text()
    patch = original.replace('\n \tdma_addr_t dma_addr = DMA_MAPPING_ERROR;\n', '\n \tdma_addr_t dma_addr;\n')
    if anchor:
        assert patch.count(old)==1 and patch.count('\n'+anchor+'\n')==1
        patch = patch.replace(old,new).replace('\n'+anchor+'\n','\n'+context+anchor+'\n')
    edits = lambda p:[line for line in p.splitlines() if line.startswith(('+','-'))]
    assert edits(original)==edits(patch) and patch != original
    path.write_text(patch)
PY
}
preflight() {
    local version="$1" hash="$2" stage tarball dir
    stage="$(mktemp -d)"
    tarball="linux-$version.tar.xz"
    curl -fsSL --retry 3 --max-time 240 "https://cdn.kernel.org/pub/linux/kernel/v6.x/$tarball" -o "dl/$tarball" || return 2
    echo "$hash  dl/$tarball" | sha256sum -c - || return 2
    tar -C "$stage" --strip-components=1 -xf "dl/$tarball" || return 2
    if [ "$version" = 6.12.123 ]; then refresh_rx_context "$stage" || return 2; fi
    for dir in "$gen"/files{,-6.12} "$soc"/files{,-6.12}; do
        if [ -d "$dir" ]; then cp -a "$dir/." "$stage/" || return 2; fi
    done
    for dir in "$gen"/{backport,pending,hack}-6.12 "$soc"/patches-6.12; do
        if ! ./scripts/patch-kernel.sh "$stage" "$dir" >> "patch-$version.log" 2>&1; then
            tail -35 "patch-$version.log"
            return 1
        fi
    done
    if [ "$version" = 6.12.123 ]; then
        grep -q '^[[:space:]]*dma_addr = DMA_MAPPING_ERROR;' "$stage/drivers/net/ethernet/mediatek/mtk_eth_soc.c" || return 2
    fi
    echo "Kernel $version passed patch preflight"
}
latest_hash=392e4f76ff9c70efabf4dc6d35ed340934b8b8c58e1c02fe8e19c53d842d37d5
if preflight 6.12.123 "$latest_hash"; then
    printf 'LINUX_VERSION-6.12 = .123\nLINUX_KERNEL_HASH-6.12.123 = %s\n' "$latest_hash" > "$gen/kernel-6.12"
else
    rc=$?
    [ "$rc" = 1 ] || exit "$rc"
    echo "::warning::6.12.123 patch conflict. Testing the OpenWrt and ImmortalWrt 25.12 baseline 6.12.122"
    git restore --worktree -- "$soc"/patches-6.12/{999-eth-09-,999-eth-46-,999-eth-58-,999-zzz-5110-}*.patch
    preflight 6.12.122 9996dbb27157f37ead16b49d64fef540a5a49e87165aeb129dd088d1dfc18f3a
fi
cat "$gen/kernel-6.12" | tee -a "$GITHUB_STEP_SUMMARY"
