// A plain-text workspace over the planner's existing records.
(() => {
  'use strict';
  const escape = (value) => String(value ?? '').replace(/[&<>"']/g, (char) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[char]));
  function create(root, hooks) {
    let selectedId = null, displayedId, pending = null, saveTimer = null;
    let saveStatus = 'Saved on this device.';
    const query = (selector) => root.querySelector(selector);
    const pages = () => Array.isArray(hooks.getState().pages) ? hooks.getState().pages : [];
    const tasks = () => Array.isArray(hooks.getState().tasks) ? hooks.getState().tasks : [];
    const currentPage = () => pages().find((page) => page.id === selectedId) || null;
    const pageTasks = () => tasks().filter((task) => (task.pageId || null) === selectedId);
    const readOnly = () => Boolean(hooks.isReadOnly());
    const fields = { title: '#workspace-page-title', notes: '#workspace-notes', resumeNote: '#workspace-resume' };
    root.innerHTML = `
      <header class="workspace-header"><div><p class="eyebrow">A PLACE TO PICK THINGS BACK UP</p><h1 id="workspace-title">Your workspace<span>.</span></h1><p>Keep your notes, tasks, and one clear next step together.</p></div><button class="secondary-button" type="button" data-workspace-planner>All tasks ↗</button></header>
      <div class="workspace-layout">
        <aside class="workspace-sidebar" aria-label="Workspace pages">
          <button type="button" class="workspace-page-link workspace-inbox" data-page-id=""><span>Inbox</span><span id="workspace-inbox-count"></span></button>
          <button type="button" class="workspace-pages-toggle" id="workspace-toggle-pages" aria-expanded="false" aria-controls="workspace-sidebar-content">Project pages</button>
          <div class="workspace-sidebar-content" id="workspace-sidebar-content">
          <div class="workspace-sidebar-heading"><h2>Project pages</h2></div>
          <label class="sr-only" for="workspace-search">Search project pages</label><input id="workspace-search" class="workspace-search" type="search" placeholder="Find a page" maxlength="160" />
          <nav id="workspace-page-list" aria-label="Project pages"></nav>
          <form id="workspace-new-page" class="workspace-new-page"><label for="workspace-new-title">A new place for your thoughts</label><input id="workspace-new-title" maxlength="160" placeholder="e.g. Design project" required data-workspace-edit /><button class="secondary-button" type="submit" data-workspace-edit>＋ New page</button></form>
          <p class="workspace-sidebar-note">Start in Inbox. Make a page when a project needs more room.</p>
          </div>
        </aside>
        <div class="workspace-main">
          <div class="workspace-context"><span id="workspace-context-label">Inbox</span><button class="workspace-delete" type="button" id="workspace-delete-page" data-workspace-edit hidden>Delete page</button></div>
          <p class="workspace-save-status" id="workspace-save-status" role="status" aria-live="polite"></p>
          <div id="workspace-inbox-copy" class="workspace-inbox-copy"><h2>Catch it here.</h2><p>Tasks without a page live in Inbox. Move them into a project whenever it helps.</p></div>
          <div id="workspace-editor" class="workspace-editor" hidden>
            <label class="sr-only" for="workspace-page-title">Page title</label><input id="workspace-page-title" class="workspace-title-input" maxlength="160" placeholder="Untitled page" data-workspace-edit />
          </div>
          <section class="workspace-next" id="workspace-next" aria-labelledby="workspace-next-title"></section>
          <div id="workspace-details" class="workspace-editor" hidden>
            <label for="workspace-notes">Notes</label><textarea id="workspace-notes" rows="8" maxlength="20000" placeholder="Ideas, context, rough thoughts. Keep what helps you return." data-workspace-edit></textarea>
            <div class="workspace-resume"><label for="workspace-resume">When I come back</label><p>Leave yourself one sentence about where to pick up.</p><textarea id="workspace-resume" rows="2" maxlength="500" placeholder="e.g. Open the draft and finish the first example." data-workspace-edit></textarea></div>
          </div>

          <section class="workspace-task-section" aria-labelledby="workspace-tasks-title"><div class="workspace-task-heading"><h2 id="workspace-tasks-title">Inbox tasks</h2><span id="workspace-task-count"></span></div><div id="workspace-tasks"></div></section>
          <form id="workspace-add-task" class="workspace-task-form"><h2>One more thing on your mind?</h2><label for="workspace-task-title">Task</label><input id="workspace-task-title" maxlength="160" placeholder="What do you need to do?" required data-workspace-edit /><label for="workspace-task-step">First small step <span>(optional)</span></label><textarea id="workspace-task-step" rows="2" maxlength="500" placeholder="Make the starting point easy to see." data-workspace-edit></textarea><button class="primary-button" type="submit" data-workspace-edit>Add task ＋</button></form>
        </div>
      </div>`;

    function status(message) {
      saveStatus = message;
      query('#workspace-save-status').textContent = readOnly() ? 'Saved data needs recovery. Editing is paused; open Settings to recover it.' : saveStatus;
    }
    function save() {
      let saved = false;
      try { saved = hooks.save(); } catch { /* Keep the edits available in memory. */ }
      status(saved ? 'Saved on this device.' : 'Changes are only in memory. Export your data before leaving.');
      return saved;
    }
    function cancelPending() { clearTimeout(saveTimer); saveTimer = null; pending = null; }
    function flush() {
      clearTimeout(saveTimer); saveTimer = null;
      if (!pending) return true;
      const edit = pending; pending = null;
      // An imported or reset page is a different record, even if its ID matches.
      const page = pages().find((item) => item.id === edit.id);
      if (readOnly() || page !== edit.page) return false;
      Object.assign(page, edit.fields);
      page.title = page.title.trim() || 'Untitled page';
      page.updatedAt = new Date().toISOString();
      const saved = save(); render(); return saved;
    }
    function queueEdit(field, value) {
      const page = currentPage();
      if (readOnly() || !page) return;
      if (!pending || pending.page !== page) { flush(); pending = { id: page.id, page, fields: {} }; }
      pending.fields[field] = value.slice(0, field === 'notes' ? 20000 : field === 'title' ? 160 : 500);
      status('Saving…');
      clearTimeout(saveTimer); saveTimer = setTimeout(flush, 350);
    }
    function mutate(change) {
      if (readOnly()) return;
      flush(); change(); save(); render();
    }
    function renderPages() {
      const search = query('#workspace-search').value.trim().toLocaleLowerCase();
      const filtered = pages().filter((page) => page.title.toLocaleLowerCase().includes(search));
      query('#workspace-page-list').innerHTML = filtered.map((page) => {
        const count = tasks().filter((task) => task.pageId === page.id && !task.done).length;
        return `<button type="button" class="workspace-page-link${page.id === selectedId ? ' is-selected' : ''}" data-page-id="${escape(page.id)}"${page.id === selectedId ? ' aria-current="page"' : ''}><span>${escape(page.title)}</span><span>${count}</span></button>`;
      }).join('') || `<p class="workspace-empty-pages">${search ? 'No matching pages.' : 'No pages yet. Your Inbox is ready.'}</p>`;
      const inbox = query('.workspace-inbox');
      inbox.classList.toggle('is-selected', selectedId === null);
      if (selectedId === null) inbox.setAttribute('aria-current', 'page'); else inbox.removeAttribute('aria-current');
      query('#workspace-inbox-count').textContent = tasks().filter((task) => !task.pageId && !task.done).length;
    }
    function renderEditor() {
      const page = currentPage(), changedPage = displayedId !== selectedId;
      query('#workspace-editor').hidden = !page;
      query('#workspace-details').hidden = !page;
      query('#workspace-inbox-copy').hidden = Boolean(page);
      query('#workspace-delete-page').hidden = !page;
      query('#workspace-context-label').textContent = page ? 'Project page' : 'Inbox';
      for (const [field, selector] of Object.entries(fields)) {
        const input = query(selector);
        const value = pending?.page === page && Object.hasOwn(pending.fields, field) ? pending.fields[field] : page?.[field] || '';
        if (changedPage || document.activeElement !== input) { if (input.value !== value) input.value = value; }
      }
      displayedId = selectedId;
    }
    function renderNext() {
      const task = pageTasks().find((item) => !item.done), page = currentPage();
      const firstStep = task?.steps?.find((step) => !step.done)?.text;
      query('#workspace-next').innerHTML = `<div><p class="eyebrow">ONE VISIBLE NEXT ACTION</p><h2 id="workspace-next-title">${escape(task ? firstStep || task.title : 'A little room to begin.')}</h2><p>${task ? `${firstStep ? `From “${escape(task.title)}”. ` : ''}The first unfinished task ${page ? 'on this page' : 'in Inbox'}. Pick another below whenever you want.` : 'Add a task below, or leave this space open until you need it.'}</p>${page?.resumeNote ? `<p class="workspace-return-note"><span>When I come back</span>${escape(page.resumeNote)}</p>` : ''}</div>${task ? `<button class="primary-button" type="button" data-focus-task="${escape(task.id)}" data-workspace-edit>Focus on this ↗</button>` : ''}`;
    }
    function renderTasks() {
      const linked = pageTasks(), open = linked.filter((task) => !task.done).length;
      query('#workspace-tasks-title').textContent = selectedId ? 'Linked tasks' : 'Inbox tasks';
      query('#workspace-task-count').textContent = `${open} open · ${linked.length - open} done`;
      query('#workspace-tasks').innerHTML = linked.map((task) => {
        const step = task.steps?.find((item) => !item.done)?.text;
        const options = `<option value=""${!task.pageId ? ' selected' : ''}>Inbox</option>` + pages().map((page) => `<option value="${escape(page.id)}"${page.id === task.pageId ? ' selected' : ''}>${escape(page.title)}</option>`).join('');
        return `<article class="workspace-task${task.done ? ' is-done' : ''}"><input type="checkbox" data-complete-task="${escape(task.id)}" aria-label="${task.done ? 'Reopen' : 'Complete'} ${escape(task.title)}"${task.done ? ' checked' : ''} data-workspace-edit /><div class="workspace-task-copy"><h3>${escape(task.title)}</h3><p>${task.done ? 'Complete. Reopen whenever you need.' : step ? `Next: ${escape(step)}` : 'Choose a small first move when you start.'}</p>${hooks.renderCompletionReceipts ? hooks.renderCompletionReceipts(task) : task.done ? '<p class="completion-label">Self-reported complete.</p>' : ''}<label class="workspace-move">Page<select data-move-task="${escape(task.id)}" data-workspace-edit>${options}</select></label></div><button class="secondary-button" type="button" data-focus-task="${escape(task.id)}"${task.done ? ' disabled' : ''} data-workspace-edit>Focus ↗</button></article>`;
      }).join('') || '<p class="workspace-empty-tasks">Nothing to keep track of here yet. One task is enough to start.</p>';
    }
    function render() {
      if (selectedId && !currentPage()) { cancelPending(); selectedId = null; }
      renderPages(); renderEditor(); renderNext(); renderTasks();
      root.querySelectorAll('[data-workspace-edit]').forEach((control) => { control.disabled = readOnly() || Boolean(control.matches('[data-focus-task]') && tasks().find((task) => task.id === control.dataset.focusTask)?.done); });
      status(saveStatus);
    }
    function selectPage(id) {
      flush(); selectedId = pages().some((page) => page.id === id) ? id : null;
      query('#workspace-sidebar-content').classList.remove('is-open'); query('#workspace-toggle-pages').setAttribute('aria-expanded', 'false');
      render();
    }
    root.addEventListener('click', (event) => {
      const button = event.target.closest('button'); if (!button || !root.contains(button)) return;
      if (button.id === 'workspace-toggle-pages') {
        const expanded = query('#workspace-sidebar-content').classList.toggle('is-open');
        button.setAttribute('aria-expanded', String(expanded));
      }
      if (button.hasAttribute('data-page-id')) selectPage(button.dataset.pageId);
      if (button.hasAttribute('data-workspace-planner')) { flush(); hooks.showPlanner(); }
      if (button.hasAttribute('data-focus-task') && !readOnly()) {
        flush(); const task = tasks().find((item) => item.id === button.dataset.focusTask); if (task && !task.done) hooks.focusTask(task);
      }
      if (button.id === 'workspace-delete-page' && !readOnly()) {
        flush(); const page = currentPage(); if (!page) return;
        if (!confirm(`Delete “${page.title}” and its notes? Linked tasks will move to Inbox. No tasks will be deleted. Export first if you want to keep the notes.`)) return;
        mutate(() => { hooks.getState().pages = pages().filter((item) => item.id !== page.id); tasks().forEach((task) => { if (task.pageId === page.id) task.pageId = null; }); selectedId = null; });
      }
    });
    root.addEventListener('change', (event) => {
      if (readOnly()) return;
      const control = event.target;
      if (control.hasAttribute('data-complete-task')) {
        flush(); const task = tasks().find((item) => item.id === control.dataset.completeTask);
        if (task) { if (task.done) hooks.reopenTask?.(task); else hooks.completeTask?.(task); }
        render();
      }
      if (control.hasAttribute('data-move-task')) {
        const destination = control.value || null;
        if (destination && !pages().some((page) => page.id === destination)) return;
        mutate(() => { const task = tasks().find((item) => item.id === control.dataset.moveTask); if (task) task.pageId = destination; });
      }
    });
    query('#workspace-search').addEventListener('input', renderPages);
    for (const [field, selector] of Object.entries(fields)) query(selector).addEventListener('input', (event) => queueEdit(field, event.target.value));
    query('#workspace-new-page').addEventListener('submit', (event) => {
      event.preventDefault(); if (readOnly()) return;
      const title = query('#workspace-new-title').value.trim().slice(0, 160); if (!title) return;
      mutate(() => { const now = new Date().toISOString(), id = crypto.randomUUID(); hooks.getState().pages ||= []; hooks.getState().pages.push({ id, title, notes: '', resumeNote: '', createdAt: now, updatedAt: now }); selectedId = id; });
      query('#workspace-sidebar-content').classList.remove('is-open'); query('#workspace-toggle-pages').setAttribute('aria-expanded', 'false');
      query('#workspace-new-title').value = ''; query('#workspace-search').value = ''; renderPages(); query('#workspace-notes').focus();
    });
    query('#workspace-add-task').addEventListener('submit', (event) => {
      event.preventDefault(); if (readOnly()) return;
      const title = query('#workspace-task-title').value.trim().slice(0, 160); if (!title) return;
      flush();
      const task = hooks.addTask({ title, pageId: selectedId, firstStep: query('#workspace-task-step').value.trim().slice(0, 500) });
      if (!task) return;
      query('#workspace-task-title').value = ''; query('#workspace-task-step').value = '';
      status('Task added to your plan.'); render(); query('#workspace-task-title').focus();
    });
    function reset() {
      cancelPending(); selectedId = null; displayedId = undefined; saveStatus = 'Saved on this device.';
      for (const selector of ['#workspace-search', '#workspace-new-title', '#workspace-task-title', '#workspace-task-step', ...Object.values(fields)]) query(selector).value = '';
      render();
    }
    render();
    return Object.freeze({ render, reset, flush });
  }
  globalThis.LockedInWorkspace = Object.freeze({ create });
})();
