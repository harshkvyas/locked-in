import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import vm from 'node:vm';
import { webcrypto } from 'node:crypto';

const scripts = ['backup-crypto.js', 'web-data.js', 'app.js'].map((name) => [name, readFileSync(new URL(`../${name}`, import.meta.url), 'utf8')]);
const key = 'locked-in.v1';
const at = '2026-10-17T14:30:00.000Z';
const ideas = () => Array.from({ length: 3 }, (_, i) => ({ title: `Idea ${i}`, why: 'Try one small step.', firstStep: 'Open the instructions.' }));
const state = () => ({
  sessions: [], ratings: {}, preference: 10, lastContext: null,
  tasks: [{ id: 'task-1', title: 'Keep my task', time: '', pageId: null, date: '2026-10-17', reminderSentDate: '', duration: 10, steps: [], done: false, createdAt: at, completionReceipts: [] }],
  pages: [], teenLayout: false,
  profile: { goals: ['school'], completedAt: at }, profileDismissed: true, personalOptions: ideas(), chosenOption: 1,
});
const backup = (data = state()) => JSON.stringify({ app: 'LOCKED IN', version: 1, exportedAt: at, data });
const workspaceState = () => {
  const data = state();
  data.pages = [{ id: 'page-1', title: 'Engineering lab', notes: 'The outline lives here.\nPrivate draft notes.', resumeNote: 'Continue with question two.', createdAt: at, updatedAt: at }];
  data.tasks[0].pageId = 'page-1';
  return data;
};

function browser({ raw = JSON.stringify(state()), bridge } = {}) {
  const elements = new Map(), storage = new Map([[key, raw]]), intervals = new Map(), timeouts = new Map(), blobs = new Map();
  const downloads = [], confirmations = [], writes = [], openedLinks = [];
  let failWrites = false, nextId = 0, clock = Date.parse(at);
  class ClockDate extends Date { constructor(...args) { super(...(args.length ? args : [clock])); } static now() { return clock; } }
  function element(selector) {
    if (elements.has(selector)) return elements.get(selector);
    const classes = new Set(), handlers = new Map();
    const node = {
      value: /duration-select|new-task-length/.test(selector) ? '10' : '', checked: false, disabled: false,
      textContent: '', innerHTML: '', innerText: '', style: {}, dataset: {}, handlers,
      classList: { add: (...names) => names.forEach((name) => classes.add(name)), remove: (...names) => names.forEach((name) => classes.delete(name)), contains: (name) => classes.has(name), toggle(name, force = !classes.has(name)) { if (force) classes.add(name); else classes.delete(name); return force; } },
      addEventListener(type, callback) { handlers.set(type, callback); },
      querySelectorAll() { return []; }, setAttribute() {}, focus() {}, showModal() { this.open = true; }, close() { this.open = false; }, reset() {},
      click() { if (this.download) downloads.push({ filename: this.download, blob: blobs.get(this.href) }); else if (this.href) openedLinks.push(this.href); return handlers.get('click')?.({ target: this }); },
    };
    elements.set(selector, node); return node;
  }
  const document = {
    title: '', hidden: false, querySelector: element,
    querySelectorAll: (selector) => selector.includes(',') ? selector.split(',').map((part) => element(part.trim())) : [],
    createElement: () => element(`created-${++nextId}`), addEventListener() {},
  };
  const context = vm.createContext({
    document, window: { scrollTo() {}, ...(bridge ? { lockedInChatGPT: bridge } : {}) }, navigator: {}, location: { protocol: 'file:' },
    Date: ClockDate, TextEncoder, TextDecoder, Blob, btoa, atob, crypto: { subtle: webcrypto.subtle, getRandomValues: (value) => webcrypto.getRandomValues(value), randomUUID: () => `session-${++nextId}` },
    localStorage: { getItem: (name) => storage.get(name) ?? null, setItem(name, value) { if (failWrites) throw new Error('Quota exceeded'); storage.set(name, value); writes.push(value); } },
    confirm: (message) => { confirmations.push(message); return true; },
    FileReader: class { readAsText(file) { this.result = file.text; this.onload(); } },
    URL: class extends URL { static createObjectURL(blob) { const id = `blob:${++nextId}`; blobs.set(id, blob); return id; } static revokeObjectURL() {} },
    setInterval: (callback) => { const id = ++nextId; intervals.set(id, callback); return id; }, clearInterval: (id) => intervals.delete(id),
    setTimeout: (callback) => { const id = ++nextId; timeouts.set(id, callback); return id; }, clearTimeout: (id) => timeouts.delete(id),
  });
  const run = (source) => vm.runInContext(source, context);
  run('globalThis.structuredClone = value => JSON.parse(JSON.stringify(value));');
  for (const [filename, source] of scripts) vm.runInContext(source, context, { filename });
  return {
    run, element, storage, intervals, downloads, confirmations, writes, openedLinks, advance: (milliseconds) => { clock += milliseconds; },
    snapshot: () => JSON.parse(run('JSON.stringify({ data, activeSession, timerId, remaining, personalOptions })')),
    failWrites: () => { failWrites = true; },
    async exportPlaintext() { run('exportData()'); element('#backup-plaintext').checked = true; await run('submitBackup()'); },
    async exportEncrypted(password) { run('exportData()'); element('#backup-password').value = password; element('#backup-password-confirm').value = password; await run('submitBackup()'); },
    import(text) { context.importFile = { text, size: Buffer.byteLength(text) }; run('importData(importFile)'); },
  };
}

