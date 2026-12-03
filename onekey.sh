#!/usr/bin/env bash
# ============================================================
# 3x-ui 一键安装:面板走 CF(PANEL_DOMAIN),节点用独立域名(NODE_DOMAIN)
#
# 设计原则:本脚本不含任何真实域名。域名在运行时通过环境变量传入,
#          因此可安全公开在 GitHub,不暴露使用者自己的网址。
#
# 用法:
#   PANEL_DOMAIN=面板域名 NODE_DOMAIN=节点域名 bash onekey.sh
#
# 示例(域名只在命令行出现,不进仓库):
#   PANEL_DOMAIN=p.example.com NODE_DOMAIN=n.example.com bash onekey.sh
#
# 可选环境变量:
#   PANEL_PORT      面板端口,默认 8443
#   PANEL_PATH      面板路径,默认随机
#   SSH_PORT        SSH 端口,默认 22
#   XUI_BIN_URL     编译好的 x-ui 二进制下载地址(改版,支持节点地址分流)
#                  默认指向本仓库 build-amd64 工作流产出的定制版;
#                  切勿用官方版覆盖,否则分流逻辑丢失、节点连不上。
#   CF_FORWARD_PORT 走 CF 的节点在订阅里显示的客户端端口,默认 443
# ============================================================
set -euo pipefail

# 定制版二进制地址(含分流逻辑)。默认本仓库 build-latest。
XUI_BIN_URL="${XUI_BIN_URL:-https://github.com/zihaozi000-maker/3x-ui-xiugai/releases/download/build-latest/x-ui-amd64}"

# ---------- 必填校验 ----------
if [ -z "${PANEL_DOMAIN:-}" ]; then
  echo "错误: 必须设置 PANEL_DOMAIN(面板域名)" >&2
  echo "用法: PANEL_DOMAIN=p.example.com NODE_DOMAIN=n.example.com bash onekey.sh" >&2
  exit 1
fi
NODE_DOMAIN="${NODE_DOMAIN:-$PANEL_DOMAIN}"
PANEL_PORT="${PANEL_PORT:-8443}"
SSH_PORT="${SSH_PORT:-22}"

red(){ echo -e "\033[31m$*\033[0m"; }
green(){ echo -e "\033[32m$*\033[0m"; }
yellow(){ echo -e "\033[33m$*\033[0m"; }

[ "$(id -u)" = "0" ] || { red "请用 root 运行"; exit 1; }

echo "======================================================"
green " 3x-ui 一键安装"
echo "   面板域名(走CF): $PANEL_DOMAIN"
echo "   节点域名(直连): $NODE_DOMAIN"
echo "   面板端口:       $PANEL_PORT"
echo "======================================================"

# ---------- 1. 系统依赖 ----------
echo "[1/6] 安装系统依赖..."
if command -v apt-get >/dev/null 2>&1; then
  apt-get update -y >/dev/null 2>&1 || true
  apt-get install -y curl socat ca-certificates openssl unzip tar >/dev/null 2>&1 || true
elif command -v yum >/dev/null 2>&1; then
  yum install -y curl socat ca-certificates openssl unzip tar >/dev/null 2>&1 || true
fi

# ---------- 2. 安装 3x-ui ----------
echo "[2/6] 安装 3x-ui..."
# 先用上游 install.sh 装好完整骨架(xray-core、geoip/geosite、目录、数据库、
# systemd 单元)。无交互模式,不会卡在提示。之后再用定制二进制覆盖面板本体。
if [ ! -x /usr/local/x-ui/x-ui ] || [ ! -f /usr/local/x-ui/bin/xray-linux-amd64 ]; then
  yellow "  -> 安装上游骨架(xray-core + geoip + 目录)..."
  export XUI_NONINTERACTIVE=1
  bash <(curl -Ls https://raw.githubusercontent.com/mhsanaei/3x-ui/main/install.sh) || {
    red "上游骨架安装失败"; exit 1;
  }
fi

# 用定制版二进制覆盖面板本体(含节点地址分流逻辑)
yellow "  -> 覆盖为定制二进制: $XUI_BIN_URL"
tmpbin=$(mktemp)
curl -fsSL --max-time 180 "$XUI_BIN_URL" -o "$tmpbin" || { red "下载定制二进制失败"; exit 1; }
mkdir -p /usr/local/x-ui
systemctl stop x-ui 2>/dev/null || true
install -m 755 "$tmpbin" /usr/local/x-ui/x-ui
rm -f "$tmpbin"
green "  -> 定制二进制已就位"

# 确保 systemd 服务存在
if [ ! -f /etc/systemd/system/x-ui.service ]; then
  cat > /etc/systemd/system/x-ui.service <<'UNIT'
