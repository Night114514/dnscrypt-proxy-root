// SPDX-FileCopyrightText: 2026 Night114514
// SPDX-License-Identifier: AGPL-3.0-or-later
(function startWebui(window) {
  'use strict';

  const {document} = window;
  const root = document.documentElement;
  const bridge = window.DnscryptBridge;
  const byId = (id) => document.getElementById(id);
  const every = (selector) => Array.from(document.querySelectorAll(selector));

  // The English text of fixed elements is in index.html. "states" holds the two
  // headlines and the sentence that the first card shows for a state of the service.
  const texts = {
    en: {
      states: {
        loading: ['Reading', 'the status', ''],
        noBridge: ['No root', 'access', 'Open this page in the KernelSU, APatch or BakaSU manager.'],
        unreadable: ['Status', 'unknown', 'The module did not answer.'],
        healthy: ['DNS is', 'protected', 'Ordinary DNS of the whole phone is encrypted before it is sent.'],
        healthyUpstream: ['Service', 'running', 'It only answers what another app hands over. Other DNS is not protected.'],
        degraded: ['No', 'connection', 'No resolver could be reached at the last check. It continues by itself once the phone is online.'],
        starting: ['Starting', '', 'DNS works, but is not protected yet.'],
        stopping: ['Stopping', '', 'The phone returns to its original DNS.'],
        ipv6_dns_blocked: ['DNS is', 'cut off', 'This network only offers IPv6 DNS, which strict mode blocks. Use another network, or switch to upstream only, which leaves DNS unprotected.'],
        policy_fault: ['DNS is not', 'protected', 'The firewall rules or the Private DNS setting do not match the mode. Restart the service.'],
        local_fault: ['DNS does', 'not answer', 'dnscrypt-proxy is running but does not answer. Restart the service.'],
        stopped: ['DNS is not', 'protected', 'The service is stopped. The phone uses its original DNS.'],
        failed: ['Service', 'not started', ''],
        shutdown: ['Module', 'disabled', 'It was disabled or removed in the manager. This takes effect when the phone restarts.'],
        config_fault: ['DNS mode', 'unreadable', 'The saved mode is damaged. Delete state/dns-mode.state in the module folder to return to strict.'],
      },
      'reason.binary_unavailable': 'dnscrypt-proxy is missing and could not be downloaded.',
      'reason.source_cache_unavailable': 'The list of resolvers could not be downloaded.',
      'reason.config_error': 'dnscrypt-proxy does not accept the configuration file.',
      'reason.process_exit': 'dnscrypt-proxy ended while it was starting.',
      'reason.listener_timeout': 'dnscrypt-proxy did not answer in time.',
      'reason.policy_install_failed': 'The firewall rules or the Private DNS setting could not be changed.',
      'reason.cleanup_failed': 'Rules from the last time could not be removed.',
      'reason.unknown': 'The reason is unknown.',
      originalDns: '{reason} The phone uses its original DNS.', unclearDns: '{reason} DNS may not work.',
      pending: 'Saved changes take effect after a restart.',
      start: 'Start', retry: 'Try again', stop: 'Stop', restart: 'Restart', useUpstream: 'Upstream only', viewLogs: 'View logs', viewConfiguration: 'View configuration', refresh: 'Refresh',
      'failed.start': 'The service could not be started', 'failed.restart': 'The service could not be restarted', 'failed.stop': 'The service could not be stopped',
      'failed.mode': 'The DNS mode was not changed', 'failed.read': 'This could not be read', 'failed.subscriptions': 'The subscriptions were not saved',
      'failed.update': 'The update failed', 'failed.check': 'The check failed', 'failed.resolvers': 'The resolvers were not changed', 'failed.save': 'This was not saved',
      busy: 'The module is busy with something else. Try again in a moment.', firewallBusy: 'Another program is using the firewall, so the service keeps running. Try again in a moment.',
      'failed.savedOnly': 'Saved, but the service could not be restarted', 'failed.export': 'The export failed', 'failed.import': 'The backup was not restored',
      modeStrict: 'The module handles the DNS of the whole phone.', modeUpstream: 'Another app is in charge and hands its queries to 127.0.0.1:5354.',
      readingIdle: 'Queries per hour. Touch the chart for details.', reading: '{hour}:00 – {queries} queries, {blocked} blocked', readingLater: '{hour}:00 is still to come',
      chartLabel: 'DNS queries per hour: {queries} in total, {blocked} blocked', noQueries: 'No queries logged yet', loggingOff: 'Queries are not logged, so there are no statistics.',
      loggingUnsupported: 'Statistics only work with a query log in TSV format in the folder ../data.', since: 'Logged since {time}', noneBlocked: 'Nothing was blocked', noneQueried: 'No queries',
      running: 'PID {pid}, listening on 127.0.0.1:5354', runningDeaf: 'PID {pid}, not listening', notRunning: 'Not running', loading: 'Reading…',
      'fact.user': 'User ID', 'fact.firewall': 'Firewall rules', 'fact.upstream': 'Connection to resolvers', 'fact.failure': 'Last failed start', 'fact.manager': 'Manager', 'fact.file': 'Configuration file', 'fact.module': 'Module version',
      'firewall.strict': 'Complete', 'firewall.absent': 'None', 'firewall.fault': 'Incomplete', 'firewall.residue': 'Leftovers', 'firewall.off': 'Not active', 'firewall.unknown': 'Unknown',
      'upstream.online': 'Working', 'upstream.offline': 'Not reachable', 'upstream.unknown': 'Not checked yet', none: 'None', unknown: 'Unknown',
      automaticResolvers: 'Chosen by dnscrypt-proxy', moreResolvers: '{names} and {count} more', separator: ', ',
      'rules.one': '{count} rule', rules: '{count} rules', notDownloaded: 'Not downloaded yet', switchedOff: 'Off', subscriptionOff: 'Off, {rules} until the next update', addSubscription: 'Add a subscription',
      noSubscriptions: 'No subscriptions yet. Add the address of a list to block ads and trackers.', brokenSubscriptions: 'The saved subscriptions are damaged. Adding a new one replaces them.',
      subscriptionsPending: 'Your changes take effect when you update the subscriptions.', lastUpdate: 'Last update: {date}', updating: 'Downloading and applying. This can take a minute.',
      updated: 'Updated. The subscriptions contain {rules}.', 'skipped.one': '{count} unsupported line was skipped.', skipped: '{count} unsupported lines were skipped.', notUpdated: 'The subscriptions were not updated.',
      wrongUrl: 'This is not an HTTPS address: {url}', noUrl: 'Enter at least one address', knownUrl: 'These subscriptions already exist',
      helpBlockedNames: 'One domain per line; its subdomains are blocked too. Lines with # are comments. Rules from subscriptions are not shown here.',
      helpAllowedNames: 'One domain per line. These domains and their subdomains are never blocked, even if a subscription contains them.',
      helpBlockedIps: 'One address per line. An answer that contains one of them is blocked. It may end with *, for example 192.168.*',
      helpAllowedIps: 'One address per line. These addresses are allowed even if your blocked addresses contain them.',
      helpConfiguration: 'dnscrypt-proxy checks the file before it is saved. If there is a mistake, nothing changes.',
      unsaved: 'Not saved yet', savedPending: 'Saved. It takes effect after a restart of the service.', savedStopped: 'Saved. It takes effect at the next start.', savedApplied: 'Saved and applied.', saving: 'Saving…', applying: 'Applying. This takes a few seconds.',
      latency: '{count} ms', noLatency: 'No data', latencyNote: 'Measured by dnscrypt-proxy when it started.', applied: 'Applied.', invalidNames: 'Use letters, digits, dots, hyphens and commas only.',
      upToDate: 'This is the latest version', available: 'Version {version} is available', installUpdate: 'Update to {version}', installBinary: 'Download and install', notInstalled: 'Not installed', lastCheckFailed: 'The last check or update failed', notChecked: 'Not checked yet', checkedAt: '{state} ({time})', installing: 'Downloading and testing. This can take a minute.',
      exported: 'Saved in Download: {name}', restored: 'Restored. It takes effect after a restart of the service.', restoredStopped: 'Restored. It takes effect at the next start.', notABackup: 'This file is not a backup of this module.', restoring: 'Checking and restoring…',
      noLogs: 'Nothing logged',
      sampleGood: 'All four queries went through the module.', samplePartial: 'Only {matched} of 4 queries went through the module.', sampleNone: 'None of the four queries went through the module.',
      sampleNotApplicable: 'Not applicable: in upstream only mode the module does not handle the DNS of the whole phone.', sampleOff: 'Queries are not logged, so this cannot be checked.', sampleError: 'This could not be checked ({reason}).',
      byModule: 'Module', byOther: '9.9.9.9', noAnswer: 'No answer', wholeOutput: 'Whole output',
      policyAffected: 'In strict mode the module also gets the second query. This is not a test that bypasses the module.', directDestination: 'The module did not redirect the second query. The result only stands for this one query.',
      protocols: 'Allowed protocols', relays: 'Anonymizing relays', yes: 'Yes', no: 'No', answer: 'Answer', activeResolvers: 'Resolvers available', 'quality.good': 'Working', 'quality.degraded': 'No answer', 'quality.disconnected': 'The service is stopped',
      restoreTitle: 'Restore this backup?', restoreText: 'It replaces the configuration, your lists and the subscriptions. Text that is not saved yet is lost.', restoreButton: 'Restore',
      revertTitle: 'Discard your changes?', revertText: 'The text goes back to what was saved last.', revertButton: 'Discard',
    },
    'zh-Hant': {
      states: {
        loading: ['正在讀取', '狀態', ''],
        noBridge: ['沒有', 'Root 權限', '請在 KernelSU、APatch 或 BakaSU 管理器內開啟這個頁面'],
        unreadable: ['狀態', '不明', '模組沒有回應'],
        healthy: ['DNS', '已受保護', '整部手機的一般 DNS 都會先加密再送出'],
        healthyUpstream: ['服務', '運作中', '只處理另一個 App 轉交的查詢，其他 DNS 不受保護'],
        degraded: ['連不上', '網絡', '上次檢查時連不上解析器，恢復連線後會自動繼續'],
        starting: ['正在啟動', '', 'DNS 可以使用，但暫時未受保護'],
        stopping: ['正在停止', '', '手機會改回原本的 DNS'],
        ipv6_dns_blocked: ['DNS', '已中斷', '這個網絡只提供 IPv6 DNS，而嚴格模式會封鎖它。可以換網絡，或改用僅上游，但 DNS 將不受保護。'],
        policy_fault: ['DNS', '未受保護', '防火牆規則或私人 DNS 設定與目前模式不符，請重新啟動服務'],
        local_fault: ['DNS', '沒有回應', 'dnscrypt-proxy 正在執行，但沒有回應，請重新啟動服務'],
        stopped: ['DNS', '未受保護', '服務已停止，手機正在使用原本的 DNS'],
        failed: ['服務', '啟動失敗', ''],
        shutdown: ['模組', '已停用', '模組已在管理器停用或移除，重新開機後生效'],
        config_fault: ['DNS 模式', '無法讀取', '已儲存的模式損壞。刪除模組資料夾內的 state/dns-mode.state，就會回到嚴格模式。'],
      },
      'reason.binary_unavailable': '沒有 dnscrypt-proxy，而且下載失敗',
      'reason.source_cache_unavailable': '無法下載解析器清單',
      'reason.config_error': 'dnscrypt-proxy 不接受目前的設定檔',
      'reason.process_exit': 'dnscrypt-proxy 在啟動期間結束了',
      'reason.listener_timeout': 'dnscrypt-proxy 沒有在限時內回應',
      'reason.policy_install_failed': '無法更改防火牆規則或私人 DNS 設定',
      'reason.cleanup_failed': '無法移除上次留下的規則',
      'reason.unknown': '原因不明',
      originalDns: '{reason}，手機正在使用原本的 DNS', unclearDns: '{reason}，DNS 可能無法使用',
      pending: '設定已儲存，重新啟動後生效',
      start: '啟動', retry: '再試一次', stop: '停止', restart: '重新啟動', useUpstream: '改用僅上游', viewLogs: '查看日誌', viewConfiguration: '查看設定檔', refresh: '重新整理',
      'failed.start': '無法啟動服務', 'failed.restart': '無法重新啟動服務', 'failed.stop': '無法停止服務',
      'failed.mode': '沒有更改 DNS 模式', 'failed.read': '無法讀取', 'failed.subscriptions': '沒有儲存訂閱',
      'failed.update': '更新失敗', 'failed.check': '檢查失敗', 'failed.resolvers': '沒有更改解析器', 'failed.save': '沒有儲存',
      busy: '模組正在處理其他操作，請稍後再試', firewallBusy: '其他程式正在使用防火牆，所以服務繼續執行，請稍後再試',
      'failed.savedOnly': '已儲存，但服務無法重新啟動', 'failed.export': '匯出失敗', 'failed.import': '沒有還原備份',
      modeStrict: '由本模組處理整部手機的 DNS', modeUpstream: '由另一個 App 負責，再把查詢轉交到 127.0.0.1:5354',
      readingIdle: '每小時的查詢，按住圖表看詳情', reading: '{hour} 時：查詢 {queries} 次，封鎖 {blocked} 次', readingLater: '{hour} 時還未到',
      chartLabel: '每小時的 DNS 查詢，共 {queries} 次，封鎖 {blocked} 次', noQueries: '還沒有查詢記錄', loggingOff: '查詢記錄已關閉，所以沒有統計',
      loggingUnsupported: '統計只支援 ../data 資料夾內的 TSV 格式查詢記錄', since: '由 {time} 開始的記錄', noneBlocked: '沒有封鎖任何域名', noneQueried: '沒有查詢',
      running: 'PID {pid}，監聽 127.0.0.1:5354', runningDeaf: 'PID {pid}，沒有監聽', notRunning: '沒有執行', loading: '正在讀取…',
      'fact.user': '執行身份（UID）', 'fact.firewall': '防火牆規則', 'fact.upstream': '與解析器的連線', 'fact.failure': '上次啟動失敗', 'fact.manager': '管理器', 'fact.file': '設定檔', 'fact.module': '模組版本',
      'firewall.strict': '齊全', 'firewall.absent': '沒有', 'firewall.fault': '不齊全', 'firewall.residue': '有殘留', 'firewall.off': '未生效', 'firewall.unknown': '不明',
      'upstream.online': '正常', 'upstream.offline': '連不上', 'upstream.unknown': '還未檢查', none: '沒有', unknown: '不明',
      automaticResolvers: '由 dnscrypt-proxy 自動選擇', moreResolvers: '{names} 等 {count} 個', separator: '、',
      rules: '{count} 條規則', notDownloaded: '還未下載', switchedOff: '已停用', subscriptionOff: '已停用，更新前仍有 {rules}', addSubscription: '加入訂閱',
      noSubscriptions: '還沒有訂閱。加入清單的網址，就可以封鎖廣告和追蹤域名。', brokenSubscriptions: '已儲存的訂閱損壞。加入新的訂閱會取代它。',
      subscriptionsPending: '改動會在更新訂閱後生效', lastUpdate: '上次更新：{date}', updating: '正在下載並套用，可能需要一分鐘',
      updated: '已更新，訂閱共有 {rules}', skipped: '略過了 {count} 行不支援的內容', notUpdated: '沒有更新訂閱',
      wrongUrl: '這不是 HTTPS 網址：{url}', noUrl: '請輸入最少一個網址', knownUrl: '這些訂閱已經存在',
      helpBlockedNames: '每行一個域名，它的子域名也會封鎖。「#」開頭的是註解。訂閱的規則不會在這裏顯示。',
      helpAllowedNames: '每行一個域名。這些域名和子域名不會被封鎖，即使訂閱內有它們。',
      helpBlockedIps: '每行一個 IP。回應內有這些 IP 的查詢會被封鎖。結尾可以用 *，例如 192.168.*',
      helpAllowedIps: '每行一個 IP。這些 IP 即使在封鎖清單內也會放行。',
      helpConfiguration: '儲存前會由 dnscrypt-proxy 檢查，有錯誤就不會更改任何內容',
      unsaved: '還未儲存', savedPending: '已儲存，重新啟動服務後生效', savedStopped: '已儲存，下次啟動時生效', savedApplied: '已儲存並套用', saving: '正在儲存…', applying: '正在套用，需要幾秒',
      latency: '{count} 毫秒', noLatency: '沒有數據', latencyNote: '由 dnscrypt-proxy 在啟動時測得', applied: '已套用', invalidNames: '只可以使用英文字母、數字、句號、連字號和逗號',
      upToDate: '已是最新版本', available: '有新版本 {version}', installUpdate: '更新到 {version}', installBinary: '下載並安裝', notInstalled: '未安裝', lastCheckFailed: '上次檢查或更新失敗', notChecked: '還未檢查更新', checkedAt: '{state}（{time}）', installing: '正在下載和測試，可能需要一分鐘',
      exported: '已儲存到「下載」：{name}', restored: '已還原，重新啟動服務後生效', restoredStopped: '已還原，下次啟動時生效', notABackup: '這不是本模組的備份檔案', restoring: '正在檢查和還原…',
      noLogs: '沒有記錄',
      sampleGood: '4 個查詢都經過本模組', samplePartial: '4 個查詢之中，只有 {matched} 個經過本模組', sampleNone: '4 個查詢都沒有經過本模組',
      sampleNotApplicable: '不適用：僅上游模式不會處理整部手機的 DNS', sampleOff: '查詢記錄已關閉，無法檢查', sampleError: '無法檢查（{reason}）',
      byModule: '本模組', byOther: '9.9.9.9', noAnswer: '沒有結果', wholeOutput: '完整輸出',
      policyAffected: '嚴格模式會把第二個查詢也轉到本模組，所以這不是繞過本模組的測試', directDestination: '第二個查詢沒有轉到本模組。結果只代表這一次查詢。',
      protocols: '可用的協定', relays: '匿名中繼', yes: '有', no: '沒有', answer: '回應', activeResolvers: '可用的解析器', 'quality.good': '正常', 'quality.degraded': '沒有回應', 'quality.disconnected': '服務已停止',
      overview: '總覽', lists: '清單', statistics: '統計', settings: '設定', pages: '頁面', back: '返回', close: '關閉', cancel: '取消', add: '加入', delete: '刪除', all: '全部', period: '時段',
      today: '今日', blocked: '已封鎖', queries: 'DNS 查詢', blockRate: '封鎖比率', uniqueDomains: '不同域名', topBlocked: '封鎖最多', topQueried: '查詢最多',
      mode: 'DNS 模式', strict: '嚴格', upstreamOnly: '僅上游', service: '服務', resolvers: '解析器', process: '執行資料',
      subscriptions: '封鎖清單訂閱', updateSubscriptions: '更新訂閱', addresses: 'HTTPS 網址，每行一個', addSubscriptionText: '支援 hosts 檔案、Adblock 域名規則（||example.com^）和純域名清單，其他規則會略過',
      ownRules: '自訂規則', blockedNames: '封鎖的域名', allowedNames: '允許的域名', blockedIps: '封鎖的 IP', allowedIps: '允許的 IP',
      resolversRow: '由誰回答你的 DNS 查詢', configuration: '設定檔', maintenance: '維護', updates: '更新', updatesRow: 'dnscrypt-proxy 的版本', backup: '備份與還原', backupRow: '設定檔、清單和訂閱', logs: '日誌', logsRow: '服務的運作記錄', diagnostics: '診斷', diagnosticsRow: '測試 DNS 是否正常',
      interface: '介面', appearance: '外觀', automatic: '自動', light: '淺色', dark: '深色', language: '語言', about: '關於',
      inUse: '目前使用', choose: '選擇', fastest: '最快', fastestText: '精選的低延遲解析器，偏向不過濾內容：Cloudflare、Google 和 NextDNS', privacy: '私隱', privacyText: '所有宣告不記錄日誌並支援 DNSSEC 的 DNSCrypt 解析器，經匿名中繼連線', family: '家庭', familyText: '精選的解析器，會過濾成人內容：Cloudflare、AdGuard 和 CleanBrowsing', custom: '自訂', customText: '公開 DNSCrypt 解析器清單內的名稱', resolverNames: '解析器名稱，以逗號分隔', apply: '套用',
      revert: '放棄我的改動', saveOnly: '只儲存', saveApply: '儲存並套用',
      checkUpdate: '檢查更新', updatesText: '每次開機後也會自動檢查和更新，每 24 小時最多一次。如果新版本無法啟動，會還原舊版本。',
      export: '匯出', exportText: '一個檔案，包括設定檔、四份自訂清單和訂閱，不包括 DNS 模式', exportButton: '儲存備份', import: '還原', importText: '先檢查整份檔案，通過後才開始更改。如果失敗，一切保持原狀。', importButton: '選擇備份檔案', restoreTitle: '還原這份備份？', restoreText: '現有的設定檔、清單和訂閱會被取代，還未儲存的內容也會消失', restoreButton: '還原', revertTitle: '放棄改動？', revertText: '內容會回到上次儲存的樣子', revertButton: '放棄',
      exportLogs: '匯出日誌', control: '控制', lines: '行數', autoRefresh: '自動重新整理',
      sample: 'DNS 有沒有經過本模組？', sampleText: '查詢四個隨機域名，再看本模組有沒有收到。不能證明所有 App 都使用它，因為有些 App 自帶 DNS。', sampleButton: '檢查', compare: '比較結果', compareText: '向本模組和 9.9.9.9 查詢同一個域名', domain: '域名', compareButton: '比較', connection: '連線', connectionText: '可以使用哪些協定，以及本模組現在有沒有回應',
      license: '授權', licenseText: '© 2026 Night114514。本模組是自由軟件，以 GNU AGPL 第 3 版或之後版本授權，不附帶任何保證。原始碼：github.com/Night114514/dnscrypt-proxy-root。授權全文和第三方聲明在模組資料夾內。',
    },
    'zh-Hans': {
      states: {
        loading: ['正在读取', '状态', ''],
        noBridge: ['没有', 'Root 权限', '请在 KernelSU、APatch 或 BakaSU 管理器内打开这个页面'],
        unreadable: ['状态', '未知', '模块没有响应'],
        healthy: ['DNS', '已受保护', '整部手机的普通 DNS 都会先加密再发送'],
        healthyUpstream: ['服务', '运行中', '只处理另一个 App 转交的查询，其他 DNS 不受保护'],
        degraded: ['连不上', '网络', '上次检查时连不上解析器，恢复联网后会自动继续'],
        starting: ['正在启动', '', 'DNS 可以使用，但暂时未受保护'],
        stopping: ['正在停止', '', '手机会改回原来的 DNS'],
        ipv6_dns_blocked: ['DNS', '已中断', '这个网络只提供 IPv6 DNS，而严格模式会阻止它。可以换网络，或改用仅上游，但 DNS 将不受保护。'],
        policy_fault: ['DNS', '未受保护', '防火墙规则或私人 DNS 设置与当前模式不符，请重启服务'],
        local_fault: ['DNS', '没有响应', 'dnscrypt-proxy 正在运行，但没有响应，请重启服务'],
        stopped: ['DNS', '未受保护', '服务已停止，手机正在使用原来的 DNS'],
        failed: ['服务', '启动失败', ''],
        shutdown: ['模块', '已停用', '模块已在管理器停用或移除，重启手机后生效'],
        config_fault: ['DNS 模式', '无法读取', '已保存的模式损坏。删除模块文件夹内的 state/dns-mode.state，就会回到严格模式。'],
      },
      'reason.binary_unavailable': '没有 dnscrypt-proxy，而且下载失败',
      'reason.source_cache_unavailable': '无法下载解析器列表',
      'reason.config_error': 'dnscrypt-proxy 不接受当前的配置文件',
      'reason.process_exit': 'dnscrypt-proxy 在启动期间退出了',
      'reason.listener_timeout': 'dnscrypt-proxy 没有在限时内响应',
      'reason.policy_install_failed': '无法更改防火墙规则或私人 DNS 设置',
      'reason.cleanup_failed': '无法移除上次留下的规则',
      'reason.unknown': '原因不明',
      originalDns: '{reason}，手机正在使用原来的 DNS', unclearDns: '{reason}，DNS 可能无法使用',
      pending: '设置已保存，重启服务后生效',
      start: '启动', retry: '重试', stop: '停止', restart: '重启', useUpstream: '改用仅上游', viewLogs: '查看日志', viewConfiguration: '查看配置', refresh: '刷新',
      'failed.start': '无法启动服务', 'failed.restart': '无法重启服务', 'failed.stop': '无法停止服务',
      'failed.mode': '没有更改 DNS 模式', 'failed.read': '无法读取', 'failed.subscriptions': '没有保存订阅',
      'failed.update': '更新失败', 'failed.check': '检查失败', 'failed.resolvers': '没有更改解析器', 'failed.save': '没有保存',
      busy: '模块正在处理其他操作，请稍后再试', firewallBusy: '其他程序正在使用防火墙，所以服务继续运行，请稍后再试',
      'failed.savedOnly': '已保存，但服务无法重启', 'failed.export': '导出失败', 'failed.import': '没有恢复备份',
      modeStrict: '由本模块处理整部手机的 DNS', modeUpstream: '由另一个 App 负责，再把查询转交到 127.0.0.1:5354',
      readingIdle: '每小时的查询，按住图表看详情', reading: '{hour} 时：查询 {queries} 次，屏蔽 {blocked} 次', readingLater: '{hour} 时还没到',
      chartLabel: '每小时的 DNS 查询，共 {queries} 次，屏蔽 {blocked} 次', noQueries: '还没有查询记录', loggingOff: '查询记录已关闭，所以没有统计',
      loggingUnsupported: '统计只支持 ../data 文件夹内的 TSV 格式查询记录', since: '从 {time} 开始的记录', noneBlocked: '没有屏蔽任何域名', noneQueried: '没有查询',
      running: 'PID {pid}，监听 127.0.0.1:5354', runningDeaf: 'PID {pid}，没有监听', notRunning: '没有运行', loading: '正在读取…',
      'fact.user': '运行身份（UID）', 'fact.firewall': '防火墙规则', 'fact.upstream': '与解析器的连接', 'fact.failure': '上次启动失败', 'fact.manager': '管理器', 'fact.file': '配置文件', 'fact.module': '模块版本',
      'firewall.strict': '齐全', 'firewall.absent': '没有', 'firewall.fault': '不齐全', 'firewall.residue': '有残留', 'firewall.off': '未生效', 'firewall.unknown': '未知',
      'upstream.online': '正常', 'upstream.offline': '连不上', 'upstream.unknown': '还没检查', none: '没有', unknown: '未知',
      automaticResolvers: '由 dnscrypt-proxy 自动选择', moreResolvers: '{names} 等 {count} 个', separator: '、',
      rules: '{count} 条规则', notDownloaded: '还没下载', switchedOff: '已停用', subscriptionOff: '已停用，更新前仍有 {rules}', addSubscription: '添加订阅',
      noSubscriptions: '还没有订阅。添加列表的网址，就可以屏蔽广告和跟踪域名。', brokenSubscriptions: '已保存的订阅损坏。添加新的订阅会取代它。',
      subscriptionsPending: '改动会在更新订阅后生效', lastUpdate: '上次更新：{date}', updating: '正在下载并应用，可能需要一分钟',
      updated: '已更新，订阅共有 {rules}', skipped: '跳过了 {count} 行不支持的内容', notUpdated: '没有更新订阅',
      wrongUrl: '这不是 HTTPS 网址：{url}', noUrl: '请输入至少一个网址', knownUrl: '这些订阅已经存在',
      helpBlockedNames: '每行一个域名，它的子域名也会屏蔽。“#”开头的是注释。订阅的规则不会在这里显示。',
      helpAllowedNames: '每行一个域名。这些域名和子域名不会被屏蔽，即使订阅内有它们。',
      helpBlockedIps: '每行一个 IP。响应内有这些 IP 的查询会被屏蔽。结尾可以用 *，例如 192.168.*',
      helpAllowedIps: '每行一个 IP。这些 IP 即使在屏蔽列表内也会放行。',
      helpConfiguration: '保存前会由 dnscrypt-proxy 检查，有错误就不会更改任何内容',
      unsaved: '还没保存', savedPending: '已保存，重启服务后生效', savedStopped: '已保存，下次启动时生效', savedApplied: '已保存并应用', saving: '正在保存…', applying: '正在应用，需要几秒',
      latency: '{count} 毫秒', noLatency: '没有数据', latencyNote: '由 dnscrypt-proxy 在启动时测得', applied: '已应用', invalidNames: '只能使用英文字母、数字、句点、连字符和逗号',
      upToDate: '已是最新版本', available: '有新版本 {version}', installUpdate: '更新到 {version}', installBinary: '下载并安装', notInstalled: '未安装', lastCheckFailed: '上次检查或更新失败', notChecked: '还没检查更新', checkedAt: '{state}（{time}）', installing: '正在下载和测试，可能需要一分钟',
      exported: '已保存到“下载”：{name}', restored: '已恢复，重启服务后生效', restoredStopped: '已恢复，下次启动时生效', notABackup: '这不是本模块的备份文件', restoring: '正在检查和恢复…',
      noLogs: '没有记录',
      sampleGood: '4 个查询都经过本模块', samplePartial: '4 个查询之中，只有 {matched} 个经过本模块', sampleNone: '4 个查询都没有经过本模块',
      sampleNotApplicable: '不适用：仅上游模式不会处理整部手机的 DNS', sampleOff: '查询记录已关闭，无法检查', sampleError: '无法检查（{reason}）',
      byModule: '本模块', byOther: '9.9.9.9', noAnswer: '没有结果', wholeOutput: '完整输出',
      policyAffected: '严格模式会把第二个查询也转到本模块，所以这不是绕过本模块的测试', directDestination: '第二个查询没有转到本模块。结果只代表这一次查询。',
      protocols: '可用的协议', relays: '匿名中继', yes: '有', no: '没有', answer: '响应', activeResolvers: '可用的解析器', 'quality.good': '正常', 'quality.degraded': '没有响应', 'quality.disconnected': '服务已停止',
      overview: '概览', lists: '列表', statistics: '统计', settings: '设置', pages: '页面', back: '返回', close: '关闭', cancel: '取消', add: '添加', delete: '删除', all: '全部', period: '时段',
      today: '今天', blocked: '已屏蔽', queries: 'DNS 查询', blockRate: '屏蔽比率', uniqueDomains: '不同域名', topBlocked: '屏蔽最多', topQueried: '查询最多',
      mode: 'DNS 模式', strict: '严格', upstreamOnly: '仅上游', service: '服务', resolvers: '解析器', process: '运行信息',
      subscriptions: '屏蔽列表订阅', updateSubscriptions: '更新订阅', addresses: 'HTTPS 网址，每行一个', addSubscriptionText: '支持 hosts 文件、Adblock 域名规则（||example.com^）和纯域名列表，其他规则会跳过',
      ownRules: '自定义规则', blockedNames: '屏蔽的域名', allowedNames: '允许的域名', blockedIps: '屏蔽的 IP', allowedIps: '允许的 IP',
      resolversRow: '由谁回答你的 DNS 查询', configuration: '配置文件', maintenance: '维护', updates: '更新', updatesRow: 'dnscrypt-proxy 的版本', backup: '备份与恢复', backupRow: '配置文件、列表和订阅', logs: '日志', logsRow: '服务的运行记录', diagnostics: '诊断', diagnosticsRow: '测试 DNS 是否正常',
      interface: '界面', appearance: '外观', automatic: '自动', light: '浅色', dark: '深色', language: '语言', about: '关于',
      inUse: '当前使用', choose: '选择', fastest: '最快', fastestText: '精选的低延迟解析器，偏向不过滤内容：Cloudflare、Google 和 NextDNS', privacy: '隐私', privacyText: '所有声明不记录日志并支持 DNSSEC 的 DNSCrypt 解析器，经匿名中继连接', family: '家庭', familyText: '精选的解析器，会过滤成人内容：Cloudflare、AdGuard 和 CleanBrowsing', custom: '自定义', customText: '公开 DNSCrypt 解析器列表内的名称', resolverNames: '解析器名称，以逗号分隔', apply: '应用',
      revert: '放弃我的改动', saveOnly: '只保存', saveApply: '保存并应用',
      checkUpdate: '检查更新', updatesText: '每次开机后也会自动检查和更新，每 24 小时最多一次。如果新版本无法启动，会恢复旧版本。',
      export: '导出', exportText: '一个文件，包括配置文件、四份自定义列表和订阅，不包括 DNS 模式', exportButton: '保存备份', import: '恢复', importText: '先检查整份文件，通过后才开始更改。如果失败，一切保持原状。', importButton: '选择备份文件', restoreTitle: '恢复这份备份？', restoreText: '现有的配置文件、列表和订阅会被取代，还没保存的内容也会消失', restoreButton: '恢复', revertTitle: '放弃改动？', revertText: '内容会回到上次保存的样子', revertButton: '放弃',
      exportLogs: '导出日志', control: '控制', lines: '行数', autoRefresh: '自动刷新',
      sample: 'DNS 有没有经过本模块？', sampleText: '查询四个随机域名，再看本模块有没有收到。不能证明所有 App 都使用它，因为有些 App 自带 DNS。', sampleButton: '检查', compare: '比较结果', compareText: '向本模块和 9.9.9.9 查询同一个域名', domain: '域名', compareButton: '比较', connection: '连接', connectionText: '可以使用哪些协议，以及本模块现在有没有响应',
      license: '许可', licenseText: '© 2026 Night114514。本模块是自由软件，以 GNU AGPL 第 3 版或更高版本授权，不提供任何担保。源代码：github.com/Night114514/dnscrypt-proxy-root。许可证全文和第三方声明在模块文件夹内。',
    },
  };

  // ---------------------------------------------------------------- Small helpers

  const on = (id, type, listener) => byId(id).addEventListener(type, listener);
  const preference = {
    get(key) { try { return window.localStorage.getItem(key) || ''; } catch (_) { return ''; } },
    set(key, value) { try { window.localStorage.setItem(key, value); } catch (_) { /* works without */ } },
  };
  let language = 'en';

  function t(key, values = {}) {
    return (texts[language][key] || texts.en[key] || key).replace(/\{(\w+)\}/g, (_, name) => values[name]);
  }
  const number = (value) => Number(value).toLocaleString(language);
  const percent = (value) => `${Number(value).toLocaleString(language, {maximumFractionDigits: 1})}%`;
  const counted = (key, count) => t(count === 1 && texts[language][`${key}.one`] ? `${key}.one` : key, {count: number(count)});

  // What went wrong, in the words of the backend unless another attempt is enough. Some of its answers are JSON.
  function reason(error) {
    const text = String((error && error.message) || error).trim().replace(/\n{2,}/g, '\n');
    if (text.startsWith('Another dnscrypt-proxy control operation is ')) return t('busy');
    if (text.startsWith('The firewall is busy')) return t('firewallBusy');
    const mistake = /^dnscrypt-proxy rejected .*\n([^]+)/.exec(text); // what is wrong in a configuration
    if (mistake) return mistake[1];
    try { return JSON.parse(text).error || text; } catch (_) { return text; }
  }
  const failure = (key, error) => `${t(key)}\n${reason(error)}`;

  function element(tag, text, className) {
    const node = document.createElement(tag);
    if (text !== undefined) node.textContent = text;
    if (className) node.className = className;
    return node;
  }

  function icon(name) {
    const svg = document.createElementNS('http://www.w3.org/2000/svg', 'svg');
    const use = document.createElementNS('http://www.w3.org/2000/svg', 'use');
    svg.setAttribute('class', 'i');
    use.setAttribute('href', `#${name}`);
    svg.append(use);
    return svg;
  }

  // The same text or elements again would end a selection and be read aloud again.
  function setText(node, text) {
    if (node.textContent !== text) node.textContent = text;
  }
  const drawn = new Map();
  function isNew(id, ...content) {
    const key = JSON.stringify([language, ...content]);
    if (drawn.get(id) === key) return false;
    drawn.set(id, key);
    return true;
  }

  const facts = (rows) => rows.map(([name, value]) => {
    const row = element('div');
    row.append(element('dt', name), element('dd', value));
    return row;
  });
  function showFacts(id, rows) {
    if (isNew(id, rows)) byId(id).replaceChildren(...facts(rows));
  }

  // A result stays below its button until the next one, in the language of the page.
  const results = {};
  function showResult(id, text, tone = '') {
    const node = byId(id);
    results[id] = [text, tone];
    node.dataset.tone = tone;
    setText(node, text ? text() : '');
  }
  const showFailure = (id, key, error) => showResult(id, () => failure(key, error), 'bad');

  let toastTimer = 0;
  function toast(text) {
    const node = byId('toast');
    node.textContent = text;
    node.classList.add('on');
    window.clearTimeout(toastTimer);
    toastTimer = window.setTimeout(() => node.classList.remove('on'), 5000);
  }

  // ------------------------------------------------------- What is known, and actions

  const state = {
    status: null, statusError: null, stats: {}, statsError: {}, statsTime: 0,
    names: null, preset: '', latency: {}, lists: null, listsError: null, updateError: null, logs: '',
    working: '', // the action that runs now
  };
  const available = () => Boolean(bridge && bridge.available());
  const running = () => Boolean(state.status && state.status.running);
  // Without a running service, everything that is saved counts as pending.
  const pending = () => running() && state.status.config_apply_state === 'pending';

  // One action at a time, like the backend. The button keeps the focus.
  async function run(key, operation) {
    if (state.working || !available()) return;
    const focused = document.activeElement;
    state.working = key;
    renderWorking();
    try {
      await operation();
    } finally {
      state.working = '';
      renderWorking();
      if (focused && focused.isConnected && document.activeElement === document.body) focused.focus({preventScroll: true});
    }
  }

  // For what may run beside an action, such as reading something again.
  async function spin(id, operation) {
    const button = byId(id);
    if (button.getAttribute('aria-busy')) return;
    button.setAttribute('aria-busy', 'true');
    try { await operation(); } finally { button.removeAttribute('aria-busy'); }
  }

  function notRead(error) {
    if (!available()) return texts[language].states.noBridge[2];
    return error ? failure('failed.read', error) : t('loading');
  }

  async function readStatus() {
    try {
      state.status = await bridge.status();
      state.statusError = null;
    } catch (error) {
      state.status = null;
      state.statusError = error;
    }
    renderStatus();
  }

  // For actions that depend on it: without an answer they must not go on.
  async function isRunning() {
    await readStatus();
    if (state.statusError) throw state.statusError;
    return running();
  }

  async function serviceAction(action) {
    let error = null;
    await run(action, async () => {
      await bridge.control(action).catch((caught) => { error = caught; });
      await readStatus();
    });
    // The first card explains a failed start by itself.
    if (error && viewName() !== 'failed') report(`failed.${action}`, error);
  }

  async function setMode(mode) {
    every('[name="mode"]').forEach((input) => { input.checked = input.value === mode; });
    await run('mode', async () => {
      await bridge.control('set-dns-mode', [mode]).catch((error) => report('failed.mode', error));
      await readStatus();
    });
  }

  // ------------------------------------------------------------- Overview: first card

  // Tone, shape, icon and buttons. The button with "!" is the one to press.
  const looks = {
    loading: ['busy', 'loading', 'question_mark', []],
    noBridge: ['off', 'circle', 'question_mark', []],
    unreadable: ['off', 'circle', 'question_mark', ['refresh!']],
    healthy: ['good', 'cookie12', 'verified_user', ['restart', 'stop']],
    healthyUpstream: ['quiet', 'cookie4', 'swap_horiz', ['restart', 'stop']],
    degraded: ['quiet', 'cookie7', 'wifi_off', ['restart', 'stop']],
    starting: ['busy', 'loading', 'verified_user', ['restart', 'stop']],
    stopping: ['busy', 'loading', 'power', ['restart', 'stop']],
    ipv6_dns_blocked: ['bad', 'softBurst', 'public_off', ['upstream!', 'stop']],
    policy_fault: ['bad', 'softBurst', 'priority_high', ['restart!', 'stop']],
    local_fault: ['bad', 'softBurst', 'priority_high', ['restart!', 'stop']],
    stopped: ['off', 'circle', 'power', ['start!']],
    failed: ['bad', 'softBurst', 'priority_high', ['retry!', 'logs']],
    shutdown: ['off', 'circle', 'power', []],
    config_fault: ['bad', 'softBurst', 'priority_high', ['logs']],
  };
  const heroButtons = {
    start: ['play_arrow', 'start', () => serviceAction('start')],
    retry: ['restart_alt', 'retry', () => serviceAction('start')],
    restart: ['restart_alt', 'restart', () => serviceAction('restart')],
    stop: ['stop', 'stop', () => serviceAction('stop')],
    upstream: ['swap_horiz', 'useUpstream', () => setMode('upstream_only')],
    logs: ['article', 'viewLogs', () => { window.location.hash = '#logs'; }],
    configuration: ['description', 'viewConfiguration', () => { window.location.hash = '#configuration'; }],
    refresh: ['refresh', 'refresh', () => refreshOverview()],
  };

  function viewName() {
    const {status} = state;
    if (!available()) return 'noBridge';
    if (state.working === 'stop') return 'stopping';
    if (state.working === 'start' || state.working === 'restart') return 'starting';
    if (running() && (state.working === 'apply' || state.working === 'resolvers')) return 'starting';
    if (!status) return state.statusError ? 'unreadable' : 'loading';
    const name = status.service_state;
    if (/^start_/.test(name)) return 'failed';
    // Only what the backend itself calls healthy may look protected.
    if (!looks[name] || (status.healthy === true) !== (name === 'healthy' || name === 'degraded')) return 'unreadable';
    return name === 'healthy' && status.dns_mode !== 'strict' ? 'healthyUpstream' : name;
  }

  function startFailure(name) {
    return texts.en[`reason.${name}`] ? t(`reason.${name}`) : `${t('reason.unknown')} (${name})`;
  }

  function renderHero() {
    const name = viewName();
    const [tone, outline, glyph, buttons] = looks[name];
    const [line1, line2, text] = texts[language].states[name];
    const waiting = pending() && ['healthy', 'healthyUpstream', 'degraded'].includes(name);
    const code = state.status ? state.status.start_failure : '';
    byId('hero').dataset.tone = tone;
    setText(byId('heroLine1'), line1);
    setText(byId('heroLine2'), line2);
    const failed = name === 'failed' && t(code === 'cleanup_failed' ? 'unclearDns' : 'originalDns', {reason: startFailure(code)});
    setText(byId('heroText'), waiting ? t('pending') : failed || text);
    byId('heroGlyph').setAttribute('href', `#${glyph}`);
    shape.go(outline);

    const shown = buttons.map((button) => (
      waiting && button === 'restart' ? 'restart!' : button === 'logs' && code === 'config_error' ? 'configuration' : button
    ));
    const disabled = Boolean(state.working) || name === 'starting';
    if (!isNew('heroActions', shown, disabled)) return;
    byId('heroActions').replaceChildren(...shown.map((button) => {
      const [glyphName, label, action] = heroButtons[button.replace('!', '')];
      const node = element('button', undefined, button.endsWith('!') ? 'main' : '');
      node.type = 'button';
      node.disabled = disabled;
      node.append(icon(glyphName), element('span', t(label)));
      node.addEventListener('click', action);
      return node;
    }));
  }

  // The shape springs from one outline to the next. While something starts it keeps
  // changing, like the loading indicator of Material 3 Expressive.
  const shape = (() => {
    const points = 144;
    // Corners, depth, sharpness and turn of each Material shape
    const outlines = {
      circle: [1, 0, 1], cookie4: [4, .272, 1.35, Math.PI / 4], cookie7: [7, .104, 1.4], cookie9: [9, .09, 1.35],
      cookie12: [12, .09, 1.15], sunny: [8, .15, .85], softBurst: [10, .218, .95],
    };
    const cycle = ['softBurst', 'cookie9', 'sunny', 'cookie4', 'oval', 'cookie7'];
    const calm = window.matchMedia('(prefers-reduced-motion: reduce)');
    let radii = [];
    let turn = 0;
    let current = '';
    let frame = 0;

    function outline(name) {
      return Array.from({length: points}, (_, index) => {
        const angle = index / points * Math.PI * 2;
        if (name === 'oval') return .64 / Math.hypot(.64 * Math.cos(angle + Math.PI / 4), Math.sin(angle + Math.PI / 4));
        const [corners, depth, sharpness, start = 0] = outlines[name];
        return 1 - depth * ((1 - Math.cos(corners * (angle - start))) / 2) ** sharpness;
      });
    }
    function draw() {
      const point = (index) => {
        const angle = index / points * Math.PI * 2 - Math.PI / 2 + turn;
        const radius = radii[(index + points) % points] * 62;
        return [Math.cos(angle) * radius, Math.sin(angle) * radius];
      };
      const middle = (a, b) => `${((a[0] + b[0]) / 2).toFixed(2)} ${((a[1] + b[1]) / 2).toFixed(2)}`;
      let path = `M${middle(point(-1), point(0))}`;
      for (let index = 0; index < points; index += 1) {
        const corner = point(index);
        path += `Q${corner[0].toFixed(2)} ${corner[1].toFixed(2)} ${middle(corner, point(index + 1))}`;
      }
      byId('heroShape').setAttribute('d', `${path}Z`);
    }
    function spring(damping, stiffness, seconds) {
      const speed = Math.sqrt(stiffness);
      const swing = speed * Math.sqrt(1 - damping * damping);
      return 1 - Math.exp(-damping * speed * seconds)
        * (Math.cos(swing * seconds) + damping * speed / swing * Math.sin(swing * seconds));
    }
    function change(name, angle, damping, then) {
      window.cancelAnimationFrame(frame);
      const from = radii.slice();
      const to = outline(name);
      const start = turn;
      let began = 0;
      const step = (time) => {
        began = began || time;
        const seconds = (time - began) / 1000;
        const progress = seconds < .65 ? spring(damping, 200, seconds) : 1;
        radii = to.map((radius, index) => from[index] + (radius - from[index]) * progress);
        turn = start + angle * progress;
        draw();
        if (progress !== 1) frame = window.requestAnimationFrame(step);
        else if (then) then();
      };
      frame = window.requestAnimationFrame(step);
    }
    function load(index) {
      change(cycle[index % cycle.length], Math.PI * .7, .6, () => load(index + 1));
    }

    return {
      go(name) {
        if (name === current) return;
        const first = !current;
        current = name;
        window.cancelAnimationFrame(frame);
        if (first || calm.matches) {
          radii = outline(name === 'loading' ? 'softBurst' : name);
          turn = 0;
          draw();
          if (name === 'loading' && !calm.matches) load(1);
        } else if (name === 'loading') {
          load(0);
        } else {
          turn %= Math.PI * 2;
          change(name, Math.PI * 2 - turn, .8);
        }
      },
    };
  })();

  // ------------------------------------------------------------ Overview: other cards

  function renderStatus() {
    const {status} = state;
    renderHero();
    byId('overviewDetails').hidden = !available();
    byId('refreshButton').hidden = !available();
    renderWorking();
    if (!status) return;

    const mode = status.dns_mode;
    every('[name="mode"]').forEach((input) => { input.checked = input.value === mode; });
    setText(byId('modeHelp'), mode === 'strict' ? t('modeStrict') : mode === 'upstream_only' ? t('modeUpstream') : '');

    const installed = status.version !== 'none';
    setText(byId('versionLine'), installed ? `dnscrypt-proxy ${status.version}` : 'dnscrypt-proxy');
    setText(byId('updateSummary'), updateText());
    setText(byId('processLine'), !status.running ? t('notRunning') : t(status.listener ? 'running' : 'runningDeaf', {pid: status.pid}));
    const firewall = !status.running && status.firewall === 'fault' ? 'off' : status.firewall;
    showFacts('processFacts', [
      [t('fact.user'), status.uid || t('none')],
      [t('fact.firewall'), t(`firewall.${firewall}`)],
      [t('fact.upstream'), t(`upstream.${status.running ? status.upstream : 'unknown'}`)],
      [t('fact.failure'), status.start_failure === 'none' ? t('none') : startFailure(status.start_failure)],
      [t('fact.manager'), status.manager],
      [t('fact.file'), status.config],
    ]);

    setText(byId('moduleVersion'), status.module_version);
    showFacts('aboutFacts', [[t('fact.module'), status.module_version], ['dnscrypt-proxy', installed ? status.version : t('notInstalled')]]);
    renderUpdates();
  }

  function renderNames() {
    const {names} = state;
    if (!names) return;
    const first = names.slice(0, 2).join(t('separator'));
    setText(byId('resolversSummary'), !names.length ? t('automaticResolvers')
      : names.length > 3 ? t('moreResolvers', {names: first, count: number(names.length - (language === 'en' ? 2 : 0))})
        : names.join(t('separator')));
  }

  async function readNames() {
    try {
      state.names = (await bridge.control('list-resolvers')).trim().split(/\s+/).filter(Boolean);
    } catch (_) {
      state.names = null;
    }
    renderNames();
  }

  // Reads what the overview shows: the status each time, the rest when it may be old.
  async function readOverview(all) {
    await readStatus();
    if (all || Date.now() - state.statsTime > 60_000) await readStats('today');
    if (all || !state.names) await readNames();
  }

  async function refreshOverview() {
    await spin('refreshButton', () => readOverview(true));
    if (state.statusError) report('failed.read', state.statusError);
  }

  let pollTimer = 0;
  async function poll() {
    window.clearTimeout(pollTimer);
    if (route.page !== 'overview' || !available()) return;
    if (!document.hidden && !state.working) await readOverview(false);
    window.clearTimeout(pollTimer);
    pollTimer = window.setTimeout(poll, viewName() === 'starting' ? 2000 : 15_000);
  }

  // ------------------------------------------------------------------- Statistics

  const range = () => every('[name="range"]').find((input) => input.checked).value;

  async function readStats(name) {
    try {
      state.stats[name] = JSON.parse(await bridge.control('query-stats', [name]));
      state.statsError[name] = null;
      if (name === 'today') state.statsTime = Date.now();
    } catch (error) {
      state.stats[name] = null;
      state.statsError[name] = error;
    }
    renderStats();
  }

  function chartNote(name) {
    const stats = state.stats[name];
    if (!stats) return notRead(state.statsError[name]);
    if (stats.logging !== 'on') return t(stats.logging === 'off' ? 'loggingOff' : 'loggingUnsupported');
    return t(stats.totalQueries ? 'readingIdle' : 'noQueries');
  }

  // One column per hour; the blocked part of it grows from the bottom.
  function renderChart(id, name) {
    const stats = state.stats[name];
    const chart = byId(`${id}Chart`);
    const hours = stats && stats.timeline.length ? stats.timeline : Array.from({length: 24}, () => ({queries: 0, blocked: 0}));
    const last = !stats ? -1 : name === 'today' ? new Date().getHours() : 23;
    if (!isNew(chart.id, name, stats, last, chartNote(name))) return;
    const highest = Math.max(1, ...hours.map((hour) => hour.queries));
    chart.hidden = Boolean(stats && stats.logging !== 'on');
    chart.replaceChildren(...hours.map((hour, index) => {
      const column = element('div', undefined, index > last ? 'later' : '');
      const all = element('span');
      all.style.height = `${hour.queries / highest * 100}%`;
      if (hour.blocked / highest > .04) { // a smaller part would only be a stray line
        const blocked = element('i');
        blocked.style.height = `${hour.blocked / hour.queries * 100}%`;
        all.append(blocked);
      }
      column.append(all);
      return column;
    }));
    chart.setAttribute('aria-label', t('chartLabel', {queries: number(stats ? stats.totalQueries : 0), blocked: number(stats ? stats.blockedCount : 0)}));
    setText(byId(`${id}Reading`), chartNote(name));
  }

  function bindChart(id, name) {
    const chart = byId(`${id}Chart`);
    const mark = (marked) => Array.from(chart.children).forEach((column, index) => column.classList.toggle('on', index === marked));
    const pick = (event) => {
      const stats = state.stats[name()];
      if (!stats || !stats.totalQueries || (event.type === 'pointermove' && event.pointerType !== 'mouse' && !event.buttons)) return;
      const box = chart.getBoundingClientRect();
      const index = Math.min(23, Math.max(0, Math.floor((event.clientX - box.left) / box.width * 24)));
      const later = name() === 'today' && index > new Date().getHours();
      const hour = stats.timeline[index];
      mark(later ? -1 : index);
      setText(byId(`${id}Reading`), later ? t('readingLater', {hour: index})
        : t('reading', {hour: index, queries: number(hour.queries), blocked: number(hour.blocked)}));
    };
    const leave = () => { mark(-1); setText(byId(`${id}Reading`), chartNote(name())); };
    ['pointerdown', 'pointermove'].forEach((type) => chart.addEventListener(type, pick));
    ['pointerup', 'pointercancel', 'pointerleave'].forEach((type) => chart.addEventListener(type, leave));
  }

  function renderRanks(id, rows, empty) {
    if (!isNew(id, rows, empty)) return;
    byId(id).replaceChildren(...(rows.length ? rows.map(({domain, count}) => {
      const item = element('li');
      const line = element('p');
      const bar = element('div', undefined, 'bar');
      const part = element('i');
      line.append(element('span', domain), element('b', number(count)));
      part.style.width = `${count / rows[0].count * 100}%`;
      bar.append(part);
      item.append(line, bar);
      return item;
    }) : [element('li', empty, 'none')]));
  }

  function renderStats() {
    const {today} = state.stats;
    const known = (stats) => Boolean(stats) && stats.logging === 'on';
    const show = (id, stats, value) => setText(byId(id), known(stats) ? value(stats) : '–');
    show('todayBlocked', today, (stats) => number(stats.blockedCount));
    show('todayQueries', today, (stats) => number(stats.totalQueries));
    setText(byId('todayRate'), today && today.totalQueries ? percent(today.blockRate) : '');
    renderChart('today', 'today');

    const name = range();
    const stats = state.stats[name];
    show('statsBlocked', stats, () => number(stats.blockedCount));
    show('statsQueries', stats, () => number(stats.totalQueries));
    show('statsRate', stats, () => percent(stats.blockRate));
    show('statsUnique', stats, () => number(stats.uniqueDomains));
    setText(byId('statisticsSince'), stats && stats.since ? t('since', {time: stats.since.slice(0, 16)}) : '');
    renderChart('stats', name);
    renderRanks('topBlocked', stats ? stats.topBlocked : [], known(stats) ? t('noneBlocked') : '–');
    renderRanks('topQueried', stats ? stats.topDomains : [], known(stats) ? t('noneQueried') : '–');
  }

  // ------------------------------------------------------------------------ Lists

  let updateResult = null; // of the last update of the subscriptions
  let openUrl = '';
  let saves = 0;

  async function readLists() {
    let lists = null;
    let problem = null;
    try { lists = JSON.parse(await bridge.control('list-summary')); } catch (error) { problem = error; }
    if (saves) return; // a switch was faster, and the lists are read again after it is saved
    state.lists = lists;
    state.listsError = problem;
    renderLists();
  }

  // Whether the blocklist still differs from the subscriptions as they are now
  function needsUpdate() {
    const {lists} = state;
    return Boolean(lists && lists.subscriptions)
      && (lists.removed > 0 || lists.subscriptions.some(({enabled, rules}) => enabled === (rules === null)));
  }

  function subscriptionNames(items) {
    const short = ({url}) => {
      const [, host, owner, name] = url.match(/^https:\/\/([^/?#]+)(?:\/([^/?#]+)\/([^/?#]+))?/) || [url, url];
      return name && /^(raw\.githubusercontent|github|gitlab|codeberg)\./.test(host) ? `${owner}/${name}` : host;
    };
    const names = items.map(short);
    // Two lists from the same place also show their file name.
    return names.map((name, index) => (
      names.indexOf(name) === names.lastIndexOf(name) ? name : `${name} ${items[index].url.split(/[?#]/)[0].split('/').pop()}`
    ));
  }

  function subscriptionText({enabled, rules}) {
    if (enabled) return rules === null ? t('notDownloaded') : counted('rules', rules);
    return rules === null ? t('switchedOff') : t('subscriptionOff', {rules: counted('rules', rules)});
  }

  function subscriptionRow({url}, name) {
    const row = element('div', undefined, 'split');
    const button = element('button', undefined, 'row');
    const label = element('span');
    const toggle = element('input', undefined, 'switch');
    button.type = 'button';
    label.append(element('b', name), element('small'));
    button.append(label);
    button.addEventListener('click', () => {
      openUrl = url;
      setText(byId('subscriptionTitle'), name);
      setText(byId('subscriptionUrl'), url);
      setText(byId('subscriptionRules'), subscriptionText(state.lists.subscriptions.find((item) => item.url === url)));
      openDialog('subscription');
    });
    toggle.type = 'checkbox';
    toggle.setAttribute('role', 'switch');
    toggle.setAttribute('aria-label', name);
    toggle.addEventListener('change', () => {
      saveSubscriptions(state.lists.subscriptions.map((item) => (item.url === url ? {...item, enabled: toggle.checked} : item)));
    });
    row.append(button, toggle);
    return row;
  }

  function renderLists() {
    const {lists, listsError} = state;
    const items = (lists && lists.subscriptions) || [];
    const list = byId('subscriptionList');
    if (isNew('subscriptionList', items.map(({url}) => url), lists ? lists.subscriptions === null : notRead(listsError))) {
      const names = subscriptionNames(items);
      const rows = items.map((item, index) => subscriptionRow(item, names[index]));
      if (!items.length) rows.push(element('p', lists ? t(lists.subscriptions ? 'noSubscriptions' : 'brokenSubscriptions') : notRead(listsError), 'empty'));
      if (lists) {
        const add = element('button', undefined, 'row add');
        add.type = 'button';
        add.append(icon('add'), element('span', t('addSubscription')));
        add.addEventListener('click', () => openDialog('addSubscription'));
        rows.push(add);
      }
      list.replaceChildren(...rows);
    }
    items.forEach((item, index) => {
      const [button, toggle] = list.children[index].children;
      setText(button.querySelector('small'), subscriptionText(item));
      toggle.checked = item.enabled;
    });
    every('[data-count]').forEach((node) => {
      const kind = node.dataset.count;
      const file = kind === 'blocked-names' ? 'own-blocked-names' : kind;
      setText(node, file in drafts ? t('unsaved') : lists ? counted('rules', lists.own[kind]) : '–');
    });
    const hint = () => {
      if (state.working === 'subscriptions') return t('updating');
      if (needsUpdate()) return t('subscriptionsPending');
      return lists && lists.updated ? t('lastUpdate', {date: lists.updated}) : '';
    };
    showResult('subscriptionsResult', ...(updateResult && state.working !== 'subscriptions' ? updateResult : [hint]));
    renderWorking();
  }

  // Saves go to the backend in order, so the last one counts.
  async function saveSubscriptions(items) {
    state.lists = {...state.lists, subscriptions: items};
    updateResult = null;
    renderLists();
    saves += 1;
    let done = true;
    try {
      await bridge.control('save-subscriptions-b64', [bridge.encodeText(JSON.stringify(items.map(({url, enabled}) => ({url, enabled}))))]);
    } catch (error) {
      done = false;
      report('failed.subscriptions', error);
    }
    saves -= 1;
    if (!saves) await readLists();
    return done;
  }

  async function addSubscriptions() {
    const items = (state.lists && state.lists.subscriptions) || [];
    const field = byId('subscriptionUrls');
    const typed = field.value;
    const urls = Array.from(new Set(typed.split(/\s+/).filter(Boolean)));
    const wrong = urls.find((url) => !/^https:\/\/\w[\w:/.?=&%~+#@,-]*$/.test(url));
    const unknown = urls.filter((url) => !items.some((item) => item.url === url));
    const problem = !urls.length ? t('noUrl') : wrong ? t('wrongUrl', {url: wrong}) : !unknown.length ? t('knownUrl') : '';
    setText(byId('subscriptionUrlsProblem'), problem);
    if (problem) { field.focus(); return; }
    field.value = '';
    await closeDialog();
    const done = await saveSubscriptions([...items, ...unknown.map((url) => ({url, enabled: true, rules: null}))]);
    if (!done && !field.value) field.value = typed;
  }

  async function updateSubscriptions() {
    await run('subscriptions', async () => {
      renderLists();
      try {
        const output = await bridge.control('apply-subscriptions');
        const sum = (pattern) => Array.from(output.matchAll(pattern)).reduce((total, match) => total + Number(match[1]), 0);
        const rules = sum(/^Subscription \d+: (\d+) rules,/gm);
        const skipped = sum(/, (\d+) unsupported lines skipped\.$/gm);
        updateResult = [() => t('updated', {rules: counted('rules', rules)}) + (skipped ? `\n${counted('skipped', skipped)}` : '')];
      } catch (error) {
        updateResult = [() => failure('notUpdated', error), 'bad'];
      }
      await readStatus();
      await readLists();
    });
    renderLists();
  }

  // ------------------------------------------------- Editor for lists and configuration

  const files = {
    'own-blocked-names': ['blockedNames', 'helpBlockedNames'],
    'allowed-names': ['allowedNames', 'helpAllowedNames'],
    'blocked-ips': ['blockedIps', 'helpBlockedIps'],
    'allowed-ips': ['allowedIps', 'helpAllowedIps'],
    configuration: ['configuration', 'helpConfiguration'],
  };
  const saved = {}; // by file
  const drafts = {}; // typed but not saved yet, by file; they stay until the page is closed
  let editing = '';

  async function openFile(name) {
    const text = byId('editorText');
    editing = name;
    text.value = name in drafts ? drafts[name] : saved[name] || '';
    text.disabled = !(name in drafts);
    renderEditor();
    showResult('editorResult', () => t(name in drafts ? 'unsaved' : 'loading'));
    if (name in drafts) return;
    try {
      const content = await (name === 'configuration' ? bridge.control('get-config') : bridge.getList(name));
      if (editing !== name || name in drafts) return;
      if (text.value !== content) text.value = content;
      saved[name] = text.value;
      text.disabled = false;
      showResult('editorResult', null);
    } catch (error) {
      if (editing === name) showFailure('editorResult', 'failed.read', error);
    }
    renderWorking();
  }

  function renderEditor() {
    if (!editing) return;
    setText(byId('editorTitle'), t(files[editing][0]));
    setText(byId('editorHelp'), t(files[editing][1]));
    renderWorking();
  }

  function keepDraft() {
    const text = byId('editorText').value;
    if (text === saved[editing]) delete drafts[editing]; else drafts[editing] = text;
    showResult('editorResult', editing in drafts ? () => t('unsaved') : null);
    renderWorking();
  }

  async function save(apply) {
    const name = editing;
    const text = byId('editorText').value;
    const changed = name in drafts;
    await run(apply ? 'apply' : 'save', async () => {
      showResult('editorResult', () => t('saving'));
      let problem = 'failed.save';
      try {
        const active = await isRunning();
        const restart = apply && active;
        if (restart) showResult('editorResult', () => t('applying'));
        // A list is checked with the service and put back if that fails. The backend
        // refuses this while other changes wait.
        const together = restart && changed && name !== 'configuration' && !pending();
        if (changed) {
          if (name === 'configuration') await bridge.control('save-config-b64', [bridge.encodeText(text)]);
          else await bridge.saveList(name, text, together);
          saved[name] = text;
          if (drafts[name] === text) delete drafts[name];
          if (name === 'configuration') state.names = null;
        }
        if (restart && !together) {
          problem = changed ? 'failed.savedOnly' : 'failed.restart';
          await bridge.control('restart');
        }
        showResult('editorResult', () => t(restart ? 'savedApplied' : active ? 'savedPending' : 'savedStopped'));
      } catch (error) {
        showFailure('editorResult', problem, error);
      }
      await readStatus();
    });
  }

  function revert() {
    delete drafts[editing];
    byId('editorText').value = saved[editing] || '';
    showResult('editorResult', null);
    if (!(editing in saved)) openFile(editing);
    renderWorking();
  }

  // -------------------------------------------------------------------- Resolvers

  let choiceMade = false; // the user picked something that is not applied yet
  const choice = () => (every('[name="preset"]').find((input) => input.checked) || {value: ''}).value;
  const typedNames = () => byId('resolverNames').value.split(/[\s,，、]+/).filter(Boolean);

  function resolversChanged() {
    if (!state.names || !choice()) return false;
    return choice() !== state.preset || (choice() === 'custom' && typedNames().join() !== state.names.join());
  }

  async function readResolvers() {
    try {
      await readNames();
      state.preset = (await bridge.control('get-mode')).trim();
      renderResolvers();
      state.latency = {};
      JSON.parse(await bridge.control('ping-all')).forEach((item) => { state.latency[item.name] = item.latency_ms; });
    } catch (error) {
      showFailure('resolversResult', 'failed.read', error);
    }
    renderResolvers();
  }

  function renderResolvers() {
    const {names, latency} = state;
    if (!names) return;
    const measured = names.some((name) => latency[name] >= 0);
    if (isNew('resolverList', names, latency)) {
      byId('resolverList').replaceChildren(...(names.length ? names.map((name) => {
        const item = element('li');
        const line = element('p');
        line.append(element('span', name));
        if (name in latency) line.append(element('b', latency[name] >= 0 ? t('latency', {count: number(latency[name])}) : t('noLatency')));
        item.append(line);
        return item;
      }) : [element('li', t('automaticResolvers'), 'none')]));
    }
    setText(byId('resolverNote'), measured ? t('latencyNote') : '');
    if (!choiceMade) {
      every('[name="preset"]').forEach((input) => { input.checked = input.value === state.preset; });
      byId('resolverNames').value = names.join(', ');
    }
    byId('resolverNamesField').hidden = choice() !== 'custom';
    renderWorking();
  }

  async function applyResolvers() {
    const wanted = choice();
    const names = typedNames();
    if (wanted === 'custom' && !(names.length && names.every((name) => /^[\w.-]+$/.test(name)))) {
      showResult('resolversResult', () => t('invalidNames'), 'bad');
      return;
    }
    await run('resolvers', async () => {
      let problem = 'failed.resolvers';
      showResult('resolversResult', () => t('applying'));
      try {
        const restart = await isRunning();
        if (wanted === 'custom') {
          await bridge.control('set-resolvers', [names.join(',')]);
          problem = 'failed.savedOnly';
          if (restart) await bridge.control('restart');
        } else {
          await bridge.control('quick-mode', [wanted]); // restarts the service by itself
        }
        choiceMade = false;
        showResult('resolversResult', () => t(restart ? 'applied' : 'savedStopped'));
      } catch (error) {
        showFailure('resolversResult', problem, error);
      }
      await readStatus();
      await readResolvers();
    });
    // The service is still measuring some of them when it has started.
    window.setTimeout(() => { if (route.page === 'resolvers' && !state.working) readResolvers(); }, 5000);
  }

  // ---------------------------------------------------------------------- Updates

  // "Latest upstream version is 2.1.18; installed version is 2.1.17."
  function latestVersion() {
    const match = state.status && /^Latest upstream version is ([\w.-]+);/.exec(state.status.update_message);
    return match ? match[1] : '';
  }
  const updatable = () => Boolean(state.status)
    && (state.status.version === 'none' || (Boolean(latestVersion()) && latestVersion() !== state.status.version));

  function updateText() {
    const {version, update_state: last} = state.status;
    if (version === 'none') return t('notInstalled');
    if (last === 'error') return t('lastCheckFailed');
    if (last !== 'checked' && last !== 'up_to_date' && last !== 'updated') return t('notChecked');
    return updatable() ? t('available', {version: latestVersion()}) : t('upToDate');
  }

  function renderUpdates() {
    const {status} = state;
    if (!status) return;
    const time = (status.update_time || '').slice(0, 16);
    let text = time ? t('checkedAt', {state: updateText(), time}) : updateText();
    if (status.update_state === 'error') text += `\n${status.update_message}`;
    if (state.updateError) text = state.updateError();
    if (state.working === 'update') text = t('installing');
    byId('updateState').dataset.tone = state.working !== 'update' && (state.updateError || status.update_state === 'error') ? 'bad' : '';
    setText(byId('installedVersion'), status.version === 'none' ? '–' : status.version);
    setText(byId('updateState'), text);
    byId('installUpdateButton').hidden = !updatable();
    setText(byId('installUpdateLabel'), status.version === 'none' ? t('installBinary') : t('installUpdate', {version: latestVersion()}));
  }

  async function updateAction(action, key, problem) {
    await run(key, async () => {
      state.updateError = null;
      renderUpdates();
      await bridge.control(action).catch((error) => { state.updateError = () => failure(problem, error); });
      await readStatus();
    });
    renderUpdates();
  }

  // ----------------------------------------------------------------------- Backup

  let backup = null; // the chosen file
  let restored = false;

  // The manager saves the file in the Download folder of the phone.
  function download(name, content, type) {
    const link = document.createElement('a');
    link.href = window.URL.createObjectURL(new window.Blob([content], {type}));
    link.download = name;
    link.click();
    window.setTimeout(() => window.URL.revokeObjectURL(link.href), 1000);
  }

  // For file names: 20270102-123456, in the time zone of the phone
  function timestamp() {
    const now = new Date();
    return new Date(now - now.getTimezoneOffset() * 60_000).toISOString().slice(0, 19).replace(/[-:]/g, '').replace('T', '-');
  }

  function readFile(file) {
    if (typeof file.text === 'function') return file.text();
    return new Promise((resolve, reject) => {
      const reader = new window.FileReader();
      reader.onload = () => resolve(String(reader.result));
      reader.onerror = () => reject(reader.error);
      reader.readAsText(file, 'UTF-8');
    });
  }

  async function exportBackup() {
    await run('export', async () => {
      try {
        const content = await bridge.control('export-config');
        if (!JSON.parse(content).version) throw new Error(content);
        const name = `dnscrypt-proxy-root-backup-${timestamp()}.json`;
        download(name, content, 'application/json');
        showResult('backupResult', () => t('exported', {name}));
      } catch (error) {
        showFailure('backupResult', 'failed.export', error);
      }
    });
  }

  async function chooseBackup() {
    const input = byId('importFile');
    const file = input.files && input.files[0];
    if (!file) return;
    input.value = ''; // so that the same file can be chosen again
    try {
      const content = await readFile(file);
      const {version} = JSON.parse(content);
      if (version !== 1 && version !== 2) throw new Error('unknown version');
      backup = content;
    } catch (_) {
      showResult('backupResult', () => t('notABackup'), 'bad');
      return;
    }
    ask('restore', file.name, restoreBackup);
  }

  async function restoreBackup() {
    await run('import', async () => {
      showResult('backupResult', () => t('restoring'));
      try {
        await bridge.control('import-config-b64', [bridge.encodeText(backup)]);
        restored = true;
        Object.keys(drafts).forEach((name) => delete drafts[name]);
        choiceMade = false;
        state.names = null;
        updateResult = null;
        await readStatus();
        const stopped = state.status && !running();
        showResult('backupResult', () => t(stopped ? 'restoredStopped' : 'restored'));
      } catch (error) {
        showFailure('backupResult', 'failed.import', error);
      }
      backup = null;
    });
  }

  async function restartAfterRestore() {
    await serviceAction('restart');
    if (pending()) return;
    restored = false;
    showResult('backupResult', () => t(viewName() === 'failed' ? 'failed.restart' : 'applied'));
    renderWorking();
  }

  // ------------------------------------------------------------------------- Logs

  let logsTimer = 0;

  function renderLogs(toEnd) {
    const node = byId('logsResult');
    const chosen = every('[name="log"]').find((input) => input.checked).value;
    const parts = state.logs.split(/^===== (\w+)\.log =====\n/m);
    const index = parts.findIndex((part, position) => position % 2 === 1 && part === chosen);
    const text = (parts.length === 1 ? state.logs : index < 0 ? '' : parts[index + 1]) || t('noLogs');
    const atEnd = toEnd || node.scrollHeight - node.scrollTop - node.clientHeight < 40;
    setText(node, text);
    if (atEnd) node.scrollTop = node.scrollHeight;
  }

  async function readLogs(toEnd) {
    try {
      state.logs = await bridge.control('logs', [byId('logLines').value]);
    } catch (error) {
      state.logs = reason(error);
    }
    renderLogs(toEnd === true);
  }

  // Reads the logs when their page opens. While the switch is on and the page is open and
  // visible, reads them again 5 seconds after the last time.
  async function followLogs(opened) {
    if (route.page !== 'logs') return;
    if (!document.hidden) await readLogs(opened);
    window.clearTimeout(logsTimer);
    if (byId('logsAutoRefresh').checked) logsTimer = window.setTimeout(followLogs, 5000);
  }

  async function exportLogs() {
    try {
      // The status would wait for an action that runs, and the logs must not.
      const status = state.working ? state.status : await bridge.status().catch((error) => ({error: reason(error)}));
      const logs = await bridge.control('logs', ['2000']);
      const name = `dnscrypt-proxy-root-logs-${timestamp()}.txt`;
      download(name, `===== status =====\n${JSON.stringify(status, null, 2)}\n${logs}`, 'text/plain');
      toast(t('exported', {name}));
    } catch (error) {
      report('failed.export', error);
    }
  }

  // ----------------------------------------------------------------- Diagnostics

  const diagnoses = {}; // the answers of the backend, by test

  // Addresses in the output of "dnscrypt-proxy -resolve", nslookup or dig
  function addresses(output) {
    const lines = output.split('|').map((line) => line.trim());
    const own = lines.filter((line) => /^IPv[46] addresses\s*:/.test(line)).map((line) => line.replace(/^[^:]*:/, ''));
    const name = lines.findIndex((line) => /^Name:/.test(line));
    const answer = own.length ? own
      : name < 0 ? lines.filter((line) => /^[\da-f.:]+$/i.test(line))
        : lines.slice(name + 1).map((line) => line.replace(/^Address[^:]*:/, ''));
    const found = answer.join(' ').match(/\b\d{1,3}(?:\.\d{1,3}){3}\b|[0-9a-f]{1,4}:[0-9a-f:]*:[0-9a-f]*/gi) || [];
    return found.slice(0, 4).join(', ');
  }

  const diagnosis = {
    sample({status, matched, reason: code}) {
      if (status === 'protected') return ['good', t('sampleGood')];
      if (status === 'partial') return ['bad', t('samplePartial', {matched})];
      if (status === 'leaking') return ['bad', t('sampleNone')];
      if (status === 'not_applicable') return ['', t('sampleNotApplicable')];
      return ['', code === 'query_log_disabled' ? t('sampleOff') : t('sampleError', {reason: code})];
    },
    compare(data) {
      const own = addresses(data.result);
      return [own ? '' : 'bad', t(data.comparison_scope === 'policy_affected' ? 'policyAffected' : 'directDestination'), [
        [t('byModule'), own ? `${own} (${t('latency', {count: number(data.latency_ms)})})` : t('noAnswer')],
        [t('byOther'), addresses(data.direct) || t('noAnswer')],
      ]];
    },
    connection(data) {
      const protocols = [['dnscrypt', 'DNSCrypt'], ['doh', 'DoH'], ['odoh', 'ODoH']].filter(([key]) => data[key]).map(([, name]) => name);
      return [{good: 'good', degraded: 'bad'}[data.quality] || '', '', [
        [t('answer'), t(`quality.${data.quality}`)],
        [t('activeResolvers'), number(data.active_resolvers)],
        [t('protocols'), protocols.join(t('separator')) || t('none')],
        [t('relays'), t(data.anonymized ? 'yes' : 'no')],
      ]];
    },
  };

  function renderDiagnosis(test) {
    const box = byId(`${test}Result`);
    const {data, error} = diagnoses[test] || {};
    box.dataset.tone = '';
    if (!data && !error) { box.replaceChildren(); return; }
    if (error) { box.dataset.tone = 'bad'; box.replaceChildren(element('p', reason(error))); return; }
    const [tone, text, rows] = diagnosis[test](data);
    const parts = [];
    if (rows) {
      const list = element('dl', undefined, 'facts');
      list.append(...facts(rows));
      parts.push(list);
    }
    if (text) parts.push(element('p', text));
    if (test === 'compare') {
      const details = element('details');
      details.append(element('summary', t('wholeOutput')), element('pre', `${data.result}\n\n${data.direct}`.replace(/\|/g, '\n')));
      parts.push(details);
    }
    box.dataset.tone = tone;
    box.replaceChildren(...parts);
  }

  async function diagnose(test, action, values) {
    await run(test, async () => {
      diagnoses[test] = null;
      renderDiagnosis(test);
      try {
        diagnoses[test] = {data: JSON.parse(await bridge.control(action, values))};
      } catch (error) {
        diagnoses[test] = {error};
      }
      renderDiagnosis(test);
    });
  }

  // Accepts an address from the browser as well, and names that are not ASCII.
  function typedDomain() {
    const text = byId('compareDomain').value.trim() || 'dns.google';
    try { return new window.URL(/^\w+:\/\//.test(text) ? text : `https://${text}`).hostname; } catch (_) { return text; }
  }

  // ----------------------------------------------------- Buttons while something runs

  const actionOf = {
    updateSubscriptionsButton: 'subscriptions', applyResolversButton: 'resolvers', saveOnlyButton: 'save', saveApplyButton: 'apply',
    revertButton: 'revert', checkUpdateButton: 'check', installUpdateButton: 'update', exportButton: 'export', importFile: 'import',
    backupRestartButton: 'restart', sampleButton: 'sample', compareButton: 'compare', connectionButton: 'connection',
  };

  function renderWorking() {
    const {working, lists} = state;
    const idle = available() && !working;
    const changed = editing in drafts;
    const possible = {
      subscriptions: needsUpdate() || Boolean(lists && lists.subscriptions && lists.subscriptions.some((item) => item.enabled)),
      resolvers: resolversChanged(), save: changed, revert: changed, apply: changed || pending(),
    };
    Object.entries(actionOf).forEach(([id, action]) => {
      const button = byId(id);
      button.disabled = !idle || possible[action] === false;
      const shown = id === 'importFile' ? byId('importLabel') : button;
      if (working === action) shown.setAttribute('aria-busy', 'true'); else shown.removeAttribute('aria-busy');
      if (id === 'importFile') shown.classList.toggle('disabled', button.disabled);
    });
    byId('updateSubscriptionsButton').classList.toggle('filled', needsUpdate() || working === 'subscriptions');
    byId('updateSubscriptionsButton').classList.toggle('tonal', !needsUpdate() && working !== 'subscriptions');
    byId('backupRestartButton').hidden = !(restored && pending());
    byId('editorText').readOnly = working === 'save' || working === 'apply';
    every('[name="mode"], [name="preset"], #subscriptionList input').forEach((input) => { input.disabled = !idle; });
    renderHero();
  }

  // ------------------------------------------------------------- Language and colours

  const languageNames = {en: 'English', 'zh-Hant': '繁體中文', 'zh-Hans': '简体中文'};

  function preferredLanguage() {
    const stored = preference.get('dpr-locale');
    if (texts[stored]) return stored;
    const wanted = (window.navigator.language || '').toLowerCase();
    if (!wanted.startsWith('zh')) return 'en';
    return /hant|^zh-(tw|hk|mo)/.test(wanted) ? 'zh-Hant' : 'zh-Hans';
  }

  function setLanguage(next) {
    language = next;
    root.lang = next;
    every('[data-i18n]').forEach((node) => setText(node, t(node.dataset.i18n)));
    every('[data-i18n-label]').forEach((node) => node.setAttribute('aria-label', t(node.dataset.i18nLabel)));
    every('[name="language"]').forEach((input) => { input.checked = input.value === next; });
    setText(byId('languageValue'), languageNames[next]);
    setText(byId('appearanceValue'), t(preference.get('dpr-theme') || 'automatic'));
    renderStatus();
    renderStats();
    renderNames();
    renderLists();
    renderResolvers();
    renderEditor();
    Object.keys(diagnosis).forEach(renderDiagnosis);
    if (state.logs) renderLogs();
    Object.keys(results).forEach((id) => showResult(id, ...results[id]));
  }

  // Red, green, blue and opacity of a colour of the page, such as "primary"
  const probe = element('i');
  function colour(role) {
    probe.style.color = `var(--${role})`;
    const [red, green, blue, opacity = 1] = (window.getComputedStyle(probe).color.match(/[\d.]+/g) || [0, 0, 0]).map(Number);
    return [red, green, blue, opacity];
  }
  function luminance(parts) {
    const [red, green, blue] = parts.map((part) => (part / 255 <= .04045 ? part / 255 / 12.92 : ((part / 255 + .055) / 1.055) ** 2.4));
    return red * .2126 + green * .7152 + blue * .0722;
  }
  function contrast(back, front) {
    const below = colour(back);
    const above = colour(front);
    const mixed = above.slice(0, 3).map((part, index) => part * above[3] + below[index] * (1 - above[3]));
    const [dark, light] = [luminance(below), luminance(mixed)].sort((one, other) => one - other);
    return (light + .05) / (dark + .05);
  }

  // The page uses the colours of the manager if they suit it: they have to be readable in
  // the pairs of Material 3, which those of a manager in MIUIX style are not, and light or
  // dark as the user wants. If not, it uses its own.
  const pairs = ['primary', 'secondary', 'primaryContainer', 'secondaryContainer', 'errorContainer']
    .map((role) => [role, `on${role[0].toUpperCase()}${role.slice(1)}`])
    .concat([['surfaceBright', 'onSurfaceVariant'], ['surfaceContainer', 'onSurfaceVariant'], ['surfaceContainer', 'primary']]);
  const systemDark = window.matchMedia('(prefers-color-scheme: dark)');
  function applyTheme() {
    const wanted = preference.get('dpr-theme');
    const style = window.getComputedStyle(root);
    delete root.dataset.palette;
    document.body.append(probe);
    const managed = Boolean(style.getPropertyValue('--filledCardContainerColor'));
    const surface = style.getPropertyValue('--surface');
    const managerDark = managed ? luminance(colour('surface')) < .18 : systemDark.matches;
    const dark = wanted ? wanted === 'dark' : managerDark;
    const suitable = managed && dark === managerDark && pairs.every(([back, front]) => contrast(back, front) > 4);
    probe.remove();
    if (!suitable) root.dataset.palette = dark ? 'dark' : 'light';
    root.dataset.scheme = dark ? 'dark' : 'light';
    // The icons of the status bar stay as the manager chose them.
    root.style.setProperty('--strip', dark === managerDark ? 'transparent' : managed ? surface : managerDark ? '#000' : '#fff');
    every('[name="theme"]').forEach((input) => { input.checked = input.value === wanted; });
    setText(byId('appearanceValue'), t(wanted || 'automatic'));
  }

  // ------------------------------------------------------------- Pages and dialogs

  // The part after # names the page, and after ! the dialog on it. So the back button
  // of Android closes a dialog or leaves a page before it leaves the WebUI.
  let route = {page: '', file: '', path: '', dialog: ''};
  let depth = 0; // entries of the history between this and the first page
  let first = ''; // that page; going back from it leaves the WebUI
  let closing = null;
  const openers = [];
  const pageOf = (name) => every('[data-page]').find((page) => page.dataset.page === name);
  const parentOf = ({page, file}) => (file === 'configuration' ? 'settings' : pageOf(page).dataset.parent || page);

  function readHash() {
    const [path, dialog = ''] = window.location.hash.slice(1).split('!');
    const file = path === 'configuration' ? path : path.startsWith('list/') ? path.slice(5) : '';
    if (files[file]) return {page: 'editor', file, path, dialog};
    if (path !== 'editor' && pageOf(path)) return {page: path, file: '', path, dialog};
    return {page: 'overview', file: '', path: 'overview', dialog: ''};
  }

  function replaceHash(path) {
    try {
      window.history.replaceState({depth}, '', `#${path}`);
      show();
    } catch (_) {
      window.location.replace(`#${path}`);
    }
  }

  function show() {
    const next = readHash();
    const entry = window.history.state;
    const from = depth;
    const before = route;
    depth = entry && Number.isInteger(entry.depth) ? entry.depth : before.page ? depth + 1 : 0;
    if (!depth) first = next.page;
    try { window.history.replaceState({depth}, ''); } catch (_) { /* the arrow then opens the parent page */ }
    route = next;

    every('dialog').forEach((dialog) => {
      if (dialog.open && dialog.id !== next.dialog) dialog.close();
      if (!dialog.open && dialog.id === next.dialog) {
        dialog.showModal();
        const chosen = dialog.querySelector(':checked');
        if (chosen) chosen.focus();
      }
    });
    if (closing) { closing(); closing = null; }
    if (next.page === before.page && next.file === before.file) return;

    const page = pageOf(next.page);
    const parent = parentOf(next);
    const isTab = ({page: name}) => Boolean(name) && !pageOf(name).classList.contains('sub');
    const movement = depth === from || (isTab(next) && isTab(before)) ? 'swap' : depth > from ? 'forward' : 'back';
    every('[data-page]').forEach((node) => {
      node.classList.remove('forward', 'back', 'swap');
      node.classList.toggle('on', node === page);
    });
    if (page.classList.contains('sub')) root.dataset.sub = parent; else delete root.dataset.sub;
    every('.nav a').forEach((link) => {
      if (link.getAttribute('href') === `#${parent}`) link.setAttribute('aria-current', 'page'); else link.removeAttribute('aria-current');
    });
    if (before.page) {
      page.classList.add(movement);
      if (movement === 'forward') openers[depth] = document.activeElement;
      if (movement !== 'back') page.scrollTop = 0;
      const opener = movement === 'back' ? openers[from] : null;
      (opener && opener.isConnected && page.contains(opener) ? opener : page.querySelector('h1')).focus({preventScroll: true});
    }
    if (!available()) return;
    if (next.page === 'overview') poll();
    if (next.page === 'lists') readLists();
    if (next.page === 'statistics') readStats(range());
    if (next.page === 'resolvers') openResolvers();
    if (next.page === 'editor') openFile(next.file);
    if (next.page === 'logs') followLogs(true);
    if (next.page === 'updates') readStatus();
  }

  // Typed names stay when the page is left, like the text of the editor. A tap on one
  // of the others does not, or it would look like the one in use.
  function openResolvers() {
    choiceMade = choiceMade && choice() === 'custom' && resolversChanged();
    if (!state.working) showResult('resolversResult', choiceMade ? () => t('unsaved') : null);
    renderResolvers();
    readResolvers();
  }

  // As in other Android apps, going back leads from every tab to the overview first.
  function openTab(name) {
    if (name === route.page) return;
    if (name === first) window.history.go(-depth);
    else if (route.page === first) window.location.hash = `#${name}`;
    else replaceHash(name);
  }

  function openDialog(id) { window.location.hash = `#${route.path}!${id}`; }

  function closeDialog() {
    if (!route.dialog || closing) return Promise.resolve();
    return new Promise((resolve) => {
      closing = resolve;
      window.history.back();
    });
  }

  // Says that something failed, where the page itself has no place for it.
  function report(title, error) {
    setText(byId('problemTitle'), t(title));
    setText(byId('problemText'), reason(error));
    openDialog('problem');
  }

  let confirmed = null;
  function ask(question, name, action) {
    setText(byId('confirmTitle'), t(`${question}Title`));
    setText(byId('confirmName'), name);
    setText(byId('confirmText'), t(`${question}Text`));
    setText(byId('confirmButton'), t(`${question}Button`));
    confirmed = action;
    openDialog('confirm');
  }

  // ----------------------------------------------------------------------- Start

  function bind() {
    window.addEventListener('hashchange', show);
    document.addEventListener('visibilitychange', () => { if (!document.hidden && route.page === 'overview') poll(); });
    every('[data-back]').forEach((button) => button.addEventListener('click', () => {
      if (depth > 0) window.history.back(); else replaceHash(parentOf(route));
    }));
    every('.nav a').forEach((link) => link.addEventListener('click', (event) => {
      event.preventDefault();
      openTab(link.getAttribute('href').slice(1));
    }));
    every('dialog').forEach((dialog) => {
      dialog.addEventListener('cancel', (event) => { event.preventDefault(); closeDialog(); });
      dialog.addEventListener('close', () => { if (route.dialog === dialog.id) closeDialog(); });
      dialog.addEventListener('click', (event) => { if (event.target === dialog) closeDialog(); });
    });
    every('[data-close]').forEach((button) => button.addEventListener('click', closeDialog));
    on('problemLogsButton', 'click', () => replaceHash('logs'));
    on('confirmButton', 'click', async () => { await closeDialog(); confirmed(); });

    on('refreshButton', 'click', refreshOverview);
    every('[name="mode"]').forEach((input) => input.addEventListener('change', () => setMode(input.value)));
    on('processButton', 'click', () => {
      byId('processButton').setAttribute('aria-expanded', String(byId('processButton').getAttribute('aria-expanded') !== 'true'));
    });
    bindChart('today', () => 'today');

    on('statisticsRefreshButton', 'click', () => spin('statisticsRefreshButton', () => readStats(range())));
    every('[name="range"]').forEach((input) => input.addEventListener('change', () => { renderStats(); readStats(range()); }));
    bindChart('stats', range);

    on('updateSubscriptionsButton', 'click', updateSubscriptions);
    on('addSubscriptionButton', 'click', addSubscriptions);
    on('subscriptionUrls', 'input', () => setText(byId('subscriptionUrlsProblem'), ''));
    on('deleteSubscriptionButton', 'click', async () => {
      await closeDialog();
      await saveSubscriptions(state.lists.subscriptions.filter((item) => item.url !== openUrl));
    });

    on('editorText', 'input', keepDraft);
    on('saveOnlyButton', 'click', () => save(false));
    on('saveApplyButton', 'click', () => save(true));
    on('revertButton', 'click', () => ask('revert', '', revert));

    every('[name="preset"]').forEach((input) => input.addEventListener('change', () => { choiceMade = true; renderResolvers(); }));
    on('resolverNames', 'input', () => { choiceMade = true; renderWorking(); });
    on('applyResolversButton', 'click', applyResolvers);

    on('checkUpdateButton', 'click', () => updateAction('check-update', 'check', 'failed.check'));
    on('installUpdateButton', 'click', () => updateAction('update', 'update', 'failed.update'));
    on('exportButton', 'click', exportBackup);
    on('importFile', 'change', chooseBackup);
    on('backupRestartButton', 'click', restartAfterRestore);

    byId('logsAutoRefresh').checked = preference.get('dpr-logs-auto-refresh') === 'on';
    on('logsAutoRefresh', 'change', () => {
      const follow = byId('logsAutoRefresh').checked;
      preference.set('dpr-logs-auto-refresh', follow ? 'on' : 'off');
      if (follow) followLogs(); else window.clearTimeout(logsTimer);
    });
    on('logLines', 'change', () => readLogs(true));
    every('[name="log"]').forEach((input) => input.addEventListener('change', () => renderLogs(true)));
    on('logsRefreshButton', 'click', () => spin('logsRefreshButton', readLogs));
    on('logsExportButton', 'click', () => spin('logsExportButton', exportLogs));

    on('sampleButton', 'click', () => diagnose('sample', 'leak-test'));
    on('compareButton', 'click', () => diagnose('compare', 'dns-test', [typedDomain()]));
    on('connectionButton', 'click', () => diagnose('connection', 'protocol-status'));

    every('[name="theme"]').forEach((input) => input.addEventListener('change', () => { preference.set('dpr-theme', input.value); applyTheme(); }));
    every('[name="language"]').forEach((input) => input.addEventListener('change', () => { preference.set('dpr-locale', input.value); setLanguage(input.value); }));
    systemDark.addEventListener('change', applyTheme);
  }

  // English is only written once, in index.html.
  every('[data-i18n]').forEach((node) => { texts.en[node.dataset.i18n] = texts.en[node.dataset.i18n] || node.textContent; });
  every('[data-i18n-label]').forEach((node) => { texts.en[node.dataset.i18nLabel] = texts.en[node.dataset.i18nLabel] || node.getAttribute('aria-label'); });
  every('h1').forEach((title) => { title.tabIndex = -1; });
  bind();
  setLanguage(preferredLanguage());
  applyTheme();
  if (window.location.hash.includes('!')) replaceHash(readHash().path); else show();
  if (route.page !== 'overview' && available()) readStatus();
  root.dataset.ready = '';
})(window);
