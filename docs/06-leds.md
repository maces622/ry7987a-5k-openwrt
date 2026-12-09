# 06 · 指示灯

模组右边缘有 **三个 LED**（丝印可见）：

```
PWR      ← 电源灯
2.4G     ← 由 GPIO43 控制（blue:wlan2g）
5.5G     ← 由 GPIO44 控制（blue:wlan5g）
```

## 实测结论

| LED | sysfs 名 | 驱动 | 能否软件控制 | 实测 |
|---|---|---|---|---|
| **2.4G** | `blue:wlan2g` | `leds-gpio` (GPIO43) | ✅ **可以** | 写 `brightness=1` 立即点亮 |
| **5.5G** | `blue:wlan5g` | `leds-gpio` (GPIO44) | ✅ 可以 | 同上 |
| **PWR** | `blue:pwr` | `leds-pwm` (PWM0 / GPIO13) | ❌ **不能** | 见下 |

### PWR 灯的详细排查

设备树（照原厂）定义：

```dts
pwm_led: pwm-led {
	compatible = "pwm-leds";
	pinctrl-names = "default";
	pinctrl-0 = <&pwm_pins>;
	status = "okay";

	led {
		label = "blue:pwr";
		pwms = <&pwm 0 50000 0>;      /* pwm0, 20 kHz, 极性 0 */
		max_brightness = <255>;
		active-low;
		linux,default-trigger = "default-on";
	};
};
```

驱动是完全正常的：

```
/sys/class/leds/blue:pwr -> ../../devices/platform/pwm-led/leds/blue:pwr   ✅ 绑定成功
max_brightness = 255                                                      ✅
/proc/device-tree/pwm-led/led/pwms = 0b | 00000000 | 0000c350 | 00000000   ✅ 50000 ns
/sys/kernel/debug/pwm: pwm-0 (led): requested, enabled, 49991/49991 ns      ✅ 被占用
pinctrl: pin 13 (PWM0): device pwm-led function pwm group pwm0             ✅ 引脚复用正确
```

`leds-pwm` 的 duty 计算（`drivers/leds/leds-pwm.c`）：

```c
duty = period * brightness / max;
if (active_low)
	duty = period - duty;
```

| brightness | duty | 理论状态（active-low LED） |
|---|---|---|
| 0 | 100% | 灭 |
| 64 | 74.9% | 暗 |
| 128 | 49.8% | 半亮 |
| 192 | 24.7% | 亮 |
| 255 | 0%（PWM 停振） | 亮 |

实测 duty 变化完全符合公式，**但灯始终不亮**（0 / 128 / 254 / 255 都试过）。

### 结论

**PWM0（GPIO13）上挂了 driver，但实际没有 LED**。

按模组规格书，GPIO13 的定义是：

```
GPIO13 (B13)  PWM0 / 2P5G_LED1_P0（模组内部上拉）
```

也就是说它同时是 **2.5G PHY 的 LED1**，底板把它给了网口灯或悬空，
并没有接到 `PWR` 那盏灯上。原厂 DTS 里的 `pwm-led` 节点是从
MTK MT7987A EVB 参考设计继承来的，**在这块板子上是空驱动**。

> 想让 PWR 灯可控，需要底板原理图确认它实际接的是哪个 GPIO。

## 本 BSP 的 LED 策略

`package/ry7987a-5k/files/51-ry7987a-leds`（uci-defaults，开机执行一次）：

```sh
set_led_off led_wlan2g blue:wlan2g WLAN2G
set_led_off led_wlan5g blue:wlan5g WLAN5G
set_led_off led_wifi   mt76-phy0   WIFI
```

把 2.4G / 5.5G / Wi-Fi 芯片的指示灯全部关掉（安静、不刺眼）。

`package/ry7987a-5k/files/disable-port-leds.init`：

```sh
# MT7531 GPHY LED Basic Control Register: MMD devad 31, reg 0x21
# 默认 0x000b → 写 0x0008 关闭全部网口 LED 输出
phytool write lan0/0:31/0x21 0x0008
```

关掉前面板上 LAN0~LAN4 的网口灯。想恢复：

```sh
phytool write lan0/0:31/0x21 0x000b
```

## 常用命令

```sh
ls /sys/class/leds/
cat /sys/class/leds/blue:wlan2g/trigger
echo none  > /sys/class/leds/blue:wlan2g/trigger
echo 1     > /sys/class/leds/blue:wlan2g/brightness     # 亮
echo 0     > /sys/class/leds/blue:wlan2g/brightness     # 灭

# 闪烁
for i in 1 2 3; do
	echo 1 > /sys/class/leds/blue:wlan2g/brightness; sleep 1
	echo 0 > /sys/class/leds/blue:wlan2g/brightness; sleep 1
done
```

> **注意极性的陷阱**：`blue:pwr` 在 DTS 里带 `active-low`，所以
> `brightness=0` 对应 **100% 占空比**。如果换一块真的接了 LED 的板子，
> 记住 `0` 和 `255` 的语义和普通 GPIO LED 是反的。
