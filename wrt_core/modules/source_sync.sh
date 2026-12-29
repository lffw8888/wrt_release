#!/usr/bin/env bash
# 上游源码与单包仓库同步。

update_golang() {
    if [[ -d ./feeds/packages/lang/golang ]]; then
        echo "正在更新 golang 软件包..."
        \rm -rf ./feeds/packages/lang/golang
        if ! git_retry clone --depth 1 -b "$GOLANG_BRANCH" "$GOLANG_REPO" ./feeds/packages/lang/golang; then
            echo "错误：克隆 golang 仓库 $GOLANG_REPO 失败" >&2
            exit 1
        fi
    fi
}

check_default_settings() {
    local settings_dir="$BUILD_DIR/package/emortal/default-settings"
    if [ -z "$(find "$BUILD_DIR/package" -type d -name "default-settings" -print -quit 2>/dev/null)" ]; then
        echo "在 $BUILD_DIR/package 中未找到 default-settings 目录，正在从 immortalwrt 仓库克隆..."
        local tmp_dir
        tmp_dir=$(mktemp -d)
        if git_retry clone --depth 1 --filter=blob:none --sparse https://github.com/immortalwrt/immortalwrt.git "$tmp_dir"; then
            pushd "$tmp_dir" >/dev/null
            git_retry sparse-checkout set package/emortal/default-settings
            mkdir -p "$(dirname "$settings_dir")"
            mv package/emortal/default-settings "$settings_dir"
            popd >/dev/null
            rm -rf "$tmp_dir"
            echo "default-settings 克隆并移动成功。"
        else
            echo "错误：克隆 immortalwrt 仓库失败" >&2
            rm -rf "$tmp_dir"
            exit 1
        fi
    fi
}