test('corrupt saved data is preserved, reported, and blocked from writes or new sessions', () => {
  const raw = '{unreadable';
  const h = browser({ raw });
  assert.equal(h.run('loadBlocked'), true);
  assert.match(h.element('#storage-message').textContent, /not been overwritten/);
  assert.equal(h.element('#storage-notice').classList.contains('hidden'), false);
  assert.equal(h.element('#start-button').disabled, true);
  assert.equal(h.run('saveData()'), false);
  h.run('startSession()');
  assert.equal(h.snapshot().activeSession, null);
  assert.equal(h.storage.get(key), raw);
  assert.equal(h.writes.length, 0);
});

test('a storage quota failure keeps changes in memory and exposes a recovery notice', () => {
  const h = browser(), previous = h.storage.get(key);
  h.failWrites();
  assert.equal(h.run('data.preference = 15; saveData()'), false);
  assert.equal(h.snapshot().data.preference, 15);
  assert.equal(h.storage.get(key), previous);
  assert.match(h.element('#storage-message').textContent, /only in memory.*Export your data/);
  assert.equal(h.element('#storage-notice').classList.contains('hidden'), false);
});

test('invalid and foreign imports leave saved data and a running timer intact', () => {
  for (const text of ['not json', JSON.stringify({ version: 5, tasks: [] }), JSON.stringify({ app: 'Other', data: state() }), backup({ ...state(), tasks: [null] })]) {
    const h = browser(); h.run('startSession()');
    const before = h.snapshot(), saved = h.storage.get(key);
    h.import(text);
    assert.deepEqual(h.snapshot(), before);
    assert.equal(h.storage.get(key), saved);
    assert.ok(h.intervals.has(before.timerId));
    assert.equal(h.confirmations.length, 0);
    assert.match(h.element('#toast').textContent, /Invalid browser backup/);
  }
});

test('an import write failure preserves previous data and its running timer', () => {
  const h = browser(); h.run('startSession()');
  const before = h.snapshot(), saved = h.storage.get(key);
  h.failWrites(); h.import(backup({ ...state(), tasks: [] }));
  assert.deepEqual(h.snapshot(), before);
  assert.equal(h.storage.get(key), saved);
  assert.ok(h.intervals.has(before.timerId));
  assert.match(h.element('#toast').textContent, /Import did not replace your data/);
});

