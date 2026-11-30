# argo-xhttp-Pure

专为 **128MB 极限内存 NAT VPS** 打造的纯净版 **Xray (VLESS + XHTTP) + Cloudflare Argo 隧道** 一键部署脚本（固定隧道 / 临时隧道二选一，另可选开 SOCKS5 与 XHTTP + ENC + Reality 直连节点）。

## 核心特性

- **零外部端口暴露**：Argo 入站仅监听本地回环 `127.0.0.1:8080`（端口可改），回源走本地自签证书 **HTTPS + HTTP/2**（100 年有效期自签证书自动生成 / 复用），公网零端口扫描风险。
- **内存自适应优化**：自动读取真实可用内存（识别 cgroup 限额与容器环境），三档策略自动匹配 `GOMEMLIMIT`、`GOGC` 与 cloudflared HA 连接数（≤256MB：HA=1；257–512MB：HA=2；>512MB：HA=4），跳过庞大的 `geoip.dat` / `geosite.dat` 规则文件，并自动挂载 256MB Swap 兜底。
- **配置全持久化**：UUID、Path、域名、Token、ENC、ECH、Obfs 等全部参数保存在 `/etc/argo-xhttp/`，重跑安装或更新自动沿用；`xr` 管理菜单 [2] 可一键静默更新到最新版脚本（免回车、全自动沿用配置）。
- **开箱即用**：自动识别 `x86_64` / `arm64` 等架构，兼容 **Alpine Linux** 与 **Debian / Ubuntu** / RHEL 系；支持自动探测本机已有 Token、内置多组优选域名菜单，部署完成后直接生成带 Chrome uTLS 指纹的 `vless://` 节点链接。

---

## 一键安装命令

**方式一：使用 curl**（需系统已安装 `curl`，最稳定）
```bash
curl -fsSL https://raw.githubusercontent.com/bigcow666/argo-xhttp-Pure/main/xr.sh | sh
```

**方式二：使用 wget（推荐）**（直接使用系统自带 `wget`）
```bash
wget -qO- https://raw.githubusercontent.com/bigcow666/argo-xhttp-Pure/main/xr.sh | sh
```

安装完成后，在终端输入 `xr` 即可随时打开管理菜单。

---

## 回源设置（重要）

Argo 回源固定为 **HTTPS（本地自签证书）+ HTTP/2**，按隧道方式分三种情况：

- **Token 托管**（在 CF Zero Trust 后台创建隧道、脚本只填 Token）：需在后台 **Networks -> Tunnels -> Public Hostname** 中手动设置：**Service** 直接输入 `https://127.0.0.1:8080`（端口与安装时的 Argo 本地端口一致），并在 **TLS 设置**中开启 **No TLS Verify** 与 **HTTP2 connection**。⚠️ 不要填成 `http://` 明文回源，否则连不上。
- **JSON 固定隧道**（粘贴 JSON 凭证）：脚本自动生成 `config.yml`（HTTPS 回源 + `noTLSVerify` + `http2Origin`），后台无需任何设置。
- **临时隧道**（trycloudflare.com）：启动参数已自动带 `--no-tls-verify` 与 `--http2-origin`，无需任何设置。

> 💡 推荐开启 **VLESS Encryption (enc)** 和 **Vision Flow (`xtls-rprx-vision`)**。

---

## 注意事项

- **临时隧道仅支持 `packet-up`**：受 Cloudflare 边缘限制，选临时隧道时脚本会自动锁定 `packet-up`；`xr` 菜单 [6] 在临时隧道下也会拦截切换 `stream-one`。想用 `stream-one` 请使用固定隧道。
- **`stream-one` 依赖 H2 回源**：Token 托管模式下务必确认后台已开启 **HTTP2 connection**，否则 `stream-one` 不通（可先切 `packet-up` 验证其余配置是否正常）。
- **改完要重新导入链接**：切换 XHTTP 模式、ECH 或 XPadding Obfs 后，必须把新生成的节点链接重新导入客户端才生效。
- **更新方式**：已安装后输入 `xr` 打开管理菜单，选 [2] 即可一键更新并沿用全部配置重新部署（免回车）；首次安装请用 [1] 交互式安装。
- **直连端口放行**：可选的 SOCKS5（TCP/UDP）与 Reality（TCP）为直连入站，需在防火墙 / 安全组放行对应端口；Argo 节点本身不需要放行任何端口。

---

## XHTTP `extra` 配置（心跳包 / Obfs / XMUX）

将下方对应的 JSON 代码粘贴到 v2rayN / v2rayNG 等客户端 XHTTP 节点的 `extra` 输入框中即可（脚本生成的节点链接已自带对应的 `extra` 参数，一般无需手动填写）。

### 1. 开启 `xPaddingObfsMode` 时

