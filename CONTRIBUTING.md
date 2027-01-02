# Contributing

Issues and pull requests are welcome in English or Chinese.

## Layout

| Path | Content |
|---|---|
| `scripts/` | The backend: `dnscrypt-control.sh` handles every command, `common.sh` holds shared functions, `update-dnscrypt.sh` downloads dnscrypt-proxy, and `watchdog.sh` keeps the service running. |
| `service.sh`, `post-fs-data.sh`, `customize.sh`, `uninstall.sh`, `action.sh` | Entry points for the root manager. |
| `config/` | Template for a new installation. |
| `webui/src/` | The WebUI, without any dependency. |
| `webroot/` | A generated copy of `webui/src/`. Do not edit it. |
| `tests/` | Tests with stand-ins for Android's tools. |
| `docs/` | [Reference](docs/reference.md) and device test reports. |

## Rules

- Shell code must run in Android's mksh, in BusyBox ash, and in dash. Avoid bash features.
- After a change in `webui/src/`, run `node webui/build.mjs` and commit `webroot/` as well.
- Keep `README.md`, `README.zh-TW.md`, and `README.zh-CN.md` the same in content, and likewise
  `docs/reference.md` and `docs/reference.zh-TW.md`.
- Add a line under `## Unreleased` in [CHANGELOG.md](CHANGELOG.md).

## Checks

```sh
node webui/build.mjs --check
node tests/test-webui-bridge.js
node tests/test-webui-page.js
node tests/test-release.js
TEST_SHELL_KIND=dash dash tests/test-dnscrypt-control.sh
DNSCRYPT_UPDATE_INTERVAL_SECONDS=0 TEST_SHELL_KIND=dash dash tests/test-update-dnscrypt.sh
```

For the other shells, replace `dash` with `mksh`, or use `TEST_SHELL_KIND=busybox-ash busybox ash`.
CI runs all three, together with ShellCheck and a test of the resolver presets:

```sh
DNSCRYPT_PROXY_TEST_BIN=/path/to/dnscrypt-proxy \
DNSCRYPT_RESOLVER_CACHE=/path/to/resolver-lists \
node tests/test-resolver-presets.js
```

The second path needs `public-resolvers`, `relays`, `odoh-servers`, and `odoh-relays` from
[dnscrypt-resolvers](https://github.com/DNSCrypt/dnscrypt-resolvers/tree/master/v3), each with its
`.md` and `.md.minisig` file.

These tests cannot replace a real phone. If you test on one, please say which phone, Android version,
root manager, and mode you used.

## Releases

The **Auto Update dnscrypt-proxy** workflow runs the tests, raises the version, moves the unreleased
changelog entries to it, and publishes the ZIP. It releases only the commit that passed the tests and
stops if `master` has changed in the meantime.

## License

Contributions are licensed like the project, under the [GNU AGPL, version 3 or later](LICENSE). Start
every new source file with the two `SPDX` lines that the existing files have.
