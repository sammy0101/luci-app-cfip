# luci-app-cfip (OpenWrt 25.12.6+)

專為 **OpenWrt 25.12.6+**（`apk` 套件系統與現代純 JS LuCI）設計的 Cloudflare 優選 IP 插件，支援自訂 IP 源、強制直連防代理繞過、可配置定時優選與結果自動推送至 GitHub 倉庫。

## 功能特色

- **現代 LuCI 前端**：純 JavaScript (`L.form` / `L.Poll`) + `rpcd` `ubus` 後端，不依賴 `luci-compat`。
- **強制直連防代理繞過**：支援自動清除代理環境變數、綁定真實 WAN 出口介面，並以 `cgroupv2 + nftables + ip rule` 僅針對測速進程繞過本機代理插件（OpenClash / Passwall / HomeProxy），不影響 LAN 設備；針對 eBPF 代理（如 `honk` / `dae`）提供 `pname` 隔離支援。
- **雙模式測速引擎**：
  - **CloudflareST (`cfst`)**：介面一鍵下載/更新（預設適配 `x86_64` / `amd64`），支援預設 GitHub 反代鏡像與自定義地址。
  - **內建 `curl` 備援模式**：無需外部二進制檔即可透過 `curl --resolve --interface` 進行直連 TLS TTFB 與吞吐量測試。
- **統一 IP 源管理**：自動從 Cloudflare 官方 `ips-v4` / `ips-v6` 即時拉取最新段（含離線備援），並於單一文字框自動識別混合輸入的 IP、CIDR 與 `http(s)://` 遠端訂閱網址，合併去重。
- **定時自動優選**：透過系統 `crond` 依自訂週期自動運行。
- **GitHub 自動上傳**：使用輕量 `curl` 呼叫 GitHub Contents REST API（無需安裝 `git`），自動偵測檔案 `sha`、支援只在內容變化時提交。
- **安全與熔斷保護**：UCI 檔案權限鎖定 `0600`，Token 日誌自動遮罩為 `<REDACTED>`；若測速結果為 0 筆有效 IP，自動觸發熔斷保護，不覆蓋本地或 GitHub 線上清單。

---

## 安裝方式（OpenWrt 25.12.6）

### 方式 A：SSH 一鍵全自動安裝與升級（推薦，免手動下載）

在路由器 SSH 執行以下短指令（自動匯入公鑰、下載最新 `.apk` 安裝並清除 `/tmp/` 暫存檔）：

```sh
wget -qO- "https://raw.githubusercontent.com/sammy0101/luci-app-cfip/main/install.sh" | sh
```

> 若路由器直連 GitHub 下載較慢，可改用鏡像加速版：
> ```sh
> M="https://ghfast.top/"
> wget -qO- "${M}https://raw.githubusercontent.com/sammy0101/luci-app-cfip/main/install.sh" | MIRROR="$M" sh
> ```

---

### 方式 B：LuCI 網頁「上傳套件」直接安裝

> 導入一次簽名公鑰後，未來升級新版 `.apk` 皆可直接在 **LuCI → 系統 → 軟體套件 → 上傳套件** 安裝，不再出現 `UNTRUSTED signature` 錯誤。

#### 1. 在路由器 SSH 導入簽名公鑰（僅需執行一次）

```sh
mkdir -p /etc/apk/keys
wget -O /etc/apk/keys/luci-app-cfip.pem "https://github.com/sammy0101/luci-app-cfip/releases/latest/download/luci-app-cfip.pem"
echo '/etc/apk/keys/luci-app-cfip.pem' >> /etc/sysupgrade.conf
```

#### 2. LuCI 網頁直接安裝

1. 前往 [sammy0101/luci-app-cfip Releases](https://github.com/sammy0101/luci-app-cfip/releases) 下載最新 `luci-app-cfip-*.apk`。
2. 進入 OpenWrt LuCI：**系統 → 軟體套件 → 上傳套件**，選擇 `.apk` 上傳並安裝。
3. 瀏覽器重新整理（`Ctrl+Shift+R`），即可於 **服務 → CF IP 優選** 開啟介面。

---

### 方式 C：手動上傳 `/tmp/` 後 SSH 安裝（免導入公鑰）

上傳 `.apk` 至路由器 `/tmp/` 後執行（安裝成功後自動刪除 `/tmp/` 暫存檔）：

```sh
apk update && apk add --allow-untrusted /tmp/luci-app-cfip-*.apk && rm -f /tmp/luci-app-cfip-*.apk && /etc/init.d/rpcd reload
```

---

## 代理插件直連相容設定

- **OpenClash / Passwall / Passwall2 / HomeProxy / Nikki（`nftables` 類）**：保持本插件「強制直連測速」與「cgroupv2 + nftables 代理鏈旁路」開啟即可自動繞過（若日誌提示缺乏核心模組，請執行 `apk update && apk add kmod-nft-socket`）。
- **`honk` / `dae`（eBPF 內核層透明代理）**：因 eBPF 攔截位置早於 `nftables`，請在 `honk` / `dae` 的 `routing { ... }` 規則**最上方**加入以下一行，放行測速進程直連（不影響 LAN 與系統其他 `curl` 流量）：

```text
pname(cfst, cfip_curl) -> direct(must)
```

---

## 解除安裝

```sh
apk del luci-app-cfip
```

## 維護者永久簽章設定（GitHub Secrets）

為確保每次編譯都使用同一把固定私鑰簽章（無需在路由器重複導入公鑰）：

1. 在本地或 Linux 終端機生成一次 ECDSA P-256 私鑰：
   ```sh
   openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:prime256v1 -out cfip-private.pem
   ```
2. 開啟 [sammy0101/luci-app-cfip Secrets 設定](https://github.com/sammy0101/luci-app-cfip/settings/secrets/actions) → **New repository secret**。
3. Name 填入 `APK_SIGN_KEY`，Secret 貼上 `cfip-private.pem` 完整內容（包含 `-----BEGIN PRIVATE KEY-----` 與 `-----END PRIVATE KEY-----`）。
4. 刪除本地 `cfip-private.pem` 或妥善離線保存；之後每次跑 Workflow 都會自動以該私鑰簽章並附上對應的 `luci-app-cfip.pem`。

## GitHub 同步 Token 權限設定

建議使用 GitHub **Fine-grained Personal Access Token**：
- Repository access：僅授權存放優選 IP 的目標倉庫
- Permissions → Repository permissions → **Contents**：`Read and write`

## 開發與測試

```sh
sh tests/test_cfip.sh
```