for (const action of ['import', 'reset']) test(`successful ${action} clears the old timer and late rating cannot restore its session`, () => {
  const h = browser(); h.run('startSession()');
  const oldTimer = h.snapshot().timerId;
  if (action === 'import') h.import(backup({ ...state(), tasks: [] })); else h.run('resetData()');
  const after = h.snapshot();
  assert.equal(after.activeSession, null);
  assert.equal(after.timerId, null);
  assert.equal(after.remaining, 0);
  assert.equal(h.intervals.has(oldTimer), false);
  h.run('recordRating("good")');
  assert.deepEqual(h.snapshot(), after);
  assert.deepEqual(JSON.parse(h.storage.get(key)).sessions, []);
  assert.deepEqual(JSON.parse(h.storage.get(key)).ratings, {});
});

test('actual export download redacts setup by default and includes it only on explicit selection', async () => {
  const h = browser(), before = h.snapshot().data;
  await h.exportPlaintext();
  const redacted = JSON.parse(await h.downloads[0].blob.text());
  assert.equal(redacted.data.profile, null);
  assert.deepEqual(redacted.data.personalOptions, []);
  assert.equal(redacted.data.chosenOption, null);
  assert.deepEqual(redacted.data.tasks, before.tasks);
  h.element('#export-profile').checked = true;
  await h.exportPlaintext();
  const included = JSON.parse(await h.downloads[1].blob.text());
  assert.deepEqual(included.data.profile, before.profile);
  assert.deepEqual(included.data.personalOptions, before.personalOptions);
  assert.deepEqual(h.snapshot().data, before);
  assert.equal(h.element('#export-profile').checked, false);
});

test('Delete setup removes profile and derived ideas while preserving tasks', () => {
  const h = browser(), before = h.snapshot().data;
  h.element('#delete-profile').click();
  const after = h.snapshot();
  assert.equal(after.data.profile, null);
  assert.deepEqual(after.personalOptions, []);
  assert.deepEqual(after.data.personalOptions, []);
  assert.equal(after.data.chosenOption, null);
  assert.deepEqual(after.data.tasks, before.tasks);
  assert.deepEqual(JSON.parse(h.storage.get(key)), after.data);
});

test('existing browser state upgrades to an empty workspace without losing saved tasks', () => {
  const legacy = state();
  delete legacy.pages;
  delete legacy.tasks[0].pageId;
  const h = browser({ raw: JSON.stringify(legacy) });
  assert.equal(h.run('loadBlocked'), false);
  assert.deepEqual(h.snapshot().data.pages, []);
  assert.equal(h.snapshot().data.tasks[0].pageId, null);
  assert.equal(h.snapshot().data.tasks[0].title, legacy.tasks[0].title);
  h.run('saveData()');
  const reopened = browser({ raw: h.storage.get(key) });
  assert.equal(reopened.run('loadBlocked'), false);
  assert.deepEqual(reopened.snapshot().data, h.snapshot().data);
});

test('a task created through the planner retains its selected page after save and reload', () => {
  const h = browser({ raw: JSON.stringify(workspaceState()) });
  h.element('#new-task-title').value = 'Write the introduction';
  h.element('#new-task-steps').value = 'Open the outline\nWrite one rough sentence';
  h.element('#new-task-page').value = 'page-1';
  h.element('#task-form').handlers.get('submit')({ preventDefault() {}, target: h.element('#task-form') });
  const added = h.snapshot().data.tasks.find((task) => task.title === 'Write the introduction');
  assert.ok(added);
  assert.equal(added.pageId, 'page-1');
  assert.deepEqual(added.steps.map((step) => step.text), ['Open the outline', 'Write one rough sentence']);
  const reopened = browser({ raw: h.storage.get(key) });
  assert.equal(reopened.run('loadBlocked'), false);
  assert.deepEqual(reopened.snapshot().data.tasks.find((task) => task.id === added.id), added);
  assert.deepEqual(reopened.snapshot().data.pages, workspaceState().pages);
});

