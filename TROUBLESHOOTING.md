# 问题排查与修改记录(TROUBLESHOOTING)

> 这份文档记录本项目从「能装」到「装完即用」过程中踩过的**每一个坑**、**根因**、**修复方式**。
> 下次重装、出问题、或让 AI 继续改,先看这里,不用重新摸索。
>
> 最后更新:2026-12-03

---

## 快速索引

| # | 问题现象 | 根因 | 修复 |
|---|---|---|---|
| 1 | 节点 SNI 变成 `shared`,客户端连不上 | 证书目录名 `shared` 被当成域名 | 证书目录改用真实域名 |
| 2 | 面板"更新"后节点全失效 | 官方二进制覆盖定制版 | 禁用面板自动更新 |
| 3 | 一键模板域名全填成 panel,直连节点连不上 | 模板不区分走CF/直连 | 模板加 usesCF 自动选域名 |
| 4 | V2RayN 报 `allowInsecure removed` 节点全 -1 | 新版 xray 移除该字段 | 改用 Let's Encrypt 真证书 |
| 5 | 二维码订阅带 `:2096`,V2RayN 扫不了 | 订阅URL用了监听端口而非对外端口 | `XUI_SUB_PUBLIC_URL` 走443 |
| 6 | 面板打不开(ERR_CONNECTION_RESET) | 本地到某 CF 边缘IP被干扰 | 增加 IP 直连备用入口 |
| 7 | 手机没梯子扫码拉不到节点 | 拉订阅需访问CF域名,被干扰 | 客户端二维码支持 IP 直连订阅 |
| 8 | Trojan/TCP 节点超时,抓包见伪造RST | 明文TLS的SNI被GFW识别阻断 | 用 Reality(伪装SNI),或IP直连 |
| 9 | 全新机器一键装完缺骨架跑不起来 | 只放了二进制,缺 xray-core/geoip | 先跑上游 install.sh 建骨架 |

---

## 详细记录

### 【问题1】节点 SNI 变成 `shared`,所有 TLS 节点连不上

**现象**:一键添加节点后,订阅里 `sni=shared`,客户端全部超时。

**根因**:
- 自签证书放在 `/root/cert/shared/` 目录
- 前端 `domainFromCertPath()` 从证书路径 `/root/cert/<目录名>/` 提取域名当 SNI
- 提取出 `shared`(目录名,不是域名)→ 写进 `serverName` → 非法 SNI

**修复**(两处):
1. 服务器:`webDomain` 设为真实域名;证书目录改为 `/root/cert/panel.example.com/`
2. 代码 `InboundFormModal.tsx` 的 `domainFromCertPath`:
   ```ts
   // 只接受含点的真域名,shared 这类占位名返回空
   return name.includes('.') ? name : '';
   ```

**教训**:证书目录名必须用真实域名,不能用 `shared`/`cert` 这类通用名。

---

### 【问题2】面板点"更新"后节点全部失效

**现象**:面板里点更新,更新完定制功能(节点域名分流)全没了,节点连不上。

**根因**:面板更新会下载**官方 x-ui 二进制**,覆盖掉我们编译的定制版(含 `XUI_NODE_DOMAIN` 分流逻辑)。

**修复**:`web/service/panel.go` 里禁用更新接口,前端更新按钮点了提示"定制版已禁用更新"。

**教训**:升级只能重跑一键脚本,不能点面板更新。

---

### 【问题3】一键模板域名全填成 panel,直连节点连不上

**现象**:点"一键添加全部推荐",VMess+WS 和 Reality/Trojan/HY2 都用同一个域名,直连节点 SNI 错。

**根因**:模板用**单一** `presetDomain` 状态,所有模板共用,不区分走 CF 还是直连。

**修复**:
1. `inbound-presets.ts` 每个模板加 `usesCF: boolean`:
   - `vmess-ws-tls` → `true`(走CF)
   - `reality×2 / hysteria2 / trojan-tls` → `false`(直连)
2. 后端新增 `/panel/api/server/getDomainDefaults`,返回:
   ```json
   { "cfDomain":"panel域名", "nodeDomain":"node域名",
     "cfCertFile":"...", "cfKeyFile":"...",
     "nodeCertFile":"...", "nodeKeyFile":"...",
     "publicIp":"...", "subPort":2096, "subPath":"/sub/" }
   ```
   域名来自环境变量 `XUI_CF_DOMAIN` / `XUI_NODE_DOMAIN`(一键脚本写入)
3. 前端 `InboundFormModal.tsx`:
   - `pickPresetDomain(preset)`:走CF→cfDomain,直连→nodeDomain
   - 单模板应用和批量添加都按 `usesCF` 取对应域名+证书

**教训**:多模板共用状态是坑,每个模板必须能独立决定自己的域名/证书。

---

### 【问题4】V2RayN 报 `allowInsecure removed`,节点全 -1

**现象**:V2RayN 日志 `The feature "allowInsecure" has been removed`,节点一直"测试中"。

