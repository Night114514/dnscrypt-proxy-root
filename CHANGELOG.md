# Changelog

## Unreleased

### WebUI

- Rebuild the WebUI in the style of Material 3 Expressive, in English and both Chinese versions. It
  takes its colours from the root manager and is light or dark like it, or as chosen in the settings.
- Say in one sentence at the top whether DNS is protected, and offer the button that helps if not.
  The overview also shows what was queried and blocked today.
- Add subscriptions by their address, and switch or delete them one by one, instead of editing JSON.
  Each shows how many rules it has.
- Show your own blocked domains apart from those of the subscriptions, which can be too many for the
  editor of a phone.
- Show the statistics of today, or of everything that is still in the query log.
- Close a dialog or go back one page with the back button of Android, and from every tab to the
  overview first. Text that is not saved yet stays in the editor meanwhile.
- Show an error where it happened until the next attempt, not only for a few seconds.

### Commands

- Add `list-summary`, which counts the rules of each list and subscription, and `query-stats today`.

### Fixes

- Leave the module's own checks out of the statistics. It tests its resolver every minute with more
  than ten queries, which are logged like those of your apps and used to be counted with them.
- Count queries in the log file that dnscrypt-proxy put aside at 10 MB. They were missing in the
  statistics, which then started again at zero.
- Stop adding a blank line to `blocked-names.txt` each time the subscriptions are updated.
- Say why dnscrypt-proxy rejected a configuration, such as the line with the mistake. Until now there
  was only the code `config_error`, and the reason had to be found in `control.log`.

### License

- Change the license of the module from MIT to the GNU Affero General Public License, version 3 or
  later. v1.0.1 and older releases stay available under MIT. Bundled third-party files keep their own
  licenses.
- Correct the license of the bundled Magisk installer script to GPL-3.0-or-later, as Magisk states it.
- Add the Apache License 2.0 for the icons of the WebUI, which are Google's Material Symbols.

### Documentation

- Shorten the README to what users need, with the same content in English and both Chinese versions.
  Details are now in `docs/reference.md` and `docs/reference.zh-TW.md`, notes for developers in
  `CONTRIBUTING.md`, and the device test reports in `docs/`.

### Releases

- Link the changelog of the module on the page of an automatic release. Until now, that page only
  linked the changelog of dnscrypt-proxy.

## v1.0.1 (2027-01-01)

- Updated the approved upstream dnscrypt-proxy release to `2.1.22`.
- Rebuilt and revalidated the KernelSU/APatch module archive and update metadata.

### Additions

- Export the logs from the WebUI. The new button on the Logs page saves the current status and up to
  2,000 lines of each log as one text file in the Download folder.
- Refresh the Logs page automatically. While its new switch is on and the page is open, the logs are
  read again every 5 seconds, also while the service restarts. The WebUI remembers the switch.

### Fixes

- Convert subscriptions to rules dnscrypt-proxy understands. Hosts files and Adblock lists used to be
  copied unchanged, so they were reported as applied but blocked nothing. Hosts files, Adblock domain
  rules, plain domains, and native exact/wildcard rules now work; other lines are skipped and counted,
  and a list without usable rules is rejected with a reason. **Apply existing subscriptions once more
  after upgrading.**
- Raise the size limit of a single subscription from 10 MiB to 32 MiB, the unchanged combined limit.
  Large public lists such as HaGeZi's full Threat Intelligence Feeds (15 to 18 MB) were rejected.
- Make **Download & merge** use the subscriptions shown on the page. It only read saved ones, so
  without **Save** first it ignored what was typed and still reported success. It now saves them
  itself, and the result stays below the button instead of disappearing after a few seconds. If the
  service cannot restart with the new list, `control.log` says why.
- Save, export, and restore large lists. A list of more than about 95 KB could not be saved in the
  WebUI, exported, or restored, because Linux allows only 128 KiB in one argument. A subscription
  easily makes a list that large. Restoring one would also have taken Android's `sed` hours. This now
  works for lists of up to about 8 MB.
- Restore Android Private DNS when the device reboots right after the module is disabled or
  uninstalled. A script in `/data/adb/service.d`, present only while `strict` keeps Private DNS off,
  now does this after boot. Such an uninstall no longer leaves the runtime directory and its query
  logs behind either.
