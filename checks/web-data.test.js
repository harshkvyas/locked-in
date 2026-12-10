import test from 'node:test';
import assert from 'node:assert/strict';
import '../web-data.js';

const { DEFAULT_STATE, MAX_BACKUP_BYTES, validateState, parseBackup, exportBackup, safeEvidenceURL, renderCompletionReceipts } = globalThis.LockedInData;
const at = '2026-10-17T14:30:00.000Z';
const makeState = () => ({
  ...structuredClone(DEFAULT_STATE),
  sessions: [{ id: 'session-1', date: '2026-10-17', startedAt: at, task: 'Read the prompt', context: 'small:steady', size: 'small', energy: 'steady', duration: 10, timerEnded: false }],
  tasks: [{ id: 'task-1', title: 'Start the lab', time: '09:30', pageId: null, date: '2026-10-17', reminderSentDate: '', duration: 10, steps: [{ text: 'Open the instructions', done: false }], done: false, createdAt: at, completionReceipts: [] }],
  ratings: { 'small:steady': [{ duration: 10, rating: 'good', at }] },
  lastContext: 'small:steady',
  profile: { goals: ['school'], friction: ['starting'], identity: ['exploring'], diagnosisStatus: 'prefer_not_to_say', medication: 'skip', dailyPatterns: ['caffeine_skip', 'meal_unsure', 'movement_unsure'], support: ['tiny'], completedAt: at },
  profileDismissed: true,
  personalOptions: [
    { title: 'Start small', why: 'Try one manageable step.', firstStep: 'Open the instructions.' },
    { title: 'Choose one', why: 'Try fewer choices.', firstStep: 'Pick one task.' },
    { title: 'Try a timer', why: 'Try a short focus block.', firstStep: 'Choose five minutes.' },
  ],
  chosenOption: 1,
});
const legacy = (state = makeState()) => JSON.stringify({ app: 'LOCKED IN', exportedAt: at, data: state });
const makeWorkspace = () => {
  const state = makeState();
  state.pages = [
    { id: 'page-1', title: 'Engineering lab', notes: 'Read the brief.\nKeep the draft here. 📝', resumeNote: 'Resume at question two.', createdAt: at, updatedAt: at },
    { id: 'page-2', title: 'Ideas', notes: '', resumeNote: '', createdAt: at, updatedAt: at },
  ];
  state.tasks[0].pageId = 'page-1';
  return state;
};

test('the classic-script API and its default state cannot be mutated', () => {
  assert.ok(Object.isFrozen(globalThis.LockedInData));
  assert.ok(Object.isFrozen(DEFAULT_STATE));
  assert.ok(Object.isFrozen(DEFAULT_STATE.tasks));
  assert.ok(Object.isFrozen(DEFAULT_STATE.pages));
  assert.deepEqual(validateState(structuredClone(DEFAULT_STATE)), DEFAULT_STATE);
});

test('a genuine legacy browser export round-trips tasks, sessions, profile, strategies and feedback', () => {
  assert.deepEqual(parseBackup(legacy()), makeState());
  const state = makeState();
  delete state.profile;
  delete state.profileDismissed;
  delete state.personalOptions;
  delete state.chosenOption;
  assert.equal(parseBackup(legacy(state)).profile, null);
});

test('default export omits profile and derived ideas without changing the original data', () => {
  const state = makeState();
  const before = structuredClone(state);
  const envelope = exportBackup(state);
  assert.equal(envelope.version, 1);
  assert.equal(envelope.data.profile, null);
  assert.equal(envelope.data.profileDismissed, false);
  assert.deepEqual(envelope.data.personalOptions, []);
  assert.equal(envelope.data.chosenOption, null);
  assert.deepEqual(state, before);
  assert.deepEqual(parseBackup(JSON.stringify(envelope)).tasks, state.tasks);
  assert.deepEqual(envelope.data.sessions, state.sessions);
});

test('profile export requires explicit opt-in and fully round-trips', () => {
  const state = makeState();
  const envelope = exportBackup(state, { includeProfile: true });
  assert.deepEqual(parseBackup(JSON.stringify(envelope)), state);
  envelope.data.profile.goals.push('work');
  envelope.data.tasks[0].steps[0].done = true;
  assert.deepEqual(state, makeState());
});

