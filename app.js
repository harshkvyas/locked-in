const STORE_KEY = 'locked-in.v1';
const DURATIONS = [5, 10, 15, 25];
const { MAX_ENCRYPTED_BACKUP_BYTES, parseEncryptedBackup, encryptBackup, decryptBackup } = globalThis.LockedInBackupCrypto;
const { DEFAULT_STATE, MAX_BACKUP_BYTES, validateState, parseBackup, exportBackup, safeEvidenceURL, renderCompletionReceipts } = globalThis.LockedInData;
let loadBlocked = false;
let recoveryData = null;
let storageMessage = '';
let dataRevision = 0;
let data = loadData();
let selectedSize = 'small';
let selectedEnergy = 'steady';
let activeSession = null;
let timerId = null;
let toastId = null;
let remaining = 0;
let workspace = null;
let sessionPhase = 'idle';
let sessionDeadline = null;
let pausedRemainingMs = 0;
let completionTarget = null;
let backupMode = null, pendingEncryptedImport = null, backupEpoch = 0;
let pendingReport = null;
let reportRestriction = null;

const $ = (selector) => document.querySelector(selector);
const $$ = (selector) => [...document.querySelectorAll(selector)];
const todayKey = () => new Date().toLocaleDateString('en-CA');
const contextKey = (size = selectedSize, energy = selectedEnergy) => `${size}:${energy}`;

