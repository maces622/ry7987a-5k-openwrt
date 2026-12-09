# RY7987A-5K — OpenWrt 板级支持包（BSP）

给第三方 **RY7987A-5K**（MediaTek **MT7987A** + **MT7991AV** Wi-Fi 7 模组）用的 OpenWrt 板级支持代码与文档。

> 目标：让任何人拿到这块板子，都能**编译**、**刷机**、**跑起来**，并且知道每个"怪现象"背后的原因。

---

## 硬件

| 项 | 规格 |
|---|---|
| 模组 | RY7987A-5K（BE5000 Wi-Fi 7 双频核心板，54×46 mm） |
| SoC | MediaTek **MT7987A**，4× Cortex-A53 |
| Wi-Fi | **MT7991AV**（PCI `14c3:7992`，mt76 归类为 MT7992）+ **MT7976CN** |
| 交换 | **MT7531AE**，5×GbE LAN（CPU 口 2500base-x） |
| WAN | MT7987A 内置 2.5G PHY（gmac1） |
| 内存 | 1 GiB DDR4 |
| Flash | **256 MiB SPI-NAND**（Winbond W25N02KV），实际只用前 128 MiB |
| USB | USB 3.0 Type-A |
| 指示灯 | `PWR` / `2.4G` / `5.5G`（模组右边缘） |
| 供电 | 12 V DC 5.5×2.1 mm |

详细引脚、分区表见 **[docs/01-hardware.md](docs/01-hardware.md)**。

## 当前状态

在 OpenWrt main（`r0-899e928`，内核 **6.18.64**，mt76 **2026-10-28**）上实测：

| 功能 | 状态 | 备注 |
|---|---|---|
| 串口 / U-Boot | ✅ | 115200 8N1，`MT7987>` 提示符 |
| NAND（NMBM） | ✅ | 与原厂分区表逐字节一致 |
| 5×GbE LAN（MT7531） | ✅ | DSA，`lan0`~`lan4` |
| 2.5G WAN | ✅ | 内置 PHY 固件正常加载 |
| **Wi-Fi 2.4G + 5G** | ✅ | `mt7996e`，EHT80，需 `kmod-mt7992-23-firmware` |
| USB 3.0 | ✅ | xHCI，5 Gbps |
| 5G 模块（RW350R-GL） | ✅ | RNDIS 模式，QModem 管理 |
| 系统内 sysupgrade | ⚠️ | 能用但建议走 U-Boot（单卷 FIT 布局） |
| `PWR` 指示灯 | ❌ | 见 [docs/06-leds.md](docs/06-leds.md) |
| 6 GHz | ❌ | MT7991AV 是双频芯片，硬件不支持 |
| 出厂 MAC / 校准数据 | ❌ | `Factory` 分区为空，用 MTK 默认 EEPROM |

## 快速开始

### 1. 准备宿主机

见 **[docs/02-build.md](docs/02-build.md)**（Debian/Ubuntu 免 root 装依赖的做法）。

```bash
sudo apt install -y build-essential clang flex bison g++ gawk \
    gettext git libncurses-dev libssl-dev python3 rsync unzip zlib1g-dev \
    file wget rsync
```

### 2. 编译

```bash
git clone https://github.com/openwrt/openwrt.git
cd openwrt && git checkout 899e928

git clone https://github.com/maces622/ry7987a-5k-openwrt ~/ry7987a-5k-openwrt
~/ry7987a-5k-openwrt/scripts/build.sh "$PWD"
```

或者手动：

```bash
./scripts/apply.sh /path/to/openwrt            # 打补丁
cp configs/ry7987a-5k.config /path/to/openwrt/.config
cd /path/to/openwrt && make defconfig && make -j$(nproc)
```

### 3. 刷机

见 **[docs/03-flash.md](docs/03-flash.md)**。核心就一句 —— 只用 U-Boot 菜单里的 **`Upgrade firmware`**：

```
MT7987> setenv ipaddr 10.10.18.1
MT7987> setenv serverip 10.10.18.100
MT7987> setenv netmask 255.255.255.0
MT7987> mtkupgrade fw
Input file name: factory.itb
```

> ⚠️ 菜单里的 `Upgrade ATF BL2 / FIP / BL31 / bootloader / single image`
> 会改写 bootloader，**碰了必变砖**。

## 仓库结构

```
├── README.md                  ← 你在这里
├── docs/                      ← 逐主题的技术文档
│   ├── 01-hardware.md         硬件、引脚、分区
│   ├── 02-build.md            编译环境与流程（可复现）
│   ├── 03-flash.md            刷机与救砖
│   ├── 04-wifi-mt7991av.md    ★ mt76 驱动踩坑全过程与结论
│   ├── 05-5g-modem.md         5G 模块 / QModem / APN 竞态
│   ├── 06-leds.md             LED 实测结论
│   ├── 07-bypass-router.md    当 5G CPE + 旁路由用
│   └── 08-faq.md              ★ 故障速查（症状→原因→解决）
├── target/                    按 OpenWrt 源码树路径组织，可直接拷贝
│   └── linux/mediatek/
│       ├── dts/mt7987a-ry7987a-5k.dts
│       ├── patches-6.18/967-pcie-mediatek-gen3-....patch
│       ├── image/filogic.mk.patch
│       └── filogic/base-files/etc/board.d/02_network.patch
├── package/ry7987a-5k/        板级默认配置（uci-defaults + init 脚本）
├── configs/ry7987a-5k.config  OpenWrt .config 种子
└── scripts/
    ├── apply.sh               把上面的东西打进 OpenWrt 树
    └── build.sh               一键编译
```

