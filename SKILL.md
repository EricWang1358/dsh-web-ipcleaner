---
name: web-ipcleaner
description: 诊断并修复"网页出口和 DNS 解析路径不在同一个地方"的上网环境问题——检测页报 DNS 解析路径需注意、ECS 子网与出口地区不同、开了 TUN 还被判定 DNS 泄漏、Clash/mihomo 系客户端把 DNS 送去直连导致权威服务器收到真实网段。只要用户提到 ECS、EDNS Client Subnet、DNS 泄漏、DNS 与出口不一致、IP 检测不干净、"重测还是不过"、"TUN 开了还漏"、想让 DNS 也走代理、或者想把检测洗干净，就用这个技能。不要只凭推理下结论——里面有一套采集脚本、判定矩阵、最小改动配方、热重载与回滚流程。
---

# web-ipcleaner：让 DNS 站在出口旁边

用户通常只给一句话："我明明开着 TUN，为什么检测页说 DNS 解析路径有问题？"

这句话背后至少有四种完全不同的原因，配方各不相同。所以这个技能的第一原则是**先测量，再判断，最后才动手**；第二原则是**改配置必须备份、必须能热重载、必须能回滚**。

## 1. 心智模型：TUN 不管 DNS

TUN 决定的是 IP 包从哪块网卡出去。它**不决定域名由谁解析**。内核拿到域名后，会另外去问上游解析器；这一跳走不走代理，由 `respect-rules` 这类开关决定，跟 TUN 开不开没有关系。所以"网页流量在新加坡、DNS 查询在中国"是完全自洽的配置产物，不是 bug——你只是把两条路径分别配置成了不同的样子。

第二个更容易翻车的点：**解析器看到的是你哪一块地址**。如果内核用主机名形式的 DoH（`https://dns.google/dns-query`、`https://cloudflare-dns.com/dns-query`），它很可能优先走 IPv6 去连；于是解析器看到的是节点 IPv6 段——这个段可能落在跟 IPv4 出口不同的国家。结果就是"已经全走代理了"，ECS 却跑到另一个地区，检测页照样报不一致。

## 2. 三张事实，缺一张别下结论

| 事实 | 怎么拿 | 判读 |
|---|---|---|
| 出口 IP 与地区 | `curl -s https://ipinfo.io/json` | 记 `ip` / `country` |
| 解析器看到的 ECS 与解析器自身出口 | `scripts/ecs.ps1` | 记 `ns` / `ecs` |
| 内核 DNS 配置 | `scripts/probe.ps1` + 读配置块 | 看 `respect-rules` / `nameserver` / `nameserver-policy` / `proxy-server-nameserver` |

`whoami.ds.akahelp.net` 的 TXT 一次返回三组键值：

- `ns` —— 真正去问权威服务器的那台递归解析器的出口 IP
- `ip` —— 解析器看到的客户端地址
- `ecs` —— 权威服务器收到的 EDNS Client Subnet

ECS 是 RFC 7871 的可选字段：递归解析器可以把客户端网段截断（IPv4 截到 /24，IPv6 截到 /56）后告诉权威，好让 CDN 就近返回。**收到 ECS 本身不构成漏洞**，要问的是两件事：它指向哪里，以及它跟出口是否自洽。

判定只认 `ecs`。`ns` 是解析器自己的地址，跟你是否泄漏无关，别拿它下结论。

## 3. 判定矩阵

| 出口地区 | ECS 网段 | 结论 | 走哪条路 |
|---|---|---|---|
| SG | `50.7.252.0/24`，同段 | 一致 | 收工，别改 |
| SG | 中国大陆段（如 `183.x`） | DNS 查询走了物理网卡直连 | 主配方 |
| SG | 节点所在地但不同国（如 HK） | DoH 走 IPv6 出节点 | 主配方 + 钉 IPv4 字面量 |
| 任意 | 没有 `ecs` 字段 | 解析器不转发 ECS，也算干净 | 可选优化 |
| 任意 | 无返回值 / 超时 | 先修连通性，别急着改 DNS | 见 troubleshooting |

## 4. 主配方（mihomo 系内核）

目标状态长这样，改完就对了：

```yaml
dns:
  respect-rules: true
  nameserver:
    - https://1.1.1.1/dns-query
    - https://1.0.0.1/dns-query
  nameserver-policy:
    'geosite:cn,private':
      - https://doh.pub/dns-query
      - https://dns.alidns.com/dns-query
      - 223.5.5.5
  direct-nameserver:
    - 223.5.5.5
    - 119.29.29.29
    - https://doh.pub/dns-query
  default-nameserver:
    - 223.6.6.6
    - 119.29.29.29
  proxy-server-nameserver:     # 这一节不许动
    - https://doh.pub/dns-query
    - https://dns.alidns.com/dns-query
    - tls://223.5.5.5
```

