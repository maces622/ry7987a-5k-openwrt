# 07 · 当 5G CPE + 旁路由用

这块板子最常见的用法：**它自己充当 5G CPE**（5G 模块做 WAN，Wi-Fi 发信号），
旁边再挂一台软路由做**旁路由**（跑代理 / 加密 DNS）。

## 典型拓扑

```
        ┌──────────────┐
        │  5G 模块     │  RW350R-GL，RNDIS，WAN
        └──────┬───────┘
               │ eth2
        ┌──────┴────────────────────┐
        │  RY7987A-5K  192.168.1.1  │  ← 本板：5G CPE
        │  · DHCP 服务器            │
        │  · Wi-Fi AP (WIFI-0X8K)   │
        └──────┬────────────────────┘
               │ 局域网 192.168.1.0/24
      ┌────────┼─────────────┐
      │        │             │
   你的 PC   手机        软路由 192.168.1.2
  .100~.249             （旁路由：代理 + fake-ip DNS）
```

旁路由的特征：

| | 主路由（本板） | 旁路由 |
|---|---|---|
| IP | 192.168.1.1 | 192.168.1.2（同网段） |
| DHCP | 自己发 | **必须关** |
| NAT | 做 | 做（代理场景建议保留） |
| 谁走它 | 所有设备 | 只有被"指过去"的设备 |

## 第一步：板子侧（本 BSP 已默认配好大半）

### 1. 5G 拨号

见 [05-5g-modem.md](05-5g-modem.md)。`qmodem-apn` 脚本会自动填 APN 并重启拨号。

确认：

```sh
ip -4 addr show eth2        # 应该有 10.x.x.x
ip route | grep default     # default via 10.x.x.1 dev eth2
ping -c3 223.5.5.5
```

### 2. Wi-Fi

```sh
uci set wireless.default_radio0.disabled='0'          # 打开 2.4G
uci set wireless.default_radio0.ssid='MyWiFi-2G'
uci set wireless.default_radio0.encryption='sae-mixed'
uci set wireless.default_radio0.key='你的密码'
uci set wireless.default_radio1.hidden='0'            # 5G 取消隐藏
uci commit wireless && wifi reload

iw dev                                                 # 应看到两个 ap 接口
```

### 3. 让客户端走旁路由

**方案 A：全局自动（改 DHCP 下发内容）**

DHCP 的"网关"和"DNS"是由选项号决定的：

| 选项 | 含义 | 默认值 |
|---|---|---|
| 3 | 默认网关 | 192.168.1.1 |
| 6 | DNS | 192.168.1.1 |

```sh
uci add_list dhcp.lan.dhcp_option='3,192.168.1.2'
uci add_list dhcp.lan.dhcp_option='6,192.168.1.2'
uci commit dhcp
/etc/init.d/dnsmasq restart
```

新连上的设备自动走旁路由；已有设备要**断开重连**（或等租约到期）。

**方案 B：只让指定设备走（手动）**

板子 DHCP 不动，在客户端手动设置：

```
地址  192.168.1.50      （选 DHCP 池 100~249 之外的）
掩码  255.255.255.0
网关  192.168.1.2
DNS   192.168.1.2
```

Linux / NetworkManager：

```bash
sudo nmcli con mod "WIFI-0X8K" \
  ipv4.method manual \
  ipv4.addresses 192.168.1.50/24 \
  ipv4.gateway 192.168.1.2 \
  ipv4.dns 192.168.1.2
sudo nmcli con up "WIFI-0X8K"
```

恢复自动：

```bash
sudo nmcli con mod "WIFI-0X8K" ipv4.method auto ipv4.gateway "" ipv4.dns "" ipv4.addresses ""
sudo nmcli con up "WIFI-0X8K"
```

## 第二步：旁路由侧

以 OpenWrt/QWRT 为例：

```sh
# 1) LAN 改到主路由网段
uci set network.lan.proto='static'
uci set network.lan.ipaddr='192.168.1.2'
uci set network.lan.netmask='255.255.255.0'
uci set network.lan.gateway='192.168.1.1'     # ← 自己的出口指主路由
uci set network.lan.dns='192.168.1.1'

# 2) 删掉 WAN（重要！否则会拿到第二条默认路由）
uci delete network.wan
uci delete network.wan6
uci commit network

# 3) 关 DHCP（旁路由绝对不能发地址）
uci set dhcp.lan.ignore='1'
uci set dhcp.lan.dhcpv6='disabled'
uci set dhcp.lan.ra='disabled'
uci commit dhcp

# 4) 防火墙：转发必须放行，NAT 建议保留
uci set firewall.@zone[0].forward='ACCEPT'
uci set firewall.@zone[0].input='ACCEPT'
uci set firewall.@zone[0].masq='1'
uci commit firewall
```

