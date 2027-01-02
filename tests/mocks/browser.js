// SPDX-FileCopyrightText: 2026 Night114514
// SPDX-License-Identifier: AGPL-3.0-or-later
'use strict';

// A stand-in browser that runs webui/src/app.js on the real webui/src/index.html. It has
// what that page needs and nothing else: elements, events, the history, and a clock that
// only moves in wait(). There is no layout, so no test can say how the page looks.

const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');

const sourceDir = path.resolve(__dirname, '..', '..', 'webui', 'src');
const appPath = path.join(sourceDir, 'app.js');
const appSource = fs.readFileSync(appPath, 'utf8');
const indexSource = fs.readFileSync(path.join(sourceDir, 'index.html'), 'utf8');

const emptyTags = new Set(['img', 'input', 'link', 'meta']);
const flags = ['checked', 'disabled', 'hidden', 'open'];

// "main .a[b="c"]" as a list of steps, each a list of conditions
const selectors = new Map();
function stepsOf(selector) {
  if (!selectors.has(selector)) {
    selectors.set(selector, selector.split(',').map((part) => part.trim().split(/\s+/).map((step) => (
      [...step.matchAll(/([#.:]?)([\w-]+)|\[([\w-]+)(?:="([^"]*)")?\]/g)].map(([, kind, name, attribute, value]) => (node) => {
        if (attribute) return attribute in node.attributes && (value === undefined || node.attributes[attribute] === value);
        if (kind === '#') return node.id === name;
        if (kind === '.') return node.classList.contains(name);
        return kind === ':' ? node[name] : node.tagName === name.toUpperCase();
      })
    ))));
  }
  return selectors.get(selector);
}
const fits = (node, conditions) => conditions.every((condition) => condition(node));
const attributeOf = (key) => `data-${key.replace(/[A-Z]/g, (letter) => `-${letter.toLowerCase()}`)}`;

class Element {
  constructor(page, tag, attributes = {}) {
    this.page = page;
    this.tagName = tag.toUpperCase();
    this.attributes = {...attributes};
    this.nodes = [];
    this.parent = null;
    this.listeners = {};
    this.style = {setProperty(name, value) { this[name] = value; }};
    flags.forEach((flag) => { this[flag] = flag in attributes; });
    ['value', 'type', 'name', 'href', 'id'].forEach((name) => { this[name] = attributes[name] || ''; });
    Object.assign(this, {scrollTop: 0, scrollHeight: 0, clientHeight: 0});
    this.dataset = new Proxy({}, {
      get: (_, key) => this.attributes[attributeOf(key)],
      set: (_, key, value) => { this.attributes[attributeOf(key)] = String(value); return true; },
      deleteProperty: (_, key) => delete this.attributes[attributeOf(key)],
    });
    const names = () => this.className.split(' ').filter(Boolean);
    this.classList = {
      contains: (name) => names().includes(name),
      add: (...added) => { this.className = [...new Set([...names(), ...added])].join(' '); },
      remove: (...removed) => { this.className = names().filter((name) => !removed.includes(name)).join(' '); },
      toggle: (name, on) => { if (on) this.classList.add(name); else this.classList.remove(name); },
    };
  }

  get className() { return this.attributes.class || ''; }
  set className(value) { this.attributes.class = value; }
  getAttribute(name) { return name in this.attributes ? this.attributes[name] : null; }
  setAttribute(name, value) { this.attributes[name] = String(value); }
  removeAttribute(name) { delete this.attributes[name]; }

  get children() { return this.nodes.filter((node) => node instanceof Element); }
  get textContent() { return this.nodes.map((node) => (node instanceof Element ? node.textContent : node)).join(''); }
  set textContent(text) { this.replaceChildren(...(text === '' ? [] : [String(text)])); }
  append(...nodes) {
    nodes.forEach((node) => {
      if (node instanceof Element) { node.remove(); node.parent = this; }
      this.nodes.push(node);
    });
  }
  replaceChildren(...nodes) { this.children.forEach((child) => child.remove()); this.nodes = []; this.append(...nodes); }
  remove() {
    if (this.parent) this.parent.nodes = this.parent.nodes.filter((node) => node !== this);
    this.parent = null;
  }
  contains(other) { for (let node = other; node; node = node.parent) if (node === this) return true; return false; }
  get isConnected() { return this.page.root.contains(this); }

  matches(selector) {
    return stepsOf(selector).some((steps) => {
      let left = steps.length - 1;
      if (!fits(this, steps[left])) return false;
      for (let node = this.parent; node && left; node = node.parent) if (fits(node, steps[left - 1])) left -= 1;
      return !left;
    });
  }
  querySelectorAll(selector) {
    return this.children.flatMap((child) => [...(child.matches(selector) ? [child] : []), ...child.querySelectorAll(selector)]);
  }
  querySelector(selector) { return this.querySelectorAll(selector)[0] || null; }

  addEventListener(type, listener) { (this.listeners[type] = this.listeners[type] || []).push(listener); }
  dispatch(type) {
    const event = {type, target: this, prevented: false, preventDefault() { this.prevented = true; }};
    for (let node = this; node; node = node.parent) (node.listeners[type] || []).forEach((listener) => listener(event));
    return !event.prevented;
  }
  focus() { this.page.document.activeElement = this; }
  click() {
    if (this.download) { this.page.downloads.push({name: this.download, blob: this.page.blobs.get(this.href)}); return; }
    if (this.disabled || !this.dispatch('click')) return;
    if (this.type === 'radio') this.page.root.querySelectorAll(`[name="${this.name}"]`).forEach((other) => { other.checked = other === this; });
    if (this.type === 'checkbox') this.checked = !this.checked;
    if (this.type === 'radio' || this.type === 'checkbox') this.dispatch('change');
    if (this.tagName === 'A') this.page.window.location.hash = this.getAttribute('href');
  }
  showModal() { this.open = true; }
  close() { if (this.open) { this.open = false; setImmediate(() => this.dispatch('close')); } }
}

function parse(page, source) {
  let node = new Element(page, 'document');
  const top = node;
  for (const [, comment, closing, tag, attributes, empty, text] of source.matchAll(/(<!--[^]*?-->|<!doctype[^>]*>)|<(\/?)([\w-]+)((?:\s+[\w-]+(?:="[^"]*")?)*)(\/?)>|([^<]+)/gi)) {
    if (comment) continue;
    if (text) { if (text.trim()) node.append(text.trim()); continue; }
    if (closing) { assert.equal(node.tagName, tag.toUpperCase(), `index.html closes <${node.tagName}> with </${tag}>`); node = node.parent; continue; }
    const child = new Element(page, tag, Object.fromEntries([...attributes.matchAll(/([\w-]+)(?:="([^"]*)")?/g)].map(([, name, value = '']) => [name, value])));
    node.append(child);
    if (!empty && !emptyTags.has(tag)) node = child;
  }
  assert.equal(node, top, 'index.html leaves an element open');
  return top.children[0];
}

// Opens the page. bridge replaces the one of bridge.js; storage is the localStorage.
async function openPage(bridge, {storage = {}, hash = '', language = 'en'} = {}) {
  const page = {downloads: [], blobs: new Map()};
  const settle = async () => { for (let round = 0; round < 12; round += 1) await new Promise(setImmediate); };
  const start = new Date(2027, 0, 2, 12, 34, 56).getTime();
  let now = 0;
  let timers = [];
  let timerId = 0;

  page.root = parse(page, indexSource);
  page.root.querySelectorAll('select').forEach((select) => { select.value = select.querySelector('[selected]').textContent; });
  const body = page.root.querySelector('body');
  const ids = new Map(page.root.querySelectorAll('[id]').map((node) => [node.id, node]));
  page.document = {
    documentElement: page.root, body, activeElement: body, hidden: false, listeners: {},
    addEventListener: Element.prototype.addEventListener,
    createElement: (tag) => new Element(page, tag), createElementNS: (_, tag) => new Element(page, tag),
    getElementById: (id) => ids.get(id) || null,
    querySelectorAll: (selector) => page.root.querySelectorAll(selector),
  };

  const entries = [{hash, state: null}];
  let entry = 0;
  const changed = (from) => { if (entries[entry].hash !== from) setImmediate(() => page.window.listeners.hashchange.forEach((listener) => listener({}))); };
  const go = (step) => { const from = entries[entry].hash; entry = Math.max(0, entry + step); changed(from); };
  class PageURL extends URL {
    static createObjectURL(blob) { page.blobs.set(`blob:${page.blobs.size}`, blob); return `blob:${page.blobs.size - 1}`; }
    static revokeObjectURL() {}
  }
  class Clock extends Date {
    constructor(...values) { super(...(values.length ? values : [start + now])); }
    static now() { return start + now; }
  }
  page.window = {
    DnscryptBridge: {available: () => true, encodeText: (text) => `encoded:${text}`, ...bridge},
    document: page.document, navigator: {language}, listeners: {}, Blob, URL: PageURL,
    addEventListener: Element.prototype.addEventListener,
    location: {
      get hash() { return entries[entry].hash; },
      set hash(value) { const from = entries[entry].hash; if (value !== from) { entries.splice(entry += 1, entries.length, {hash: value, state: null}); changed(from); } },
    },
    history: {
      get state() { return entries[entry].state; }, back: () => go(-1), go,
      replaceState(state, _, url) { entries[entry] = {hash: url === undefined ? entries[entry].hash : url, state}; },
    },
    localStorage: {getItem: (key) => (key in storage ? storage[key] : null), setItem(key, value) { storage[key] = value; }},
    matchMedia: (query) => ({matches: query.includes('reduced-motion'), addEventListener() {}}),
    getComputedStyle: () => ({color: 'rgb(0, 0, 0)', getPropertyValue: () => ''}),
    cancelAnimationFrame() {},
    setTimeout(callback, delay) { timerId += 1; timers.push({id: timerId, callback, at: now + delay}); return timerId; },
    clearTimeout(id) { timers = timers.filter((timer) => timer.id !== id); },
  };

  const find = (selector) => {
    const found = page.root.querySelector(selector);
    assert.ok(found, `the page has no ${selector}`);
    return found;
  };
  Object.assign(page, {
    find, settle,
    text: (selector) => find(selector).textContent,
    dialog: () => page.root.querySelectorAll('dialog').filter((dialog) => dialog.open).map((dialog) => dialog.id).join(),
    shown: () => page.root.querySelectorAll('[data-page]').filter((node) => node.classList.contains('on')).map((node) => node.dataset.page).join(),
    // What a finger can reach: not disabled, not hidden, and on the open page or dialog.
    async tap(selector) {
      const target = find(selector);
      const open = page.dialog();
      assert.ok(!target.disabled, `${selector} is disabled`);
      for (let node = target; node; node = node.parent) {
        assert.ok(!node.hidden && (!node.dataset.page || node.classList.contains('on')), `${selector} is not visible`);
      }
      assert.ok(!open || find(`#${open}`).contains(target), `the dialog ${open} covers ${selector}`);
      target.click();
      await settle();
    },
    async type(selector, text) { find(selector).value = text; find(selector).dispatch('input'); await settle(); },
    async open(route) { page.window.location.hash = `#${route}`; await settle(); },
    // Android leaves the WebUI if there is nowhere to go back to.
    canGoBack: () => entry > 0,
    async back() { go(-1); await settle(); },
    async hide(hidden) { page.document.hidden = hidden; page.document.listeners.visibilitychange.forEach((listener) => listener({})); await settle(); },
    async wait(duration) {
      for (const end = now + duration; now < end; now += 100) {
        for (let due; (due = timers.find((timer) => timer.at <= now + 100));) {
          timers = timers.filter((timer) => timer !== due);
          due.callback();
        }
        await settle();
      }
    },
  });
  vm.runInNewContext(appSource, {window: page.window, Date: Clock}, {filename: appPath});
  await settle();
  return page;
}

module.exports = {appSource, indexSource, openPage};
