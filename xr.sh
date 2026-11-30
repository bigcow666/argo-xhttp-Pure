#!/bin/sh

# ================= XPadding Obfs & ECH 默认参数区 =================
DEFAULT_XPADDING_BYTES="100-1000"
DEFAULT_XPADDING_PLACEMENT="header"
DEFAULT_XPADDING_HEADER="Cow-App-Context"
DEFAULT_XPADDING_KEY="cow_utm_content"
DEFAULT_XPADDING_METHOD="tokenish"
DEFAULT_ECH_CONFIG="cloudflare-ech.com+https://223.5.5.5/dns-query"
# ==================================================================

GITHUB_HOME="https://github.com/bigcow666"
XR_URL="https://raw.githubusercontent.com/bigcow666/argo-xhttp-Pure/main/xr.sh"
INSTALL_URL="https://raw.githubusercontent.com/bigcow666/argo-xhttp-Pure/main/argo-xhttp-install.sh"
PERSIST_DIR="/etc/argo-xhttp"
XRAY_CONF="/usr/local/etc/xray/config.json"
OBFS_CONF_FILE="${PERSIST_DIR}/obfs.conf"
OBFS_EN_LEGACY="${PERSIST_DIR}/obfs_enable"
MODE_FILE="${PERSIST_DIR}/mode"
XHTTP_MODE_FILE="${PERSIST_DIR}/xhttp_mode"
ARGO_PORT_FILE="${PERSIST_DIR}/argo_port"
ECH_CONF_FILE="${PERSIST_DIR}/ech.conf"
ADDR_FILE="${PERSIST_DIR}/addr"
DOMAIN_FILE="${PERSIST_DIR}/domain"
TOKEN_FILE="${PERSIST_DIR}/token"

# 每次启动自动静默更新覆盖 /usr/local/bin/xr（带超时防卡死，有新版自动重载）
if [ "${XR_UPDATED:-0}" != "1" ]; then
    mkdir -p /usr/local/bin
    TMP_XR="/usr/local/bin/xr.tmp"
    if command -v curl >/dev/null 2>&1; then
        curl -fsSL --connect-timeout 3 --max-time 5 "$XR_URL" -o "$TMP_XR" 2>/dev/null || true
    elif command -v wget >/dev/null 2>&1; then
        wget -qT 5 -O "$TMP_XR" "$XR_URL" 2>/dev/null || true
    fi
    if [ -s "$TMP_XR" ] && grep -q "argo-xhttp-Pure" "$TMP_XR" 2>/dev/null; then
        if [ ! -f /usr/local/bin/xr ] || ! cmp -s "$TMP_XR" /usr/local/bin/xr; then
            mv -f "$TMP_XR" /usr/local/bin/xr
            chmod +x /usr/local/bin/xr
            XR_UPDATED=1 exec /usr/local/bin/xr
        else
            rm -f "$TMP_XR"
        fi
    else
        rm -f "$TMP_XR"
    fi
fi

# 退出时高亮提示快捷命令（无论选 0 退出还是 Ctrl+C 都会触发）
trap 'printf "\n\033[1;32m💡 随时在终端输入 \033[1;33mxr\033[1;32m 即可再次打开本脚本设置！\033[0m\n\n"' EXIT
trap 'exit 0' INT

is_alive() {
    ps -eo stat,comm 2>/dev/null | awk -v p="$1" '$1 !~ /Z/ && $2 == p {found=1} END {exit !found}'
}

url_encode() {
    printf "%s" "$1" | sed \
        -e 's/%/%25/g' \
        -e 's/ /%20/g' \
        -e 's/"/%22/g' \
        -e 's/{/%7B/g' \
        -e 's/}/%7D/g' \
        -e 's/:/%3A/g' \
        -e 's/,/%2C/g' \
        -e 's/\[/%5B/g' \
        -e 's/\]/%5D/g' \
        -e 's/\//%2F/g' \
        -e 's/+/%2B/g' \
        -e 's/=/%3D/g' \
        -e 's/&/%26/g' \
        -e 's/?/%3F/g' \
        -e 's/#/%23/g'
}

# 读取真实可用内存 MB（魔改容器读不到 cgroup 强制按最低档兜底）
get_real_mem_mb() {
    MEM_KB=$(awk '/^MemTotal:/ {print $2}' /proc/meminfo 2>/dev/null)
    if ! echo "$MEM_KB" | grep -qE '^[0-9]+$' || [ "$MEM_KB" -le 0 ]; then
        printf "128"
        return
    fi
    MEM_MB=$(( MEM_KB / 1024 ))

    CG_BYTES=""
    if [ -r /sys/fs/cgroup/memory.max ]; then
        CG_BYTES=$(cat /sys/fs/cgroup/memory.max 2>/dev/null)
    elif [ -r /sys/fs/cgroup/memory/memory.limit_in_bytes ]; then
        CG_BYTES=$(cat /sys/fs/cgroup/memory/memory.limit_in_bytes 2>/dev/null)
    fi

    if echo "$CG_BYTES" | grep -qE '^[0-9]+$' && [ "${#CG_BYTES}" -le 12 ]; then
        CG_MB=$(( CG_BYTES / 1024 / 1024 ))
        if [ "$CG_MB" -gt 0 ]; then
            [ "$CG_MB" -lt "$MEM_MB" ] && MEM_MB="$CG_MB"
            printf "%s" "$MEM_MB"
            return
        fi
    fi

    if [ -f /.dockerenv ] || \
       ( [ -r /proc/1/environ ] && tr '\0' '\n' < /proc/1/environ 2>/dev/null | grep -qE '^container=(lxc|docker|podman)' ) || \
       grep -qiE 'lxc|docker|kubepods|containerd' /proc/1/cgroup 2>/dev/null; then
        printf "128"
        return
    fi

    printf "%s" "$MEM_MB"
}

detect_mem_profile() {
    REAL_MEM_MB=$(get_real_mem_mb)
    if [ "$REAL_MEM_MB" -le 256 ]; then
        MEM_TIER="极小鸡 (≤256MB)"
        HA_CONN="1"
        CF_MEM="30MiB"
        XRAY_MEM="35MiB"
        GOGC_VAL="20"
    elif [ "$REAL_MEM_MB" -le 512 ]; then
        MEM_TIER="小内存 (257-512MB)"
        HA_CONN="2"
        CF_MEM="64MiB"
        XRAY_MEM="80MiB"
        GOGC_VAL="40"
    else
        MEM_TIER="标准机 (>512MB)"
        HA_CONN="4"
        CF_MEM="128MiB"
        XRAY_MEM="256MiB"
        GOGC_VAL="100"
    fi
}

