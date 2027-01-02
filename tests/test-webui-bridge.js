#!/usr/bin/env node
// SPDX-FileCopyrightText: 2026 Night114514
// SPDX-License-Identifier: AGPL-3.0-or-later
'use strict';

const assert = require('node:assert/strict');
const childProcess = require('node:child_process');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const vm = require('node:vm');
const {TextDecoder, TextEncoder} = require('node:util');

const rootDir = path.resolve(__dirname, '..');
const bridgePath = path.join(rootDir, 'webui', 'src', 'bridge.js');
const appPath = path.join(rootDir, 'webui', 'src', 'app.js');
const indexPath = path.join(rootDir, 'webui', 'src', 'index.html');
const bridgeSource = fs.readFileSync(bridgePath, 'utf8');
const appSource = fs.readFileSync(appPath, 'utf8');
const indexSource = fs.readFileSync(indexPath, 'utf8');
assert.ok(indexSource.includes('metadata filtering: advertised no-logging and DNSSEC properties'),
  'Privacy copy must describe advertised metadata, not a no-logging guarantee');
assert.ok(appSource.includes('宣告不記錄日誌') && appSource.includes('声明不记录日志'),
  'Translated privacy copy must describe the resolver declaration');
assert.ok(indexSource.includes('Curated low-latency / non-filtering-oriented candidates.'),
  'Fastest copy must describe curated candidates, not property enforcement');
assert.ok(indexSource.includes('Curated family-filtering resolvers.'),
  'Family copy must describe curated resolvers');
assert.ok(!appSource.includes('家庭安全过滤解析器预设。') && !appSource.includes('家庭安全過濾解析器預設。'),
  'Translated family copy must also describe curated selection');
const marker = '__DPR_EXIT_7d393ba6__';

function encodeBinary(value) {
  return Buffer.from(value, 'binary').toString('base64');
}

function decodeBinary(value) {
  return Buffer.from(value, 'base64').toString('binary');
}

function loadBridge(nativeExec, {textCodec = true} = {}) {
  const host = {
    atob: decodeBinary,
    btoa: encodeBinary,
  };
  if (textCodec) Object.assign(host, {TextDecoder, TextEncoder});
  if (nativeExec !== undefined) {
    host.ksu = {exec: (...args) => nativeExec(host, ...args)};
  }
  const context = {window: host};
  vm.createContext(context);
  vm.runInContext(bridgeSource, context, {filename: bridgePath});
  return {bridge: context.DnscryptBridge, host};
}

function liveCallbacks(host) {
  return Object.keys(host).filter((name) => name.startsWith('dpr_exec_'));
}

// Runs the bridge's commands in a real shell, with stubSource as the control script.
// The shell reads them from its stdin and does not get SIGPIPE, like the child process
// of an Android app. The output is reported like BakaSU and APatch do: line by line, each
// line inside a "javascript:" URL. Such a URL decodes %XX and is ignored above 2 MiB.
function loadSpawnBridge(stubSource) {
  const directory = fs.mkdtempSync(path.join(os.tmpdir(), 'dpr-bridge-'));
  const stub = path.join(directory, 'control.sh');
  fs.writeFileSync(stub, stubSource);
  const runtime = loadBridge(() => { throw new Error('exec blocks the page until the command ends'); });
  runtime.running = 0;
  runtime.mostRunning = 0;
  runtime.close = () => fs.rmSync(directory, {recursive: true});
  runtime.host.ksu.spawn = (command, args, options, callbackName) => {
    runtime.running += 1;
    runtime.mostRunning = Math.max(runtime.mostRunning, runtime.running);
    const words = [command, ...JSON.parse(args)].join(' ');
    JSON.parse(options);
    const child = childProcess.spawn('sh', {stdio: ['pipe', 'pipe', 'ignore']});
    child.stdin.end(`trap '' PIPE; ${words.replace(/\/data\/adb\/modules\/[^']+/, stub)}\n`);
    const chunks = [];
    child.stdout.on('data', (chunk) => chunks.push(chunk));
    child.on('close', (code) => {
      const lines = Buffer.concat(chunks).toString('utf8').split(/\r\n|\r|\n/);
      if (lines[lines.length - 1] === '') lines.pop();
      for (const line of lines) {
        if (line.length > 2 * 1024 * 1024) continue;
        runtime.host[callbackName].stdout.emit('data', line.replace(/%([0-9a-f]{2})/gi,
          (_, hex) => String.fromCharCode(Number.parseInt(hex, 16))));
      }
      runtime.running -= 1;
      runtime.host[callbackName].emit('exit', code);
    });
  };
  return runtime;
}

