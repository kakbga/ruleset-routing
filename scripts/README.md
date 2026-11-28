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
bash <(curl -fLsS https://raw.githubusercontent.com/kakbga/ruleset-routing/refs/heads/main/scripts/hysteria2.sh)
```