**限制 `maxConnections`（默认推荐）：**
```json
{
  "xPaddingBytes": "100-1000",
  "xPaddingObfsMode": true,
  "xPaddingHeader": "Cow-App-Context",
  "xPaddingPlacement": "header",
  "xPaddingMethod": "tokenish",
  "xmux": {
    "maxConnections": "1-3",
    "hMaxRequestTimes": "600-900",
    "hMaxReusableSecs": "1800-3000",
    "hKeepAlivePeriod": -1
  }
}
```

**限制 `maxConcurrency`（备用）：**
```json
{
  "xPaddingBytes": "100-1000",
  "xPaddingObfsMode": true,
  "xPaddingHeader": "Cow-App-Context",
  "xPaddingPlacement": "header",
  "xPaddingMethod": "tokenish",
  "xmux": {
    "maxConcurrency": "2-4",
    "hMaxRequestTimes": "600-900",
    "hMaxReusableSecs": "1800-3000",
    "hKeepAlivePeriod": -1
  }
}
```

### 2. 关闭 Obfs 时

**过 CF 场景（默认，模式选 `packet-up`）：**
> 垃圾线路建议设置 `maxConcurrency`（限制每条管道里的线缆数量，但不限制管道数量）。数值越低越好，可防止单条管道堵塞导致管道内所有连接同时卡死，影响多个 App。

```json
{
  "xPaddingBytes": "100-1000",
  "xmux": {
    "maxConcurrency": "2-4",
    "hMaxRequestTimes": "600-900",
    "hMaxReusableSecs": "1800-3000",
    "hKeepAlivePeriod": -1
  }
}
```

**直连场景（模式选 `auto`）：**
> 直连建议设置 `maxConnections`（限制连接管道总数）。数值越低越好，因为 Chrome 浏览器本身不会建立过多连接管道，设高了反而容易暴露特征。

```json
{
  "xPaddingBytes": "100-1000",
  "xmux": {
    "maxConnections": "1-3",
    "hMaxRequestTimes": "600-900",
    "hMaxReusableSecs": "1800-3000",
    "hKeepAlivePeriod": -1
  }
}
```

---

## XMUX 参数说明

| 参数 | 作用说明 |
| :--- | :--- |
| `maxConcurrency` | 限制每条管道里的最大线缆（并发流）数量，但不限制总管道数。 |
| `maxConnections` | 限制连接管道总数，但不限制每条管道里的线缆数量。 |
| `hMaxRequestTimes` | 一条管道传输多少次请求后主动关闭；手机网络建议适度偏低，防止切屏假死。 |
| `hMaxReusableSecs` | 一条管道最长存活时间（秒）；手机网络建议适度偏低，防止切屏假死。 |
| `hKeepAlivePeriod` | 心跳保活间隔（秒）；过 CF 时仅能保活「客户端 ↔ CF 边缘节点」段。 |

---

## 已安装 3x-ui 的情况下，不用一键脚本，可用下面命令手动搭建：

#XHTTP #Argo #3xui #手动搭建
### 1. 自签证书
```bash
openssl req -x509 -nodes -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 \
  -keyout /etc/xray_argo.key -out /etc/xray_argo.crt -days 36500 -subj "/CN=localhost" && chmod 600 /etc/xray_argo.key
```
### 2. 安装/配置 CF 服务
```bash
command -v cloudflared >/dev/null || { A=$(uname -m); A=${A/x86_64/amd64}; A=${A/aarch64/arm64}; curl -fL "https://github.com/cloudflare/cloudflared/releases/latest/download/cloudflared-linux-${A}" -o /usr/local/bin/cloudflared && chmod +x /usr/local/bin/cloudflared; }
F="/etc/cf-argo/token"; mkdir -p /etc/cf-argo && chmod 700 /etc/cf-argo
printf "Token(回车沿用): "; read -r T </dev/tty
[ -n "$T" ] && printf '%s' "$T" > "$F" && chmod 600 "$F"
TOKEN="$(tr -d '[:space:]' < "$F" 2>/dev/null)"; [ -z "$TOKEN" ] && exit 1
cloudflared service uninstall 2>/dev/null || true
cloudflared --protocol http2 service install "$TOKEN"
```
### 3. 3x-ui
* **VLESS**：`127.0.0.1:8080`
* **xhttp**：Mode `auto`，Path 自定义，Host 填隧道域名或留空
* **TLS**：ALPN `h2,http/1.1`，SNI 填隧道域名，公钥 `/etc/xray_argo.crt`，私钥 `/etc/xray_argo.key`
### 4. CF 后台
* **路由**：隧道域名 → 协议 `https`，地址 `127.0.0.1:8080`
* **TLS**：开 `No TLS Verify` + `HTTP2 connection`
### 5. 客户端
* 地址改优选 IP/域名，端口 `443`，TLS，SNI 填隧道域名
* Mode：`packet-up` 或 `stream-one`
* ECH（可选）：`cloudflare-ech.com+https://223.5.5.5/dns-query`