- Stop setting `route_localnet=1` in `strict`. Redirecting the device's own DNS queries does not need
  it, and it let other machines on the same network reach services that listen on `127.0.0.1` only.
- Wait for the xtables lock instead of failing when Android is changing the firewall. A failed
  `iptables` call no longer counts as "no rules": stopping used to report success, leave the redirect
  rules behind, and cut off DNS. If the firewall cannot be used, the service now keeps running and
  says so, and an interrupted cleanup can be completed by stopping again.
- Report a network that only offers IPv6 DNS servers. `strict` blocks IPv6 DNS, so apps cannot
  resolve anything there, yet the module used to show `healthy`. It now shows `ipv6_dns_blocked`,
  explains the problem in the WebUI, and sends one notification. IPv6 DNS stays blocked.
- Start faster after a reboot on phones with many running processes. While dnscrypt-proxy was not
  running yet, each check for it started several tools for every process on the device. On a phone
  with 1,200 processes the service was still starting 98 seconds after a reboot, and the WebUI stayed
  black until its first check was done. Such a check now takes a fraction of a second.
- Keep the WebUI responsive while a command runs; every tap used to freeze the page until the command
  finished. Command output also reaches the page unchanged now in managers that pass it through a
  `javascript:` URL, which decodes text such as `%41` and has a size limit.
- Show the result of the DNS diagnostics on systems that have `nslookup`. Its output contains tabs,
  which made the answer of the backend invalid JSON, so the page only showed a short error message.
- List the service log once. The Logs page repeated it as `dnscrypt-proxy.log`.
- Show the installed module version in the WebUI instead of a fixed `v1.0.0`.

### Releases

- Keep automatic releases working after the first one. The release check only accepted v1.0.0, so
  every test run after the next release would have failed; it now reads the version from
  `module.prop`. Entries listed as unreleased move to the new version, and an Ubuntu mirror that is
  briefly unreachable no longer stops a release.

## v1.0.0 (2026-10-01)

> **Device-evidence boundary:** v1.0.0 is the first stable line with published physical-device
> evidence. The dated Xiaomi 14T Pro / Android 16 / KernelSU report covers the tested
> `upstream_only` + Privacy/anonymized path and two reboot cycles on the merged pre-release
> baseline. It does not certify every device, `strict`, Magisk/APatch, VPN/lockdown, or other
> untested combinations.

### Android runtime and transaction hardening

- Enforce the canonical `127.0.0.1:5354` listener contract across config writes, add decoded TOML
  and subscription resource limits, make subscription application/rollback transactional, and keep
  default recreation anchored to the shipped audited template.
- Fix Android/mksh file-descriptor locking by preserving the same open file description across
  external `flock` calls, preserving stdin and lock lifetime under dash, BusyBox ash, and mksh.
- Resolve a trusted absolute timeout executable under KernelSU BusyBox ASH Standalone mode and use
  uptime-based diagnostic timing so wall-clock changes cannot produce false offline state or
  negative DNS-test latency.
- Update GitHub Actions checkout steps to the immutable v7.0.1 commit while retaining the existing
  pinned-action and exact-SHA release workflow model.

### Resolver presets and observability

- Make Privacy use dynamic DNSCrypt property filtering so `require_dnssec` and `require_nolog`
  participate in resolver selection; keep `require_nofilter=false`, enable
  `anonymized_dns.skip_incompatible=true`, and retain curated explicit Fastest/Family presets.
- Add real dnscrypt-proxy 2.1.18 preset validation against signed resolver metadata, including exact
  curated resolver-set assertions and live anonymized-relay evidence on the tested device path.
- Fix `protocol-status` automatic resolver counts without relying on a fixed log tail. Counts are
  bound to the current boot/PID/kernel-start generation, published through a root-owned 0600 atomic
  state record, and repaired only from a trusted launch origin.
- Preserve correct counts across delayed startup summaries, arbitrary later log growth,
  locally-ready policy failures, already-running repair, publication failure/retry, daemon crashes,
  restarts, stops, and shutdown races. Explicit resolver mode continues to count only configured
  names with successful startup RTT evidence.
- Parse root `server_names` array semantics independently of line formatting so compact, spaced,
  indented, commented, and multiline TOML arrays classify automatic versus explicit selection
  correctly and fail closed on malformed values.

