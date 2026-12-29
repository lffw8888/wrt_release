#!/usr/bin/env bash
# feed 软件包源码与依赖修正。

remove_unwanted_packages() {
    # 移除由 custom_feed 接管、冲突或含递归 Kconfig 的未用上游包。
    local luci_packages=(
        "luci-app-passwall" "luci-app-ddns-go" "luci-app-rclone" "luci-app-ssr-plus"
        "luci-app-vssr" "luci-app-daed" "luci-app-dae" "luci-app-alist" "luci-app-homeproxy"
        "luci-app-haproxy-tcp" "luci-app-openclash" "luci-app-mihomo" "luci-app-appfilter"
        "luci-app-msd_lite" "luci-app-unblockneteasemusic" "luci-app-adguardhome"
        "luci-app-fwknopd" "luci-app-istorex" "luci-app-quickstart" "luci-app-store" "luci-app-easytier"
        "luci-app-mosdns" "luci-app-smartdns" "luci-app-dockerman" "luci-app-fileassistant"
        "luci-app-wechatpush"
    )
    local packages_net=(
        "haproxy" "xray-core" "xray-plugin" "dns2socks" "alist" "hysteria" "fwknop"
        "mosdns" "adguardhome" "ddns-go" "naiveproxy" "shadowsocks-rust"
        "sing-box" "v2ray-core" "v2ray-geodata" "v2ray-plugin" "tuic-client"
        "chinadns-ng" "ipt2socks" "tcping" "trojan-plus" "simple-obfs" "shadowsocksr-libev"
        "dae" "daed" "mihomo" "geoview" "open-app-filter" "msd_lite" "easytier"
        "smartdns" "geo2txt"
    )
    local packages_sound=("squeezelite")
    local packages_utils=(
        "cups"
    )
    for pkg in "${luci_packages[@]}"; do
        if [[ -d ./feeds/luci/applications/$pkg ]]; then
            \rm -rf ./feeds/luci/applications/$pkg
        fi
        if [[ -d ./feeds/luci/themes/$pkg ]]; then
            \rm -rf ./feeds/luci/themes/$pkg
        fi
    done

    for pkg in "${packages_net[@]}"; do
        if [[ -d ./feeds/packages/net/$pkg ]]; then
            \rm -rf ./feeds/packages/net/$pkg
        fi
    done

    for pkg in "${packages_sound[@]}"; do
        if [[ -d ./feeds/packages/sound/$pkg ]]; then
            \rm -rf ./feeds/packages/sound/$pkg
        fi
    done

    for pkg in "${packages_utils[@]}"; do
        if [[ -d ./feeds/packages/utils/$pkg ]]; then
            \rm -rf ./feeds/packages/utils/$pkg
        fi
    done

    if [[ -d ./package/istore ]]; then
        \rm -rf ./package/istore
    fi

    if [ -d "$BUILD_DIR/target/linux/qualcommax/base-files/etc/uci-defaults" ]; then
        find "$BUILD_DIR/target/linux/qualcommax/base-files/etc/uci-defaults/" -type f -name "99*.sh" -exec rm -f {} +
    fi
}

