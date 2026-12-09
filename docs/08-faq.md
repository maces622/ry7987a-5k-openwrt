# 08 · 故障速查（症状 → 原因 → 解决）

这份清单全部来自**真机实测**。按症状查，不用从头读文档。

---

## A. Wi-Fi 相关

### A1. `iw dev` 什么都没有，日志里 `failed with error -12`

```
mt7996e: Direct firmware load for mediatek/mt7996/mt7992_rom_patch_23.bin failed with error -2
mt7996e: probe with driver mt7996e failed with error -12
```

**原因**：缺 `kmod-mt7992-23-firmware`（MT7992 是 var type 23）
**解决**：`DEVICE_PACKAGES` 和 `.config` 都要有 `kmod-mt7992-23-firmware`
**详见**：[04-wifi-mt7991av.md](04-wifi-mt7991av.md) 阶段 1

### A2. `Failed to start patch` + 内核 panic

```
mt7996e: Message 00000007 (seq 9) timeout
mt7996e: Failed to start patch
Internal error: synchronous external abort
Kernel panic - not syncing: synchronous external abort
```

**原因**：DTS 里的 `wifi-reset-gpios` 极性与本模组不符
**解决**：**删掉** `wifi-reset-gpios` / `wifi-reset-msleep` / `wifi-deassert-msleep`
**详见**：[04-wifi-mt7991av.md](04-wifi-mt7991av.md) 阶段 2

### A3. 刷完机第一次启动没有 Wi-Fi，重启一次就好了

**原因**：U-Boot 里残留 `setenv bootargs ... module_blacklist=mt7996e`
**解决**：`printenv bootargs` 确认，然后 `setenv bootargs; saveenv`，断电重上电
**详见**：[04-wifi-mt7991av.md](04-wifi-mt7991av.md) 阶段 3

### A4. Wi-Fi 起来了，但扫不到 SSID

**原因**：`/etc/config/wireless` 里 `option hidden '1'`
**解决**：
```sh
uci set wireless.default_radio1.hidden='0'
uci commit wireless && wifi reload
```

### A5. 只有 5G，没有 2.4G

**原因**：`radio0` 默认 `disabled='1'`，且 SSID 还是 `OpenWrt`
**解决**：
```sh
uci set wireless.default_radio0.disabled='0'
uci set wireless.default_radio0.ssid='你的2.4G名字'
uci set wireless.default_radio0.encryption='sae-mixed'
uci set wireless.default_radio0.key='密码'
uci commit wireless && wifi reload
```

### A6. `eeprom load fail, use default bin`

**原因**：`Factory` 分区为空（全 0xFF），没有出厂校准数据
**影响**：MAC 是 MTK 默认值，TX 功率限制 20 dBm
**解决**：无法软件解决，需要厂商提供 Factory 数据。**不影响使用**

---

## B. 5G 模块相关

### B1. 日志无限刷 `at port response unexpected`

```
modem_dial:dialing: ... apn:; command:AT+CGACT=1,0 pdp_index:0
modem_dial:at port response unexpected
```

**原因**：APN 写入晚于拨号启动，而 `modem_dial.sh` **不重读 uci**
**解决**：
```sh
uci get qmodem.2_1_2.apn          # 确认是 3gnet 之类
/etc/init.d/qmodem_network restart   # ★ 必须重启才生效
```
**详见**：[05-5g-modem.md](05-5g-modem.md)

### B2. AT 命令全部返回 `[ERR]Failed to run operation 1`

**原因**：用错 AT 端口（网上教程都说 `ttyUSB3`，本模块是 `ttyUSB1`）
**解决**：
```sh
for n in 0 1 2 3 4 5 6; do
  printf "ttyUSB%s: " $n
  timeout 5 tom_modem -d /dev/ttyUSB$n -o a -c "ATI" -t 3 2>&1 | head -1
done
```

### B3. `AT+CSQ` 返回 `99,99`

**不要慌**。纯 5G SA 下 CSQ 经常是 99，看 `AT+CESQ`：
```
+CESQ: 30,99,255,255,12,46,...
                        ↑ rsrp = 46-140 = -94 dBm（信号良好）
```

### B4. 拨号成功但 `eth2` 没 IP

**原因**：QModem 没拿到 `AT+CGPADDR`
**解决**：`tail -6 /var/run/qmodem/2_1_2_dir/dial_log` 看具体卡在哪一步

### B5. 5G 通了但没网

```sh
ip route | grep default          # 有没有 default via 10.x.x.1 dev eth2
uci show firewall | grep "zone\[1\].network"   # 接口在 wan 区吗
uci get firewall.@zone[1].masq   # 必须是 1
```

---

## C. 网络 / 旁路由

### C1. `ping 域名` 失败，但以为是 DNS 问题

**先查出口**，别急着改 DNS：

```sh
ping 223.5.5.5
```

- 报 `Network unreachable` → **根本没有 WAN**，跟 DNS 无关
- 能通但域名不行 → 才是 DNS 问题

### C2. 客户端能 ping 通旁路由，但完全上不了网

