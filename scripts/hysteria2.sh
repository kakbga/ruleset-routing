#!/bin/bash

# 颜色定义
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
CYAN='\033[0;36m'
NC='\033[0m'

# 1. 自动获取网卡（默认值）
ETH=$(ip route show default | awk '/default/ {print $5}' | head -n 1)
if [ -z "$ETH" ]; then
    ETH="eth0" # 实在没获取到就默认填 eth0 占位
fi

# 2. 预设默认参数（将在这里显示，可进菜单修改）
DPORT_RANGE="48000:50000"
TPORT="443"
TEST_PORT="12345"
USE_IPV6="n"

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

change_config() {
    echo -e "\n${CYAN}--- 修改配置 ---${NC}"
    echo "当前配置："
    echo "  网卡: $ETH"
    echo "  跳跃范围: $DPORT_RANGE"
    echo "  目标端口: $TPORT"
    echo "  测试端口: $TEST_PORT"
    echo "  处理 IPv6: $USE_IPV6"
    echo "------------------------"
    
    read -p "1. 请输入端口跳跃范围 (回车跳过): " input_range
    [ ! -z "$input_range" ] && DPORT_RANGE=$input_range
    
    read -p "2. 请输入目标转发端口 (回车跳过): " input_tport
    [ ! -z "$input_tport" ] && TPORT=$input_tport
    
    read -p "3. 请输入 UDP 测试端口 (回车跳过): " input_test
    [ ! -z "$input_test" ] && TEST_PORT=$input_test
    
    read -p "4. 是否处理 IPv6? [y/N] (回车跳过): " input_ipv6
    if [[ "$input_ipv6" =~ ^[Yy]$ ]]; then
        USE_IPV6="y"
    elif [[ "$input_ipv6" =~ ^[Nn]$ ]]; then
        USE_IPV6="n"
    fi
    
    echo -e "${GREEN}配置已更新！请选 3 应用规则。${NC}"
}

# 主菜单循环
while true; do
    echo -e "\n=============================================="
    echo -e "  ${CYAN}UDP 端口跳跃/转发 管理脚本${NC}"
    echo -e "  当前网卡: ${GREEN}$ETH${NC}"
    echo -e "  跳跃范围: ${GREEN}$DPORT_RANGE${NC} -> 目标端口: ${GREEN}$TPORT${NC}"
    echo -e "  测试端口: ${GREEN}$TEST_PORT${NC}  |  处理 IPv6: ${GREEN}$USE_IPV6${NC}"
    echo -e "=============================================="
    echo "1. 安装持久化工具 (iptables-persistent)"
    echo "2. 清理可能存在的旧规则"
    echo "3. 添加/插入规则 (可选择插入到第 1 位)"
    echo "4. 查看当前规则"
    echo "5. UDP 监听测试"
    echo "6. 修改配置 (端口/IPv6开关)"
    echo "0. 退出"
    echo -e "=============================================="
    read -p "请输入选项 [0-6]: " choice

    case $choice in
        1) install_tools ;;
        2) clean_rules ;;
        3) add_rules ;;
        4) view_rules ;;
        5) udp_test ;;
        6) change_config ;;
        0) echo -e "${GREEN}退出。${NC}"; exit 0 ;;
        *) echo -e "${RED}无效选项。${NC}" ;;
    esac
done
