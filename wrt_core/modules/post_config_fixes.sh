#!/usr/bin/env bash
# make defconfig 前后独立调用的配置修正。

remove_uhttpd_dependency() {
    local config_path="$BUILD_ROOT/.config"
    local luci_makefile_path="$BUILD_ROOT/feeds/luci/collections/luci/Makefile"

    if grep -q "CONFIG_PACKAGE_luci-app-quickfile=y" "$config_path"; then
        if [ -f "$luci_makefile_path" ]; then
            sed -i '/luci-light/d' "$luci_makefile_path"
            echo "Removed uhttpd (luci-light) dependency as luci-app-quickfile (nginx) is enabled."
        fi
    fi
}

sync_x86_64_distfeeds() {
    local distfeeds_path="$BUILD_ROOT/package/emortal/default-settings/files/99-distfeeds.conf"
    if grep -qE "^CONFIG_TARGET_x86_64=y" "$CONFIG_FILE"; then
        if [ -d "${distfeeds_path%/*}" ] && [ -f "$distfeeds_path" ]; then
            sed -i 's/aarch64_cortex-a53/x86_64/g' "$distfeeds_path"
        fi
    fi
}
# 固件插件统一使用 .ipk/opkg，不使用 apk：defconfig 前强制关闭 USE_APK，
# defconfig 后校验，仍为 apk 则构建失败，避免静默产出 .apk 固件。
enforce_ipk_opkg() {
    local config_path="$BUILD_ROOT/.config"
    sed -i '/^CONFIG_USE_APK=/d; /^# CONFIG_USE_APK is not set/d' "$config_path"
    printf 'CONFIG_USE_APK=n\n' >>"$config_path"
    echo "Package format: .ipk (opkg), CONFIG_USE_APK=n enforced."
}

verify_ipk_opkg() {
    local config_path="$BUILD_ROOT/.config"
    if grep -q '^CONFIG_USE_APK=y' "$config_path"; then
        echo "ERROR: CONFIG_USE_APK=y after defconfig; firmware would use .apk, aborting." >&2
        exit 1
    fi
    echo "Verified: CONFIG_USE_APK is not enabled; packages build as .ipk (opkg)."
}

# defconfig 后校验 jdcloud 机型要求的插件未被静默丢弃（如依赖不满足时
# Kconfig 会无声去掉 =y），缺失直接构建失败并指出是哪个。
verify_jdcloud_plugins() {
    [ "$Dev" = "jdcloud_ipq60xx_immwrt" ] || return 0
    local config_path="$BUILD_ROOT/.config"
    local missing=()
    local pkg
    for pkg in luci-app-quickfile luci-app-tailscale tailscale \
        luci-app-sqm sqm-scripts luci-app-statistics collectd \
        luci-app-wechatpush luci-app-advanced luci-app-ap-modem \
        luci-app-wan-mac luci-app-wifischedule luci-app-athena-led; do
        grep -q "^CONFIG_PACKAGE_${pkg}=y" "$config_path" || missing+=("$pkg")
    done
    if [ ${#missing[@]} -ne 0 ]; then
        echo "ERROR: defconfig dropped required packages: ${missing[*]}" >&2
        echo "Check feed availability / unmet dependencies for the above." >&2
        exit 1
    fi
    echo "Verified: all required jdcloud plugins selected (=y) after defconfig."
}