**原因**：旁路由的防火墙**「转发 = 拒绝」**
**解决**：
```
LuCI → 网络 → 防火墙 → 区域 → lan → 编辑 → 转发：接受
```
或：
```sh
uci set firewall.@zone[0].forward='ACCEPT'
uci commit firewall && /etc/init.d/firewall reload
```

### C3. 网络时好时坏，网关随机变成 .1 或 .2

**原因**：同一网段有**两个 DHCP 服务器**
**解决**：旁路由必须 `dhcp.lan.ignore='1'`

### C4. 网关指向旁路由了，DNS 还是返回真实 IP

**原因**：只改了网关，DNS 还指向主路由
**解决**：**网关和 DNS 要一起改**，否则拿不到 fake-ip，分流规则失效

### C5. 走了代理还是被识别真实位置

**原因**：IPv6 绕过代理（RA 由主路由下发）
**解决**：
```sh
# 客户端
nmcli con mod "WIFI-0X8K" ipv6.method disabled && nmcli con up "WIFI-0X8K"
# 或者主路由
uci set dhcp.lan.ra='disabled'; uci set dhcp.lan.dhcpv6='disabled'
uci commit dhcp && /etc/init.d/dnsmasq restart
```

### C6. DoH 开启后全网断 DNS

**原因**：`https-dns-proxy` 默认解析器是 **Cloudflare / Google**（国内被墙）
**解决**：换成国内可用的（本 BSP 的 `52-ry7987a-doh` 已自动处理）
```sh
uci set https-dns-proxy.@https-dns-proxy[0].resolver_url='https://dns.alidns.com/dns-query'
uci set https-dns-proxy.@https-dns-proxy[1].resolver_url='https://doh.pub/dns-query'
uci commit https-dns-proxy && /etc/init.d/https-dns-proxy restart
```

### C7. 旁路由的 fake-ip 不生效

**原因**：`https-dns-proxy` 的 `force_dns='1'` 劫持了局域网所有 53 端口流量
**解决**：`uci set https-dns-proxy.config.force_dns='0'`

---

### C8. 打开墙外网站"起速慢"，要等 5 秒左右

**症状**：通过旁路由访问被墙的网站，点开要愣 5 秒才开始加载；但访问国内网站很快。

**定位方法**（在客户端上跑）：

```sh
# ① 拆解耗时，看慢在哪一阶段
curl -x http://<旁路由IP>:7890 -4 -s -o /dev/null \
     -w "DNS %{time_namelookup}s | TCP %{time_connect}s | TLS %{time_appconnect}s | 首字节 %{time_starttransfer}s\n" \
     https://github.com

# ② 关键对照：直接连 IP（跳过域名解析）
curl -x http://<旁路由IP>:7890 -4 -k -s -o /dev/null \
     -w "TLS %{time_appconnect}s\n" https://1.1.1.1/
```

实测数据（这是本项目的真实案例）：

| 目标 | 走代理 TLS 耗时 |
|---|---|
| `https://github.com`（域名） | **5.42s** ❌ |
| `https://www.cloudflare.com`（域名） | **5.31s** ❌ |
| `https://1.1.1.1/`（IP） | **0.29s** ✅ |
| `https://www.qq.com`（国内，命中直连规则） | 0.23s ✅ |
| `https://www.apple.com`（命中 domain 规则） | 0.16s ✅ |

**TCP 到本地代理 0.002s，DNS 0.00001s —— 慢的只可能是代理送出站之前的域名解析。**

**原因**：代理配置里

```yaml
dns:
  nameserver: [223.5.5.5]            # 快
  fallback: [tls://8.8.8.8:853, ...] # 被墙，每个查询等 5 秒超时
  fallback-filter:
    geoip: true                       # 非中国 IP 就去问 fallback
```

`fallback-filter.geoip: true` 会让每个解析到非中国 IP 的域名都去问 fallback 组，
而 fallback 里放的是 `8.8.8.8:853` / `dns.google` 这类在国内被墙的服务器 ——
**每次都要等满 5 秒 DNS 超时**才回退。

> **5 秒是 DNS 超时的经典数值**。三次测量如果是 5.29 / 5.31 / 5.31 这种极其稳定的值，
> 基本可以确定是超时而不是网络抖动。

**验证是不是这个原因**：改用 `curl -x proxy https://1.1.1.1/`（IP 直连，不需要解析）。
如果 IP 快、域名慢，就是它。

**解决**：

```yaml
dns:
  fallback: []                 # 不要放被墙的 DNS
  fallback-filter:
    geoip: false               # ★ 关掉（或整个删掉 fallback-filter）
  # 需要干净解析的域名单独指定
  nameserver-policy:
    "geosite:geolocation-!cn":
      - https://dns.alidns.com/dns-query
      - https://doh.pub/dns-query
```

**修复效果**（同一台设备、同一个节点）：

| 域名 | 修复前 | 修复后 |
|---|---|---|
| github.com | 5.42s | **0.89s** |
| cloudflare.com | 5.31s | **0.88s** |
| google.com | 6.08s | **0.37s** |
| youtube.com | 5.38s | **0.32s** |

