# 04 · Wi-Fi（MT7991AV / mt7996e）—— 踩坑全过程与结论

这一篇记录从"`iw dev` 什么都没有"到"双频正常出 AP"的完整过程。
如果你的板子 Wi-Fi 起不来，**按顺序对照这里的三个阶段**，基本能定位。

---

## 结论速查

```
阶段 1  probe failed with error -12
        → 缺 kmod-mt7992-23-firmware

阶段 2  Failed to start patch + kernel panic
        → DTS 里不要写 wifi-reset-gpios

阶段 3  刷完机第一次启动没有 Wi-Fi
        → U-Boot 残留的 bootargs（module_blacklist），断电重启即恢复
```

---

## 阶段 1：驱动找不到固件

### 现象

```
iw dev
（无输出）

dmesg | grep mt7996
mt7996e 0000:01:00.0: Direct firmware load for
    mediatek/mt7996/mt7992_rom_patch_23.bin failed with error -2
mt7996e 0000:01:00.0: probe with driver mt7996e failed with error -12
```

### 根因

MT7992 有多个 **variant type**，驱动靠读 `PAD_GPIO` 寄存器的
`MT_PAD_GPIO_ADIE_SINGLE` 位判断：

```c
/* mt7996/init.c */
static int mt7996_variant_type_init(struct mt7996_dev *dev)
{
	u32 val = mt76_rr(dev, MT_PAD_GPIO);
	...
	case MT7992_DEVICE_ID:
		if (val & MT_PAD_GPIO_ADIE_SINGLE)
			var_type = MT7992_VAR_TYPE_23;      /* 单 ADIE */
		else if (val & MT_PAD_GPIO_ADIE_COMB_7992)
			var_type = MT7992_VAR_TYPE_44;
		else
			var_type = MT7992_VAR_TYPE_24;
```

然后据此拼固件名：

```c
/* mt7996/mcu.c */
#define fw_name(_dev, name, ...) ({                    \
	case MT7992_VAR_TYPE_23:                       \
		_fw = MT7992_##name##_23;              \
```

本模组是 **`MT7992_VAR_TYPE_23`**，需要 `_23` 后缀那一整套固件。

而 OpenWrt 把它拆成了两个**独立软件包**：

| 包名 | 提供 |
|---|---|
| `kmod-mt7992-firmware` | `mt7992_rom_patch.bin` / `_wm.bin` / `_wa.bin` / `_dsp.bin`（通用版） |
| `kmod-mt7992-23-firmware` | 同名但带 `_23` 后缀的那一套 |

只装前者 → `-2`（ENOENT）→ probe 返回 `-12`。

### 修复

`target/linux/mediatek/image/filogic.mk` 的 `DEVICE_PACKAGES` 里加：

```makefile
kmod-mt7992-firmware kmod-mt7992-23-firmware
```

> **不要用替换文件名的 hack**（把通用版拷成 `_23`）。两者内容不同，硬塞进去会在
> 下一个阶段失败。

---

## 阶段 2：`Failed to start patch` + 内核 panic

### 现象

```
mt7996e 0000:01:00.0: HW/SW Version: 0x8a108a10, Build Time: 20260720204858a
mt7996e 0000:01:00.0: Message 00000007 (seq 9) timeout
mt7996e 0000:01:00.0: Failed to start patch
mt7996e 0000:01:00.0: Failed to release patch semaphore
Internal error: synchronous external abort: 0000000096000210
Kernel panic - not syncing: synchronous external abort
```

### 定位方法：把日志和代码逐行对齐

`mt7996_load_patch()` 的执行顺序是固定的，每个失败点有各自的错误字符串：

```c
sem = mt76_connac_mcu_patch_sem_ctrl(&dev->mt76, 1);   /* ① 申请 patch 信号量 */
switch (sem) {
case PATCH_IS_DL:            return 0;
case PATCH_NOT_DL_SEM_SUCCESS: break;
default: dev_err("Failed to get patch semaphore"); return -EAGAIN;
}

request_firmware(&fw, fw_name(dev, ROM_PATCH), dev->mt76.dev);
dev_info("HW/SW Version: ...");                        /* ② 打印固件头 */

for (i = 0; i < n_region; i++) {
    mt76_connac_mcu_init_download(&dev->mt76, addr, len, mode);
    /* 失败 → "Download request failed" */
    __mt76_mcu_send_firmware(&dev->mt76, MCU_CMD(FW_SCATTER), dl, len, 4096);
    /* 失败 → "Failed to send patch" */
}

mt76_connac_mcu_start_patch(&dev->mt76);
/* 失败 → "Failed to start patch"        ← 我们停在这里 */
```

对照日志：

| 步骤 | 日志证据 | 结果 |
|---|---|---|
| ① 申请信号量 | 无报错 | ✅ 芯片回 ACK |
| ② 读固件 + 打印头 | `HW/SW Version: 0x8a108a10` | ✅ |
| `AT+CGDCONT` 式的下载请求（每段） | 无 `Download request failed` | ✅ 每段都被 ACK |
| 灌数据 | 无 `Failed to send patch` | ✅ 全部送达 |
| 让芯片**执行** | `seq 9 timeout` + 释放信号量也失败 | ❌ **芯片无响应** |

**关键结论：传输全部成功，唯"执行"被无视，而且连释放信号量都不回。**
说明芯片侧 MCU 在收到 `PATCH_FINISH_REQ` 后**直接挂死了** —— 不是 PCIe 问题，
不是时序问题，不是电源问题。

