# 变更记录

## v1.0 — 2026-12（首个可用版本）

基于 OpenWrt main `r0-899e928` / Linux 6.18.64 / mt76 2026-10-28。

### 新增

- 设备树 `mt7987a-ry7987a-5k.dts`（按原厂 `/proc/device-tree` 复刻）
- 设备定义 `Device/mediatek_mt7987a_ry7987a_5k`（`factory.itb` + `sysupgrade.itb`）
- 内核补丁 967：PCIe Wi-Fi 复位释放延时（移植自 MTK 25.12）
- 板级包 `package/ry7987a-5k/`
  - `50-ry7987a`：关闭 ModemManager，启用 QModem
  - `51-ry7987a-leds`：2.4G/5.5G/Wi-Fi LED 关闭
  - `52-ry7987a-doh`：https-dns-proxy 换用国内可用解析器并关闭 force_dns
  - `qmodem-apn`：APN 自动填充 **+ 写完后重启拨号**（解决竞态）
  - `disable-port-leds`：用 phytool 关闭 MT7531 网口灯

### 已修复的问题

| 问题 | 根因 |
|---|---|
| `probe failed with error -12` | 缺 `kmod-mt7992-23-firmware` |
| `Failed to start patch` + kernel panic | DTS 里的 `wifi-reset-gpios` 极性不符 |
| 刷机后 Wi-Fi 消失 | U-Boot `bootargs` 残留 `module_blacklist` |
| 5G 无限 `at port response unexpected` | APN 写入晚于拨号启动，且 dial 不重读 uci |
| LAN 客户端 DNS 被劫持导致旁路由失效 | `https-dns-proxy` 的 `force_dns` |

### 已验证

- Wi-Fi 2.4G + 5G（EHT80），冷启动正常
- 5×GbE LAN + 2.5G WAN
- 5G 模块 RW350R-GL：RNDIS 拨号、QModem 管理
- 与旁路由（OpenWrt/QWRT）配合做透明代理

### 已知未解决

- `PWR` 指示灯不可软件控制（GPIO13/PWM0 上没有实际 LED，见 docs/06）
- 256 MiB NAND 只用了 128 MiB
- `Factory` 分区为空 → 无出厂 MAC / 校准数据