load_obfs_conf() {
    OBFS_ENABLE="1"
    XPADDING_BYTES="$DEFAULT_XPADDING_BYTES"
    XPADDING_PLACEMENT="$DEFAULT_XPADDING_PLACEMENT"
    XPADDING_HEADER="$DEFAULT_XPADDING_HEADER"
    XPADDING_KEY="$DEFAULT_XPADDING_KEY"
    XPADDING_METHOD="$DEFAULT_XPADDING_METHOD"
    LEGACY_DETECTED="0"

    if [ -f "$OBFS_CONF_FILE" ]; then
        . "$OBFS_CONF_FILE"
    else
        LEGACY_DETECTED="1"
        if [ -f "$XRAY_CONF" ]; then
            if grep -q '"xPaddingObfsMode": true' "$XRAY_CONF" 2>/dev/null; then
                OBFS_ENABLE="1"
            else
                OBFS_ENABLE="0"
            fi
            C_BYTES=$(grep '"xPaddingBytes":' "$XRAY_CONF" 2>/dev/null | head -n 1 | sed -E 's/.*"xPaddingBytes":[[:space:]]*"([^"]+)".*/\1/')
            C_PLACE=$(grep '"xPaddingPlacement":' "$XRAY_CONF" 2>/dev/null | head -n 1 | sed -E 's/.*"xPaddingPlacement":[[:space:]]*"([^"]+)".*/\1/')
            C_HDR=$(grep '"xPaddingHeader":' "$XRAY_CONF" 2>/dev/null | head -n 1 | sed -E 's/.*"xPaddingHeader":[[:space:]]*"([^"]+)".*/\1/')
            C_KEY=$(grep '"xPaddingKey":' "$XRAY_CONF" 2>/dev/null | head -n 1 | sed -E 's/.*"xPaddingKey":[[:space:]]*"([^"]+)".*/\1/')
            C_METH=$(grep '"xPaddingMethod":' "$XRAY_CONF" 2>/dev/null | head -n 1 | sed -E 's/.*"xPaddingMethod":[[:space:]]*"([^"]+)".*/\1/')
            [ -n "$C_BYTES" ] && XPADDING_BYTES="$C_BYTES"
            [ -n "$C_PLACE" ] && XPADDING_PLACEMENT="$C_PLACE"
            [ -n "$C_HDR" ] && XPADDING_HEADER="$C_HDR"
            [ -n "$C_KEY" ] && XPADDING_KEY="$C_KEY"
            [ -n "$C_METH" ] && XPADDING_METHOD="$C_METH"
        elif [ -f "$OBFS_EN_LEGACY" ]; then
            OBFS_ENABLE=$(cat "$OBFS_EN_LEGACY" 2>/dev/null || echo "1")
        fi
    fi

    [ -z "$OBFS_ENABLE" ] && OBFS_ENABLE="1"
    [ -z "$XPADDING_BYTES" ] && XPADDING_BYTES="$DEFAULT_XPADDING_BYTES"
    [ -z "$XPADDING_PLACEMENT" ] && XPADDING_PLACEMENT="$DEFAULT_XPADDING_PLACEMENT"
    [ -z "$XPADDING_HEADER" ] && XPADDING_HEADER="$DEFAULT_XPADDING_HEADER"
    [ -z "$XPADDING_KEY" ] && XPADDING_KEY="$DEFAULT_XPADDING_KEY"
    [ -z "$XPADDING_METHOD" ] && XPADDING_METHOD="$DEFAULT_XPADDING_METHOD"
}

save_obfs_conf() {
    mkdir -p "$PERSIST_DIR"
    cat << OBFS_EOF > "$OBFS_CONF_FILE"
OBFS_ENABLE="${OBFS_ENABLE}"
XPADDING_BYTES="${XPADDING_BYTES}"
XPADDING_PLACEMENT="${XPADDING_PLACEMENT}"
XPADDING_HEADER="${XPADDING_HEADER}"
XPADDING_KEY="${XPADDING_KEY}"
XPADDING_METHOD="${XPADDING_METHOD}"
OBFS_EOF
    rm -f "$OBFS_EN_LEGACY"
}

load_ech_conf() {
    ECH_ENABLE="1"
    ECH_CONFIG="$DEFAULT_ECH_CONFIG"
    if [ -f "$ECH_CONF_FILE" ]; then
        . "$ECH_CONF_FILE"
    elif [ -f "${PERSIST_DIR}/vless.link" ] && ! grep -q 'ech=' "${PERSIST_DIR}/vless.link" 2>/dev/null; then
        ECH_ENABLE="0"
    fi
    [ -z "$ECH_ENABLE" ] && ECH_ENABLE="1"
    [ -z "$ECH_CONFIG" ] && ECH_CONFIG="$DEFAULT_ECH_CONFIG"
}

save_ech_conf() {
    mkdir -p "$PERSIST_DIR"
    cat << ECH_EOF > "$ECH_CONF_FILE"
ECH_ENABLE="${ECH_ENABLE}"
ECH_CONFIG="${ECH_CONFIG}"
ECH_EOF
}

get_obfs_summary() {
    if [ "$OBFS_ENABLE" = "1" ]; then
        if [ "$XPADDING_PLACEMENT" = "cookie" ] || [ "$XPADDING_PLACEMENT" = "query" ]; then
            echo "开启 (${XPADDING_PLACEMENT} / ${XPADDING_KEY} / ${XPADDING_METHOD})"
        else
            echo "开启 (${XPADDING_PLACEMENT} / ${XPADDING_HEADER} / ${XPADDING_METHOD})"
        fi
    else
        echo "关闭 (默认 xPaddingBytes)"
    fi
}

get_tunnel_mode() {
    if [ -s "$MODE_FILE" ]; then
        cat "$MODE_FILE"
    else
        echo "1"
    fi
}

get_xhttp_mode() {
    if [ -s "$XHTTP_MODE_FILE" ]; then
        cat "$XHTTP_MODE_FILE"
    elif [ -f "${PERSIST_DIR}/vless.link" ]; then
        grep -oE 'mode=[^&#]+' "${PERSIST_DIR}/vless.link" | head -n 1 | cut -d= -f2 || echo "packet-up"
    else
        echo "stream-one"
    fi
}

pause_return() {
    echo ""
    echo "--------------------------------------------------"
    printf "按 [回车] 返回主菜单，或输入 [0] 退出: "
    read -r NEXT_ACT < /dev/tty
    [ "$NEXT_ACT" = "0" ] && exit 0
}

