#!/usr/bin/env node
// SPDX-FileCopyrightText: 2026 Night114514
// SPDX-License-Identifier: AGPL-3.0-or-later
'use strict';

const assert = require('node:assert/strict');
const vm = require('node:vm');
const {appSource, indexSource, openPage} = require('./mocks/browser.js');

// A stand-in for the module. "state" is what the status command reports, "answers" what the
// others print; a function can change something or fail. "calls" lists what the page asked for.
function installed(answers = {}, state = {}) {
  const module = {
    calls: [],
    state: {
      running: true, healthy: true, pid: '77', uid: '3003', listener: true, local_dns: true, dns_mode: 'strict',
      service_state: 'healthy', start_failure: 'none', firewall: 'strict', upstream: 'online', config_apply_state: 'applied',
      version: '2.1.22', module_version: 'v9.9.9', manager: 'KernelSU', config: '/config/dnscrypt-proxy.toml',
      update_state: 'up_to_date', update_message: 'Already up to date: 2.1.22', update_time: '2027-01-02 09:14:03', ...state,
    },
    answers: {
      'list-resolvers': '\n', 'get-mode': 'privacy\n', 'ping-all': '[]', logs: '===== service.log =====\nready\n',
      'query-stats': statistics(), 'list-summary': summary([]), ...answers,
    },
  };
  const control = async (action, args = []) => {
    module.calls.push([action, ...args].join(' '));
    assert.ok(action in module.answers, `unexpected action: ${action}`);
    const answer = module.answers[action];
    return typeof answer === 'function' ? answer(...args) : answer;
  };
  module.bridge = {
    control,
    status: async () => { if (module.state instanceof Error) throw module.state; return {...module.state}; },
    getList: (kind) => control('get-list', [kind]),
    saveList: (kind, text, apply) => control('save-list-b64', [kind, text, ...(apply ? ['apply'] : [])]),
  };
  // What the page did since the last time, without what it only read
  module.changes = () => module.calls.splice(0).filter((call) => !/^(get-|list-|query-|ping-|logs)/.test(call));
  return module;
}

const fail = (message) => () => { throw new Error(message); };
const statistics = (changes) => JSON.stringify({
  range: 'today', day: '2027-01-02', logging: 'on', since: '2027-01-02 00:00:41', totalQueries: 1500, blockedCount: 300, blockRate: 20.0, uniqueDomains: 90,
  topDomains: [{domain: 'example.com', count: 40}], topBlocked: [{domain: 'ads.example', count: 20}],
  timeline: Array.from({length: 24}, (_, hour) => ({hour: String(hour).padStart(2, '0'), queries: hour === 9 ? 1500 : 0, blocked: hour === 9 ? 300 : 0})), ...changes,
});
const summary = (subscriptions, changes) => JSON.stringify({
  own: {'blocked-names': 3, 'allowed-names': 1, 'blocked-ips': 0, 'allowed-ips': 0}, updated: '2027-01-01', removed: 0, subscriptions, ...changes,
});
const headline = (page) => `${page.text('#heroLine1')} ${page.text('#heroLine2')}`.trim();

// The first card must never claim more protection than the backend reports.
async function testFirstCard() {
  const shown = async (state) => headline(await openPage(installed({}, state).bridge));
  assert.equal(await shown({}), 'DNS is protected');
  for (const [state, expected] of [
    [{dns_mode: 'upstream_only'}, 'Service running'],
    [{healthy: false}, 'Status unknown'],
    [{healthy: true, service_state: 'policy_fault'}, 'Status unknown'],
    [{healthy: true, service_state: 'something_new'}, 'Status unknown'],
    [{service_state: 'degraded', upstream: 'offline'}, 'No connection'],
    [{healthy: false, service_state: 'policy_fault'}, 'DNS is not protected'],
    [{healthy: false, service_state: 'ipv6_dns_blocked'}, 'DNS is cut off'],
    [{healthy: false, running: false, service_state: 'stopped'}, 'DNS is not protected'],
    [{healthy: false, running: false, service_state: 'start_config_error', start_failure: 'config_error'}, 'Service not started'],
  ]) assert.equal(await shown(state), expected, JSON.stringify(state));

  const module = installed();
  const page = await openPage(module.bridge);
  module.state = new Error('root access was lost');
  await page.wait(15_000);
  assert.equal(headline(page), 'Status unknown', 'the card keeps saying that DNS is protected after the status is gone');

  const without = await openPage({...installed().bridge, available: () => false});
  assert.equal(headline(without), 'No root access');
  assert.ok(without.find('#overviewDetails').hidden, 'a page without root access shows numbers');

  const code = await openPage(installed({}, {healthy: false, running: false, service_state: 'start_new_code', start_failure: 'new_code'}).bridge);
  assert.match(code.text('#heroText'), /unknown.*new_code/, 'the card hides a reason that it does not know');

  // With rules left over, nobody knows whether DNS works.
  const leftovers = await openPage(installed({}, {healthy: false, running: false, service_state: 'start_cleanup_failed', start_failure: 'cleanup_failed'}).bridge);
  assert.match(leftovers.text('#heroText'), /could not be removed/);
  assert.doesNotMatch(leftovers.text('#heroText'), /original DNS/, 'the card claims that the original DNS is back');
}

