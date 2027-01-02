#!/usr/bin/env node
// SPDX-FileCopyrightText: 2026 Night114514
// SPDX-License-Identifier: AGPL-3.0-or-later
'use strict';

const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const root = path.resolve(__dirname, '..');
const read = (relativePath) => fs.readFileSync(path.join(root, relativePath), 'utf8');
const exists = (relativePath) => fs.existsSync(path.join(root, relativePath));

// module.prop is the single source of the release version. The auto-update
// workflow rewrites it, so nothing below may name a particular version.
const moduleProp = new Map(read('module.prop').split('\n')
  .filter((line) => line.includes('='))
  .map((line) => [line.slice(0, line.indexOf('=')), line.slice(line.indexOf('=') + 1)]));
const version = moduleProp.get('version');
const versionCode = moduleProp.get('versionCode');
assert.match(version, /^v\d+\.\d+\.\d+$/, 'module.prop version is not vX.Y.Z');
assert.match(versionCode, /^[1-9]\d*$/, 'module.prop versionCode is not a positive integer');

const control = read('scripts/dnscrypt-control.sh');
assert.match(control, /^get_list\(\) \{/m,
  'the module must read canonical lists through a validated backend command');
assert.match(control, /^config_apply_state\(\) \{/m,
  'status must expose whether canonical inputs are pending application');
assert.match(control, /get-list\) get_list /,
  'the get-list backend function is not reachable from the command dispatcher');
assert.match(control, /"comparison_scope":"%s"/,
  'DNS diagnostics do not describe whether the comparison is policy-affected');
assert.match(control, /^subscriptions_json_to_pairs\(\) \{/m,
  'subscription payloads do not have a portable strict-schema parser');
assert.match(control, /canonical generation already has pending or unavailable changes/,
  'list apply does not refuse an unrelated pending generation before commit');

for (const sourcePath of [
  'webui/package.json',
  'webui/package-lock.json',
  'webui/build.mjs',
  'webui/src/index.html',
  'webui/src/bridge.js',
  'webui/src/app.js',
  'webui/src/styles.css',
]) {
  assert.ok(exists(sourcePath), `rebuildable WebUI source is missing: ${sourcePath}`);
}

const bridgeSource = read('webui/src/bridge.js');
assert.doesNotMatch(bridgeSource, /_test\s*:/,
  'production WebUI bridge exposes an internal raw-command test hook');

const webuiPackage = JSON.parse(read('webui/package.json'));
assert.deepEqual(webuiPackage.dependencies || {}, {},
  'the replacement WebUI must not add untracked runtime dependencies');
assert.deepEqual(webuiPackage.devDependencies || {}, {},
  'the deterministic WebUI build must not depend on an untracked toolchain');

for (const sourcePath of ['webui/src/index.html', 'webui/src/app.js', 'webui/src/bridge.js']) {
  assert.doesNotMatch(read(sourcePath), /\bv\d+\.\d+\.\d+\b/,
    `${sourcePath} hard-codes a module version; use module_version from the status command`);
}

const indexHtml = read('webroot/index.html');
assert.match(indexHtml, /\.\/assets\/bridge\.js/,
  'generated WebUI entry does not load the audited bridge');
assert.match(indexHtml, /\.\/assets\/app\.js/,
  'generated WebUI entry does not load the application');
assert.doesNotMatch(indexHtml, /index-CD85Tj2j|index-BRNBHrsZ|addons\//,
  'generated WebUI still references the unrebuildable legacy bundle');

const shippedJavaScript = fs.readdirSync(path.join(root, 'webroot', 'assets'))
  .filter((name) => name.endsWith('.js'))
  .map((name) => read(path.join('webroot', 'assets', name)))
  .join('\n');
assert.doesNotMatch(shippedJavaScript,
  /react(?:-dom|-jsx-runtime)?\.development\.js|\/home\/ubuntu\/dnscrypt_proxy_root_webui/,
  'release WebUI still contains a development framework build or source-machine paths');

for (const legalPath of [
  'LICENSE',
  'THIRD_PARTY_NOTICES.md',
  'LICENSES/Apache-2.0.txt',
  'LICENSES/GPL-3.0-or-later.txt',
  'LICENSES/ISC-dnscrypt-proxy.txt',
]) {
  assert.ok(exists(legalPath), `release legal material is missing: ${legalPath}`);
  assert.ok(read(legalPath).trim().length > 0, `release legal material is empty: ${legalPath}`);
}

assert.match(read('LICENSE'), /^ +GNU AFFERO GENERAL PUBLIC LICENSE\n +Version 3, 19 November 2007\n/,
  'LICENSE is not the GNU AGPL version 3');
for (const sourcePath of [
  'action.sh', 'customize.sh', 'post-fs-data.sh', 'service.sh', 'uninstall.sh',
  ...fs.readdirSync(path.join(root, 'scripts')).map((name) => `scripts/${name}`),
  'webui/build.mjs', 'webui/src/app.js', 'webui/src/bridge.js', 'webui/src/icon.svg',
  'webui/src/index.html', 'webui/src/styles.css',
]) {
  assert.match(read(sourcePath).split('\n').slice(0, 4).join('\n'),
    /SPDX-License-Identifier: AGPL-3\.0-or-later/, `${sourcePath} does not state its license`);
}
for (const sourcePath of ['webui/src/index.html', 'webui/src/app.js']) {
  assert.doesNotMatch(read(sourcePath), /\bMIT\b/, `${sourcePath} still names the former license`);
}
assert.equal(JSON.parse(read('webui/package.json')).license, 'AGPL-3.0-or-later',
  'webui/package.json names another license');

const notices = read('THIRD_PARTY_NOTICES.md');
assert.match(notices, /28b48e580a9b605038bd3de15c5aba08d2258b14/,
  'Magisk installer blob identity is missing from third-party notices');
assert.match(notices, /37063225d4f344a8f41de8201f679e57098cb7e6/,
  'Magisk source revision is not pinned in third-party notices');
assert.match(notices, /`GPL-3\.0-or-later`/,
  'the copied Magisk installer license is not identified precisely');
assert.match(notices, /^## Material Symbols$/m, 'the source of the WebUI icons is not stated');
assert.match(notices, /`Apache-2\.0`/, 'the license of the WebUI icons is not identified precisely');

const autoUpdate = read('.github/workflows/auto-update.yml');
assert.match(autoUpdate, /ref:\s+\$\{\{ github\.sha \}\}/,
  'auto-update packaging is not pinned to the commit that passed verification');
assert.doesNotMatch(autoUpdate, /ref:\s+master/,
  'auto-update still checks out a moving master branch after verification');

assert.match(read('.github/workflows/test.yml'), /node tests\/test-release\.js/,
  'the release contract is not enforced by the reusable CI workflow');

for (const workflowPath of [
  '.github/workflows/auto-update.yml',
  '.github/workflows/release.yml',
]) {
  const workflow = read(workflowPath);
  assert.match(workflow, /THIRD_PARTY_NOTICES\.md/,
    `${workflowPath} does not package third-party notices`);
  assert.match(workflow, /LICENSES/,
    `${workflowPath} does not package the license directory`);
  assert.match(workflow, /node webui\/build\.mjs --check/,
    `${workflowPath} does not prove that shipped WebUI assets are reproducible`);
  // A release stops when a file it checks in the ZIP is missing, so notice a
  // renamed file here instead of on release day.
  const checkedFiles = [...workflow.matchAll(/for (?:EXECUTABLE|DATA_FILE) in \\\n([\s\S]*?)\n\s+do\n/g)]
    .flatMap(([, names]) => names.split(/[\s\\]+/).filter(Boolean));
  assert.ok(checkedFiles.length > 20, `${workflowPath} no longer checks the files in the ZIP`);
  for (const name of checkedFiles) {
    assert.ok(exists(name), `${workflowPath} expects a file that does not exist: ${name}`);
  }
  assert.match(workflow, /module changelog\]\([^)]*CHANGELOG\.md\)/,
    `${workflowPath} does not link the module changelog on the release page`);
}

const update = JSON.parse(read('update.json'));
assert.equal(update.version, version, 'update.json version differs from module.prop');
assert.equal(update.versionCode, Number(versionCode), 'update.json versionCode differs from module.prop');
assert.equal(update.zipUrl,
  `https://github.com/Night114514/dnscrypt-proxy-root/releases/download/${version}/dnscrypt-proxy-root-${version}.zip`,
  'update.json ZIP URL does not point at the module.prop version');
assert.equal(update.changelog,
  `https://raw.githubusercontent.com/Night114514/dnscrypt-proxy-root/${version}/CHANGELOG.md`,
  'update.json changelog URL does not point at the module.prop version');

const headings = read('CHANGELOG.md').split('\n').filter((line) => line.startsWith('## '));
const releases = headings.filter((line) => line !== '## Unreleased');
assert.ok(headings.length - releases.length <= 1, 'CHANGELOG.md has more than one Unreleased section');
assert.ok(headings.indexOf('## Unreleased') <= 0, 'the Unreleased section is not at the top of CHANGELOG.md');
assert.ok(releases[0].startsWith(`## ${version} (`) && /\(\d{4}-\d{2}-\d{2}\)$/.test(releases[0]),
  `the newest CHANGELOG.md release is not a dated ${version} entry: ${releases[0]}`);

const upstreamVersion = read('.github/upstream-version').trim();
assert.match(upstreamVersion, /^\d+\.\d+\.\d+$/, 'the tracked dnscrypt-proxy version is malformed');
assert.ok(moduleProp.get('description').endsWith(`Installed dnscrypt-proxy: ${upstreamVersion}.`),
  'module.prop does not describe the tracked dnscrypt-proxy version');

// Documentation: every relative link leads somewhere, and the translations of
// the README keep the same sections.
const headingLines = (text) => text.replace(/^```[\s\S]*?^```/gm, '').split('\n')
  .filter((line) => /^#{1,6} /.test(line));
const headingAnchors = (text) => headingLines(text).map((line) => line.replace(/^#+ /, '').trim()
  .toLowerCase().replace(/[^\p{L}\p{N}\p{M} _-]/gu, '').replace(/ /g, '-'));
const markdown = (relativePath) => read(relativePath).replace(/\r\n/g, '\n');
const readmes = ['README.md', 'README.zh-TW.md', 'README.zh-CN.md'];
const documents = [...readmes, 'CONTRIBUTING.md', 'THIRD_PARTY_NOTICES.md', 'CHANGELOG.md',
  ...fs.readdirSync(path.join(root, 'docs')).filter((name) => name.endsWith('.md')).map((name) => `docs/${name}`)];
for (const documentPath of documents) {
  for (const [, target] of markdown(documentPath).matchAll(/\]\((?!https?:)([^)\s]+)\)/g)) {
    const [file, anchor] = target.split('#');
    const linkedPath = file ? path.posix.join(path.posix.dirname(documentPath), file) : documentPath;
    assert.ok(exists(linkedPath), `${documentPath} links a missing file: ${target}`);
    assert.ok(!anchor || headingAnchors(markdown(linkedPath)).includes(decodeURIComponent(anchor)),
      `${documentPath} links a missing section: ${target}`);
  }
}
const readmeOutline = (relativePath) => headingLines(markdown(relativePath)).map((line) => line.replace(/ .*/, '')).join(' ');
for (const translation of readmes.slice(1)) {
  assert.equal(readmeOutline(translation), readmeOutline('README.md'),
    `${translation} has other sections than README.md`);
}
assert.match(read('README.md'), /REAL_DEVICE_ACCEPTANCE_2026-09-29_KernelSU_Xiaomi14TPro\.md/,
  'README does not link the published physical-device acceptance evidence');

console.log(`${version} release contract passed.`);