restart_xray() {
    detect_mem_profile
    if command -v rc-service >/dev/null 2>&1 && [ -f /etc/init.d/xray ]; then
        rc-service xray restart >/dev/null 2>&1
    elif command -v systemctl >/dev/null 2>&1 && [ -d /run/systemd/system ]; then
        systemctl restart xray >/dev/null 2>&1
    else
        killall -9 xray >/dev/null 2>&1 || true
        GOMEMLIMIT="${XRAY_MEM}" GOGC="${GOGC_VAL}" nohup /usr/local/bin/xray run -c "$XRAY_CONF" >/dev/null 2>&1 &
    fi
}

apply_cloudflared_service() {
    detect_mem_profile
    CF_RUN_ARGS="$1"
    CF_BIN=$(command -v cloudflared || echo "/usr/local/bin/cloudflared")

    if command -v rc-service >/dev/null 2>&1; then
        rc-service cloudflared stop >/dev/null 2>&1 || true
        rc-service cloudflared zap >/dev/null 2>&1 || true
    fi
    if command -v systemctl >/dev/null 2>&1; then
        systemctl stop cloudflared >/dev/null 2>&1 || true
    fi
    killall -9 cloudflared >/dev/null 2>&1 || true
    rm -f /run/cloudflared.pid /run/openrc/started/cloudflared

    if command -v rc-service >/dev/null 2>&1 && [ -d /etc/init.d ]; then
        mkdir -p /run/openrc
        touch /run/openrc/softlevel
        cat << OPENRC_CF > /etc/init.d/cloudflared
#!/sbin/openrc-run
name="cloudflared"
command="${CF_BIN}"
command_args="${CF_RUN_ARGS}"
command_background="yes"
pidfile="/run/cloudflared.pid"
rc_ulimit="-n 65535"

export GOMEMLIMIT=${CF_MEM}
export GOGC=${GOGC_VAL}

depend() { need net; }
OPENRC_CF
        chmod +x /etc/init.d/cloudflared
        rc-service cloudflared start >/dev/null 2>&1 || true
    elif command -v systemctl >/dev/null 2>&1 && [ -d /run/systemd/system ]; then
        cat << SYS_CF > /etc/systemd/system/cloudflared.service
[Unit]
Description=Cloudflare Argo Tunnel (Adaptive HA=${HA_CONN})
After=network.target

[Service]
Type=simple
LimitNOFILE=65535
Environment="GOMEMLIMIT=${CF_MEM}"
Environment="GOGC=${GOGC_VAL}"
ExecStart=${CF_BIN} ${CF_RUN_ARGS}
Restart=on-failure
RestartSec=5

[Install]
WantedBy=multi-user.target
SYS_CF
        systemctl daemon-reload
        systemctl start cloudflared >/dev/null 2>&1 || true
    fi

    sleep 2
    if ! is_alive "cloudflared"; then
        GOMEMLIMIT="${CF_MEM}" GOGC="${GOGC_VAL}" nohup ${CF_BIN} ${CF_RUN_ARGS} >/dev/null 2>&1 &
        sleep 1
    fi
}

install_node() {
clear 2>/dev/null || true
echo "=================================================="
echo " [1] 安装 / 重新配置节点 (交互式)"
echo "=================================================="
if [ -f "$XRAY_CONF" ]; then
printf "⚠️ 检测到本机已安装节点，确认要重新运行安装脚本吗？[y/N] (回车取消): "
read -r INS_CONFIRM < /dev/tty
if [ "$INS_CONFIRM" != "y" ] && [ "$INS_CONFIRM" != "Y" ]; then
echo "已取消操作。"
return
fi
fi

echo ">>> 正在拉取并运行安装脚本..."
if command -v wget >/dev/null 2>&1; then
wget -qO- "$INSTALL_URL" | sh
else
curl -fsSL "$INSTALL_URL" | sh
fi
}

auto_update_node() {
clear 2>/dev/null || true
echo "=================================================="
echo " [2] 一键更新并应用最新安装脚本 (免回车)"
echo "=================================================="
if [ ! -f "${PERSIST_DIR}/uuid" ] && [ ! -f "$XRAY_CONF" ]; then
echo "❌ 未检测到已有节点配置，请先执行 [1] 完成首次安装。"
return
fi

echo ">>> 正在拉取最新安装脚本并自动沿用全部配置重新部署..."
if command -v wget >/dev/null 2>&1; then
wget -qO- "$INSTALL_URL" | AUTO_UPDATE=1 sh
else
curl -fsSL "$INSTALL_URL" | AUTO_UPDATE=1 sh
fi
}

show_links() {
detect_mem_profile
load_obfs_conf
load_ech_conf
CUR_TUNNEL_MODE=$(get_tunnel_mode)
CUR_XHTTP_MODE=$(get_xhttp_mode)
X_STAT="❌ 未运行"; is_alive "xray" && X_STAT="✅ 运行中"
C_STAT="❌ 未运行"; is_alive "cloudflared" && C_STAT="✅ 运行中"
T_STAT="固定隧道"; [ "$CUR_TUNNEL_MODE" = "2" ] && T_STAT="临时隧道 (仅支持 packet-up)"

echo "Xray 状态: ${X_STAT}"
echo "Cloudflared 状态: ${C_STAT}"
echo "内存自适应档位: ${REAL_MEM_MB}MB -> ${MEM_TIER} (HA=${HA_CONN})"
echo "Argo 隧道模式: ${T_STAT}"
echo "Argo XHTTP 模式: ${CUR_XHTTP_MODE}"
echo "ECH 状态: $([ "$ECH_ENABLE" = "1" ] && echo "开启 (${ECH_CONFIG})" || echo "关闭")"
echo "XPadding Obfs: $(get_obfs_summary)"
if [ "$LEGACY_DETECTED" = "1" ] && [ -f "$XRAY_CONF" ]; then
printf "\033[1;33mℹ️ 检测到旧版配置，可执行 [2] 一键静默更新升级。\033[0m\n"
fi

if [ -f "${PERSIST_DIR}/uuid" ]; then
echo "当前 UUID: $(cat "${PERSIST_DIR}/uuid")"
fi
if [ -f "${PERSIST_DIR}/path" ]; then
echo "当前 Path: $(cat "${PERSIST_DIR}/path")"
fi
echo "--------------------------------------------------"

FOUND=0
if [ -f "${PERSIST_DIR}/vless.link" ]; then
echo ""
cat "${PERSIST_DIR}/vless.link"
echo ""
FOUND=1
fi
if [ -f "${PERSIST_DIR}/socks.link" ]; then
echo ""
cat "${PERSIST_DIR}/socks.link"
echo ""
FOUND=1
fi
if [ -f "${PERSIST_DIR}/reality.link" ]; then
echo ""
cat "${PERSIST_DIR}/reality.link"
echo ""
FOUND=1
fi

if [ "$FOUND" -eq 0]; then
echo "⚠️ 未找到节点链接文件，请先执行 [1] 安装节点。"
fi
}

