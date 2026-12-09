# 03 · 刷机与救砖

## 三种方式对比

| 方式 | 风险 | 适用 |
|---|---|---|
| U-Boot `mtkupgrade fw` | 低（只写 ubi） | ★ 推荐 |
| 系统内 `sysupgrade` | 中（单卷 FIT 布局，出错难救） | 已经跑着 OpenWrt 时 |
| `tftpboot + bootm` initramfs | **零**（不写 flash） | 改设备树后的试跑 |

## 前置：TFTP 服务器

```bash
sudo apt install tftpd-hpa
sudo mkdir -p /srv/tftp
sudo tee /etc/default/tftpd-hpa >/dev/null <<'EOF'
TFTP_USERNAME="tftp"
TFTP_DIRECTORY="/srv/tftp"
TFTP_ADDRESS="0.0.0.0:69"
TFTP_OPTIONS="--secure --create"
EOF
sudo systemctl restart tftpd-hpa
sudo chmod -R a+rX /srv/tftp
sudo cp factory.itb /srv/tftp/
```

自测：

```bash
curl -s tftp://127.0.0.1/factory.itb -o /tmp/t.itb && cmp /tmp/t.itb /srv/tftp/factory.itb && echo OK
```

### 网卡配双地址

U-Boot 里写的是 `10.10.18.x`，系统起来后是 `192.168.1.x`，所以两个都配上：

```bash
sudo nmcli con add type ethernet ifname enp3s0 con-name board-tftp \
     ipv4.method manual ipv4.addresses 10.10.18.100/24
sudo nmcli con mod board-tftp +ipv4.addresses 192.168.1.2/24
sudo nmcli con up board-tftp

cat /sys/class/net/enp3s0/carrier      # 必须是 1
```

> `carrier=0` 是最常见的失败原因。网线没插好、插错口、或者对端没上电，都会导致
> `ARP Retry count exceeded`。

## U-Boot 菜单

上电后持续按任意键，出现：

```
  *** U-Boot Boot Menu ***

     1. Startup system (Default)
     2. Upgrade firmware
     3. Upgrade ATF BL2
     4. Upgrade ATF FIP
     5. Upgrade ATF single image
     6. Startup system (Web failsafe)
     7. Load image
     8. Start Web failsafe
     0. U-Boot console
```

**认文字不认数字**（不同 U-Boot 版本编号有差异）。只能选：

- `Startup system` —— 正常启动
- `Upgrade firmware` —— 刷系统（安全）
- `U-Boot console` —— 敲命令

下面这些**一律不要碰**，它们会改写 BL2/FIP，失败就是硬砖：

```
Upgrade ATF BL2
Upgrade ATF FIP
Upgrade ATF BL31 only
Upgrade bootloader only
Upgrade single image        ← 这个会连 BL2/FIP 一起写
```

## 刷写（推荐路径）

进 U-Boot console（菜单里选 `0. U-Boot console`），提示符是 `MT7987>`：

```
MT7987> setenv bootargs          ← 先清空，见下方"坑"
MT7987> saveenv
MT7987> setenv ipaddr 10.10.18.1
MT7987> setenv serverip 10.10.18.100
MT7987> setenv netmask 255.255.255.0
MT7987> mtkupgrade fw
```

交互过程：

| 提示 | 回答 |
|---|---|
| `Run image after upgrading? (Y/n):` | `Y` 或回车 |
| `Available load methods:` | **回车**（默认 0 = TFTP） |
| 三个 IP 提示 | 回车（已 setenv） |
| `Input file name:` | `factory.itb` |

关键校验点：

```
Bytes transferred = 28835844 (1b82004 hex)
```

**数字对不上就是文件不对或名字敲错。**

写完：

```
*** fw upgrade completed! ***
```

然后 `reset` 或断电重上电。

### ⚠️ 坑：先用 setenv 清 bootargs

`mtkupgrade fw` 选 `Run image after upgrading? Y` 时，U-Boot **用当前 RAM 里的
`bootargs`** 启动新系统。如果之前调试时执行过：

```
MT7987> setenv bootargs ... module_blacklist=mt7996e ...
```

这个变量虽然没 `saveenv`（不写 flash），但**一直留在 RAM 里**，会让新系统带着
`module_blacklist` 启动 —— 表现为"刷完 Wi-Fi 没了"。

`reset` 或断电后 U-Boot 从 flash 重新加载环境变量，才恢复正常。

所以 **刷机前先 `setenv bootargs` + `saveenv`**，或者刷完断电重上电一次再验收。

## 零风险试跑（改设备树后必做）

不写 flash，断电即恢复：

```
MT7987> setenv bootargs console=ttyS0,115200n1 earlycon=uart8250,mmio32,0x11000000 pci=pcie_bus_safe,noaer pcie_aspm=off ubi.block=0,firmware root=/dev/fit0 rootwait
MT7987> setenv ipaddr 10.10.18.1
MT7987> setenv serverip 10.10.18.100
MT7987> tftpboot 0x48000000 initramfs.itb
MT7987> bootm 0x48000000
```

initramfs 大小 **25755648** 字节。

> `bootm` 是**热启动**：SoC 复位但 Wi-Fi 芯片等外设不断电，仍保持上一次的状态。
> 所以 `bootm` 通过**不等于**冷启动通过，最终一定要断电重启验证一次。

## 系统内升级

```bash
scp ...-squashfs-sysupgrade.itb root@192.168.1.1:/tmp/
ssh root@192.168.1.1
sysupgrade -n /tmp/...-squashfs-sysupgrade.itb
```

`-n` 表示不保留配置。系统是单卷 FIT 布局，升级过程中断电需要用 U-Boot 救回。

## 救砖

### 能进 U-Boot 菜单

用 `Upgrade firmware` 刷回官方固件即可。

### 进不了 U-Boot，但 BL2 还在

串口能看到：

```
NOTICE:  BL2: v2.12.0(release)
NOTICE:  WDT: Cold boot
```

说明 BL2 完好。MTK 的 BL2 支持从 SD 卡或 UART 恢复，具体取决于 build 选项
（`MTK_BL2_BOOT_...`）。这块板子实测 UART 恢复不可用，需要 USB 烧录。

### 完全没输出

只能拆 flash 用编程器写回备份，或者找卖家返修。

**所以：刷机前一定要备份。**

```bash
# 在原厂系统里
dd if=/dev/mtd0 of=/tmp/BL2.bin
dd if=/dev/mtd1 of=/tmp/u-boot-env.bin
dd if=/dev/mtd2 of=/tmp/Factory.bin
dd if=/dev/mtd3 of=/tmp/FIP.bin
```

## 回滚到原厂

用卖家给的 `MT7987A-SDK21.02-*.bin`，同样走 `mtkupgrade fw`。
刷之前先在 U-Boot 里确认 `printenv mtdparts` 里的 volume 名和官方固件一致。
