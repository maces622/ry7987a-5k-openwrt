# 05 · 5G 模块（RW350R-GL / FM350 系列）

## 模块信息

板上实测枚举结果：

```
lsusb:  0e8d:7127  MediaTek Inc. RW350R-GL
AT+CGMI: Rolling Wireless S.a.r.l.
AT+CGMM: RW350R-GL
AT+CGMR: 81601.0000.00.29.25
```

MediaTek T700 平台，**RNDIS** 数据模式，暴露 7 个 ttyUSB 口。

### 关键：AT 口不是 ttyUSB3

网上大多数 FM350 教程写的是 `/dev/ttyUSB3`，但**这块模块是 `ttyUSB1`**：

```sh
for n in 0 1 2 3 4 5 6; do
    printf "ttyUSB%s : " $n
    timeout 5 tom_modem -d /dev/ttyUSB$n -o a -c "ATI" -t 3 2>&1 | tr '\n' ' ' | cut -c1-80
    echo
done
```

只有 `ttyUSB1` 有回应。QModem 自己探测的结果也是对的：

```
qmodem.2_1_2.at_port='/dev/ttyUSB1'
qmodem.2_1_2.valid_at_ports='/dev/ttyUSB1' '/dev/ttyUSB3'
```

> 排查时**永远先确认 AT 口**。用错端口会得到 `[ERR]Failed to run operation 1`
> 或者 `at port response unexpected`，看起来像是模块坏了。

## 信号与注册状态怎么看

```
AT+CPIN?      → +CPIN: READY
AT+COPS?      → +COPS: 0,0,"4E2D56FD8054901A",11
```

`4E2D56FD8054901A` 是运营商的 **UCS2 十六进制编码**：

```
4E2D = 中
56FD = 国
8054 = 联
901A = 通
```

即"中国联通"。最后的 `11` 是 access technology，`11 = NR5G-SA`（5G 独立组网）。

> 这些小工具很好用：
> ```sh
> echo "4E2D56FD8054901A" | xxd -r -p | iconv -f UTF-16BE -t UTF-8
> ```

**`AT+CSQ` 返回 `99,99` 不代表没信号**。在纯 5G SA 下 CSQ 经常是 99，
要看 `AT+CESQ`：

```
AT+CESQ → +CESQ: 30,99,255,255,12,46,65,89,85
                    ↑            ↑  ↑
                  rxlev        rsrq rsrp(=n-140 → -94 dBm)
```

`rsrp = 46` → **-94 dBm，信号良好**。

## 数据连接

```
AT+CGDCONT?  → +CGDCONT: 3,"IPV4V6","3gnet",...     ← cid 3 = 3gnet
               +CGDCONT: 0,"IPV4V6","",...          ← cid 0 = 空（QModem 写的）
               +CGDCONT: 1,"IPV4V6","ims",...
AT+CGACT?    → +CGACT: 3,1                          ← cid 3 已激活
AT+CGPADDR=3 → +CGPADDR: 3,"10.190.82.43",""        ← 拿到运营商 IP
```

> `cid 3` 是模块自带的默认 profile。QModem 的 `pdp_index` 默认 `0`，
> 但用它也能成功 —— 见下一节的竞态。

## ★ 核心坑：APN 与拨号的竞态

### 现象

日志无限循环：

```
modem_dial:dialing: vendor:fibocom; platform:mediatek; driver:rndis; apn:; command:AT+CGACT=1,0 pdp_index:0
modem_dial:dial_cmd: AT+CGACT=1,0; cgdcont_cmd: AT+CGDCONT=0,"IPV4V6",""
modem_dial:at port response unexpected
（每 23 秒一轮，永不停止）
```

`eth2` 永远没有 IPv4 地址，整个系统没有 WAN 出口。

### 根因

`modem_dial.sh` 在启动时把整段 uci 配置**读进内存**，之后不再重读：

