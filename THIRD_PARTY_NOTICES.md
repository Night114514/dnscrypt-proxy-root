# Third-party notices

The module's own code is licensed under the GNU Affero General Public License,
version 3 or later; see `LICENSE`. The components below are contained in this
distribution or installed by it, and remain under their own terms.

## Magisk module installer

- Distributed file: `META-INF/com/google/android/update-binary`
- Upstream project: Magisk, <https://github.com/topjohnwu/Magisk>
- Source revision: `37063225d4f344a8f41de8201f679e57098cb7e6`
- Upstream path: `scripts/module_installer.sh`
- Git blob identity: `28b48e580a9b605038bd3de15c5aba08d2258b14`
- Local modifications: none; the distributed file is a verbatim copy
- License: GNU General Public License, version 3 or later (`GPL-3.0-or-later`)
- License text: `LICENSES/GPL-3.0-or-later.txt`

`update-binary` is a shell script, so the distributed file is also its source.
Magisk publishes the same script under the upstream path. With the revision,
recipients can verify this and get the rest of Magisk's source from the upstream
project.

Section 13 of the GNU AGPL permits combining this script with the module. The
script itself stays under the GNU GPL.

## dnscrypt-proxy

- Installed component: dnscrypt-proxy executable
- Upstream project: dnscrypt-proxy, <https://github.com/DNSCrypt/dnscrypt-proxy>
- Installed version: the latest official release at the time of installation or
  update
- Distribution boundary: the executable is not included in the module ZIP; the
  installer/updater downloads the matching official release asset on device
- Included in the ZIP: `config/dnscrypt-proxy.toml` uses option names and
  default values from upstream's example configuration
- License: ISC
- License text: `LICENSES/ISC-dnscrypt-proxy.txt`

The module's updater verifies the upstream asset digest published with the
release before installing it. An upstream checksum authenticates consistency
with that release channel; it is not an independent project signature.

## Material Symbols

- Distributed files: the icons inside `webroot/index.html` and its source
  `webui/src/index.html`
- Upstream project: Material Symbols by Google,
  <https://github.com/google/material-design-icons>
- Source revision: `10ecc14790612ca8fd164e3f4ffe9c16fc50d5b7`
- Upstream path: `symbols/web/<name>/materialsymbolsrounded/`
- Local modifications: only the path of each icon was copied, into one SVG element
  with a `<symbol>` for each. `home_fill` and `settings_fill` are the filled
  versions, and `power` is `power_settings_new`
- License: Apache License, version 2.0 (`Apache-2.0`)
- License text: `LICENSES/Apache-2.0.txt`

## WebUI

Apart from these icons, the WebUI under `webui/src/` and its identical copy under
`webroot/` use browser platform APIs only. The package manifest has no runtime or
development dependencies.