async function testServiceActions() {
  const module = installed();
  let finish;
  module.answers.stop = () => new Promise((resolve) => { finish = resolve; });
  const page = await openPage(module.bridge);
  const [restart, stop] = page.find('#heroActions').children;
  stop.click();
  await page.settle();
  assert.equal(headline(page), 'Stopping', 'the page does not react until the command ends');
  restart.click();
  page.find('#heroActions').children.forEach((button) => assert.ok(button.disabled, 'a second action can start'));
  assert.ok(page.find('[name="mode"]').disabled, 'the mode can be changed while the service stops');
  Object.assign(module.state, {running: false, healthy: false, service_state: 'stopped', config_apply_state: 'pending'});
  finish('');
  await page.settle();
  assert.equal(headline(page), 'DNS is not protected');
  assert.deepEqual(module.changes(), ['stop']);

  module.answers.start = () => { Object.assign(module.state, {service_state: 'start_process_exit', start_failure: 'process_exit'}); throw new Error('no'); };
  await page.tap('#heroActions .main');
  assert.equal(headline(page), 'Service not started');
  assert.match(page.text('#heroText'), /ended while it was starting/);
  assert.equal(page.dialog(), '', 'a dialog covers the card that already explains the failed start');

  module.answers['set-dns-mode'] = fail('The mode file could not be written.');
  await page.tap('[name="mode"][value="upstream_only"]');
  assert.equal(page.dialog(), 'problem', 'nothing says that the mode was not changed');
  assert.match(page.text('#problemText'), /The mode file could not be written/);
  assert.ok(page.find('[name="mode"][value="strict"]').checked, 'the page shows a mode that was not set');
  await page.tap('#problemLogsButton');
  assert.equal(page.shown(), 'logs');
  await page.back();
  assert.deepEqual([page.shown(), page.dialog()], ['overview', ''], 'going back shows the old problem again');
}

// The two refusals that only need another attempt are explained in the language of the page.
async function testBusyModule() {
  const source = require('node:fs').readFileSync(require('node:path').join(__dirname, '../scripts/dnscrypt-control.sh'), 'utf8');
  for (const [message, expected] of [
    ['Another dnscrypt-proxy control operation is running.', '模組正在處理其他操作，請稍後再試'],
    ['Another dnscrypt-proxy control operation is recovering configuration.', '模組正在處理其他操作，請稍後再試'],
    ['The firewall is busy, so dnscrypt-proxy keeps running. Try again in a moment.', '其他程式正在使用防火牆，所以服務繼續執行，請稍後再試'],
  ]) {
    assert.ok(source.includes(`"${message}"`), `the module no longer says: ${message}`);
    const page = await openPage(installed({stop: fail(message)}).bridge, {language: 'zh-HK'});
    page.find('#heroActions').children[1].click();
    await page.settle();
    assert.deepEqual([page.dialog(), page.text('#problemTitle'), page.text('#problemText')], ['problem', '無法停止服務', expected]);
  }
}

async function testStatistics() {
  const module = installed({'query-stats': (range) => statistics(range === 'all' ? {range, totalQueries: 90000} : {})});
  const page = await openPage(module.bridge);
  assert.deepEqual([page.text('#todayQueries'), page.text('#todayBlocked'), page.text('#todayRate')], ['1,500', '300', '20%']);
  await page.tap('.nav a[href="#statistics"]');
  assert.deepEqual([page.text('#statsQueries'), page.text('#statsUnique')], ['1,500', '90']);
  assert.match(page.text('#topBlocked'), /ads\.example/);
  await page.tap('[name="range"][value="all"]');
  assert.equal(page.text('#statsQueries'), '90,000');
  assert.ok(module.calls.includes('query-stats all') && module.calls.includes('query-stats today'));

  for (const [logging, text] of [['off', /not logged/], ['unsupported', /only.*TSV format/]]) {
    const empty = await openPage(installed({'query-stats': statistics({logging, totalQueries: 0, blockedCount: 0, topDomains: [], topBlocked: [], timeline: []})}).bridge);
    assert.match(empty.text('#todayReading'), text);
    assert.equal(empty.text('#todayQueries'), '–', 'the page shows 0 for something that it cannot know');
    await empty.tap('.nav a[href="#statistics"]');
    assert.deepEqual([empty.text('#topBlocked'), empty.text('#topQueried')], ['–', '–'], 'the page says that nothing was blocked');
  }
}

