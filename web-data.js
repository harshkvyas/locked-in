// Shared by the browser and dependency-free Node checks. Keep this a classic script.
(() => {
  'use strict';

  const MAX_BACKUP_BYTES = 5 * 1024 * 1024;
  const DURATIONS = [5, 10, 15, 25];
  const SIZES = ['small', 'medium', 'large'];
  const ENERGIES = ['low', 'steady', 'high'];
  const PROFILE_CHOICES = {
    goals: ['school', 'work', 'health', 'home', 'people', 'creative', 'independence'],
    friction: ['starting', 'priorities', 'time', 'switching', 'overwhelm', 'perfectionism', 'sensory', 'energy'],
    identity: ['adhd', 'autistic', 'gifted_2e', 'dyslexic', 'other', 'neurotypical', 'exploring', 'no_label'],
    dailyPatterns: ['caffeine_helps', 'caffeine_unsteady', 'caffeine_no_effect', 'caffeine_skip', 'meal_light_helps', 'meal_heavy_sleepy', 'meal_heavy_steady', 'meal_no_effect', 'meal_unsure', 'movement_clearer', 'movement_tired', 'movement_restless', 'movement_no_effect', 'movement_unsure'],
    support: ['tiny', 'direct', 'choices', 'sprints', 'challenge', 'encouragement', 'body_double'],
  };
  const DEFAULT_STATE = Object.freeze({
    sessions: Object.freeze([]), ratings: Object.freeze({}), preference: 10, lastContext: null,
    tasks: Object.freeze([]), pages: Object.freeze([]), profile: null, profileDismissed: false,
    personalOptions: Object.freeze([]), chosenOption: null, teenLayout: false,
  });
  const own = (value, key) => Object.prototype.hasOwnProperty.call(value, key);
  const fail = (name) => { throw new Error(`Invalid LOCKED IN backup: ${name}.`); };
  const object = (value, name) => {
    if (!value || typeof value !== 'object' || Array.isArray(value) || ![Object.prototype, null].includes(Object.getPrototypeOf(value))) fail(`${name} must be an object`);
    return value;
  };
  const array = (value, name) => { if (!Array.isArray(value)) fail(`${name} must be a list`); return value; };
  const string = (value, name, max, allowEmpty = false) => {
    if (typeof value !== 'string' || value.length > max || (!allowEmpty && !value.trim())) fail(`${name} must be valid text`);
    return value;
  };
  const boolean = (value, name) => { if (typeof value !== 'boolean') fail(`${name} must be true or false`); return value; };
  const choice = (value, choices, name) => { if (!choices.includes(value)) fail(`${name} is not a supported choice`); return value; };
  const date = (value, name, allowEmpty = false) => {
    if (allowEmpty && value === '') return '';
    if (typeof value !== 'string' || !/^\d{4}-\d{2}-\d{2}$/.test(value)) fail(`${name} must be a calendar date`);
    const parsed = new Date(`${value}T00:00:00.000Z`);
    if (!Number.isFinite(parsed.getTime()) || parsed.toISOString().slice(0, 10) !== value) fail(`${name} must be a real calendar date`);
    return value;
  };
  const timestamp = (value, name) => {
    if (typeof value !== 'string' || !/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3}Z$/.test(value)) fail(`${name} must be an ISO timestamp`);
    const parsed = new Date(value);
    if (!Number.isFinite(parsed.getTime()) || parsed.toISOString() !== value) fail(`${name} must be a real timestamp`);
    return value;
  };
  const context = (value, name) => {
    if (typeof value !== 'string' || !/^(small|medium|large):(low|steady|high)$/.test(value)) fail(`${name} must be a supported session context`);
    return value;
  };
  const field = (value, key, fallback) => own(value, key) ? value[key] : fallback;

  function safeEvidenceURL(value) {
    if (value === null || value === '') return null;
    if (typeof value !== 'string' || value.length > 2048 || /[\u0000-\u0020\u007f]/.test(value)) fail('evidence link must be a valid HTTPS URL without spaces');
    let url;
    try { url = new URL(value); } catch { fail('evidence link must be a valid HTTPS URL'); }
    if (url.protocol !== 'https:' || !url.hostname || url.username || url.password) fail('evidence links must use HTTPS without sign-in credentials');
    if (url.href.length > 2048) fail('evidence link must be within 2,048 characters');
    return url.href;
  }

  function renderCompletionReceipts(task) {
    const escape = (text) => String(text).replace(/[&<>"']/g, (char) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[char]));
    const receipts = task.completionReceipts || [];
    if (!receipts.length) return task.done ? '<p class="completion-label">Self-reported complete · no evidence recorded.</p>' : '';
    return `<details class="completion-receipts"><summary>${task.done ? 'Self-reported complete' : 'Previous completion · task reopened'} · ${receipts.length} receipt${receipts.length === 1 ? '' : 's'}</summary>${receipts.map((receipt) => {
      let url = null;
      try { url = safeEvidenceURL(receipt.evidenceURL); } catch { /* Never render an unsafe link, including unsaved data. */ }
      return `<article class="completion-receipt"><p><b>${receipt.reopenedAt ? 'Earlier completion · reopened' : 'Self-reported completion'}</b> · <time datetime="${escape(receipt.completedAt)}">${escape(receipt.completedAt.replace('T', ' ').replace('.000Z', ' UTC'))}</time></p>${receipt.note ? `<p class="receipt-note">${escape(receipt.note)}</p>` : ''}${url ? `<a href="${escape(url)}" target="_blank" rel="noopener noreferrer" referrerpolicy="no-referrer">Open user-added evidence ↗</a>` : ''}<small>${receipt.note || url ? 'User-supplied evidence. Not independently verified.' : 'No evidence added. Completion is your self-report.'}${receipt.reopenedAt ? ' This receipt does not confirm the reopened task is complete.' : ''}</small></article>`;
    }).join('')}</details>`;
  }

  function validateProfile(value) {
    if (value === null) return null;
    object(value, 'profile');
    const profile = {};
    for (const [key, choices] of Object.entries(PROFILE_CHOICES)) {
      const selected = array(field(value, key, []), `profile.${key}`);
      if (selected.length > choices.length || new Set(selected).size !== selected.length) fail(`profile.${key} contains duplicate or excess choices`);
      profile[key] = selected.map((item) => choice(item, choices, `profile.${key}`));
    }
    const groups = profile.dailyPatterns.map((item) => item.split('_')[0]);
    if (new Set(groups).size !== groups.length) fail('daily patterns must have at most one choice per group');
    profile.diagnosisStatus = choice(field(value, 'diagnosisStatus', 'prefer_not_to_say'), ['diagnosed', 'undiagnosed', 'prefer_not_to_say'], 'diagnosis status');
    profile.medication = choice(field(value, 'medication', 'skip'), ['skip', 'none', 'helps', 'side_effects', 'changes', 'unsure'], 'medication self-report');
    profile.completedAt = timestamp(value.completedAt, 'profile completion');
    return profile;
  }

  function validateState(value) {
    object(value, 'data');
    const seenIds = new Set();
    const id = (value, name) => {
      string(value, name, 200);
      if (seenIds.has(value)) fail('IDs must be unique');
      seenIds.add(value);
      return value;
    };
    const pages = array(field(value, 'pages', []), 'pages').map((entry) => {
      object(entry, 'page');
      return {
        id: id(entry.id, 'page ID'), title: string(entry.title, 'page title', 160),
        notes: string(entry.notes, 'page notes', 20000, true),
        resumeNote: string(entry.resumeNote, 'page resume note', 500, true),
        createdAt: timestamp(entry.createdAt, 'page creation'),
        updatedAt: timestamp(entry.updatedAt, 'page update'),
      };
    });
    const pageIds = new Set(pages.map((page) => page.id));
    const sessions = array(value.sessions, 'sessions').map((entry) => {
      object(entry, 'session');
      const size = choice(entry.size, SIZES, 'session size');
      const energy = choice(entry.energy, ENERGIES, 'session energy');
      const sessionContext = context(entry.context, 'session context');
      if (sessionContext !== `${size}:${energy}`) fail('session context does not match its size and energy');
      return {
        id: id(entry.id, 'session ID'), date: date(entry.date, 'session date'),
        startedAt: timestamp(entry.startedAt, 'session start'), task: string(entry.task, 'session task', 2000, true),
        context: sessionContext, size, energy, duration: choice(entry.duration, DURATIONS, 'session duration'),
        timerEnded: boolean(field(entry, 'timerEnded', false), 'timer completion'),
      };
    });
    const tasks = array(value.tasks, 'tasks').map((entry) => {
      object(entry, 'task');
      const time = string(field(entry, 'time', ''), 'planned time', 8, true);
      if (time && !/^(?:[01]\d|2[0-3]):[0-5]\d(?::[0-5]\d)?$/.test(time)) fail('planned time must be a valid clock time');
      const pageId = field(entry, 'pageId', null);
      if (pageId !== null && (typeof pageId !== 'string' || !pageIds.has(pageId))) fail('task page must refer to an existing page');
      const completionReceipts = array(field(entry, 'completionReceipts', []), 'completion receipts').map((receipt) => {
        object(receipt, 'completion receipt');
        const reopenedAt = field(receipt, 'reopenedAt', null);
        return {
          id: id(receipt.id, 'receipt ID'), completedAt: timestamp(receipt.completedAt, 'completion time'),
          note: string(receipt.note, 'completion note', 1000, true), evidenceURL: safeEvidenceURL(receipt.evidenceURL),
          verification: choice(receipt.verification, ['self_reported'], 'completion verification'),
          reopenedAt: reopenedAt === null ? null : timestamp(reopenedAt, 'reopening time'),
        };
      });
      return {
        id: id(entry.id, 'task ID'), title: string(entry.title, 'task title', 1000), time, pageId,
        date: date(entry.date, 'task date'), reminderSentDate: date(field(entry, 'reminderSentDate', ''), 'reminder date', true),
        duration: choice(entry.duration, DURATIONS, 'task duration'),
        steps: array(field(entry, 'steps', []), 'task steps').map((step) => {
          object(step, 'task step');
          return { text: string(step.text, 'step text', 2000), done: boolean(step.done, 'step completion') };
        }),
        done: boolean(entry.done, 'task completion'), createdAt: timestamp(entry.createdAt, 'task creation'), completionReceipts,
      };
    });
    object(value.ratings, 'ratings');
    const ratings = {};
    for (const [key, entries] of Object.entries(value.ratings)) {
      context(key, 'ratings context');
      ratings[key] = array(entries, 'context ratings').map((entry) => {
        object(entry, 'rating');
        return {
          duration: choice(entry.duration, DURATIONS, 'rating duration'),
          rating: choice(entry.rating, ['short', 'good', 'long'], 'rating'),
          at: timestamp(entry.at, 'rating time'),
        };
      });
    }
    const personalOptions = array(field(value, 'personalOptions', []), 'strategy ideas').map((entry) => {
      object(entry, 'strategy idea');
      return {
        title: string(entry.title, 'strategy title', 220), why: string(entry.why, 'strategy explanation', 720),
        firstStep: string(entry.firstStep, 'strategy first step', 480),
      };
    });
    if (personalOptions.length !== 0 && personalOptions.length !== 3) fail('strategy ideas must contain three options');
    const chosenOption = field(value, 'chosenOption', null);
    if (chosenOption !== null && (!Number.isInteger(chosenOption) || chosenOption < 0 || chosenOption >= personalOptions.length)) fail('chosen strategy is out of range');
    const lastContext = field(value, 'lastContext', null);
    return {
      sessions, ratings, preference: choice(field(value, 'preference', 10), DURATIONS, 'preferred duration'),
      lastContext: lastContext === null ? null : context(lastContext, 'last context'), tasks, pages,
      profile: validateProfile(field(value, 'profile', null)),
      profileDismissed: boolean(field(value, 'profileDismissed', false), 'setup dismissal'),
      personalOptions, chosenOption, teenLayout: boolean(field(value, 'teenLayout', false), 'teen layout preference'),
    };
  }

  function checkSize(text) {
    if (text.length > MAX_BACKUP_BYTES || new TextEncoder().encode(text).byteLength > MAX_BACKUP_BYTES) {
      throw new Error('LOCKED IN backups must be 5 MB or smaller.');
    }
  }

  function parseBackup(text) {
    if (typeof text !== 'string') fail('the file must contain JSON text');
    checkSize(text);
    let envelope;
    try { envelope = JSON.parse(text); } catch { fail('the file is not readable JSON'); }
    object(envelope, 'export');
    if (envelope.app !== 'LOCKED IN') fail('this file is not a browser LOCKED IN export');
    if (own(envelope, 'version') && envelope.version !== 1) fail('this export version is not supported');
    if (own(envelope, 'exportedAt')) timestamp(envelope.exportedAt, 'export time');
    return validateState(envelope.data);
  }

  function exportBackup(state, { includeProfile = false, includeReceipts = false } = {}) {
    if (typeof includeProfile !== 'boolean') fail('includeProfile must be true or false');
    if (typeof includeReceipts !== 'boolean') fail('includeReceipts must be true or false');
    const data = validateState(state);
    if (!includeReceipts) data.tasks.forEach((task) => { task.completionReceipts = []; });
    if (!includeProfile) {
      data.profile = null;
      data.profileDismissed = false;
      data.personalOptions = [];
      data.chosenOption = null;
    }
    const envelope = { app: 'LOCKED IN', version: 1, exportedAt: new Date().toISOString(), data };
    return envelope;
  }

  globalThis.LockedInData = Object.freeze({ DEFAULT_STATE, MAX_BACKUP_BYTES, validateState, parseBackup, exportBackup, safeEvidenceURL, renderCompletionReceipts });
})();
