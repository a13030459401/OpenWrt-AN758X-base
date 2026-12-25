#!/bin/bash
# ================================================================
# diy-part2.sh —— 默认值定制（.config 加载后运行，cwd = ponwrt 根）
#   1) 时区 CST-8 / Asia/Shanghai   2) 5G WiFi：CN / auto / HE160
#   3) 概览页 CPU 行 USR/SYS + 每核   4) 固件版本追加作者与构建时间
# ================================================================

set -euo pipefail

echo "=========================================="
echo "默认值定制：时区 + 5G WiFi (diy-part2.sh)"
echo "=========================================="

# 后台默认 LAN IP 与无线参数（编译期常量，写进 config_generate / uci-defaults）
LAN_IP="${LAN_IP:-192.168.2.1}"
WIFI_2G_SSID="${WIFI_2G_SSID:-Ponwrt-2.4G}"
WIFI_5G_SSID="${WIFI_5G_SSID:-Ponwrt-5G}"
WIFI_ENCRYPTION="${WIFI_ENCRYPTION:-psk2}"
WIFI_KEY="${WIFI_KEY:-password}"
WIFI_5G_COUNTRY="${WIFI_5G_COUNTRY:-CN}"       # 国家代码（CN = 中国）
WIFI_5G_CHANNEL="${WIFI_5G_CHANNEL:-auto}"     # 信道（auto = 自动选择）
WIFI_5G_HTMODE="${WIFI_5G_HTMODE:-HE160}"      # 160MHz（WiFi6）；回落 HE80
WIFI_5G_FALLBACK="${WIFI_5G_FALLBACK:-HE80}"   # 硬件不支持 160MHz 时的回落值

# 可由 workflow 的 fw_author 输入项覆盖（经 env 注入）；本地单独跑时默认 qwe
FW_AUTHOR="${FW_AUTHOR:-qwe}"
FW_BUILD_TIME="${FW_BUILD_TIME:-}"
FW_DESC_SUFFIX="${FW_DESC_SUFFIX:-}"

echo "配置：5G country=$WIFI_5G_COUNTRY channel=$WIFI_5G_CHANNEL htmode=$WIFI_5G_HTMODE fallback=$WIFI_5G_FALLBACK"
echo "配置：FW_AUTHOR=$FW_AUTHOR"

# 1. 改 config_generate 默认值（首次开机生成的 /etc/config/system）
CFG="package/base-files/files/bin/config_generate"

if [ -f "$CFG" ]; then
  # 兼容 @system[-1]（旧）与 @system[0]（OpenWrt 21+）
  sed -i "s/option timezone.*/option timezone 'CST-8'/" "$CFG"
  sed -i "s/option zonename.*/option zonename 'Asia\/Shanghai'/" "$CFG"
  sed -i "s/192\.168\.1\.1/${LAN_IP}/g" "$CFG"
  echo "✅ config_generate 默认时区 -> CST-8 / Asia/Shanghai，默认 LAN IP -> ${LAN_IP}"
else
  echo "::warning::未找到 $CFG，跳过默认值修改"
fi

