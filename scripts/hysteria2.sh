#!/bin/bash

# 颜色定义
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
CYAN='\033[0;36m'
BLUE='\033[0;34m'
NC='\033[0m'

# 兼容你的变量名
bblue='\033[0;34m'
plain='\033[0m'

# ==========================================
# 📌 内部默认配置
# ==========================================
ETH=$(ip route show default | awk '/default/ {print $5}' | head -n 1)
[ -z "$ETH" ] && ETH="eth0"

TARGET_RANGE="48000:50000"
START_PORT=$(echo $TARGET_RANGE | cut -d':' -f1)
END_PORT=$(echo $TARGET_RANGE | cut -d':' -f2)

TARGET_TPORT="443"
TEST_PORT="443"

# 头部 Logo
logo() {
    echo -e "${bblue} __    ____  _   _______   ______  ________ ${plain}"
    echo -e "${bblue}/ /   / __ \/ | / /__  /  / ____/ /  _/ __ \ ${plain}"
    echo -e "${bblue}/ /   / / / /  |/ /  / /  / __/    / // / / / ${plain}"
    echo -e "${bblue}/ /___/ /_/ / /|  /  / /__/ /____ _/ // /_/ / ${plain}"
    echo -e "${bblue}\____/\____/_/ |_/  /____/_____(_)___/\____/  ${plain}"
    echo -e "══════════════════════════"
    echo -e "      ${CYAN}Hysteria2管理工具${NC}"
    echo -e "══════════════════════════"
    echo -e " 作者：kakbga & by Q"
    echo -e " 项目：https://github.com/kakbga"
    echo -e "══════════════════════════"
}

# 核心功能函数
check_persistent_installed() {
    if ! command -v netfilter-persistent &> /dev/null; then
        echo -e "${RED}警告：未检测到 netfilter-persistent 工具！${NC}"
        echo -e "${YELLOW}如果不安装，规则只会在内存中生效，重启后会丢失。${NC}"
        read -p "是否现在安装？[Y/n]: " install_now
        if [[ "$install_now" =~ ^[Yy]$ ]] || [ -z "$install_now" ]; then
            install_tools
        else
            return 1
        fi
    fi
    return 0
}

install_tools() {
    echo -e "${YELLOW}即将安装 iptables-persistent...${NC}"
    read -p "是否继续？[Y/n]: " confirm
    if [[ "$confirm" =~ ^[Yy]$ ]] || [ -z "$confirm" ]; then
        apt update && apt install -y iptables-persistent
    else
        echo -e "${RED}已取消安装。${NC}"
    fi
}

clean_rules() {
    read -p "确认清理所有与 UDP 端口跳跃相关的 IPv4 规则？[Y/n]: " confirm
    if [[ "$confirm" =~ ^[Yy]$ ]] || [ -z "$confirm" ]; then
        iptables -t nat -L PREROUTING -n --line-numbers | grep "redir ports" | awk '{print $1}' | sort -rn | while read line; do
            iptables -t nat -D PREROUTING $line
        done
        check_persistent_installed && netfilter-persistent save > /dev/null 2>&1
        echo -e "${GREEN}清理指令已执行。${NC}"
    else
        echo -e "${RED}已取消清理。${NC}"
    fi
}

add_rules() {
    echo -e "${YELLOW}即将添加规则：网卡 $ETH, 范围 $TARGET_RANGE -> 端口 $TARGET_TPORT${NC}"
    read -p "是否将规则插到第 1 位？[Y/n]: " insert_first
    CMD="-I PREROUTING 1"
    [[ "$insert_first" =~ ^[Nn]$ ]] && CMD="-A PREROUTING"

    read -p "确认添加并保存？[Y/n]: " confirm
    if [[ "$confirm" =~ ^[Yy]$ ]] || [ -z "$confirm" ]; then
        iptables -t nat -D PREROUTING -i $ETH -p udp --dport $TARGET_RANGE -j REDIRECT --to-ports $TARGET_TPORT 2>/dev/null
        iptables -t nat $CMD -i $ETH -p udp --dport $TARGET_RANGE -j REDIRECT --to-ports $TARGET_TPORT
        echo -e "${GREEN}规则已添加到内存！${NC}"
        if check_persistent_installed; then
            netfilter-persistent save
            echo -e "${GREEN}规则已持久化保存！${NC}"
        fi
    else
        echo -e "${RED}已取消添加。${NC}"
    fi
}