### 根因：PCIe 的 Wi-Fi 硬复位流程

对比三份设备树：

| 来源 | `wifi-reset-gpios` |
|---|---|
| MTK MT7987A RFB 参考板 | `<&pio 38 GPIO_ACTIVE_LOW>` + `wifi-reset-msleep=100` + `wifi-deassert-msleep=500` |
| **本模组原厂 DT**（板子上 dump 出来的） | `<&pio 38 GPIO_ACTIVE_HIGH>` + 100 ms |
| **Banana Pi R4 Lite**（OpenWrt 主线支持，同为 MT7987A+MT7992） | **完全没有这个属性** |

照抄原厂/参考板的配置，驱动会在 `mtk_pcie_startup_port()` 里操作 GPIO38：

```
gpiod_set_value(wifi_reset, 1)   → 断言复位
msleep(reset_delay)
gpiod_set_value(wifi_reset, 0)   → 释放复位
msleep(deassert_delay)
```

这块第三方模组的 GPIO38 极性与参考板相反，于是复位脉冲的语义被反过来了 ——
芯片被留在一个"能枚举、能回几个 MCU 命令、但执行 patch 就死"的中间状态。

### 修复：完全不写这三个属性

```dts
&pcie0 {
	pinctrl-names = "default";
	pinctrl-0 = <&pcie0_pins>;
	max-link-speed = <3>;
	status = "okay";

	pcie@0,0 {
		reg = <0x0000 0 0 0 0>;
		device_type = "pci";
		#address-cells = <3>;
		#size-cells = <2>;
		ranges;

		wifi@0,0 {
			compatible = "mediatek,mt76";
			reg = <0x0000 0 0 0 0>;
			mediatek,mtd-eeprom = <&factory 0x0>;
			nvmem-cells = <&eeprom_factory_0>;
			nvmem-cell-names = "eeprom";
		};
	};
};
```

去掉之后，Wi-Fi 冷启动、热启动都正常：

```
mt7996e 0000:01:00.0: HW/SW Version: 0x8a108a10
mt7996e 0000:01:00.0: WM Firmware Version: ____000000, Build Time: ...
mt7996e 0000:01:00.0: DSP Firmware Version: ____000000, Build Time: ...
ieee80211 phy0: Selected rate control algorithm 'minstrel_ht'
```

> 补丁 `967-pcie-mediatek-gen3-add-wifi-reset-deassert-delay.patch` 依然保留在源码树里，
> 但因为 DTS 不再使用 `wifi-reset-gpios`，它对这块板子**不生效**。
> 保留它是为了给其他板子（需要复位但缺释放延时）用。

### 顺带排除掉的因素

这些都试过，**都不是原因**：

| 尝试 | 结果 |
|---|---|
| `max-link-speed = <2>`（降到 Gen2） | 无效 |
| `pci=pcie_bus_safe` 内核参数 | 无效 |
| `pcie_aspm=off` | 无效 |
| `noaer` | 无效（只是让 AER 不再刷屏） |
| `wifi-deassert-msleep = 500` | 无效（延时确实生效了，但不解决问题） |
| 换通用版 `mt7992_*` 固件 | 无效 |
| 确认天线接好 | 与驱动初始化无关（那时射频还没上电） |

---

## 阶段 3：刷完机第一次启动没有 Wi-Fi

### 现象

```
iw dev                      → 无输出
ls /sys/bus/pci/devices/    → 只有 0000:00:00.0，没有 0000:01:00.0
```

`reboot` 一次之后又正常了。

### 根因

`mtkupgrade fw` 最后会问 `Run image after upgrading? (Y/n)`。选 `Y` 时，
U-Boot **用当前 RAM 里的 `bootargs` 启动新系统**。

调试期间如果执行过：

```
MT7987> setenv bootargs ... module_blacklist=mt7996e ...
```

这个变量没 `saveenv`（不写 flash），但**一直留在 RAM 里**，于是新系统带着
`module_blacklist=mt7996e` 启动 —— 内核直接拒绝加载驱动，看起来就是"Wi-Fi 没了"。

`reboot` / 断电后 U-Boot 从 flash 重新读取 u-boot-env，`bootargs` 变回空，
系统改用 FIT 镜像里自带的 bootargs，一切正常。

### 修复

刷机前先清一次：

```
MT7987> setenv bootargs
MT7987> saveenv
```

---

## 最终验证

```sh
iw dev                     # phy0.0-ap0 (2.4G) + phy0.1-ap0 (5G)
iw phy | head -40          # Band 1: 2412~2484, Band 2: 5180+ (含 DFS)
dmesg | grep mt7996        # 不应有 error / timeout / abort
```

`iw phy` 应该看到两个 Band，`AWGN`/`radar detection` 等能力齐全。

## 另一个已知限制：`eeprom load fail, use default bin`

```
mt7996e 0000:01:00.0: eeprom load fail, use default bin
```

`Factory` 分区是空的（全 `0xFF`），驱动回退到 MTK 内置的默认 EEPROM。后果：

- MAC 固定为 MTK 默认值（`00:0c:43:xx:xx:xx`）
- 没有逐台校准数据，发射功率被限制在 20 dBm

不影响功能，但性能不是最优。要改善需要厂商提供该模组的 Factory 数据。
