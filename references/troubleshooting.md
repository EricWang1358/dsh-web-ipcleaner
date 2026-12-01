# 症状 → 原因 → 处置

## 改完没反应

| 可能 | 检查 | 处置 |
|---|---|---|
| 改错了文件 | 内核读的是合并文件（`clash-verge.yaml`），不是 `dns_config.yaml` | 两份一起改 |
| 没重载 | `reload.ps1` 返回的不是 204 | 看返回体，通常是路径不在配置目录内 |
| YAML 坏了 | 内核拒载，继续跑旧配置 | `python -c "import yaml;yaml.safe_load(open(...))"` 校验 |
| 进程重启覆盖 | 应用启动时按 profile 重新生成 | 改源文件 `dns_config.yaml`，而不是只改合并文件 |

## 重载后完全没网

按顺序排查：

1. `proxy-server-nameserver` 是不是被换成了境外解析器——这是最常见自伤，节点域名解不出来，隧道起不来。
2. 模式是不是被切到了"直连"——直连模式下境外 DoH 不可达，海外域名卡在 DNS。
3. 节点本身是否可用——看日志里 `dial ... error`。
4. 以上都不是，`rollback.ps1` 回滚，恢复现场后再逐项试验。

## DNS 通了但国内站变慢 / 登录异常

国内域名被境外解析器解到了海外节点。补 `nameserver-policy`：

```yaml
  nameserver-policy:
    'geosite:cn,private':
      - https://doh.pub/dns-query
      - https://dns.alidns.com/dns-query
      - 223.5.5.5
```

## ECS 还是国内段

- 确认 `respect-rules: true` 已落在运行时配置里（不只是源文件）。
- 确认没有别的 DNS 通道：浏览器"安全 DNS"、系统级 DoH、另一个 TUN 客户端（比如某游戏加速器的 TAP 网卡）都可能另开一条路。
- 用抓包确认物理网卡上是否还有 UDP 53 出站。

## 检测页仍报"与出口不同"

先看 ECS 落在哪个国家。如果是节点服务商的另一个地区，是 IPv6 陷阱，换 IPv4 字面量 DoH。如果 ECS 是节点所在国的同一国但不同 /24，通常检测页会判通过；若它只比对 /24，就把上游钉到与出口同一供应商的解析器。

## 没有 ecs 字段

解析器不转发 ECS，隐私上更干净，不算问题。除非检测页硬性要求"ECS 与出口一致"，否则不要为了满足它而主动制造泄漏。
