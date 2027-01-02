// SPDX-FileCopyrightText: 2026 Night114514
// SPDX-License-Identifier: AGPL-3.0-or-later
(function installDnscryptBridge(globalObject) {
  'use strict';

  const host = globalObject.window || globalObject;
  const controlScript = '/data/adb/modules/dnscrypt-proxy-root/scripts/dnscrypt-control.sh';
  const exitMarker = '__DPR_EXIT_7d393ba6__';
  const listKinds = new Set(['blocked-names', 'own-blocked-names', 'allowed-names', 'blocked-ips', 'allowed-ips']);
  let callbackCounter = 0;
  let lastCommand = Promise.resolve();

  const actionRules = Object.freeze({
    'apply-iptables': [0, 0],
    'apply-subscriptions': [0, 0],
    'auto-update': [0, 0],
    'check-update': [0, 0],
    'dns-test': [1, 1],
    'export-config': [0, 0],
    'get-config': [0, 0],
    'get-dns-mode': [0, 0],
    'get-list': [1, 1],
    'get-mode': [0, 0],
    'get-subscriptions': [0, 0],
    'health': [0, 0],
    'import-config-b64': [1, 1],
    'leak-test': [0, 0],
    'list-resolvers': [0, 0],
    'list-summary': [0, 0],
    'logs': [0, 1],
    'ping-all': [0, 0],
    'ping-resolver': [1, 1],
    'protocol-status': [0, 0],
    'query-stats': [0, 1],
    'quick-mode': [1, 1],
    'remove-iptables': [0, 0],
    'restart': [0, 0],
    'save-config-b64': [1, 1],
    'save-list-b64': [2, 3],
    'save-subscriptions-b64': [1, 1],
    'service-state': [0, 0],
    'set-dns-mode': [1, 1],
    'set-resolvers': [1, 1],
    'start': [0, 0],
    'status': [0, 0],
    'stop': [0, 0],
    'update': [0, 0],
  });

  function bridgeAvailable() {
    return Boolean(host.ksu && typeof host.ksu.exec === 'function');
  }

  function shellQuote(value) {
    const text = String(value);
    if (text.includes('\0')) throw new Error('Command arguments cannot contain NUL bytes');
    return `'${text.replace(/'/g, `'"'"'`)}'`;
  }

  // Descriptor 3 is closed for the command itself: a daemon it starts would keep it,
  // and the output would never end.
  function wrapCommand(command) {
    return `{ __dpr_err=$( ( ${command} ) 2>&1 1>&3 3>&-); __dpr_rc=$?; `
      + `if [ "$__dpr_rc" -ne 0 ] && [ -n "$__dpr_err" ]; then printf '\\n%s' "$__dpr_err"; fi; `
      + `printf '${exitMarker}%s' "$__dpr_rc"; } 3>&1`;
  }

  function parseMarkedOutput(output) {
    if (typeof output !== 'string') {
      throw new Error('KernelSU/APatch command bridge returned no output');
    }
    const markerIndex = output.lastIndexOf(exitMarker);
    if (markerIndex < 0) {
      throw new Error('KernelSU/APatch command bridge did not return an exit status');
    }
    const statusText = output.slice(markerIndex + exitMarker.length).trim();
    const commandOutput = output.slice(0, markerIndex);
    if (!/^[0-9]+$/.test(statusText)) {
      throw new Error('KernelSU/APatch command bridge returned an invalid exit status');
    }
    if (Number(statusText) !== 0) {
      throw new Error(commandOutput.trim() || `Command failed with exit status ${statusText}`);
    }
    return commandOutput;
  }

  function normalizeNativeResult(result) {
    if (typeof result === 'string') return parseMarkedOutput(result);
    if (!result || typeof result !== 'object') {
      throw new Error('KernelSU/APatch command bridge returned no output');
    }
    const errno = Number(result.errno);
    const stdout = typeof result.stdout === 'string' ? result.stdout : '';
    const stderr = typeof result.stderr === 'string' ? result.stderr : '';
    if (stdout.includes(exitMarker)) return parseMarkedOutput(stdout);
    if (!Number.isInteger(errno) || errno < 0) {
      throw new Error('KernelSU/APatch command bridge returned an invalid native status');
    }
    if (errno !== 0) throw new Error(stderr.trim() || stdout.trim() || `Command failed with exit status ${errno}`);
    return stdout;
  }

  function invokeNative(wrappedCommand) {
    if (!bridgeAvailable()) {
      return Promise.reject(new Error('KernelSU/APatch command bridge is unavailable'));
    }
    return new Promise((resolve, reject) => {
      const callbackName = `dpr_exec_${Date.now()}_${callbackCounter++}`;
      let settled = false;
      const cleanup = () => {
        try {
          delete host[callbackName];
        } catch (_) {
          host[callbackName] = undefined;
        }
      };
      const finish = (result) => {
        if (settled) return;
        settled = true;
        cleanup();
        try {
          resolve(normalizeNativeResult(result));
        } catch (error) {
          reject(error);
        }
      };
      host[callbackName] = (errno, stdout, stderr) => finish({errno, stdout, stderr});
      try {
        // Current KernelSU uses (command, JSON options, callback name). Legacy
        // KernelSU/APatch bridges ignore the extra arguments and return a string.
        const immediate = host.ksu.exec(wrappedCommand, '{}', callbackName);
        if (immediate !== undefined) {
          Promise.resolve(immediate).then(finish, (error) => {
            settled = true;
            cleanup();
            reject(error);
          });
        }
      } catch (error) {
        settled = true;
        cleanup();
        reject(error);
      }
    });
  }

  // exec blocks the page until the command ends: taps freeze, and nothing is drawn
  // if the first command is slow. spawn does not. Some managers hand its output to
  // the page inside a "javascript:" URL, which decodes %XX and is ignored above
  // 2 MiB, so the output travels as short lines of base64.
  function spawnNative(wrappedCommand) {
    return new Promise((resolve, reject) => {
      const callbackName = `dpr_spawn_${Date.now()}_${callbackCounter++}`;
      const lines = [];
      host[callbackName] = {
        stdout: {emit: (_event, line) => lines.push(line)},
        stderr: {emit: () => {}},
        emit: (event) => {
          if (event !== 'exit') return;
          delete host[callbackName];
          try {
            resolve(parseMarkedOutput(decodeText(lines.join('')).replace(/\r\n?/g, '\n')));
          } catch (error) {
            reject(error);
          }
        },
      };
      try {
        host.ksu.spawn(`${wrappedCommand} | base64 -w 65536`, '[]', '{}', callbackName);
      } catch (error) {
        delete host[callbackName];
        reject(error);
      }
    });
  }

  // One command at a time: the backend refuses a second one while it holds its lock.
  // Reading the logs needs no lock, and helps most while another command runs.
  async function execCommand(command, alone) {
    if (typeof command !== 'string' || command.length === 0 || command.length > 20_000_000) {
      throw new Error('Command is empty or exceeds the bridge safety limit');
    }
    const run = bridgeAvailable() && typeof host.ksu.spawn === 'function' ? spawnNative : invokeNative;
    if (!alone) return run(wrapCommand(command));
    const result = lastCommand.then(() => run(wrapCommand(command)));
    lastCommand = result.catch(() => {});
    return result;
  }

  function validateControlArguments(action, args) {
    const rule = actionRules[action];
    if (!rule) throw new Error(`Unsupported control action: ${action}`);
    if (!Array.isArray(args) || args.length < rule[0] || args.length > rule[1]) {
      throw new Error(`Unexpected argument count for ${action}`);
    }
    for (const argument of args) {
      if (typeof argument !== 'string' || argument.length > 15_000_000 || argument.includes('\0')) {
        throw new Error(`Invalid argument for ${action}`);
      }
    }
    if ((action === 'get-list' || action === 'save-list-b64') && !listKinds.has(args[0])) {
      throw new Error('Unknown managed list kind');
    }
    if (action === 'save-list-b64' && args[2] !== undefined && args[2] !== 'apply') {
      throw new Error('Unknown list commit mode');
    }
    if (action === 'query-stats' && args.length && args[0] !== 'today' && args[0] !== 'all') {
      throw new Error('Unknown range of statistics');
    }
  }

  function control(action, args = []) {
    validateControlArguments(action, args);
    const words = [controlScript, action, ...args];
    let input = '';
    const payload = action === 'save-list-b64' ? 3 : 2;
    if (action.endsWith('-b64') && words[payload]) {
      // An argument holds at most 128 KiB, so the payload goes through stdin. If the
      // backend refuses before it reads that, only its own message matters.
      input = `echo ${shellQuote(words[payload])} 2>/dev/null | `;
      words[payload] = '-';
    }
    return execCommand(`${input}sh ${words.map(shellQuote).join(' ')}`, action !== 'logs');
  }

  function bytesToBase64(bytes) {
    let binary = '';
    const chunkSize = 0x8000;
    for (let offset = 0; offset < bytes.length; offset += chunkSize) {
      binary += String.fromCharCode(...bytes.subarray(offset, offset + chunkSize));
    }
    return host.btoa(binary);
  }

  function encodeText(text) {
    const value = String(text);
    if (typeof host.TextEncoder === 'function') {
      return bytesToBase64(new host.TextEncoder().encode(value));
    }
    const binary = encodeURIComponent(value).replace(/%([0-9A-F]{2})/g, (_, hex) => (
      String.fromCharCode(Number.parseInt(hex, 16))
    ));
    return host.btoa(binary);
  }

  function decodeText(encoded) {
    const binary = host.atob(String(encoded));
    const bytes = new Uint8Array(binary.length);
    for (let index = 0; index < binary.length; index += 1) bytes[index] = binary.charCodeAt(index);
    if (typeof host.TextDecoder === 'function') return new host.TextDecoder().decode(bytes);
    let escaped = '';
    for (const byte of bytes) escaped += `%${(`0${byte.toString(16)}`).slice(-2)}`;
    return decodeURIComponent(escaped);
  }

  async function status() {
    return JSON.parse(await control('status'));
  }

  function getList(kind) {
    return control('get-list', [kind]);
  }

  function saveList(kind, text, apply = false) {
    return control('save-list-b64', [kind, encodeText(text), ...(apply ? ['apply'] : [])]);
  }

  const api = Object.freeze({
    available: bridgeAvailable,
    control,
    decodeText,
    encodeText,
    getList,
    saveList,
    status,
  });
  host.DnscryptBridge = api;
  globalObject.DnscryptBridge = api;
}(globalThis));
