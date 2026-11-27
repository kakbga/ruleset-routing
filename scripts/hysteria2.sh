
#!/usr/bin/env bash
# ==========================================================
# Oracle Cloud UDP Port Manager V3
# Ubuntu 20.04 / 22.04 / 24.04
# Debian 11 / 12
#
# 1. 安装持久化工具
# 2. 清理旧规则
# 3. 插入 PREROUTING 第一位并保存
# 4. 查看规则
# 5. UDP 监听测试
# 6. 修改端口配置
# 7. 可选备份
# 8. UDP 连通性诊断
# 9. 检测/选择网卡
# 0. 退出
# ==========================================================

set -uo pipefail
umask 077

COMMENT="oracle-udp-manager"
STATE_FILE="/etc/oracle-udp-manager.conf"
BACKUP_DIR="/var/backups/oracle-udp-manager"

IFACE=""
PORT_START=48000
PORT_END=50000
TARGET_PORT=443

# ------------------ 基础检查 ------------------

if [[ $EUID -ne 0 ]]; then
    echo "请使用 root 权限运行："
    echo "sudo bash hysteria2.sh"
    exit 1
fi

# ------------------ 默认网卡检测 ------------------

detect_default_iface() {
    ip -o route get 1.1.1.1 2>/dev/null |
        awk '{for(i=1;i<=NF;i++) if($i=="dev"){print $(i+1);exit}}'
}

valid_iface() {
    [[ "$1" =~ ^[a-zA-Z0-9_.:-]+$ ]] &&
        ip link show dev "$1" >/dev/null 2>&1
}

# ------------------ 读取配置 ------------------

