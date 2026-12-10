import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import vm from 'node:vm';

test('desktop enforces offline renderer requests, denies permissions and exposes no content IPC bridge', async () => {
  const windows = [], outside = [], flags = [];
  let requestFilter, requestGuard, permissionGuard, permissionCheck;
  class BrowserWindow {
    constructor(options) {
      this.options = options; windows.push(this);
      this.webContents = { setWindowOpenHandler: (handler) => { this.open = handler; }, on() {} };
    }
    async loadFile(file) { this.file = file; }
    static getAllWindows() { return windows; }
  }
  const app = { commandLine: { appendSwitch: (flag) => flags.push(flag) }, whenReady: () => Promise.resolve(), on() {} };
  const session = { defaultSession: {
    webRequest: { onBeforeRequest: (filter, guard) => { requestFilter = filter; requestGuard = guard; } },
    setPermissionRequestHandler: (guard) => { permissionGuard = guard; }, setPermissionCheckHandler: (guard) => { permissionCheck = guard; },
  } };
  const original = readFileSync(new URL('../desktop/main.js', import.meta.url), 'utf8');
  const source = original.replace(/^import .*;\n/gm, '').replaceAll('import.meta.url', JSON.stringify(new URL('../desktop/main.js', import.meta.url).href));
  vm.runInNewContext(source, { app, BrowserWindow, session, shell: { openExternal: (url) => outside.push(url) }, join, fileURLToPath, pathToFileURL, URL, process: { platform: 'linux' } });
  await Promise.resolve(); await Promise.resolve();
  assert.equal(windows.length, 1); assert.match(windows[0].file, /index\.html$/);
  assert.equal(windows[0].options.webPreferences.preload, undefined);
  assert.equal(windows[0].options.webPreferences.nodeIntegration, false);
  assert.equal(windows[0].options.webPreferences.sandbox, true);
  assert.equal(windows[0].options.webPreferences.spellcheck, false);
  assert.ok(flags.includes('disable-background-networking'));
  assert.deepEqual(Array.from(requestFilter.urls), ['http://*/*', 'https://*/*', 'ws://*/*', 'wss://*/*']);
  let cancelled;
  requestGuard({ url: 'https://example.com/private' }, ({ cancel }) => { cancelled = cancel; }); assert.equal(cancelled, true);
  permissionGuard(null, 'camera', (allowed) => assert.equal(allowed, false)); assert.equal(permissionCheck(), false);
  assert.equal(outside.length, 0);
  windows[0].open({ url: 'mailto:harshkapilvyas@gmail.com?body=User-chosen-message' });
  assert.equal(outside.length, 1); assert.match(outside[0], /^mailto:/);
  windows[0].open({ url: 'javascript:alert(1)' }); assert.equal(outside.length, 1);
  assert.doesNotMatch(readFileSync(new URL('../desktop/preload.cjs', import.meta.url), 'utf8'), /exposeInMainWorld|ipcRenderer/);
  const pkg = JSON.parse(readFileSync(new URL('../package.json', import.meta.url), 'utf8'));
  assert.equal(pkg.scripts.start, 'electron .'); assert.equal(pkg.dependencies['@siwc/local'], undefined);
});