test('foreign/native exports, unknown versions and invalid top-level shapes are rejected', () => {
  for (const value of [null, [], { app: 'Other', data: makeState() }, { app: 'LOCKED IN Native', data: makeState() }, { app: 'LOCKED IN', version: 2, data: makeState() }, { app: 'LOCKED IN', version: '1', data: makeState() }, { app: 'LOCKED IN', data: [] }, { app: 'LOCKED IN', data: null }, { app: 'LOCKED IN', data: {} }]) {
    assert.throws(() => parseBackup(JSON.stringify(value)), Error);
  }
  assert.throws(() => parseBackup('not JSON'), Error);
  assert.throws(() => parseBackup({}), Error);
});

test('malformed nested records, dates, duration, contexts and booleans are rejected', () => {
  const changes = [
    (s) => { s.tasks = {}; }, (s) => { s.tasks[0] = null; },
    (s) => { s.tasks[0].title = 4; }, (s) => { s.tasks[0].title = ''; },
    (s) => { s.tasks[0].steps = [null]; }, (s) => { s.tasks[0].steps[0].done = 'false'; },
    (s) => { s.tasks[0].duration = 900; }, (s) => { s.tasks[0].time = '24:00'; },
    (s) => { s.tasks[0].date = '2026-02-30'; }, (s) => { s.tasks[0].createdAt = 'yesterday'; },
    (s) => { s.tasks[0].reminderSentDate = '2026-13-01'; },
    (s) => { s.sessions[0].duration = '10'; }, (s) => { s.sessions[0].task = {}; },
    (s) => { s.sessions[0].context = 'large:high'; }, (s) => { s.sessions[0].size = 'huge'; },
    (s) => { s.sessions[0].timerEnded = null; }, (s) => { s.preference = -1; },
    (s) => { s.lastContext = 'small:unknown'; }, (s) => { s.profileDismissed = 'yes'; },
  ];
  for (const change of changes) {
    const state = makeState();
    change(state);
    assert.throws(() => parseBackup(legacy(state)), Error);
  }
});

test('duplicate task/session IDs are rejected before replacing existing data', () => {
  const state = makeState();
  state.tasks.push(structuredClone(state.tasks[0]));
  assert.throws(() => validateState(state), /unique/);
  state.tasks.pop();
  state.sessions[0].id = state.tasks[0].id;
  assert.throws(() => validateState(state), /unique/);
});

test('ratings must be an object of supported contexts containing valid rating arrays', () => {
  for (const ratings of [null, [], { 'small:steady': null }, { 'small:steady': {} }, { 'small:steady': [null] }, { 'small:steady': [{ duration: 10, rating: 'excellent', at }] }, { 'small:steady': [{ duration: 1, rating: 'good', at }] }, { 'small:steady': [{ duration: 10, rating: 'good', at: '' }] }, { 'huge:steady': [] }]) {
    assert.throws(() => validateState({ ...makeState(), ratings }), Error);
  }
});

test('profile choices, grouped choices, strategy fields and chosen indexes are validated', () => {
  const changes = [
    (s) => { s.profile = []; }, (s) => { s.profile.goals = 'school'; },
    (s) => { s.profile.identity = ['invented']; }, (s) => { s.profile.goals = ['school', 'school']; },
    (s) => { s.profile.diagnosisStatus = 'confirmed'; }, (s) => { s.profile.medication = 'recommend'; },
    (s) => { s.profile.dailyPatterns = ['caffeine_helps', 'caffeine_skip']; },
    (s) => { s.profile.completedAt = 'invalid'; }, (s) => { s.personalOptions = null; },
    (s) => { s.personalOptions[0].why = {}; }, (s) => { s.personalOptions[0] = null; },
    (s) => { s.personalOptions.pop(); }, (s) => { s.chosenOption = 3; },
    (s) => { s.chosenOption = -1; }, (s) => { s.chosenOption = '1'; },
  ];
  for (const change of changes) {
    const state = makeState(); change(state);
    assert.throws(() => validateState(state), Error);
  }
});

test('unknown fields and prototype-looking properties never enter sanitized state', () => {
  const state = makeState();
  state.unknown = { data: 'ignored' };
  state.tasks[0].unknown = 'ignored';
  const text = legacy(state).replace('"data":{', '"data":{"__proto__":{"polluted":true},"constructor":{"polluted":true},');
  const parsed = parseBackup(text);
  assert.equal(Object.hasOwn(parsed, '__proto__'), false);
  assert.equal(Object.hasOwn(parsed, 'constructor'), false);
  assert.equal(Object.hasOwn(parsed, 'unknown'), false);
  assert.equal(Object.hasOwn(parsed.tasks[0], 'unknown'), false);
  assert.equal(Object.prototype.polluted, undefined);
});