### Validation and release scope

- Expand the portable shell matrix to dash, BusyBox ash, and mksh with 49 updater tests and 87
  control tests per shell at the v1.0.0 preparation baseline, plus ShellCheck, JavaScript syntax,
  WebUI bridge, deterministic WebUI output, release-contract, real flock, and real resolver preset
  checks.
- Add the dated physical-device report
  `REAL_DEVICE_ACCEPTANCE_2026-09-29_KernelSU_Xiaomi14TPro.md` without rewriting the historical
  v0.9.2 `REAL_DEVICE_ACCEPTANCE.md` matrix. The report records its exact tested commit, device,
  root manager, integration mode, privacy semantics, relay evidence, and two-reboot persistence.

## v0.9.2 (2026-09-09)

> **Device-evidence boundary:** the automated dash, BusyBox ash, JavaScript, lint, archive, and
> rollback suites described below do not replace Android hardware acceptance. The public
> `REAL_DEVICE_ACCEPTANCE.md` matrix remains explicitly `NOT RUN` for v0.9.2.

### Canonical configuration transactions

- Route every managed-list read and write through the validated root control API. The WebUI no
  longer reads template files from the module directory while saving to a different canonical
  location.
- Distinguish a saved canonical generation from the active daemon snapshot in `status` and in the
  WebUI. List edits now offer separate **Save (pending)** and **Save and apply** operations.
- Make save-and-apply compensating: if the new list generation cannot restart cleanly, restore the
  previous canonical list and restart the last known working generation. Refuse the operation
  before changing its target when another canonical generation is already pending or unavailable.
  If even the rollback install fails, retain the validated old-list backup and report its exact path
  instead of deleting the only known-working bytes.
- Export strict, fixed-schema generation manifests and validate every imported TOML/list/subscription
  field before commit. Imports validate the complete staged generation with its staged lists, keep
  a full-generation backup plus recovery marker, and roll back every canonical input on commit
  failure or interruption. Every control action performs pending interrupted-import recovery before
  dispatch, including read-only status calls. Subscription JSON also has an exact HTTPS-URL/boolean
  object schema, while ordinary multiline JSON formatting remains supported.

### Diagnostics and control-plane observability

- Expose `config_apply_state` alongside the existing process, local-DNS, upstream, firewall,
  integration-mode, and start-failure signals.
- Label strict-mode destination DNS comparisons as `policy_affected`: the query is subject to the
  module's redirect policy and is not represented as a direct policy-bypass measurement.
- Replace the unrebuildable development React bundle with a deterministic, zero-dependency WebUI
  source tree. The generated five-file WebUI renders backend-reported health, service state,
  `strict`/`upstream_only`, firewall state, and pending configuration without synthetic fallback
  data. Its bridge supports current KernelSU callbacks, legacy synchronous bridges, and
  Promise-based hosts.

### Release, cleanup, and licensing

- Clean up only the updater workspace owned by the interrupted process on `EXIT`, `HUP`, `INT`, or
  `TERM`; unrelated temporary paths remain untouched.
- Carry forward the reviewed external-`su` timing fix so the same shell contract is stable under
  both dash and BusyBox ash.
- Pin automatic-release packaging to the exact event SHA that passed the reusable test workflow,
  and abort if `master` advances before packaging.
- Add the project MIT license, the complete GPLv3 text and provenance for the verbatim Magisk
  installer, and the dnscrypt-proxy ISC notice. Both release workflows verify these non-empty files
  inside the produced ZIP and check that committed WebUI output is reproducible.

## v0.9.1 (2026-09-07)

> **Upgrade warning:** Before flashing over v0.9.0 or older, export or record configuration, lists,
> and subscriptions. The v0.9.1 installer intentionally replaces those inputs with audited defaults
> because their layouts do not meet the hardened migration-provenance boundary; reboot, then
> re-apply the desired settings. Direct upgrades from v0.6.0 through v0.8.0 must reboot to clear
> indistinguishable legacy per-boot IPv6 rules safely.

### Local health and lifecycle