function spawnCallbacks(host) {
  return Object.keys(host).filter((name) => name.startsWith('dpr_'));
}

async function testSpawn() {
  const text = loadSpawnBridge("printf '# 100%% %%41 \\345\\273\\243\\345\\221\\212\\n\\nads.example\\r\\nlast\\n'\n");
  assert.equal(await text.bridge.control('get-list', ['blocked-names']), '# 100% %41 廣告\n\nads.example\nlast\n',
    'spawn output was changed on its way to the page');
  assert.deepEqual(spawnCallbacks(text.host), [], 'spawn callback registration leaked after completion');
  text.close();

  const large = loadSpawnBridge("awk 'BEGIN { for (i = 0; i < 212000; i++) printf \"host%d.ads.example\\n\", i }'\n");
  const list = await large.bridge.control('get-list', ['blocked-names']);
  assert.ok(list.length > 3 * 1024 * 1024 && list.endsWith('host211999.ads.example\n'),
    'a list of more than 2 MiB did not reach the page');
  large.close();

  const saving = loadSpawnBridge('[ "$1 $2 $4" = "save-list-b64 blocked-names apply" ] || exit 1\n'
    + 'case "$3" in -) base64 -d ;; "") echo "empty list" ;; esac\n');
  assert.ok(await saving.bridge.saveList('blocked-names', list, true) === list,
    'a list that is too large for one argument did not reach the backend unchanged');
  assert.equal(await saving.bridge.saveList('blocked-names', '', true), 'empty list\n',
    'the backend cannot tell an empty list from a lost one');
  saving.close();

  const refusing = loadSpawnBridge('echo refused; exit 1\n');
  await assert.rejects(refusing.bridge.saveList('blocked-names', list), {message: 'refused'},
    'a refused save shows more than its reason');
  refusing.close();

  const failing = loadSpawnBridge('echo "out: $1"; echo "err: $1" >&2; exit 3\n');
  await assert.rejects(failing.bridge.control('start'), /err: start/, 'a failed spawn lost its diagnostics');
  failing.close();

  const slow = loadSpawnBridge('sleep 0.2; [ "$1" != stop ] || exit 1; echo "$1"\n');
  const results = await Promise.allSettled(['start', 'stop', 'restart'].map((action) => slow.bridge.control(action)));
  assert.deepEqual(results.map((result) => result.value || result.reason.message),
    ['start\n', 'Command failed with exit status 1', 'restart\n'], 'queued commands returned wrong results');
  assert.equal(slow.mostRunning, 1, 'commands ran at the same time, so the backend lock would refuse one of them');
  slow.close();

  const watching = loadSpawnBridge('[ "$1" = logs ] || sleep 1; echo "$1"\n');
  const finished = [];
  await Promise.all(['restart', 'logs'].map((action) => watching.bridge.control(action).then(() => finished.push(action))));
  assert.deepEqual(finished, ['logs', 'restart'], 'the logs cannot be read while another command runs');
  watching.close();

  const starting = loadSpawnBridge('sleep 6 > /dev/null 2>&1 &\necho started\n');
  const startedAt = Date.now();
  assert.equal(await starting.bridge.control('start'), 'started\n', 'starting the daemon lost the output');
  assert.ok(Date.now() - startedAt < 5000, 'a command that starts the daemon does not end before the daemon does');
  starting.close();

  const denied = loadBridge(() => { throw new Error('unused'); });
  denied.host.ksu.spawn = () => { throw new Error('root access denied'); };
  await assert.rejects(denied.bridge.control('status'), /root access denied/, 'a refused spawn was not reported');
  assert.deepEqual(spawnCallbacks(denied.host), [], 'a refused spawn leaked its callback');
}