test('the file-size limit counts UTF-8 bytes, including multibyte text', () => {
  assert.equal(MAX_BACKUP_BYTES, 5 * 1024 * 1024);
  assert.throws(() => parseBackup(' '.repeat(MAX_BACKUP_BYTES + 1)), /5 MB/);
  const unicode = 'é'.repeat(Math.floor(MAX_BACKUP_BYTES / 2) + 1);
  assert.ok(unicode.length < MAX_BACKUP_BYTES);
  assert.throws(() => parseBackup(unicode), /5 MB/);
});

test('text has bounded record size without an arbitrary task-count limit', () => {
  const state = makeState();
  state.tasks[0].title = 'x'.repeat(1001);
  assert.throws(() => validateState(state), /task title/);
  state.tasks = Array.from({ length: 1001 }, (_, index) => ({ ...makeState().tasks[0], id: `task-${index}` }));
  assert.equal(parseBackup(legacy(state)).tasks.length, 1001);
});

test('large in-memory data can be exported for recovery even above the import limit', () => {
  const state = makeState();
  const template = { ...state.tasks[0], title: 'x'.repeat(1000), steps: [{ text: 'y'.repeat(2000), done: false }] };
  state.tasks = Array.from({ length: 2000 }, (_, index) => ({ ...template, id: `task-${index}` }));
  const text = JSON.stringify(exportBackup(state), null, 2);
  assert.ok(new TextEncoder().encode(text).byteLength > MAX_BACKUP_BYTES);
  assert.equal(JSON.parse(text).data.tasks.length, 2000);
  assert.equal(JSON.parse(text).data.profile, null);
  assert.throws(() => parseBackup(text), /5 MB/);
});

test('legacy state without pages or task page links upgrades without losing existing data', () => {
  const state = makeState();
  delete state.pages;
  delete state.tasks[0].pageId;
  const parsed = parseBackup(legacy(state));
  assert.deepEqual(parsed, makeState());
  assert.deepEqual(parsed.pages, []);
  assert.equal(parsed.tasks[0].pageId, null);
  assert.equal(Object.hasOwn(state, 'pages'), false);
  assert.equal(Object.hasOwn(state.tasks[0], 'pageId'), false);
});

test('workspace pages, notes, resume notes and task links survive redacted and full exports', () => {
  const state = makeWorkspace();
  for (const includeProfile of [false, true]) {
    const envelope = exportBackup(state, { includeProfile });
    assert.equal(envelope.version, 1);
    const parsed = parseBackup(JSON.stringify(envelope));
    assert.deepEqual(parsed.pages, state.pages);
    assert.equal(parsed.tasks[0].pageId, 'page-1');
    assert.equal(parsed.profile === null, !includeProfile);
    assert.deepEqual(parsed.personalOptions, includeProfile ? state.personalOptions : []);
  }
  const copy = validateState(state);
  copy.pages[0].notes = 'Changed copy';
  assert.deepEqual(state, makeWorkspace());
});

test('page fields are whitelisted and text limits accept their exact boundaries', () => {
  const state = makeWorkspace();
  state.pages[0] = { ...state.pages[0], title: 't'.repeat(160), notes: 'n'.repeat(20000), resumeNote: 'r'.repeat(500), unknown: 'ignored' };
  const parsed = parseBackup(legacy(state));
  assert.equal(parsed.pages[0].title.length, 160);
  assert.equal(parsed.pages[0].notes.length, 20000);
  assert.equal(parsed.pages[0].resumeNote.length, 500);
  assert.equal(Object.hasOwn(parsed.pages[0], 'unknown'), false);
});