**根因**:
- 自签证书客户端严格校验不通过,我一度给订阅加 `allowInsecure=1`
- **新版 xray(26.x)移除了 allowInsecure 字段**,遇到直接拒绝加载配置

**修复**(根本方案):**放弃 allowInsecure,改用 Let's Encrypt 真证书**。
1. onekey.sh 给 node 域名申请 LE 证书(HTTP-01 验证,node 是灰云直连,80端口可用):
   ```bash
   ~/.acme.sh/acme.sh --issue -d "$NODE_DOMAIN" --standalone --httpport 80 --server letsencrypt
   ~/.acme.sh/acme.sh --install-cert -d "$NODE_DOMAIN" --ecc \
     --key-file /root/cert/node/privkey.pem \
     --fullchain-file /root/cert/node/fullchain.pem
   ```
2. 直连节点证书指向 `/root/cert/node/`,SNI=node域名
3. 撤掉 `XUI_TLS_INSECURE`,订阅不再带 allowInsecure

**关键细节**:申请时加 `--keylength 2048 --preferred-chain "ISRG Root X1"`,用 **RSA + 传统根链**,兼容所有老客户端(ECDSA 新根部分老客户端不认)。

**教训**:新版 xray 不能用 allowInsecure;自签证书对严格校验的客户端无解,必须真证书。

---

### 【问题5】二维码订阅带 `:2096`,V2RayN 扫不了

**现象**:二维码里的订阅地址是 `https://panel域名:2096/sub/xxx`,V2RayN 扫码导入失败。

**根因**:
- 订阅服务监听 2096
- 后端生成订阅URL时用了监听端口 2096
- 但对外应走 CF 的 443(证书合法),CF 按 `/sub/` 规则回源到 2096

**修复**:加环境变量 `XUI_SUB_PUBLIC_URL=https://panel域名/sub/`,`web/service/setting.go` 的 `getSubSettings` 优先用它作为对外订阅基址(监听仍在 2096)。

**教训**:监听端口 ≠ 对外端口,经 CDN 时对外URL要单独配置。

---

### 【问题6】面板打不开(ERR_CONNECTION_RESET)

**现象**:浏览器访问 `https://panel域名:8443/路径/` 报 `ERR_CONNECTION_RESET`。

**根因**(抓包+对照确认):
- 面板域名解析到 CF 边缘 IP(如 `172.67.181.80`)
- 用户本地网络对该 CF IP 的连接被强制重置
- 同一 IP 也是 WS 节点失败的原因(日志 `172.67.181.80:443 forcibly closed`)

**修复**:
1. `web/middleware/domainValidator.go` 允许 **IP 直连**(Host 是 IP 时放行),增加备用入口:
   ```
   https://你的VPS_IP:8443/路径/   (证书警告点继续)
   ```
2. 根因是本地网络对特定 CF IP 的干扰,换 DNS/换网络/挂梯子可绕过

**教训**:面板一定要留一个不依赖 CF 的 IP 直连入口。

---

### 【问题7】手机没梯子扫码拉不到节点

**现象**:小火箭能扫出订阅,但导入后节点列表是空的。

**根因**:
- 二维码只是本地解码,"扫得出来"≠"拉得到"
- 客户端扫码后要**联网拉订阅内容**,而订阅地址是 CF 域名
- 手机没梯子时连不上 CF → 拉不到节点

**修复**:
1. `ClientQrModal.tsx` 加 **「域名订阅 / IP直连订阅」切换**:
   - 域名订阅:`https://panel域名/sub/ID`(走CF)
   - IP直连订阅:`https://VPS_IP:2096/sub/ID`(不走CF,没梯子可用)
2. `sub/subService.go` 的 `resolveInboundAddress`:当订阅是 IP 访问时,直连节点地址**直接输出 IP**(免 DNS 解析):
   ```go
   hostIsIP := net.ParseIP(s.address) != nil
   // 直连节点:IP 订阅时直接用 IP
   if hostIsIP && s.address != "" { return s.address }
   ```

**效果**:
- IP 订阅 → 节点地址 `203.0.113.10`(免DNS)
- 域名订阅 → 节点地址 `node域名`

**教训**:手机端订阅必须提供不依赖 CF 的 IP 直连选项。

---

### 【问题8】Trojan/TCP 节点超时,抓包见伪造 RST

**现象**:Reality/HY2 能连,Trojan/测试TCP 一直 -1。

**诊断**(服务器 tcpdump 抓包):
```
客户端 SYN → 服务器 SYN-ACK → 客户端 ACK
客户端发 ClientHello
服务器回 ServerHello+证书
客户端发 [R] RST   ← 但之后客户端还在继续发数据!
```
**RST 之后客户端还发数据 = RST 是伪造注入的**,不是客户端发的。