// Runs the real page script on a stand-in document in which every element exists.
// Reports the files the page offers for download and the messages it shows. Its clock
// only moves in wait().
async function loadPage(bridge, storage = {}) {
  const elements = new Map();
  const blobs = new Map();
  const downloads = [];
  const messages = [];
  const listeners = {};
  let timers = [];
  let timerId = 0;
  let now = 0;
  const settle = () => new Promise(setImmediate);
  const element = () => ({
    value: '', textContent: '', dataset: {}, listeners: {}, lastElementChild: {},
    classList: {add() {}, remove() {}, toggle() {}, contains: () => false},
    setAttribute() {}, removeAttribute() {}, remove() {},
    appendChild(child) { messages.push(child.textContent); },
    addEventListener(type, listener) { this.listeners[type] = listener; },
    click() { downloads.push({name: this.download, blob: blobs.get(this.href)}); },
  });
  const byId = (id) => {
    if (!elements.has(id)) elements.set(id, element());
    return elements.get(id);
  };
  const panels = ['overview', 'logs'].map((viewPanel) => ({...element(), dataset: {viewPanel}}));
  const window = {
    DnscryptBridge: {available: () => true, ...bridge},
    document: {
      getElementById: byId, createElement: element, documentElement: {dataset: {}}, hidden: false,
      querySelectorAll: (selector) => (selector === '[data-view-panel]' ? panels : []),
    },
    location: {hash: ''}, history: {replaceState() {}}, navigator: {language: 'en'},
    localStorage: {getItem: (key) => (key in storage ? storage[key] : null), setItem(key, value) { storage[key] = value; }},
    addEventListener(type, listener) { listeners[type] = listener; }, Blob,
    setTimeout(callback, delay) { timerId += 1; timers.push({id: timerId, callback, at: now + delay}); return timerId; },
    clearTimeout(id) { timers = timers.filter((timer) => timer.id !== id); },
    URL: {createObjectURL: (blob) => { blobs.set(`blob:${blobs.size}`, blob); return `blob:${blobs.size - 1}`; }, revokeObjectURL() {}},
  };
  vm.runInNewContext(appSource, {window}, {filename: appPath});
  await settle();
  return {
    downloads, messages,
    async open(view) { window.location.hash = `#${view}`; listeners.hashchange(); await settle(); },
    hide(hidden) { window.document.hidden = hidden; },
    async wait(duration) {
      for (const end = now + duration; now < end; now += 100) {
        for (let due; (due = timers.find((timer) => timer.at <= now + 100));) {
          timers = timers.filter((timer) => timer !== due);
          due.callback();
        }
        await settle();
      }
    },
    async turn(id, checked) { byId(id).checked = checked; byId(id).listeners.change({target: byId(id)}); await settle(); },
    async click(id) { await byId(id).listeners.click({currentTarget: byId(id)}); },
    text: (id) => byId(id).textContent,
    type(id, value) { byId(id).value = value; },
  };
}

async function testLogExport() {
  const logs = '===== service.log =====\n伺服器 100% ready\n===== control.log =====\nSubscriptions not applied\n';
  const page = await loadPage({
    status: async () => ({module_version: 'v9.9.9', service_state: 'degraded'}),
    control: async (action, args) => (action === 'logs' && args[0] === '2000' ? logs : ''),
  });
  await page.click('logsExportButton');
  assert.equal(page.downloads.length, 1, 'exporting the logs did not offer one file');
  const text = await page.downloads[0].blob.text();
  assert.match(page.downloads[0].name, /^dnscrypt-proxy-root-logs-\d{8}-\d{6}\.txt$/, 'unexpected log file name');
  assert.ok(text.endsWith(logs), 'the exported file does not contain the unchanged logs');
  assert.match(text, /"module_version": "v9\.9\.9"[^]*"service_state": "degraded"/, 'the exported file does not show the current status');
  assert.ok(page.messages.some((message) => message.includes(page.downloads[0].name)), 'the page does not name the exported file');
}