> **转发（forward）必须改成"接受"**。这是最常见的问题 —— 默认配置里如果是
> `REJECT`，客户端会"能拿到 IP、能 ping 通旁路由，但完全上不了网"。

## 验证（关键三层）

```sh
# 第一层：网关真的指向旁路由
ip route | grep default
# → default via 192.168.1.2

# 第二层：DNS 走旁路由，应该返回 fake-ip
nslookup www.google.com
# → Address: 198.18.0.xx      （198.18.0.0/16 是 Clash 的 fake-ip 池）

# 第三层：出口 IP
curl -s --max-time 12 https://ip.sb        # 应该是节点 IP
curl -s -o /dev/null -w "%{http_code}\n" --max-time 8 https://www.google.com
curl -s -o /dev/null -w "%{http_code}\n" --max-time 8 https://www.baidu.com
```

| 现象 | 原因 |
|---|---|
| `tracert` 第一跳不是旁路由 | 网关没生效（没重连 / DHCP 没改） |
| 网关对、DNS 返回真实 IP | DNS 还指向主路由，**必须一起改** |
| 百度能开、谷歌不行 | 代理没生效（旁路由内部问题） |
| 两个都不行，但能 ping 通旁路由 | 旁路由的 `forward=REJECT` |
| 时好时坏 | 网络里有两个 DHCP 服务器 |

## 六个必踩的坑

| 坑 | 症状 | 解决 |
|---|---|---|
| **双 DHCP** | 网关随机变 .1 / .2，时好时坏 | 旁路由 `dhcp.lan.ignore='1'` |
| **只改网关不改 DNS** | 部分站点转圈 / 时通时不通 | 网关和 DNS **一起**指旁路由 |
| **旁路由网关没指主路由** | 旁路由自己上不了网，节点连不上 | `network.lan.gateway='192.168.1.1'` |
| **IP 落在 DHCP 池里** | 偶尔冲突，网络抽风 | 旁路由 IP 选池外 |
| **IPv6 绕过代理** | 走了代理仍被识别真实位置 | 客户端 `ipv6.method disabled`，或旁路由关 RA |
| **DNS 指回自己形成环路** | DNS 完全不通 | 旁路由的 `dns` 填主路由，不要填 `127.0.0.1` |

## IPv6 的处理

本板 Wi-Fi 通过 RA 下发 IPv6，客户端会拿到 IPv6 默认路由直连出去 ——
**这部分流量不经过旁路由，也就不走代理**。

如果只是用 IPv4 代理，建议在客户端关掉 IPv6：

```bash
sudo nmcli con mod "WIFI-0X8K" ipv6.method disabled
sudo nmcli con up "WIFI-0X8K"
```

或者在板子上直接关掉 RA：

```sh
uci set dhcp.lan.ra='disabled'
uci set dhcp.lan.dhcpv6='disabled'
uci commit dhcp && /etc/init.d/dnsmasq restart
```

## 本板自带加密 DNS 的处理

BSP 默认装了 `https-dns-proxy`，并在 `52-ry7987a-doh` 里把解析器换成了国内可用的：

```
5053 → https://dns.alidns.com/dns-query      （阿里，bootstrap 223.5.5.5）
5054 → https://doh.pub/dns-query             （腾讯，bootstrap 119.29.29.29）
```

**同时特意关掉了 `force_dns`**：

```sh
uci set https-dns-proxy.config.force_dns='0'
```

原因：`force_dns='1'` 会用 nftables 把局域网客户端发往**任意**地址的 53 端口
流量劫持到本机，这会把旁路由的 fake-ip DNS 一起劫持掉，导致分流规则失效。

如果你不用旁路由、想让全网强制走本机的加密 DNS，可以再打开：

```sh
uci set https-dns-proxy.config.force_dns='1'
uci commit https-dns-proxy && /etc/init.d/https-dns-proxy restart
```