load_config() {
    [[ -f "$STATE_FILE" ]] || return

    local key value

    while IFS='=' read -r key value; do
        case "$key" in
            IFACE)
                if valid_iface "$value"; then
                    IFACE="$value"
                fi
                ;;
            PORT_START)
                if [[ "$value" =~ ^[0-9]+$ ]] &&
                   (( 10#$value >= 1 && 10#$value <= 65535 )); then
                    PORT_START=$((10#$value))
                fi
                ;;
            PORT_END)
                if [[ "$value" =~ ^[0-9]+$ ]] &&
                   (( 10#$value >= PORT_START && 10#$value <= 65535 )); then
                    PORT_END=$((10#$value))
                fi
                ;;
            TARGET_PORT)
                if [[ "$value" =~ ^[0-9]+$ ]] &&
                   (( 10#$value >= 1 && 10#$value <= 65535 )); then
                    TARGET_PORT=$((10#$value))
                fi
                ;;
        esac
    done < "$STATE_FILE"
}

save_config() {
    local tmp
    tmp=$(mktemp "${STATE_FILE}.XXXXXX") || return 1

    {
        echo "IFACE=$IFACE"
        echo "PORT_START=$PORT_START"
        echo "PORT_END=$PORT_END"
        echo "TARGET_PORT=$TARGET_PORT"
    } > "$tmp" || {
        rm -f "$tmp"
        return 1
    }

    chmod 600 "$tmp"
    mv -f "$tmp" "$STATE_FILE"
}

# ------------------ 工具安装 ------------------

install_tools() {
    echo
    echo "正在安装必要工具..."

    if ! command -v apt-get >/dev/null 2>&1; then
        echo "仅支持 Ubuntu / Debian。"
        return 1
    fi

    apt-get update || return 1

    DEBIAN_FRONTEND=noninteractive apt-get install -y \
        iptables \
        iptables-persistent \
        netfilter-persistent \
        iproute2 \
        netcat-openbsd \
        tcpdump

    echo
    echo "工具安装完成。"
}

# ------------------ 网卡选择 ------------------

choose_interface() {
    local default_iface choice
    local interfaces=()

    default_iface=$(detect_default_iface)

    echo
    echo "========== 网络接口检测 =========="

    mapfile -t interfaces < <(
        ip -o link show |
        awk -F': ' '{print $2}' |
        sed 's/@.*//'
    )

    for i in "${!interfaces[@]}"; do
        printf "%d. %s" "$((i+1))" "${interfaces[$i]}"

        if [[ "${interfaces[$i]}" == "$default_iface" ]]; then
            printf " [默认出口网卡]"
        fi

        echo
    done

    echo
    echo "当前网卡：${IFACE:-未设置}"
    read -rp "请输入网卡名称，直接回车使用默认网卡 [$default_iface]：" choice

    choice="${choice:-$default_iface}"

    if ! valid_iface "$choice"; then
        echo "网卡不存在，请重新选择。"
        return 1
    fi

    IFACE="$choice"

    save_config || {
        echo "配置保存失败。"
        return 1
    }

    echo "网卡已设置为：$IFACE"
}

# ------------------ 端口输入 ------------------

read_port() {
    local prompt="$1"
    local default="$2"
    local value

    while true; do
        read -rp "$prompt [$default]：" value
        value="${value:-$default}"

        if [[ "$value" =~ ^[0-9]{1,5}$ ]] &&
           (( 10#$value >= 1 && 10#$value <= 65535 )); then
            REPLY=$((10#$value))
            return 0
        fi

        echo "请输入 1-65535 的有效端口。"
    done
}

# ------------------ 修改配置 ------------------

modify_config() {
    local old_iface="$IFACE"
    local old_start="$PORT_START"
    local old_end="$PORT_END"
    local old_target="$TARGET_PORT"

    echo
    echo "========== 修改 UDP 配置 =========="

    if [[ -z "$IFACE" ]] || ! valid_iface "$IFACE"; then
        echo "请先选择网卡。"
        choose_interface || return 1
    fi

    read_port "跳跃起始端口" "$PORT_START"
    PORT_START=$REPLY

    while true; do
        read_port "跳跃结束端口" "$PORT_END"
        PORT_END=$REPLY

        if (( PORT_END >= PORT_START )); then
            break
        fi

        echo "结束端口不能小于起始端口。"
    done

    read_port "目标 UDP 端口" "$TARGET_PORT"
    TARGET_PORT=$REPLY

    echo
    echo "========== 新配置 =========="
    echo "网卡：$IFACE"
    echo "协议：UDP"
    echo "跳跃范围：$PORT_START-$PORT_END"
    echo "目标端口：$TARGET_PORT"
    echo

    read -rp "保存配置？[Y/n]：" confirm

    if [[ "$confirm" =~ ^[Nn]$ ]]; then
        IFACE="$old_iface"
        PORT_START="$old_start"
        PORT_END="$old_end"
        TARGET_PORT="$old_target"
        echo "已取消修改。"
        return
    fi

    if ! save_config; then
        IFACE="$old_iface"
        PORT_START="$old_start"
        PORT_END="$old_end"
        TARGET_PORT="$old_target"
        echo "配置保存失败，已恢复原设置。"
        return 1
    fi

    echo
    echo "配置已保存。"
    echo "注意：保存配置不会自动修改防火墙。"
    echo "选择菜单 3 才会应用新规则。"
}

# ------------------ 可选备份 ------------------

backup_rules() {
    mkdir -p "$BACKUP_DIR" || return 1

    local stamp
    stamp=$(date +%Y%m%d-%H%M%S)

    local v4="$BACKUP_DIR/ipv4-$stamp.rules"
    local v6="$BACKUP_DIR/ipv6-$stamp.rules"

    echo
    echo "正在备份 IPv4 规则..."

    if ! iptables-save > "$v4"; then
        rm -f "$v4"
        echo "IPv4 备份失败。"
        return 1
    fi

    chmod 600 "$v4"

    echo "IPv4 备份成功。"

    if command -v ip6tables-save >/dev/null 2>&1 &&
       ip6tables-save > "$v6" 2>/dev/null; then
        chmod 600 "$v6"
        echo "IPv6 备份成功。"
    else
        rm -f "$v6"
        echo "IPv6 备份不可用，已保留 IPv4 备份。"
    fi

    echo
    echo "备份文件："
    echo "$v4"

    [[ -f "$v6" ]] && echo "$v6"

    echo
    echo "备份完成。"
}

# ------------------ 删除本工具规则 ------------------

remove_marked_rules() {
    local cmd="$1"
    local line
    local -a args

    while true; do
        line=$(
            "$cmd" -t nat -S PREROUTING 2>/dev/null |
            grep -F -- "--comment $COMMENT" |
            head -n 1 || true
        )

        [[ -z "$line" ]] && break

        # iptables -S 输出由系统生成，按参数数组安全删除
        read -r -a args <<< "$line"

        if [[ "${args[0]:-}" != "-A" ||
              "${args[1]:-}" != "PREROUTING" ]]; then
            break
        fi

        args=("${args[@]:2}")

        "$cmd" -t nat -D PREROUTING "${args[@]}" 2>/dev/null || break
    done
}

# ------------------ 删除旧版精确规则 ------------------

remove_exact_legacy() {
    local cmd="$1"
    local iface="$2"
    local range="$3"
    local target="$4"

    [[ -n "$iface" ]] || return 0

    while "$cmd" -t nat -C PREROUTING \
        -i "$iface" \
        -p udp \
        --dport "$range" \
        -j REDIRECT \
        --to-ports "$target" 2>/dev/null; do

        "$cmd" -t nat -D PREROUTING \
            -i "$iface" \
            -p udp \
            --dport "$range" \
            -j REDIRECT \
            --to-ports "$target" || break
    done
}

clean_rules() {
    echo
    echo "========== 清理旧规则 =========="

    echo "清理 IPv4 本工具规则..."
    remove_marked_rules iptables

    echo "清理 IPv4 旧版本固定规则..."
    remove_exact_legacy iptables ens3 "48000:50000" 443

    # 清理历史配置对应的无标记规则
    if [[ -n "$IFACE" ]]; then
        remove_exact_legacy iptables "$IFACE" \
            "$PORT_START:$PORT_END" "$TARGET_PORT"
    fi

    if ip6tables -t nat -S PREROUTING >/dev/null 2>&1; then
        echo "清理 IPv6 本工具规则..."
        remove_marked_rules ip6tables

        remove_exact_legacy ip6tables ens3 "48000:50000" 443

        if [[ -n "$IFACE" ]]; then
            remove_exact_legacy ip6tables "$IFACE" \
                "$PORT_START:$PORT_END" "$TARGET_PORT"
        fi
    else
        echo "IPv6 NAT 不可用，跳过。"
    fi

    echo
    echo "本工具规则及识别到的旧版规则已清理。"
    echo "其他应用和 Docker 规则不会主动清理。"
}

# ------------------ 应用规则 ------------------

apply_rules() {
    echo
    echo "========== 应用 UDP 转发规则 =========="

    if [[ -z "$IFACE" ]] || ! valid_iface "$IFACE"; then
        echo "网卡配置无效，请先选择网卡。"
        return 1
    fi

    if (( PORT_START < 1 || PORT_END > 65535 ||
          PORT_START > PORT_END ||
          TARGET_PORT < 1 || TARGET_PORT > 65535 )); then
        echo "端口配置无效。"
        return 1
    fi

    echo
    echo "即将应用："
    echo "$IFACE"
    echo "UDP $PORT_START-$PORT_END"
    echo "转发至本机 UDP $TARGET_PORT"

    echo
    read -rp "是否先备份当前防火墙规则？[y/N]：" backup

    if [[ "$backup" =~ ^[Yy]$ ]]; then
        backup_rules || {
            echo "备份失败，取消应用。"
            return 1
        }
    fi

    echo
    read -rp "确认应用规则？[Y/n]：" confirm

    if [[ "$confirm" =~ ^[Nn]$ ]]; then
        echo "已取消。"
        return
    fi

    # 仅清理本工具规则和已知旧版本规则
    clean_rules

    echo
    echo "正在插入 IPv4 PREROUTING 第 1 位..."

    if ! iptables -t nat -I PREROUTING 1 \
        -i "$IFACE" \
        -p udp \
        --dport "$PORT_START:$PORT_END" \
        -m comment --comment "$COMMENT" \
        -j REDIRECT \
        --to-ports "$TARGET_PORT"; then

        echo "IPv4 规则添加失败。"
        return 1
    fi

    echo "IPv4 规则添加成功。"

    if ip6tables -t nat -S PREROUTING >/dev/null 2>&1; then
        if ip6tables -t nat -I PREROUTING 1 \
            -i "$IFACE" \
            -p udp \
            --dport "$PORT_START:$PORT_END" \
            -m comment --comment "$COMMENT" \
            -j REDIRECT \
            --to-ports "$TARGET_PORT"; then

            echo "IPv6 规则添加成功。"
        else
            echo "警告：IPv6 添加失败，IPv4 不受影响。"
        fi
    else
        echo "IPv6 NAT 不可用，跳过。"
    fi

    if ! save_config; then
        echo "警告：规则已添加，但配置文件保存失败。"
    fi

    if ! netfilter-persistent save; then
        echo "警告：规则已添加，但持久化保存失败。"
        return 1
    fi

    echo
    echo "UDP 转发规则应用成功并已保存！"
}

# ------------------ 查看规则 ------------------

show_rules() {
    echo
    echo "========== IPv4 PREROUTING =========="

    if command -v iptables >/dev/null 2>&1; then
        iptables -t nat -L PREROUTING -n -v --line-numbers
    else
        echo "iptables 未安装。"
    fi

    echo
    echo "========== IPv6 PREROUTING =========="

    if command -v ip6tables >/dev/null 2>&1 &&
       ip6tables -t nat -L PREROUTING -n -v --line-numbers 2>/dev/null; then
        :
    else
        echo "IPv6 NAT 不可用。"
    fi

    echo
    echo "========== 当前配置 =========="
    echo "网卡：${IFACE:-未设置}"
    echo "UDP 范围：$PORT_START-$PORT_END"
    echo "目标端口：$TARGET_PORT"
}

# ------------------ UDP 监听测试 ------------------

udp_test() {
    echo
    echo "========== UDP 监听测试 =========="

    if ! command -v nc >/dev/null 2>&1; then
        echo "请先选择菜单 1 安装工具。"
        return
    fi

    echo
    echo "服务器监听端口：$TARGET_PORT"
    echo
    echo "Mac / Linux 客户端发送命令："
    echo "printf 'hello' | nc -u -w 2 公网IP $PORT_START"

    echo
    echo "Windows PowerShell："
    cat <<EOF
\$udp = New-Object System.Net.Sockets.UdpClient
\$bytes = [Text.Encoding]::ASCII.GetBytes("hello")
\$udp.Send(\$bytes, \$bytes.Length, "公网IP", $PORT_START)
\$udp.Close()
EOF

    echo
    read -rp "按回车启动 UDP 监听，Ctrl+C 退出..."

    echo "开始监听 UDP $TARGET_PORT ..."
    nc -u -l -p "$TARGET_PORT"
}

# ------------------ UDP 连通性诊断 ------------------

udp_diagnosis() {
    echo
    echo "========== UDP 连通性诊断 =========="

    if ! command -v tcpdump >/dev/null 2>&1; then
        echo "请先选择菜单 1 安装工具。"
        return
    fi

    if [[ -z "$IFACE" ]] || ! valid_iface "$IFACE"; then
        echo "请先选择正确网卡。"
        return
    fi

    echo
    echo "[1/4] 检查目标 UDP 监听端口..."

    local listener

    listener=$(ss -H -lunp "sport = :$TARGET_PORT" 2>/dev/null || true)

    if [[ -n "$listener" ]]; then
        echo "发现监听程序："
        echo "$listener"
    else
        echo "未发现 UDP $TARGET_PORT 监听程序。"
    fi

    echo
    echo "[2/4] 检查 NAT 规则..."

    local rule

    rule=$(iptables -t nat -S PREROUTING 2>/dev/null |
        grep -F -- "--comment $COMMENT" || true)

    if [[ -n "$rule" ]]; then
        echo "$rule"
    else
        echo "未发现本工具的 IPv4 转发规则。"
    fi

    echo
    echo "[3/4] 开始抓包..."
    echo "网卡：$IFACE"
    echo "端口范围：$PORT_START-$PORT_END"
    echo
    echo "请在另一台电脑向服务器发送 UDP 数据包。"
    echo "例如：nc -u -w 2 公网IP $PORT_START"
    echo
    echo "抓包持续 20 秒..."

    local tmp
    tmp=$(mktemp)

    set +e
    timeout 20s tcpdump -l -nn -i "$IFACE" \
        "udp portrange $PORT_START-$PORT_END" \
        2>&1 | tee "$tmp"

    local capture_status=${PIPESTATUS[0]}
    set -e

    local packets
    packets=$(grep -Ec ' UDP(,|$)' "$tmp" || true)
    rm -f "$tmp"

    echo
    echo "[4/4] 查看 NAT 计数器..."

    iptables -t nat -L PREROUTING -n -v -x --line-numbers

    echo
    echo "========== 诊断结论 =========="

    if (( packets > 0 )); then
        echo "已检测到 UDP 数据包到达服务器网卡。"
        echo "客户端到服务器的入站路径基本正常。"

        if [[ -z "$listener" ]]; then
            echo "问题：目标端口没有监听程序。"
        else
            echo "已有监听程序，请检查程序是否收到数据。"
        fi

        echo "同时检查 NAT 规则计数器是否增长。"

    else
        echo "没有检测到 UDP 数据包。"
        echo
        echo "可能原因："
        echo "1. OCI NSG / 安全列表没有放行 UDP。"
        echo "2. 客户端网络或本地防火墙拦截。"
        echo "3. 公网 IP 或测试端口错误。"
        echo "4. 网卡选择错误。"
        echo
        echo "不能仅凭此结果认定是云端防火墙问题。"
    fi

    if (( capture_status != 0 && capture_status != 124 )); then
        echo
        echo "抓包命令执行异常，请检查 tcpdump 权限和网卡。"
    fi

    echo
    echo "诊断完成。"
}

# ------------------ 主菜单 ------------------

main_menu() {
    while true; do
        clear 2>/dev/null || true

        echo "=============================================="
        echo "       Oracle Cloud UDP 端口跳跃管理工具"
        echo "=============================================="
        echo
        echo "当前网卡：${IFACE:-未设置}"
        echo "跳跃范围：$PORT_START-$PORT_END"
        echo "目标端口：$TARGET_PORT"
        echo "协议类型：UDP"
        echo
        echo "----------------------------------------------"
        echo "  1. 安装持久化工具 (iptables-persistent)"
        echo "  2. 清理可能存在的旧规则"
        echo "  3. 将规则插入到第 1 位（应用并保存）"
        echo "  4. 查看当前规则"
        echo "  5. UDP 监听测试"
        echo "  6. 修改端口/跳跃范围配置"
        echo "  7. 备份当前防火墙规则"
        echo "  8. UDP 连通性诊断"
        echo "  9. 自动检测并选择网卡"
        echo
        echo "  0. 退出脚本"
        echo "=============================================="

        read -rp "请选择操作 [0-9]：" choice

        case "$choice" in
            1)
                install_tools
                ;;
            2)
                clean_rules
                echo
                read -rp "是否保存清理后的规则？[Y/n]：" answer

                if [[ ! "$answer" =~ ^[Nn]$ ]]; then
                    netfilter-persistent save
                fi
                ;;
            3)
                apply_rules
                ;;
            4)
                show_rules
                ;;
            5)
                udp_test
                ;;
            6)
                modify_config
                ;;
            7)
                backup_rules
                ;;
            8)
                udp_diagnosis
                ;;
            9)
                choose_interface
                ;;
            0)
                echo "退出 UDP 管理工具。"
                exit 0
                ;;
            *)
                echo "无效选项，请重新选择。"
                ;;
        esac

        echo
        read -rp "按回车返回主菜单..."
    done
}

# ------------------ 程序入口 ------------------

load_config

if [[ -z "$IFACE" ]]; then
    IFACE=$(detect_default_iface || true)
fi

# 启动时不安装工具、不清理规则、不修改防火墙
main_menu