async function testLogsAutoRefresh() {
  let reads = 0;
  let answer = async () => `read ${reads}\n`;
  const storage = {};
  const bridge = {
    status: async () => ({}),
    control: async (action) => { if (action !== 'logs') return ''; reads += 1; return answer(); },
  };
  const page = await loadPage(bridge, storage);
  const readsDuring = async (duration) => { const before = reads; await page.wait(duration); return reads - before; };
  await page.open('logs');
  assert.equal(await readsDuring(60_000), 0, 'the logs are read although the switch is off');

  await page.turn('logsAutoRefresh', true);
  assert.equal(page.text('logsResult'), 'read 1\n', 'the switch does not show the logs at once');
  assert.equal(await readsDuring(15_000), 3, 'the logs are not read every 5 seconds');
  assert.equal(page.text('logsResult'), 'read 4\n', 'the page does not show the newest logs');

  await page.open('overview');
  assert.equal(await readsDuring(60_000), 0, 'the logs are read although their page is not open');
  await page.open('logs');
  assert.equal(page.text('logsResult'), 'read 5\n', 'opening the page does not show the logs at once');
  page.hide(true);
  assert.equal(await readsDuring(60_000), 0, 'the logs are read although nobody can see them');
  page.hide(false);
  assert.ok(await readsDuring(5_000) > 0, 'the logs are not read after the page is visible again');

  answer = async () => { throw new Error('root access was lost'); };
  await page.wait(5_000);
  assert.equal(page.text('logsResult'), 'root access was lost', 'the page hides why it cannot read the logs');
  await page.wait(60_000);
  assert.deepEqual(page.messages, [], 'the same error is shown again and again');

  const pending = [];
  answer = () => new Promise((resolve) => { pending.push(resolve); });
  assert.equal(await readsDuring(60_000), 1, 'reading starts again before the last time has ended');
  await page.turn('logsAutoRefresh', false);
  await page.turn('logsAutoRefresh', true);
  answer = async () => 'back\n';
  pending.forEach((resolve) => resolve('late\n'));
  await page.wait(5_000);
  assert.equal(page.text('logsResult'), 'back\n', 'the page does not recover');
  assert.equal(await readsDuring(15_000), 3, 'turning the switch off and on again reads the logs twice as often');

  const reopened = await loadPage(bridge, storage);
  await reopened.open('logs');
  assert.equal(reopened.text('logsResult'), 'back\n', 'the page forgets that the switch is on');
  await reopened.turn('logsAutoRefresh', false);
  reads = 0;
  await reopened.wait(60_000);
  assert.equal(reads, 0, 'the switch cannot be turned off');
}

async function testApplySubscriptions() {
  const calls = [];
  const answers = {'apply-subscriptions': async () => 'Subscription 1: 2 rules.\nSubscriptions applied. Total entries: 2\n'};
  const page = await loadPage({
    encodeText: (text) => `encoded:${text}`,
    status: async () => ({}),
    control: async (action, args = []) => {
      calls.push([action, ...args].join(' '));
      return answers[action] ? answers[action]() : '';
    },
  });
  page.type('subscriptionsEditor', '[typed but not saved]');
  calls.length = 0;
  await page.click('applySubscriptionsButton');
  assert.deepEqual(calls, ['save-subscriptions-b64 encoded:[typed but not saved]', 'apply-subscriptions'],
    'the subscriptions on the page were not saved before they were applied');
  assert.match(page.text('subscriptionsResult'), /Subscriptions applied\. Total entries: 2/, 'the page does not keep the result of applying subscriptions');

  answers['apply-subscriptions'] = async () => { throw new Error('Reason: subscription 1 could not be downloaded.'); };
  await page.click('applySubscriptionsButton');
  assert.match(page.text('subscriptionsResult'), /could not be downloaded/, 'the page does not keep the reason when subscriptions were not applied');
  assert.doesNotMatch(page.text('subscriptionsResult'), /applied/, 'the page still shows the previous result');

  answers['save-subscriptions-b64'] = async () => { throw new Error('Subscriptions must be a strict JSON array.'); };
  calls.length = 0;
  await page.click('applySubscriptionsButton');
  assert.equal(calls.length, 1, 'subscriptions that could not be saved were still applied');
  assert.match(page.text('subscriptionsResult'), /strict JSON array/, 'the page does not keep the reason when subscriptions were not saved');
}

