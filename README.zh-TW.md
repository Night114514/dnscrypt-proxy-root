# DNSCrypt Proxy Root

為已 Root 的 Android 手機提供加密 DNS 和廣告攔截，而且不佔用 VPN。模組在背景執行
[dnscrypt-proxy](https://github.com/DNSCrypt/dnscrypt-proxy)，並附有 WebUI。

**[下載最新版本](https://github.com/Night114514/dnscrypt-proxy-root/releases/latest)** ·
[English](README.md) · [简体中文](README.zh-CN.md) · [更新記錄](CHANGELOG.md)

目前只在一部手機上測試過：Xiaomi 14T Pro、Android 16、KernelSU（[測試報告](docs/REAL_DEVICE_ACCEPTANCE_2026-09-29_KernelSU_Xiaomi14TPro.md)）。Magisk 和 APatch 也支援，但未經實機測試。

## 選擇模式

| | `strict`（嚴格，預設） | `upstream_only`（僅上游） |
|---|---|---|
| 適合 | 由本模組處理整部手機的 DNS | 由另一個 DNS App 或模組負責，再把查詢轉交本模組 |
| 一般 DNS（IPv4） | 轉到本模組 | 不改動 |
| 一般 DNS（IPv6） | 封鎖 | 不改動 |
| Android 私人 DNS | 模組運作時關閉，之後還原 | 不改動 |

使用 `upstream_only` 時，要在另一個 App 把上游伺服器設為 `127.0.0.1:5354`。未設定之前，查詢不會經過本模組。

## 系統需求

- Android 7.0 或以上，支援 arm64、arm、x86_64 和 x86。
- Magisk、KernelSU 或 APatch。WebUI 需要 KernelSU 或 APatch；Magisk 可以用操作（Action）按鈕或下面的指令。
- 安裝時要能連接 GitHub。模組會下載官方的 dnscrypt-proxy，驗證後才使用。
- `strict` 需要 iptables 和 ip6tables，並支援 NAT 和 owner 比對。

## 安裝

1. 從[最新版本](https://github.com/Night114514/dnscrypt-proxy-root/releases/latest)下載 ZIP。
2. 在 Root 管理器安裝，然後重新開機。
3. 開啟 WebUI，「健康狀態」應顯示 `healthy`。

更新會保留你的設定。只有從 v0.9.0 或更舊版本更新時才會重設，請先看[從舊版本升級](docs/reference.zh-TW.md#從舊版本升級)。

## 日常使用

模式、解析器、清單、統計、日誌、更新和備份都可以在 WebUI 處理。常用操作也可以在 root shell 執行（先輸入 `adb shell`，再輸入 `su`）：

```sh
DPR=/data/adb/modules/dnscrypt-proxy-root/scripts/dnscrypt-control.sh
sh $DPR status
sh $DPR restart                      # 或 start、stop
sh $DPR set-dns-mode upstream_only   # 或 strict
sh $DPR logs
```

`"healthy":true` 表示 DNS 正常，所選模式也已生效。所有狀態、指令和檔案位置請看[詳細說明](docs/reference.zh-TW.md)。

## 攔截廣告和追蹤器

1. 在 WebUI 開啟「管理清單」，找到「封鎖清單訂閱」。
2. 輸入一份或多份清單，例如：

   ```json
   [
     {
       "url": "https://raw.githubusercontent.com/hagezi/dns-blocklists/main/adblock/light.txt",
       "enabled": true
     }
   ]
   ```

3. 按「下載並合併」。清單不會自動更新，想更新時再按一次。

支援 hosts 檔案、Adblock 域名規則（`||example.com^`）、純域名清單，以及 dnscrypt-proxy 本身的規則。如果有網站因此打不開，請在同一頁把它的域名加入 `allowed-names.txt`。

## 更新

- **模組**：Root 管理器會提示新版本。
- **dnscrypt-proxy**：開機後自動檢查和更新，最多每天一次。也可以在「更新」頁面手動執行。

## 限制

- App 自帶的加密 DNS（DoH、DoT）和部分 VPN 不會經過本模組。
- 如果網絡只提供 IPv6 DNS 伺服器，`strict` 會令 DNS 中斷，因為它會封鎖 IPv6 的一般 DNS。這時 WebUI 會顯示「IPv6 DNS 被封鎖」。請換網絡，或改用 `upstream_only`（DNS 不受保護）。
- 服務啟動期間，DNS 可以使用，但不受保護。
- 為了提供統計，模組會記錄 DNS 查詢。記錄只存放在手機內。

## 常見問題

| 情況 | 處理方法 |
|---|---|
| 服務沒有啟動 | 查看總覽頁的「最近啟動失敗」和日誌。首次啟動需要連接 GitHub。 |
| 與 VPN 或其他 DNS 模組一起用時斷網 | 只讓其中一個處理 DNS，可以試試 `upstream_only`。 |
| 訂閱沒有封鎖任何東西 | 再按一次「下載並合併」。從 v1.0.0 或更舊版本更新後，需要這樣做一次。 |
| 已允許的網站仍被封鎖 | 檢查改動是否仍在等待重新啟動，以及瀏覽器或 DNS 供應商有沒有封鎖它。 |
| 想解除安裝 | 在 Root 管理器移除模組，然後重新開機。原本的私人 DNS 設定會還原。 |

仍未解決？請[提交 issue](https://github.com/Night114514/dnscrypt-proxy-root/issues)，寫明手機型號、Android 版本、Root 管理器和使用的模式，並附上匯出的日誌（「日誌」→「匯出日誌」）。上傳前請先檢查檔案內有沒有私人資料。

## 授權

© 2026 Night114514。採用 [GNU AGPL 第 3 版或之後版本](LICENSE)；v1.0.1 及更舊版本仍可按 MIT 授權使用。附帶的第三方檔案保留各自的授權，見 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。想參與開發，請看 [CONTRIBUTING.md](CONTRIBUTING.md)。