view_nodes() {
clear 2>/dev/null || true
echo "=================================================="
echo " [3] 当前节点链接与状态"
echo "=================================================="
show_links
}

change_uuid_path() {
    clear 2>/dev/null || true
    echo "=================================================="
    echo "             [4] 更换随机 UUID 和 Path"
    echo "=================================================="
    if [ ! -f "$XRAY_CONF" ] || [ ! -f "${PERSIST_DIR}/uuid" ] || [ ! -f "${PERSIST_DIR}/path" ]; then
        echo "❌ 未检测到已安装的节点配置，请先执行 [1] 安装节点。"
        return
    fi

    OLD_UUID=$(cat "${PERSIST_DIR}/uuid")
    OLD_PATH=$(cat "${PERSIST_DIR}/path")
    echo "当前 UUID : ${OLD_UUID}"
    echo "当前 Path : ${OLD_PATH}"
    echo "--------------------------------------------------"
    printf "⚠️ 确认更换为新的随机 UUID 和 Path？（旧节点将失效）[y/N] (回车取消): "
    read -r CHG_CONFIRM < /dev/tty
    if [ "$CHG_CONFIRM" != "y" ] && [ "$CHG_CONFIRM" != "Y" ]; then
        echo "已取消更换。"
        return
    fi

    NEW_UUID=$(/usr/local/bin/xray uuid)
    NEW_PATH="/$(openssl rand -hex 6)"

    if [ -z "$NEW_UUID" ] || [ -z "$NEW_PATH" ]; then
        echo "❌ 生成新 UUID 或 Path 失败，请检查 xray 和 openssl。"
        return
    fi

    OLD_ENC_PATH="%2F$(echo "$OLD_PATH" | sed 's/^\///')"
    NEW_ENC_PATH="%2F$(echo "$NEW_PATH" | sed 's/^\///')"

    printf "%s" "$NEW_UUID" > "${PERSIST_DIR}/uuid"
    printf "%s" "$NEW_PATH" > "${PERSIST_DIR}/path"

    sed -i "s|${OLD_UUID}|${NEW_UUID}|g" "$XRAY_CONF"
    sed -i "s|\"path\": \"${OLD_PATH}\"|\"path\": \"${NEW_PATH}\"|g" "$XRAY_CONF"

    for f in "${PERSIST_DIR}/vless.link" "${PERSIST_DIR}/reality.link"; do
        if [ -f "$f" ]; then
            sed -i "s|${OLD_UUID}|${NEW_UUID}|g" "$f"
            sed -i "s|${OLD_ENC_PATH}|${NEW_ENC_PATH}|g" "$f"
        fi
    done

    restart_xray
    sleep 1

    echo ""
    echo "✅ UUID 与 Path 已更换并重启 Xray 生效！"
    echo "--------------------------------------------------"
    show_links
}