四条铁律，每一条都对应一次真实的自伤：

1. **`proxy-server-nameserver` 保持国内可达。** 它的职责是先把代理节点自己的域名解出来。把它换到境外，节点域名解不出来，整条隧道起不来——你会以为是自己把网改坏了。
2. **`nameserver` 用 IP 字面量形式的 DoH。** `https://1.1.1.1/dns-query` 的证书包含 IP SAN，可以直接用。写成主机名就会受 IPv6 优先影响，ECS 漂到节点另一个国家的段上。
3. **国内域名交给 `nameserver-policy`。** 否则淘宝、B 站这类域名会被境外解析器解到海外节点，慢，还会触发风控。`geosite:cn,private` 一次覆盖全部。
4. **`default-nameserver` 里不要留 `system`。** 系统 DNS 这时候通常指向 TUN 适配器（如 198.18.0.2），留着会形成解析回环。

完整语义见 `references/mihomo-dns-internals.md`；不同客户端的路径与控制端点见 `references/clients.md`。

## 5. 落地步骤

先诊断，再动手。诊断阶段只读不写。

```powershell
# 1) 采集环境事实：适配器、DNS、默认路由、进程、端口、配置目录
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/probe.ps1

# 2) 量 ECS 与出口，拿到判定结论
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/ecs.ps1
```

判定命中主配方之后再改。改动前一定先备份（脚本自带，带时间戳）：

```powershell
# 3) 幂等改写 DNS 块：自动定位配置文件、备份、替换、校验 YAML
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/patch-dns.ps1 -DryRun   # 先看要改什么
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/patch-dns.ps1           # 真正落盘

# 4) 热重载（走控制管道，不断网）
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/reload.ps1

# 5) 验收
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/verify.ps1
```

关键实现细节，脚本已经封装，但你需要知道为什么：

- **要改的地方不止一个文件。** 这类客户端通常有三份：界面用来保存 DNS 设置的源文件（如 `dns_config.yaml`）、内核真正读取的合并配置（如 `clash-verge.yaml`）、以及校验副本（`clash-verge-check.yaml`）。只改一份，要么不生效，要么下次打开界面被覆盖。
- **热重载走命名管道，不是 HTTP。** 很多客户端把 `external-controller` 留空、只开 `external-controller-pipe`，此时 9097 端口根本没人监听，但管道是通的：在管道上发一条 `PUT /configs?force=true`，body 是 `{"path":"<合并配置的绝对路径>"}`，返回 204 就是成功。`reload.ps1` 会先探管道，再退回 HTTP。
- **重载前先确认 YAML 能解析。** 配置写坏了，内核会拒绝加载并继续跑旧配置（安全），但你会看到"改了没反应"。`patch-dns.ps1` 在写完就调 PyYAML 校验。

## 6. 验收标准

不是"没报错"，而是这三个都成立：

1. `ecs` 字段的 /24 与出口 IP 落在同一段（或至少同一国家）；
2. 国内站直连且快：`baidu` / `taobao` 在 1 秒量级；
3. 海外站可达：`github` 返回 200。

`verify.ps1` 会把这三项一起跑并给出 PASS/FAIL。

## 7. 风险与回滚

改的是用户的网络栈，任何时候都要留退路。

- 备份由 `patch-dns.ps1` 自动生成，文件名形如 `dns_config.yaml.bak-20261201-090852`，同目录。
- 回滚：`scripts/rollback.ps1` 恢复最新备份并重新热重载。
- 如果重载后完全没网：先看是不是 `proxy-server-nameserver` 被动了，其次看是不是把模式切到了"直连"（直连模式下境外 DoH 不可达，海外域名会卡在 DNS 阶段）。
- 如果用户只需要诊断结论、并不想改配置，**停在判定矩阵那一步**，别动手。

## 8. 报告怎么写

用户要的是"为什么"和"现在好没好"，不是配置文件 diff。固定三段：

```
结论：TUN 正常，漏的是 DNS 解析路径。
证据：出口 50.7.252.189(SG)；ECS 修改前 183.192.139.0/24(CN)，修改后 50.7.252.0/24(SG)。
动作：respect-rules 由 false 改 true，nameserver 换成 IPv4 字面量 DoH，国内域名加 policy；已热重载，未断网。
```

三个数字必须在同一份报告里出现：出口 IP、修改前后 ECS、以及验证通过的国内/海外各一个站点。少一个都算没验证。

## 9. 边界

- 只处理"DNS 解析路径与出口不一致"。如果用户真正的问题是网页流量漏了（WebRTC、分应用路由、IPv6 绕过），这个技能不覆盖，要明确说出来，别硬套。
- 不要承诺"完全匿名"。这里的改动消掉的是"DNS 查询携带真实网段"这个信号，出口本身的指纹不变。
- 不要在没有测量的情况下改配置。改完不验，等于没改。