async function testSubscriptions() {
  const list = {url: 'https://example.com/hosts.txt', enabled: true, rules: 1200};
  const module = installed({'save-subscriptions-b64': 'saved\n', 'list-summary': () => summary([list])});
  const page = await openPage(module.bridge, {hash: '#lists'});
  assert.match(page.text('#subscriptionList'), /example\.com1,200 rules/);
  assert.equal(page.text('#subscriptionsResult'), 'Last update: 2027-01-01');

  module.changes();
  list.enabled = false; // as the backend reports it after the next command
  await page.tap('#subscriptionList input');
  assert.deepEqual(module.changes(), ['save-subscriptions-b64 encoded:[{"url":"https://example.com/hosts.txt","enabled":false}]'], 'a switch is not saved at once');
  assert.match(page.text('#subscriptionsResult'), /take effect when you update/, 'the page hides that the rules still apply');

  module.answers['apply-subscriptions'] = () => {
    Object.assign(list, {enabled: true});
    return 'Subscription 1: 1300 rules, 4 duplicates, 2 unsupported lines skipped.\nSubscriptions applied. Total entries: 1303\n';
  };
  await page.tap('#updateSubscriptionsButton');
  assert.equal(page.text('#subscriptionsResult'), 'Updated. The subscriptions contain 1,300 rules.\n2 unsupported lines were skipped.');
  await page.tap('.nav a[href="#overview"]');
  await page.tap('.nav a[href="#lists"]');
  assert.match(page.text('#subscriptionsResult'), /^Updated/, 'the result is gone after a look at another page');

  module.answers['apply-subscriptions'] = fail('Reason: subscription 1 could not be downloaded.');
  await page.tap('#updateSubscriptionsButton');
  assert.match(page.text('#subscriptionsResult'), /not updated[^]*could not be downloaded/, 'the page does not keep the reason');

  module.answers['save-subscriptions-b64'] = fail('The list is locked.');
  await page.tap('#subscriptionList input');
  assert.match(page.text('#problemText'), /locked/);
  assert.ok(page.find('#subscriptionList input').checked, 'a switch shows what was not saved');
  await page.back();

  module.changes();
  module.answers['save-subscriptions-b64'] = 'saved\n';
  await page.tap('#subscriptionList .add');
  for (const [text, problem] of [['', /at least one/], ['http://example.com/a.txt', /not an HTTPS address: http:/], [list.url, /already exist/]]) {
    await page.type('#subscriptionUrls', text);
    await page.tap('#addSubscriptionButton');
    assert.match(page.text('#subscriptionUrlsProblem'), problem);
  }
  assert.deepEqual(module.changes(), [], 'a wrong address was saved');
  await page.type('#subscriptionUrls', ` ${list.url}\nhttps://example.org/b.txt\n`);
  await page.tap('#addSubscriptionButton');
  assert.equal(page.dialog(), '');
  assert.deepEqual(module.changes(), ['save-subscriptions-b64 encoded:[{"url":"https://example.com/hosts.txt","enabled":true},{"url":"https://example.org/b.txt","enabled":true}]']);

  // What was typed is still there if it could not be saved.
  module.answers['save-subscriptions-b64'] = fail('The list is locked.');
  await page.tap('#subscriptionList .add');
  assert.equal(page.find('#subscriptionUrls').value, '', 'the next address starts with the last one');
  await page.type('#subscriptionUrls', 'https://example.org/c.txt');
  await page.tap('#addSubscriptionButton');
  assert.equal(page.dialog(), 'problem');
  await page.back();
  await page.tap('#subscriptionList .add');
  assert.equal(page.find('#subscriptionUrls').value, 'https://example.org/c.txt', 'a failed save loses the addresses');

  const broken = await openPage(installed({'list-summary': summary(null)}).bridge, {hash: '#lists'});
  assert.match(broken.text('#subscriptionList'), /damaged/, 'the page hides that the saved subscriptions are damaged');
}

// An address without a host passes the backend, so it can be in the saved list.
async function testAddressWithoutHost() {
  const module = installed({'save-subscriptions-b64': 'saved\n', 'list-summary': summary([{url: 'https:///old.txt', enabled: true, rules: null}])});
  const page = await openPage(module.bridge, {hash: '#lists'});
  assert.match(page.text('#subscriptionList'), /old\.txt/, 'one wrong address hides the whole list');
  await page.tap('#subscriptionList .add');
  await page.type('#subscriptionUrls', 'https:///list.txt');
  await page.tap('#addSubscriptionButton');
  assert.match(page.text('#subscriptionUrlsProblem'), /not an HTTPS address/);
  await page.back();
  module.changes();
  await page.tap('#subscriptionList .split .row');
  await page.tap('#deleteSubscriptionButton');
  assert.deepEqual(module.changes(), ['save-subscriptions-b64 encoded:[]'], 'a wrong address cannot be deleted');
}