# 1b. uci-defaults：首启确保后台默认 IP 为 ${LAN_IP}（仅当仍为出厂 192.168.1.1 时修改）
mkdir -p files/etc/uci-defaults
cat > files/etc/uci-defaults/98-lan-ip <<LANEOF
#!/bin/sh
LAN_CUR="\$(uci -q get network.lan.ipaddr 2>/dev/null)"
case "\$LAN_CUR" in
	192.168.1.1)
		uci -q set network.lan.ipaddr='${LAN_IP}'
		uci -q commit network
		;;
	192.168.1.1/*)
		MASK="\${LAN_CUR#192.168.1.1}"
		uci -q set network.lan.ipaddr="${LAN_IP}\${MASK}"
		uci -q commit network
		;;
esac
exit 0
LANEOF
chmod +x files/etc/uci-defaults/98-lan-ip
echo "✅ uci-defaults LAN IP 脚本已写入 (${LAN_IP})"

# 2. uci-defaults：保留旧配置升级时也强制刷成中国时区
mkdir -p files/etc/uci-defaults
cat > files/etc/uci-defaults/99-timezone-cn <<'EOF'
#!/bin/sh
uci -q batch <<'UCI'
set system.@system[0].zonename='Asia/Shanghai'
set system.@system[0].timezone='CST-8'
commit system
UCI
exit 0
EOF
chmod +x files/etc/uci-defaults/99-timezone-cn
echo "✅ uci-defaults 时区脚本已写入"

# 3. 亚洲时区数据库（LuCI 显示与时区切换需要）
if [ -f .config ]; then
  sed -i '/^CONFIG_PACKAGE_zoneinfo-asia=/d; /^# CONFIG_PACKAGE_zoneinfo-asia is not set/d' .config
  echo "CONFIG_PACKAGE_zoneinfo-asia=y    # 亚洲时区数据库（中国时区需要）" >> .config
  echo "✅ zoneinfo-asia 已加入 .config"

  # libffi：见 diy-part1.sh。python3 的 _ctypes 要 ffi.h / libffi.pc，
  # 打开 target 版让 Build/InstallDev 把头文件装进 staging_dir。
  sed -i '/^CONFIG_PACKAGE_libffi=/d; /^# CONFIG_PACKAGE_libffi is not set/d' .config
  echo "CONFIG_PACKAGE_libffi=y           # python3 _ctypes 需要 ffi.h / libffi.pc" >> .config
  echo "✅ libffi 已加入 .config"
fi

# ---------------------------------------------------------
# 4. 5G WiFi：CN / auto / HE160
# 两层：编译期改 detect 脚本默认值（best effort，路径各版本不同）；
# 运行期用 uci-defaults 首启强制刷（主要手段，保留配置升级也生效）。
# ---------------------------------------------------------

# ---- 4a. 编译期：改 detect 脚本默认值（best effort） ----
DETECT_SCRIPT=""
for cand in \
  "package/kernel/mac80211/files/lib/wifi/mac80211.sh" \
  "package/kernel/mac80211/files/lib/wifi/mac80211.uc" \
  "package/network/services/hostapd/files/lib/wifi/mac80211.sh"; do
  [ -f "$cand" ] && { DETECT_SCRIPT="$cand"; break; }
done

if [ -n "$DETECT_SCRIPT" ]; then
  # 5G（11a / band 5g）的默认信道改成 auto
  sed -i "s/option channel '36'/option channel 'auto'/g" "$DETECT_SCRIPT"
  sed -i "s/option channel='36'/option channel='auto'/g" "$DETECT_SCRIPT"
  echo "✅ detect 脚本默认信道 -> auto ($DETECT_SCRIPT)"
else
  echo "::warning::未找到无线 detect 脚本，跳过编译期默认值修改（由 uci-defaults 兜底）"
fi

# ---- 4b. 运行期：uci-defaults 首启强制刷 ----
mkdir -p files/etc/uci-defaults
cat > files/etc/uci-defaults/96-wifi-5g-cn <<UCEOF
#!/bin/sh
# 5G WiFi 默认值：国家码 CN、信道 auto、频宽 160MHz
# 由 diy-part2.sh 生成（编译期常量注入）

COUNTRY='$WIFI_5G_COUNTRY'
CHANNEL='$WIFI_5G_CHANNEL'
HTMODE='$WIFI_5G_HTMODE'
FALLBACK='$WIFI_5G_FALLBACK'

log() { logger -t wifi-5g "\$@"; }

# uci-defaults 可能在 wifi config 之前执行 —— 没生成就先生成
if [ ! -f /etc/config/wireless ]; then
	command -v wifi >/dev/null 2>&1 && wifi config >/dev/null 2>&1
fi
[ -f /etc/config/wireless ] || { log "未找到 /etc/config/wireless，跳过"; exit 0; }

# 检测该 phy 是否支持 160MHz（兼容 "160 MHz" 与 "80+80 MHz" 两种表述）
support_160() {
	local phy="\$1"
	[ -z "\$phy" ] && return 1
	command -v iw >/dev/null 2>&1 || return 1
	iw phy "\$phy" info 2>/dev/null | grep -qE '160 MHz|80\+80 MHz' || return 1
	return 0
}

changed=0
for dev in \$(uci -q show wireless | sed -n 's/^wireless\.\([A-Za-z0-9_-]*\)=wifi-device\$/\1/p'); do
	band="\$(uci -q get wireless.\$dev.band 2>/dev/null)"
	hwmode="\$(uci -q get wireless.\$dev.hwmode 2>/dev/null)"

	# 只处理 5G：新版用 band='5g'，旧版用 hwmode='11a'
	is5g=0
	[ "\$band" = "5g" ] && is5g=1
	[ -z "\$band" ] && [ "\$hwmode" = "11a" ] && is5g=1
	[ "\$is5g" = "0" ] && continue

	# 频宽：确认不支持 160MHz 才回落
	# 取不到 phy 名时不检测（保持 HTMODE）—— 避免无 phy 选项的 radio 被误判回落
	ht="\$HTMODE"
	phy="\$(uci -q get wireless.\$dev.phy 2>/dev/null)"
	if [ -n "\$phy" ] && ! support_160 "\$phy"; then
		ht="\$FALLBACK"
		log "\$dev：未检测到 160MHz 能力，回落为 \$ht"
	fi

	uci -q set wireless.\$dev.country="\$COUNTRY"
	uci -q set wireless.\$dev.country_ie='1'
	uci -q set wireless.\$dev.channel="\$CHANNEL"
	uci -q set wireless.\$dev.htmode="\$ht"

	log "\$dev：country=\$COUNTRY channel=\$CHANNEL htmode=\$ht"
	changed=1
done

if [ "\$changed" = "1" ]; then
	uci -q commit wireless
	# 重载而非重启：避免首启期间无线中断后不可恢复
	command -v wifi >/dev/null 2>&1 && wifi reload >/dev/null 2>&1 || true
	log "已提交 wireless 配置"
else
	log "未找到 5G radio，未做任何修改"
fi

exit 0
UCEOF
chmod +x files/etc/uci-defaults/96-wifi-5g-cn
echo "✅ uci-defaults 5G WiFi 脚本已写入（country=$WIFI_5G_COUNTRY channel=$WIFI_5G_CHANNEL htmode=$WIFI_5G_HTMODE）"

# ---- 4b2. 运行期：首启设置默认 WiFi 名称（分 2.4G / 5G）与密码 ----
cat > files/etc/uci-defaults/98-wifi-ponwrt <<WIFIEOF
#!/bin/sh
if [ ! -f /etc/config/wireless ]; then
	command -v wifi >/dev/null 2>&1 && wifi config >/dev/null 2>&1
fi
[ -f /etc/config/wireless ] || exit 0

changed=0
for dev in \$(uci -q show wireless | sed -n 's/^wireless\.\([A-Za-z0-9_-]*\)=wifi-device\$/\1/p'); do
	band="\$(uci -q get wireless.\$dev.band 2>/dev/null)"
	hwmode="\$(uci -q get wireless.\$dev.hwmode 2>/dev/null)"
	ssid=""
	if [ "\$band" = "2g" ] || { [ -z "\$band" ] && { [ "\$hwmode" = "11g" ] || [ "\$hwmode" = "11b" ] || [ "\$hwmode" = "11ng" ]; }; }; then
		ssid='${WIFI_2G_SSID}'
	elif [ "\$band" = "5g" ] || { [ -z "\$band" ] && { [ "\$hwmode" = "11a" ] || [ "\$hwmode" = "11na" ] || [ "\$hwmode" = "11ac" ]; }; }; then
		ssid='${WIFI_5G_SSID}'
	fi
	[ -n "\$ssid" ] || continue
	for iface in \$(uci -q show wireless | sed -n 's/^wireless\.\([A-Za-z0-9_-]*\)=wifi-iface\$/\1/p'); do
		idevice="\$(uci -q get wireless.\$iface.device 2>/dev/null)"
		imode="\$(uci -q get wireless.\$iface.mode 2>/dev/null)"
		if [ "\$idevice" = "\$dev" ] && [ "\$imode" = "ap" ]; then
			uci -q set wireless.\$iface.ssid="\$ssid"
			uci -q set wireless.\$iface.encryption='${WIFI_ENCRYPTION}'
			uci -q set wireless.\$iface.key='${WIFI_KEY}'
			uci -q set wireless.\$iface.disabled='0'
			changed=1
		fi
	done
done
if [ "\$changed" = "1" ]; then
	uci -q commit wireless
	command -v wifi >/dev/null 2>&1 && wifi reload >/dev/null 2>&1 || true
fi
exit 0
WIFIEOF
chmod +x files/etc/uci-defaults/98-wifi-ponwrt
echo "✅ uci-defaults WiFi 名称/密码脚本已写入（2.4G=$WIFI_2G_SSID / 5G=$WIFI_5G_SSID / $WIFI_ENCRYPTION）"

# ---- 4b3. 运行期：首启默认主题设为 Vantage ----
cat > files/etc/uci-defaults/98-theme-vantage <<'THEMEEOF'
#!/bin/sh
if [ -d /www/luci-static/vantage ]; then
	uci -q set luci.themes.Vantage='/luci-static/vantage'
	uci -q set luci.main.mediaurlbase='/luci-static/vantage'
	uci -q commit luci
fi
exit 0
THEMEEOF
chmod +x files/etc/uci-defaults/98-theme-vantage
echo "✅ uci-defaults 默认主题脚本已写入（Vantage）"

# ---- 4b4. 运行期：首启将 APK 软件源切换为北京大学国内镜像 ----
cat > files/etc/uci-defaults/98-apk-mirror-pku <<'PKUEOF'
#!/bin/sh
FEED="/etc/apk/repositories.d/distfeeds.list"
TARGET=""
ARCH=""
if [ -r /etc/openwrt_release ]; then
	TARGET="$(sed -n "s/^DISTRIB_TARGET=['\"]\([^'\"]*\)['\"]$/\1/p" /etc/openwrt_release | head -n 1)"
	ARCH="$(sed -n "s/^DISTRIB_ARCH=['\"]\([^'\"]*\)['\"]$/\1/p" /etc/openwrt_release | head -n 1)"
fi
[ -n "$TARGET" ] || TARGET="airoha/an7581"
[ -n "$ARCH" ] || ARCH="aarch64_cortex-a53"
mkdir -p /etc/apk/repositories.d
cat > "$FEED" <<EOF
# 国内加速源（北京大学开源软件镜像站）
https://mirrors.pku.edu.cn/immortalwrt/snapshots/targets/${TARGET}/packages/packages.adb
https://mirrors.pku.edu.cn/immortalwrt/snapshots/packages/${ARCH}/base/packages.adb
https://mirrors.pku.edu.cn/immortalwrt/snapshots/packages/${ARCH}/luci/packages.adb
https://mirrors.pku.edu.cn/immortalwrt/snapshots/packages/${ARCH}/packages/packages.adb
https://mirrors.pku.edu.cn/immortalwrt/snapshots/packages/${ARCH}/routing/packages.adb
https://mirrors.pku.edu.cn/immortalwrt/snapshots/packages/${ARCH}/telephony/packages.adb
EOF
exit 0
PKUEOF
chmod +x files/etc/uci-defaults/98-apk-mirror-pku
echo "✅ uci-defaults APK 软件源脚本已写入（PKU 国内镜像）"

# ---- 4c. 确保 hostapd 支持 160MHz / 11ax ----
# wpad-openssl 是完整版；wpad-basic / hostapd-basic 精简版 160MHz 可能不生效。
if [ -f .config ]; then
  if grep -qE "^CONFIG_PACKAGE_(wpad-basic|hostapd-basic)=y" .config; then
    echo "::warning::检测到精简版 wpad/hostapd-basic，160MHz 可能不支持"
  fi
  # 无线工具：uci-defaults 里的能力检测需要 iw
  if ! grep -q "^CONFIG_PACKAGE_iw=y" .config; then
    sed -i '/^CONFIG_PACKAGE_iw=/d; /^# CONFIG_PACKAGE_iw is not set/d' .config
    echo "CONFIG_PACKAGE_iw=y                       # 无线命令行工具（160MHz 能力检测需要）" >> .config
    echo "✅ iw 已加入 .config"
  fi
fi

# ---------------------------------------------------------
# 5. 概览页「CPU 使用率」行：USR/SYS + 每核明细
# 只把 popen("top -n1") 改指到 files/sbin/cpuusage，前端与 ACL 不动。
# 纯显示层，找不到目标只 warning，不让它把几小时的构建搞挂。
# ---------------------------------------------------------
PATCH_CPUUSAGE="$(dirname "$0")/scripts/patch-luci-cpuusage.sh"
if [ -f "$PATCH_CPUUSAGE" ]; then
  PONWRT_DIR=. bash "$PATCH_CPUUSAGE" || true
else
  echo "::warning::未找到 $PATCH_CPUUSAGE，跳过概览页 CPU 使用率行定制"
fi

[ -z "$FW_BUILD_TIME" ] && FW_BUILD_TIME="$(TZ="${TZ:-Asia/Shanghai}" date '+%Y-%m-%d %H:%M')"

VER_CODE="$(sed -n 's/^CONFIG_VERSION_CODE="\(.*\)"$/\1/p' .config 2>/dev/null || true)"
if [ -n "$VER_CODE" ]; then
  DESC_BODY='%D %V %C'
else
  DESC_BODY='%D %V'
fi
[ -z "$FW_DESC_SUFFIX" ] && FW_DESC_SUFFIX="· ${FW_AUTHOR} · ${FW_BUILD_TIME}"

RELEASE_TPL="package/base-files/files/etc/openwrt_release"
OSREL_TPL="package/base-files/files/usr/lib/os-release"

# 用 perl + 环境变量传文本：作者名带 / | # & 也不会破坏语法（sed 会炸）
FW_DESC_LINE="DISTRIB_DESCRIPTION='${DESC_BODY} ${FW_DESC_SUFFIX}'"
OSREL_LINE="OPENWRT_RELEASE=\"${DESC_BODY} ${FW_DESC_SUFFIX}\""
export FW_DESC_LINE OSREL_LINE

if [ -f "$RELEASE_TPL" ]; then
  # 只替换 DISTRIB_DESCRIPTION 行，不动 DISTRIB_ID / DISTRIB_RELEASE 等其它行
  perl -i -pe 's/^DISTRIB_DESCRIPTION=.*/$ENV{FW_DESC_LINE}/' "$RELEASE_TPL"
  echo "✅ 固件版本模板 -> $FW_DESC_LINE"
