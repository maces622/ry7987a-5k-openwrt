#!/bin/sh
#
# 一键编译 RY7987A-5K 固件。
#
# 用法:
#   ./scripts/build.sh /path/to/openwrt
#
# 前置条件见 docs/02-build.md（宿主机依赖 + feeds）。
#
set -e

OPENWRT="${1:-$HOME/src/openwrt}"
HERE=$(cd "$(dirname "$0")/.." && pwd)
JOBS="${JOBS:-$(nproc 2>/dev/null || echo 4)}"

cd "$OPENWRT"

echo "==> 应用板级支持"
"$HERE/scripts/apply.sh" "$OPENWRT"

echo "==> 安装 feeds（含 QModem 第三方 feed）"
grep -q "^src-git qmodem" feeds.conf 2>/dev/null || \
	echo "src-git qmodem https://github.com/FUjr/QModem.git;main" >> feeds.conf
./scripts/feeds update -a
./scripts/feeds install -a

echo "==> 生成 .config"
cp "$HERE/configs/ry7987a-5k.config" .config
make defconfig

echo "==> 下载源码"
make download -j8 || true

echo "==> 编译（-j$JOBS，约 1~2 小时）"
make -j"$JOBS"

echo
echo "==> 产物:"
ls -l bin/targets/mediatek/filogic/*ry7987a_5k*.itb