update_lucky() {
    local lucky_repo_url="https://github.com/gdy666/luci-app-lucky.git"
    local target_custom_feed_dir="$(get_custom_feed_worktree_dir)"
    local lucky_dir="$target_custom_feed_dir/lucky"
    local luci_app_lucky_dir="$target_custom_feed_dir/luci-app-lucky"

    if [ ! -d "$lucky_dir" ] || [ ! -d "$luci_app_lucky_dir" ]; then
        echo "Warning: $lucky_dir 或 $luci_app_lucky_dir 不存在，跳过 lucky 源代码更新。" >&2
    else
        local tmp_dir
        tmp_dir=$(mktemp -d)

        echo "正在从 $lucky_repo_url 稀疏检出 luci-app-lucky 和 lucky..."

        if ! git_retry clone --depth 1 --filter=blob:none --no-checkout "$lucky_repo_url" "$tmp_dir"; then
            echo "错误：从 $lucky_repo_url 克隆仓库失败" >&2
            rm -rf "$tmp_dir"
            return 0
        fi

        pushd "$tmp_dir" >/dev/null
        git_retry sparse-checkout init --cone
        git_retry sparse-checkout set luci-app-lucky lucky || {
            echo "错误：稀疏检出 luci-app-lucky 或 lucky 失败" >&2
            popd >/dev/null
            rm -rf "$tmp_dir"
            return 0
        }
        git_retry checkout --quiet

        \cp -rf "$tmp_dir/luci-app-lucky/." "$luci_app_lucky_dir/"
        \cp -rf "$tmp_dir/lucky/." "$lucky_dir/"

        popd >/dev/null
        rm -rf "$tmp_dir"
        echo "luci-app-lucky 和 lucky 源代码更新完成。"
    fi

    local lucky_conf="$(get_custom_feed_worktree_dir)/lucky/files/luckyuci"
    if [ -f "$lucky_conf" ]; then
        sed -i "s/option enabled '1'/option enabled '0'/g" "$lucky_conf"
        sed -i "s/option logger '1'/option logger '0'/g" "$lucky_conf"
    fi

    local version
    version=$(find "$BASE_PATH/assets" -name "lucky_*.tar.gz" -printf "%f\n" | head -n 1 | sed -n 's/^lucky_\(.*\)_Linux.*$/\1/p')
    if [ -z "$version" ]; then
        echo "Warning: 未找到 lucky 补丁文件，跳过更新。" >&2
        return 0
    fi

    local makefile_path="$(get_custom_feed_worktree_dir)/lucky/Makefile"
    if [ ! -f "$makefile_path" ]; then
        echo "Warning: lucky Makefile not found. Skipping." >&2
        return 0
    fi

    echo "正在更新 lucky Makefile..."
    local patch_line="\\t[ -f \$(TOPDIR)/../wrt_core/assets/lucky_${version}_Linux_\$(LUCKY_ARCH)_wanji.tar.gz ] && install -Dm644 \$(TOPDIR)/../wrt_core/assets/lucky_${version}_Linux_\$(LUCKY_ARCH)_wanji.tar.gz \$(DL_DIR)/\$(PKG_SOURCE)"

    if grep -q "Build/Prepare" "$makefile_path"; then
        sed -i "/Build\\/Prepare/a\\$patch_line" "$makefile_path"
        sed -i '/wget/d' "$makefile_path"
        echo "lucky Makefile 更新完成。"
    else
        echo "Warning: lucky Makefile 中未找到 'Build/Prepare'。跳过。" >&2
    fi
}

remove_attendedsysupgrade() {
    find "$BUILD_DIR/feeds/luci/collections" -name "Makefile" | while read -r makefile; do
        if grep -q "luci-app-attendedsysupgrade" "$makefile"; then
            sed -i "/luci-app-attendedsysupgrade/d" "$makefile"
            echo "Removed luci-app-attendedsysupgrade from $makefile"
        fi
    done
}


disable_netwiz_proxy_wakeup() {
    local package_dir="$(get_custom_feed_worktree_dir)/luci-app-netwiz"
    local patch_file="$BASE_PATH/patches/netwiz-no-proxy-wakeup.patch"
    local rpcd="$package_dir/root/usr/libexec/rpcd"
    local patch_args=(--fuzz=0 --no-backup-if-mismatch -d "$package_dir" -p1)

    if [[ ! -f "$rpcd/netwiz" || ! -f "$rpcd/netwiz_dev" || ! -s "$patch_file" ]]; then
        echo "错误：缺少 NetWiz RPC 脚本或代理唤醒补丁：$rpcd、$patch_file" >&2
        return 1
    fi

    # 两个入口必须一起匹配，避免上游漂移时只修改其中一个。
    if patch "${patch_args[@]}" --reverse --force --dry-run <"$patch_file" >/dev/null 2>&1; then
        return 0
    fi
    if ! patch "${patch_args[@]}" --forward --batch --dry-run <"$patch_file" ||
        ! patch "${patch_args[@]}" --forward --batch <"$patch_file"; then
        echo "错误：无法移除 NetWiz 代理自动唤醒，请检查上游 netwiz 和 netwiz_dev。" >&2
        return 1
    fi
}

fix_netwiz_permissions() {
    local package_dir="$(get_custom_feed_worktree_dir)/luci-app-netwiz"
    local relative_path
    local executable_files=(
        root/usr/libexec/rpcd/netwiz root/usr/libexec/rpcd/netwiz_dev
        root/usr/libexec/netwiz-autodetect.sh root/usr/libexec/netwiz-monitor-loop.sh
        root/etc/init.d/netwiz-monitor root/etc/init.d/netwiz-recovery
        root/etc/init.d/netwiz-watchdog root/etc/hotplug.d/dhcp/99-netwiz-guard
    )

    for relative_path in "${executable_files[@]}"; do
        if [ ! -f "$package_dir/$relative_path" ]; then
            echo "错误：luci-app-netwiz 执行文件不存在：$package_dir/$relative_path" >&2
            return 1
        fi
        if ! chmod 755 "$package_dir/$relative_path"; then
            echo "错误：无法设置 luci-app-netwiz 执行权限：$package_dir/$relative_path" >&2
            return 1
        fi
    done
}