## 改了什么

相对 OpenWrt main，一共 6 处改动，全部是**新增**，不修改任何已有板子的行为：

| # | 文件 | 作用 |
|---|---|---|
| 1 | `target/linux/mediatek/dts/mt7987a-ry7987a-5k.dts` | 新增设备树，按原厂 `/proc/device-tree` 逐项复刻 |
| 2 | `target/linux/mediatek/image/filogic.mk` | 新增 `Device/mediatek_mt7987a_ry7987a_5k` |
| 3 | `.../base-files/etc/board.d/02_network` | 网络默认配置（lan0~lan4 + eth1 作为 WAN） |
| 4 | `patches-6.18/967-pcie-...-wifi-reset-deassert-delay.patch` | 移植 MTK `999-pcie-03`，给 PCIe 复位加释放延时 |
| 5 | `package/ry7987a-5k/` | 板级默认值：APN 自动填充、LED 策略、DoH 解析器 |
| 6 | `scripts/download.pl`（**未包含**） | 本地编译时加的超时参数，属于开发便利，不属于板级支持 |

## 三条重要结论（细节见 docs）

### ① Wi-Fi 必须装 `kmod-mt7992-23-firmware`

本模组的 MT7992 是 `var type 23`（单 ADIE）。OpenWrt 把固件拆成两个独立包：

- `kmod-mt7992-firmware` —— 通用版
- `kmod-mt7992-23-firmware` —— **23 变体版**（本板必需）

只装前者会得到：

```
mt7996e: Direct firmware load for mediatek/mt7996/mt7992_rom_patch_23.bin failed with error -2
mt7996e: probe with driver mt7996e failed with error -12
```

### ② 不要驱动 `wifi-reset-gpios`

MTK 参考板（MT7987A RFB）的设计是：

```dts
wifi-reset-gpios = <&pio 38 GPIO_ACTIVE_LOW>;
wifi-reset-msleep = <100>;
wifi-deassert-msleep = <500>;
```

这块第三方模组的 GPIO38 极性与参考板**相反**，照抄会得到内核 panic：

```
mt7996e: Message 00000007 (seq 9) timeout
mt7996e: Failed to start patch
Internal error: synchronous external abort
```

**正确做法是完全不写这三个属性**（与 Banana Pi R4 Lite 一致）。详见 [docs/04-wifi-mt7991av.md](docs/04-wifi-mt7991av.md)。

### ③ QModem 的 APN 必须在拨号前就绪

`modem_dial.sh` 启动时把整段 uci 配置读进内存，**之后不会重读**。如果 APN 在拨号启动后才写入，它会一直用空 APN 重试：

```
modem_dial:dialing: ... apn:; command:AT+CGACT=1,0
modem_dial:at port response unexpected      ← 无限循环
```

所以 `qmodem-apn` 脚本写完 APN 后会**主动重启一次 qmodem_network**。详见 [docs/05-5g-modem.md](docs/05-5g-modem.md)。

## 持续验证

`.github/workflows/verify.yml` 会在每次 push / PR / **每周一**自动跑：

1. 浅克隆当前的 OpenWrt `main`
2. 跑 `scripts/apply.sh` —— **补丁还能不能干净应用**
3. `scripts/check-dts.py` —— **设备树里的 `&label` 引用是否还都解析得到**
4. 检查板级包的文件是否齐全、shell 脚本语法是否正确

不编译固件（那需要 25 GB 磁盘和 2 小时，GitHub runner 装不下），
但足以在上游改动导致补丁失效时第一时间报警。

如果 CI 变红，通常意味着 OpenWrt 主干改了 `filogic.mk` 附近的内容，
需要重新生成 `target/linux/mediatek/image/filogic.mk.patch`。

## 可复现性验证

本仓库的源码在 2026-12 完成过一次完整验证：

```
用本仓库的源码 + configs/ry7987a-5k.config 编出的 factory.itb
  = 29097988 字节
  = 与实测可用的那版固件（sha256 b2fa3888…）字节数完全一致

squashfs 文件列表对比：
  实测固件 2390 个文件  →  本仓库编出 2406 个文件
  「实测固件有、本仓库没有」的文件：0 个
  「本仓库多出的」：52-ry7987a-doh + 完整 LuCI 中文语言包
```

也就是说：**本仓库是实测固件的严格超集**，全部功能可复现，另外多了一套中文化。

## 声明

- 代码基于 OpenWrt（GPL-2.0）与 MediaTek 公开的 `mtk-openwrt-feeds`。
- 设备树参考了原厂固件 dump 出来的 `/proc/device-tree`，**仅用于兼容性研究**。
- 刷机有风险，变砖需要 USB 烧录或 BGA 返修才能救，请先读 [docs/03-flash.md](docs/03-flash.md)。
