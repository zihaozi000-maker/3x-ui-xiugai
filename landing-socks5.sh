#!/usr/bin/env bash
# ============================================================
# 子 VPS 一键「落地 SOCKS5」——不装面板、不记面板账号密码、不用配节点
#
# 用途:
#   在子 VPS 上跑一个纯 socks5 转发服务,主 VPS 的「新建中转」落地出口
#   直接填 socks5://用户:密码@子VPS_IP:端口 即可,子机拉起来就能用。
#
# 用法(三选一,账号密码不填则用默认值):
#   bash landing-socks5.sh
#   RELAY_USER=relay RELAY_PASS='你的密码' bash landing-socks5.sh
#   RELAY_USER=relay RELAY_PASS='你的密码' SOCKS_PORT=1080 bash landing-socks5.sh
#
# 默认:
#   用户 = relay
#   密码 = relaypass123   (建议用环境变量覆盖,别用默认)
#   端口 = 1080
#
# 装完会打印:主 VPS 中转落地应填的完整地址。
# ============================================================
set -euo pipefail

RELAY_USER="${RELAY_USER:-relay}"
RELAY_PASS="${RELAY_PASS:-relaypass123}"
SOCKS_PORT="${SOCKS_PORT:-1080}"

green(){ echo -e "\033[32m$*\033[0m"; }
yellow(){ echo -e "\033[33m$*\033[0m"; }
red(){ echo -e "\033[31m$*\033[0m"; }

if [ "$(id -u)" != "0" ]; then red "请用 root 运行"; exit 1; fi

command -v unzip >/dev/null 2>&1 || { apt-get update -y >/dev/null 2>&1; apt-get install -y unzip >/dev/null 2>&1; }

# ---------- 下载 xray-core(纯 socks5 落地,不需要 geoip) ----------
XRAY_BIN=/usr/local/bin/xray-landing
if [ ! -x "$XRAY_BIN" ]; then
  yellow "下载 xray-core ..."
  TMP=$(mktemp -d)
  OK=0
  for URL in \
    "https://github.com/XTLS/Xray-core/releases/latest/download/Xray-linux-64.zip" \
    "https://github.com/XTLS/Xray-core/releases/download/v25.3.6/Xray-linux-64.zip"; do
    if curl -fsSL --max-time 180 "$URL" -o "$TMP/x.zip" 2>/dev/null; then
      unzip -oq "$TMP/x.zip" -d "$TMP/x" 2>/dev/null && { OK=1; break; }
    fi
  done
  [ "$OK" = 1 ] || { red "xray-core 下载失败,检查网络"; exit 1; }
  install -m 755 "$TMP/x/xray" "$XRAY_BIN"
  rm -rf "$TMP"
fi

# ---------- 写配置 ----------
mkdir -p /etc/landing-socks5
cat > /etc/landing-socks5/config.json <<EOF
{
  "log": { "loglevel": "warning" },
  "inbounds": [{
    "port": ${SOCKS_PORT},
    "listen": "0.0.0.0",
    "protocol": "socks",
    "tag": "landing-socks5",
    "settings": {
      "auth": "password",
      "accounts": [ { "user": "${RELAY_USER}", "pass": "${RELAY_PASS}" } ],
      "udp": true
    },
    "sniffing": { "enabled": false }
  }],
  "outbounds": [ { "protocol": "freedom", "tag": "direct" } ]
}
EOF

# ---------- systemd ----------
cat > /etc/systemd/system/landing-socks5.service <<EOF
[Unit]
Description=Landing SOCKS5 (no panel)
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
ExecStart=${XRAY_BIN} -config /etc/landing-socks5/config.json
Restart=always
RestartSec=3
LimitNOFILE=65535

[Install]
WantedBy=multi-user.target
EOF

systemctl daemon-reload
systemctl enable landing-socks5 >/dev/null 2>&1
systemctl restart landing-socks5
sleep 2

if ! systemctl is-active --quiet landing-socks5; then
  red "服务启动失败,日志:"; journalctl -u landing-socks5 -n 20 --no-pager; exit 1
fi

# ---------- 取公网 IP ----------
IP=$(curl -s --max-time 8 https://api4.ipify.org 2>/dev/null \
  || curl -s --max-time 8 https://ipv4.icanhazip.com 2>/dev/null \
  || echo "你的子VPS_IP")

echo
green "==================== 落地 SOCKS5 已就绪 ===================="
echo " 服务:   landing-socks5 (active)"
echo " 端口:   ${SOCKS_PORT}"
echo " 用户:   ${RELAY_USER}"
echo " 密码:   ${RELAY_PASS}"
echo
green " 主 VPS「新建中转」→ 落地出口 填这个地址:"
echo "   socks5://${RELAY_USER}:${RELAY_PASS}@${IP}:${SOCKS_PORT}"
echo
echo " 管理命令:"
echo "    systemctl status landing-socks5"
echo "    systemctl restart landing-socks5"
echo "    cat /etc/landing-socks5/config.json   (改账号密码/端口后 restart)"
echo "=========================================================="
