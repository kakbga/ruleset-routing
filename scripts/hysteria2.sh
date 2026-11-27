#!/bin/bash

# 颜色定义
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
CYAN='\033[0;36m'
NC='\033[0m'

clear
echo -e "${CYAN}==============================================${NC}"
echo -e "${CYAN}        UDP 端口跳跃/转发 初始化配置${NC}"
echo -e "${CYAN}==============================================${NC}"

# 1. 自动获取网卡
ETH=$(ip route show default | awk '/default/ {print $5}' | head -n 1)
if [ -z "$ETH" ]; then
    echo -e "${RED}未能自动检测到网卡。${NC}"
    read -p "请手动输入你的网卡名 (如 eth0, ens3): " ETH
    if [ -z "$ETH" ]; then
        echo -e "${RED}网卡名不能为空，退出。${NC}"
        exit 1
    fi
fi

# 2. 交互式输入各项配置
echo -e "\n请按提示输入配置 (直接按回车则使用中括号内的默认值)："

# 端口跳跃范围
read -p "1. 请输入端口跳跃范围 [默认: 48000:50000]: " input_range
DPORT_RANGE=${input_range:-"48000:50000"}

# 目标转发端口
read -p "2. 请输入目标转发端口 [默认: 443]: " input_tport
TPORT=${input_tport:-"443"}

# UDP 测试端口
read -p "3. 请输入 UDP 测试监听端口 [默认: 12345]: " input_test
TEST_PORT=${input_test:-"12345"}

# 是否处理 IPv6
read -p "4. 是否需要同时处理 IPv6 规则? [y/N]: " input_ipv6
if [[ "$input_ipv6" =~ ^[Yy]$ ]]; then
    USE_IPV6="y"
else
    USE_IPV6="n"
fi

echo -e "\n${GREEN}配置完成！当前设定：${NC}"
echo -e "  网卡: $ETH"
echo -e "  跳跃范围: $DPORT_RANGE -> 目标端口: $TPORT"
echo -e "  测试端口: $TEST_PORT"
echo -e "  处理 IPv6: $USE_IPV6"
echo ""

# 核心功能函数
install_tools() {
    echo -e "${YELLOW}即将安装 iptables-persistent...${NC}"
    read -p "是否继续？[Y/n]: " confirm
    if [[ "$confirm" =~ ^[Yy]$ ]] || [ -z "$confirm" ]; then
        apt update && apt install -y iptables-persistent
        echo -e "${GREEN}安装完成。${NC}"
    else
        echo -e "${RED}已取消。${NC}"
    fi
}

clean_rules() {
    echo -e "${YELLOW}即将清理旧规则（网卡 $ETH，端口 $DPORT_RANGE -> $TPORT）...${NC}"
    read -p "是否继续？[Y/n]: " confirm
    if [[ "$confirm" =~ ^[Yy]$ ]] || [ -z "$confirm" ]; then
        iptables -t nat -D PREROUTING -i $ETH -p udp --dport $DPORT_RANGE -j REDIRECT --to-ports $TPORT 2>/dev/null
        if [ "$USE_IPV6" = "y" ]; then
            ip6tables -t nat -D PREROUTING -i $ETH -p udp --dport $DPORT_RANGE -j REDIRECT --to-ports $TPORT 2>/dev/null
        fi
        netfilter-persistent save > /dev/null 2>&1
        echo -e "${GREEN}旧规则清理完毕。${NC}"
    else
        echo -e "${RED}已取消。${NC}"
    fi
}

add_rules() {
    echo -e "${YELLOW}即将添加规则：${NC}"
    echo "  网卡: $ETH"
    echo "  端口范围: $DPORT_RANGE -> 目标端口: $TPORT"
    if [ "$USE_IPV6" = "y" ]; then
        echo "  同时处理 IPv6"
    fi
    read -p "是否将规则插到第 1 位？[Y/n]: " insert_first
    if [[ "$insert_first" =~ ^[Yy]$ ]] || [ -z "$insert_first" ]; then
        CMD="-I PREROUTING 1"
    else
        CMD="-A PREROUTING"
    fi

    read -p "确认添加并保存？[Y/n]: " confirm
    if [[ "$confirm" =~ ^[Yy]$ ]] || [ -z "$confirm" ]; then
        # 先清理一次，避免重复
        iptables -t nat -D PREROUTING -i $ETH -p udp --dport $DPORT_RANGE -j REDIRECT --to-ports $TPORT 2>/dev/null
        if [ "$USE_IPV6" = "y" ]; then
            ip6tables -t nat -D PREROUTING -i $ETH -p udp --dport $DPORT_RANGE -j REDIRECT --to-ports $TPORT 2>/dev/null
        fi
        # 添加规则
        iptables -t nat $CMD -i $ETH -p udp --dport $DPORT_RANGE -j REDIRECT --to-ports $TPORT
        if [ "$USE_IPV6" = "y" ]; then
            ip6tables -t nat $CMD -i $ETH -p udp --dport $DPORT_RANGE -j REDIRECT --to-ports $TPORT
        fi
        netfilter-persistent save
        echo -e "${GREEN}规则已添加并保存！${NC}"
    else
        echo -e "${RED}已取消。${NC}"
    fi
}

view_rules() {
    echo -e "${YELLOW}====== IPv4 NAT 规则 ======${NC}"
    iptables -t nat -L PREROUTING -n -v --line-numbers
    if [ "$USE_IPV6" = "y" ]; then
        echo -e "${YELLOW}====== IPv6 NAT 规则 ======${NC}"
        ip6tables -t nat -L PREROUTING -n -v --line-numbers
    fi
}

udp_test() {
    echo -e "${YELLOW}即将在 $TEST_PORT 端口启动 UDP 监听测试。${NC}"
    read -p "是否开始监听？[Y/n]: " confirm
    if [[ "$confirm" =~ ^[Yy]$ ]] || [ -z "$confirm" ]; then
        echo -e "${GREEN}开始监听 $TEST_PORT ... (Ctrl+C 退出)${NC}"
        nc -ul -p $TEST_PORT
    else
        echo -e "${RED}已取消。${NC}"
    fi
}

# 主菜单
while true; do
    echo -e "\n=============================================="
    echo -e "  ${CYAN}UDP 端口跳跃/转发 管理脚本${NC}"
    echo -e "  网卡: ${GREEN}$ETH${NC}  |  跳跃: ${GREEN}$DPORT_RANGE${NC} -> 目标: ${GREEN}$TPORT${NC}"
    echo -e "  测试端口: ${GREEN}$TEST_PORT${NC}  |  IPv6: ${GREEN}$USE_IPV6${NC}"
    echo -e "=============================================="
    echo "1. 安装持久化工具 (iptables-persistent)"
    echo "2. 清理可能存在的旧规则"
    echo "3. 添加/插入规则 (可选择插入到第 1 位)"
    echo "4. 查看当前规则"
    echo "5. UDP 监听测试"
    echo "0. 退出"
    echo -e "=============================================="
    read -p "请输入选项 [0-5]: " choice

    case $choice in
        1) install_tools ;;
        2) clean_rules ;;
        3) add_rules ;;
        4) view_rules ;;
        5) udp_test ;;
        0) echo -e "${GREEN}退出。${NC}"; exit 0 ;;
        *) echo -e "${RED}无效选项。${NC}" ;;
    esac
done
