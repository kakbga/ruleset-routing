
#!/usr/bin/env bash
# ==========================================================
# Oracle Cloud UDP Port Manager V2
# Ubuntu 20.04 / 22.04 / 24.04
# Debian 11 / 12
# ==========================================================

set -Eeuo pipefail
umask 077

COMMENT="oracle-udp-manager"
STATE_FILE="/etc/oracle-udp-manager.conf"
BACKUP_DIR="/var/backups/oracle-udp-manager"

# ---------- 权限检查 ----------
if [[ $EUID -ne 0 ]]; then
    echo "请使用 root 权限运行：sudo bash $0"
    exit 1
fi

for cmd in iptables ip6tables ip ss awk sed grep sort; do
    if ! command -v "$cmd" >/dev/null 2>&1; then
        echo "缺少系统命令：$cmd"
        exit 1
    fi
done

# ---------- 默认配置 ----------
IFACE=""
PORT_START=48000
PORT_END=50000
TARGET_PORT=443

# ---------- 读取历史配置 ----------
load_config() {
    if [[ -f "$STATE_FILE" ]]; then
        # 配置文件由本脚本生成，限制为 root 可读写
        # 只读取经过验证的配置字段
        local old_iface old_start old_end old_target

        old_iface=$(sed -n 's/^IFACE=//p' "$STATE_FILE" | head -n 1)
        old_start=$(sed -n 's/^PORT_START=//p' "$STATE_FILE" | head -n 1)
        old_end=$(sed -n 's/^PORT_END=//p' "$STATE_FILE" | head -n 1)
        old_target=$(sed -n 's/^TARGET_PORT=//p' "$STATE_FILE" | head -n 1)

        if [[ "$old_iface" =~ ^[a-zA-Z0-9_.:-]+$ ]] &&
           ip link show dev "$old_iface" >/dev/null 2>&1; then
            IFACE="$old_iface"
        fi

        if [[ "$old_start" =~ ^[0-9]+$ ]] &&
           (( old_start >= 1 && old_start <= 65535 )); then
            PORT_START=$((10#$old_start))
        fi

        if [[ "$old_end" =~ ^[0-9]+$ ]] &&
           (( old_end >= PORT_START && old_end <= 65535 )); then
            PORT_END=$((10#$old_end))
        fi

        if [[ "$old_target" =~ ^[0-9]+$ ]] &&
           (( old_target >= 1 && old_target <= 65535 )); then
            TARGET_PORT=$((10#$old_target))
        fi
    fi
}

save_config() {
    cat > "$STATE_FILE" <<EOF
IFACE=$IFACE
PORT_START=$PORT_START
PORT_END=$PORT_END
TARGET_PORT=$TARGET_PORT
EOF
    chmod 600 "$STATE_FILE"
}

# ---------- 安装依赖 ----------
install_tools() {
    echo
    echo "检查并安装必要工具..."

    apt-get update

    DEBIAN_FRONTEND=noninteractive apt-get install -y \
        iptables iptables-persistent \
        netfilter-persistent \
        iproute2 netcat-openbsd tcpdump

    echo "依赖安装完成。"
}

# ---------- 网卡检测 ----------
detect_interfaces() {
    ip -o link show |
        awk -F': ' '{print $2}' |
        sed 's/@.*//'
}

choose_interface() {
    local default_iface choice
    default_iface=$(
        ip -o route get 1.1.1.1 2>/dev/null |
        awk '{for(i=1;i<=NF;i++) if($i=="dev"){print $(i+1);exit}}'
    )

    echo
    echo "检测到的网卡："

    local interfaces=()
    mapfile -t interfaces < <(detect_interfaces)

    for i in "${!interfaces[@]}"; do
        printf "%d. %s" "$((i+1))" "${interfaces[$i]}"

        if [[ "${interfaces[$i]}" == "$default_iface" ]]; then
            printf " [默认出口网卡]"
        fi
        echo
    done

    echo
    echo "当前配置：${IFACE:-未设置}"
    read -rp "输入网卡名称，直接回车使用默认网卡 [$default_iface]：" choice

    if [[ -z "$choice" ]]; then
        choice="${IFACE:-$default_iface}"
    fi

    if [[ ! "$choice" =~ ^[a-zA-Z0-9_.:-]+$ ]] ||
       ! ip link show dev "$choice" >/dev/null 2>&1; then
        echo "无效网卡。"
        return 1
    fi

    IFACE="$choice"
}

# ---------- 端口输入 ----------
read_port() {
    local prompt="$1"
    local default="$2"
    local value

    while true; do
        read -rp "$prompt [$default]：" value
        value="${value:-$default}"

        if [[ "$value" =~ ^[0-9]+$ ]] &&
           (( value >= 1 && value <= 65535 )); then
            REPLY=$((10#$value))
            return
        fi

        echo "端口必须在 1-65535 之间。"
    done
}

modify_config() {
    local old_iface="$IFACE"
    local old_start="$PORT_START"
    local old_end="$PORT_END"
    local old_target="$TARGET_PORT"

    echo
    echo "========== 修改 UDP 配置 =========="

    choose_interface || return 1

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
    echo "新配置："
    echo "网卡：$IFACE"
    echo "UDP 范围：$PORT_START-$PORT_END"
    echo "目标端口：$TARGET_PORT"

    echo
    read -rp "是否备份当前 IPv4/IPv6 防火墙规则？[y/N]：" backup

    if [[ "$backup" =~ ^[Yy]$ ]]; then
        backup_rules || {
            echo "备份失败，取消修改。"
            IFACE="$old_iface"
            PORT_START="$old_start"
            PORT_END="$old_end"
            TARGET_PORT="$old_target"
            return 1
        }
    fi

    echo
    read -rp "确认应用新配置？[Y/n]：" confirm

    if [[ "$confirm" =~ ^[Nn]$ ]]; then
        IFACE="$old_iface"
        PORT_START="$old_start"
        PORT_END="$old_end"
        TARGET_PORT="$old_target"
        echo "已取消修改。"
        return
    fi

    # 清理之前由本工具管理的规则
    remove_managed_rules

    # 清理上次配置的旧式无标记规则
    if [[ -n "$old_iface" ]]; then
        remove_exact_rule iptables "$old_iface" \
            "$old_start:$old_end" "$old_target"
    fi

    # 兼容最初版本的固定规则
    remove_exact_rule iptables ens3 "48000:50000" 443

    if ip6tables -t nat -S PREROUTING >/dev/null 2>&1; then
        if [[ -n "$old_iface" ]]; then
            remove_exact_rule ip6tables "$old_iface" \
                "$old_start:$old_end" "$old_target"
        fi
        remove_exact_rule ip6tables ens3 "48000:50000" 443
    fi

    if add_rules; then
        save_config
        netfilter-persistent save
        echo
        echo "新配置已经生效并保存。"
    else
        echo "新规则添加失败，请检查防火墙。"
        return 1
    fi
}

# ---------- 可选备份 ----------
backup_rules() {
    mkdir -p "$BACKUP_DIR"

    local stamp
    stamp=$(date +%Y%m%d-%H%M%S)

    local ipv4_file="$BACKUP_DIR/ipv4-$stamp.rules"
    local ipv6_file="$BACKUP_DIR/ipv6-$stamp.rules"

    if ! iptables-save > "$ipv4_file"; then
        rm -f "$ipv4_file"
        echo "IPv4 备份失败。"
        return 1
    fi

    if ip6tables-save > "$ipv6_file" 2>/dev/null; then
        echo "IPv6 备份成功。"
    else
        rm -f "$ipv6_file"
        echo "IPv6 NAT/规则备份不可用，保留 IPv4 备份。"
    fi

    echo "备份位置："
    echo "$ipv4_file"
    [[ -f "$ipv6_file" ]] && echo "$ipv6_file"
}

# ---------- 删除完全匹配的旧规则 ----------
remove_exact_rule() {
    local cmd="$1"
    local iface="$2"
    local range="$3"
    local target="$4"

    while "$cmd" -t nat -C PREROUTING \
        -i "$iface" -p udp --dport "$range" \
        -j REDIRECT --to-ports "$target" 2>/dev/null; do

        "$cmd" -t nat -D PREROUTING \
            -i "$iface" -p udp --dport "$range" \
            -j REDIRECT --to-ports "$target"
    done
}

# ---------- 删除带专属标记的规则 ----------
remove_marked_rules() {
    local cmd="$1"
    local numbers

    while true; do
        numbers=$(
            "$cmd" -t nat -L PREROUTING \
                -n --line-numbers 2>/dev/null |
            awk '$1 ~ /^[0-9]+$/ && /oracle-udp-manager/ {print $1}' |
            sort -rn
        )

        [[ -z "$numbers" ]] && break

        while read -r number; do
            [[ -n "$number" ]] &&
                "$cmd" -t nat -D PREROUTING "$number"
        done <<< "$numbers"
    done
}

remove_managed_rules() {
    echo "清理本工具管理的规则..."

    remove_marked_rules iptables

    if ip6tables -t nat -S PREROUTING >/dev/null 2>&1; then
        remove_marked_rules ip6tables
    fi

    echo "标记规则清理完成。"
}

# ---------- 插入规则 ----------
add_rules() {
    echo
    echo "插入 IPv4 规则..."

    if ! iptables -t nat -I PREROUTING 1 \
        -i "$IFACE" \
        -p udp --dport "$PORT_START:$PORT_END" \
        -m comment --comment "$COMMENT" \
        -j REDIRECT --to-ports "$TARGET_PORT"; then
        echo "IPv4 规则添加失败。"
        return 1
    fi

    echo "IPv4 添加成功。"

    if ip6tables -t nat -S PREROUTING >/dev/null 2>&1; then
        if ip6tables -t nat -I PREROUTING 1 \
            -i "$IFACE" \
            -p udp --dport "$PORT_START:$PORT_END" \
            -m comment --comment "$COMMENT" \
            -j REDIRECT --to-ports "$TARGET_PORT"; then
            echo "IPv6 添加成功。"
        else
            echo "警告：IPv6 规则添加失败，IPv4 仍然生效。"
        fi
    else
        echo "系统不支持 IPv6 NAT，跳过。"
    fi
}

# ---------- 查看规则 ----------
show_rules() {
    echo
    echo "========== IPv4 PREROUTING =========="
    iptables -t nat -L PREROUTING -n -v --line-numbers

    echo
    echo "========== IPv6 PREROUTING =========="
    if ip6tables -t nat -L PREROUTING -n -v --line-numbers 2>/dev/null; then
        :
    else
        echo "IPv6 NAT 不可用。"
    fi

    echo
    echo "========== 当前配置 =========="
    echo "网卡：$IFACE"
    echo "协议：UDP"
    echo "跳跃范围：$PORT_START-$PORT_END"
    echo "目标端口：$TARGET_PORT"
}

# ---------- UDP 诊断 ----------
udp_diagnosis() {
    echo
    echo "======================================"
    echo "          UDP 连通性诊断"
    echo "======================================"

    echo
    echo "[1/4] 检查目标 UDP 监听端口..."

    local listener
    listener=$(ss -H -lunp "sport = :$TARGET_PORT" 2>/dev/null || true)

    if [[ -n "$listener" ]]; then
        echo "发现监听端口："
        echo "$listener"
    else
        echo "警告：未发现 UDP $TARGET_PORT 监听程序。"
        echo "请先启动你的 UDP 服务或 nc 监听。"
    fi

    echo
    echo "[2/4] 检查 NAT 规则..."

    local rules
    rules=$(iptables -t nat -S PREROUTING |
        grep -F "$COMMENT" || true)

    if [[ -n "$rules" ]]; then
        echo "$rules"
    else
        echo "警告：没有找到本工具管理的 IPv4 转发规则。"
    fi

    echo
    echo "[3/4] 抓取网卡 UDP 数据包..."
    echo "网卡：$IFACE"
    echo "监听范围：$PORT_START-$PORT_END"
    echo
    echo "现在请在客户端向服务器发送 UDP 测试数据。"
    echo "例如：nc -u -w 2 公网IP $PORT_START"
    echo
    echo "抓包时间：30 秒。"

    local capture
    capture=$(mktemp)

    set +e
    timeout 30s tcpdump -l -nn -i "$IFACE" \
        "udp portrange $PORT_START-$PORT_END" \
        2>&1 | tee "$capture"
    set -e

    local packets
    packets=$(grep -Ec '^(IP|IP6) .* > .*: UDP' "$capture" || true)
    rm -f "$capture"

    echo
    echo "[4/4] 检查 NAT 规则计数器..."

    iptables -t nat -L PREROUTING -n -v -x --line-numbers

    echo
    echo "======================================"
    echo "             诊断结果"
    echo "======================================"

    if (( packets > 0 )); then
        echo "已检测到 $packets 个 UDP 数据包到达服务器网卡。"
        echo "客户端到服务器的入站路径基本正常。"
        echo "请结合 NAT 计数器和目标监听情况判断后续问题。"

        if [[ -z "$listener" ]]; then
            echo "问题提示：目标端口没有监听程序。"
        else
            echo "请检查监听程序是否收到数据，以及本机防火墙规则。"
        fi
    else
        echo "未检测到 UDP 数据包到达服务器网卡。"
        echo
        echo "可能原因："
        echo "1. Oracle Cloud NSG / 安全列表未放行 UDP。"
        echo "2. 客户端网络或本地防火墙拦截。"
        echo "3. 公网 IP 或测试端口填写错误。"
        echo "4. 网卡选择不正确。"
        echo
        echo "仅凭此结果不能断定一定是 Oracle 云防火墙。"
    fi

    echo
    echo "诊断结束。"
}

# ---------- 菜单 ----------
main_menu() {
    while true; do
        echo
        echo "======================================"
        echo "       Oracle UDP Manager V2"
        echo "======================================"
        echo "网卡：$IFACE"
        echo "UDP 范围：$PORT_START-$PORT_END"
        echo "目标端口：$TARGET_PORT"
        echo "--------------------------------------"
        echo "1. 查看当前防火墙规则"
        echo "2. 修改 UDP 配置（一键更新）"
        echo "3. 清理本工具管理的规则"
        echo "4. 保存当前防火墙规则"
        echo "5. UDP 连通性诊断"
        echo "6. 备份当前防火墙规则"
        echo "7. 退出"
        echo "======================================"

        read -rp "请选择操作 [1-7]：" choice

        case "$choice" in
            1)
                show_rules
                ;;
            2)
                modify_config || true
                ;;
            3)
                remove_managed_rules
                netfilter-persistent save
                echo "规则已清理并保存。"
                ;;
            4)
                netfilter-persistent save
                echo "保存成功。"
                ;;
            5)
                udp_diagnosis
                ;;
            6)
                backup_rules
                ;;
            7)
                echo "退出管理工具。"
                exit 0
                ;;
            *)
                echo "无效选项。"
                ;;
        esac
    done
}

# ---------- 启动 ----------
echo
echo "======================================"
echo "       Oracle UDP Manager V2"
echo "======================================"

install_tools
load_config

if [[ -z "$IFACE" ]]; then
    choose_interface || exit 1
fi

if [[ ! -f "$STATE_FILE" ]]; then
    modify_config || exit 1
fi

main_menu