// The lists are read when the page opens. A switch can be faster than the answer.
async function testSwitchBeforeTheAnswer() {
  const lists = ['a', 'b'].map((name) => ({url: `https://${name}.example/hosts.txt`, enabled: true, rules: 10}));
  const module = installed({'list-summary': () => summary(lists.map((item) => ({...item})))});
  const page = await openPage(module.bridge, {hash: '#lists'});
  const waiting = [];
  const later = (answer) => () => new Promise((resolve) => { waiting.push(() => resolve(answer())); });
  const before = summary(lists);
  module.answers['list-summary'] = later(() => before);
  await page.tap('.nav a[href="#settings"]');
  await page.tap('.nav a[href="#lists"]');
  module.answers['save-subscriptions-b64'] = later(() => 'saved\n');
  module.changes();
  await page.tap('#subscriptionList input');
  waiting.shift()();
  await page.settle();
  const [first, second] = page.find('#subscriptionList').children.map((row) => row.children[1]);
  assert.equal(first.checked, false, 'an old answer moves the switch back');
  second.click();
  assert.deepEqual(module.changes().pop(), `save-subscriptions-b64 encoded:${JSON.stringify(lists.map(({url}) => ({url, enabled: false})))}`, 'the second switch undoes the first');
}

async function testEditor() {
  const module = installed({
    'get-list': (kind) => `# ${kind}\nads.example\n`, 'save-list-b64': 'saved\n', restart: 'started\n',
    'get-config': 'max_clients = 250\n', 'save-config-b64': 'saved\n',
  });
  const page = await openPage(module.bridge, {hash: '#lists'});
  await page.tap('a[href="#list/own-blocked-names"]');
  assert.equal(page.find('#editorText').value, '# own-blocked-names\nads.example\n');
  assert.ok(page.find('#saveApplyButton').disabled && page.find('#revertButton').disabled);

  await page.type('#editorText', 'one.example\n');
  await page.back();
  assert.equal(page.text('[data-count="blocked-names"]'), 'Not saved yet');
  await page.tap('a[href="#list/own-blocked-names"]');
  assert.equal(page.find('#editorText').value, 'one.example\n', 'leaving the page loses what was typed');
  module.changes();
  await page.tap('#saveApplyButton');
  assert.deepEqual(module.changes(), ['save-list-b64 own-blocked-names one.example\n apply']);
  assert.equal(page.text('#editorResult'), 'Saved and applied.');

  await page.type('#editorText', 'two.example\n');
  await page.tap('#saveOnlyButton');
  assert.deepEqual(module.changes(), ['save-list-b64 own-blocked-names two.example\n']);
  assert.match(page.text('#editorResult'), /after a restart/);

  // The backend refuses to apply a list alone while other changes wait.
  module.state.config_apply_state = 'pending';
  await page.type('#editorText', 'three.example\n');
  await page.tap('#saveApplyButton');
  assert.deepEqual(module.changes(), ['save-list-b64 own-blocked-names three.example\n', 'restart']);

  module.answers['save-list-b64'] = fail('The list was not changed.');
  await page.type('#editorText', 'four.example\n');
  await page.tap('#saveOnlyButton');
  assert.match(page.text('#editorResult'), /not saved[^]*The list was not changed/);
  assert.equal(page.find('#editorText').value, 'four.example\n', 'a failed save loses what was typed');
  await page.tap('#revertButton');
  assert.equal(page.dialog(), 'confirm', 'what was typed can be lost with one tap');
  await page.tap('#confirmButton');
  assert.equal(page.find('#editorText').value, 'three.example\n');

  module.changes();
  await page.open('configuration');
  await page.type('#editorText', 'max_clients = 251\n');
  module.answers.restart = fail('The new configuration does not start.');
  await page.tap('#saveApplyButton');
  assert.deepEqual(module.changes(), ['save-config-b64 encoded:max_clients = 251\n', 'restart']);
  assert.match(page.text('#editorResult'), /Saved, but[^]*does not start/, 'the page does not tell whether the file was saved');

  // Without the status, nobody knows whether a restart is needed.
  const known = module.state;
  module.state = new Error('The module did not answer.');
  await page.type('#editorText', 'max_clients = 252\n');
  await page.tap('#saveApplyButton');
  assert.deepEqual(module.changes(), [], 'the page saves something that it cannot apply');
  assert.match(page.text('#editorResult'), /not saved[^]*did not answer/);
  module.state = known;

  const refusal = 'dnscrypt-proxy rejected the new configuration (config_error). Original file was kept.';
  const mistake = 'toml: line 1 (last key "max_clients"): expected value but found "x" instead';
  // The bridge puts a blank line between the two outputs of a command.
  const both = ['Failed to install the configuration.\n\nmv: No space left', 'Failed to install the configuration.\nmv: No space left'];
  for (const [answer, shown] of [[`${refusal}\n${mistake}`, mistake], [refusal, refusal], both]) {
    module.answers['save-config-b64'] = fail(answer);
    await page.type('#editorText', `max_clients = x${shown.length}\n`);
    await page.tap('#saveApplyButton');
    assert.equal(page.text('#editorResult'), `This was not saved\n${shown}`);
  }

  // Typing during a save could be taken for what was saved.
  let finish;
  module.answers['save-config-b64'] = () => new Promise((resolve) => { finish = resolve; });
  await page.tap('#saveOnlyButton');
  assert.ok(page.find('#editorText').readOnly, 'the text can change while it is saved');
  finish('saved\n');
  await page.settle();
  assert.ok(!page.find('#editorText').readOnly);
}