- Add a persistent, copy-based canonical execution tree at
  `/data/local/dnscrypt-proxy-root-runtime`; no bind mount or mount-namespace dependency is used.
  Its root and `bin` are `root:root 0755`; canonical `config` is `root:root 0700` with managed inputs
  at `root:root 0600`; the disposable `active` snapshot is `3003:root 0500` with five inputs at
  `3003:root 0400`; mutable cache/query data is under `3003:root 0700`; and the UID-3003 PID handshake
  is mode `0600`. The root-only `0600` `.layout-owner` marker is exactly one LF-terminated line,
  `dnscrypt-proxy-root:5`. The `/data/adb` module supplies audited templates and, when its installer
  download succeeds, a digest/version-verified binary. A missing staged binary is recovered through
  the same verified download path before first-boot daemon startup.
- Launch the daemon and every real `-check` directly as numeric UID 3003 from a disposable runtime
  configuration that omits `user_name`. Root never asks upstream code to parse that runtime input,
  and the process never has to traverse the root-only `/data/adb` path. Lifecycle matching continues
  to accept only the exact parent or optional upstream `-child` argv. Existing unmarked, symlinked,
  or unsafe runtime collisions fail closed; uninstall deletes only the exact marked tree after
  durable create/remove transaction recovery and full revalidation.
- Accept the exact optional `-child` argument used when dnscrypt-proxy 2.1.18 re-execs after
  privilege setup, while still rejecting one-shot commands and all extra arguments. Status, stop,
  watchdog, uninstall, and binary-update restart/rollback now retain ownership of the live child.
- Define readiness as the exact canonical runtime daemon running under Android AID_INET UID 3003, owning
  both the TCP LISTEN and UDP bound sockets at `127.0.0.1:5354`, and returning the exact locally
  synthesized NXDOMAIN frame for a bounded, upstream-independent Firefox-canary query. Socket inodes
  are correlated from `/proc/net/{tcp,udp}` to `/proc/<pid>/fd`; status exposes listener ownership,
  local DNS functionality, and upstream resolution as separate signals.
- Preflight the real 2.1.18 configuration and resolver sources with `-check` while global DNS stays
  fail-open, with a 660-second hard limit covering the default source/signature fetch budget. Then
  apply the upstream NetProbe semantics exactly (`0` skips, negative values map to 3600 seconds,
  positive values cap at 3600, and TOML decimal separators are accepted) plus a 30-second listener
  stabilization margin. Policy is never installed before this bounded initialization succeeds.
  Module disable, removal, or shutdown cancels both an in-flight preflight and the later listener
  readiness wait immediately instead of waiting for their full timeouts.
- Record upstream reachability as online/offline and report an otherwise healthy local service as
  degraded during flight mode, Wi-Fi loss, or resolver outages. The watchdog does not restart for
  those upstream-only failures and suppresses false alerts during the bounded starting state.
- Expose distinct cold-start failure states for configuration errors, missing resolver source/cache
  data, early process exit, listener timeout, cleanup failure, and policy installation failure.
  The upstream `Missing cache file for source` message is correctly treated as a missing TOML key,
  while `Unable to retrieve source [...]` is treated as unavailable source/cache data. Successful
  recovery and intentional stop clear the previous failure.
- Add capped watchdog recovery backoff (60, 120, 240, 480, then 900 seconds by default). Healthy
  recovery, an intentional stop, a starting daemon, and concurrent manual control reset the delay;
  a healthy local daemon with an offline upstream is still never restarted.

### DNS integration policies and firewall ownership

- Add root-only, exactly parsed `strict` and `upstream_only` integration modes. Missing state
  defaults to the historical `strict` behavior; malformed, multiline, CRLF, symlinked, or
  non-regular state fails closed and is never sourced as shell input.
- Make live mode changes transactional and commit the mode state last. Switching modes preserves
  the daemon PID, rolls policy back on failure, and never starts a daemon that was already stopped.
- In `strict`, save/disable Android Private DNS and install module-owned IPv4 redirection and IPv6
  plaintext-DNS blocking only after local readiness. In `upstream_only`, expose only
  `127.0.0.1:5354`, restore Private DNS, restore `route_localnet`, and leave global firewall policy
  to the user's VPN or DNS frontend.
- Stop deleting indistinguishable direct IPv6 `REJECT` rules. Apply/remove/health manage fixed-name
  chains only when a random generation token is present in both chains and in a current-boot,
  root-only ownership marker. Exact v0.9.0 chains may be adopted only when the installer also
  produced a current-boot marker from a trusted old `module.prop`; other same-name or replacement
  chains are preserved and strict mode fails closed. Strict health verifies the complete ordered
  chain shape, OUTPUT jump order, loopback exemption, and `route_localnet=1`.
