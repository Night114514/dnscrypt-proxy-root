# Reference

Details that the [README](../README.md) leaves out. Also available in
[繁體中文](reference.zh-TW.md).

- [Status](#status)
- [Commands](#commands)
- [Files](#files)
- [Saving and applying](#saving-and-applying)
- [Lists and subscriptions](#lists-and-subscriptions)
- [Resolver presets](#resolver-presets)
- [Backup and restore](#backup-and-restore)
- [Updating dnscrypt-proxy](#updating-dnscrypt-proxy)
- [Query log and diagnostics](#query-log-and-diagnostics)
- [How strict works](#how-strict-works)
- [Upgrading from old versions](#upgrading-from-old-versions)
- [Device tests](#device-tests)

## Status

The `status` command prints JSON; the WebUI shows the same values. A running process alone does not
mean that DNS is protected, so look at `healthy` and `service_state`.

| `service_state` | Meaning |
|---|---|
| `healthy` | Local DNS answers and the chosen mode is in effect. |
| `degraded` | As above, but the last check could not reach the internet. |
| `starting` | The service is starting. DNS works but is not protected yet. |
| `ipv6_dns_blocked` | `strict` only: the network offers nothing but IPv6 DNS servers, which `strict` blocks. |
| `policy_fault` | dnscrypt-proxy runs, but the firewall rules or the Private DNS setting do not match the mode. |
| `local_fault` | dnscrypt-proxy runs, but does not answer on `127.0.0.1:5354`. |
| `stopped` | The service was stopped on purpose. |
| `start_…` | The last start failed. The rest of the name is the reason; see below. |
| `shutdown` | The module is disabled or about to be removed. |
| `config_fault` | The saved mode is damaged. Delete `state/dns-mode.state` in the module folder to return to `strict`. |

Reasons for a failed start, also shown in `start_failure`:

| `start_failure` | Meaning |
|---|---|
| `binary_unavailable` | dnscrypt-proxy is missing and could not be downloaded. |
| `source_cache_unavailable` | The resolver list could not be downloaded, and there is no saved copy. |
| `config_error` | dnscrypt-proxy rejected the configuration. |
| `process_exit` | dnscrypt-proxy stopped during the start; see `logs`. |
| `listener_timeout` | dnscrypt-proxy did not answer in time. |
| `policy_install_failed` | The firewall rules or the Private DNS setting could not be changed. |
| `cleanup_failed` | Rules from an earlier run could not be removed. |

Other fields:

- `healthy` is `true` for `healthy` and `degraded`.
- `firewall` is `strict` when the rules are in place, `absent` without rules (normal in
  `upstream_only`), `fault` when rules are missing, and `residue` when rules were left behind.
- `upstream` is `online`, `offline`, or `unknown` when it has not been checked yet.
- `config_apply_state` is `applied`, `pending` when saved settings wait for the next start, or
  `unavailable` when the files cannot be trusted or read.

## Commands

Run `sh $DPR <command>` in a root shell, with `DPR` set as in the README.

| Command | Purpose |
|---|---|
| `start`, `stop`, `restart` | Control the service. |
| `status` | Print the status. |
| `logs [lines]` | Print the end of the service, update, and control logs. |
| `get-dns-mode`, `set-dns-mode strict\|upstream_only` | Show or change the mode. A running service is not restarted; a stopped one stays stopped. |
| `quick-mode fastest\|privacy\|family` | Apply a [resolver preset](#resolver-presets). |
| `list-resolvers`, `set-resolvers name1,name2` | Show or choose resolvers by name. |
| `check-update`, `update` | Compare versions, or update dnscrypt-proxy. |
| `export-config` | Print a backup. |
| `list-summary` | Count your rules and those of each subscription. |
| `query-stats [all\|today]` | [Statistics](#query-log-and-diagnostics) of the whole query log, or of today. |
| `dns-test example.com`, `leak-test`, `ping-all` | [Diagnostics](#query-log-and-diagnostics). |

The action button in the root manager starts the service, or stops it when it is running.

## Files

| Path | Content |
|---|---|
| `/data/local/dnscrypt-proxy-root-runtime/config/` | Your configuration, the four lists, and the subscriptions. |
| `/data/local/dnscrypt-proxy-root-runtime/active/` | The copy that the running service uses. Do not edit it. |
| `/data/local/dnscrypt-proxy-root-runtime/data/` | Resolver lists and query logs. |
| `/data/adb/modules/dnscrypt-proxy-root/config/` | Templates for a new installation. Changes here have no effect. |
| `/data/adb/service.d/dnscrypt-proxy-root-private-dns.sh` | Exists only while `strict` keeps Private DNS off. If the module is disabled or removed, it restores the setting after the next start of the phone and deletes itself. |

## Saving and applying

- **Save only** writes the file. The service keeps using the old version until it restarts.
- **Save and apply** also restarts the service. What happens if it does not start:
  - For a list, the previous list comes back and the service starts with it again. If other changes
    were waiting for a restart too, everything stays saved instead.
  - For the configuration file, the new version stays saved and the WebUI shows the error.
- Text that is not saved yet stays in the editor until you close the WebUI.

## Lists and subscriptions

There are four lists: `blocked-names.txt`, `allowed-names.txt`, `blocked-ips.txt`, and
`allowed-ips.txt`. They use [dnscrypt-proxy's syntax](https://github.com/DNSCrypt/dnscrypt-proxy/wiki/Filters).

The WebUI saves it at once when you add, delete, or switch a subscription, but the blocklist only
changes with **Update subscriptions**. That downloads the enabled ones again and puts their rules into
a marked section of `blocked-names.txt`. Your own rules outside that section stay. Under **Blocked
domains**, the WebUI shows only your own.

- Supported are hosts files, Adblock and AdGuard domain rules (`||example.com^`), plain domain lists,
  and dnscrypt-proxy's exact and wildcard rules. Other lines are skipped and counted in the result.
- A list without any usable rule is rejected, and the previous blocklist stays in place.
- Up to 32 subscriptions can be enabled, with 32 MiB in total.
- An Adblock exception cannot free a subdomain while the same list blocks its parent domain. Add that
  name to `allowed-names.txt` instead.
- The WebUI can save, back up, and restore lists of up to about 8 MB.
- `subscriptions.json` is a JSON array. Every entry has exactly two fields: `url`, an HTTPS address
  without spaces or quotation marks, and `enabled`, which is `true` or `false`.

## Resolver presets

| Preset | Selection |
|---|---|
| none (default) | Cloudflare and Quad9. Quad9 blocks domains it knows to be malicious. |
| `fastest` | Cloudflare, Google, and NextDNS, picked for speed and for not filtering. Neither is measured or guaranteed. |
| `privacy` | All DNSCrypt resolvers that say they support DNSSEC and keep no logs, reached through anonymizing relays. |
| `family` | Cloudflare, AdGuard, and CleanBrowsing with family filters. |

- "No logs" is what the operators say about themselves; nobody can check it from the phone.
- dnscrypt-proxy ignores `require_dnssec`, `require_nolog`, and `require_nofilter` when
  `server_names` lists resolvers by name. They therefore only matter for `privacy`.
- The IPv6 resolver in `fastest` is used only when `ipv6_servers = true`.
- Any other selection, including the default, is shown as `custom`.

## Backup and restore

A backup is one JSON file with the configuration, the four lists, and the subscriptions. The mode
(`strict` or `upstream_only`) is not part of it.

A restore checks the whole file, including a test by dnscrypt-proxy, before it changes anything. If
it fails or is interrupted, everything goes back to the previous state. Restored settings take
effect after the next restart of the service.

## Updating dnscrypt-proxy

The ZIP does not contain dnscrypt-proxy. The module downloads the official build for your phone
during installation, checks for a newer one after the phone starts (at most once every 24 hours), and
updates it automatically. Before use it verifies the SHA-256 that GitHub publishes for the file, the
version, and your configuration. If the new version does not start, the old one comes back.

That SHA-256 proves that the file matches the release on GitHub. It is not a signature by the
dnscrypt-proxy developers.

If the download fails during installation, the module installs anyway and tries again when the phone
starts or when you run `update`.

## Query log and diagnostics

- The query log and the log of names that do not exist are on by default. The statistics and the
  check whether DNS goes through the module need them. To stop logging, delete the sections
  `[query_log]` and `[nx_log]` from the configuration and restart.
- The statistics cover today, or everything that is still in the log. dnscrypt-proxy starts a new file
  at 10 MB and by default keeps one old file for up to 7 days; both files count. The module's own
  checks are logged too, but not counted. In `upstream_only`, they have the same address as the
  queries of your apps, so a few of those are left out as well: `use-application-dns.net`, and right
  after a check `dns.google` and reverse lookups.
- The exported logs contain the status and the service, update, and control logs, not the query log.
- The check whether DNS goes through the module (`leak-test`) looks up four random names and searches
  for them in the logs. It proves nothing about apps that use their own DNS, and it does not apply to
  `upstream_only`.
- In `strict`, the second answer in the comparison (`dns-test`) is redirected too, so it is not a test
  without the module. The result says `policy_affected`.

## How strict works

- Plain DNS (port 53) over IPv4 goes to `127.0.0.1:5354`. Only dnscrypt-proxy itself and local
  addresses are exempt.
- Plain DNS over IPv6 is blocked instead of redirected. Websites still work over IPv6.
- Private DNS is turned off, because it would bypass the module. The previous setting is saved and
  restored when the service stops or the mode changes.
- The rules are added only after dnscrypt-proxy answers. Until then the phone uses its normal DNS, so
  a failed start does not cut it off.
- A watchdog checks the service and the rules, restarts the service after a crash, and sends a
  notification. It respects a manual stop, and it leaves a working service alone when the internet
  is down.

Apps that use their own DoH or DoT, some VPNs, and separate network namespaces are out of reach.

## Upgrading from old versions

- **From v1.0.0 or older:** tap **Update subscriptions** once. Those versions did not convert hosts files
  and Adblock lists, so these blocked nothing.
- **From v0.9.0 or older:** write down or export your configuration, lists, and subscriptions first.
  The installer replaces them with defaults, because their files were not protected well enough to be
  trusted. Enter them again after restarting the phone.
- **From v0.6.0 to v0.8.0:** you must restart the phone, which also clears old IPv6 firewall rules.

## Device tests

The automated tests run on Linux with stand-ins for Android. They cannot show how a real phone, its
firewall, or a VPN behaves.

- [Xiaomi 14T Pro, Android 16, KernelSU, 2026-09-29](REAL_DEVICE_ACCEPTANCE_2026-09-29_KernelSU_Xiaomi14TPro.md):
  `upstream_only`, the `privacy` preset, and two restarts of the phone.
- [Checklist for a full test](REAL_DEVICE_ACCEPTANCE.md), written for v0.9.2.