[Unit]
Description=x-ui service
After=network.target

[Service]
Type=simple
WorkingDirectory=/usr/local/x-ui/
ExecStart=/usr/local/x-ui/x-ui
Restart=on-failure
RestartSec=5s

[Install]
WantedBy=multi-user.target
UNIT
fi

# ---------- 3. 准备证书 ----------
echo "[3/6] 准备证书..."
# 证书目录用域名命名(不要用 shared 这类占位名):
# 面板一键添加的 preset 会从证书路径 /root/cert/<domain>/ 提取 SNI。
PANEL_CERT_DIR="/root/cert/${PANEL_DOMAIN}"
mkdir -p "$PANEL_CERT_DIR"

# panel 域名:橙云走 CF,80/443 被 CF 占用,只能自签(CF=Full 接受自签)。
SAN="DNS:${PANEL_DOMAIN}"
if [ "$NODE_DOMAIN" != "$PANEL_DOMAIN" ]; then
  SAN="${SAN},DNS:${NODE_DOMAIN}"
fi
if [ ! -f "$PANEL_CERT_DIR/privkey.pem" ] || [ ! -f "$PANEL_CERT_DIR/fullchain.pem" ]; then
  yellow "  -> 生成面板自签证书 SAN=${SAN}"
  openssl req -x509 -nodes -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 \
    -keyout "$PANEL_CERT_DIR/privkey.pem" \
    -out "$PANEL_CERT_DIR/fullchain.pem" \
    -days 3650 -subj "/CN=${PANEL_DOMAIN}" \
    -addext "subjectAltName=${SAN}" >/dev/null 2>&1
fi