view_rules() {
    echo -e "${YELLOW}====== 当前 IPv4 NAT 规则 ======${NC}"
    iptables -t nat -L PREROUTING -n -v --line-numbers
}

udp_test() {
    PUBLIC_IP=$(curl -s --max-time 2 https://ipinfo.io/ip || curl -s --max-time 2 https://ifconfig.me)
    [ -z "$PUBLIC_IP" ] && PUBLIC_IP="你的服务器公网IP"

    clear
    echo -e "${CYAN}==============================================${NC}"
    echo -e "${YELLOW}请在你的【本地电脑】上执行以下命令，进行 UDP 测试：${NC}"
    echo -e ""
    echo -e "${GREEN}# Mac 或 Linux 电脑：打开终端，运行：${NC}"
    echo -e "nc -u $PUBLIC_IP $TARGET_TPORT"
    echo -e ""
    echo -e "${GREEN}# Windows 电脑：打开 PowerShell，运行以下脚本发送测试数据包：${NC}"
    echo -e "\$udp = New-Object System.Net.Sockets.UdpClient"
    echo -e "\$bytes = [Text.Encoding]::ASCII.GetBytes(\"hello\")"
    echo -e "\$udp.Send(\$bytes, \$bytes.Length, \"$PUBLIC_IP\", $TARGET_TPORT)"
    echo -e "\$udp.Close()"
    echo -e "${CYAN}==============================================${NC}"
    echo -e "${YELLOW}提示：本地电脑发送完数据后，此界面如果出现 \"hello\"，则说明转发成功！${NC}"
    
    read -p "是否在服务器端开始监听？[Y/n]: " confirm
    if [[ "$confirm" =~ ^[Yy]$ ]] || [ -z "$confirm" ]; then
        echo -e "${GREEN}正在监听 $TARGET_TPORT 端口，按 Ctrl+C 退出...${NC}"
        nc -ul -p $TARGET_TPORT
    else
        echo -e "${RED}已取消监听测试。${NC}"
    fi
}

change_config() {
    echo -e "\n${CYAN}--- 手动安装配置 ---${NC}"
    read -p "1. 网卡名 (默认 $ETH): " input_eth
    if [ -n "$input_eth" ]; then ETH=$input_eth; else echo -e "   -> 保持默认: $ETH"; fi
    
    read -p "2. 跳跃起始端口 (默认 $START_PORT): " input_start
    if [ -n "$input_start" ]; then START_PORT=$input_start; else echo -e "   -> 保持默认: $START_PORT"; fi
    
    read -p "3. 跳跃结束端口 (默认 $END_PORT): " input_end
    if [ -n "$input_end" ]; then END_PORT=$input_end; else echo -e "   -> 保持默认: $END_PORT"; fi
    TARGET_RANGE="${START_PORT}:${END_PORT}"
    
    read -p "4. 目标端口 (默认 $TARGET_TPORT): " input_tport
    if [ -n "$input_tport" ]; then TARGET_TPORT=$input_tport; else echo -e "   -> 保持默认: $TARGET_TPORT"; fi
    
    read -p "5. 测试端口 (默认 $TEST_PORT): " input_test
    if [ -n "$input_test" ]; then TEST_PORT=$input_test; else echo -e "   -> 保持默认: $TEST_PORT"; fi
    
    echo ""
    add_rules
}

# ==========================================
# 🌟 Hysteria2 专属功能
# ==========================================
install_hy2() {
    echo -e "${YELLOW}即将执行 Hysteria2 官方安装脚本...${NC}"
    bash <(curl -fsSL https://get.hy2.sh/)
}

uninstall_hy2() {
    echo -e "${RED}警告：即将卸载 Hysteria2！${NC}"
    read -p "确认卸载？[Y/n]: " confirm
    if [[ "$confirm" =~ ^[Yy]$ ]] || [ -z "$confirm" ]; then
        bash <(curl -fsSL https://get.hy2.sh/) --remove
    else
        echo -e "${RED}已取消卸载。${NC}"
    fi
}

edit_hy2_config() {
    if [ -f "/etc/hysteria/config.yaml" ]; then
        nano /etc/hysteria/config.yaml
    else
        echo -e "${RED}未找到配置文件 /etc/hysteria/config.yaml，请确认是否已安装 Hysteria2。${NC}"
    fi
}

# ==========================================
# 🌟 核心：纯状态显示
# ==========================================
check_actual_status() {
    local actual_nic=$(iptables-save -t nat 2>/dev/null | grep "PREROUTING" | grep "REDIRECT" | grep -oE '\-i [^ ]+' | awk '{print $2}' | head -n 1)
    [ -z "$actual_nic" ] && actual_nic="全部网卡 (默认: $ETH)"

    local sys_rule=$(iptables -t nat -L PREROUTING -n 2>/dev/null | grep "redir ports")
    
    if [ -z "$sys_rule" ]; then
        DISP_NIC="${RED}未配置${NC}"
        DISP_RANGE="${RED}未配置${NC}"
        DISP_TPORT="${RED}未配置${NC}"
    else
        local actual_range=$(echo "$sys_rule" | grep -o 'dpts:[0-9:]*' | cut -d':' -f2-)
        local actual_tport=$(echo "$sys_rule" | grep -o 'ports [0-9]*' | awk '{print $2}')
        actual_range=$(echo $actual_range | awk '{print $1}')
        actual_tport=$(echo $actual_tport | awk '{print $1}')
        
        DISP_NIC="${GREEN}已配置 ($actual_nic)${NC}"
        DISP_RANGE="${GREEN}已配置 ($actual_range)${NC}"
        DISP_TPORT="${GREEN}已配置 ($actual_tport)${NC}"
    fi
}

# ==========================================
# 🚀 主菜单循环
# ==========================================
while true; do
    clear
    logo
    check_actual_status
    
    echo -e "  当前网卡： $DISP_NIC"
    echo -e "  跳跃范围： $DISP_RANGE"
    echo -e "  目标端口： $DISP_TPORT"
    echo -e "────${CYAN}UDP端口跳跃/转发${NC}─────"
    echo "1. 应用预设配置"
    echo "2. 清理所有规则"
    echo "3. 查看当前规则"
    echo "4. UDP 监听测试"
    echo "5. 手动修改配置"
    echo "6. 安装持久化工具"
    echo -e "────${GREEN}Hysteria2官网脚本${NC}────"
    echo "7. 安装 Hysteria2"
    echo "8. 卸载 Hysteria2"
    echo "9. 编辑 Hysteria2 配置文件"
    echo "10. 设置开机自启"
    echo "11. 重启 Hysteria2"
    echo "12. 查看运行状态"
    echo "13. 查询服务端日志"
    echo -e "──────────────────────────"
    echo "0. 退出脚本"
    echo -e "══════════════════════════"
    read -p "请输入选项 [0-13]: " choice

    case $choice in
        1) add_rules ;;
        2) clean_rules ;;
        3) view_rules ;;
        4) udp_test ;;
        5) change_config ;;
        6) install_tools ;;
        7) install_hy2 ;;
        8) uninstall_hy2 ;;
        9) edit_hy2_config ;;
        10) systemctl enable --now hysteria-server.service ;;
        11) systemctl restart hysteria-server.service ;;
        12) systemctl status hysteria-server.service --no-pager ;;
        13) journalctl --no-pager -e -u hysteria-server.service ;;
        0) echo -e "${GREEN}脚本已退出。${NC}"; exit 0 ;;
        *) echo -e "${RED}无效选项。${NC}" ;;
    esac
    
    # 执行完一个操作后，提示用户按回车返回主菜单，避免刷屏
    if [[ "$choice" != "0" ]]; then
        echo ""
        read -p "操作完成，按回车键返回主菜单..." dummy
    fi
done
