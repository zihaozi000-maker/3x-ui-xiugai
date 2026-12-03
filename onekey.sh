#!/usr/bin/env bash
# ============================================================
# 3x-ui 涓€閿畨瑁?闈㈡澘璧?CF(PANEL_DOMAIN),鑺傜偣鐢ㄧ嫭绔嬪煙鍚?NODE_DOMAIN)
#
# 璁捐鍘熷垯:鏈剼鏈笉鍚换浣曠湡瀹炲煙鍚嶃€傚煙鍚嶅湪杩愯鏃堕€氳繃鐜鍙橀噺浼犲叆,
#          鍥犳鍙畨鍏ㄥ叕寮€鍦?GitHub,涓嶆毚闇蹭娇鐢ㄨ€呰嚜宸辩殑缃戝潃銆?
#
# 鐢ㄦ硶:
#   PANEL_DOMAIN=闈㈡澘鍩熷悕 NODE_DOMAIN=鑺傜偣鍩熷悕 bash onekey.sh
#
# 绀轰緥(鍩熷悕鍙湪鍛戒护琛屽嚭鐜?涓嶈繘浠撳簱):
#   PANEL_DOMAIN=p.example.com NODE_DOMAIN=n.example.com bash onekey.sh
#
# 鍙€夌幆澧冨彉閲?
#   PANEL_PORT      闈㈡澘绔彛,榛樿 8443
#   PANEL_PATH      闈㈡澘璺緞,榛樿闅忔満
#   SSH_PORT        SSH 绔彛,榛樿 22
#   XUI_BIN_URL     缂栬瘧濂界殑 x-ui 浜岃繘鍒朵笅杞藉湴鍧€(鏀圭増,鏀寔 XUI_NODE_DOMAIN)
#                  涓嶅～鍒欎娇鐢ㄥ畼鏂瑰畨瑁呰剼鏈?
# ============================================================
set -euo pipefail

# ---------- 蹇呭～鏍￠獙 ----------
if [ -z "${PANEL_DOMAIN:-}" ]; then
  echo "閿欒: 蹇呴』璁剧疆 PANEL_DOMAIN(闈㈡澘鍩熷悕)" >&2
  echo "鐢ㄦ硶: PANEL_DOMAIN=p.example.com NODE_DOMAIN=n.example.com bash onekey.sh" >&2
  exit 1
fi
NODE_DOMAIN="${NODE_DOMAIN:-$PANEL_DOMAIN}"
PANEL_PORT="${PANEL_PORT:-8443}"
SSH_PORT="${SSH_PORT:-22}"

red(){ echo -e "\033[31m$*\033[0m"; }
green(){ echo -e "\033[32m$*\033[0m"; }
yellow(){ echo -e "\033[33m$*\033[0m"; }

[ "$(id -u)" = "0" ] || { red "璇风敤 root 杩愯"; exit 1; }

echo "======================================================"
green " 3x-ui 涓€閿畨瑁?
echo "   闈㈡澘鍩熷悕(璧癈F): $PANEL_DOMAIN"
echo "   鑺傜偣鍩熷悕(鐩磋繛): $NODE_DOMAIN"
echo "   闈㈡澘绔彛:       $PANEL_PORT"
echo "======================================================"

# ---------- 1. 绯荤粺渚濊禆 ----------
echo "[1/6] 瀹夎绯荤粺渚濊禆..."
if command -v apt-get >/dev/null 2>&1; then
  apt-get update -y >/dev/null 2>&1 || true
  apt-get install -y curl socat ca-certificates openssl unzip tar >/dev/null 2>&1 || true
elif command -v yum >/dev/null 2>&1; then
  yum install -y curl socat ca-certificates openssl unzip tar >/dev/null 2>&1 || true
fi