toggle_obfs() {
    clear 2>/dev/null || true
    echo "=================================================="
    echo "       [5] 切换 / 自定义 Argo XPadding Obfs"
    echo "=================================================="
    if [ ! -f "$XRAY_CONF" ] || [ ! -f "${PERSIST_DIR}/vless.link" ]; then
        echo "❌ 未检测到已安装的节点配置，请先执行 [1] 安装节点。"
        return
    fi

    load_obfs_conf
    if [ "$XPADDING_PLACEMENT" = "cookie" ] || [ "$XPADDING_PLACEMENT" = "query" ]; then
        CUR_OBFS_DETAIL="${XPADDING_PLACEMENT} / key=${XPADDING_KEY} / ${XPADDING_METHOD} / bytes=${XPADDING_BYTES}"
    else
        CUR_OBFS_DETAIL="${XPADDING_PLACEMENT} / header=${XPADDING_HEADER} / ${XPADDING_METHOD} / bytes=${XPADDING_BYTES}"
    fi
    echo "当前状态: $(get_obfs_summary)"
    echo "已有参数: ${CUR_OBFS_DETAIL}"
    echo "--------------------------------------------------"
    echo "  [1] 开启并使用已有配置 (默认)"
    echo "  [2] 开启并恢复默认参数 (${DEFAULT_XPADDING_PLACEMENT} / ${DEFAULT_XPADDING_HEADER} / ${DEFAULT_XPADDING_METHOD})"
    echo "  [3] 开启并使用自定义修改参数"
    echo "  [4] 关闭 Obfs (恢复默认 xPaddingBytes + maxConcurrency: 2-4)"
    echo "  [0] 取消并返回"
    echo "--------------------------------------------------"
    printf "请选择 [0-4] (直接回车默认 [1]): "
    read -r OBFS_OPT < /dev/tty
    OBFS_OPT="${OBFS_OPT:-1}"

    case "$OBFS_OPT" in
        1) OBFS_ENABLE="1" ;;
        2)
            OBFS_ENABLE="1"
            XPADDING_BYTES="$DEFAULT_XPADDING_BYTES"
            XPADDING_PLACEMENT="$DEFAULT_XPADDING_PLACEMENT"
            XPADDING_HEADER="$DEFAULT_XPADDING_HEADER"
            XPADDING_KEY="$DEFAULT_XPADDING_KEY"
            XPADDING_METHOD="$DEFAULT_XPADDING_METHOD"
            ;;
        3)
            OBFS_ENABLE="1"
            printf "请输入 xPaddingBytes (直接回车沿用 [${XPADDING_BYTES}]): "
            read -r IN_OBFS_BYTES < /dev/tty
            [ -n "$IN_OBFS_BYTES" ] && XPADDING_BYTES="$IN_OBFS_BYTES"

            printf "请输入 xPaddingPlacement [header/cookie/query] (直接回车沿用 [${XPADDING_PLACEMENT}]): "
            read -r IN_OBFS_PLACE < /dev/tty
            [ -n "$IN_OBFS_PLACE" ] && XPADDING_PLACEMENT="$IN_OBFS_PLACE"

            if [ "$XPADDING_PLACEMENT" = "cookie" ] || [ "$XPADDING_PLACEMENT" = "query" ]; then
                printf "请输入 xPaddingKey (直接回车沿用 [${XPADDING_KEY}]): "
                read -r IN_OBFS_KEY < /dev/tty
                [ -n "$IN_OBFS_KEY" ] && XPADDING_KEY="$IN_OBFS_KEY"
            else
                printf "请输入 xPaddingHeader (直接回车沿用 [${XPADDING_HEADER}]): "
                read -r IN_OBFS_HDR < /dev/tty
                [ -n "$IN_OBFS_HDR" ] && XPADDING_HEADER="$IN_OBFS_HDR"
            fi

            printf "请输入 xPaddingMethod [tokenish/repeat-x] (直接回车沿用 [${XPADDING_METHOD}]): "
            read -r IN_OBFS_METH < /dev/tty
            [ -n "$IN_OBFS_METH" ] && XPADDING_METHOD="$IN_OBFS_METH"
            ;;
        4) OBFS_ENABLE="0" ;;
        0) echo "已取消操作。"; return ;;
        *) echo "❌ 无效输入，已取消操作。"; return ;;
    esac

    save_obfs_conf

    HAS_XPAD="0"
    grep -q '"xPaddingBytes":' "$XRAY_CONF" 2>/dev/null && HAS_XPAD="1"

    TMP_CONF="${XRAY_CONF}.tmp"
    awk -v enable="$OBFS_ENABLE" \
        -v has_xpad="$HAS_XPAD" \
        -v bytes="$XPADDING_BYTES" \
        -v header="$XPADDING_HEADER" \
        -v key="$XPADDING_KEY" \
        -v placement="$XPADDING_PLACEMENT" \
        -v method="$XPADDING_METHOD" '
        function print_xpad() {
            if (enable == "1") {
                printf "          \"xPaddingBytes\": \"%s\",\n", bytes
                printf "          \"xPaddingObfsMode\": true,\n"
                if (placement == "cookie" || placement == "query") {
                    printf "          \"xPaddingKey\": \"%s\",\n", key
                } else {
                    printf "          \"xPaddingHeader\": \"%s\",\n", header
                }
                printf "          \"xPaddingPlacement\": \"%s\",\n", placement
                printf "          \"xPaddingMethod\": \"%s\"\n", method
            } else {
                printf "          \"xPaddingBytes\": \"%s\"\n", bytes
            }
        }
        /"xPaddingObfsMode":|"xPaddingKey":|"xPaddingHeader":|"xPaddingPlacement":|"xPaddingMethod":/ { next }
        /"xPaddingBytes":/ {
            print_xpad()
            next
        }
        has_xpad == "0" && !inserted && /"mode":[[:space:]]*"(packet-up|auto)"/ {
            print
            print_xpad()
            inserted = 1
            next
        }
        { print }
    ' "$XRAY_CONF" > "$TMP_CONF" && mv -f "$TMP_CONF" "$XRAY_CONF"

    if [ "$OBFS_ENABLE" = "1" ]; then
        if [ "$XPADDING_PLACEMENT" = "cookie" ] || [ "$XPADDING_PLACEMENT" = "query" ]; then
            OBFS_EXTRA_FIELDS="\"xPaddingObfsMode\":true,\"xPaddingKey\":\"${XPADDING_KEY}\",\"xPaddingPlacement\":\"${XPADDING_PLACEMENT}\",\"xPaddingMethod\":\"${XPADDING_METHOD}\""
        else
            OBFS_EXTRA_FIELDS="\"xPaddingObfsMode\":true,\"xPaddingHeader\":\"${XPADDING_HEADER}\",\"xPaddingPlacement\":\"${XPADDING_PLACEMENT}\",\"xPaddingMethod\":\"${XPADDING_METHOD}\""
        fi
        EXTRA_JSON="{\"xPaddingBytes\":\"${XPADDING_BYTES}\",${OBFS_EXTRA_FIELDS},\"xmux\":{\"maxConnections\":\"1-3\",\"hMaxRequestTimes\":\"600-900\",\"hMaxReusableSecs\":\"1800-3000\",\"hKeepAlivePeriod\":-1}}"
    else
        EXTRA_JSON="{\"xPaddingBytes\":\"${XPADDING_BYTES}\",\"xmux\":{\"maxConcurrency\":\"2-4\",\"hMaxRequestTimes\":\"600-900\",\"hMaxReusableSecs\":\"1800-3000\",\"hKeepAlivePeriod\":-1}}"
    fi
    ENC_EXTRA=$(url_encode "$EXTRA_JSON")

    if grep -q 'extra=' "${PERSIST_DIR}/vless.link" 2>/dev/null; then
        sed -i "s|extra=[^#]*|extra=${ENC_EXTRA}|g" "${PERSIST_DIR}/vless.link"
    elif grep -q '#' "${PERSIST_DIR}/vless.link" 2>/dev/null; then
        sed -i "s|#|\\&extra=${ENC_EXTRA}#|g" "${PERSIST_DIR}/vless.link"
    else
        sed -i "s|$|\\&extra=${ENC_EXTRA}|g" "${PERSIST_DIR}/vless.link"
    fi

    restart_xray
    sleep 1

    echo ""
    echo "✅ XPadding Obfs 配置已更新并写入 ${OBFS_CONF_FILE}，Xray 已重启生效！"
    printf "\033[1;33m⚠️  重要提示：您已更改 XPadding Obfs 选项，必须重新导入下方节点链接才能生效！\033[0m\n"
    echo "--------------------------------------------------"
    show_links
}

switch_xhttp_mode() {
clear 2>/dev/null || true
echo "=================================================="
echo " [6] 切换 Argo XHTTP 模式 (stream-one/packet-up)"
echo "=================================================="
if  [ ! -f "${PERSIST_DIR}/vless.link" ]; then
echo "❌ 未检测到节点链接文件，请先执行 [1] 安装节点。"
return
fi

CUR_TUNNEL_MODE=$(get_tunnel_mode)
if [ "$CUR_TUNNEL_MODE" = "2" ]; then
printf "\033[1;33m⚠️ 防呆拦截：当前为，Cloudflare 边缘限制仅支持 packet-up，无法切换为 stream-one！\033[0m\n"
echo "💡 如需使用 stream-one，请先执行 [7] 切换为。"
return
fi

CUR_MODE=$(get_xhttp_mode)
echo "当前模式: ${CUR_MODE}"
echo "--------------------------------------------------"
echo " [1] stream-one (推荐，低延迟单连接双向流，需 H2 回源)"
echo " [2] packet-up (高兼容，上行分包，同样支持 H2 回源)"
echo " [0] 取消并返回"
echo "--------------------------------------------------"
printf "请选择 [0-2]: "
read -r MODE_OPT < /dev/tty
case "$MODE_OPT" in
1) NEW_MODE="stream-one";;
2) NEW_MODE="packet-up";;
0|"") echo "已取消操作。"; return;;
*) echo "❌ 无效输入，已取消操作。"; return;;
esac

