# 02 · 编译

## 版本矩阵

| 组件 | 版本 |
|---|---|
| OpenWrt | main，commit `899e928421cf1f6c729db32fc10816720cc98f16` |
| 内核 | 6.18.64 |
| mt76 | 2026-10-28 |
| 工具链 | GCC 15.3.0 + musl |
| QModem（第三方 feed） | `https://github.com/FUjr/QModem.git` 分支 `main` |

## 宿主机需求

- 64 位 Linux（Debian 12/13、Ubuntu 22.04+ 均可）
- **≥ 4 核 / 8 GB 内存 / 40 GB 空闲磁盘**（全量编译约 25 GB）
- 全量编译耗时：6 核约 **1.5~2 小时**

### 依赖（有 root）

```bash
sudo apt update
sudo apt install -y build-essential clang flex bison g++ gawk \
    gcc-multilib g++-multilib gettext git libncurses-dev libssl-dev \
    python3 python3-distutils rsync unzip zlib1g-dev file wget subversion
```

### 依赖（无 root，用户目录方案）

如果只有普通账号（比如借用的服务器），可以把三个关键依赖解到 `~/devel/root`：

```bash
mkdir -p ~/devel/debs ~/devel/root && cd ~/devel/debs
apt-get download gawk libsigsegv2 libncurses-dev libelf-dev libssl-dev \
                 zlib1g-dev pkgconf pkgconf-bin libpkgconf3
for f in *.deb; do dpkg-deb -x "$f" ~/devel/root; done
ln -sf gawk ~/devel/root/usr/bin/awk
```

建一个 `~/devel/env.sh`：

```bash
export PATH="$HOME/devel/root/usr/bin:$PATH"
export CPATH="$HOME/devel/root/usr/include:$HOME/devel/root/usr/include/x86_64-linux-gnu"
export LIBRARY_PATH="$HOME/devel/root/usr/lib/x86_64-linux-gnu:$HOME/devel/root/lib/x86_64-linux-gnu"
export LD_LIBRARY_PATH="$HOME/devel/root/usr/lib/x86_64-linux-gnu:$HOME/devel/root/lib/x86_64-linux-gnu"
export PKG_CONFIG_PATH="$HOME/devel/root/usr/lib/x86_64-linux-gnu/pkgconfig:$HOME/devel/root/usr/share/pkgconfig"
export PKG_CONFIG="$HOME/devel/root/usr/bin/pkg-config"
export LC_ALL=C
umask 022
```

验证：

```bash
source ~/devel/env.sh
awk --version | head -1        # 必须是 GNU Awk
pkg-config --cflags ncurses    # 必须有输出
```

> ⚠️ **每次开新终端都要 `source ~/devel/env.sh`**，尤其是跑 `feeds update` 之前。
> 忘了 source 会导致 `feeds/*.index` 生成空文件，menuconfig 里一个包都看不到。

## 源码与 feeds

```bash
git clone --depth 1 --branch main https://github.com/openwrt/openwrt.git
cd openwrt && git checkout 899e928

cp feeds.conf.default feeds.conf
echo "src-git qmodem https://github.com/FUjr/QModem.git;main" >> feeds.conf

source ~/devel/env.sh
./scripts/feeds update -a
./scripts/feeds install -a
```

## 应用本 BSP

```bash
git clone <本仓库> ~/ry7987a-5k-openwrt
~/ry7987a-5k-openwrt/scripts/apply.sh "$PWD"
```

`apply.sh` 做三件事：

1. 拷 `mt7987a-ry7987a-5k.dts` 和 967 号内核补丁
2. 拷 `package/ry7987a-5k/`
3. 给 `filogic.mk` 和 `02_network` 打补丁

它是幂等的，重复执行会提示"已存在，跳过"。

## 配置

```bash
cp ~/ry7987a-5k-openwrt/configs/ry7987a-5k.config .config
make defconfig
```

### 必须手工确认的两项

**① 关掉不需要的 `trusted-firmware-a-*`**

`make defconfig` 会默认打开 7 个 ATF 包（给所有 MTK 板子编 bootloader），本板完全用不上，
白烧 10~20 分钟：

```bash
python3 - <<'EOF'
import re
p='.config'; s=open(p).read().split('\n'); out=[]
for ln in s:
    m=re.match(r'(CONFIG_PACKAGE_trusted-firmware-a[^=]*)=y$', ln)
    out.append('# %s is not set' % m.group(1) if m else ln)
open(p,'w').write('\n'.join(out))
EOF
make defconfig
grep -c "trusted-firmware-a.*=y" .config    # 必须是 0
```