test('invalid page shapes, text, timestamps and foreign task links are rejected', () => {
  const changes = [
    (s) => { s.pages = null; }, (s) => { s.pages = {}; }, (s) => { s.pages[0] = null; },
    (s) => { s.pages[0] = []; }, (s) => { s.pages[0].id = ''; },
    (s) => { s.pages[0].title = ''; }, (s) => { s.pages[0].title = 't'.repeat(161); },
    (s) => { s.pages[0].notes = {}; }, (s) => { s.pages[0].notes = 'n'.repeat(20001); },
    (s) => { s.pages[0].resumeNote = false; }, (s) => { s.pages[0].resumeNote = 'r'.repeat(501); },
    (s) => { s.pages[0].createdAt = 'yesterday'; }, (s) => { s.pages[0].updatedAt = '2026-02-30T14:30:00.000Z'; },
    (s) => { s.tasks[0].pageId = 'missing-page'; }, (s) => { s.tasks[0].pageId = 1; },
    (s) => { s.tasks[0].pageId = ''; }, (s) => { s.pages = []; },
  ];
  for (const change of changes) {
    const state = makeWorkspace(); change(state);
    assert.throws(() => validateState(state), Error);
  }
});

test('page IDs must be unique across pages, tasks and focus sessions', () => {
  for (const existingId of ['page-1', 'task-1', 'session-1']) {
    const state = makeWorkspace();
    state.pages[1].id = existingId;
    assert.throws(() => validateState(state), /unique/);
  }
});

const receipt = () => ({ id: 'receipt-1', completedAt: at, note: 'Finished one language lesson.', evidenceURL: 'https://example.com/result', verification: 'self_reported', reopenedAt: null });
test('legacy tasks default to no receipts and private evidence exports need separate consent', () => {
  const state = makeState(); delete state.tasks[0].completionReceipts;
  assert.deepEqual(validateState(state).tasks[0].completionReceipts, []);
  state.tasks[0].completionReceipts = [receipt()]; state.tasks[0].done = true;
  for (const includeProfile of [false, true]) assert.deepEqual(exportBackup(state, { includeProfile }).data.tasks[0].completionReceipts, []);
  const exported = exportBackup(state, { includeReceipts: true });
  assert.deepEqual(parseBackup(JSON.stringify(exported)).tasks[0].completionReceipts, [receipt()]);
  exported.data.tasks[0].completionReceipts[0].note = 'Edited exported copy';
  assert.equal(state.tasks[0].completionReceipts[0].note, receipt().note);
});

test('receipt schema rejects malformed records, false verification, duplicate IDs and unsafe links', () => {
  const changes = [
    (s) => { s.tasks[0].completionReceipts = null; }, (s) => { s.tasks[0].completionReceipts = [null]; },
    (s) => { s.tasks[0].completionReceipts[0].note = 'x'.repeat(1001); },
    (s) => { s.tasks[0].completionReceipts[0].completedAt = 'today'; },
    (s) => { s.tasks[0].completionReceipts[0].reopenedAt = false; },
    (s) => { s.tasks[0].completionReceipts[0].verification = 'AI_verified'; },
    (s) => { s.tasks[0].completionReceipts[0].id = 'task-1'; },
    (s) => { s.tasks[0].completionReceipts.push(receipt()); },
  ];
  for (const change of changes) {
    const state = makeState(); state.tasks[0].completionReceipts = [receipt()]; change(state);
    assert.throws(() => validateState(state), Error);
  }
  for (const url of ['http://example.com', 'javascript:alert(1)', 'data:text/html,hi', 'https://name:secret@example.com', 'https://example.com/\nprivate', '/relative', {}, 'https://example.com/' + 'x'.repeat(2048)]) {
    const state = makeState(); state.tasks[0].completionReceipts = [{ ...receipt(), evidenceURL: url }];
    assert.throws(() => validateState(state), Error);
  }
});

test('receipt rendering escapes notes and only creates credential-free HTTPS evidence links', () => {
  const record = { ...receipt(), note: '<img src=x onerror=alert(1)> & "private"', reopenedAt: at };
  const html = renderCompletionReceipts({ done: false, completionReceipts: [record] });
  assert.match(html, /&lt;img/); assert.doesNotMatch(html, /<img/);
  assert.match(html, /task reopened/); assert.match(html, /Not independently verified/);
  assert.match(html, /href="https:\/\/example.com\/result"/);
  assert.match(html, /rel="noopener noreferrer"/); assert.match(html, /referrerpolicy="no-referrer"/);
  const unsafe = renderCompletionReceipts({ done: true, completionReceipts: [{ ...record, evidenceURL: 'javascript:alert(1)' }] });
  assert.doesNotMatch(unsafe, /href=/);
  assert.equal(safeEvidenceURL('https://EXAMPLE.com/result'), 'https://example.com/result');
});
