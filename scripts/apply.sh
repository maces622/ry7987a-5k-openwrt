#!/bin/sh
#
# 把 RY7987A-5K 的板级支持打到一棵干净的 OpenWrt 源码树上。
#
# 用法:
#   ./scripts/apply.sh /path/to/openwrt
#   ./scripts/apply.sh                      # 默认 ~/src/openwrt
#
# 可重复执行（已打过补丁会跳过）。
#
set -e

OPENWRT="${1:-$HOME/src/openwrt}"
HERE=$(cd "$(dirname "$0")/.." && pwd)

if [ ! -d "$OPENWRT/target/linux/mediatek" ]; then
	echo "错误: $OPENWRT 不是 OpenWrt 源码树" >&2
	exit 1
fi

echo "==> 目标源码树: $OPENWRT"

# ---------------------------------------------------------------- 1. 新文件
echo "==> 安装新文件"

install -D -m 644 \
	"$HERE/target/linux/mediatek/dts/mt7987a-ry7987a-5k.dts" \
	"$OPENWRT/target/linux/mediatek/dts/mt7987a-ry7987a-5k.dts"

install -D -m 644 \
	"$HERE/target/linux/mediatek/patches-6.18/967-pcie-mediatek-gen3-add-wifi-reset-deassert-delay.patch" \
	"$OPENWRT/target/linux/mediatek/patches-6.18/967-pcie-mediatek-gen3-add-wifi-reset-deassert-delay.patch"

rm -rf "$OPENWRT/package/ry7987a-5k"
cp -r "$HERE/package/ry7987a-5k" "$OPENWRT/package/ry7987a-5k"

# ---------------------------------------------------------------- 2. 补丁
echo "==> 打入主干改动"
for p in \
	"target/linux/mediatek/image/filogic.mk.patch" \
	"target/linux/mediatek/filogic/base-files/etc/board.d/02_network.patch"
do
	src="$HERE/$p"
	[ -f "$src" ] || { echo "   跳过(缺失) $p"; continue; }

	# 先判断"是否已经打过了"（反向 dry-run 成功 = 已应用），
	# 用 -f/-t 避免 patch 在交互式提问上卡住（CI 里会 hang）
	if patch -p1 -d "$OPENWRT" -R --dry-run --silent -f -t < "$src" >/dev/null 2>&1; then
		echo "   已存在，跳过 $p"
	elif patch -p1 -d "$OPENWRT" --dry-run --silent -f -t < "$src" >/dev/null 2>&1; then
		patch -p1 -d "$OPENWRT" --silent -f -t < "$src"
		echo "   已应用 $p"
	else
		echo "   警告: $p 无法干净应用（上游可能改了上下文）" >&2
		exit 1
	fi
done

# ---------------------------------------------------------------- 3. 检查
echo "==> 校验"
if grep -q "mediatek_mt7987a_ry7987a_5k" "$OPENWRT/target/linux/mediatek/image/filogic.mk"; then
	echo "   ✓ filogic.mk 中已存在设备定义"
else
	echo "   ✗ filogic.mk 中找不到设备定义" >&2
	exit 1
fi

echo
echo "完成。接下来:"
echo "  cp configs/ry7987a-5k.config $OPENWRT/.config"
echo "  cd $OPENWRT && make defconfig && make -j\$(nproc)"
echo
echo "或者直接: ./scripts/build.sh $OPENWRT"
