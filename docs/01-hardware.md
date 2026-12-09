# 01 · 硬件

## 模组

RY7987A-5K 是一块 **54 × 46 mm** 的核心板（SoM），插在厂商的测试底板上。
模组本身带 USB 3.0 接口、RF 天线座、电源电路；底板提供 6 个 RJ45、DC 插座、复位键、调试排针。

```
       ┌──────────────────────────────┐
       │  MT7987A          MT7991AV   │  PWR
       │  (SoC)            (Wi-Fi 7)  │  2.4G
       │                              │  5.5G
       │  DDR4 1GB        MT7976CN    │
       │                  (RF/FEM)    │  ← 三个 LED 在模组右边缘
       │  SPI-NAND 256MB   MT7531AE   │
       └──────────────────────────────┘
```

芯片清单（照片上可读到的丝印）：

| 芯片 | 作用 |
|---|---|
| MT7987A | 主 SoC，4× A53，内置 2.5G PHY、PCIe Gen3×2、USB3、SGMII/HSGMII |
| MT7991AV | Wi-Fi 7 基带（PCIe 端点，ID `14c3:7992`） |
| MT7976CN | 双频 RF/FEM |
| MT7531AE | 5 口千兆交换芯片 |
| W25N02KV | 256 MiB SPI-NAND |

## 分区表（与原厂完全一致，**不可更改**）

```
offset          size         name         说明
0x00000000      1 MiB        BL2          bootloader 第一阶段，绝不覆盖
0x00100000      512 KiB      u-boot-env   U-Boot 环境变量
0x00180000      4 MiB        Factory      出厂校准/MAC —— 本板全 0xFF（空）
0x00580000      2 MiB        FIP          BL31 + U-Boot，绝不覆盖
0x00780000      112.5 MiB    ubi          整个 Linux 系统
```

内核启动参数（写死在设备树 `chosen/bootargs`）：

```
ubi.block=0,firmware root=/dev/fit0 rootwait
```

也就是：**整个系统是一个 uImage.FIT，放在 ubi 卷 `firmware` 里**。
这是 MTK U-Boot 的固有约定，不能改成传统的 kernel/rootfs 双卷布局。

对应内核配置（必须）：

```
CONFIG_UIMAGE_FIT_BLK=y      → /dev/fit0
CONFIG_MTD_UBI_BLOCK=y
CONFIG_MTD_NAND_MTK_BMT=y    → mediatek,nmbm 坏块表，与 bootloader 兼容
```

## 关键引脚

从模组规格书（P1/P2 连接器）摘出的、和本 BSP 相关的引脚：

| P1 引脚 | 信号 | 在 BSP 里的用途 |
|---|---|---|
| 31 | `SYSRSTB` | 硬件复位（低有效） |
| 32 | `GPIO49` — UART1_RTS / SPI1_CSB / **2P5G_LED1_P0** | 未使用 |
| 36 | `GPIO45` — **2P5G_LED0_P0** / 2.5G 以太网 LED | 由 `phy15` 的 `i2p5gbe-led` pinctrl 占用 |
| 37 | `GPIO13` — **PWM0** / 2P5G_LED1_P0（模组内部上拉） | 原厂 DTS 用作 `pwm-led`（PWR 灯），实测无效，见 06 |
| 25 | `GPIO43` — I2C_SCLK0 / PWM1 | `blue:wlan2g`（2.4G 灯）✅ 实测可控 |
| 26 | `GPIO44` — I2C_SDA0 / PWM2 | `blue:wlan5g`（5.5G 灯） |
| — | MT7531 `LAN0~LAN4 LED0`（P2 29~33） | 5 个网口灯，可用 MMD 寄存器关闭 |

> 注：`GPIO43/44` 同时是 I2C0 的引脚。BSP 里 **`&i2c0` 必须 `status = "disabled"`**，
> 否则 `leds-gpio` 会 probe 失败：`pin I2C_SCLK already requested by 11003000.i2c`。

## 网络拓扑

```
        ┌──────────── eth1 (2.5G WAN，SoC 内置 PHY)
MT7987A ┤
        └──────────── eth0 (2500base-x) ── MT7531AE ──┬─ lan0
                                                       ├─ lan1
                                                       ├─ lan2
                                                       ├─ lan3
                                                       └─ lan4
```

DSA 结构，`lan0`~`lan4` 是 `eth0` 的用户端口。

## 电源与复位

| 项 | 说明 |
|---|---|
| 输入 | 12 V DC，5.5×2.1 mm，带防反接 |
| 复位键 | GPIO1，低有效，长按 5 秒恢复出厂 |
| WPS 键 | GPIO0，低有效 |
| 看门狗 | `mtk-wdt 1001c000.watchdog`，31 秒超时 |

## 已知的硬件限制

| 限制 | 影响 | 能否解决 |
|---|---|---|
| `Factory` 分区为空 | 无出厂 MAC、无逐台校准 → 默认 EEPROM，TX 功率限制 20 dBm | 需要厂商提供校准数据 |
| 256 MiB NAND 只用了 128 MiB | 另一半闲置 | 改 DTS 分区 + U-Boot `mtdparts` |
| 只有 2 个频段 | 无 6 GHz | 硬件限制 |
| `lan4` 在部分底板未引出 | 网口不亮 | 硬件限制 |