test('the downloaded workspace backup retains page notes while omitting setup by default', async () => {
  const h = browser({ raw: JSON.stringify(workspaceState()) });
  await h.exportPlaintext();
  assert.equal(h.downloads.length, 1);
  const exported = JSON.parse(await h.downloads[0].blob.text());
  assert.deepEqual(exported.data.pages, workspaceState().pages);
  assert.equal(exported.data.tasks[0].pageId, 'page-1');
  assert.equal(exported.data.profile, null);
  assert.deepEqual(exported.data.personalOptions, []);
});

test('importing workspace pages preserves linked tasks and deleting local data clears both', () => {
  const h = browser();
  h.import(backup(workspaceState()));
  assert.equal(h.run('loadBlocked'), false);
  assert.deepEqual(h.snapshot().data.pages, workspaceState().pages);
  assert.equal(h.snapshot().data.tasks[0].pageId, 'page-1');
  const reopened = browser({ raw: h.storage.get(key) });
  assert.deepEqual(reopened.snapshot().data.pages, workspaceState().pages);
  assert.equal(reopened.snapshot().data.tasks[0].pageId, 'page-1');
  h.run('resetData()');
  assert.deepEqual(h.snapshot().data.pages, []);
  assert.deepEqual(h.snapshot().data.tasks, []);
  assert.deepEqual(JSON.parse(h.storage.get(key)).pages, []);
});

test('importing a task linked to a missing page preserves the current workspace', () => {
  const h = browser({ raw: JSON.stringify(workspaceState()) });
  const saved = h.storage.get(key), before = h.snapshot();
  const invalid = workspaceState();
  invalid.pages = [];
  h.import(backup(invalid));
  assert.deepEqual(h.snapshot(), before);
  assert.equal(h.storage.get(key), saved);
  assert.equal(h.confirmations.length, 0);
});
test('resetting duration learning preserves workspace notes, tasks, history and the active timer', () => {
  const h = browser({ raw: JSON.stringify(workspaceState()) });
  h.run("data.ratings = { 'small:steady': [{ duration: 10, rating: 'long', at: '2026-10-17T14:30:00.000Z' }] }; startSession();");
  const before = h.snapshot();
  h.element('#reset-learning').click();
  const after = h.snapshot();
  assert.deepEqual(after.data.pages, before.data.pages);
  assert.deepEqual(after.data.tasks, before.data.tasks);
  assert.deepEqual(after.data.sessions, before.data.sessions);
  assert.deepEqual(after.activeSession, before.activeSession);
  assert.equal(after.timerId, before.timerId);
  assert.deepEqual(after.data.ratings, {});
  assert.ok(h.intervals.has(before.timerId));
});

test('a delayed timer callback catches up to its deadline and finishes once without completing work', () => {
  const h = browser(); h.element('#duration-select').value = '5'; h.run('startSession()');
  const callback = h.intervals.get(h.snapshot().timerId);
  h.advance(90500); callback();
  assert.equal(h.snapshot().remaining, 210);
  h.advance(209500); callback();
  assert.equal(h.snapshot().remaining, 0);
  assert.equal(h.run('sessionPhase'), 'finished');
  assert.equal(h.snapshot().timerId, null);
  assert.equal(h.snapshot().data.sessions.length, 1);
  assert.equal(h.snapshot().data.sessions[0].timerEnded, true);
  assert.equal(h.snapshot().data.tasks[0].done, false);
  callback(); h.run('finishSession(false); resumeSession()');
  assert.equal(h.snapshot().data.sessions.length, 1);
  assert.equal(h.snapshot().data.sessions[0].timerEnded, true);
  assert.equal(h.snapshot().timerId, null);
});