- Releases v0.6.0 through v0.8.0 used generic direct IPv6 `REJECT` rules whose individual ownership cannot
  be distinguished from identical VPN/firewall rules. A trusted legacy install records a reboot
  requirement, but v0.9.1 deliberately does not delete those rules in place; the required
  module-manager reboot clears the per-boot netfilter state safely.
- Return `not_applicable` from the sampled system-DNS log-visibility test in `upstream_only`, where
  the module does not claim system-wide interception. Its legacy result names remain API-compatible,
  while the WebUI now states that samples cannot prove all DNS paths or app-owned DoH/DoT behavior.

### Configuration safety and verification

- Replace quick-mode's in-place `sed` sequence with a conservative POSIX-AWK TOML lexer/rewriter.
  It scopes owned keys to the root table, recognizes whitespace-prefixed table boundaries, ignores
  header-like text inside quoted strings, preserves nested same-name keys and unrelated bytes, and
  rejects missing, duplicate, multiline, commented, or ambiguous owned syntax.
- Stage and validate a preset beside the live TOML with dnscrypt-proxy `-check`, preserving relative
  cache/list paths; back up the original, atomically install the candidate, and restore/restart the
  byte-identical old config if the new daemon fails to start. A failed rollback is reported as
  `rollback_failed` instead of being presented as a successful restore.
- Keep the canonical TOML, managed lists, and optional subscriptions in a root-only `0700`
  directory at mode `0600`. Publish only a disposable, UID-3003-owned read-only execution snapshot;
  keep mutable caches and query/NX logs in a separate UID-3003-owned `0700` data directory and the
  main service log root-only. Same-directory stage, backup and restore files use `mktemp`/O_EXCL and
  are revalidated by regular-file, symlink, owner, mode and device/inode identity checks before
  validation and atomic commit.
- Fail closed at every control, boot-service, and downloaded-binary validation entry when the canonical
  TOML, four managed lists, or optional subscriptions file has an unsafe type, owner, group, or
  mode. Query/NX-log diagnostics create bounded snapshots under UID 3003 before root parses them;
  root never follows the daemon-controlled source pathname after validation. Every real `-resolve`
  diagnostic runs as UID 3003 against a disposable snapshot, and interactive local, direct, and
  system-resolver diagnostic commands now have hard timeouts.
- Do not automatically copy configuration, lists, or subscriptions from v0.9.0 and older. v0.9.0
  made the source directory writable by UID 3003, so a compromised old daemon could pre-seed
  root-opened log/TLS-key paths or race migration; earlier layouts do not carry the new hardened
  provenance. Upgrades install audited defaults and explicitly require operators to export/record
  settings before flashing and re-apply them after reboot. Only exact root-owned state from an
  already hardened layout is eligible for migration.
- During root-manager staging, verify the downloaded release-asset digest and reported binary version,
  but defer the configuration/source `-check` until first boot creates the traversable canonical
  runtime tree. Normal on-device updates continue to validate candidates against the live runtime
  configuration before commit.
- Route save-config, resolver changes, quick modes, imports, cold-start preflight, and downloaded
  binary compatibility checks through a common 660-second-capped, shutdown-cancellable `-check`.
  Missing validators fail closed, and TERM-to-KILL escalation revalidates the full NUL-delimited
  parent/child argv immediately before SIGKILL to protect against PID reuse.
- Extend dash and BusyBox ash coverage for the upstream child argv, UID/socket/handler readiness, exact
  mode-state parsing, live and stopped mode transitions, commit failure rollback, startup ordering,
  real 2.1.18 source-error text, NetProbe boundaries, token-bound firewall generations and
  third-party preservation, managed-input/log symlinks, TOML boundaries/idempotence,
  symlink/inode replacement, restart rollback, and watchdog backoff/reset.

### Validation scope

- Portable shell syntax, ShellCheck, updater/control harnesses, WebUI bridge invariants, metadata,
  and runtime-only ZIP layout are automated. Xiaomi 14T Pro / Android 16 and named VPN/fake-IP/TUN
  combinations remain manual real-device acceptance items and are not claimed as CI coverage; the
  shipped real-device matrix marks every v0.9.1 scenario `NOT RUN` until evidence is recorded.