async function testResolvers() {
  const module = installed({'list-resolvers': 'cloudflare google\n', 'get-mode': 'custom\n', 'ping-all': '[{"name":"cloudflare","latency_ms":12},{"name":"google","latency_ms":-1}]', 'quick-mode': '', 'set-resolvers': '', restart: ''});
  const page = await openPage(module.bridge, {hash: '#settings'});
  await page.tap('[data-page="settings"] a[href="#resolvers"]');
  assert.match(page.text('#resolverList'), /cloudflare12 msgoogleNo data/);
  assert.ok(page.find('[name="preset"][value="custom"]').checked);
  assert.ok(page.find('#applyResolversButton').disabled, 'nothing was changed, but it can be applied');
  await page.type('#resolverNames', 'quad9; reboot');
  await page.tap('#applyResolversButton');
  assert.deepEqual(module.changes(), [], 'a wrong name reached the backend');
  await page.type('#resolverNames', 'quad9, mullvad-doh');
  await page.tap('#applyResolversButton');
  assert.deepEqual(module.changes(), ['set-resolvers quad9,mullvad-doh', 'restart']);
  await page.tap('[name="preset"][value="fastest"]');
  await page.tap('#applyResolversButton');
  assert.deepEqual(module.changes(), ['quick-mode fastest']);

  await page.tap('[name="preset"][value="privacy"]');
  await page.back();
  await page.tap('[data-page="settings"] a[href="#resolvers"]');
  assert.ok(page.find('[name="preset"][value="custom"]').checked, 'a choice that was not applied looks like the one in use');
  await page.type('#resolverNames', 'quad9, scaleway-fr');
  await page.back();
  await page.tap('[data-page="settings"] a[href="#resolvers"]');
  assert.equal(page.find('#resolverNames').value, 'quad9, scaleway-fr', 'leaving the page loses what was typed');
  assert.equal(page.text('#resolversResult'), 'Not saved yet');
  await page.type('#resolverNames', 'cloudflare google');
  await page.back();
  await page.tap('[data-page="settings"] a[href="#resolvers"]');
  assert.equal(page.text('#resolversResult'), '', 'the names in use are called unsaved');
  await page.type('#resolverNames', 'quad9, scaleway-fr');
  const known = module.state;
  module.state = new Error('The module did not answer.');
  module.changes();
  await page.tap('#applyResolversButton');
  assert.deepEqual(module.changes(), [], 'the page saves something that it cannot apply');
  assert.match(page.text('#resolversResult'), /not changed[^]*did not answer/);
  module.state = known;
  await page.tap('#applyResolversButton');
  assert.deepEqual(module.changes(), ['set-resolvers quad9,scaleway-fr', 'restart']);

  // Right after a start, the service has not measured all of them yet.
  assert.match(page.text('#resolverList'), /googleNo data/);
  module.answers['ping-all'] = '[{"name":"cloudflare","latency_ms":12},{"name":"google","latency_ms":30}]';
  await page.wait(5000);
  assert.match(page.text('#resolverList'), /google30 ms/, 'the latency is missing until the page is opened again');
  module.calls.length = 0;
  await page.wait(60_000);
  assert.deepEqual(module.calls, [], 'the page goes on reading something that no longer changes');
}

async function testUpdates() {
  const module = installed({'check-update': () => { module.state.update_message = 'Latest upstream version is 2.1.23; installed version is 2.1.22.'; module.state.update_state = 'checked'; return ''; }});
  const page = await openPage(module.bridge, {hash: '#updates'});
  assert.match(page.text('#updateState'), /^This is the latest version/);
  assert.ok(page.find('#installUpdateButton').hidden);
  await page.tap('#checkUpdateButton');
  assert.match(page.text('#updateState'), /^Version 2\.1\.23 is available/);
  module.answers.update = fail('The new version did not start; 2.1.22 was restored.');
  await page.tap('#installUpdateButton');
  assert.match(page.text('#updateState'), /failed[^]*2\.1\.22 was restored/);
}

