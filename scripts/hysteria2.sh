
#!/usr/bin/env bash
# ==========================================================
# Oracle Cloud UDP Port Manager V4
# Ubuntu 20.04 / 22.04 / 24.04
# Debian 11 / 12
#
# 1. 清理旧规则
# 2. 安装/添加 UDP 转发规则
# 3. 查看当前防火墙规则
# 4. UDP 监听测试
# 5. 修改端口/跳跃范围配置
# 6. 备份当前防火墙规则
# 7. 自动检测并选择网卡
# 8. 安装持久化工具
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

# ==========================================================
# 基础检查
# ==========================================================

if [[ $EUID -ne 0 ]]; then
    echo "请使用 root 权限运行：sudo bash hysteria2.sh"
    exit 1
fi

if ! command -v ip >/dev/null 2>&1; then
    echo "缺少 iproute2，请先安装网络工具。"
    exit 1
fi

# ==========================================================
# 基础函数
# ==========================================================

valid_iface() {
    [[ "$1" =~ ^[a-zA-Z0-9_.:-]+$ ]] &&
        ip link show dev "$1" >/dev/null 2>&1
}

valid_port() {
    [[ "$1" =~ ^[0-9]{1,5}$ ]] &&
        (( 10#$1 >= 1 && 10#$1 <= 65535 ))
}

detect_default_iface() {
    ip -o route get 1.1.1.1 2>/dev/null |
        awk '{for(i=1;i<=NF;i++) if($i=="dev"){print $(i+1);exit}}'
}

pause_menu() {
    echo
    read -rp "按回车返回主菜单..."
}

# ==========================================================
# 读取配置
# ==========================================================

load_config() {
    [[ -f "$STATE_FILE" ]] || return 0

    local key value

    while IFS='=' read -r key value; do
        case "$key" in
            IFACE)
                if valid_iface "$value"; then
                    IFACE="$value"
                fi
                ;;
            PORT_START)
                if valid_port "$value"; then
                    PORT_START=$((10#$value))
                fi
                ;;
            PORT_END)
                if valid_port "$value" &&
                   (( 10#$value >= PORT_START )); then
                    PORT_END=$((10#$value))
                fi
                ;;
            TARGET_PORT)
                if valid_port "$value"; then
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

# ==========================================================
# 实时读取实际安装规则
# ==========================================================

show_active_status() {
    local line
    local found=0
    local iface range target proto
    local -a args

    while IFS= read -r line; do

        [[ "$line" == *"$COMMENT"* ]] || continue

        read -r -a args <<< "$line"

        iface="未配置"
        range="未配置"
        target="未配置"
        proto="UDP"

        for ((i=0; i<${#args[@]}; i++)); do
            case "${args[$i]}" in
                -i)
                    iface="${args[$((i+1))]}"
                    ;;
                -p)
                    proto="${args[$((i+1))]}"
                    ;;
                --dport)
                    range="${args[$((i+1))]}"
                    ;;
                --to-ports)
                    target="${args[$((i+1))]}"
                    ;;
            esac
        done

        found=$((found+1))

        echo
        echo "当前网卡：$iface"
        echo "跳跃范围：$range"
        echo "目标端口：$target"
        echo "协议类型：$proto"

    done < <(iptables -t nat -S PREROUTING 2>/dev/null)

    if (( found == 0 )); then
        echo
        echo "当前网卡：未配置"
        echo "跳跃范围：未配置"
        echo "目标端口：未配置"
        echo "协议类型：UDP"
        echo
        echo "状态：未检测到本工具安装的 IPv4 规则"
    elif (( found > 1 )); then
        echo
        echo "检测到 $found 条本工具管理的 IPv4 规则。"
    fi
}

# ==========================================================
# 网卡检测和选择
# ==========================================================

choose_interface() {
    local default_iface choice
    local -a interfaces

    default_iface=$(detect_default_iface || true)

    echo
    echo "========== 自动检测网络接口 =========="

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

    read -rp "请输入网卡名称，回车使用默认网卡 [$default_iface]：" choice

    choice="${choice:-$default_iface}"

    if ! valid_iface "$choice"; then
        echo "网卡不存在，请重新选择。"
        return 1
    fi

    IFACE="$choice"

    if save_config; then
        echo "网卡已设置：$IFACE"
    else
        echo "网卡设置成功，但配置保存失败。"
        return 1
    fi
}

# ==========================================================
# 端口输入
# ==========================================================

read_port() {
    local prompt="$1"
    local default="$2"
    local value

    while true; do
        read -rp "$prompt [$default]：" value

        value="${value:-$default}"

        if valid_port "$value"; then
            REPLY=$((10#$value))
            return 0
        fi

        echo "请输入 1-65535 之间的有效端口。"
    done
}

# ==========================================================
# 修改配置
# ==========================================================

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
    read -rp "确认保存配置？[Y/n]：" confirm

    if [[ "$confirm" =~ ^[Nn]$ ]]; then
        IFACE="$old_iface"
        PORT_START="$old_start"
        PORT_END="$old_end"
        TARGET_PORT="$old_target"
        echo "已取消修改。"
        return 1
    fi

    if ! save_config; then
        IFACE="$old_iface"
        PORT_START="$old_start"
        PORT_END="$old_end"
        TARGET_PORT="$old_target"

        echo "配置保存失败，已恢复原配置。"
        return 1
    fi

    echo
    echo "配置保存成功！"
    echo "注意：保存配置不会自动修改防火墙。"
    echo "选择菜单 2 才能应用新规则。"
}

# ==========================================================
# 可选备份
# ==========================================================

backup_rules() {
    mkdir -p "$BACKUP_DIR" || return 1

    local stamp
    stamp=$(date +%Y%m%d-%H%M%S)

    local v4="$BACKUP_DIR/ipv4-$stamp.rules"
    local v6="$BACKUP_DIR/ipv6-$stamp.rules"

    echo
    echo "正在备份 IPv4 防火墙规则..."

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
        echo "IPv6 备份不可用。"
    fi

    echo
    echo "备份文件位置："
    echo "$v4"

    [[ -f "$v6" ]] && echo "$v6"

    echo
    echo "备份完成。"
}

# ==========================================================
# 删除本工具管理的规则
# ==========================================================

remove_marked_rules() {
    local cmd="$1"
    local numbers
    local number

    while true; do

        numbers=$(
            "$cmd" -t nat -L PREROUTING \
                -n --line-numbers 2>/dev/null |
            awk '$1 ~ /^[0-9]+$/ && /oracle-udp-manager/ {print $1}' |
            sort -rn
        )

        [[ -z "$numbers" ]] && break

        while read -r number; do
            [[ -n "$number" ]] || continue
            "$cmd" -t nat -D PREROUTING "$number" || return 1
        done <<< "$numbers"
    done
}

# ==========================================================
# 删除旧版无标记规则
# ==========================================================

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

    echo "清理 IPv4 本工具管理的规则..."
    remove_marked_rules iptables

    echo "兼容清理原始脚本固定规则..."
    remove_exact_legacy iptables ens3 "48000:50000" 443

    if ip6tables -t nat -S PREROUTING >/dev/null 2>&1; then
        echo "清理 IPv6 本工具管理的规则..."
        remove_marked_rules ip6tables

        remove_exact_legacy ip6tables ens3 "48000:50000" 443
    else
        echo "IPv6 NAT 不可用，跳过。"
    fi

    echo
    echo "本工具规则清理完成。"
    echo "其他应用及 Docker 规则不会主动删除。"
}

# ==========================================================
# 应用 UDP 转发规则
# ==========================================================

apply_rules() {
    echo
    echo "========== 安装 UDP 转发规则 =========="

    if [[ -z "$IFACE" ]] || ! valid_iface "$IFACE"; then
        echo "网卡无效，请先选择网卡。"
        return 1
    fi

    if (( PORT_START < 1 ||
          PORT_END > 65535 ||
          PORT_START > PORT_END ||
          TARGET_PORT < 1 ||
          TARGET_PORT > 65535 )); then

        echo "端口配置无效。"
        return 1
    fi

    echo
    echo "即将安装以下规则："
    echo "网卡：$IFACE"
    echo "协议：UDP"
    echo "跳跃范围：$PORT_START-$PORT_END"
    echo "目标端口：$TARGET_PORT"

    echo
    read -rp "是否备份当前防火墙规则？[y/N]：" backup

    if [[ "$backup" =~ ^[Yy]$ ]]; then
        backup_rules || {
            echo "备份失败，取消安装。"
            return 1
        }
    fi

    echo
    read -rp "确认安装？[Y/n]：" confirm

    if [[ "$confirm" =~ ^[Nn]$ ]]; then
        echo "已取消安装。"
        return 0
    fi

    # 先清理本工具管理的旧规则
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

        echo "IPv4 规则安装失败。"
        return 1
    fi

    echo "IPv4 规则安装成功。"

    # IPv6 独立处理
    if ip6tables -t nat -S PREROUTING >/dev/null 2>&1; then

        if ip6tables -t nat -I PREROUTING 1 \
            -i "$IFACE" \
            -p udp \
            --dport "$PORT_START:$PORT_END" \
            -m comment --comment "$COMMENT" \
            -j REDIRECT \
            --to-ports "$TARGET_PORT"; then

            echo "IPv6 规则安装成功。"
        else
            echo "IPv6 规则安装失败，不影响 IPv4。"
        fi
    else
        echo "系统不支持 IPv6 NAT，跳过 IPv6。"
    fi

    if ! save_config; then
        echo "警告：规则已安装，但配置文件保存失败。"
    fi

    echo
    echo "是否保存规则以便服务器重启后恢复？"

    if command -v netfilter-persistent >/dev/null 2>&1; then

        read -rp "保存防火墙规则？[Y/n]：" persist

        if [[ ! "$persist" =~ ^[Nn]$ ]]; then
            if netfilter-persistent save; then
                echo "持久化保存成功。"
            else
                echo "持久化保存失败。"
            fi
        fi

    else
        echo "尚未安装 iptables-persistent。"
        echo "可以返回主菜单选择 8 安装持久化工具。"
    fi

    echo
    echo "UDP 转发规则安装完成！"
}

# ==========================================================
# 安装规则选择菜单
# ==========================================================

install_rule_menu() {
    while true; do

        echo
        echo "=============================================="
        echo "             UDP 转发规则安装"
        echo "=============================================="
        echo
        echo "  1. 使用已保存的配置安装"
        echo "  2. 手动输入网卡和端口安装"
        echo
        echo "  0. 返回主菜单"
        echo
        echo "=============================================="

        read -rp "请选择操作 [0-2]：" choice

        case "$choice" in
            1)
                if [[ ! -f "$STATE_FILE" ]]; then
                    echo "没有已保存的配置。"
                    echo "请先选择手动输入。"
                    continue
                fi

                load_config

                if [[ -z "$IFACE" ]] ||
                   ! valid_iface "$IFACE"; then

                    echo "网卡配置无效，请重新选择。"
                    continue
                fi

                apply_rules
                ;;
            2)
                modify_config || continue
                apply_rules
                ;;
            0)
                return
                ;;
            *)
                echo "无效选项。"
                ;;
        esac
    done
}

