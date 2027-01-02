# DNSCrypt Proxy Root

Encrypted DNS and ad blocking for rooted Android phones, without using the VPN slot. The module runs
[dnscrypt-proxy](https://github.com/DNSCrypt/dnscrypt-proxy) in the background and adds a WebUI.

**[Download the latest version](https://github.com/Night114514/dnscrypt-proxy-root/releases/latest)** ·
[繁體中文](README.zh-TW.md) · [简体中文](README.zh-CN.md) · [Changelog](CHANGELOG.md)

Tested on one phone so far: Xiaomi 14T Pro, Android 16, KernelSU
([report](docs/REAL_DEVICE_ACCEPTANCE_2026-09-29_KernelSU_Xiaomi14TPro.md)). Magisk and APatch are
supported but have not been tested on a real phone.

## Choose a mode

| | `strict` (default) | `upstream_only` |
|---|---|---|
| Choose it if | this module should handle DNS for the whole phone | another DNS app or module stays in charge and passes its queries on to this one |
| Plain DNS over IPv4 | redirected to this module | unchanged |
| Plain DNS over IPv6 | blocked | unchanged |
| Android Private DNS | off while the module is active, restored afterwards | unchanged |

In `upstream_only`, set `127.0.0.1:5354` as the upstream server in the other app. Until you do, no
query goes through this module.

## Requirements

- Android 7.0 or later on arm64, arm, x86_64, or x86.
- Magisk, KernelSU, or APatch. The WebUI needs KernelSU or APatch. On Magisk, use the action button
  or the commands below.
- Access to GitHub during installation. The module downloads the official dnscrypt-proxy build and
  verifies it before use.
- For `strict`: iptables and ip6tables with NAT and owner matching.

## Install

1. Download the ZIP from the [latest release](https://github.com/Night114514/dnscrypt-proxy-root/releases/latest).
2. Install it in your root manager, then restart the phone.
3. Open the WebUI. The first card should say **DNS is protected**.

Updates keep your settings. Only an update from v0.9.0 or older resets them; see
[Upgrading from old versions](docs/reference.md#upgrading-from-old-versions).

## Everyday use

The WebUI covers the mode, resolvers, lists, statistics, logs, updates, and backups. The most common
actions also work in a root shell (`adb shell`, then `su`):

```sh
DPR=/data/adb/modules/dnscrypt-proxy-root/scripts/dnscrypt-control.sh
sh $DPR status
sh $DPR restart                      # or start, stop
sh $DPR set-dns-mode upstream_only   # or strict
sh $DPR logs
```

`"healthy":true` means that DNS works and the chosen mode is in effect. The
[reference](docs/reference.md) explains every state, command, and file.

## Block ads and trackers

1. In the WebUI, open **Lists** and tap **Add a subscription**.
2. Paste the address of a list, for example:

   ```text
   https://raw.githubusercontent.com/hagezi/dns-blocklists/main/adblock/light.txt
   ```

3. Tap **Add**, then **Update subscriptions**. Lists are not updated automatically, so tap
   **Update subscriptions** again to refresh them.

Hosts files, Adblock domain rules (`||example.com^`), plain domain lists, and dnscrypt-proxy's own
rules are supported. If a site stops working, add its domain under **Allowed domains** on the same page.

## Updates

- **The module:** your root manager offers new releases.
- **dnscrypt-proxy:** checked after the phone starts, at most once a day, and updated automatically.
  **Settings → Updates** does the same on demand.

## Limits

- Apps with their own encrypted DNS (DoH or DoT) and some VPNs bypass this module.
- On a network that only offers IPv6 DNS servers, `strict` cuts off DNS because it blocks plain DNS
  over IPv6. The WebUI then says **DNS is cut off**. Use another network, or `upstream_only`, which
  leaves DNS unprotected.
- While the service is starting, DNS works but is not protected.
- Queries are logged for the statistics. The log stays on the phone.

## Troubleshooting

| Problem | What to do |
|---|---|
| The service does not start | Look at the reason on the overview page and at the logs. The first start needs access to GitHub. |
| No internet together with a VPN or another DNS module | Let only one of them handle DNS. Try `upstream_only`. |
| A subscription blocks nothing | Tap **Update subscriptions** again. This is needed once after updating from v1.0.0 or older. |
| An allowed site is still blocked | Check whether a change is still waiting for a restart, and whether the browser or the DNS provider blocks the site. |
| You want to uninstall | Remove the module in the root manager and restart the phone. Your previous Private DNS setting comes back. |

Still stuck? [Open an issue](https://github.com/Night114514/dnscrypt-proxy-root/issues) with your
phone, Android version, root manager, and mode, and attach the exported logs (**Settings → Logs**, the
download button at the top). Check the file for private data first.

## License

© 2026 Night114514. Licensed under the [GNU AGPL, version 3 or later](LICENSE). v1.0.1 and older stay
available under the MIT license. Bundled third-party files keep their own licenses; see
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). Developers start with [CONTRIBUTING.md](CONTRIBUTING.md).
