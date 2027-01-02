# 詳細說明

這裏補充 [README](../README.zh-TW.md) 沒有寫的細節。[English](reference.md)

- [狀態](#狀態)
- [指令](#指令)
- [檔案位置](#檔案位置)
- [儲存與套用](#儲存與套用)
- [清單與訂閱](#清單與訂閱)
- [解析器預設](#解析器預設)
- [備份與還原](#備份與還原)
- [更新 dnscrypt-proxy](#更新-dnscrypt-proxy)
- [查詢記錄與診斷](#查詢記錄與診斷)
- [strict 的運作方式](#strict-的運作方式)
- [從舊版本升級](#從舊版本升級)
- [實機測試](#實機測試)

## 狀態

`status` 指令會輸出 JSON，WebUI 顯示的是同一份資料。程序正在執行不代表 DNS 已受保護，請看 `healthy` 和 `service_state`。

| `service_state` | 意思 |
|---|---|
| `healthy` | 本機 DNS 有回應，所選模式已生效。 |
| `degraded` | 同上，但最近一次檢查連不上網絡。 |
| `starting` | 服務正在啟動。DNS 可以使用，但未受保護。 |
| `ipv6_dns_blocked` | 只在 `strict` 出現：網絡只提供 IPv6 DNS 伺服器，而 `strict` 會封鎖它們。 |
| `policy_fault` | dnscrypt-proxy 正在執行，但防火牆規則或私人 DNS 設定與所選模式不符。 |
| `local_fault` | dnscrypt-proxy 正在執行，但 `127.0.0.1:5354` 沒有回應。 |
| `stopped` | 服務是手動停止的。 |
| `start_…` | 上次啟動失敗，名稱後半部分是原因，見下面。 |
| `shutdown` | 模組已停用，或即將移除。 |
| `config_fault` | 已儲存的模式損壞。刪除模組資料夾內的 `state/dns-mode.state`，就會回到 `strict`。 |

啟動失敗的原因，也會顯示在 `start_failure`：

| `start_failure` | 意思 |
|---|---|
| `binary_unavailable` | 沒有 dnscrypt-proxy，而且下載失敗。 |
| `source_cache_unavailable` | 無法下載解析器清單，手機內也沒有舊的副本。 |
| `config_error` | dnscrypt-proxy 不接受目前的設定檔。 |
| `process_exit` | dnscrypt-proxy 在啟動期間結束了，請看 `logs`。 |
| `listener_timeout` | dnscrypt-proxy 沒有在限時內回應。 |
| `policy_install_failed` | 無法更改防火牆規則或私人 DNS 設定。 |
| `cleanup_failed` | 無法移除上次留下的規則。 |

其他欄位：

- `healthy`：狀態是 `healthy` 或 `degraded` 時為 `true`。
- `firewall`：`strict` 表示規則齊全；`absent` 表示沒有規則（在 `upstream_only` 屬正常）；`fault` 表示規則不齊；`residue` 表示有規則殘留。
- `upstream`：`online`、`offline`，或尚未檢查的 `unknown`。
- `config_apply_state`：`applied` 表示已套用；`pending` 表示已儲存的設定要等下次啟動才生效；`unavailable` 表示檔案無法讀取或不可信。

## 指令

在 root shell 執行 `sh $DPR <指令>`，`DPR` 的設定方法見 README。

| 指令 | 用途 |
|---|---|
| `start`、`stop`、`restart` | 控制服務。 |
| `status` | 顯示狀態。 |
| `logs [行數]` | 顯示服務、更新和控制日誌的最後部分。 |
| `get-dns-mode`、`set-dns-mode strict\|upstream_only` | 查看或更改模式。不會重新啟動運作中的服務；已停止的服務也不會因此啟動。 |
| `quick-mode fastest\|privacy\|family` | 套用[解析器預設](#解析器預設)。 |
| `list-resolvers`、`set-resolvers 名稱1,名稱2` | 查看或指定解析器。 |
| `check-update`、`update` | 比較版本，或更新 dnscrypt-proxy。 |
| `export-config` | 輸出備份。 |
| `list-summary` | 計算自訂規則和每個訂閱的規則數量。 |
| `query-stats [all\|today]` | 整份查詢記錄或今日的[統計](#查詢記錄與診斷)。 |
| `dns-test example.com`、`leak-test`、`ping-all` | [診斷](#查詢記錄與診斷)。 |

Root 管理器的操作（Action）按鈕會啟動服務；服務運作中則會停止它。

## 檔案位置

| 路徑 | 內容 |
|---|---|
| `/data/local/dnscrypt-proxy-root-runtime/config/` | 你的設定檔、四份清單和訂閱。 |
| `/data/local/dnscrypt-proxy-root-runtime/active/` | 服務正在使用的副本，請勿修改。 |
| `/data/local/dnscrypt-proxy-root-runtime/data/` | 解析器清單和查詢記錄。 |
| `/data/adb/modules/dnscrypt-proxy-root/config/` | 全新安裝時使用的範本，修改它沒有作用。 |
| `/data/adb/service.d/dnscrypt-proxy-root-private-dns.sh` | 只在 `strict` 關閉私人 DNS 期間存在。如果模組已停用或移除，它會在下次開機後還原私人 DNS，然後刪除自己。 |

## 儲存與套用

- **只儲存**：只寫入檔案。服務重新啟動前，仍會使用舊的內容。
- **儲存並套用**：儲存後重新啟動服務。如果啟動失敗：
  - 清單會還原為上一份，再重新啟動。如果同時有其他改動等待重新啟動，則全部保留，不會還原。
  - 設定檔會保留新的內容，WebUI 會顯示錯誤。
- 還未儲存的文字會留在編輯器內，直到關閉 WebUI。

## 清單與訂閱

共有四份清單：`blocked-names.txt`、`allowed-names.txt`、`blocked-ips.txt` 和 `allowed-ips.txt`，語法與 [dnscrypt-proxy](https://github.com/DNSCrypt/dnscrypt-proxy/wiki/Filters) 相同。

在 WebUI 加入、刪除或開關訂閱會即時儲存，但按「更新訂閱」後才會更改封鎖清單。它會重新下載已啟用的訂閱，再把規則寫入 `blocked-names.txt` 內有標記的一段。這一段以外的自訂規則會保留。WebUI 的「封鎖的域名」只顯示你自己加入的規則。

- 支援 hosts 檔案、Adblock／AdGuard 域名規則（`||example.com^`）、純域名清單，以及 dnscrypt-proxy 的精確和萬用字元規則。其他內容會略過，並在結果中計數。
- 完全沒有可用規則的清單會被拒絕，原本的封鎖清單保持不變。
- 最多可以啟用 32 個訂閱，合計不超過 32 MiB。
- 如果同一份清單已封鎖上層域名，Adblock 的例外規則無法單獨放行子域名。請改為把它加入 `allowed-names.txt`。
- WebUI 可以儲存、備份和還原約 8 MB 以內的清單。
- `subscriptions.json` 是一個 JSON 陣列，每個項目只能有兩個欄位：`url` 是 HTTPS 網址，不能有空格或引號；`enabled` 是 `true` 或 `false`。

## 解析器預設

| 預設 | 選用的解析器 |
|---|---|
| 沒有套用（預設值） | Cloudflare 和 Quad9。Quad9 會封鎖已知的惡意域名。 |
| `fastest` | Cloudflare、Google 和 NextDNS，因速度和不過濾內容而選用，但兩者都沒有實際量測或保證。 |
| `privacy` | 所有聲稱支援 DNSSEC 且不記錄日誌的 DNSCrypt 解析器，並經匿名中繼連線。 |
| `family` | Cloudflare、AdGuard 和 CleanBrowsing 的家庭過濾版本。 |

- 「不記錄日誌」是營運者自己的聲明，無法在手機上驗證。
- 如果 `server_names` 已指定解析器，dnscrypt-proxy 會忽略 `require_dnssec`、`require_nolog` 和 `require_nofilter`。因此它們只對 `privacy` 有作用。
- `fastest` 內的 IPv6 解析器只在 `ipv6_servers = true` 時使用。
- 其他組合（包括預設值）會顯示為 `custom`。

## 備份與還原

備份是一個 JSON 檔案，包括設定檔、四份清單和訂閱，不包括模式（`strict` 或 `upstream_only`）。

還原時會先檢查整份檔案，並交給 dnscrypt-proxy 測試，通過後才開始更改。如果失敗或中斷，會全部回到原本的狀態。還原後要重新啟動服務才會生效。

## 更新 dnscrypt-proxy

模組 ZIP 不包含 dnscrypt-proxy。模組會在安裝時下載適合手機的官方版本，開機後再檢查新版本（每 24 小時最多一次）並自動更新。使用前會核對 GitHub 公布的 SHA-256、程式版本和你的設定檔。如果新版本無法啟動，會還原舊版本。

SHA-256 只證明檔案與 GitHub 上發布的一致，並不是 dnscrypt-proxy 開發者的簽章。

如果安裝時下載失敗，模組仍會完成安裝，並在開機時或你執行 `update` 時再試。

## 查詢記錄與診斷

- 預設會記錄 DNS 查詢，以及不存在的域名。統計和「DNS 有沒有經過本模組？」需要這些記錄。如果不想記錄，請刪除設定檔內的 `[query_log]` 和 `[nx_log]` 兩段，再重新啟動服務。
- 統計可以只看今日，或看整份記錄。記錄到 10 MB 時，dnscrypt-proxy 會開新檔案；預設只保留一份舊檔案，最多 7 天。兩份都會計算。模組自己的檢查也會記錄，但不計入統計。在 `upstream_only`，這些檢查和 App 的查詢來自同一個位址，所以 App 的少數查詢也不會計算：`use-application-dns.net`，以及檢查後幾秒內的 `dns.google` 和反向查詢。
- 匯出的日誌包括狀態，以及服務、更新和控制日誌，不包括查詢記錄。
- 「DNS 有沒有經過本模組？」（`leak-test`）會查詢四個隨機域名，再看記錄內有沒有它們。它不能證明自帶 DNS 的 App 也經過本模組，也不適用於 `upstream_only`。
- 在 `strict`，「比較結果」（`dns-test`）的第二個結果同樣會被轉到本模組，所以不等於「不經模組」的測試。結果會標示 `policy_affected`。

## strict 的運作方式

- IPv4 的一般 DNS（53 埠）會轉到 `127.0.0.1:5354`，只有 dnscrypt-proxy 本身和本機位址例外。
- IPv6 的一般 DNS 會被封鎖，而不是轉送。網站仍可經 IPv6 連線。
- 私人 DNS 會繞過本模組，所以會被關閉。原本的設定會先保存，在服務停止或更改模式時還原。
- dnscrypt-proxy 有回應後才會加入規則。在此之前，手機使用原本的 DNS，所以啟動失敗不會令手機斷網。
- 監察程式會檢查服務和規則，在服務異常結束後重新啟動它並發出通知。手動停止不會被當成故障；網絡中斷時，也不會重新啟動正常的服務。

自帶 DoH 或 DoT 的 App、部分 VPN，以及獨立的網絡命名空間不受本模組控制。

## 從舊版本升級

- **v1.0.0 或更舊**：升級後按一次「更新訂閱」。這些版本不會轉換 hosts 檔案和 Adblock 清單，所以它們沒有封鎖任何東西。
- **v0.9.0 或更舊**：請先匯出或記下設定檔、清單和訂閱。這些版本的檔案保護不足，不能視為可信，所以安裝程式會改用預設值。重新開機後請再次輸入。
- **v0.6.0 至 v0.8.0**：必須重新開機，同時清除舊的 IPv6 防火牆規則。

## 實機測試

自動測試在 Linux 上以模擬的 Android 環境執行，無法反映真實手機、防火牆或 VPN 的情況。

- [Xiaomi 14T Pro、Android 16、KernelSU，2026-09-29](REAL_DEVICE_ACCEPTANCE_2026-09-29_KernelSU_Xiaomi14TPro.md)（英文）：測試了 `upstream_only`、`privacy` 預設，以及兩次重新開機。
- [完整測試清單](REAL_DEVICE_ACCEPTANCE.md)（英文），為 v0.9.2 編寫。