# ==========================================================
# 查看当前防火墙规则
# ==========================================================

show_rules() {
    echo
    echo "========== IPv4 PREROUTING =========="

    iptables -t nat -L PREROUTING \
        -n -v --line-numbers 2>/dev/null ||
        echo "IPv4 规则不可读取。"

    echo
    echo "========== IPv6 PREROUTING =========="

    if ip6tables -t nat -L PREROUTING \
        -n -v --line-numbers 2>/dev/null; then
        :
    else
        echo "IPv6 NAT 不可用。"
    fi

    echo
    echo "========== 本工具当前配置 =========="
    show_active_status
}

# ==========================================================
# UDP 监听测试
# ==========================================================

udp_test() {
    echo
    echo "========== UDP 监听测试 =========="

    if ! command -v nc >/dev/null 2>&1; then
        echo "请先选择菜单 8 安装必要工具。"
        return
    fi

    echo
    echo "目标 UDP 监听端口：$TARGET_PORT"
    echo
    echo "Mac / Linux 客户端发送："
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
    read -rp "按回车开始监听，Ctrl+C 退出..."

    echo "正在监听 UDP $TARGET_PORT ..."
    nc -u -l -p "$TARGET_PORT"
}

# ==========================================================
# 安装持久化工具
# ==========================================================