```
开机 ~13 s   QModem 拨号启动 → 缓存"apn 为空"
开机 ~27 s   qmodem-apn 脚本才把 apn=3gnet 写进 uci
之后         拨号进程没有重读 → 一直用空 APN 重试 → 永远失败
```

**只改 uci 不够，必须让拨号进程重启。**

### 修复（本 BSP 的 `qmodem-apn` 脚本）

```sh
# package/ry7987a-5k/files/qmodem-apn.init
apply_default_apn() {
	local s changed=1
	for s in $(uci show qmodem | sed -n 's/^qmodem\.\([0-9A-Za-z_.-]*\)=modem-device$/\1/p'); do
		[ -n "$(uci -q get qmodem.$s.apn)" ] && continue
		uci -q set qmodem.$s.apn="$DEFAULT_APN"
		logger -t qmodem-apn "default APN '$DEFAULT_APN' applied to $s"
		changed=0
	done
	[ "$changed" = 0 ] && uci -q commit qmodem
	return "$changed"
}

redial() {
	logger -t qmodem-apn "restarting qmodem_network so the dial picks up the new APN"
	/etc/init.d/qmodem_network restart
}
```

两个关键点：

1. 首次轮询间隔 **5 秒**（不是 15 秒），缩小竞态窗口
2. 写完 APN **立刻 `qmodem_network restart`**，逼拨号进程重读配置

### 手工验证

```sh
# 1. 确认 APN 进了 uci
uci get qmodem.2_1_2.apn

# 2. 重启拨号（这一步是必须的）
/etc/init.d/qmodem_network restart

# 3. 等 20 秒看结果
tail -6 /var/run/qmodem/2_1_2_dir/dial_log
```

成功的话日志是：

```
modem_dial:dialing: ... apn:3gnet; command:AT+CGACT=1,0 pdp_index:0
modem_dial:dial_cmd: AT+CGACT=1,0; cgdcont_cmd: AT+CGDCONT=0,"IPV4V6","3gnet"
modem_dial:ip changed from , to ,10.201.47.85
modem_dial:set interface 2_1_2 to 10.201.47.85
```

接口立即就有了地址：

```
eth2: inet 10.201.47.85/24
default via 10.201.47.1 dev eth2 metric 11
```

### 关于 `pdp_index`

网上有说法要改成 `1` 或 `3`。**实测在这块模块上 `pdp_index=0` 完全正常**，
`3` 也能用（会直接复用模块自带的 cid 3 profile）。

如果以后遇到 `at port response unexpected`，**先确认 APN 和重启**，再考虑改 cid。

## 验证 5G 通不通

```sh
ping -c3 223.5.5.5
ping -4 -c2 www.baidu.com
curl -s -o /dev/null -w "%{http_code}\n" http://www.baidu.com
```

## QModem 常见问题

| 现象 | 原因 | 解决 |
|---|---|---|
| `at port response unexpected` | APN 空的 / AT 口错 | 见上面的竞态分析 |
| `eth2` 没地址 | 拨号没成功 | `tail /var/run/qmodem/2_1_2_dir/dial_log` |
| AT 命令全失败 | 用错端口 | 逐个试 ttyUSB0~6 |
| `AT+CGACT=1,3` 返回 `+CME ERROR: 0` 但 `CGPADDR` 有 IP | 模块固件的怪脾气 | 忽略，以 `CGPADDR` 为准 |
| 拨号成功但 `ping` 不通 | 防火墙 wan 区没有这个接口 | `uci add_list firewall.@zone[1].network='2_1_2'` |

## 天线

**必须接**。没接天线时：

```
AT+CSQ → 99,99（无信号）
AT+CGACT → ERROR
```

这是排查时最容易忽略的一环 —— 曾经花了半天以为是驱动问题，接上天线立刻正常。

模组有 2 个 MHF4 天线座（MAIN / AUX），接 MAIN 就够用。