**根因**:本地网络/GFW 对 `node域名` 的**明文 TLS 握手**做了阻断——服务器一返回证书就注入 RST 掐断。
- Reality 能过:SNI 伪装成 `www.amazon.com`/`www.nvidia.com`,不被识别
- HY2 能过:QUIC/UDP,特征不同
- Trojan/TCP 挂:明文 SNI 是真实域名,被精准识别

**结论**:这不是服务器/证书问题(换 RSA 证书也一样),是**协议特征被针对性封锁**。

**应对**:
- 日常用 **Reality(Vision/gRPC)**,抗封锁最强
- 或用 **IP 直连订阅**(节点地址是 IP,无 SNI 特征)
- Trojan/明文TLS 在强干扰环境本就脆弱,属协议特性

**教训**:被 RST 后看"客户端是否还在发数据",能区分"真断开"和"伪造注入"。

---

### 【问题9】全新机器一键装完缺骨架跑不起来

**现象**:脚本只下载了 x-ui 二进制,新机器上服务起不来/功能缺失。

**根因**:二进制只是面板本体,缺 xray-core、geoip/geosite、目录结构、systemd 单元。

**修复**:onekey.sh 先跑**上游 install.sh 建骨架**,再用定制二进制覆盖:
```bash
# 1. 建骨架(有 xray-core/geoip/目录)
if [ ! -x /usr/local/x-ui/x-ui ] || [ ! -f /usr/local/x-ui/bin/xray-linux-amd64 ]; then
  XUI_NONINTERACTIVE=1 bash <(curl -Ls https://raw.githubusercontent.com/mhsanaei/3x-ui/main/install.sh)
fi
# 2. 覆盖定制二进制(含分流逻辑)
install -m 755 "$tmpbin" /usr/local/x-ui/x-ui
```

**教训**:定制版二进制不能单独装,必须先有上游骨架。

---

## 关键架构(重装后对照)

### 域名分工

| 域名 | CF 代理 | 用途 | 证书 |
|---|---|---|---|
| `panel.你的域名` | 🟠 橙云 | 面板(8443)、订阅(2096经CF443) | 自签(CF Full 接受) |
| `node.你的域名` | ⚪ 灰云 | Reality/Trojan/HY2 直连节点 | Let's Encrypt 真证书 |

### 端口分工

| 端口 | 服务 |
|---|---|
| 8443 | 面板 web |
| 2096 | 订阅服务(HTTPS) |
| 2083 | VMess+WS(CF 回源目标) |
| 各节点随机高位 | Reality/Trojan/HY2 |

### 环境变量(onekey.sh 写入 systemd)

```ini
Environment=XUI_CF_DOMAIN=panel.你的域名
Environment=XUI_NODE_DOMAIN=node.你的域名
Environment=XUI_CF_FORWARD_PORT=443
Environment=XUI_SUB_PUBLIC_URL=https://panel.你的域名/sub/
# 注意:不要设 XUI_TLS_INSECURE(用真证书后不需要)
```

### 代码改动清单(相对上游)

| 文件 | 改动 |
|---|---|
| `sub/subService.go` | 节点地址按传输类型分流(CF/直连);IP订阅时直连输出IP;SUB_PUBLIC_URL |
| `web/service/setting.go` | 订阅对外URL用 XUI_SUB_PUBLIC_URL;证书/域名读取 |
| `web/service/panel.go` | 禁用面板自动更新 |
| `web/middleware/domainValidator.go` | 允许 IP 直连访问面板 |
| `web/controller/server.go` | 新增 getDomainDefaults(返回 cf/node 域名+证书+IP+订阅端口) |
| `frontend/src/lib/xray/inbound-presets.ts` | 模板加 usesCF 标记 |
| `frontend/src/pages/inbounds/InboundFormModal.tsx` | 按 usesCF 自动选域名+证书;域名不从占位目录提取 |
| `frontend/src/pages/clients/ClientQrModal.tsx` | 二维码弹窗加 域名/IP 订阅切换 |
| `onekey.sh` | 先建骨架再覆盖;node 申请LE真证书;证书目录用域名命名;写全环境变量 |

---

## 下次重装步骤

```bash
# 一条命令,换域名即可
PANEL_DOMAIN=panel.你的域名 NODE_DOMAIN=node.你的域名 \
  bash <(curl -fsSL https://raw.githubusercontent.com/zihaozi000-maker/3x-ui-xiugai/main/onekey.sh)
```

装完:
1. CF 里 panel 橙云、node 灰云、SSL=Full、加 `/sub/` 回源到 2096
2. 登录面板 → 一键添加全部推荐(域名证书自动配好)
3. 手机扫码:没梯子用「IP直连订阅」二维码

---

## 出问题时怎么让 AI 快速定位

把这几个信息发给 AI:
1. **现象**(哪个节点/面板/订阅)
2. **客户端日志**(V2RayN 日志区、小火箭报错)
3. 需要时抓包:服务器上 `tcpdump -i any -n "tcp and port <端口>" -w /tmp/x.pcap`,看客户端是否 RST、RST后是否还发数据

AI 对照本文档的问题1~9 基本能秒定位。