add_ax6600_led() {
    local repo_url="https://github.com/unraveloop/JDC-AX6600-Athena-LED-Controller.git"
    local tmp_dir
    tmp_dir=$(mktemp -d)

    echo "正在添加 athena-led（核心驱动 + LuCI JS 界面）..."
    rm -rf "$BUILD_DIR/package/emortal/athena-led" 2>/dev/null
    rm -rf "$BUILD_DIR/package/emortal/luci-app-athena-led" 2>/dev/null
    # 上游源码自带 package/viking/luci-app-athena-led（单包版，含
    # /etc/config/athena_led 与 /etc/init.d/athena_led），与本地核心包
    # athena-led 同文件冲突，package/install 会报 Error 255，必须删掉。
    rm -rf "$BUILD_DIR/package/viking/luci-app-athena-led" 2>/dev/null

    if ! git_retry clone --depth=1 "$repo_url" "$tmp_dir"; then
        echo "错误：从 $repo_url 克隆 athena-led 仓库失败" >&2
        rm -rf "$tmp_dir"
        exit 1
    fi

    # 安装 athena-led（核心驱动）
    if [ -d "$tmp_dir/athena-led" ]; then
        mkdir -p "$BUILD_DIR/package/emortal/athena-led"
        cp -r "$tmp_dir/athena-led"/* "$BUILD_DIR/package/emortal/athena-led/"
        
        # 修正版本号：仓库代码是 2.5.0，但 release 二进制最新只有 2.4.0
        local mk="$BUILD_DIR/package/emortal/athena-led/Makefile"
        if [ -f "$mk" ]; then
            sed -i 's/PKG_VERSION:=2.5.0/PKG_VERSION:=2.4.0/g' "$mk"
            echo "已修正 athena-led 版本号为 2.4.0（匹配最新 release 二进制）"
        fi
    fi

    # 安装 luci-app-athena-led（JS 界面）
    if [ -d "$tmp_dir/luci-app-athena-led" ]; then
        mkdir -p "$BUILD_DIR/package/emortal/luci-app-athena-led"
        cp -r "$tmp_dir/luci-app-athena-led"/* "$BUILD_DIR/package/emortal/luci-app-athena-led/"
    fi

    if [ ! -f "$BUILD_DIR/package/emortal/athena-led/Makefile" ] || [ ! -f "$BUILD_DIR/package/emortal/luci-app-athena-led/Makefile" ]; then
        echo "错误：本地屏幕插件 athena-led/luci-app-athena-led 未完整添加" >&2
        rm -rf "$tmp_dir"
        exit 1
    fi

    # 状态检测兜底: LuCI 页读 /var/run/athena-led.pid + /proc/<pid>/cmdline
    # 判断运行, rpcd ACL 对这两条路径匹配失效时会误报未运行 (服务实际在跑)。
    # 给 getServiceStatus 加 pidof 兜底并在 ACL 放行 /bin/pidof exec。
    local luci_dir="$BUILD_DIR/package/emortal/luci-app-athena-led"
    if ! python3 - "$luci_dir/htdocs/luci-static/resources/view/athena_led/settings.js" "$luci_dir/root/usr/share/rpcd/acl.d/luci-app-athena-led.json" <<'PYEOF2'
import json,sys
js_path,acl_path=sys.argv[1],sys.argv[2]
s=open(js_path).read()
if 'pidof' not in s:
    old="\t}).catch(function() {\n\t\treturn { running: false };\n\t});\n}"
    new="""\t}).catch(function() {
\t\treturn { running: false };
\t}).then(function(st) {
\t\tif (st.running)
\t\t\treturn st;
\t\treturn fs.exec('/bin/pidof', [ 'athena-led' ]).then(function(res) {
\t\t\tvar pid = ((res && res.stdout) || '').trim().split(/\\s+/)[0];
\t\t\treturn (res && res.code === 0 && /^\\d+$/.test(pid)) ? { running: true, pid: pid } : { running: false };
\t\t}).catch(function() { return { running: false }; });
\t});
}"""
    assert old in s, "settings.js getServiceStatus pattern not found"
    open(js_path,'w').write(s.replace(old,new,1))
acl=json.load(open(acl_path))
acl['luci-app-athena-led']['read'].setdefault('file',{})['/bin/pidof']=['exec']
json.dump(acl,open(acl_path,'w'),indent='\t')
print("athena-led 状态检测 pidof 兜底已打上")
PYEOF2
    then
        echo "错误：athena-led 状态检测补丁失败" >&2
        rm -rf "$tmp_dir"
        exit 1
    fi

    rm -rf "$tmp_dir"
    echo "athena-led 增强版添加完成"
}


update_mwan3_fw4() {
    local mwan3_repo="https://github.com/dl12345/mwan3.git"
    local luci_app_mwan3_repo="https://github.com/dl12345/luci-app-mwan3.git"
    local mwan3_branch="openwrt-25.12"
    local mwan3_dir="$BUILD_DIR/feeds/packages/net/mwan3"
    local luci_app_mwan3_dir="$BUILD_DIR/feeds/luci/applications/luci-app-mwan3"

    echo "正在更新 mwan3 fw4 适配版本..."
    mkdir -p "$(dirname "$mwan3_dir")" "$(dirname "$luci_app_mwan3_dir")"
    rm -rf "$mwan3_dir" "$luci_app_mwan3_dir"

    if ! git_retry clone --depth 1 -b "$mwan3_branch" "$mwan3_repo" "$mwan3_dir"; then
        echo "错误：从 $mwan3_repo 克隆 mwan3 仓库失败" >&2
        exit 1
    fi

    echo "正在更新 luci-app-mwan3 fw4 适配版本..."
    if ! git_retry clone --depth 1 -b "$mwan3_branch" "$luci_app_mwan3_repo" "$luci_app_mwan3_dir"; then
        echo "错误：从 $luci_app_mwan3_repo 克隆 luci-app-mwan3 仓库失败" >&2
        exit 1
    fi
}

update_diskman() {
    local path="$BUILD_DIR/feeds/luci/applications/luci-app-diskman"
    local repo_url="https://github.com/lisaac/luci-app-diskman.git"
    if [ -d "$path" ]; then
        echo "正在更新 diskman..."
        cd "$BUILD_DIR/feeds/luci/applications" || return
        \rm -rf "luci-app-diskman"

        if ! git_retry clone --filter=blob:none --no-checkout "$repo_url" diskman; then
            echo "错误：从 $repo_url 克隆 diskman 仓库失败" >&2
            exit 1
        fi
        cd diskman || return

        git_retry sparse-checkout init --cone
        git_retry sparse-checkout set applications/luci-app-diskman || return

        git_retry checkout --quiet

        mv applications/luci-app-diskman ../luci-app-diskman || return
        cd .. || return
        \rm -rf diskman
        cd "$BUILD_DIR"

        sed -i 's/fs-ntfs /fs-ntfs3 /g' "$path/Makefile"
        sed -i '/ntfs-3g-utils /d' "$path/Makefile"
    fi
}



add_quickfile() {
    local repo_url="https://github.com/sbwml/luci-app-quickfile.git"
    local target_dir="$BUILD_DIR/package/emortal/quickfile"
    if [ -d "$target_dir" ]; then
        rm -rf "$target_dir"
    fi
    echo "正在添加 luci-app-quickfile..."
    if ! git_retry clone --depth 1 "$repo_url" "$target_dir"; then
        echo "错误：从 $repo_url 克隆 luci-app-quickfile 仓库失败" >&2
        exit 1
    fi

    local makefile_path="$target_dir/quickfile/Makefile"
    if [ -f "$makefile_path" ]; then
        sed -i '/\t\$(INSTALL_BIN) \$(PKG_BUILD_DIR)\/quickfile-\$(ARCH_PACKAGES)/c\
\tif [ "\$(ARCH_PACKAGES)" = "x86_64" ]; then \\\
\t\t\$(INSTALL_BIN) \$(PKG_BUILD_DIR)\/quickfile-x86_64 \$(1)\/usr\/bin\/quickfile; \\\
\telse \\\
\t\t\$(INSTALL_BIN) \$(PKG_BUILD_DIR)\/quickfile-aarch64_generic \$(1)\/usr\/bin\/quickfile; \\\
\tfi' "$makefile_path"
    fi
}

fix_miniupnpd() {
    local miniupnpd_dir="$BUILD_DIR/feeds/packages/net/miniupnpd"
    local patch_file="999-change-default-leaseduration.patch"
    local upstream_repo="https://github.com/immortalwrt/packages.git"
    local upstream_branch="openwrt-25.12"

    if [ -d "$miniupnpd_dir" ] && [ -f "$BASE_PATH/patches/$patch_file" ]; then
        if ! sync_sparse_packages_to_feed_dir \
            "$upstream_repo" \
            "$upstream_branch" \
            "$BUILD_DIR/feeds/packages" \
            "immortalwrt/packages" \
            "net/miniupnpd"; then
            echo "错误：同步 miniupnpd 到 $upstream_branch 分支失败" >&2
            return 1
        fi

        install -Dm644 "$BASE_PATH/patches/$patch_file" "$miniupnpd_dir/patches/$patch_file"
    fi
}

update_pbr() {
    local pbr_dir="$BUILD_DIR/feeds/packages/net/pbr"
    local luci_pbr_dir="$BUILD_DIR/feeds/luci/applications/luci-app-pbr"
    local pbr_repo="https://github.com/openwrt/packages.git"
    local luci_repo="https://github.com/openwrt/luci.git"
    local upstream_branch="master"

    if [ ! -d "$pbr_dir" ] && [ ! -d "$luci_pbr_dir" ]; then
        return 0
    fi

    echo "正在成对同步上游 OpenWrt master 最新快照版 PBR 与 LuCI 界面..."
    if ! sync_sparse_packages_to_feed_dir \
        "$pbr_repo" \
        "$upstream_branch" \
        "$BUILD_DIR/feeds/packages" \
        "openwrt/packages" \
        "net/pbr"; then
        echo "错误：同步 pbr 到 $upstream_branch 分支失败" >&2
        return 1
    fi

    if ! sync_sparse_packages_to_feed_dir \
        "$luci_repo" \
        "$upstream_branch" \
        "$BUILD_DIR/feeds/luci" \
        "openwrt/luci" \
        "applications/luci-app-pbr"; then
        echo "错误：同步 luci-app-pbr 到 $upstream_branch 分支失败" >&2
        return 1
    fi
}
