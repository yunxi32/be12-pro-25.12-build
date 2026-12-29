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
# target DTS, image format or vendor-specific Ethernet/WED patches.
git restore --source="$SECURITY_COMMIT" --worktree -- \
  "$gen"/{kernel-6.12,config-6.12,backport-6.12,pending-6.12,hack-6.12} \
  ":(exclude)$gen/hack-6.12/299-add-wext-kconfig.patch" \
  "$soc"/patches-6.12/{432-,700-,701-,901-,944-}*.patch \
  package/network/services/{dnsmasq,odhcpd,uhttpd,dropbear} \
  package/system/procd package/utils/busybox
sed -i -E 's/^(CONFIG_WEXT_(CORE|PRIV|PROC|SPY)|CONFIG_WIRELESS_EXT)=y$/# \1 is not set/' "$gen/config-6.12"
grep -q '^LINUX_VERSION-6.12 = .122$' "$gen/kernel-6.12"
grep -q '^PKG_SOURCE_VERSION:=93b05e0b' package/network/services/uhttpd/Makefile
grep -q '^PKG_RELEASE:=6$' package/network/services/dnsmasq/Makefile
mkdir -p dl
preflight() {
    local version="$1" hash="$2" stage tarball dir
    stage="$(mktemp -d)"
    tarball="linux-$version.tar.xz"
    curl -fsSL --retry 3 --max-time 240 "https://cdn.kernel.org/pub/linux/kernel/v6.x/$tarball" -o "dl/$tarball" || return 2
    echo "$hash  dl/$tarball" | sha256sum -c - || return 2
    tar -C "$stage" --strip-components=1 -xf "dl/$tarball" || return 2
    for dir in "$gen"/files{,-6.12} "$soc"/files{,-6.12}; do
        if [ -d "$dir" ]; then cp -a "$dir/." "$stage/" || return 2; fi
    done
    for dir in "$gen"/{backport,pending,hack}-6.12 "$soc"/patches-6.12; do
        if ! ./scripts/patch-kernel.sh "$stage" "$dir" >> "patch-$version.log" 2>&1; then
            tail -35 "patch-$version.log"
            return 1
        fi
    done
    echo "Kernel $version passed patch preflight"
}
latest_hash=392e4f76ff9c70efabf4dc6d35ed340934b8b8c58e1c02fe8e19c53d842d37d5
if preflight 6.12.123 "$latest_hash"; then
    printf 'LINUX_VERSION-6.12 = .123\nLINUX_KERNEL_HASH-6.12.123 = %s\n' "$latest_hash" > "$gen/kernel-6.12"
else
    rc=$?
    [ "$rc" = 1 ] || exit "$rc"
    echo "::warning::6.12.123 patch conflict. Testing the OpenWrt and ImmortalWrt 25.12 baseline 6.12.122"
    preflight 6.12.122 9996dbb27157f37ead16b49d64fef540a5a49e87165aeb129dd088d1dfc18f3a
fi
cat "$gen/kernel-6.12" | tee -a "$GITHUB_STEP_SUMMARY"
