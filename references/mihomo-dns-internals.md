# mihomo DNS 字段语义与 ECS 原理

## DNS 查询在 mihomo 里怎么走

应用发出的域名查询被 TUN 的 `dns-hijack: any:53` 截住，交给 mihomo 自己的 DNS 服务（`listen: :53`）。mihomo 拿到查询后做三件事：先匹配 `nameserver-policy`，没有命中就用 `nameserver`，然后把查询发给选中的上游。

**发给上游的这一跳走不走代理**，由 `respect-rules` 决定：

- `respect-rules: false`（默认）：DNS 上游连接**直接发出**，不经过规则和代理。这就是国内解析器看到你真实 IP 的原因。
- `respect-rules: true`：DNS 上游连接遵循规则，境外解析器因此从节点出口发出。

打开 `respect-rules` 有前提：`proxy-server-nameserver` 必须能独立工作，否则解析代理节点域名时会形成循环。mihomo 用 `proxy-server-nameserver` 专门解节点域名，绕开这个循环——所以那一节不能改。

## 各字段职责

| 字段 | 职责 | 改动风险 |
|---|---|---|
| `nameserver` | 默认上游，处理未被 policy 命中的域名 | 换成境外解析器时，必须同时开 `respect-rules`，否则解析不通 |
| `nameserver-policy` | 按域名/geosite/IP 指定专用上游 | 安全；国内域名必须在这里兜住 |
| `proxy-server-nameserver` | 专用于解析代理节点域名 | **改了就断网**，永远是国内可达解析器 |
| `direct-nameserver` | 直连连接用的解析器 | 安全；建议国内 |
| `default-nameserver` | 用来解出 DoH/DoT 端点域名本身的引导解析器 | 只能是纯 IP；不要留 `system` |
| `fallback` / `fallback-filter` | 老式"结果过滤再取备胎"机制 | 一般不需要，留着也无害 |

## fake-ip 不等于泄漏

`enhanced-mode: fake-ip` 下，应用拿到的是 `198.18.x.x` 这样的假地址，真实解析发生在连接时刻。这不影响 ECS 判定——ECS 是解析器与权威服务器之间的事，跟本地拿到什么地址无关。

## ECS 是什么

RFC 7871 `EDNS Client Subnet`：递归解析器可以在查询里附带一段客户端网段（IPv4 截到 /24，IPv6 截到 /56），让权威服务器据此返回就近的 CDN 节点。设计目的是性能，副作用是**权威服务器和各层日志能看到你大概在哪**。

要点：

- 只有"截断后的网段"，不是精确 IP。一个 /24 是 256 个地址。
- 是否附带由**解析器**决定，客户端无权强制关闭。
- 大厂解析器（阿里 DoH、腾讯 DoH、Cloudflare）行为不同：有的转发，有的不转发，有的按自己看到的客户端地址转发。
- 判定要看权威侧收到什么，最省事的探针是 `whoami.ds.akahelp.net` 的 TXT 记录。

## IPv6 陷阱（实战踩过）

现象：`respect-rules` 已经打开，`nameserver` 也换成了境外 DoH，但 ECS 从中国大陆段变成了**节点所在服务商的另一个国家**（比如出口在新加坡，ECS 却落在香港 `2001:49f0:d0da::/56`）。

原因：`nameserver` 写的是主机名（`cloudflare-dns.com`），mihomo 用 `default-nameserver` 解出 A 和 AAAA，拨号时优先选了 IPv6；节点的 IPv6 段与 IPv4 出口不在同一地区，解析器看到 v6，ECS 就跟着 v6 走。

修法：把上游写成 **IPv4 字面量**：

```yaml
  nameserver:
    - https://1.1.1.1/dns-query
    - https://1.0.0.1/dns-query
```

Cloudflare 的 DoH 证书包含 IP SAN，用 IP 直接连不需要额外 SNI 配置。目标地址是 v4 字面量，拨号必然走 v4，解析器看到的就是节点的 v4 出口，ECS 自然与出口同段。

## 验证探针

| 探针 | 看什么 |
|---|---|
| `whoami.ds.akahelp.net` TXT | `ns` / `ip` / `ecs` 三组，最完整 |
| `o-o.myaddr.l.google.com` TXT | 解析器的出口地址 |
| `ipinfo.io/<net>/json` | 给 ECS 网段反查归属国，用于自动判定 |
| `curl https://ipinfo.io/json` | 网页出口本身 |

注意 TTL 很短（常见 1 秒），重复查询会命中缓存，判断前先等一下或换域名。