async function testBackup() {
  const content = '{"version":2,"config":"Zm9v"}';
  const module = installed({'get-config': 'max_clients = 250\n', 'export-config': content, 'import-config-b64': () => { module.state.config_apply_state = 'pending'; return 'imported\n'; }, restart: () => { module.state.config_apply_state = 'applied'; return ''; }});
  const page = await openPage(module.bridge, {hash: '#settings'});
  await page.tap('a[href="#configuration"]');
  await page.type('#editorText', 'max_clients = 251\n');
  await page.back();
  await page.tap('a[href="#backup"]');
  await page.tap('#exportButton');
  assert.equal(page.downloads[0].name, 'dnscrypt-proxy-root-backup-20270102-123456.json');
  assert.equal(await page.downloads[0].blob.text(), content, 'the backup is not what the backend exported');
  assert.match(page.text('#backupResult'), /dnscrypt-proxy-root-backup-20270102-123456\.json/);

  const choose = async (name, text) => { page.find('#importFile').files = [{name, text: async () => text}]; page.find('#importFile').dispatch('change'); await page.settle(); };
  module.changes();
  for (const wrong of ['not JSON', '{"version":9}']) {
    await choose('wrong.json', wrong);
    assert.match(page.text('#backupResult'), /not a backup/);
  }
  await choose('mine.json', content);
  assert.deepEqual([page.dialog(), page.text('#confirmName')], ['confirm', 'mine.json']);
  assert.match(page.text('#confirmText'), /not saved/, 'nothing says that unsaved text is lost');
  await page.back();
  assert.deepEqual(module.changes(), [], 'a file was restored without asking');
  await choose('mine.json', content);
  await page.tap('#confirmButton');
  assert.deepEqual(module.changes(), [`import-config-b64 encoded:${content}`]);
  assert.match(page.text('#backupResult'), /after a restart/);
  await page.tap('#backupRestartButton');
  assert.deepEqual(module.changes(), ['restart']);
  assert.ok(page.find('#backupRestartButton').hidden);
  await page.back();
  await page.tap('a[href="#configuration"]');
  assert.equal(page.find('#editorText').value, 'max_clients = 250\n', 'the old text hides what was restored');
}

async function testLogExport() {
  const logs = '===== service.log =====\n伺服器 100% ready\n===== control.log =====\nSubscriptions not applied\n';
  const module = installed({logs}, {service_state: 'degraded'});
  const page = await openPage(module.bridge, {hash: '#logs'});
  await page.tap('#logsExportButton');
  assert.ok(module.calls.includes('logs 2000'), 'the file has no more lines than the page');
  assert.equal(page.downloads.length, 1, 'exporting the logs did not offer one file');
  const text = await page.downloads[0].blob.text();
  assert.match(page.downloads[0].name, /^dnscrypt-proxy-root-logs-\d{8}-\d{6}\.txt$/, 'unexpected log file name');
  assert.ok(text.endsWith(logs), 'the exported file does not contain the unchanged logs');
  assert.match(text, /"service_state": "degraded"[^]*"module_version": "v9\.9\.9"/, 'the exported file does not show the current status');
  assert.ok(page.text('#toast').includes(page.downloads[0].name), 'the page does not name the exported file');
}

async function testLogs() {
  const text = '===== service.log =====\none\n===== update.log =====\ntwo\n===== control.log =====\n';
  const page = await openPage(installed({logs: text}).bridge, {hash: '#logs'});
  assert.equal(page.text('#logsResult'), 'one\n');
  await page.tap('[name="log"][value="update"]');
  assert.equal(page.text('#logsResult'), 'two\n');
  await page.tap('[name="log"][value="control"]');
  assert.equal(page.text('#logsResult'), 'Nothing logged');
}