# node 域名:灰云直连,尽量申请 Let's Encrypt 真证书,客户端(v2rayN/小火箭)
# 才能严格校验证书通过、不用 allowInsecure(新版 xray 已移除该字段)。
# HTTP-01 验证需 80 端口空闲且 node 域名解析到本机;失败则回退自签。
NODE_CERT_DIR="/root/cert/node"
mkdir -p "$NODE_CERT_DIR"
NODE_CERT_OK=0
if command -v curl >/dev/null 2>&1; then
  # 确认 node 域名解析到本机公网 IP,才尝试 HTTP-01(否则必然失败)
  MYIP=$(curl -s4 --max-time 5 https://api.ipify.org 2>/dev/null || true)
  NODEIP=$(getent hosts "$NODE_DOMAIN" 2>/dev/null | awk '{print $1}' | head -1)
  if [ -n "$MYIP" ] && [ "$MYIP" = "$NODEIP" ]; then
    if [ ! -f ~/.acme.sh/acme.sh ]; then
      curl -s https://get.acme.sh | sh -s email=admin@"${PANEL_DOMAIN}" >/dev/null 2>&1 || true
    fi
    if [ -f ~/.acme.sh/acme.sh ]; then
      yellow "  -> 为 ${NODE_DOMAIN} 申请 Let's Encrypt 证书(HTTP-01)..."
      if ~/.acme.sh/acme.sh --issue -d "$NODE_DOMAIN" --standalone --httpport 80 --server letsencrypt >/dev/null 2>&1; then
        ~/.acme.sh/acme.sh --install-cert -d "$NODE_DOMAIN" --ecc \
          --key-file "$NODE_CERT_DIR/privkey.pem" \
          --fullchain-file "$NODE_CERT_DIR/fullchain.pem" >/dev/null 2>&1 && NODE_CERT_OK=1
      fi
    fi
  fi
fi
if [ "$NODE_CERT_OK" != "1" ]; then
  yellow "  -> LE 未成功(域名未直连本机/80占用),回退自签给 node"
  cp -f "$PANEL_CERT_DIR/fullchain.pem" "$NODE_CERT_DIR/fullchain.pem" 2>/dev/null || true
  cp -f "$PANEL_CERT_DIR/privkey.pem" "$NODE_CERT_DIR/privkey.pem" 2>/dev/null || true
fi
USE_SSL=1

# ---------- 4. 配置面板 ----------
echo "[4/6] 配置面板..."
BASE_PATH="${PANEL_PATH:-/$(tr -dc 'a-z0-9' </dev/urandom | head -c 8)/}"
/usr/local/x-ui/x-ui setting -port "$PANEL_PORT" -webBasePath "$BASE_PATH" >/dev/null 2>&1 || true

if [ "$USE_SSL" = "1" ]; then
  /usr/local/x-ui/x-ui cert -webCert "$PANEL_CERT_DIR/fullchain.pem" -webCertKey "$PANEL_CERT_DIR/privkey.pem" >/dev/null 2>&1 || true
fi

# ---------- 5. 订阅与节点域名 ----------
echo "[5/6] 配置订阅与节点域名..."
# 5.1 订阅 subDomain = 面板域名(订阅从 CF 拉取)
start_xui() { systemctl daemon-reload; systemctl enable x-ui >/dev/null 2>&1 || true; systemctl restart x-ui; sleep 3; }
start_xui

python3 - <<PYEOF
import sqlite3, os, sys, secrets, string
db = "/etc/x-ui/x-ui.db"
try:
    c = sqlite3.connect(db)
    def setkv(k, v):
        c.execute("INSERT OR REPLACE INTO settings (key,value) VALUES (?,?)", (k, v))

    # 订阅域名 + 面板域名(webDomain 供一键添加 preset 生成正确 SNI,避免 shared 占位名)
    setkv("subDomain", "${PANEL_DOMAIN}")
    setkv("webDomain", "${PANEL_DOMAIN}")
    # 节点名去掉 email 后缀(默认 -ieo 会把 email 拼进节点名,产生 -9oxlztc6 这类后缀)
    # 改为 -i:只保留入站备注,不再拼 email(e)
    setkv("remarkModel", "-i")

    # ---- 统一订阅ID(commonSubId)----
    # 所有节点(含中转/一键添加)的 sub_id 统一指向它,
    # 这样单个订阅 URL 就能把全部节点一起聚合出来。
    row = c.execute("select value from settings where key='commonSubId'").fetchone()
    common = (row[0].strip() if row and row[0] else "")
    if not common:
        common = ''.join(secrets.choice(string.ascii_letters + string.digits) for _ in range(16))
    setkv("commonSubId", common)

    # 回填:把现有所有客户端(非空 sub_id 或空)统一成 commonSubId
    try:
        n = c.execute("update clients set sub_id=?", (common,)).rowcount
    except Exception:
        n = 0
    c.commit()
    print("subDomain -> ${PANEL_DOMAIN}")
    print("remarkModel -> -i (节点名不再带 email 后缀)")
    print("commonSubId -> " + common + " (回填 " + str(n) + " 个客户端)")
    print("统一订阅地址: https://${PANEL_DOMAIN}/sub/" + common)
except Exception as e:
    print("设置失败:", e, file=sys.stderr)
PYEOF

# 5.2 节点地址分流:
#   XUI_CF_DOMAIN       -> ws/grpc/xhttp 等可走 CF 的节点用(panel 域名,橙云)
#   XUI_NODE_DOMAIN     -> reality/tcp/hysteria2 等直连节点用(node 域名,灰云)
#   XUI_CF_FORWARD_PORT -> 走CF的节点在订阅里显示的客户端端口(默认443;CF按路径回源到真实端口)
mkdir -p /etc/systemd/system/x-ui.service.d
cat > /etc/systemd/system/x-ui.service.d/override.conf <<OVR
[Service]
Environment=XUI_CF_DOMAIN=${PANEL_DOMAIN}
Environment=XUI_NODE_DOMAIN=${NODE_DOMAIN}
Environment=XUI_CF_FORWARD_PORT=${CF_FORWARD_PORT:-443}
Environment=XUI_SUB_PUBLIC_URL=https://${PANEL_DOMAIN}/sub/
OVR
systemctl daemon-reload
systemctl restart x-ui
sleep 2

# ---------- 6. 完成 ----------
IP=$(curl -s4 --max-time 5 https://api.ipify.org 2>/dev/null || echo "服务器IP")
echo
green "==================== 安装完成 ===================="
echo " 面板地址:  https://${PANEL_DOMAIN}${BASE_PATH}"
echo " 服务器IP:  ${IP}"
echo " 节点域名:  ${NODE_DOMAIN}"
echo
green " 订阅地址(二选一):"
echo "   ① 域名订阅(需能访问CF时用): https://${PANEL_DOMAIN}/sub/<订阅ID>"
echo "   ② IP直连订阅(不挂梯子/CF被干扰时用): https://${IP}:${SUB_PORT:-2096}/sub/<订阅ID>"
echo "      注:②是自签证书,客户端提示不安全时选「信任/继续」即可"
echo
yellow " 登录信息(首次):"
/usr/local/x-ui/x-ui setting -show 2>/dev/null | grep -iE 'username|password|port|basepath' || true
echo
yellow " 下一步:"
echo "   1) CF 里 ${PANEL_DOMAIN} 设橙云(代理)、SSL 模式设为 Full(完全);${NODE_DOMAIN} 设灰云(仅DNS)"
echo "   2) 登录面板新建入站,订阅里节点地址自动输出 ${NODE_DOMAIN}"
echo "   3) 证书: 面板用 panel 证书,直连节点用 /root/cert/node (LE真证书,自动续期)"
echo "=================================================="
