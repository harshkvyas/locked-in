import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import vm from 'node:vm';

const source = readFileSync(new URL('../workspace.js', import.meta.url), 'utf8');
const at = '2026-10-17T14:30:00.000Z';
const fixture = () => ({
  pages: [
    { id: 'page-1', title: 'Lab', notes: 'Original notes', resumeNote: 'Open the draft', createdAt: at, updatedAt: at },
    { id: 'page-2', title: 'Ideas', notes: '', resumeNote: '', createdAt: at, updatedAt: at },
  ],
  tasks: [
    { id: 'task-1', title: 'Write the introduction', pageId: 'page-1', done: false, steps: [{ text: 'Open the outline', done: false }] },
    { id: 'task-2', title: 'Read the prompt', pageId: 'page-1', done: true, steps: [] },
    { id: 'task-3', title: 'Unsorted idea', pageId: null, done: false, steps: [] },
  ],
});

function workspace({ readOnly = false, confirmDelete = true } = {}) {
  let state = fixture(), sequence = 0;
  const elements = new Map(), rootHandlers = new Map(), timers = new Map();
  const saves = [], focused = [], confirmations = [], completed = [], reopened = [];
  const editable = new Set(['#workspace-page-title', '#workspace-notes', '#workspace-resume', '#workspace-new-title', '#workspace-delete-page', '#workspace-task-title', '#workspace-task-step']);
  const document = { activeElement: null };
  function element(selector, attributes = {}) {
    if (elements.has(selector)) return elements.get(selector);
    const attrs = new Map(Object.entries(attributes)), handlers = new Map(), classes = new Set();
    if (editable.has(selector)) attrs.set('data-workspace-edit', '');
    const node = {
      id: selector.startsWith('#') ? selector.slice(1) : '', value: '', textContent: '', innerHTML: '', hidden: false, disabled: false, checked: false,
      dataset: {}, handlers,
      hasAttribute: (name) => attrs.has(name), setAttribute: (name, value) => attrs.set(name, value), removeAttribute: (name) => attrs.delete(name),
      matches: (selector) => /^\[[^\]]+\]$/.test(selector) && attrs.has(selector.slice(1, -1)),
      classList: { remove: (...names) => names.forEach((name) => classes.delete(name)), toggle(name, force = !classes.has(name)) { if (force) classes.add(name); else classes.delete(name); return force; } },
      addEventListener: (name, handler) => handlers.set(name, handler), focus() { document.activeElement = node; },
    };
    for (const [name, value] of attrs) if (name.startsWith('data-')) node.dataset[name.slice(5).replace(/-([a-z])/g, (_, char) => char.toUpperCase())] = value;
    elements.set(selector, node);
    return node;
  }
  const root = {
    innerHTML: '', querySelector: element,
    querySelectorAll: (selector) => [...elements.values()].filter((node) => node.matches(selector)),
    contains: (node) => [...elements.values()].includes(node),
    addEventListener: (name, handler) => rootHandlers.set(name, handler),
  };
  const hooks = {
    getState: () => state, isReadOnly: () => readOnly,
    save: () => { saves.push(structuredClone(state)); return true; },
    showPlanner() {}, focusTask: (task) => focused.push(task), addTask() {},
    completeTask: (task) => completed.push(task), reopenTask: (task) => reopened.push(task),
  };
  const context = vm.createContext({
    document, crypto: { randomUUID: () => `new-${++sequence}` },
    confirm: (message) => { confirmations.push(message); return confirmDelete; },
    setTimeout: (callback) => { const id = ++sequence; timers.set(id, callback); return id; },
    clearTimeout: (id) => timers.delete(id),
  });
  vm.runInContext(source, context, { filename: 'workspace.js' });
  const api = context.LockedInWorkspace.create(root, hooks);
  const click = (node) => rootHandlers.get('click')({ target: { closest: (selector) => selector === 'button' ? node : null } });
  return {
    api, element, saves, focused, confirmations, timers, completed, reopened,
    state: () => state, replace: (replacement) => { state = replacement; },
    button: (attrs) => element(`#button-${++sequence}`, attrs), click,
    select(id) { click(this.button({ 'data-page-id': id })); },
    input(selector, value) { const node = element(selector); node.value = value; node.focus(); node.handlers.get('input')({ target: node }); },
    change(node) { rootHandlers.get('change')({ target: node }); },
    submit(selector) { element(selector).handlers.get('submit')({ preventDefault() {} }); },
  };
}

test('flushing pending notes saves the edited record while rendering preserves the focused input', () => {
  const h = workspace(); h.select('page-1');
  h.input('#workspace-notes', 'Fresh notes\nKeep this next step.');
  assert.equal(h.state().pages[0].notes, 'Original notes');
  assert.equal(h.saves.length, 0);
  assert.equal(h.timers.size, 1);
  h.api.render();
  assert.equal(h.element('#workspace-notes').value, 'Fresh notes\nKeep this next step.');
  assert.equal(h.api.flush(), true);
  assert.equal(h.timers.size, 0);
  assert.equal(h.state().pages[0].notes, 'Fresh notes\nKeep this next step.');
  assert.equal(h.saves.length, 1);
  assert.equal(h.saves[0].pages[0].notes, h.state().pages[0].notes);
  assert.equal(new Date(h.state().pages[0].updatedAt).toISOString(), h.state().pages[0].updatedAt);
});