update_oaf_deconfig() {
    local package_dir="$(get_custom_feed_worktree_dir)/open-app-filter"
    local patch_file="$BASE_PATH/patches/oaf-default-off.patch"
    local patch_args=(--fuzz=0 -d "$package_dir" -p1)

    if [[ ! -f "$package_dir/files/appfilter.init" || ! -f "$patch_file" ]]; then
        echo "错误：缺少 OAF 启动脚本或默认关闭补丁：$package_dir/files/appfilter.init、$patch_file" >&2
        return 1
    fi

    # 仅在默认关闭修改已生效时跳过；上游结构变化时不允许静默开启 OAF。
    # 注意：只改默认 enable=0，oafd 必须常驻启动，否则 LuCI 全部 ubus 接口
    # 无响应（Key 保存、特征库更新、设置加载都会失败），且页面开关也走 ubus
    # 无法自救。过滤是否生效由 daemon 按 enable 标志控制。
    if patch "${patch_args[@]}" --reverse --force --dry-run <"$patch_file" >/dev/null 2>&1; then
        return 0
    fi
    if ! patch "${patch_args[@]}" --forward --batch --dry-run <"$patch_file" ||
        ! patch "${patch_args[@]}" --forward --batch <"$patch_file"; then
        echo "错误：无法应用 OAF 默认关闭补丁，请检查上游 appfilter.init。" >&2
        return 1
    fi
}

fix_compile_coremark() {
    local file="$BUILD_DIR/feeds/packages/utils/coremark/Makefile"
    if [ -d "$(dirname "$file")" ] && [ -f "$file" ]; then
        sed -i 's/mkdir \$/mkdir -p \$/g' "$file"
    fi
}

fix_rust_compile_error() {
    local rust_makefile="$BUILD_DIR/feeds/packages/lang/rust/Makefile"
    if [ ! -f "$rust_makefile" ]; then
        # immortalwrt/packages 已移除 lang/rust（3a9f8b5，Rust 移入构建系统），
        # 但 quickfile 等包仍 include feeds/packages/lang/rust/rust-package.mk，
        # 且源码包无 vendor、无法直接切新离线 cargo。恢复删除前一版 pinned 同步。
        local rust_pin="54a8cd9fc5496dc330ee8c080c486e6cb498d229"
        local tmp_dir
        tmp_dir=$(mktemp -d) || return 1
        echo "feeds/packages/lang/rust 缺失，正在恢复 pinned 版 ($rust_pin)..."
        if ! git_retry clone --depth 1 --filter=blob:none --sparse \
                https://github.com/immortalwrt/packages.git "$tmp_dir" ||
           ! git_retry -C "$tmp_dir" fetch --depth 1 origin "$rust_pin" ||
           ! git_retry -C "$tmp_dir" checkout -q "$rust_pin" ||
           ! git_retry -C "$tmp_dir" sparse-checkout set lang/rust; then
            echo "错误：恢复 lang/rust 失败" >&2
            rm -rf "$tmp_dir"
            return 1
        fi
        mkdir -p "$(dirname "$rust_makefile")"
        rm -rf "$(dirname "$rust_makefile")"
        mv "$tmp_dir/lang/rust" "$(dirname "$rust_makefile")"
        rm -rf "$tmp_dir"
        [ -f "$rust_makefile" ] || { echo "错误：lang/rust 恢复后仍缺 Makefile" >&2; return 1; }
    fi

    sed -i 's/download-ci-llvm=true/download-ci-llvm=false/g' "$rust_makefile"

    if [[ "$REPO_URL" == "https://github.com/padavanonly/immortalwrt-mt798x-6.6.git" &&
          "$REPO_BRANCH" == "openwrt-24.10-6.6" ]]; then
        local rust_min_version="1.94.1"
        local rust_package_version
        local lowest_version
        rust_package_version=$(sed -n 's/^PKG_VERSION:=//p' "$rust_makefile")

        if [[ "$rust_package_version" == "1.94.0" ]]; then
            sed -i \
                -e 's/^PKG_VERSION:=1\.94\.0$/PKG_VERSION:=1.94.1/' \
                -e 's/^PKG_HASH:=.*/PKG_HASH:=174fce10ce012317ca995810296d8af199318838180b03d68a853e0f02d4b571/' \
                "$rust_makefile"
            rust_package_version=$(sed -n 's/^PKG_VERSION:=//p' "$rust_makefile")
        fi

        lowest_version=$(printf '%s\n' "$rust_min_version" "$rust_package_version" | sort -V | head -n 1)
        if [[ "$lowest_version" != "$rust_min_version" ]]; then
            echo "错误：padavanonly 源码需要 Rust $rust_min_version 或更新版本，当前 Rust 包版本为 $rust_package_version" >&2
            return 1
        fi
    fi
}

