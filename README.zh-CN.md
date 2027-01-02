# DNSCrypt Proxy Root

为已 Root 的 Android 手机提供加密 DNS 和广告拦截，而且不占用 VPN。模块在后台运行
[dnscrypt-proxy](https://github.com/DNSCrypt/dnscrypt-proxy)，并附带 WebUI。

**[下载最新版本](https://github.com/Night114514/dnscrypt-proxy-root/releases/latest)** ·
[English](README.md) · [繁體中文](README.zh-TW.md) · [更新记录](CHANGELOG.md)

目前只在一部手机上测试过：Xiaomi 14T Pro、Android 16、KernelSU（[测试报告](docs/REAL_DEVICE_ACCEPTANCE_2026-09-29_KernelSU_Xiaomi14TPro.md)）。Magisk 和 APatch 也支持，但未经真机测试。

## 选择模式

| | `strict`（严格，默认） | `upstream_only`（仅上游） |
|---|---|---|
| 适合 | 由本模块处理整部手机的 DNS | 由另一个 DNS App 或模块负责，再把查询转交给本模块 |
| 普通 DNS（IPv4） | 转到本模块 | 不改动 |
| 普通 DNS（IPv6） | 阻止 | 不改动 |
| Android 私人 DNS | 模块运行时关闭，之后恢复 | 不改动 |

使用 `upstream_only` 时，需要在另一个 App 中把上游服务器设为 `127.0.0.1:5354`。设置之前，查询不会经过本模块。

## 系统要求

- Android 7.0 或更高版本，支持 arm64、arm、x86_64 和 x86。
- Magisk、KernelSU 或 APatch。WebUI 需要 KernelSU 或 APatch；Magisk 可以使用操作（Action）按钮或下面的命令。
- 安装时需要能连接 GitHub。模块会下载官方的 dnscrypt-proxy，验证后才使用。
- `strict` 需要 iptables 和 ip6tables，并支持 NAT 和 owner 匹配。

## 安装

1. 从[最新版本](https://github.com/Night114514/dnscrypt-proxy-root/releases/latest)下载 ZIP。
2. 在 Root 管理器中安装，然后重启手机。
3. 打开 WebUI，“健康状态”应显示 `healthy`。

更新会保留你的设置。只有从 v0.9.0 或更旧版本更新时才会重置，请先看[从旧版本升级](docs/reference.zh-TW.md#從舊版本升級)（繁体中文）。

## 日常使用

模式、解析器、列表、统计、日志、更新和备份都可以在 WebUI 中处理。常用操作也可以在 root shell 中执行（先输入 `adb shell`，再输入 `su`）：

```sh
DPR=/data/adb/modules/dnscrypt-proxy-root/scripts/dnscrypt-control.sh
sh $DPR status
sh $DPR restart                      # 或 start、stop
sh $DPR set-dns-mode upstream_only   # 或 strict
sh $DPR logs
```

`"healthy":true` 表示 DNS 正常，所选模式也已生效。所有状态、命令和文件位置请看[详细说明](docs/reference.zh-TW.md)（繁体中文）。

## 拦截广告和跟踪器

1. 在 WebUI 中打开“管理列表”，找到“屏蔽列表订阅”。
2. 输入一份或多份列表，例如：

   ```json
   [
     {
       "url": "https://raw.githubusercontent.com/hagezi/dns-blocklists/main/adblock/light.txt",
       "enabled": true
     }
   ]
   ```

3. 点击“下载并合并”。列表不会自动更新，想更新时再点一次。

支持 hosts 文件、Adblock 域名规则（`||example.com^`）、纯域名列表，以及 dnscrypt-proxy 自身的规则。如果有网站因此打不开，请在同一页把它的域名加入 `allowed-names.txt`。

## 更新

- **模块**：Root 管理器会提示新版本。
- **dnscrypt-proxy**：开机后自动检查和更新，最多每天一次。也可以在“更新”页面手动执行。

## 限制

- App 自带的加密 DNS（DoH、DoT）和部分 VPN 不会经过本模块。
- 如果网络只提供 IPv6 DNS 服务器，`strict` 会使 DNS 中断，因为它会阻止 IPv6 的普通 DNS。这时 WebUI 会显示“IPv6 DNS 被阻止”。请换网络，或改用 `upstream_only`（DNS 不受保护）。
- 服务启动期间，DNS 可以使用，但不受保护。
- 为了提供统计，模块会记录 DNS 查询。记录只保存在手机内。

## 常见问题

| 情况 | 处理方法 |
|---|---|
| 服务没有启动 | 查看概览页的“最近启动失败”和日志。首次启动需要连接 GitHub。 |
| 与 VPN 或其他 DNS 模块一起使用时断网 | 只让其中一个处理 DNS，可以试试 `upstream_only`。 |
| 订阅没有屏蔽任何东西 | 再点一次“下载并合并”。从 v1.0.0 或更旧版本更新后，需要这样做一次。 |
| 已允许的网站仍被屏蔽 | 检查改动是否仍在等待重启，以及浏览器或 DNS 提供商有没有屏蔽它。 |
| 想卸载 | 在 Root 管理器中移除模块，然后重启手机。原来的私人 DNS 设置会恢复。 |

仍未解决？请[提交 issue](https://github.com/Night114514/dnscrypt-proxy-root/issues)，写明手机型号、Android 版本、Root 管理器和使用的模式，并附上导出的日志（“日志”→“导出日志”）。上传前请先检查文件中有没有私人数据。

## 许可

© 2026 Night114514。采用 [GNU AGPL 第 3 版或更高版本](LICENSE)；v1.0.1 及更旧版本仍可按 MIT 许可使用。附带的第三方文件保留各自的许可，见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。想参与开发，请看 [CONTRIBUTING.md](CONTRIBUTING.md)。