test('reset cancels a pending timeout and its stale callback cannot change replacement state', () => {
  const h = workspace(); h.select('page-1');
  const oldPage = h.state().pages[0];
  h.input('#workspace-notes', 'Unsaved old notes');
  const staleTimeout = [...h.timers.values()][0];
  const replacement = fixture(); replacement.pages[0].notes = 'Imported replacement';
  h.replace(replacement); h.api.reset();
  assert.equal(h.timers.size, 0);
  staleTimeout();
  assert.equal(h.state(), replacement);
  assert.equal(replacement.pages[0].notes, 'Imported replacement');
  assert.equal(oldPage.notes, 'Original notes');
  assert.equal(h.saves.length, 0);
  assert.equal(h.element('#workspace-notes').value, '');
});

test('replacing a page object with the same ID rejects its stale pending edit', () => {
  const h = workspace(); h.select('page-1');
  h.input('#workspace-notes', 'Old pending edit');
  const replacement = fixture(); replacement.pages[0].notes = 'New record';
  h.replace(replacement);
  assert.equal(h.api.flush(), false);
  assert.equal(replacement.pages[0].notes, 'New record');
  assert.equal(h.saves.length, 0);
  assert.equal(h.timers.size, 0);
});

test('deleting a page moves all its linked tasks to Inbox without deleting the shared tasks', () => {
  const h = workspace(), originalTasks = [...h.state().tasks];
  h.select('page-1'); h.click(h.element('#workspace-delete-page'));
  assert.equal(h.confirmations.length, 1);
  assert.match(h.confirmations[0], /No tasks will be deleted/);
  assert.deepEqual(h.state().pages.map((page) => page.id), ['page-2']);
  assert.equal(h.state().tasks.length, 3);
  originalTasks.forEach((task, index) => assert.equal(h.state().tasks[index], task));
  assert.deepEqual(h.state().tasks.map((task) => task.pageId), [null, null, null]);
  assert.equal(h.saves.length, 1);
  assert.equal(h.element('#workspace-inbox-copy').hidden, false);
});

test('cancelled page deletion keeps the page, notes and task links', () => {
  const h = workspace({ confirmDelete: false }), before = structuredClone(h.state());
  h.select('page-1'); h.click(h.element('#workspace-delete-page'));
  assert.equal(h.confirmations.length, 1);
  assert.deepEqual(h.state(), before);
  assert.equal(h.saves.length, 0);
});

test('recovery read-only mode prevents edits, creation, deletion, completion and focus', () => {
  const h = workspace({ readOnly: true }), before = structuredClone(h.state());
  h.select('page-1');
  assert.equal(h.element('#workspace-notes').disabled, true);
  h.input('#workspace-notes', 'Do not store this');
  h.element('#workspace-new-title').value = 'Blocked page'; h.submit('#workspace-new-page');
  h.element('#workspace-task-title').value = 'Blocked task'; h.submit('#workspace-add-task');
  h.click(h.element('#workspace-delete-page'));
  const completed = h.button({ 'data-complete-task': 'task-1' }); completed.checked = true; h.change(completed);
  const moved = h.button({ 'data-move-task': 'task-1' }); moved.value = 'page-2'; h.change(moved);
  h.click(h.button({ 'data-focus-task': 'task-1' }));
  h.api.flush();
  assert.deepEqual(h.state(), before);
  assert.equal(h.saves.length, 0);
  assert.equal(h.confirmations.length, 0);
  assert.equal(h.focused.length, 0);
  assert.equal(h.timers.size, 0);
});

test('focus flushes notes and passes the original shared task to the focus hook', () => {
  const h = workspace(), originalTask = h.state().tasks[0];
  h.select('page-1'); h.input('#workspace-notes', 'Ready to focus');
  h.click(h.button({ 'data-focus-task': 'task-1' }));
  assert.equal(h.saves.length, 1);
  assert.equal(h.saves[0].pages[0].notes, 'Ready to focus');
  assert.equal(h.focused.length, 1);
  assert.equal(h.focused[0], originalTask);
  h.click(h.button({ 'data-focus-task': 'task-2' }));
  assert.equal(h.focused.length, 1);
});

test('Workspace completion delegates the shared task to the receipt flow before changing completion', () => {
  const h = workspace(), task = h.state().tasks[0]; h.select('page-1');
  const control = h.button({ 'data-complete-task': 'task-1' }); control.checked = true; h.change(control);
  assert.equal(h.completed.length, 1); assert.equal(h.completed[0], task);
  assert.equal(task.done, false);
  const doneTask = h.state().tasks[1];
  h.change(h.button({ 'data-complete-task': 'task-2' }));
  assert.equal(h.reopened.length, 1); assert.equal(h.reopened[0], doneTask);
  assert.equal(h.saves.length, 0);
});
