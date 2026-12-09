# 预编译固件

本目录用于存放编译产物，**不纳入 git**（见根目录 `.gitignore`）。

## 自己编译

```bash
./scripts/build.sh /path/to/openwrt
```

产物在 `bin/targets/mediatek/filogic/`：

| 文件 | 用途 |
|---|---|
| `...-squashfs-factory.itb` | U-Boot `mtkupgrade fw` 刷写 |
| `...-squashfs-sysupgrade.itb` | 系统内 `sysupgrade` |
| `...-initramfs.itb` | TFTP 载入内存试跑，不写 flash |

## 校验

```bash
staging_dir/host/bin/mkimage -l ...-factory.itb
```

应看到三个子镜像：`kernel-1`（6.18.64）、`rootfs-1`（squashfs）、`fdt-1`。

## 刷之前

读 [../docs/03-flash.md](../docs/03-flash.md)，**只有 `Upgrade firmware` 是安全的**。