async function testLogsAutoRefresh() {
  let reads = 0;
  let answer = async () => `read ${reads}\n`;
  const storage = {};
  const {bridge} = installed({logs: () => { reads += 1; return answer(); }});
  const page = await openPage(bridge, {storage});
  const readsDuring = async (duration) => { const before = reads; await page.wait(duration); return reads - before; };
  await page.open('logs');
  assert.equal(page.text('#logsResult'), 'read 1\n', 'opening the page does not show the logs');
  assert.equal(await readsDuring(60_000), 0, 'the logs are read again although the switch is off');

  await page.tap('#logsAutoRefresh');
  assert.equal(page.text('#logsResult'), 'read 2\n', 'the switch does not show the newest logs at once');
  assert.equal(await readsDuring(15_000), 3, 'the logs are not read every 5 seconds');
  assert.equal(page.text('#logsResult'), 'read 5\n', 'the page does not show the newest logs');

  await page.back();
  assert.equal(await readsDuring(60_000), 0, 'the logs are read although their page is not open');
  await page.open('logs');
  assert.equal(page.text('#logsResult'), 'read 6\n', 'opening the page does not show the logs at once');
  await page.hide(true);
  assert.equal(await readsDuring(60_000), 0, 'the logs are read although nobody can see them');
  await page.hide(false);
  assert.ok(await readsDuring(5_000) > 0, 'the logs are not read after the page is visible again');

  answer = fail('root access was lost');
  await page.wait(5_000);
  assert.equal(page.text('#logsResult'), 'root access was lost', 'the page hides why it cannot read the logs');
  await page.wait(60_000);
  assert.equal(page.dialog(), '', 'the same error is shown again and again');

  const waiting = [];
  answer = () => new Promise((resolve) => { waiting.push(resolve); });
  assert.equal(await readsDuring(60_000), 1, 'reading starts again before the last time has ended');
  await page.tap('#logsAutoRefresh');
  await page.tap('#logsAutoRefresh');
  answer = async () => 'back\n';
  waiting.forEach((resolve) => resolve('late\n'));
  await page.wait(5_000);
  assert.equal(page.text('#logsResult'), 'back\n', 'the page does not recover');
  assert.equal(await readsDuring(15_000), 3, 'turning the switch off and on again reads the logs twice as often');

  const reopened = await openPage(bridge, {storage, hash: '#logs'});
  assert.ok(reopened.find('#logsAutoRefresh').checked, 'the page forgets that the switch is on');
  await reopened.tap('#logsAutoRefresh');
  reads = 0;
  await reopened.wait(60_000);
  assert.equal(reads, 0, 'the switch cannot be turned off');
}

async function testDiagnostics() {
  const module = installed({
    'leak-test': '{"status":"protected","tested":4,"matched":4,"domains":[]}',
    'dns-test': '{"domain":"dns.google","result":"Name: dns.google|Address: 8.8.8.8","direct":"Server: 9.9.9.9|Address: 9.9.9.9:53||Name: dns.google|Address: 8.8.4.4","comparison_scope":"policy_affected","latency_ms":23}',
    'protocol-status': '{"dnscrypt":true,"doh":true,"odoh":false,"anonymized":false,"running":true,"quality":"good","active_resolvers":3}',
  });
  const page = await openPage(module.bridge, {hash: '#diagnostics'});
  await page.tap('#sampleButton');
  assert.match(page.text('#sampleResult'), /All four queries/);
  await page.type('#compareDomain', 'https://dns.google/path');
  await page.tap('#compareButton');
  assert.ok(module.calls.includes('dns-test dns.google'), 'an address is not reduced to its domain');
  assert.match(page.text('#compareResult'), /8\.8\.8\.8 \(23 ms\)[^]*8\.8\.4\.4/);
  assert.match(page.text('#compareResult'), /not a test that bypasses the module/, 'a comparison in strict mode is presented as a bypass');
  await page.tap('#connectionButton');
  assert.match(page.text('#connectionResult'), /DNSCrypt, DoH/);

  module.answers['leak-test'] = '{"status":"leaking","tested":4,"matched":0,"domains":[]}';
  await page.tap('#sampleButton');
  assert.match(page.text('#sampleResult'), /^None of the four/);
  module.answers['leak-test'] = '{"status":"error","reason":"query_log_disabled"}';
  await page.tap('#sampleButton');
  assert.match(page.text('#sampleResult'), /cannot be checked/, 'a check that was not possible looks like an answer');
}

// The back button of Android goes through the history of the page.
async function testNavigation() {
  const page = await openPage(installed({'get-list': ''}).bridge, {hash: '#settings!language'});
  assert.deepEqual([page.shown(), page.dialog()], ['settings', ''], 'the page opens with a dialog');
  await page.tap('a[href="#settings!appearance"]');
  assert.equal(page.dialog(), 'appearance');
  await page.back();
  assert.deepEqual([page.shown(), page.dialog()], ['settings', ''], 'the back button leaves the page instead of the dialog');
  await page.tap('.nav a[href="#lists"]');
  await page.tap('a[href="#list/allowed-names"]');
  assert.equal(page.shown(), 'editor');
  await page.tap('[data-page="editor"] [data-back]');
  assert.equal(page.shown(), 'lists');

  // Each tab leads back to the overview, and only from there out of the WebUI.
  const tabs = await openPage(installed().bridge);
  await tabs.tap('.nav a[href="#lists"]');
  await tabs.tap('.nav a[href="#settings"]');
  await tabs.tap('a[href="#about"]');
  await tabs.back();
  assert.equal(tabs.shown(), 'settings');
  await tabs.back();
  assert.deepEqual([tabs.shown(), tabs.canGoBack()], ['overview', false], 'the back button leaves the WebUI from a tab');
  await tabs.tap('.nav a[href="#statistics"]');
  await tabs.tap('.nav a[href="#overview"]');
  assert.deepEqual([tabs.shown(), tabs.canGoBack()], ['overview', false], 'the back button goes through the tabs again');

  for (const [hash, arrow, parent] of [['#list/blocked-ips', 'editor', 'lists'], ['#logs', 'logs', 'settings']]) {
    const direct = await openPage(installed({'get-list': ''}).bridge, {hash});
    await direct.tap(`[data-page="${arrow}"] [data-back]`);
    assert.equal(direct.shown(), parent, `${hash} has no way back`);
  }
}