fix_cups_libcups_avahi_depends() {
    local makefile_path="$(get_custom_feed_worktree_dir)/cups/Makefile"

    # Check if file exists
    if [ ! -f "$makefile_path" ]; then
        echo "cups: libcups Makefile not found, skip: $makefile_path"
        return 0
    fi

    # Check if both deps already present within the libcups block only
    if sed -n '/^[[:space:]]*define Package\/libcups[[:space:]]*$/,/^[[:space:]]*endef[[:space:]]*$/p' "$makefile_path" | grep -q "+libavahi-client" && \
       sed -n '/^[[:space:]]*define Package\/libcups[[:space:]]*$/,/^[[:space:]]*endef[[:space:]]*$/p' "$makefile_path" | grep -q "+libavahi"; then
        echo "cups: libcups avahi deps already present, skip"
        return 0
    fi

    # Use scoped sed to modify DEPENDS only within Package/libcups block
    sed -i '/^[[:space:]]*define Package\/libcups[[:space:]]*$/,/^[[:space:]]*endef[[:space:]]*$/ {
        /DEPENDS:=/ s/$/ +libavahi-client +libavahi/
    }' "$makefile_path"

    echo "cups: added missing avahi deps to Package/libcups"
    return 0
}

fix_wechatpush_host_hints() {
    # 新版 LuCI fwtool.addMACOption() 调用 hosts.getMACHints()，要求传入
    # network.getHostHints() 返回的 Hosts 实例；wechatpush 3.6.13 传的是
    # luci-rpc getHostHints 的原始对象，页面报 getMACHints is not a function。
    # custom_feed 与 luci feed 各有一份同名包，两处都打补丁；luci feed
    # 重复份已由 remove_unwanted_packages 删除，此处存在才处理。
    local custom_js="$(get_custom_feed_worktree_dir)/luci-app-wechatpush/htdocs/luci-static/resources/view/wechatpush/config.js"
    local luci_js="./feeds/luci/applications/luci-app-wechatpush/htdocs/luci-static/resources/view/wechatpush/config.js"
    local config_js
    local patched=0

    for config_js in "$custom_js" "$luci_js"; do
        if [ ! -f "$config_js" ]; then
            if [ "$config_js" = "$custom_js" ]; then
                echo "错误：luci-app-wechatpush config.js 不存在：$config_js" >&2
                return 1
            fi
            continue
        fi
        if grep -q "network.getHostHints" "$config_js"; then
            patched=1
            continue
        fi
        if ! grep -q "this.callHostHints()" "$config_js"; then
            echo "错误：wechatpush config.js 结构已变化，无法应用 HostHints 修复，请检查上游：$config_js" >&2
            return 1
        fi
        python3 - "$config_js" <<'PYEOF'
import sys
path = sys.argv[1]
src = open(path, encoding='utf-8').read()
src = src.replace("'require rpc';", "'require rpc';\n'require network';", 1)
old = """\tcallHostHints: rpc.declare({
\t\tobject: 'luci-rpc',
\t\tmethod: 'getHostHints',
\t\texpect: { '': {} }
\t}),

\tload: function () {
\t\treturn Promise.all([
\t\t\tthis.callHostHints()
\t\t]);
\t},"""
new = """\tload: function () {
\t\treturn Promise.all([
\t\t\tL.resolveDefault(network.getHostHints(), { getMACHints: function () { return []; }, getIPHints: function () { return []; } })
\t\t]);
\t},"""
if old not in src:
    sys.exit('wechatpush callHostHints block not found')
open(path, 'w', encoding='utf-8').write(src.replace(old, new, 1))
PYEOF
        if ! grep -q "network.getHostHints" "$config_js"; then
            echo "错误：wechatpush HostHints 修复未生效：$config_js" >&2
            return 1
        fi
        patched=1
    done
    if [ "$patched" -ne 1 ]; then
        echo "错误：wechatpush HostHints 修复未应用到任何 config.js。" >&2
        return 1
    fi
}

verify_wechatpush_host_hints_installed() {
    # feeds install 后复核实际入包的那份 config.js，未修复直接构建失败，
    # 避免同名重复包让未修复版悄悄入固件。package/feeds 下是目录软链
    # （如 custom_feed/luci-app-wechatpush -> feeds/custom_feed/...），
    # find 必须加 -L 跟随软链，否则找不到任何文件误报失败。
    local installed_js found=0
    while IFS= read -r installed_js; do
        [ -f "$installed_js" ] || continue
        found=1
        if ! grep -q "network.getHostHints" "$installed_js" || grep -q "this.callHostHints()" "$installed_js"; then
            echo "错误：入包的 wechatpush config.js 未应用 HostHints 修复：$installed_js" >&2
            return 1
        fi
        echo "wechatpush HostHints 修复已确认入包：$installed_js"
    done <<EOF
$(find -L ./package/feeds -path '*/luci-app-wechatpush/htdocs/luci-static/resources/view/wechatpush/config.js' -print 2>/dev/null)
EOF
    if [ "$found" -ne 1 ]; then
        echo "错误：feeds install 后未找到入包的 wechatpush config.js。" >&2
        return 1
    fi
}