**代价**：`fallback-filter` 原本是防 DNS 污染的（国内 DNS 对某些域名返回假 IP，
用境外 DNS 纠正）。关掉后这个纠正没了 —— 但在 **fake-ip + 隧道**模式下通常没事，
因为代理走隧道时发的是**域名**、由出口节点自己解析，本地 DNS 只用于规则匹配。

真正会踩坑的场景：某个被污染的域名恰好被规则判成 **DIRECT（直连）**，才会连到假 IP。

## D. 刷机

### D1. `ARP Retry count exceeded; starting again`

**原因**：PC 和板子之间没有物理通路
**排查**：
```sh
cat /sys/class/net/enp3s0/carrier     # 必须是 1
ip neigh show dev enp3s0              # 有没有收到板子的 ARP
```
- `carrier=0` → 网线没插好 / 插错口
- `carrier=1` 但 `ip neigh` 空 → 网线插在别的设备上（比如软路由）
- 有 `INCOMPLETE` → 包到了但被防火墙挡了

### D2. 刷完 Wi-Fi 没了

见 [A3](#a3-刷完机第一次启动没有-wi-fi重启一次就好了)

### D3. `Bytes transferred` 数字不对

**原因**：文件名敲错 / PC 上的文件不是要刷的那个
**解决**：核对 sha256，`factory.itb` 应为 **29097988** 字节

### D4. 菜单里选错了会怎样

| 选项 | 后果 |
|---|---|
| `Upgrade ATF BL2` | BL2 被覆盖，**必砖** |
| `Upgrade ATF FIP` | U-Boot 没了，**必砖** |
| `Upgrade single image` | 连带 BL2/FIP 一起写，**必砖** |
| `Upgrade firmware` | 只写 ubi，**安全** ✅ |

---

## E. 编译

### E1. `asort: function not defined`

**原因**：系统默认 `awk` 是 mawk
**解决**：装 gawk，或 `ln -sf gawk ~/devel/root/usr/bin/awk` + `export PATH`

### E2. menuconfig 里一个包都没有

**原因**：跑 `feeds update` 时没有正确的 `awk`，生成的 `feeds/*.index` 是空文件
**解决**：`rm -f feeds/*.index && ./scripts/feeds update -a`

### E3. 编译卡在下载几个小时不动

**原因**：`scripts/download.pl` 只设了 `--connect-timeout`，连接建立后对方不发数据会无限等
**解决**：
```sh
sed -i 's/curl -f --connect-timeout 5 --retry 3 --location/curl -f --connect-timeout 5 --retry 3 --location --speed-limit 1024 --speed-time 45/' scripts/download.pl
```

### E4. `package/feeds/packages/libev failed to build`

**原因**：`dist.schmorp.de` / `mirror2.openwrt.org` 国内连不上
**解决**：
```sh
curl -fsSL -o dl/libev-4.33.tar.gz https://dist.schmorp.de/libev/Attic/libev-4.33.tar.gz
# 哈希必须是 507eb7b8d1015fbec5b935f34ebed15bf346bed04a11ab82b8eee848c4205aea
```
**注意**：Debian 的 `libev-4.33.orig.tar.gz` 哈希对不上，不能用

### E5. 编译通过但包里没有 phytool / https-dns-proxy

**原因**：`DEVICE_PACKAGES` 只是声明，`.config` 里没选中就不会编
**解决**：确认 `.config` 里有 `CONFIG_PACKAGE_phytool=y` 等，再 `make defconfig`

### E6. `ncurses.h: No such file` / `objtool: libelf`

**解决**：装 `libncurses-dev`、`libelf-dev`（或按 [02-build.md](02-build.md) 的免 root 方案）

---

## F. LED

### F1. `PWR` 灯怎么都不亮

**结论**：**GPIO13/PWM0 上没有实际 LED**，原厂 DTS 的 `pwm-led` 节点是从 MTK EVB 继承来的空驱动
**验证依据**：驱动绑定成功、PWM duty 随 brightness 变化、但灯不亮
**详见**：[06-leds.md](06-leds.md)

### F2. 2.4G / 5.5G 灯太刺眼

```sh
echo 0 > /sys/class/leds/blue:wlan2g/brightness
echo 0 > /sys/class/leds/blue:wlan5g/brightness
```
（本 BSP 的 `51-ry7987a-leds` 已默认关掉）

### F3. 网口灯想关掉 / 打开

```sh
phytool write lan0/0:31/0x21 0x0008   # 关
phytool write lan0/0:31/0x21 0x000b   # 恢复默认
```

---

## 通用排查套路

遇到问题按这个顺序，80% 的情况能自己定位：

```
1. dmesg | tail -50                 ← 内核怎么看
2. logread | tail -50               ← 用户态怎么看
3. ip -4 addr / ip route            ← 地址和路由对不对
4. ping <网关 IP>                   ← 二层通不通
5. ping 223.5.5.5                   ← 有没有出口
6. nslookup <域名>                  ← 名字能不能解析
7. lsmod / ls /sys/class/<子系统>/  ← 驱动绑没绑上
```

**永远先确认"物理层通了"，再怀疑软件配置。**