- SELinux execution/access behavior and lifecycle compatibility of the persistent `/data/local`
  runtime tree remain `NOT RUN` on Magisk, KernelSU, and APatch, including the Xiaomi 14T Pro /
  Android 16 reference environment. v0.9.1 makes no compatibility claim for those combinations.

## v0.9.0 (2026-08-29)

### Reliability and Android lifecycle

- Fixed configuration-backup pruning so only the five newest backups are retained.
- Reworked subscription merging around an explicit managed section. Updating or disabling a subscription now removes stale generated entries without consuming user-maintained rules, and a failed download leaves the previous list untouched.
- Made IPv4 and IPv6 firewall installation idempotent, removed duplicate legacy rules, verified every required rule, and restored the pre-existing `route_localnet` value on stop.
- Replaced globally allowlisted plaintext-DNS destinations with a dedicated Android AID_INET (`3003`) owner exemption for dnscrypt-proxy itself.
- Added bounded readiness and health checks before claiming DNS protection, with automatic firewall repair if Android recreates its networking tables.
- Fixed exact PID validation so control scripts and reused PIDs cannot be mistaken for dnscrypt-proxy.
- Added a single-instance watchdog with tracked shutdown, independent notification throttling, repeated recovery attempts, and clean disable/uninstall handling.
- Preserve user configuration and list inputs across KernelSU/APatch staged module upgrades while excluding runtime files, resolver caches, and privacy-sensitive logs.
- Save the original Android Private DNS mode/provider before starting and restore it on stop, disable, failed start, or uninstall.

### Configuration, subscriptions, and diagnostics

- Added portable standalone/BusyBox base64 fallbacks for every import, export, subscription, and list operation.
- Empty lists in an imported backup now correctly clear existing lists.
- Added an atomic, validated `save-list-b64` control action used by the WebUI.
- Resolver lists now trim whitespace and reject empty or unsafe entries.
- Resolver latency reports now use dnscrypt-proxy's actual upstream startup probes instead of cached local lookups; non-portable `nslookup -port` usage was removed.
- The DNS leak test now follows the configured query/NX log paths and reports when the required log is disabled.
- Query statistics now parse the official TSV columns, count only `REJECT` and `DROP` return codes as blocked, escape JSON domain data, and return no data for unsupported log formats.

### Update and WebUI security

- Replaced the nonexistent, fail-open `minisign.txt` path with mandatory SHA-256 comparison against the exact GitHub release-asset digest. Missing, malformed, unavailable, or mismatched hashes now abort before extraction.
- Validate the downloaded executable's exact archive path, version, executable permission, and active configuration before atomically replacing the installed binary.
- Running services are restarted after an update; restart failure restores the previous binary and version state where possible, and failed installs do not start a 24-hour update cooldown.
- Control and updater transactions now share a validated inherited lock, preventing self-deadlock when a service start must recover a missing binary.
- WebUI shell failures now propagate through a checked exit-status bridge instead of being displayed as successes.
- WebUI list writes are atomic, failed subscription/resolver saves no longer show success, and real-device telemetry failures no longer fall back to fabricated demo data.
- Static resources use relative paths for compatibility with both official KernelSU/APatch WebUI roots and subdirectory/file-based hosts.

### Module and release quality

- Revalidated the ZIP layout, module metadata, lifecycle entry points, permissions, update descriptor, and WebUI structure against current KernelSU and APatch implementations.
- The update descriptor now points to raw Markdown instead of a GitHub HTML release page.
- Expanded dash and BusyBox ash regression coverage for control, firewall, subscription, updater, WebUI bridge, and lifecycle behavior.

## v0.8.0 (2026-08-18)

- Separated module `vX.Y.Z` releases from the independently tracked upstream dnscrypt-proxy version.
- Added crash-safe updater locking and dash/BusyBox ash CI coverage.
- Switched future installations to the stable latest-release update descriptor.

## v0.7.0 (2026-07-23)

- Added the DNS leak test, service watchdog notifications, and persistent WebUI theme selection.

## v0.6.0 (2026-06-26)

- Added the first transparent DNS-redirection, IPv6 leak-prevention, WebUI hardening, and update-integrity safeguards.