else
  echo "::warning::未找到 $RELEASE_TPL，固件版本不会带构建信息"
fi

# os-release 同步（部分工具/LuCI 版本读它；%B 只是 SOURCE_DATE_EPOCH 时间戳，不好看）
if [ -f "$OSREL_TPL" ]; then
  perl -i -pe 's/^OPENWRT_RELEASE=.*/$ENV{OSREL_LINE}/' "$OSREL_TPL"
  echo "✅ os-release 同步 -> $OSREL_LINE"
fi

# 用 -f 不用 -x：git checkout / Windows 打包会丢可执行位。
# || true：本文件是 set -euo pipefail，子脚本返回非 0 会让整轮构建中断，
# 而加密只是可选增强。
[ -f scripts/diy-part2-crypto.sh ] && . ./scripts/diy-part2-crypto.sh || true

# 兜底补齐 AN7583 config-6.18 缺失的新增 WED Kconfig 符号，避免 syncconfig 在非交互环境下报 (NEW) 中断
for KCFG83 in target/linux/airoha/an7583/config-*; do
  [ -f "$KCFG83" ] || continue
  for wed_sym in CONFIG_NET_MEDIATEK_WED_COMMON CONFIG_NET_AIROHA_SOC_WED; do
    if ! grep -qE "(^${wed_sym}=|^# ${wed_sym} is not set)" "$KCFG83"; then
      printf '# %s is not set\n' "$wed_sym" >> "$KCFG83"
      echo "✅ 已向 ${KCFG83} 补齐 # ${wed_sym} is not set"
    fi
  done
done

echo "🎉 diy-part2.sh 执行完毕 (author=$FW_AUTHOR)"