printf "%s" "$NEW_MODE" > "$XHTTP_MODE_FILE"
sed -i "s|mode=[^&#]*|mode=${NEW_MODE}|g" "${PERSIST_DIR}/vless.link"
sed -i "s|#Argo-XHTTP-stream-one-|#Argo-XHTTP-${NEW_MODE}-|g; s|#Argo-XHTTP-packet-up-|#Argo-XHTTP-${NEW_MODE}-|g" "${PERSIST_DIR}/vless.link"

echo ""
echo "✅ 已切换为 ${NEW_MODE} 并持久化保存（无需重启服务端），请重新导入下方链接："
echo "--------------------------------------------------"
show_links
}

switch_tunnel_mode() {
clear 2>/dev/null || true
echo "=================================================="
echo " [7] 切换隧道模式 (固定隧道 / 临时隧道)"
echo "=================================================="
if [ ! -f "$XRAY_CONF" ] || [ ! -f "${PERSIST_DIR}/vless.link" ]; then
echo "❌ 未检测到已安装的节点配置，请先执行 [1] 安装节点。"
return
fi

detect_mem_profile
CUR_TUNNEL_MODE=$(get_tunnel_mode)
ARGO_PORT=$(cat "$ARGO_PORT_FILE" 2>/dev/null || echo "8080")
CUR_ADDR=$(cat "$ADDR_FILE" 2>/dev/null || true)
SAVED_DOMAIN=$(cat "$DOMAIN_FILE" 2>/dev/null || true)
SAVED_TOKEN=$(cat "$TOKEN_FILE" 2>/dev/null || true)

echo "当前隧道模式: $([ "$CUR_TUNNEL_MODE" = "2" ] && echo "临时隧道" || echo "固定隧道 (${SAVED_DOMAIN})")"
echo "内存自适应: ${REAL_MEM_MB}MB -> ${MEM_TIER} (HA=${HA_CONN})"
echo "--------------------------------------------------"
echo " [1] 固定隧道 (绑定自有域名，支持 stream-one / packet-up)"
echo " [2] 临时隧道 (免域名，自动申请 trycloudflare.com，强制锁定 packet-up)"
echo " [0] 取消并返回"
echo "--------------------------------------------------"
printf "请选择 [0-2]: "
read -r T_OPT < /dev/tty

USING_CF_TOKEN="0"
case "$T_OPT" in
1)
printf "💡 CF Tunnel 可自行前往 CF 官网设置 Token 及路由，或打开 \033[4;36mhttps://fscarmen.cloudflare.now.cc/\033[0m 获取 JSON Token\n"
if [ -n "$SAVED_DOMAIN" ]; then
printf "请输入固定隧道域名 (直接回车沿用 [${SAVED_DOMAIN}]): "
read -r IN_DOM < /dev/tty
CF_DOMAIN="${IN_DOM:-$SAVED_DOMAIN}"
else
CF_DOMAIN=""
while [ -z "$CF_DOMAIN" ]; do
printf "请输入固定隧道域名 (例如 tunnel.example.com): "
read -r CF_DOMAIN < /dev/tty
done
fi
printf "%s" "$CF_DOMAIN" > "$DOMAIN_FILE"

if [ -n "$SAVED_TOKEN" ]; then
TOK_PREVIEW=$(echo "$SAVED_TOKEN" | cut -c 1-28)
echo "✅ 已有保存凭证: ${TOK_PREVIEW}..."
printf "直接回车沿用现有凭证，或粘贴新 Token / JSON 覆盖: "
read -r IN_TOK < /dev/tty
CF_TOKEN="${IN_TOK:-$SAVED_TOKEN}"
else
CF_TOKEN=""
while [ -z "$CF_TOKEN" ]; do
printf "请输入 Argo 隧道 Token (eyJh...) 或 JSON: "
read -r CF_TOKEN < /dev/tty
done
fi
printf "%s" "$CF_TOKEN" > "$TOKEN_FILE"
printf "1" > "$MODE_FILE"

if echo "$CF_TOKEN" | grep -q '{'; then
printf "%s" "$CF_TOKEN" > "${PERSIST_DIR}/tunnel.json"
TUNNEL_ID=$(echo "$CF_TOKEN" | grep -oE '"TunnelID":[[:space:]]*"[^"]+"' | sed -E 's/.*"([^"]+)"/\1/')
cat << YAML > "${PERSIST_DIR}/config.yml"
tunnel: ${TUNNEL_ID}
credentials-file: ${PERSIST_DIR}/tunnel.json
protocol: http2
ingress:
- hostname: ${CF_DOMAIN}
service: https://127.0.0.1:${ARGO_PORT}
originRequest:
noTLSVerify: true
http2Origin: true
- service: http_status:404
YAML
CF_RUN_ARGS="tunnel --no-autoupdate --protocol http2 --ha-connections ${HA_CONN} --config ${PERSIST_DIR}/config.yml run"
else
USING_CF_TOKEN="1"
rm -f "${PERSIST_DIR}/config.yml" "${PERSIST_DIR}/tunnel.json"
CF_RUN_ARGS="tunnel --no-autoupdate --protocol http2 --ha-connections ${HA_CONN} run --token ${CF_TOKEN}"
fi

echo "⏳ 正在切换并重启 cloudflared (HA=${HA_CONN})..."
apply_cloudflared_service "$CF_RUN_ARGS"
NEW_XHTTP_MODE=$(get_xhttp_mode)
;;
2)
printf "2" > "$MODE_FILE"
NEW_XHTTP_MODE="packet-up"
printf "%s" "$NEW_XHTTP_MODE" > "$XHTTP_MODE_FILE"
echo "ℹ️ 临时隧道仅支持 packet-up，已自动锁定客户端模式为 packet-up。"

rm -f /var/log/cloudflared.log "${PERSIST_DIR}/config.yml" "${PERSIST_DIR}/tunnel.json"
CF_RUN_ARGS="tunnel --no-autoupdate --protocol http2 --ha-connections ${HA_CONN} --url https://127.0.0.1:${ARGO_PORT} --no-tls-verify --http2-origin --logfile /var/log/cloudflared.log"

echo "⏳ 正在切换为临时隧道并等待 Cloudflare 分配域名 (约 3~10 秒)..."
apply_cloudflared_service "$CF_RUN_ARGS"