function loadData() {
  try {
    recoveryData = localStorage.getItem(STORE_KEY);
    if (recoveryData === null) return structuredClone(DEFAULT_STATE);
    const saved = validateState(JSON.parse(recoveryData));
    recoveryData = null;
    return saved;
  } catch {
    loadBlocked = true;
    storageMessage = 'Saved data could not be opened. It has not been overwritten. Export the original file, import a valid browser backup, or explicitly delete local data in Settings.';
    return structuredClone(DEFAULT_STATE);
  }
}
function renderStorageStatus() {
  $('#storage-notice').classList.toggle('hidden', !storageMessage);
  $('#storage-message').textContent = storageMessage;
  $('#export-original').classList.toggle('hidden', recoveryData === null);
  $$('#task-form input, #task-form textarea, #task-form select, #task-form button, #start-button, #personalize-button').forEach((control) => {
    if (loadBlocked) control.disabled = true;
  });
}
function applyLayout() {
  $('#teen-layout').checked = data.teenLayout;
  document.body?.classList.toggle('teen-layout', data.teenLayout);
  $('#profile-panel').hidden = data.teenLayout;
  $('#teen-guidance').hidden = !data.teenLayout;
  $('#workspace-nav-label').textContent = data.teenLayout ? 'Today' : 'Workspace';
  $('#focus-guidance').textContent = data.teenLayout ? 'Pick one small task. Choose a short block. Pause whenever you need.' : 'One small action, a focus block you control, and a place to start again.';
}
$('#teen-layout').addEventListener('change', () => {
  if (loadBlocked) return;
  data.teenLayout = $('#teen-layout').checked;
  if (data.teenLayout) $('#personalize-dialog').close();
  saveData();
});
function renderPageChoices() {
  const select = $('#new-task-page');
  const selected = select.value;
  select.innerHTML = '<option value="">Inbox · decide later</option>' + data.pages.map((page) => `<option value="${escapeHtml(page.id)}">${escapeHtml(page.title)}</option>`).join('');
  select.value = data.pages.some((page) => page.id === selected) ? selected : '';
}
function renderData() { applyLayout(); renderStats(); renderLearning(); renderPersonalProfile(); renderTasks(); renderPageChoices(); workspace?.render(); renderStorageStatus(); }
function saveData() {
  data.personalOptions = personalOptions;
  let saved = false;
  if (!loadBlocked) {
    try { localStorage.setItem(STORE_KEY, JSON.stringify(data)); saved = true; storageMessage = ''; }
    catch { storageMessage = 'Your latest changes are only in memory because device storage is unavailable or full. Export your data before closing this page.'; }
  }
  applyLayout(); renderStats(); renderLearning(); renderPersonalProfile(); renderPageChoices(); workspace?.render(); renderStorageStatus();
  return saved;
}
function escapeHtml(value) { return String(value).replace(/[&<>"']/g, (c) => ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c])); }

const PROFILE_STEPS = [
  { key: 'welcome', type: 'intro', title: 'Your data is yours', help: 'We do not collect or upload your setup answers. They stay in this browser on this device. Nothing is uploaded. Every setup question is optional.' },
  { key: 'goals', title: 'What are you moving toward?', help: 'Choose any that matter. This is your direction, not a productivity score.', options: [['school','Learning or school'],['work','Work or career'],['health','Health and energy'],['home','Home and daily basics'],['people','Relationships or community'],['creative','Creative work'],['independence','More independence']] },
  { key: 'friction', title: 'Where does it get stuck?', help: 'Pick what feels familiar. You can change this any time.', options: [['starting','Getting started'],['priorities','Choosing what matters first'],['time','Estimating or noticing time'],['switching','Switching between things'],['overwhelm','Too many steps at once'],['perfectionism','Getting it “right”'],['sensory','Noise or sensory load'],['energy','Energy changes']] },
  { key: 'identity', title: 'How do you describe your brain?', help: 'Self-description only. We do not diagnose or guess a neurotype.', options: [['adhd','ADHD'],['autistic','Autistic'],['gifted_2e','Gifted / 2e'],['dyslexic','Dyslexic'],['other','Another neurodivergence'],['neurotypical','Neurotypical / no known neurodivergence'],['exploring','Exploring / not sure'],['no_label','I prefer no label']] },
  { key: 'diagnosisStatus', title: 'Diagnosis status', help: 'For the condition(s) you selected, choose what fits. This records your words; it does not verify or assess a diagnosis.', single: true, options: [['diagnosed','I have a formal diagnosis'],['undiagnosed','Undiagnosed / exploring'],['prefer_not_to_say','I prefer not to say']] },
  { key: 'medication', title: 'If you use medication, what do you notice?', help: 'Optional self-report, not a medical assessment. No names or doses. This app never advises medication changes.', single: true, options: [['skip','Skip this · not shared'],['none','I do not currently use medication'],['helps','It usually helps my focus'],['side_effects','It can affect how I feel'],['changes','The effect varies by day or time'],['unsure','I am not sure']] },
  { key: 'dailyPatterns', title: 'Quick check: what usually shifts your focus?', help: 'Optional personal observations, not a health test. Pick one answer in any group; skip what you do not want to answer.', grouped: true, options: [['caffeine_helps','Caffeine · often helps'],['caffeine_unsteady','Caffeine · can make me jittery or scattered'],['caffeine_no_effect','Caffeine · no clear effect'],['caffeine_skip','Caffeine · I do not use it / unsure'],['meal_light_helps','Lighter meals · often feel better'],['meal_heavy_sleepy','Heavier meals · can make me sleepy'],['meal_heavy_steady','Heavier meals · often feel steady'],['meal_no_effect','Meal size · no clear effect'],['meal_unsure','Meal size · unsure'],['movement_clearer','Working out / movement · often clears my head'],['movement_tired','Working out / movement · can leave me tired'],['movement_restless','Working out / movement · can make me restless'],['movement_no_effect','Movement · no clear effect'],['movement_unsure','Movement · unsure']] },
  { key: 'support', title: 'What kind of help feels good?', help: 'Choose the style you want this app to try.', options: [['tiny','Tiny first steps'],['direct','Clear, direct prompts'],['choices','A few options to pick from'],['sprints','Short focus sprints'],['challenge','Interesting or challenging tasks'],['encouragement','Gentle encouragement'],['body_double','Body-doubling ideas']] },
];
const emptyProfile = () => ({ goals: [], friction: [], identity: [], diagnosisStatus: 'prefer_not_to_say', medication: 'skip', dailyPatterns: [], support: [] });
const PROFILE_LABELS = Object.fromEntries(PROFILE_STEPS.flatMap((step) => (step.options || []).map(([value, label]) => [value, label])));
const displayProfileChoices = (values) => (values || []).map((value) => PROFILE_LABELS[value]).filter(Boolean).join(', ') || 'none selected';
let profileDraft = null;
let profileStepIndex = 0;
let personalOptions = Array.isArray(data.personalOptions) ? data.personalOptions : [];
function saveProfile(dismissed = false) {
  if (loadBlocked) return;
  dataRevision += 1;
  personalOptions = []; data.chosenOption = null;
  data.profile = dismissed ? null : { ...profileDraft, completedAt: new Date().toISOString() };
  data.profileDismissed = true;
  saveData(); renderPersonalProfile(); $('#personalize-dialog').close();
  showToast(dismissed ? 'Setup skipped. You can personalize it later.' : 'Saved on this device. You can change it any time.');
}
function renderProfileStep() {
  const step = PROFILE_STEPS[profileStepIndex];
  if (step.type === 'intro') {
    $('#profile-wizard-content').innerHTML = `<p class="eyebrow">YOUR SETUP · FIRST</p><div class="privacy-first"><span aria-hidden="true">🔒</span><h2 id="profile-dialog-title">${escapeHtml(step.title)}</h2><p>${escapeHtml(step.help)}</p><p><b>No account needed. No answers are collected by us.</b></p></div><div class="wizard-actions"><button class="text-button" id="profile-skip">Skip setup</button><button class="primary-button" id="profile-next">Start setup</button></div>`;
    $('#profile-skip').addEventListener('click', () => saveProfile(true));
    $('#profile-next').addEventListener('click', () => { profileStepIndex += 1; renderProfileStep(); });
    return;
  }
  const selected = step.single ? [profileDraft[step.key]] : profileDraft[step.key];
  const choiceButton = ([value, label]) => `<button type="button" class="profile-choice ${selected.includes(value) ? 'selected' : ''}" data-profile-key="${step.key}" data-profile-value="${value}" aria-pressed="${selected.includes(value)}">${escapeHtml(label)}</button>`;
  const optionsMarkup = step.grouped
    ? [...new Set(step.options.map(([value]) => value.split('_')[0]))].map((group) => `<fieldset class="profile-factor"><legend>${group === 'meal' ? 'Meal size' : group === 'movement' ? 'Movement / workout' : 'Caffeine'}</legend><div class="profile-choice-grid">${step.options.filter(([value]) => value.startsWith(`${group}_`)).map(choiceButton).join('')}</div></fieldset>`).join('')
    : `<div class="profile-choice-grid">${step.options.map(choiceButton).join('')}</div>`;
  $('#profile-wizard-content').innerHTML = `<p class="eyebrow">YOUR SETUP · ${profileStepIndex + 1} OF ${PROFILE_STEPS.length}</p><h2 id="profile-dialog-title">${escapeHtml(step.title)}</h2><p class="wizard-help">${escapeHtml(step.help)}</p>${optionsMarkup}<div class="wizard-actions"><button class="text-button" id="profile-back" ${profileStepIndex === 0 ? 'disabled' : ''}>Back</button><button class="text-button" id="profile-skip">Skip setup</button><button class="primary-button" id="profile-next">${profileStepIndex === PROFILE_STEPS.length - 1 ? 'Save my choices' : 'Next'}</button></div>`;
  $('#profile-wizard-content').querySelectorAll('[data-profile-key]').forEach((button) => button.addEventListener('click', () => {
    const key = button.dataset.profileKey; const value = button.dataset.profileValue; const currentStep = PROFILE_STEPS[profileStepIndex];
    if (currentStep.single) profileDraft[key] = value;
    else if (currentStep.grouped) {
      const group = value.split('_')[0];
      const withoutGroup = profileDraft[key].filter((item) => item.split('_')[0] !== group);
      profileDraft[key] = profileDraft[key].includes(value) ? withoutGroup : [...withoutGroup, value];
    } else profileDraft[key] = profileDraft[key].includes(value) ? profileDraft[key].filter((item) => item !== value) : [...profileDraft[key], value];
    renderProfileStep();
  }));
  $('#profile-back').addEventListener('click', () => { if (profileStepIndex > 0) { profileStepIndex -= 1; renderProfileStep(); } });
  $('#profile-skip').addEventListener('click', () => saveProfile(true));
  $('#profile-next').addEventListener('click', () => { if (profileStepIndex < PROFILE_STEPS.length - 1) { profileStepIndex += 1; renderProfileStep(); } else saveProfile(); });
}
function openPersonalize() {
  if (data.teenLayout) { showToast('Setup is hidden in Teen layout. You can change the layout in Settings.'); return; }
  profileDraft = data.profile ? { ...emptyProfile(), ...data.profile, goals: [...(data.profile.goals || [])], friction: [...(data.profile.friction || [])], identity: [...(data.profile.identity || [])], dailyPatterns: [...(data.profile.dailyPatterns || [])], support: [...(data.profile.support || [])] } : emptyProfile();
  profileStepIndex = 0; renderProfileStep(); $('#personalize-dialog').showModal();
}
function renderPersonalProfile() {
  const profile = data.profile;
  $('#personal-profile-summary').textContent = !profile || !profile.completedAt ? 'Not set up. Your answers stay on this device.' : `Goals: ${displayProfileChoices(profile.goals)} · Challenges: ${displayProfileChoices(profile.friction)} · Self-description: ${displayProfileChoices(profile.identity)} · Diagnosis status: ${PROFILE_LABELS[profile.diagnosisStatus] || 'prefer not to say'} · Daily patterns: ${displayProfileChoices(profile.dailyPatterns)} · Support: ${displayProfileChoices(profile.support)} · Medication effect: ${profile.medication === 'skip' ? 'not shared' : PROFILE_LABELS[profile.medication] || 'not shared'}.`;
  $('#personal-options').innerHTML = personalOptions.map((option, index) => `<article class="personal-option ${data.chosenOption === index ? 'chosen' : ''}"><div><h3>${escapeHtml(option.title)}</h3><p>${escapeHtml(option.why)}</p><small>Try: ${escapeHtml(option.firstStep)}</small></div><button class="text-button" data-choose-option="${index}">${data.chosenOption === index ? 'Chosen ✓' : 'Turn into a task'}</button></article>`).join('');
}

// A small transparent preference learner. It updates a user's chosen length by context.
// Good fit rewards the used duration. Too short promotes longer durations; too long promotes shorter.
// A tiny recent-data decay lets the model respond when preferences change over time.
function suggestDuration(context = contextKey()) {
  const entries = (data.ratings[context] || []).slice(-12);
  if (!entries.length) return Number(data.preference) || 10;
  let weightedTarget = 0; let totalWeight = 0;
  entries.forEach((entry, index) => {
    const currentIndex = DURATIONS.indexOf(entry.duration);
    if (currentIndex < 0) return;
    const shift = entry.rating === 'short' ? 1 : (entry.rating === 'long' ? -1 : 0);
    const target = DURATIONS[Math.max(0, Math.min(DURATIONS.length - 1, currentIndex + shift))];
    const weight = 0.82 ** (entries.length - index - 1);
    weightedTarget += target * weight; totalWeight += weight;
  });
  const target = totalWeight ? weightedTarget / totalWeight : Number(data.preference) || 10;
  return DURATIONS.reduce((nearest, duration) => Math.abs(duration - target) < Math.abs(nearest - target) ? duration : nearest, DURATIONS[0]);
}
function recommendationReason(context = contextKey()) {
  const count = (data.ratings[context] || []).length;
  if (!count) return 'A short, low-pressure first session.';
  if (count === 1) return 'A first guess, based on your feedback.';
  return `Based on ${count} check-in${count === 1 ? '' : 's'} for this kind of moment.`;
}
function updateRecommendation() {
  const suggestion = suggestDuration();
  $('#duration-select').value = String(suggestion);
  $('#recommendation-text').textContent = `Try ${suggestion} minutes.`;
  $('#recommendation-reason').textContent = recommendationReason();
}
function renderStats() {
  const today = data.sessions.filter((session) => session.date === todayKey()).length;
  $('#sessions-today').textContent = today;
  $('#sessions-total').textContent = data.sessions.length ? `${data.sessions.length} start${data.sessions.length === 1 ? '' : 's'} logged here. No streaks to lose.` : 'Every start counts. No streaks to lose.';
  $('#today-date').textContent = new Intl.DateTimeFormat(undefined, { month: 'short', day: 'numeric' }).format(new Date()).toUpperCase();
}
function renderTasks() {
  const list = $('#task-list'); const active = data.tasks.filter((task) => !task.done); const done = data.tasks.filter((task) => task.done);
  const tasks = [...active.sort((a,b) => (a.time || '99:99').localeCompare(b.time || '99:99')), ...done.sort((a,b) => b.createdAt.localeCompare(a.createdAt))];
  $('#plan-count').textContent = `${active.length} open · ${done.length} done`;
  $('#empty-plan').classList.toggle('hidden', tasks.length > 0);
  list.innerHTML = tasks.map((task) => {
    const steps = Array.isArray(task.steps) ? task.steps : [];
    const progress = steps.length ? steps.filter((step) => step.done).length : 0;
    const page = data.pages.find((item) => item.id === task.pageId);
    return `<article class="task-card ${task.done ? 'task-done' : ''}" data-task-id="${escapeHtml(task.id)}"><button class="task-check" data-action="complete" aria-label="${task.done ? 'Reopen' : 'Complete'} ${escapeHtml(task.title)}">${task.done ? '✓' : ''}</button><div class="task-content"><div class="task-title-row"><h3>${escapeHtml(task.title)}</h3>${task.time ? `<span class="task-time">${escapeHtml(task.time)}</span>` : ''}</div><div class="task-meta"><span>${task.duration} min focus</span><span>${escapeHtml(page?.title || 'Inbox')}</span>${steps.length ? `<span>${progress}/${steps.length} steps</span>` : ''}</div>${renderCompletionReceipts(task)}${steps.length ? `<ul class="task-steps">${steps.map((step,index) => `<li><button data-action="step" data-step-index="${index}" class="step-check ${step.done ? 'checked' : ''}" aria-label="${step.done ? 'Uncheck' : 'Check'} step">${step.done ? '✓' : ''}</button><span class="${step.done ? 'step-done' : ''}">${escapeHtml(step.text)}</span></li>`).join('')}</ul>` : ''}</div><div class="task-actions"><button data-action="start" class="task-start">Start ↗</button><button data-action="delete" class="task-delete" aria-label="Delete ${escapeHtml(task.title)}">×</button></div></article>`;
  }).join('');
}
function checkReminders() {
  if (document.hidden) return;
  const now = new Date(); const today = todayKey(); const nowMinutes = now.getHours() * 60 + now.getMinutes();
  let changed = false;
  for (const task of data.tasks) {
    if (!task.time || task.done || task.date !== today || task.reminderSentDate === today) continue;
    const [hour, minute] = task.time.split(':').map(Number); const elapsed = nowMinutes - (hour * 60 + minute);
    if (elapsed >= 0 && elapsed <= 15) { task.reminderSentDate = today; showToast(`Planned start: ${task.title}`); changed = true; }
    else if (elapsed > 15) { task.reminderSentDate = today; changed = true; }
  }
  if (changed) saveData();
}
function renderLearning() {
  const rated = Object.values(data.ratings).flat();
  $('#feedback-count').textContent = rated.length ? `${rated.length} check-in${rated.length === 1 ? '' : 's'}` : 'No feedback yet';
  $('#pattern-copy').textContent = rated.length ? 'Your latest ratings shape the next suggestion in matching contexts. Change or skip feedback whenever you like.' : 'The first few sessions use a gentle 10-minute default. Tell us what fits and the suggestions will adapt.';
  const chart = $('#pattern-chart');
  chart.innerHTML = DURATIONS.map((duration) => {
    const fit = rated.filter((rating) => rating.rating === 'good' && rating.duration === duration).length;
    const shifted = rated.filter((rating) => (rating.rating === 'short' && duration > rating.duration) || (rating.rating === 'long' && duration < rating.duration)).length;
    const score = fit + shifted * 0.7;
    const width = rated.length ? Math.min(100, Math.round(score / Math.max(1, rated.length) * 180)) : 0;
    return `<div class="chart-row"><span>${duration} min</span><div class="chart-track"><div class="chart-fill" style="width:${width}%"></div></div><span>${Math.round(score * 10) / 10}</span></div>`;
  }).join('');
}
function showToast(message) {
  const toast = $('#toast'); toast.textContent = message; toast.classList.add('show');
  clearTimeout(toastId); toastId = setTimeout(() => toast.classList.remove('show'), 2600);
}
function showView(name) {
  workspace?.flush();
  $$('.view').forEach((view) => view.classList.toggle('active', view.id === `view-${name}`));
  $$('.nav-link').forEach((button) => button.classList.toggle('active', button.dataset.view === name));
  if (name === 'home') updateRecommendation();
  window.scrollTo({ top: 0, behavior: 'smooth' });
}
function setChoiceGroup(elementId, value) {
  $(`#${elementId}`).querySelectorAll('.choice').forEach((button) => button.classList.toggle('selected', button.dataset.value === value));
}
function setSessionView() {
  $$('.view').forEach((view) => view.classList.toggle('active', view.id === 'view-session'));
  $$('.nav-link').forEach((button) => button.classList.remove('active'));
  $('#feedback-panel').classList.add('hidden');
  $('#finish-button').classList.remove('hidden');
  $('#pause-button').classList.remove('hidden');
}
function startSession() {
  if (loadBlocked) return;
  if (activeSession) { showToast('Finish the current session first.'); showView('session'); return; }
  const duration = Number($('#duration-select').value);
  if (!DURATIONS.includes(duration)) return;
  const task = $('#task-input').value.trim();
  activeSession = { id: crypto.randomUUID(), date: todayKey(), startedAt: new Date().toISOString(), task, context: contextKey(), size: selectedSize, energy: selectedEnergy, duration };
  pausedRemainingMs = duration * 60000;
  sessionDeadline = Date.now() + pausedRemainingMs;
  sessionPhase = 'running'; remaining = duration * 60;
  $('#session-task').textContent = task || 'Start with the first tiny move.';
  $('#timer-ring').setAttribute('aria-label', `${duration} minute timer`);
  $('#pause-button').textContent = 'Pause';
  setSessionView(); updateTimer();
  const sessionId = activeSession.id;
  timerId = setInterval(() => tick(sessionId), 1000);
}
function tick(expectedId = activeSession?.id) {
  if (!activeSession || activeSession.id !== expectedId || sessionPhase !== 'running') return;
  pausedRemainingMs = Math.max(0, Math.min(activeSession.duration * 60000, sessionDeadline - Date.now()));
  remaining = Math.ceil(pausedRemainingMs / 1000);
  updateTimer();
  if (pausedRemainingMs === 0) finishSession(true);
}
function pauseSession() {
  if (sessionPhase !== 'running') return;
  tick(activeSession?.id);
  if (sessionPhase !== 'running') return;
  clearInterval(timerId); timerId = null;
  sessionDeadline = null; sessionPhase = 'paused';
  $('#pause-button').textContent = 'Resume';
}
function resumeSession() {
  if (!activeSession || sessionPhase !== 'paused') return;
  sessionDeadline = Date.now() + pausedRemainingMs;
  sessionPhase = 'running'; $('#pause-button').textContent = 'Pause';
  const sessionId = activeSession.id;
  timerId = setInterval(() => tick(sessionId), 1000);
  tick(sessionId);
}
function updateTimer() {
  if (!activeSession) return;
  const min = Math.floor(remaining / 60); const sec = remaining % 60;
  $('#timer-display').textContent = `${String(min).padStart(2, '0')}:${String(sec).padStart(2, '0')}`;
  const total = activeSession.duration * 60;
  const circumference = 2 * Math.PI * 107;
  $('#ring-progress').style.strokeDashoffset = String(circumference * (1 - remaining / total));
  document.title = `${String(min).padStart(2, '0')}:${String(sec).padStart(2, '0')} · LOCKED IN`;
}
function finishSession(timerEnded = false) {
  if (!activeSession || !['running', 'paused'].includes(sessionPhase)) return;
  timerEnded = timerEnded || (sessionPhase === 'running' && Date.now() >= sessionDeadline);
  clearInterval(timerId); timerId = null; sessionDeadline = null; sessionPhase = 'finished';
  if (timerEnded) { pausedRemainingMs = 0; remaining = 0; updateTimer(); }
  activeSession.timerEnded = timerEnded;
  if (!data.sessions.some((session) => session.id === activeSession.id)) data.sessions.push({ ...activeSession });
  saveData();
  $('#finish-button').classList.add('hidden'); $('#pause-button').classList.add('hidden');
  $('#feedback-panel').classList.remove('hidden');
  if (timerEnded) showToast('Session complete. Nice job showing up.');
}
function recordRating(rating) {
  if (!activeSession || sessionPhase !== 'finished' || !['short', 'good', 'long'].includes(rating)) return;
  const context = activeSession.context;
  data.ratings[context] ||= [];
  data.ratings[context].push({ duration: activeSession.duration, rating, at: new Date().toISOString() });
  data.ratings[context] = data.ratings[context].slice(-30);
  data.lastContext = context;
  saveData(); stopCurrentSession(); showView('home');
  showToast('Got it. Your next suggestion is updated.');
}
function skipRating() {
  if (sessionPhase !== 'finished') return;
  stopCurrentSession(); showView('home'); showToast('No rating saved. Your next session is ready.');
}
function closeBackupDialog() {
  backupEpoch += 1; backupMode = null; pendingEncryptedImport = null;
  $('#backup-password').value = ''; $('#backup-password-confirm').value = '';
  $('#backup-submit').disabled = false; $('#backup-dialog').close();
}
function updateBackupDialog() {
  const importing = backupMode === 'import', plaintext = !importing && $('#backup-plaintext').checked;
  $('#backup-title').textContent = importing ? 'Unlock your backup' : 'Protect your backup';
  $('#backup-plain-option').hidden = importing;
  $('#backup-password-row').hidden = plaintext;
  $('#backup-confirm-row').hidden = importing || plaintext;
  $('#backup-submit').textContent = importing ? 'Unlock and import' : plaintext ? 'Export readable JSON' : 'Create encrypted backup';
  $('#backup-hint').textContent = importing ? 'Your password stays here. Unlocking does not replace anything until you confirm.' : plaintext ? 'Anyone with this file can read its notes and task text. This alternative is not encrypted.' : 'Use at least 12 characters. Keep the password separately: we cannot recover it. Encryption protects this exported file, not this browser’s working storage.';
}
function exportData() {
  workspace?.flush();
  if (loadBlocked) { showToast('Use Export original file to preserve your unreadable data.'); showView('settings'); return; }
  closeBackupDialog(); backupMode = 'export';
  $('#backup-plaintext').checked = false; $('#backup-error').textContent = '';
  $('#backup-content-summary').textContent = `Pages, notes, tasks and focus history are included. Setup: ${$('#export-profile').checked ? 'included' : 'excluded'}. Completion receipts: ${$('#export-receipts').checked ? 'included' : 'excluded'}. Nothing is uploaded.`;
  updateBackupDialog(); $('#backup-dialog').showModal();
}
async function submitBackup() {
  if (!backupMode) return;
  const epoch = backupEpoch, mode = backupMode, password = $('#backup-password').value;
  const plaintext = mode === 'export' && $('#backup-plaintext').checked;
  $('#backup-error').textContent = ''; $('#backup-submit').disabled = true;
  try {
    if (mode === 'import') {
      const text = await decryptBackup(pendingEncryptedImport, password);
      if (epoch !== backupEpoch) return;
      const imported = parseBackup(text);
      if (!confirm(`Replace local data with ${imported.pages.length} pages, ${imported.tasks.length} tasks and ${imported.sessions.length} sessions? The current timer will stop. Export your current data first if needed.`)) return;
      replaceData(imported); showToast('Encrypted backup imported. The previous timer was stopped.');
      closeBackupDialog();
    } else {
      if (!plaintext && password !== $('#backup-password-confirm').value) throw new Error('The passwords do not match.');
      if (plaintext && !confirm('Export unencrypted readable JSON? Anyone with the file can read its contents. Keep it private.')) return;
      const text = JSON.stringify(exportBackup({ ...data, personalOptions }, { includeProfile: $('#export-profile').checked, includeReceipts: $('#export-receipts').checked }), null, 2);
      const output = plaintext ? text : JSON.stringify(await encryptBackup(text, password), null, 2);
      if (epoch !== backupEpoch) return;
      downloadJSON(output, plaintext ? 'locked-in-readable-data.json' : 'locked-in-encrypted-backup.json');
      $('#export-profile').checked = false; $('#export-receipts').checked = false;
      closeBackupDialog();
      showToast(plaintext && new TextEncoder().encode(text).length > MAX_BACKUP_BYTES ? 'Readable recovery copy created. It exceeds the 5 MB import limit.' : plaintext ? 'Readable backup created. Keep it private.' : 'Encrypted backup created. Keep your password separately.');
    }
  } catch (error) {
    if (epoch === backupEpoch) {
      $('#backup-error').textContent = error?.message || 'Backup could not be processed. Your current data has not changed.';
      if (mode === 'import') $('#backup-password').value = '';
    }
  } finally { if (epoch === backupEpoch) $('#backup-submit').disabled = false; }
}
$('#backup-form').addEventListener('submit', (event) => { event.preventDefault(); return submitBackup(); });
$('#backup-plaintext').addEventListener('change', updateBackupDialog);
$('#backup-cancel').addEventListener('click', closeBackupDialog);
$('#backup-dialog').addEventListener('cancel', closeBackupDialog);
function downloadJSON(text, filename) {
  const url = URL.createObjectURL(new Blob([text], { type: 'application/json' }));
  const link = document.createElement('a'); link.href = url; link.download = filename; link.click();
  setTimeout(() => URL.revokeObjectURL(url), 1000);
}
function stopCurrentSession() {
  clearInterval(timerId); timerId = null; activeSession = null; remaining = 0;
  sessionPhase = 'idle'; sessionDeadline = null; pausedRemainingMs = 0;
  document.title = 'LOCKED IN — make starting easier';
}
function replaceData(next) {
  // Persist first. A failed replacement must leave both the current data and timer intact.
  localStorage.setItem(STORE_KEY, JSON.stringify(next));
  stopCurrentSession(); dataRevision += 1; data = next; personalOptions = next.personalOptions;
  workspace?.reset();
  loadBlocked = false; recoveryData = null; storageMessage = '';
  $$('#task-form input, #task-form textarea, #task-form select, #task-form button, #start-button, #personalize-button').forEach((control) => { control.disabled = false; });
  $('#export-profile').checked = false; $('#export-receipts').checked = false;
  completionTarget = null; $('#completion-dialog').close();
  closeBackupDialog();
  $('#task-form').reset(); $('#new-task-length').value = '10'; $('#task-input').value = '';
  $('#session-task').textContent = ''; $('#timer-display').textContent = '00:00';
  $('#personal-options-status').textContent = 'Saved setup and ideas stay on this device. Cloud AI is not connected.';
  profileDraft = null; profileStepIndex = 0;
  $('#personalize-dialog').close(); renderData(); updateRecommendation(); showView('settings');
}
function importPlaintext(text) {
  let imported;
  try { imported = parseBackup(text); }
  catch { showToast('Invalid browser backup. Nothing changed. Native iOS backups use a different format.'); return; }
  if (!confirm(`Replace local data with ${imported.pages.length} pages, ${imported.tasks.length} tasks and ${imported.sessions.length} sessions? The current timer will stop. Export your current data first if needed.`)) return;
  try { replaceData(imported); showToast('Backup imported. Any previous timer was stopped.'); }
  catch { showToast('Storage is unavailable or full. Import did not replace your data.'); }
}
function importData(file) {
  if (!file) return;
  if (file.size > MAX_ENCRYPTED_BACKUP_BYTES) { showToast('Choose an encrypted backup up to 8 MB, or readable JSON up to 5 MB.'); return; }
  const reader = new FileReader();
  reader.onload = () => {
    const text = String(reader.result);
    let envelope;
    try { envelope = JSON.parse(text); } catch { importPlaintext(text); return; }
    if (envelope?.format === 'locked-in-encrypted-backup') {
      let encrypted;
      try { encrypted = parseEncryptedBackup(text); } catch (error) { showToast(error.message); return; }
      closeBackupDialog(); backupMode = 'import'; pendingEncryptedImport = encrypted;
      $('#backup-error').textContent = ''; $('#backup-content-summary').textContent = 'The file is unlocked locally. The password is never saved or uploaded.';
      updateBackupDialog(); $('#backup-dialog').showModal();
    } else importPlaintext(text);
  };
  reader.onerror = () => showToast('Could not read this file. Nothing changed.');
  reader.readAsText(file);
}
function resetData() {
  if (!confirm('Delete all LOCKED IN pages, notes, tasks, sessions, profile choices, strategy ideas, and learned preferences saved in this browser? This cannot be undone.')) return;
  try { replaceData(structuredClone(DEFAULT_STATE)); showToast('Local data deleted. Exported files and reports you submitted are separate.'); }
  catch { showToast('Storage could not be updated. Your data has not been deleted.'); }
}
function resetLearning() {
  if (loadBlocked) return;
  workspace?.flush();
  if (!confirm('Reset focus-length ratings and suggestions? Your pages, notes, tasks, session history, and current timer will stay.')) return;
  const next = { ...data, ratings: {}, preference: 10, lastContext: null };
  try {
    localStorage.setItem(STORE_KEY, JSON.stringify(next)); data = next;
    renderData(); updateRecommendation(); showToast('Length ratings reset. Your workspace is still here.');
  } catch { showToast('Storage could not be updated. Your ratings have not changed.'); }
}

$$('[data-view]').forEach((button) => button.addEventListener('click', () => showView(button.dataset.view)));
$('#settings-button').addEventListener('click', () => showView('settings'));
$('#personalize-button').addEventListener('click', openPersonalize);
$('#delete-profile').addEventListener('click', () => {
  if (loadBlocked || !confirm('Delete setup answers and strategy ideas from this browser? Tasks and session history remain, including any tasks you previously made from an idea. Previously sent requests and exported files are not erased.')) return;
  const next = { ...data, profile: null, personalOptions: [], chosenOption: null, profileDismissed: true };
  try {
    localStorage.setItem(STORE_KEY, JSON.stringify(next)); dataRevision += 1; data = next; personalOptions = [];
    profileDraft = null;
    $('#export-profile').checked = false; $('#export-receipts').checked = false; renderData(); showToast('Setup and strategy ideas deleted from this browser.');
  } catch { showToast('Storage could not be updated. Your setup has not been deleted.'); }
});
$('#export-original').addEventListener('click', () => {
  if (recoveryData !== null && confirm('This recovery file may contain all your private setup answers and task history. It cannot be redacted. Export the original readable text?')) downloadJSON(recoveryData, 'locked-in-recovery.json');
});
$('#personalize-dialog').addEventListener('cancel', () => { data.profileDismissed = true; saveData(); });
$('#personal-options').addEventListener('click', (event) => {
  const button = event.target.closest('[data-choose-option]'); if (!button) return;
  const index = Number(button.dataset.chooseOption); const option = personalOptions[index]; if (!option) return;
  data.chosenOption = index; $('#new-task-title').value = option.title; $('#new-task-steps').value = option.firstStep;
  saveData(); renderPersonalProfile(); showView('planner'); $('#new-task-title').focus();
  showToast('Ready for you to edit and add to your plan.');
});
$('#size-choices').addEventListener('click', (event) => { const button = event.target.closest('.choice'); if (!button) return; selectedSize = button.dataset.value; setChoiceGroup('size-choices', selectedSize); updateRecommendation(); });
$('#energy-choices').addEventListener('click', (event) => { const button = event.target.closest('.choice'); if (!button) return; selectedEnergy = button.dataset.value; setChoiceGroup('energy-choices', selectedEnergy); updateRecommendation(); });
$('#duration-select').addEventListener('change', () => { $('#recommendation-text').textContent = `Try ${$('#duration-select').value} minutes.`; $('#recommendation-reason').textContent = 'Your choice always comes first.'; });
$('#start-button').addEventListener('click', startSession);
$('#pause-button').addEventListener('click', () => { if (sessionPhase === 'running') pauseSession(); else resumeSession(); });
$('#finish-button').addEventListener('click', () => finishSession(false));
$('#end-session').addEventListener('click', () => { if (activeSession) finishSession(false); else showView('home'); });
$$('[data-rating]').forEach((button) => button.addEventListener('click', () => recordRating(button.dataset.rating)));
$('#skip-feedback').addEventListener('click', skipRating);
function addPlanTask({ title, pageId = null, firstStep = '', steps = null, time = '', duration = 10 }) {
  if (loadBlocked || typeof title !== 'string' || !title.trim() || title.trim().length > 160 || !DURATIONS.includes(duration)) return null;
  pageId = pageId || null;
  if (pageId && !data.pages.some((page) => page.id === pageId)) return null;
  const task = { id: crypto.randomUUID(), title: title.trim(), time, date: todayKey(), reminderSentDate: '', duration,
    steps: steps || (firstStep.trim() ? [{ text: firstStep.trim(), done: false }] : []),
    done: false, createdAt: new Date().toISOString(), pageId, completionReceipts: [] };
  data.tasks.push(task); saveData(); renderTasks(); return task;
}
function openTaskCompletion(task) {
  workspace?.flush();
  if (loadBlocked || !data.tasks.includes(task)) return;
  if (task.done) { reopenTask(task); return; }
  completionTarget = { task, revision: dataRevision };
  $('#completion-task-title').textContent = task.title;
  $('#completion-note').value = ''; $('#completion-link').value = ''; $('#completion-error').textContent = '';
  $('#completion-dialog').showModal();
}
function completeTask(task, { note = '', evidenceURL = '' } = {}) {
  if (loadBlocked || !data.tasks.includes(task) || task.done) return false;
  if (typeof note !== 'string' || note.trim().length > 1000) throw new Error('Keep your completion note within 1,000 characters.');
  const link = safeEvidenceURL(evidenceURL);
  task.completionReceipts ||= [];
  task.completionReceipts.push({ id: crypto.randomUUID(), completedAt: new Date().toISOString(), note: note.trim(), evidenceURL: link, verification: 'self_reported', reopenedAt: null });
  task.done = true;
  const saved = saveData(); renderTasks();
  showToast(saved ? 'Marked complete from your self-report. Evidence is not independently verified.' : 'Completion is only in memory. Export before closing this page.');
  return true;
}
function reopenTask(task) {
  if (loadBlocked || !data.tasks.includes(task) || !task.done) return;
  const previous = task.completionReceipts?.at(-1);
  if (previous && !previous.reopenedAt) previous.reopenedAt = new Date().toISOString();
  task.done = false;
  saveData(); renderTasks();
  showToast('Task reopened. Earlier completion receipts remain labeled as previous.');
}
function submitCompletion(withoutEvidence = false) {
  const target = completionTarget;
  if (!target || target.revision !== dataRevision || !data.tasks.includes(target.task)) {
    completionTarget = null; $('#completion-dialog').close(); renderData(); return;
  }
  try {
    const completed = completeTask(target.task, withoutEvidence ? {} : { note: $('#completion-note').value, evidenceURL: $('#completion-link').value });
    if (completed) { completionTarget = null; $('#completion-dialog').close(); }
  } catch (error) { $('#completion-error').textContent = error?.message || 'Check the note and HTTPS link.'; }
}
$('#completion-form').addEventListener('submit', (event) => { event.preventDefault(); submitCompletion(); });
$('#completion-without-evidence').addEventListener('click', () => submitCompletion(true));
$('#completion-cancel').addEventListener('click', () => { completionTarget = null; $('#completion-dialog').close(); renderData(); });
$('#completion-dialog').addEventListener('cancel', () => { completionTarget = null; renderData(); });
function prepareTaskForFocus(task) {
  if (activeSession) { showView('session'); showToast('Your current session is still here. Finish it before choosing another task.'); return; }
  const step = task.steps.find((item) => !item.done)?.text;
  $('#task-input').value = (step ? `${task.title}: ${step}` : task.title).slice(0, 220);
  showView('home'); $('#duration-select').value = String(task.duration);
  $('#recommendation-text').textContent = `Try ${task.duration} minutes.`;
  $('#recommendation-reason').textContent = step ? 'One next step from your project. Edit it if needed.' : 'Your saved plan, ready when you are.';
  $('#task-input').focus();
}
$('#task-form').addEventListener('submit', (event) => {
  event.preventDefault();
  if (loadBlocked) return;
  const title = $('#new-task-title').value.trim(); if (!title) return;
  const steps = $('#new-task-steps').value.split('\n').map((text) => text.trim()).filter(Boolean).map((text) => ({ text, done: false }));
  const task = addPlanTask({ title, pageId: $('#new-task-page').value || null, time: $('#new-task-time').value, duration: Number($('#new-task-length').value), steps });
  if (!task) { showToast('Check the task title and project, then try again.'); return; }
  event.target.reset(); $('#new-task-length').value = '10'; showToast('Added. It will be here when you need it.');
});
$('#task-list').addEventListener('click', (event) => {
  const button = event.target.closest('[data-action]'); if (!button) return;
  const card = button.closest('[data-task-id]'); const task = data.tasks.find((item) => item.id === card?.dataset.taskId); if (!task) return;
  if (button.dataset.action === 'complete') { if (task.done) reopenTask(task); else openTaskCompletion(task); return; }
  if (button.dataset.action === 'delete') data.tasks = data.tasks.filter((item) => item.id !== task.id);
  if (button.dataset.action === 'step') { const step = task.steps[Number(button.dataset.stepIndex)]; step.done = !step.done; }
  if (button.dataset.action === 'start') prepareTaskForFocus(task);
  saveData(); renderTasks();
});
$('#clear-completed').addEventListener('click', () => { data.tasks = data.tasks.filter((task) => !task.done); saveData(); renderTasks(); showToast('Completed tasks cleared.'); });
$('#planner-export').addEventListener('click', exportData);
$('#settings-import').addEventListener('click', () => $('#import-file').click());
$('#import-file').addEventListener('change', (event) => { importData(event.target.files?.[0]); event.target.value = ''; });
$('#export-data').addEventListener('click', exportData); $('#settings-export').addEventListener('click', exportData);
$('#reset-learning').addEventListener('click', resetLearning); $('#settings-reset').addEventListener('click', resetData);
$('#shuffle-nudge').addEventListener('click', () => {
  const nudges = ['Open the file. That is enough for this moment.', 'Make the first move smaller than you think.', 'Start messy. You can make it good later.', 'Set a 2-minute timer and just arrive.', 'Pick one part to touch. Ignore the rest for now.'];
  const current = $('.side-quote').innerText;
  const next = nudges.find((nudge) => nudge !== current) || nudges[0];
  $('.side-quote').textContent = next; $('.side-credit').textContent = 'No need to earn your way into a task. Just begin where you are.';
});

const REPORT_RECIPIENT = 'harshkapilvyas@gmail.com';
function clearReportPreview() {
  pendingReport = null; $('#report-preview').hidden = true; $('#report-open').disabled = true;
}
function effectiveReportAge() {
  return reportRestriction || $('#report-age').value;
}
function updateReportEligibility() {
  clearReportPreview();
  const selected = $('#report-age').value;
  if (selected === 'under13') reportRestriction = 'under13';
  else if (selected === 'teen' && reportRestriction !== 'under13') reportRestriction = 'teen';
  const age = effectiveReportAge();
  if (age !== 'adult') $('#report-kind').value = 'bug';
  $('#report-kind').disabled = age !== 'adult';
  $('#report-preview-button').disabled = !['teen', 'adult'].includes(age);
  $('#report-age-help').textContent = age === 'under13' ? 'This app is for ages 13+. Please stop here. An adult can independently ask a generic support question without your personal details.' : age === 'teen' ? 'Ages 13–17: technical bug reports only. Describe what broke; do not include personal information, private work, health details, photos or logs.' : age === 'adult' ? 'Ages 18+: choose a bug report or feedback. Include only the message you want to share.' : 'Choose a self-reported age band to continue. It is not stored, included in the draft, or verified.';
}
function previewReport() {
  clearReportPreview();
  const age = effectiveReportAge(), kind = $('#report-kind').value, message = $('#report-message').value.trim();
  if (!['teen', 'adult'].includes(age) || (age === 'teen' && kind !== 'bug')) return;
  if (!message || message.length > 2000) { $('#report-error').textContent = 'Write a short message within 2,000 characters. Do not include private details.'; return; }
  const subject = kind === 'feedback' && age === 'adult' ? 'LOCKED IN feedback' : 'LOCKED IN bug report';
  pendingReport = { age, selectedAge: $('#report-age').value, kind, message, subject };
  $('#report-error').textContent = '';
  $('#report-preview-text').textContent = `To: ${REPORT_RECIPIENT}\nSubject: ${subject}\n\n${message}`;
  $('#report-preview').hidden = false; $('#report-open').disabled = false;
}
$('#report-age').addEventListener('change', updateReportEligibility);
$('#report-kind').addEventListener('change', clearReportPreview);
$('#report-message').addEventListener('input', clearReportPreview);
$('#report-preview-button').addEventListener('click', previewReport);
$('#report-open').addEventListener('click', () => {
  const draft = pendingReport;
  if (!draft || draft.age !== effectiveReportAge() || draft.selectedAge !== $('#report-age').value || draft.kind !== $('#report-kind').value || draft.message !== $('#report-message').value.trim()) { clearReportPreview(); return; }
  const link = document.createElement('a');
  link.href = `mailto:${REPORT_RECIPIENT}?subject=${encodeURIComponent(draft.subject)}&body=${encodeURIComponent(draft.message)}`;
  link.target = '_blank'; link.rel = 'noopener noreferrer'; link.click();
  $('#report-error').textContent = 'Email app requested. Nothing was sent by LOCKED IN. Your email provider may save or sync the draft.';
});
$('#report-clear').addEventListener('click', () => {
  $('#report-age').value = ''; $('#report-kind').value = 'bug'; $('#report-message').value = '';
  $('#report-preview-text').textContent = ''; $('#report-error').textContent = ''; updateReportEligibility();
});
updateReportEligibility();

const comparisons = [
  { name: 'Tiimo', type: 'Neurodivergent visual planner', price: 'Free + Pro', points: ['Free iOS/Android tier includes selected planning tools, to-dos, and focus timer.', 'Web planner and some advanced tools are premium; Pro price varies by region/platform.', 'Includes calendars, routines, visual scheduling, and cross-device support.'], read: 'A capable, established planner with a real free tier. The limitation is that its free tier is narrower on web; a subscription buys broader planning and sync features. A “designed for ADHD” label is not proof of clinical benefit.', free: 'Our entire browser planner is free: unlimited tasks, manual task steps, planned times, adjustable focus blocks, and preference learning. We do not include calendar sync, widgets, routines, or a native watch app.' },
  { name: 'Focusmate', type: 'Live body-doubling sessions', price: '3 sessions free / week', points: ['Free plan offers three sessions each week, no card required.', 'Plus is listed at $8/month billed annually or $12 monthly for unlimited sessions.', 'Its core value is scheduled human presence, not a task planner or personalized session-length model.'], read: 'Not a fair target for a “free app replaces it” claim: people and live sessions cost money to operate. The free tier may already cover occasional use.', free: 'We provide an unlimited private timer and self-paced session flow for free. A real human body double is a different service; we do not claim to replace it.' },
  { name: 'Motion', type: 'AI calendar and work planner', price: 'Paid subscription', points: ['Pricing page lists Pro AI at $19 per seat/month and Business AI at $29 per seat/month.', 'Combines tasks, projects, calendar scheduling, meetings, and AI features.', 'Its broad workflow can be useful when calendar automation saves real work.'], read: 'The potential mismatch is paying for a large work-management system when you only need help starting one task. Marketing claims about “getting more done” should not be read as independent ADHD treatment evidence.', free: 'We offer task capture, manual steps, optional start times, and focus duration for free. We do not provide automatic calendar reflow, meetings, or team planning.' },
  { name: 'Sunsama', type: 'Daily planning and calendar workflow', price: '$22/month or $204/year', points: ['Official pricing manifesto lists $22 monthly or $204 yearly.', 'Emphasizes guided daily planning, calendar integration, and workload reflection.', 'Aims at professionals who benefit from an intentional planning ritual.'], read: 'The price funds a structured, cross-tool planning product. If planning itself becomes another task, the workflow may be too much. That is a fit issue, not proof the product is a scam.', free: 'We offer a lighter day-planning space with unlimited tasks, optional times, self-authored steps, and session planning at no charge. We do not sync calendars or guide a full daily planning ritual.' },
  { name: 'Todoist', type: 'General task manager', price: 'Free + Pro', points: ['Free plan includes five personal projects, reminders, list/board views, filters, and integrations.', 'Pro is listed at $7 monthly or $60 yearly in current official help/pricing pages.', 'Pro expands limits and adds calendar layouts, custom reminders, durations, and assist features.'], read: 'A strong free baseline already exists. Pro mainly expands capacity and adds advanced workflow features; users with a small task list may not need the upgrade.', free: 'Our personal task list has no project or task cap. Task durations, manual breakdowns, scheduled-time reminders while the app is open, focus timer, export/import, and feedback learning are free. We do not offer integrations, team collaboration, advanced calendar views, or automatic cloud sync.' }
];
const sources = [
  ['Tiimo pricing and free tier', 'https://www.tiimoapp.com/faq'], ['Tiimo product features', 'https://www.tiimoapp.com/'],
  ['Focusmate pricing', 'https://www.focusmate.com/pricing/'], ['Motion pricing', 'https://www.usemotion.com/pricing'],
  ['Sunsama pricing manifesto', 'https://help.sunsama.com/docs/billing/pricing-manifesto/'], ['Todoist plans and pricing', 'https://www.todoist.com/pricing/'],
  ['2025 review of digital ADHD interventions', 'https://link.springer.com/article/10.1186/s12888-025-06825-0'], ['2025 ADHD digital intervention meta-analysis', 'https://www.sciencedirect.com/science/article/pii/S2451958825001186']
];
$('#comparison-list').innerHTML = comparisons.map((product) => `<article class="comparison-card"><div class="comparison-top"><h3>${escapeHtml(product.name)}</h3><span class="price-chip">${escapeHtml(product.price)}</span></div><p class="product-type">${escapeHtml(product.type)}</p><ul>${product.points.map((point) => `<li>${escapeHtml(point)}</li>`).join('')}</ul><p class="fair-read"><b>Fair read:</b> ${escapeHtml(product.read)}</p><p class="our-free"><b>What we make free:</b> ${escapeHtml(product.free)}</p></article>`).join('');
$('#source-list').innerHTML = sources.map(([label, url]) => `<li><a href="${url}" target="_blank" rel="noopener noreferrer">${escapeHtml(label)} ↗</a></li>`).join('');

if (globalThis.LockedInWorkspace) workspace = globalThis.LockedInWorkspace.create($('#view-workspace'), {
  getState: () => data, isReadOnly: () => loadBlocked, save: saveData,
  focusTask: prepareTaskForFocus, addTask: addPlanTask, completeTask: openTaskCompletion, reopenTask, renderCompletionReceipts, showPlanner: () => showView('planner'),
});
updateRecommendation(); renderData();
if (workspace) showView('workspace');
// Setup stays opt-in; new users are never led into health questions automatically.
setInterval(checkReminders, 30000);
document.addEventListener('visibilitychange', () => { checkReminders(); tick(activeSession?.id); });
document.addEventListener('visibilitychange', () => { if (document.hidden) workspace?.flush(); });
window.addEventListener?.('pagehide', () => workspace?.flush());
if ('serviceWorker' in navigator && location.protocol.startsWith('http')) navigator.serviceWorker.register('./sw.js').catch(() => {});