// English is in index.html and in "texts", the translations only in "texts".
async function testLanguages() {
  const [, source] = appSource.match(/\n {2}const texts = (\{\n[^]*?\n {2}\});\n/);
  const texts = vm.runInNewContext(`(${source})`);
  const placeholders = (text) => (text.match(/\{\w+\}/g) || []).sort().join();
  const english = {...texts.en};
  for (const [, attributes, text] of indexSource.matchAll(/<[\w-]+([^<>]*data-i18n(?:-label)?="[^<>]*)>([^<]*)/g)) {
    const [, key] = attributes.match(/data-i18n="(\w+)"/) || [];
    const [, label] = attributes.match(/data-i18n-label="(\w+)"/) || [];
    if (key) english[key] = english[key] || text;
    if (label) english[label] = english[label] || attributes.match(/aria-label="([^"]*)"/)[1];
  }
  const singular = Object.keys(english).filter((key) => key.endsWith('.one'));
  for (const language of ['zh-Hant', 'zh-Hans']) {
    assert.deepEqual(Object.keys(texts[language]).sort(), Object.keys(english).filter((key) => !singular.includes(key)).sort(), `${language} has other texts than English`);
    assert.deepEqual(Object.keys(texts[language].states), Object.keys(texts.en.states), `${language} has other states than English`);
    for (const [key, text] of Object.entries(texts[language])) {
      if (key !== 'states') assert.equal(placeholders(text), placeholders(english[key]), `${language} fills in other values for ${key}`);
    }
  }
  // Declared properties of a resolver are no guarantee, and a sample is no proof.
  assert.match(english.privacyText, /advertised as no-logging/);
  assert.match(texts['zh-Hant'].privacyText, /宣告不記錄日誌/);
  assert.match(texts['zh-Hans'].privacyText, /声明不记录日志/);
  assert.match(english.fastestText, /do not aim to filter/);
  assert.match(english.sampleText, /cannot prove/);
  assert.match(texts['zh-Hant'].sampleText, /不能證明/);
  assert.match(texts['zh-Hans'].sampleText, /不能证明/);

  for (const [language, title] of [['zh-HK', '設定'], ['zh-Hant-TW', '設定'], ['zh-CN', '设置'], ['zh-Hans-HK', '设置'], ['fr-FR', 'Settings']]) {
    const page = await openPage(installed().bridge, {language, hash: '#settings'});
    assert.equal(page.text('#settingsTitle'), title, `a phone in ${language} gets another language`);
  }
  const storage = {};
  const page = await openPage(installed({'export-config': '{"version":2}', 'list-summary': summary([{url: 'https://example.com/a', enabled: true, rules: 1}])}).bridge, {storage, hash: '#lists'});
  assert.match(page.text('#subscriptionList'), /1 rule(?!s)/);
  await page.open('backup');
  await page.tap('#exportButton');
  await page.open('settings!language');
  await page.tap('[name="language"][value="zh-Hant"]');
  assert.match(page.text('#backupResult'), /^已儲存到「下載」/, 'a result stays in the former language');
  assert.match(page.text('#subscriptionList'), /1 條規則/);
  assert.equal((await openPage(installed().bridge, {storage})).text('.nav a'), '總覽', 'the page forgets the language');
}

async function main() {
  const tests = [testFirstCard, testServiceActions, testBusyModule, testStatistics, testSubscriptions, testAddressWithoutHost, testSwitchBeforeTheAnswer, testEditor, testResolvers, testUpdates, testBackup, testLogExport, testLogs, testLogsAutoRefresh, testDiagnostics, testNavigation, testLanguages];
  for (const test of tests) {
    try { await test(); } catch (error) { error.message = `${test.name}: ${error.message}`; throw error; }
  }
  assert.doesNotMatch(appSource, /\/data\/adb\/modules\//, 'the page bypasses the commands of the module');
  console.log(`WebUI page tests passed (${tests.length}).`);
}

main().catch((error) => {
  console.error(error && error.stack ? error.stack : error);
  process.exitCode = 1;
});