async function main() {
  const unavailable = loadBridge(undefined).bridge;
  assert.equal(unavailable.available(), false, 'missing native bridge was reported as available');
  assert.equal('_test' in unavailable, false,
    'production bridge exposes an internal command-execution test hook');
  await assert.rejects(unavailable.control('status'), /bridge is unavailable/,
    'missing native bridge pretended that a control action succeeded');

  let wrappedCommand = '';
  const legacyRuntime = loadBridge((_host, command) => {
    wrappedCommand = command;
    return `first line\nsecond line\n${marker}0`;
  });
  assert.equal(await legacyRuntime.bridge.control('get-config'), 'first line\nsecond line\n',
    'successful command stdout was not preserved');
  assert.match(wrappedCommand, /dnscrypt-control\.sh' 'get-config'/,
    'allowlisted control action did not reach the native bridge');
  assert.match(wrappedCommand, /3>&1/, 'command wrapper does not preserve stdout separately from diagnostics');
  assert.match(wrappedCommand, new RegExp(marker), 'command wrapper does not emit its exit-status sentinel');
  assert.deepEqual(liveCallbacks(legacyRuntime.host), [], 'legacy callback registration leaked after completion');

  const failure = loadBridge(() => `permission denied\n${marker}126`).bridge;
  await assert.rejects(failure.control('get-config'), /permission denied/,
    'non-zero wrapped status did not expose its diagnostic');

  const silentFailure = loadBridge(() => `${marker}7`).bridge;
  await assert.rejects(silentFailure.control('get-config'), /exit status 7/,
    'silent non-zero wrapped status was not actionable');

  const missingStatus = loadBridge(() => 'apparently successful output').bridge;
  await assert.rejects(missingStatus.control('get-config'), /did not return an exit status/,
    'legacy output without a sentinel was accepted');

  const invalidStatus = loadBridge(() => `${marker}not-a-number`).bridge;
  await assert.rejects(invalidStatus.control('get-config'), /invalid exit status/,
    'malformed wrapped status was accepted');

  const embeddedMarker = loadBridge(() => `payload ${marker} text\n${marker}0`).bridge;
  assert.equal(await embeddedMarker.control('get-config'), `payload ${marker} text\n`,
    'parser did not use the final exit-status sentinel');

  const callbackRuntime = loadBridge((host, command, options, callbackName) => {
    assert.equal(options, '{}', 'KernelSU callback options must be valid JSON');
    assert.match(command, /dnscrypt-control\.sh' 'get-config'/,
      'callback bridge received the wrong command');
    host[callbackName](0, `callback output\n${marker}0`, '');
  });
  assert.equal(await callbackRuntime.bridge.control('get-config'), 'callback output\n',
    'current KernelSU callback result was not handled');
  assert.deepEqual(liveCallbacks(callbackRuntime.host), [], 'KernelSU callback registration leaked after completion');

  const callbackFailure = loadBridge((host, _command, _options, callbackName) => {
    host[callbackName](13, '', 'root command denied');
  });
  await assert.rejects(callbackFailure.bridge.control('get-config'), /root command denied/,
    'native callback errno was accepted as success');
  assert.deepEqual(liveCallbacks(callbackFailure.host), [], 'failed callback registration was not cleaned up');

  const promiseRuntime = loadBridge(() => Promise.resolve({errno: 0, stdout: 'promise output', stderr: ''}));
  assert.equal(await promiseRuntime.bridge.control('get-config'), 'promise output',
    'Promise-based APatch result was not normalized');

  const rejectedRuntime = loadBridge(() => Promise.reject(new Error('native promise rejected')));
  await assert.rejects(rejectedRuntime.bridge.control('get-config'), /native promise rejected/,
    'native Promise rejection was swallowed');
  assert.deepEqual(liveCallbacks(rejectedRuntime.host), [], 'rejected Promise callback registration was not cleaned up');

  let controlCommand = '';
  const controlRuntime = loadBridge((_host, command) => {
    controlCommand = command;
    return `${marker}0`;
  });
  await controlRuntime.bridge.control('get-list', ['allowed-names']);
  assert.match(controlCommand, /'get-list' 'allowed-names'/,
    'managed list read does not go through the canonical backend action');
  assert.throws(() => controlRuntime.bridge.control('get-list', ['../../config']), /Unknown managed list kind/,
    'unrecognized managed list kind reached the shell');
  assert.throws(() => controlRuntime.bridge.control('arbitrary-root-command'), /Unsupported control action/,
    'unallowlisted root action reached the shell');

  const unicodeList = '例子.invalid\nδοκιμή.example\n';
  await controlRuntime.bridge.saveList('blocked-names', unicodeList, true);
  assert.match(controlCommand, /'save-list-b64' 'blocked-names' '-' 'apply'/,
    'managed list save does not use the validated backend action');
  assert.ok(controlCommand.includes(`echo '${controlRuntime.bridge.encodeText(unicodeList)}' 2>/dev/null | sh `),
    'save-and-apply did not send the exact UTF-8 list generation');
  assert.equal(controlRuntime.bridge.decodeText(controlRuntime.bridge.encodeText(unicodeList)), unicodeList,
    'UTF-8 bridge codec did not round-trip managed list content');

  const fallbackCodec = loadBridge((_host) => `${marker}0`, {textCodec: false}).bridge;
  assert.equal(fallbackCodec.decodeText(fallbackCodec.encodeText(unicodeList)), unicodeList,
    'legacy WebView UTF-8 codec fallback did not round-trip content');

  assert.match(appSource, /status\.healthy/,
    'WebUI does not render the backend health verdict');
  assert.match(appSource, /status\.service_state/,
    'WebUI does not render the backend service state');
  assert.match(appSource, /status\.module_version/,
    'WebUI does not render the installed module version');
  assert.match(appSource, /status\.dns_mode/,
    'WebUI does not render the backend DNS integration mode');
  assert.match(appSource, /status\.firewall/,
    'WebUI does not render the backend firewall state');
  assert.match(appSource, /status\.config_apply_state/,
    'WebUI does not expose pending versus applied configuration state');
  assert.match(appSource, /bridge\.getList\(/,
    'WebUI managed list editor does not read through the canonical backend');
  assert.doesNotMatch(appSource, /\/data\/adb\/modules\/[^'"`]+\/config/,
    'WebUI reads a stale module-directory configuration path directly');
  assert.match(indexSource, /cannot prove|不能證明|不能证明/,
    'diagnostics UI omits the sampled-check limitation');
  assert.match(appSource, /not a .direct DNS. policy-bypass test|不是繞過策略|不是绕过策略/,
    'strict-mode destination comparison is presented as a policy bypass');

  await testSpawn();
  await testLogExport();
  await testLogsAutoRefresh();
  await testApplySubscriptions();

  console.log('WebUI bridge tests passed (18 runtime cases plus canonical-state, policy-scope, and UI invariants).');
}

main().catch((error) => {
  console.error(error && error.stack ? error.stack : error);
  process.exitCode = 1;
});