test('pause preserves fractional remaining time across a long break and resume', () => {
  const h = browser(); h.run('startSession()');
  h.advance(1250); h.element('#pause-button').click();
  assert.equal(h.run('sessionPhase'), 'paused');
  assert.equal(h.run('pausedRemainingMs'), 598750);
  h.advance(3600000); h.element('#pause-button').click();
  assert.equal(h.run('sessionPhase'), 'running');
  h.advance(598749); h.run('tick()');
  assert.equal(h.snapshot().remaining, 1);
  assert.equal(h.snapshot().data.sessions.length, 0);
  h.advance(1); h.run('tick()');
  assert.equal(h.run('sessionPhase'), 'finished');
  assert.equal(h.snapshot().data.sessions.length, 1);
});

test('finish and feedback are idempotent and running sessions cannot be rated early', () => {
  const h = browser(); h.run('startSession(); recordRating("good")');
  assert.deepEqual(h.snapshot().data.ratings, {});
  h.run('finishSession(false); finishSession(true); recordRating("good"); recordRating("good")');
  assert.equal(h.snapshot().data.sessions.length, 1);
  assert.equal(h.snapshot().data.sessions[0].timerEnded, false);
  assert.equal(h.snapshot().data.ratings['small:steady'].length, 1);
  assert.equal(h.snapshot().activeSession, null);
  assert.equal(h.run('sessionPhase'), 'idle');
});

test('a stale timer callback cannot finish a new session after reset', () => {
  const h = browser(); h.run('startSession()');
  const oldCallback = h.intervals.get(h.snapshot().timerId);
  h.run('resetData(); startSession()');
  const newId = h.snapshot().activeSession.id;
  h.advance(700000); oldCallback();
  assert.equal(h.snapshot().activeSession.id, newId);
  assert.equal(h.run('sessionPhase'), 'running');
  assert.equal(h.snapshot().data.sessions.length, 0);
  h.run('tick()');
  assert.equal(h.snapshot().data.sessions.length, 1);
  assert.equal(h.snapshot().data.sessions[0].id, newId);
});

test('completion without evidence is a self-report and reopening preserves the receipt history', () => {
  const h = browser();
  assert.equal(h.run('completeTask(data.tasks[0])'), true);
  const first = h.snapshot().data.tasks[0].completionReceipts[0];
  assert.equal(first.verification, 'self_reported');
  assert.equal(first.note, ''); assert.equal(first.evidenceURL, null);
  h.advance(1000); h.run('reopenTask(data.tasks[0])');
  assert.equal(h.snapshot().data.tasks[0].done, false);
  assert.ok(h.snapshot().data.tasks[0].completionReceipts[0].reopenedAt);
  h.run('completeTask(data.tasks[0], {note:"Finished a Duolingo lesson", evidenceURL:"https://www.duolingo.com/profile/example"})');
  const task = h.snapshot().data.tasks[0];
  assert.equal(task.done, true); assert.equal(task.completionReceipts.length, 2);
  assert.equal(task.completionReceipts[0].id, first.id);
  assert.equal(task.completionReceipts[1].reopenedAt, null);
  assert.match(h.element('#task-list').innerHTML, /Not independently verified/);
  const reopened = browser({ raw: h.storage.get(key) });
  assert.deepEqual(reopened.snapshot().data.tasks[0].completionReceipts, task.completionReceipts);
});

test('unsafe evidence cannot mutate a task and a cancelled completion remains unfinished', () => {
  const h = browser(), before = h.snapshot().data.tasks[0];
  h.run('openTaskCompletion(data.tasks[0])');
  h.element('#completion-link').value = 'javascript:alert(1)';
  h.element('#completion-form').handlers.get('submit')({ preventDefault() {} });
  assert.match(h.element('#completion-error').textContent, /HTTPS/);
  assert.deepEqual(h.snapshot().data.tasks[0], before);
  h.element('#completion-cancel').click();
  assert.equal(h.snapshot().data.tasks[0].done, false);
});

