# dsh-web-ipcleaner

一个 DSH / Claude Code 技能：诊断并修复"**网页出口和 DNS 解析路径不在同一个地方**"。

典型触发场景是你打开某个 IP 检测页，它告诉你：

> 权威 DNS 收到了 183.192.139.0/24（中国）的 ECS 子网，与网页出口所在的新加坡不同。

而你的电脑明明开着 TUN。这个仓库就是为这一句话准备的。

## 它解决什么

TUN 只决定 IP 包从哪块网卡出去，不决定域名由谁解析。当内核的 `respect-rules` 是 `false`，它问上游解析器的那一跳会直接走物理网卡；国内解析器于是拿到你的真实 IP，按 RFC 7871 把你的 /24 作为 ECS 转给权威服务器。流量照旧在境外，但 DNS 这条线上留下了你的真实网段。

更隐蔽的一层：就算把 DNS 也塞进代理，用主机名形式的 DoH（`https://dns.google/dns-query`）时，内核可能优先用 IPv6 连接，解析器看到的是节点另一个国家的 v6 段，ECS 依旧和出口对不上。修法是钉 IPv4 字面量端点。

这个技能把上述判断变成可测量的流程：**采集 → 判定 → 最小改动 → 热重载 → 验收 → 回滚**。

## 安装

```bash
git clone https://github.com/EricWang1358/dsh-web-ipcleaner.git ~/.agents/skills/web-ipcleaner
```

Windows 下目标目录是 `C:\Users\<you>\.agents\skills\web-ipcleaner`。DSH 的技能目录是热发现的，复制进去即生效，不需要重启。

## 快速开始

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/probe.ps1   # 采集环境事实
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/ecs.ps1     # 量 ECS 与出口
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/patch-dns.ps1 -DryRun
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/patch-dns.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/reload.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/verify.ps1
```

全部脚本只依赖 Windows 自带的 PowerShell 5.1；`patch-dns.ps1` 在有 PyYAML 时会额外做一次解析校验，没有也能跑。

## 适用与不适用

适用：mihomo 内核系客户端（Clash-Neo、Clash Verge Rev、Mihomo Party 等），Windows。

不适用：sing-box 的 `dns` 块字段名不同（见 `references/clients.md` 的说明）；Linux/macOS 路径不同；以及——如果你的问题是**网页流量真的漏了**（WebRTC、分应用路由、IPv6 直连），这个技能不覆盖，请别硬套。

## 安全

脚本会改你机器上的 DNS 配置。它们一律**先备份再写**，备份文件名带时间戳；`rollback.ps1` 一条命令恢复。热重载走控制管道，不会断网。改动前会先 dry-run 给你看。

## 结构

```
SKILL.md                        技能主文件（判定矩阵 + 配方 + 流程）
references/clients.md           各客户端配置路径与控制端点
references/mihomo-dns-internals.md   DNS 字段语义、ECS 原理、IPv6 陷阱
references/troubleshooting.md    症状 → 原因 → 处置
scripts/probe.ps1               采集事实
scripts/ecs.ps1                 量 ECS 并给判定
scripts/patch-dns.ps1           幂等改写 DNS 块
scripts/reload.ps1              热重载（管道优先，HTTP 兜底）
scripts/verify.ps1              三项验收
scripts/rollback.ps1            回滚
```

## License

MIT
