# luci-app-cfip (OpenWrt 25.12.6+)

專為 **OpenWrt 25.12.6+**（`apk` 套件系統與現代純 JS LuCI）設計的 Cloudflare 優選 IP 插件，支援自訂 IP 源、可配置定時優選與結果自動推送至 GitHub 倉庫。

## 功能特色

- **現代 LuCI 前端**：純 JavaScript (`L.form` / `L.Poll`) + `rpcd` `ubus` 後端，不依賴 `luci-compat`。
- **雙模式測速引擎**：
  - **CloudflareST (`cfst`)**：介面一鍵下載/更新（預設適配 `x86_64` / `amd64`），高併發 TCP/HTTPing 延遲與下載測速。
  - **內建 `curl` 備援模式**：無需外部二進制檔即可透過 `curl --resolve` 進行 TLS TTFB 與吞吐量測試。
- **靈活 IP 源管理**：內建 Cloudflare 官方 IPv4/IPv6 CIDR、本地自訂 IP/CIDR 文字框、多組遠端 URL 訂閱合併去重。
- **定時自動優選**：透過系統 `crond` 依自訂週期自動運行。
- **GitHub 自動上傳**：使用輕量 `curl` 呼叫 GitHub Contents REST API（無需安裝 `git`），自動偵測檔案 `sha`、支援只在內容變化時提交、支援可選 API 反代加速。
- **安全與熔斷保護**：UCI 檔案權限鎖定 `0600`，Token 日誌自動遮罩為 `<REDACTED>`；若測速結果為 0 筆有效 IP，自動觸發熔斷保護，不覆蓋本地或 GitHub 線上清單。

## 安裝方式（OpenWrt 25.12.6）

1. 從本倉庫 **Releases** 或 **Actions Artifacts** 下載 `luci-app-cfip-*.apk`。
2. 上傳至路由器 `/tmp/` 後執行（安裝成功後會自動刪除 `/tmp/` 內的暫存 `.apk`）：

```sh
apk update && apk add --allow-untrusted /tmp/luci-app-cfip-*.apk && rm -f /tmp/luci-app-cfip-*.apk && /etc/init.d/rpcd reload
```

> 若路由器處於直連 GitHub 較慢的環境，建議先於插件介面設定反代前綴後再執行「下載/更新 CloudflareST」。

## 解除安裝

```sh
apk del luci-app-cfip
```

## GitHub Token 權限設定

建議使用 GitHub **Fine-grained Personal Access Token**：
- Repository access：僅授權存放優選 IP 的目標倉庫
- Permissions → Repository permissions → **Contents**：`Read and write`

## 開發與測試

```sh
sh tests/test_cfip.sh
```