test('an open completion sheet cannot mutate imported replacement tasks with the same ID', () => {
  const h = browser(); h.run('openTaskCompletion(data.tasks[0])');
  h.import(backup());
  h.element('#completion-note').value = 'Stale evidence';
  h.element('#completion-without-evidence').click();
  assert.equal(h.snapshot().data.tasks[0].done, false);
  assert.deepEqual(h.snapshot().data.tasks[0].completionReceipts, []);
});

test('receipt exports require their own opt-in and reset the choice after download', async () => {
  const h = browser(); h.run('completeTask(data.tasks[0], {note:"Private completed work", evidenceURL:"https://example.com/result"})');
  await h.exportPlaintext();
  const redacted = JSON.parse(await h.downloads[0].blob.text());
  assert.equal(redacted.data.tasks[0].done, true);
  assert.deepEqual(redacted.data.tasks[0].completionReceipts, []);
  h.element('#export-receipts').checked = true; await h.exportPlaintext();
  const included = JSON.parse(await h.downloads[1].blob.text());
  assert.equal(included.data.profile, null);
  assert.equal(included.data.tasks[0].completionReceipts[0].note, 'Private completed work');
  assert.equal(h.element('#export-receipts').checked, false);
  assert.equal(h.snapshot().data.tasks[0].completionReceipts.length, 1);
});

test('export defaults to password encryption and encrypted imports preserve validated workspace data', async () => {
  const h = browser({ raw: JSON.stringify(workspaceState()) });
  await h.exportEncrypted('My backup password 123');
  assert.equal(h.downloads.length, 1);
  const encrypted = await h.downloads[0].blob.text();
  assert.equal(JSON.parse(encrypted).format, 'locked-in-encrypted-backup');
  assert.equal(encrypted.includes('Private draft notes'), false);
  assert.equal(h.element('#backup-password').value, '');
  const restored = browser(); restored.import(encrypted);
  assert.equal(restored.element('#backup-dialog').open, true);
  restored.element('#backup-password').value = 'My backup password 123';
  await restored.run('submitBackup()');
  assert.deepEqual(restored.snapshot().data.pages, workspaceState().pages);
  assert.equal(restored.snapshot().data.tasks[0].pageId, 'page-1');
  assert.equal(restored.snapshot().data.profile, null);
});

test('wrong encrypted-backup passwords leave the current data, storage and running timer intact', async () => {
  const h = browser(); await h.exportEncrypted('My backup password 123');
  const encrypted = await h.downloads[0].blob.text();
  h.run('startSession()'); const before = h.snapshot(), saved = h.storage.get(key);
  h.import(encrypted); h.element('#backup-password').value = 'A wrong password 123';
  await h.run('submitBackup()');
  assert.match(h.element('#backup-error').textContent, /Could not unlock/);
  assert.deepEqual(h.snapshot(), before); assert.equal(h.storage.get(key), saved);
  assert.ok(h.intervals.has(before.timerId));
  assert.equal(h.element('#backup-password').value, '');
});

test('cancelled encryption cannot download a stale file or change replacement data', async () => {
  const h = browser(); h.run('exportData()');
  h.element('#backup-password').value = 'My backup password 123';
  h.element('#backup-password-confirm').value = 'My backup password 123';
  const pending = h.run('submitBackup()');
  h.run('resetData()'); const after = h.snapshot();
  await pending;
  assert.deepEqual(h.snapshot(), after); assert.equal(h.downloads.length, 0);
});

