#!/bin/bash

# ==========================================
# 📌 配置区：你可以直接在这里修改默认值
# ==========================================
# 默认网卡 (留空则自动检测，你也可以强制指定如 "ens3")
DEFAULT_NET_IF=""

# 默认端口跳跃范围
DEFAULT_DPORT_RANGE="48000:50000"

# 默认目标转发端口
DEFAULT_TPORT="443"

# 默认 UDP 测试监听端口
DEFAULT_TEST_PORT="12345"
# ==========================================

# 颜色定义
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
CYAN='\033[0;36m'
NC='\033[0m'

# 初始化变量
if [ -z "$DEFAULT_NET_IF" ]; then
    ETH=$(ip route show default | awk '/default/ {print $5}' | head -n 1)
    if [ -z "$ETH" ]; then
        echo -e "${RED}未能自动检测到网卡，请在脚本配置区手动指定 DEFAULT_NET_IF。${NC}"
        exit 1
    fi
else
    ETH=$DEFAULT_NET_IF
fi

DPORT_RANGE=$DEFAULT_DPORT_RANGE
TPORT=$DEFAULT_TPORT
TEST_PORT=$DEFAULT_TEST_PORT

# 核心功能函数
install_tools() {
    echo -e "${YELLOW}即将执行：apt update && apt install -y iptables-persistent${NC}"
    read -p "是否继续？[Y/n]: " confirm
    if [[ "$confirm" =~ ^[Yy]$ ]] || [ -z "$confirm" ]; then
        apt update && apt install -y iptables-persistent
        echo -e "${GREEN}安装完成。${NC}"
    else
        echo -e "${RED}已取消。${NC}"
    fi
}

clean_rules() {
    echo -e "${YELLOW}即将清理以下旧规则 (如果存在)：${NC}"
    echo "  - IPv4: 网卡 $ETH, 端口 $DPORT_RANGE -> 重定向到 $TPORT"
    echo "  - IPv6: 网卡 $ETH, 端口 $DPORT_RANGE -> 重定向到 $TPORT"
    read -p "是否继续？[Y/n]: " confirm
    if [[ "$confirm" =~ ^[Yy]$ ]] || [ -z "$confirm" ]; then
        iptables -t nat -D PREROUTING -i $ETH -p udp --dport $DPORT_RANGE -j REDIRECT --to-ports $TPORT 2>/dev/null
        ip6tables -t nat -D PREROUTING -i $ETH -p udp --dport $DPORT_RANGE -j REDIRECT --to-ports $TPORT 2>/dev/null
        netfilter-persistent save > /dev/null 2>&1
        echo -e "${GREEN}旧规则清理完毕。${NC}"
    else
        echo -e "${RED}已取消。${NC}"
    fi
}

add_rules() {
    echo -e "${YELLOW}即将执行以下操作：${NC}"
    echo "  1. 默默清理一次可能存在的旧规则"
    echo "  2. 添加 IPv4 规则到第 1 位: $ETH UDP $DPORT_RANGE -> $TPORT"
    echo "  3. 添加 IPv6 规则到第 1 位: $ETH UDP $DPORT_RANGE -> $TPORT"
    echo "  4. 保存规则 (netfilter-persistent save)"
    read -p "是否继续？[Y/n]: " confirm
    if [[ "$confirm" =~ ^[Yy]$ ]] || [ -z "$confirm" ]; then
        # 先默默清理
        iptables -t nat -D PREROUTING -i $ETH -p udp --dport $DPORT_RANGE -j REDIRECT --to-ports $TPORT 2>/dev/null
        ip6tables -t nat -D PREROUTING -i $ETH -p udp --dport $DPORT_RANGE -j REDIRECT --to-ports $TPORT 2>/dev/null
        
        iptables -t nat -I PREROUTING 1 -i $ETH -p udp --dport $DPORT_RANGE -j REDIRECT --to-ports $TPORT
        ip6tables -t nat -I PREROUTING 1 -i $ETH -p udp --dport $DPORT_RANGE -j REDIRECT --to-ports $TPORT
        netfilter-persistent save
        echo -e "${GREEN}规则已插入并保存！${NC}"
    else
        echo -e "${RED}已取消。${NC}"
    fi
}

view_rules() {
    echo -e "${YELLOW}====== 当前 IPv4 NAT 规则 ======${NC}"
    iptables -t nat -L PREROUTING -n -v --line-numbers
    echo ""
    echo -e "${YELLOW}====== 当前 IPv6 NAT 规则 ======${NC}"
    ip6tables -t nat -L PREROUTING -n -v --line-numbers
}

udp_test() {
    echo -e "${YELLOW}即将在 $TEST_PORT 端口启动 UDP 监听测试。${NC}"
    echo -e "请确保你在本地电脑上向此服务器的 ${GREEN}$TEST_PORT${NC} 端口发送 UDP 数据包。"
    read -p "是否开始监听？[Y/n]: " confirm
    if [[ "$confirm" =~ ^[Yy]$ ]] || [ -z "$confirm" ]; then
        echo -e "${GREEN}开始监听 $TEST_PORT ... (按 Ctrl+C 退出测试并返回菜单)${NC}"
        nc -ul -p $TEST_PORT
    else
        echo -e "${RED}已取消。${NC}"
    fi
}

change_config() {
    echo -e "${CYAN}--- 修改配置 ---${NC}"
    read -p "请输入端口跳跃范围 (当前 $DPORT_RANGE，回车跳过): " input_range
    if [ ! -z "$input_range" ]; then
        DPORT_RANGE=$input_range
    fi
    read -p "请输入目标转发端口 (当前 $TPORT，回车跳过): " input_tport
    if [ ! -z "$input_tport" ]; then
        TPORT=$input_tport
    fi
    read -p "请输入测试用的 UDP 监听端口 (当前 $TEST_PORT，回车跳过): " input_test
    if [ ! -z "$input_test" ]; then
        TEST_PORT=$input_test
    fi
    echo -e "${GREEN}临时配置已更新！请通过菜单选项 3 重新应用规则。${NC}"
}

# 主菜单循环
while true; do
    echo -e "\n=============================================="
    echo -e "  ${CYAN}甲骨文 UDP 端口跳跃/转发 管理脚本${NC}"
    echo -e "  当前网卡: ${GREEN}$ETH${NC}"
    echo -e "  跳跃范围: ${GREEN}$DPORT_RANGE${NC} -> 目标端口: ${GREEN}$TPORT${NC}"
    echo -e "  测试端口: ${GREEN}$TEST_PORT${NC}"
    echo -e "=============================================="
    echo "1. 安装持久化工具 (iptables-persistent)"
    echo "2. 清理可能存在的旧规则"
    echo "3. 将规则插入到 第 1 位 (应用并保存)"
    echo "4. 查看当前规则"
    echo "5. UDP 监听测试"
    echo "6. 修改端口/跳跃范围配置 (临时生效)"
    echo "0. 退出脚本"
    echo -e "=============================================="
    read -p "请输入选项数字 [0-6]: " choice

    case $choice in
        1) install_tools ;;
        2) clean_rules ;;
        3) add_rules ;;
        4) view_rules ;;
        5) udp_test ;;
        6) change_config ;;
        0) echo -e "${GREEN}退出脚本。${NC}"; exit 0 ;;
        *) echo -e "${RED}无效选项，请重新输入。${NC}" ;;
    esac
done