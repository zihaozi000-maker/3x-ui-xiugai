# 3x-ui 一键部署(面板走 Cloudflare + 节点独立域名)

> 这份说明面向**完全新手**。照着一步步做,不需要懂命令行。
> 全程只需两条命令,装完面板和节点全部自动配好,打开就能用。
>
> 📌 **遇到问题或要重装?先看 [问题排查与修改记录 TROUBLESHOOTING.md](./TROUBLESHOOTING.md)**

---

## 一、这套东西是什么

在**一台 VPS**(海外服务器)上装一个代理面板,装好后:

- 手机/电脑连上代理,就能访问外网
- **面板**(管理后台)通过你的域名访问,Cloudflare 加速 + 隐藏真实 IP
- **节点**(实际翻墙用的连接)用另一个域名直连

脚本会自动帮你完成:
1. 装好面板程序(x-ui)
2. 申请 HTTPS 证书(自动,免费 Let's Encrypt)
3. 配好两个域名各走各的线路
4. 设好订阅链接

---

## 二、动手前你要准备 3 样东西

| 准备项 | 说明 | 举例 |
|---|---|---|
| **① 一台 VPS** | 海外的服务器(美国/日本/新加坡等),装 Debian 12 或 Ubuntu 22.04 | IP `1.2.3.4` |
| **② 一个域名** | 在 Cloudflare 托管(免费注册/转移),用来做**面板** | `panel.你的域名.com` |
| **③ 另一个域名** | 同域名下加个子域名,用来做**节点** | `node.你的域名.com` |

> 只有 1 个域名也行:面板和节点共用一个域名,脚本会自动处理。但**推荐两个子域名分开**,更稳定。

---

## 三、Cloudflare 里必须先做的 3 个设置(最关键,不做则连不上)

登录 Cloudflare → 选中你的域名 → 左侧菜单:

### 1. 添加两条 DNS 记录

进 **DNS → Records**,加两条 **A 记录**:

| 类型 | 名称 | 内容(IP) | 代理状态 |
|---|---|---|---|
| A | `panel` | 你的 VPS IP | 🟠 **橙色云(已代理)** |
| A | `node` | 你的 VPS IP | ⚪ **灰色云(仅 DNS)** |

> ⚠️ **panel 必须橙色云**(走 CDN 加速+隐藏 IP),**node 必须灰色云**(直连,否则节点连不上)。这一步搞反是 90% 新手失败的原因。

### 2. 面板域名开启"始终使用 HTTPS"

**SSL/TLS → 边缘证书** → 打开 **Always Use HTTPS**。
SSL/TLS 模式设为 **Full**(不要选 Flexible)。

### 3. 加一条回源规则(让 CF 把订阅请求转到面板)

**Rules → Origin Rules → Create rule**:

- 规则名随意,如 `sub`
- 匹配:`Hostname equals panel.你的域名.com` **AND** `URI Path starts with /sub/`
- 操作:`Rewrite to` → Port `2096`
- 保存

> 这条规则的作用:你访问 `https://panel.你的域名.com/sub/xxx` 时,CF 自动转发到服务器的 2096 端口(订阅服务)。

---

## 四、开始安装(两条命令)

用 SSH 登录你的 VPS(宝塔/终端都行),**把下面命令里的域名换成你自己的**,然后整段粘贴回车:

```bash
PANEL_DOMAIN=panel.你的域名.com NODE_DOMAIN=node.你的域名.com bash <(curl -fsSL https://raw.githubusercontent.com/zihaozi000-maker/3x-ui-xiugai/main/onekey.sh)
```

举个真实例子(你的域名是 `abc.com`):

```bash
PANEL_DOMAIN=panel.abc.com NODE_DOMAIN=node.abc.com bash <(curl -fsSL https://raw.githubusercontent.com/zihaozi000-maker/3x-ui-xiugai/main/onekey.sh)
```

脚本会自己跑 6 步(装程序→证书→配面板→配节点→设订阅→完成),全程大约 2~5 分钟。中途不需要你输入任何东西。

看到 `==================== 安装完成 ====================` 就成功了,末尾会打印:
- 面板地址:`https://panel.你的域名.com:8443/随机路径/`
- 订阅地址:`https://panel.你的域名.com/sub/订阅ID`

> **把这两个地址存下来。**

---

## 五、登录面板 + 建节点(一键完成)

1. 浏览器打开安装完成时给你的**面板地址**
2. 默认账号密码都是 `admin`(**登录后立刻改密码!**)
3. 左侧 **入站列表 → 添加入站**
4. 右上角点亮 **推荐协议** 开关
5. 点 **「一键添加全部推荐」** —— 5 个协议自动建好,**域名和证书全自动填对,你不用管**
6. 回到列表,看到 5 个节点就成功了

> 这就是本项目的核心:模板自动区分「该走 CF 的用 panel 域名」「该直连的用 node 域名」,不用手动选。

---

## 六、把节点导入手机/电脑

复制**订阅地址**(面板 → 你的账号 → 详情 → 订阅链接),在客户端里"添加订阅"即可。

> 💡 **如果导入后没有节点(列表空的)**:说明当前网络连不上 Cloudflare 的域名。
>
> **解决办法**:客户端页面 → 每个客户端后面点「二维码」按钮 → 顶部切换到 **「IP直连订阅(无梯子可用)」** → 扫这个二维码。
> 这个二维码里的订阅地址是 `https://你的VPS_IP:2096/sub/订阅ID`,节点地址直接是 IP(免 DNS 解析),**手机没有任何梯子也能扫码导入并连接**。证书提示不安全时选「信任 / 继续」。

| 设备 | 推荐客户端 |
|---|---|
| 安卓 | v2rayNG、NekoBox |
| iOS | Shadowrocket(小火箭)、Stash |
| Windows | v2rayN、Clash Verge |
| macOS | Clash Verge、Stash |

导入订阅后,选一个节点连上即可。

---

## 七、节点怎么选(重要)

一键添加出来的 5 个协议,特点不同:

| 节点 | 适合场景 | 说明 |
|---|---|---|
| **VLESS + Reality (Vision)** | ⭐ 首选,最稳 | 伪装成正常网站,抗封锁最强 |
| **VLESS + Reality (gRPC)** | 备用 | Vision 连不上时用它 |
| **VMess + WS + TLS** | 走 CDN 加速 | 通过 Cloudflare 中转,IP 被墙时可用 |
| **Trojan + TLS** | 常规 | 需要真证书 |
| **Hysteria2** | 高速 | 需要支持 QUIC 的客户端 |

> **日常优先用 Reality(Vision)**。如果某个节点连不上,换下一个即可——不同网络环境适合不同协议。

---

## 八、常见问题

**Q:面板打不开?**
- 检查 DNS 是否生效(`ping panel.你的域名.com` 应返回 CF 的 IP,不是你的 VPS IP)
- 检查 SSL 模式是否为 Full
- 用 IP 直连试试:`https://你的VPS_IP:8443/随机路径/`(浏览器提示证书不安全 → 点继续)

**Q:节点全部超时?**
- 大概率是 DNS 代理状态搞反了:panel 要橙云、node 要灰云
- 检查 node 域名是否解析到你的 VPS IP

**Q:订阅导入失败?**
- 确认 Cloudflare 那条 `/sub/` 回源规则加了
- 订阅地址用 `https://panel.你的域名.com/sub/xxx`(不带端口)

**Q:忘记面板路径了?**
SSH 里执行:`/usr/local/x-ui/x-ui setting -show 2>/dev/null || cat /etc/x-ui/x-ui.db | strings | grep -A1 webBasePath`

**Q:怎么升级?**
> ⚠️ **不要点面板里的"更新"按钮**——会覆盖定制版导致节点配置失效。升级请重新跑上面的安装命令。

---

## 九、可选参数(进阶)

安装命令支持这些环境变量(不加就用默认):

| 变量 | 默认 | 作用 |
|---|---|---|
| `PANEL_PORT` | 8443 | 面板端口 |
| `PANEL_PATH` | 随机 | 面板访问路径 |
| `SSH_PORT` | 22 | SSH 端口 |
| `CF_FORWARD_PORT` | 443 | 走CF节点在订阅里显示的端口 |

例:想面板用 9443 端口:

```bash
PANEL_DOMAIN=panel.abc.com NODE_DOMAIN=node.abc.com PANEL_PORT=9443 bash <(curl -fsSL https://raw.githubusercontent.com/zihaozi000-maker/3x-ui-xiugai/main/onekey.sh)
```

---

## 十、一句话总结

> **改好 Cloudflare 的 3 个设置(橙云/灰云/回源规则)→ 跑一条安装命令 → 面板里点「一键添加全部推荐」→ 订阅导入客户端。** 完事。

有不懂的,先照着第五节把节点建出来,再慢慢研究其他。