test('Teen layout stays local, hides sensitive setup and preserves prior records', () => {
  const h = browser(), before = h.snapshot().data;
  h.element('#teen-layout').checked = true;
  h.element('#teen-layout').handlers.get('change')();
  assert.equal(h.snapshot().data.teenLayout, true);
  assert.equal(h.element('#profile-panel').hidden, true);
  assert.equal(h.element('#workspace-nav-label').textContent, 'Today');
  assert.deepEqual(h.snapshot().data.profile, before.profile);
  assert.deepEqual(h.snapshot().data.tasks, before.tasks);
  h.run('openPersonalize()'); assert.equal(h.element('#personalize-dialog').open, false);
  const reopened = browser({ raw: h.storage.get(key) });
  assert.equal(reopened.snapshot().data.teenLayout, true);
  assert.equal(reopened.element('#profile-panel').hidden, true);
});

test('old cloud bridges are never called by local planner, completion, setup or report flows', () => {
  let calls = 0;
  const bridge = Object.fromEntries(['getState', 'signIn', 'refreshModels', 'disconnect', 'breakDownTask', 'personalStrategies'].map((method) => [method, () => { calls++; throw new Error('No cloud calls allowed'); }]));
  const h = browser({ bridge });
  h.run('startSession(); finishSession(); completeTask(data.tasks[0]); saveData()');
  h.element('#report-age').value = 'teen'; h.element('#report-age').handlers.get('change')();
  h.element('#report-message').value = 'The pause button did not respond.'; h.element('#report-preview-button').click();
  assert.equal(calls, 0); assert.equal(h.openedLinks.length, 0);
});

test('report age starts blank, blocks under-13 drafting, restricts teen reports, and sends nothing automatically', () => {
  const blocked = browser();
  assert.equal(blocked.element('#report-age').value, '');
  blocked.element('#report-age').value = 'under13'; blocked.element('#report-age').handlers.get('change')();
  blocked.element('#report-message').value = 'An app issue'; blocked.element('#report-preview-button').click(); blocked.element('#report-open').click();
  assert.equal(blocked.openedLinks.length, 0); assert.match(blocked.element('#report-age-help').textContent, /adult/);
  const h = browser(), saved = h.storage.get(key);
  h.element('#report-age').value = 'teen'; h.element('#report-age').handlers.get('change')();
  h.element('#report-message').value = 'An app issue';
  assert.equal(h.element('#report-kind').disabled, true);
  h.element('#report-kind').value = 'feedback'; h.element('#report-preview-button').click(); h.element('#report-open').click();
  assert.equal(h.openedLinks.length, 0);
  h.element('#report-kind').value = 'bug'; h.element('#report-preview-button').click();
  assert.equal(h.element('#report-preview-text').textContent, 'To: harshkapilvyas@gmail.com\nSubject: LOCKED IN bug report\n\nAn app issue');
  assert.equal(h.openedLinks.length, 0);
  h.element('#report-open').click();
  const draft = new URL(h.openedLinks[0]);
  assert.equal(draft.protocol, 'mailto:'); assert.equal(draft.searchParams.get('body'), 'An app issue');
  assert.equal(draft.searchParams.get('subject'), 'LOCKED IN bug report');
  assert.equal(h.storage.get(key), saved);
  h.element('#report-clear').click(); assert.equal(h.element('#report-age').value, '');
});

test('a more restrictive report age cannot be bypassed by choosing adult or clearing the draft', () => {
  for (const band of ['under13', 'teen']) {
    const h = browser(), saved = h.storage.get(key);
    h.element('#report-age').value = band; h.element('#report-age').handlers.get('change')();
    h.element('#report-clear').click();
    h.element('#report-age').value = 'adult'; h.element('#report-age').handlers.get('change')();
    h.element('#report-kind').value = 'feedback'; h.element('#report-message').value = 'Do not share';
    h.element('#report-preview-button').click(); h.element('#report-open').click();
    assert.equal(h.openedLinks.length, 0);
    assert.equal(h.element('#report-kind').disabled, true);
    if (band === 'under13') {
      h.element('#report-kind').value = 'bug'; h.element('#report-preview-button').click(); h.element('#report-open').click();
      assert.equal(h.openedLinks.length, 0);
    }
    assert.equal(h.storage.get(key), saved);
  }
});