**② 确认固件包齐全**

```bash
grep -E "kmod-mt7992(-23)?-firmware" .config
```

必须两个都是 `y`。只装通用版会 probe 失败（见 [04-wifi-mt7991av.md](04-wifi-mt7991av.md)）。

## 编译

```bash
make download -j8      # 先把源码全部下载好
make -j$(nproc)
```

### 下载卡住的应对

OpenWrt 的 `scripts/download.pl` 只设了 `--connect-timeout`，**连接建立后对方不发数据会无限等**。
本项目实测被卡过 4 小时。两个办法：

**办法 A：给 curl 加超时（推荐）**

```bash
sed -i 's/curl -f --connect-timeout 5 --retry 3 --location/curl -f --connect-timeout 5 --retry 3 --location --speed-limit 1024 --speed-time 45/' scripts/download.pl
```

**办法 B：手工从国内镜像取**

| 文件 | 镜像 |
|---|---|
| `linux-6.18.64.tar.xz`（155 MB） | `https://mirrors.aliyun.com/linux-kernel/v6.x/` |
| `linux-firmware-20261124.tar.xz`（680 MB） | `https://mirrors.aliyun.com/linux-kernel/firmware/` |

下载后 `sha256sum` 核对，写进 `dl/<文件名>.hash`（内容就是哈希字符串），再跑 `make`。

## 产物

```
bin/targets/mediatek/filogic/
├── ...-squashfs-factory.itb      28.8 MB   ★ U-Boot mtkupgrade 用
├── ...-squashfs-sysupgrade.itb   28.8 MB     系统内升级用
└── ...-initramfs.itb             25.8 MB     内存试跑，不写 flash
```

`factory.itb` 和 `sysupgrade.itb` 的区别只在**末尾有没有 OpenWrt 的 metadata**：

```makefile
IMAGE/sysupgrade.itb := ... | pad-rootfs | append-metadata   # 有 metadata
IMAGE/factory.itb    := ... | pad-rootfs                     # 没有
```

`mtkupgrade fw` 要的是后者。

## 一个真实的下载坑：`libev`

`https-dns-proxy` 依赖 `libev`，而它的官方源 `dist.schmorp.de` 和 OpenWrt 的
`mirror2.openwrt.org` 在国内经常连不上，表现为：

```
curl: (28) Connection timed out after 5002 milliseconds
ERROR: package/feeds/packages/libev failed to build.
```

从镜像取：

```bash
# 期望哈希（见 feeds/packages/libs/libev/Makefile 的 PKG_HASH）
# 507eb7b8d1015fbec5b935f34ebed15bf346bed04a11ab82b8eee848c4205aea

curl -fsSL -o dl/libev-4.33.tar.gz https://dist.schmorp.de/libev/Attic/libev-4.33.tar.gz
sha256sum dl/libev-4.33.tar.gz
```

> 注意 Debian 的 `libev-4.33.orig.tar.gz` 虽然同名但**打包方式不同，哈希对不上**，
> 不能用。必须用上游 `dist.schmorp.de` 的原版。

## 产物自检

```bash
# FIT 结构
staging_dir/host/bin/mkimage -l bin/targets/mediatek/filogic/*-factory.itb

# 设备树
DTC=build_dir/target-aarch64_cortex-a53_musl/u-boot-v*/scripts/dtc/dtc
$DTC -I dtb -O dts build_dir/target-aarch64_cortex-a53_musl/linux-mediatek_filogic/image-mt7987a-ry7987a-5k.dtb \
  | grep -E "compatible|bootargs|volname"

# 根文件系统内容
unsquashfs -l build_dir/target-aarch64_cortex-a53_musl/linux-mediatek_filogic/root.squashfs \
  | grep -E "mt7992_rom_patch_23|i2p5ge-phy-pmb|usr/sbin/fitblk"
```

期望看到：

- `compatible = "mediatek,mt7987a-spim-snand-evb-usb3"`
- `bootargs` 里含 `ubi.block=0,firmware root=/dev/fit0`
- `volname = "firmware"`
- 三个关键文件都在

## 常见编译错误

| 错误 | 原因 | 解决 |
|---|---|---|
| `asort: function not defined` | 用的是 mawk | 装 gawk，或 `source ~/devel/env.sh` |
| `ncurses.h: No such file` | 缺 libncurses-dev | 按上面装依赖 |
| menuconfig 里没有任何包 | `feeds update` 时没 source env | 删 `feeds/*.index` 重跑 |
| `objtool: ... libelf` | 缺 libelf-dev | 装依赖 |