# ---------- 2. 瀹夎 3x-ui ----------
echo "[2/6] 瀹夎 3x-ui..."
if [ -n "${XUI_BIN_URL:-}" ]; then
  # 浣跨敤缂栬瘧濂界殑鏀圭増浜岃繘鍒?鏀寔 XUI_NODE_DOMAIN)
  yellow "  -> 浣跨敤鑷畾涔変簩杩涘埗: $XUI_BIN_URL"
  tmpbin=$(mktemp)
  curl -fsSL --max-time 120 "$XUI_BIN_URL" -o "$tmpbin" || { red "涓嬭浇浜岃繘鍒跺け璐?; exit 1; }
  install -m 755 "$tmpbin" /usr/local/x-ui/x-ui 2>/dev/null || {
    mkdir -p /usr/local/x-ui
    install -m 755 "$tmpbin" /usr/local/x-ui/x-ui
  }
  rm -f "$tmpbin"
else
  # 鍥為€€:瀹樻柟/榄旀敼瀹夎鑴氭湰
  yellow "  -> 鏈彁渚?XUI_BIN_URL,浣跨敤鏍囧噯瀹夎鑴氭湰"
  bash <(curl -Ls https://raw.githubusercontent.com/mhsanaei/3x-ui/main/install.sh) || {
    red "鏍囧噯瀹夎澶辫触"; exit 1;
  }
fi

# 纭繚 systemd 鏈嶅姟瀛樺湪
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

# ---------- 3. 鐢熸垚鑷璇佷功(panel + node 閫氱敤,涓€寮犳悶瀹? ----------
echo "[3/6] 鐢熸垚鑷璇佷功..."
# 涓€寮犺瘉涔?SAN 鍚屾椂瑕嗙洊 panel 涓?node 鍩熷悕:
#   - panel 姗欎簯璧癈F,CF=Full 妯″紡鐩存帴鎺ュ彈鑷
#   - node 鐩磋繛TLS,瀹㈡埛绔嬀銆岃烦杩囪瘉涔﹂獙璇併€嶅嵆鍙?
#   - 鑻?NODE_DOMAIN == PANEL_DOMAIN 鍙涓€涓?
CERT_DIR="/root/cert/shared"
mkdir -p "$CERT_DIR"
SAN="DNS:${PANEL_DOMAIN}"
if [ "$NODE_DOMAIN" != "$PANEL_DOMAIN" ]; then
  SAN="${SAN},DNS:${NODE_DOMAIN}"
fi
if [ ! -f "$CERT_DIR/privkey.pem" ] || [ ! -f "$CERT_DIR/fullchain.pem" ]; then
  yellow "  -> 鐢熸垚 10 骞磋嚜绛捐瘉涔?SAN=${SAN}"
  openssl req -x509 -nodes -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 \
    -keyout "$CERT_DIR/privkey.pem" \
    -out "$CERT_DIR/fullchain.pem" \
    -days 3650 -subj "/CN=${PANEL_DOMAIN}" \
    -addext "subjectAltName=${SAN}" >/dev/null 2>&1
fi
USE_SSL=1

# ---------- 4. 閰嶇疆闈㈡澘 ----------
echo "[4/6] 閰嶇疆闈㈡澘..."
BASE_PATH="${PANEL_PATH:-/$(tr -dc 'a-z0-9' </dev/urandom | head -c 8)/}"
/usr/local/x-ui/x-ui setting -port "$PANEL_PORT" -webBasePath "$BASE_PATH" >/dev/null 2>&1 || true

if [ "$USE_SSL" = "1" ]; then
  /usr/local/x-ui/x-ui cert -webCert "$CERT_DIR/fullchain.pem" -webCertKey "$CERT_DIR/privkey.pem" >/dev/null 2>&1 || true
fi

# ---------- 5. 璁㈤槄涓庤妭鐐瑰煙鍚?----------
echo "[5/6] 閰嶇疆璁㈤槄涓庤妭鐐瑰煙鍚?.."
# 5.1 璁㈤槄 subDomain = 闈㈡澘鍩熷悕(璁㈤槄浠?CF 鎷夊彇)
start_xui() { systemctl daemon-reload; systemctl enable x-ui >/dev/null 2>&1 || true; systemctl restart x-ui; sleep 3; }
start_xui

python3 - <<PYEOF
import sqlite3, os, sys, secrets, string
db = "/etc/x-ui/x-ui.db"
try:
    c = sqlite3.connect(db)
    # 璁㈤槄鍩熷悕
    c.execute("update settings set value=? where key='subDomain'", ("${PANEL_DOMAIN}",))
    if c.total_changes == 0:
        c.execute("insert into settings (key,value) values ('subDomain',?)", ("${PANEL_DOMAIN}",))
    # 鑺傜偣鍚嶅幓鎺?email 鍚庣紑(榛樿 -ieo 浼氭妸 email 鎷艰繘鑺傜偣鍚?浜х敓 -9oxlztc6 杩欑被鍚庣紑)
    # 鏀逛负 -i:鍙繚鐣欏叆绔欏娉?涓嶅啀鎷?email(e)
    c.execute("update settings set value=? where key='remarkModel'", ("-i",))
    if c.total_changes == 0:
        c.execute("insert into settings (key,value) values ('remarkModel',?)", ("-i",))

    # ---- 缁熶竴璁㈤槄ID(commonSubId)----
    # 鎵€鏈夎妭鐐?鍚腑杞?涓€閿坊鍔?鐨?sub_id 缁熶竴鎸囧悜瀹?
    # 杩欐牱鍗曚釜璁㈤槄 URL 灏辫兘鎶婂叏閮ㄨ妭鐐逛竴璧疯仛鍚堝嚭鏉ャ€?
    row = c.execute("select value from settings where key='commonSubId'").fetchone()
    common = (row[0].strip() if row and row[0] else "")
    if not common:
        common = ''.join(secrets.choice(string.ascii_letters + string.digits) for _ in range(16))
    c.execute("update settings set value=? where key='commonSubId'", (common,))
    if c.total_changes == 0:
        c.execute("insert into settings (key,value) values ('commonSubId',?)", (common,))

    # 鍥炲～:鎶婄幇鏈夋墍鏈夊鎴风(闈炵┖ sub_id 鎴栫┖)缁熶竴鎴?commonSubId
    try:
        n = c.execute("update clients set sub_id=?", (common,)).rowcount
    except Exception:
        n = 0
    c.commit()
    print("subDomain -> ${PANEL_DOMAIN}")
    print("remarkModel -> -i (鑺傜偣鍚嶄笉鍐嶅甫 email 鍚庣紑)")
    print("commonSubId -> " + common + " (鍥炲～ " + str(n) + " 涓鎴风)")
    print("缁熶竴璁㈤槄鍦板潃: https://${PANEL_DOMAIN}/sub/" + common)
except Exception as e:
    print("璁剧疆澶辫触:", e, file=sys.stderr)
PYEOF

# 5.2 鑺傜偣鍦板潃鍒嗘祦:
#   XUI_CF_DOMAIN   -> ws/grpc/xhttp 绛夊彲璧?CF 鐨勮妭鐐圭敤(panel 鍩熷悕,姗欎簯)
#   XUI_NODE_DOMAIN -> reality/tcp/hysteria2 绛夌洿杩炶妭鐐圭敤(node 鍩熷悕,鐏颁簯)
mkdir -p /etc/systemd/system/x-ui.service.d
cat > /etc/systemd/system/x-ui.service.d/override.conf <<OVR
[Service]
Environment=XUI_CF_DOMAIN=${PANEL_DOMAIN}
Environment=XUI_NODE_DOMAIN=${NODE_DOMAIN}
OVR
systemctl daemon-reload
systemctl restart x-ui
sleep 2

# ---------- 6. 瀹屾垚 ----------
IP=$(curl -s4 --max-time 5 https://api.ipify.org 2>/dev/null || echo "鏈嶅姟鍣↖P")
echo
green "==================== 瀹夎瀹屾垚 ===================="
echo " 闈㈡澘鍦板潃:  https://${PANEL_DOMAIN}${BASE_PATH}"
echo " 璁㈤槄鍦板潃:  https://${PANEL_DOMAIN}/sub/<浣犵殑璁㈤槄ID>"
echo " 鑺傜偣鍩熷悕:  ${NODE_DOMAIN}"
echo " 鏈嶅姟鍣↖P:  ${IP}"
echo
yellow " 鐧诲綍淇℃伅(棣栨):"
/usr/local/x-ui/x-ui setting -show 2>/dev/null | grep -iE 'username|password|port|basepath' || true
echo
yellow " 涓嬩竴姝?"
echo "   1) CF 閲?${PANEL_DOMAIN} 璁炬浜?浠ｇ悊)銆丼SL 妯″紡璁句负 Full(瀹屽叏);${NODE_DOMAIN} 璁剧伆浜?浠匘NS)"
echo "   2) 鐧诲綍闈㈡澘鏂板缓鍏ョ珯,璁㈤槄閲岃妭鐐瑰湴鍧€鑷姩杈撳嚭 ${NODE_DOMAIN}"
echo "   3) 璇佷功(闈㈡澘/鍏ョ珯閫氱敤,鑷): ${CERT_DIR}/fullchain.pem + privkey.pem"
echo "      鐩磋繛TLS鑺傜偣鍦ㄥ鎴风鍕俱€岃烦杩囪瘉涔﹂獙璇?allowInsecure銆?璧癈F鐨勮妭鐐规棤闇€璁剧疆"
echo "=================================================="
