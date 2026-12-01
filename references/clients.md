# 各客户端的配置路径与控制端点

## 配置目录（Windows）

| 客户端 | 目录 | DNS 源文件 | 运行时合并文件 |
|---|---|---|---|
| Clash-Neo | `%APPDATA%\io.github.clash-neo` | `dns_config.yaml` | `clash-verge.yaml` / `clash-verge-check.yaml` |
| Clash Verge Rev | `%APPDATA%\io.github.clash-verge-rev` | `dns_config.yaml` | `clash-verge.yaml` |
| Mihomo Party | `%APPDATA%\mihomo-party` | 界面内直接写 `config.yaml` | `config.yaml` |
| 裸 mihomo 内核 | 由 `-d` 指定 | 无 | `config.yaml` |

判断方法：目录里同时存在 `clash-verge.yaml` 与 `dns_config.yaml`，说明是 Verge 血统，DNS 设置在 `dns_config.yaml`；只有 `config.yaml`，说明 DNS 块就在 `config.yaml` 里。

**改哪些文件**：Verge 血统要同时改 `dns_config.yaml`（界面读它）和 `clash-verge.yaml`（内核读它）。只改后者，下次打开 DNS 设置页会被覆盖；只改前者，内核要等下一次重载才生效。

## 控制端点

| 客户端 | 管道 | HTTP |
|---|---|---|
| Clash-Neo | `\\.\pipe\clash-neo-mihomo` | 通常为空（`external-controller: ''`） |
| Clash Verge Rev | `\\.\pipe\clash-verge-mihomo` | `127.0.0.1:9097` |
| Mihomo Party | — | `127.0.0.1:9090` |

管道上跑的是裸 HTTP：写一行 `PUT /configs?force=true`，带 `Content-Length`，body 为 `{"path":"<合并配置绝对路径>"}`。返回 `204 No Content` 即重载成功。

HTTP 兜底：`curl -X PUT "http://127.0.0.1:9097/configs?force=true" -H "Content-Type: application/json" -d '{"path":"..."}'`，需要 `Authorization: Bearer <secret>`。

## 判定用的是不是 mihomo 系

看进程名和端口：

```powershell
Get-Process | Where-Object { $_.ProcessName -match 'clash|mihomo|neo|verge' }
Get-NetTCPConnection -State Listen | Where-Object { $_.LocalPort -in 53,7890,7891,7892,7897,9090,9097 }
```

一个 53 端口 + 一个 mixed-port + 一块名为 `Mihomo` / `Meta` 的 TUN 网卡，就是 mihomo 系的标准形态。

## sing-box 的差异

sing-box 的 DNS 不用 `nameserver` / `respect-rules`，而是 `dns.servers` 数组加 `dns.rules`，每条 server 有自己的 `detour`（`direct` 或某个 outbound）。语义等价于"给每条规则指定解析器和出口"，但字段完全不同，**不要照抄 mihomo 的配置块**。诊断部分（`ecs.ps1`）通用，配方部分要按 sing-box 文档重写。
