# UDP 端口跳跃/转发 (Hysteria2 UDP Hop) 一键管理脚本

这是一个用于在 Linux 服务器（如甲骨文云、阿里云、腾讯云等）上快速配置 **UDP 端口跳跃（Port Hopping）** 的交互式管理脚本。

尤其针对 **Docker 环境** 做了特殊优化，确保转发规则不会被 Docker 的默认 NAT 规则拦截。

## ✨ 特性

- 🚀 **极简一键运行**：复制粘贴即可自动下载并运行。
- 🔍 **纯状态面板**：自动检测系统当前真实生效的网卡、跳跃范围和目标端口。
- 🛡️ **防 Docker 截胡**：自动将转发规则插入到 `iptables` 的最前端（`-I PREROUTING 1`），解决复杂环境下的转发失效问题。
- ⚙️ **持久化保存**：内置一键安装 `iptables-persistent`，重启不丢失规则。
- 📡 **内置测试工具**：自动获取公网 IP，并生成 Mac/Linux 与 Windows 的 UDP 测试命令。

## 🚀 一键安装与使用

> **提示**：请确保以 `root` 权限运行。如果你的系统没有 `curl`，请先执行 `apt update && apt install -y curl`。

在 SSH 终端中，复制并运行以下命令：

```bash
bash <(curl -fLsS [https://raw.githubusercontent.com/kakbga/ruleset-routing/refs/heads/main/scripts/hysteria2.sh](https://raw.githubusercontent.com/kakbga/ruleset-routing/refs/heads/main/scripts/hysteria2.sh))
```

## 🛡️ 安全运行模式（推荐）

先下载脚本并审查内容后再执行：

```bash
curl -fLsS [https://raw.githubusercontent.com/kakbga/ruleset-routing/refs/heads/main/scripts/hysteria2.sh](https://raw.githubusercontent.com/kakbga/ruleset-routing/refs/heads/main/scripts/hysteria2.sh) -o hysteria2.sh && chmod +x hysteria2.sh && bash hysteria2.sh
```

## 📖 脚本功能说明

交互菜单界面示例：

```text
==============================================
        UDP端口跳跃/转发
==============================================
  当前网卡： 未配置
  跳跃范围： 未配置
  目标端口： 未配置
==============================================
1. 应用预设配置
2. 清理所有规则
3. 查看当前规则
4. UDP 监听测试
5. 修改预设配置
6. 安装持久化工具
0. 退出
==============================================
```

菜单项详细说明：

1. **应用预设配置**：添加 UDP 端口转发规则，并询问是否将其插到第一顺位（防止被 Docker 规则拦截），添加后自动保存。
2. **清理所有规则**：删除当前配置的转发规则并保存。
3. **查看当前规则**：输出 `iptables -t nat -L PREROUTING -n -v --line-numbers` 的结果，可查看流量计数器。
4. **UDP 监听测试**：自动获取服务器公网 IP，并生成本地电脑的测试命令，用于验证端口转发是否打通。
5. **修改预设配置**：交互式修改跳跃范围（默认 `48000:50000`）、目标端口（默认 `443`）等。
6. **安装持久化工具**：安装 `iptables-persistent`；如果未安装，应用规则时会自动提示。

## ⚠️ 重要注意事项

- **云厂商安全组**：本脚本只处理服务器内部的 `iptables` 防火墙。请务必前往云服务商控制台（如甲骨文 VCN 安全列表），放行对应的 UDP 端口范围（如 `48000-50000`）和目标端口（如 `443`）。
- **Docker 兼容性**：脚本默认使用 `-I` 插入规则。如果你的机器上有 Docker，脚本会将规则插到最前面，避免被 `ADDRTYPE match dst-type LOCAL` 拦截。
- **配置文件路径**：脚本使用 `netfilter-persistent save` 持久化，规则最终保存在 `/etc/iptables/rules.v4`。