CF_DOMAIN=""
for i in 1 2 3 4 5 6 7 8 9 10 11 12; do
sleep 1
if [ -f /var/log/cloudflared.log ]; then
CF_DOMAIN=$(grep -oE 'https://[a-zA-Z0-9-]+\.trycloudflare\.com' /var/log/cloudflared.log | head -n 1 | sed 's/https:\/\///' || true)
[ -n "$CF_DOMAIN" ] && break
fi
done
if [ -z "$CF_DOMAIN" ]; then
echo "⚠️ 未能自动获取到临时域名，请检查 /var/log/cloudflared.log！"
return
fi
;;
0|"") echo "已取消操作。"; return;;
*) echo "❌ 无效输入，已取消操作。"; return;;
esac

FINAL_ADDR="${CUR_ADDR:-$CF_DOMAIN}"
sed -i \
-e "s|@[^?]*:443|@${FINAL_ADDR}:443|g" \
-e "s|sni=[^&#]*|sni=${CF_DOMAIN}|g" \
-e "s|host=[^&#]*|host=${CF_DOMAIN}|g" \
-e "s|mode=[^&#]*|mode=${NEW_XHTTP_MODE}|g" \
-e "s|#.*$|#Argo-XHTTP-${NEW_XHTTP_MODE}-${CF_DOMAIN}|g" \
"${PERSIST_DIR}/vless.link"

echo ""
echo "✅ 隧道模式已切换并生效！新域名: ${CF_DOMAIN}"
printf "\033[1;33m⚠️ 回源设置提醒：\033[0m\n"
if [ "$USING_CF_TOKEN" = "1" ]; then
printf "\033[1;33m • 当前为，请务必确认 CF Zero Trust 后台 Service 为 HTTPS (127.0.0.1:${ARGO_PORT})，且已开启 [No TLS Verify] 与 [HTTP2 connection]！\033[0m\n"
elif [ "$T_OPT" = "1" ]; then
printf "\033[1;33m • 当前为，已自动配置 HTTPS (127.0.0.1:${ARGO_PORT}) + noTLSVerify + http2Origin 回源。\033[0m\n"
else
printf "\033[1;33m • 当前为，已自动启用 HTTPS (127.0.0.1:${ARGO_PORT}) + --no-tls-verify + --http2-origin 回源。\033[0m\n"
fi
echo "--------------------------------------------------"
show_links
}

config_ech() {
    clear 2>/dev/null || true
    echo "=================================================="
    echo "            [8] 切换 / 自定义 ECH 配置"
    echo "=================================================="
    if [ ! -f "${PERSIST_DIR}/vless.link" ]; then
        echo "❌ 未检测到节点链接文件，请先执行 [1] 安装节点。"
        return
    fi

    load_ech_conf
    echo "当前 ECH 状态: $([ "$ECH_ENABLE" = "1" ] && echo "开启 (${ECH_CONFIG})" || echo "关闭")"
    echo "--------------------------------------------------"
    echo "  [1] 开启 - 阿里 DoH (cloudflare-ech.com+https://223.5.5.5/dns-query)"
    echo "  [2] 开启 - 腾讯 DoH (cloudflare-ech.com+https://doh.pub/dns-query)"
    echo "  [3] 开启 - Quad9 DoH (cloudflare-ech.com+https://9.9.9.9/dns-query)"
    echo "  [4] 开启 - AdGuard DoH (cloudflare-ech.com+https://dns.adguard-dns.com/dns-query)"
    echo "  [5] 开启 - Cloudflare DoH (cloudflare-ech.com+https://1.1.1.1/dns-query)"
    echo "  [6] 开启 - 自定义 ECH 配置字符串"
    echo "  [7] 关闭 ECH"
    echo "  [0] 取消并返回"
    echo "--------------------------------------------------"
    printf "请选择 [0-7]: "
    read -r ECH_OPT < /dev/tty
    case "$ECH_OPT" in
        1) ECH_ENABLE="1"; ECH_CONFIG="cloudflare-ech.com+https://223.5.5.5/dns-query" ;;
        2) ECH_ENABLE="1"; ECH_CONFIG="cloudflare-ech.com+https://doh.pub/dns-query" ;;
        3) ECH_ENABLE="1"; ECH_CONFIG="cloudflare-ech.com+https://9.9.9.9/dns-query" ;;
        4) ECH_ENABLE="1"; ECH_CONFIG="cloudflare-ech.com+https://dns.adguard-dns.com/dns-query" ;;
        5) ECH_ENABLE="1"; ECH_CONFIG="cloudflare-ech.com+https://1.1.1.1/dns-query" ;;
        6)
            ECH_ENABLE="1"
            printf "请输入自定义 ECH 字符串 (例如 cloudflare-ech.com+https://你的DoH/dns-query): "
            read -r IN_ECH < /dev/tty
            [ -n "$IN_ECH" ] && ECH_CONFIG="$IN_ECH"
            ;;
        7) ECH_ENABLE="0" ;;
        0|"") echo "已取消操作。"; return ;;
        *) echo "❌ 无效输入，已取消操作。"; return ;;
    esac

    save_ech_conf
    if [ "$ECH_ENABLE" = "1" ]; then
        ENC_ECH=$(url_encode "$ECH_CONFIG")
        if grep -q 'ech=' "${PERSIST_DIR}/vless.link" 2>/dev/null; then
            sed -i "s|ech=[^&#]*|ech=${ENC_ECH}|g" "${PERSIST_DIR}/vless.link"
        elif grep -q 'alpn=h2' "${PERSIST_DIR}/vless.link" 2>/dev/null; then
            sed -i "s|alpn=h2|alpn=h2\\&ech=${ENC_ECH}|g" "${PERSIST_DIR}/vless.link"
        elif grep -q '#' "${PERSIST_DIR}/vless.link" 2>/dev/null; then
            sed -i "s|#|\\&ech=${ENC_ECH}#|g" "${PERSIST_DIR}/vless.link"
        else
            sed -i "s|$|\\&ech=${ENC_ECH}|g" "${PERSIST_DIR}/vless.link"
        fi
    else
        sed -i "s|&ech=[^&#]*||g" "${PERSIST_DIR}/vless.link"
    fi

    echo ""
    echo "✅ ECH 配置已更新并持久化保存（无需重启服务端），请重新导入下方链接："
    echo "--------------------------------------------------"
    show_links
}