install_persistence() {
    echo
    echo "========== 安装持久化工具 =========="

    if ! command -v apt-get >/dev/null 2>&1; then
        echo "当前系统不支持 apt-get。"
        return 1
    fi

    echo "将安装以下工具："
    echo "iptables-persistent"
    echo "netfilter-persistent"
    echo "iptables"
    echo "iproute2"
    echo "netcat-openbsd"
    echo "tcpdump"

    echo
    read -rp "确认安装？[Y/n]：" confirm

    if [[ "$confirm" =~ ^[Nn]$ ]]; then
        echo "已取消安装。"
        return
    fi

    apt-get update || return 1

    DEBIAN_FRONTEND=noninteractive apt-get install -y \
        iptables \
        iptables-persistent \
        netfilter-persistent \
        iproute2 \
        netcat-openbsd \
        tcpdump

    if command -v netfilter-persistent >/dev/null 2>&1; then
        echo
        echo "持久化工具安装成功！"
    else
        echo "安装可能失败，请检查 apt 错误信息。"
        return 1
    fi
}

# ==========================================================
# 主菜单
# ==========================================================

main_menu() {
    while true; do

        clear 2>/dev/null || true

        echo "=============================================="
        echo "       Oracle Cloud UDP 端口跳跃管理工具"
        echo "=============================================="

        show_active_status

        echo
        echo "----------------------------------------------"
        echo "  1. 清理可能存在的旧规则"
        echo "  2. 安装/添加 UDP 转发规则"
        echo "  3. 查看当前防火墙规则"
        echo "  4. UDP 监听测试"
        echo "  5. 修改端口/跳跃范围配置"
        echo "  6. 备份当前防火墙规则"
        echo "  7. 自动检测并选择网卡"
        echo "  8. 安装持久化工具 (iptables-persistent)"
        echo
        echo "  0. 退出脚本"
        echo "=============================================="

        read -rp "请选择操作 [0-8]：" choice

        case "$choice" in

            1)
                clean_rules

                echo
                read -rp "是否保存清理后的规则？[Y/n]：" answer

                if [[ ! "$answer" =~ ^[Nn]$ ]]; then
                    if command -v netfilter-persistent >/dev/null 2>&1; then
                        netfilter-persistent save
                        echo "规则保存完成。"
                    else
                        echo "未安装持久化工具，请选择菜单 8。"
                    fi
                fi
                ;;

            2)
                install_rule_menu
                ;;

            3)
                show_rules
                ;;

            4)
                udp_test
                ;;

            5)
                modify_config
                ;;

            6)
                backup_rules
                ;;

            7)
                choose_interface
                ;;

            8)
                install_persistence
                ;;

            0)
                echo "退出 UDP 管理工具。"
                exit 0
                ;;

            *)
                echo "无效选项，请重新选择。"
                ;;
        esac

        pause_menu
    done
}

# ==========================================================
# 启动入口
# ==========================================================

load_config

if [[ -z "$IFACE" ]]; then
    IFACE=$(detect_default_iface || true)
fi

# 启动只读取状态，不安装、不清理、不修改规则
main_menu