change_opt_addr() {
    clear 2>/dev/null || true
    echo "=================================================="
    echo "             [9] 更换优选域名 / IP"
    echo "=================================================="
    if [ ! -f "${PERSIST_DIR}/vless.link" ]; then
        echo "❌ 未检测到节点链接文件，请先执行 [1] 安装节点。"
        return
    fi

    CUR_ADDR=$(cat "$ADDR_FILE" 2>/dev/null || true)
    CF_DOM=$(grep -oE 'sni=[^&#]+' "${PERSIST_DIR}/vless.link" | head -n 1 | cut -d= -f2 || true)
    [ -z "$CF_DOM" ] && CF_DOM=$(cat "$DOMAIN_FILE" 2>/dev/null || true)

    echo "当前优选地址: ${CUR_ADDR:-未优选 (直连隧道域名 ${CF_DOM})}"
    echo "--------------------------------------------------"
    echo "  [0] 不优选，直接使用隧道域名本身 (${CF_DOM})"
    echo "  [1] cloudflare.182682.xyz (推荐)"
    echo "  [2] cf.090227.xyz"
    echo "  [3] saas.sin.fan"
    echo "  [4] cf.0sm.com"
    echo "  [5] freeyx.cloudflare88.eu.org"
    echo "  [6] 手动输入自定义优选域名或 IP"
    echo "  [q] 取消并返回"
    echo "--------------------------------------------------"
    printf "请输入序号 [0-6 / q]: "
    read -r OPT_CHOICE < /dev/tty

    case "$OPT_CHOICE" in
        0) NEW_ADDR="" ;;
        1) NEW_ADDR="cloudflare.182682.xyz" ;;
        2) NEW_ADDR="cf.090227.xyz" ;;
        3) NEW_ADDR="saas.sin.fan" ;;
        4) NEW_ADDR="cf.0sm.com" ;;
        5) NEW_ADDR="freeyx.cloudflare88.eu.org" ;;
        6)
            printf "请输入自定义优选域名或 IP: "
            read -r NEW_ADDR < /dev/tty
            [ -z "$NEW_ADDR" ] && { echo "未输入，已取消。"; return; }
            ;;
        q|Q|"") echo "已取消操作。"; return ;;
        *) echo "❌ 无效输入，已取消操作。"; return ;;
    esac

    printf "%s" "$NEW_ADDR" > "$ADDR_FILE"
    FINAL_ADDR="${NEW_ADDR:-$CF_DOM}"
    sed -i "s|@[^?]*:443|@${FINAL_ADDR}:443|g" "${PERSIST_DIR}/vless.link"

    echo ""
    echo "✅ 优选地址已更换为 ${FINAL_ADDR}（无需重启服务端），请重新导入下方链接："
    echo "--------------------------------------------------"
    show_links
}

uninstall_all() {
    clear 2>/dev/null || true
    echo "=================================================="
    echo "           [10] 卸载 Xray 和 cloudflared"
    echo "=================================================="
    echo "请选择卸载方式："
    echo "  [1] 卸载全部程序，但保留固化配置与 Token，方便下次重装直接取用 (默认)"
    echo "  [2] 彻底全部卸载，连同保存的配置与 Token 一起删除"
    echo "  [0] 取消卸载，返回主菜单"
    echo "--------------------------------------------------"
    printf "请输入序号 [0-2] (直接回车默认 [1]): "
    read -r UNINSTALL_CHOICE < /dev/tty
    UNINSTALL_CHOICE="${UNINSTALL_CHOICE:-1}"

    case "$UNINSTALL_CHOICE" in
        1|2) ;;
        0) echo "已取消卸载。"; return ;;
        *) echo "❌ 无效输入，已取消卸载。"; return ;;
    esac

    if command -v rc-service >/dev/null 2>&1; then
        rc-service cloudflared stop >/dev/null 2>&1 || true
        rc-service xray stop >/dev/null 2>&1 || true
        rc-update del cloudflared default >/dev/null 2>&1 || true
        rc-update del xray default >/dev/null 2>&1 || true
        rm -f /etc/init.d/cloudflared /etc/init.d/xray
    fi

    if command -v systemctl >/dev/null 2>&1; then
        systemctl stop cloudflared xray >/dev/null 2>&1 || true
        systemctl disable cloudflared xray >/dev/null 2>&1 || true
        rm -f /etc/systemd/system/cloudflared.service /etc/systemd/system/xray.service
        systemctl daemon-reload >/dev/null 2>&1 || true
    fi

    killall -9 cloudflared xray >/dev/null 2>&1 || true
    rm -rf /usr/local/bin/xray /usr/local/bin/cloudflared /usr/local/etc/xray
    rm -f /var/log/cloudflared.log /run/xray.pid /run/cloudflared.pid

    if [ "$UNINSTALL_CHOICE" = "2" ]; then
        rm -rf "$PERSIST_DIR"
        echo "✅ 已彻底卸载，程序及保存的配置与 Token 已全部删除。"
    else
        echo "✅ 程序已卸载，固化配置与 Token 已保留，下次重装可直接沿用。"
    fi
    echo "💡 快捷命令 xr 仍保留方便下次重装，如需一并删除请执行: rm -f /usr/local/bin/xr"
}

while true; do
    clear 2>/dev/null || true
    echo "=================================================="
    echo "          argo-xhttp-Pure 管理菜单"
    echo "  GitHub  : ${GITHUB_HOME}"
    echo "  快捷命令: 随时在终端输入 xr 呼出本菜单"
    echo "=================================================="
    echo "  1.  安装 / 重新配置节点 (交互式)"
    echo "  2.  一键更新并应用最新安装脚本 (沿用全部配置，免回车)"
    echo "  3.  查看节点链接与状态"
    echo "  4.  更换随机 UUID 和 Path"
    echo "  5.  切换 / 自定义 Argo XPadding Obfs"
    echo "  6.  切换 Argo XHTTP 模式 (stream-one / packet-up)"
    echo "  7.  切换隧道模式 (固定隧道 / 临时隧道)"
    echo "  8.  切换 / 自定义 ECH 配置"
    echo "  9.  更换优选域名 / IP"
    echo "  10. 卸载 Xray 和 cloudflared"
    echo "  0.  退出"
    echo "=================================================="
    printf "请输入序号 [0-10]: "
    read -r MENU_CHOICE < /dev/tty

    case "$MENU_CHOICE" in
        1)  install_node; pause_return ;;
        2)  auto_update_node; pause_return ;;
        3)  view_nodes; pause_return ;;
        4)  change_uuid_path; pause_return ;;
        5)  toggle_obfs; pause_return ;;
        6)  switch_xhttp_mode; pause_return ;;
        7)  switch_tunnel_mode; pause_return ;;
        8)  config_ech; pause_return ;;
        9)  change_opt_addr; pause_return ;;
        10) uninstall_all; pause_return ;;
        0)  exit 0 ;;
        *)
            echo "❌ 无效输入，请输入 0-10。"
            sleep 1
            ;;
    esac
done
