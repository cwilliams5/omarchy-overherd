// src/Model.js, in node. Shapes come from the phase A spikes (Herdr 0.9.5
// snapshots and events, Claude Code 2.1.334 session files and transcripts,
// Omarchy 4.5 usage records). Run: node tests/model.test.js
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const M = vm.createContext({});
vm.runInContext(fs.readFileSync(path.join(__dirname, '..', 'src', 'Model.js'), 'utf8'), M);
const plain = v => JSON.parse(JSON.stringify(v));
let n = 0;
const t = (name, fn) => { fn(); n++; };

t('ids', () => {
  for (const ok of ['w1:p1', 'wH:p6', 'w2:p2K', 'w1M:p1']) assert.ok(M.isPaneId(ok), ok);
  for (const bad of ['', ':p1', 'w1 p1', 'w1;p1', 'w1:p1\n', '-w1', 'a'.repeat(65), 42, null]) assert.ok(!M.isPaneId(bad), String(bad));
  assert.ok(M.isUuid('9a5b204e-c328-4e3f-9258-3a8b8cc26723'));
  assert.ok(!M.isUuid('9a5b204e-c328-4e3f-9258-3a8b8cc2672'));
  assert.ok(!M.isUuid('../../etc/passwd'));
  assert.ok(M.isSessionName('work') && M.isSessionName('my.session-2'));
  assert.ok(!M.isSessionName('../x') && !M.isSessionName('.hidden') && !M.isSessionName('a b'));
  assert.ok(M.isPid(107743) && !M.isPid(1) && !M.isPid(0) && !M.isPid(3.5) && !M.isPid('107743'));
});

t('clean: one line of plain text', () => {
  assert.equal(M.clean('a\nb\tc'), 'a b c');
  assert.equal(M.clean('‮evil‬ ok'), 'evil ok', 'bidi overrides dropped');
  assert.equal(M.clean('x'.repeat(250)).length, 200);
  assert.ok(M.clean('x'.repeat(250)).endsWith('…'));
  assert.equal(M.clean(null), '');
  assert.equal(M.clean('<img src="https://e.vil/p.png">'), '<img src="https://e.vil/p.png">', 'kept as text; the QML shows PlainText');
});

t('event names: underscores and dots', () => {
  assert.equal(M.eventName('tab_created'), 'tab.created');
  assert.equal(M.eventName('pane_agent_detected'), 'pane.agent_detected');
  assert.equal(M.eventName('workspace_created'), 'workspace.created');
  assert.equal(M.eventName('pane.agent_status_changed'), 'pane.agent_status_changed');
  assert.equal(M.eventName(''), '');
  assert.equal(M.eventName(undefined), '');
  assert.ok(M.needsSnapshot('pane_agent_detected'));
  assert.ok(M.needsSnapshot('pane.closed'));
  assert.ok(!M.needsSnapshot('pane.agent_status_changed'), 'status changes come with their own data');
  assert.ok(!M.needsSnapshot('pane_focused') && !M.needsSnapshot('tab.focused'), 'focus moves take no snapshot (tab.focused carries the tab: focusEvent)');
  assert.equal(M.focusEvent({ event: 'tab_focused', data: { tab_id: 'w1:t2', workspace_id: 'w1' } }), 'w1:t2', 'pushed as tab_focused, with the tab Herdr now shows');
  assert.equal(M.focusEvent({ event: 'tab.focused', data: { tab_id: 'w1:t2' } }), 'w1:t2');
  assert.equal(M.focusEvent({ event: 'pane_focused', data: { pane_id: 'w1:p1' } }), null);
  assert.equal(M.focusEvent({ event: 'tab_focused', data: {} }), null);
  assert.equal(M.focusEvent({ event: 'tab_focused', data: { tab_id: 'x'.repeat(65) } }), null);
  assert.ok(!M.needsSnapshot('workspace_updated'), 'workspace.updated rolls up every status change: no snapshot');
});

t('subscriptions', () => {
  const life = plain(M.lifeSubscriptions());
  assert.ok(life.some(s => s.type === 'pane.agent_detected'));
  assert.ok(life.every(s => Object.keys(s).length === 1), 'global types carry no pane id');
  assert.ok(life.some(s => s.type === 'tab.focused'), 'which tab Herdr shows, from its events');
  assert.deepEqual(plain(M.statusSubscriptions(['w1:p1', 'bad id', 'w2:p1'])),
    [{ type: 'pane.agent_status_changed', pane_id: 'w1:p1' }, { type: 'pane.agent_status_changed', pane_id: 'w2:p1' }]);
});

const SNAP = {
  agents: [
    { agent: 'claude', agent_session: { agent: 'claude', kind: 'id', source: 'herdr:claude', value: '7FBBA09E-995C-4C80-87F0-54C74961BA6E' },
      agent_status: 'blocked', pane_id: 'w2:p2K', tab_id: 'w2:t1', workspace_id: 'w2', focused: false,
      terminal_title: '⠂ Overherd', terminal_title_stripped: 'Overherd\u0007', tokens: { model: 'Opus 5.5', ctx: 41, 'bad key': 'x' } },
    { agent: 'codex', agent_status: 'weird', pane_id: 'w1:p1', tab_id: 'w1:t1', workspace_id: 'w1', focused: true },
    { agent: 'claude', agent_status: 'idle', pane_id: 'not ok;rm', workspace_id: 'w1' },
  ],
  workspaces: [{ workspace_id: 'w1', label: 'Main' }, { workspace_id: 'w2', label: 'Scratch\nspace' }],
  tabs: [{ tab_id: 'w2:t1', label: 'ai plugins' }],
};

t('snapshot -> agents', () => {
  const a = plain(M.herdrAgents(SNAP, ''));
  assert.equal(a.length, 2, 'a bad pane id is dropped');
  assert.deepEqual(a[0], {
    key: 'default/w2:p2K', source: 'herdr', session: '', paneId: 'w2:p2K', workspace: 'Scratch space', tab: 'ai plugins',
    agent: 'claude', status: 'blocked', title: 'Overherd', sessionId: '7fbba09e-995c-4c80-87f0-54c74961ba6e',
    tokens: { model: 'Opus 5.5', ctx: '41' }, tabId: 'w2:t1', shown: false, cwd: '' });
  assert.equal(a[1].shown, true, 'no focused_tab_id in the snapshot: its own focus says');
  assert.equal(a[1].status, 'unknown', 'an unknown status is "unknown"');
  assert.equal(a[1].sessionId, '');
  assert.equal(plain(M.herdrAgents(SNAP, 'work'))[0].key, 'work/w2:p2K');
  assert.deepEqual(plain(M.herdrAgents(null, '')), []);
  assert.deepEqual(plain(M.herdrAgents({ agents: 'x' }, '')), []);
});

t('status events', () => {
  assert.deepEqual(plain(M.statusEvent({ data: { agent: 'claude', agent_status: 'done', pane_id: 'w1:p1', workspace_id: 'w1' }, event: 'pane.agent_status_changed' })),
    { paneId: 'w1:p1', status: 'done' });
  assert.equal(M.statusEvent({ data: { pane_id: 'w1:p1' }, event: 'tab_created' }), null);
  assert.equal(M.statusEvent({ data: { pane_id: 'x y', agent_status: 'idle' }, event: 'pane.agent_status_changed' }), null);
  assert.equal(M.statusEvent(null), null);
});

const STAT = '107743 (claude (x) y) S 1 107743 107743 0 -1 4194304 1 2 3 4 5 6 7 8 20 0 12 0 541788 100000 50';
const FILE = JSON.stringify({ pid: 107743, sessionId: 'B49BE858-AD2B-4E42-ADBD-2736EA6E0760', cwd: '/home/u/Work/x.y', name: 'work-65',
  status: 'waiting', waitingFor: 'permission prompt', kind: 'interactive', procStart: '541788', statusUpdatedAt: 1796270969950 });

t('claude session files', () => {
  assert.equal(M.procStartOf(STAT), '541788', 'field 22, even with ")" and spaces in the command name');
  const s = plain(M.claudeSession(FILE, STAT));
  assert.deepEqual(s, { pid: 107743, sessionId: 'b49be858-ad2b-4e42-adbd-2736ea6e0760', cwd: '/home/u/Work/x.y', name: 'work-65', givenName: '',
    status: 'waiting', waitingFor: 'permission prompt', kind: 'interactive', statusUpdatedAt: 1796270969950 });
  assert.equal(M.claudeSession(FILE, STAT.replace('541788', '541789')), null, 'a reused pid (other start time) is stale');
  assert.equal(M.claudeSession(FILE, ''), null, 'no /proc entry: the process is gone');
  assert.equal(M.claudeSession('{not json', STAT), null);
  assert.equal(M.claudeSession(JSON.stringify({ ...JSON.parse(FILE), sessionId: '../x' }), STAT), null);
  assert.equal(M.claudeSession(JSON.stringify({ ...JSON.parse(FILE), status: 'bogus' }), STAT), null);
  assert.equal(plain(M.claudeSession(JSON.stringify({ ...JSON.parse(FILE), status: 'shell' }), STAT)).status, 'idle');
  assert.equal(plain(M.claudeSession(JSON.stringify({ ...JSON.parse(FILE), status: 'busy' }), STAT)).waitingFor, '', 'waitingFor only while waiting');
});

t('transcript path', () => {
  assert.equal(M.transcriptPath('/h/.claude', '/home/u/Work/x.y', 'b49be858-ad2b-4e42-adbd-2736ea6e0760'),
    '/h/.claude/projects/-home-u-Work-x-y/b49be858-ad2b-4e42-adbd-2736ea6e0760.jsonl');
  assert.equal(M.transcriptPath('/h/.claude', '/x', '../../etc/passwd'), '');
  assert.equal(M.transcriptPath('/h/.claude', '', 'b49be858-ad2b-4e42-adbd-2736ea6e0760'), '');
});

const line = o => JSON.stringify(o);
const use = (id, name, input) => line({ type: 'assistant', message: { content: [{ type: 'text', text: 'ok' }, { type: 'tool_use', id, name, input }] } });
const result = id => line({ type: 'user', message: { content: [{ type: 'tool_result', tool_use_id: id, content: 'done' }] } });

t('pending request from a transcript tail', () => {
  assert.equal(M.pendingRequest(['{"cut-off half line', use('a', 'Bash', { command: 'touch hello.txt', description: 'x' })].join('\n')), 'Run: touch hello.txt');
  assert.equal(M.pendingRequest([use('a', 'Bash', { command: 'ls' }), result('a')].join('\n')), '', 'answered: nothing pending');
  assert.equal(M.pendingRequest([use('a', 'Bash', { command: 'ls' }), result('a'), use('b', 'AskUserQuestion', { questions: [{ question: 'Red or\nblue?' }] })].join('\n')), 'Red or blue?');
  assert.equal(M.pendingRequest(use('c', 'Edit', { file_path: '/home/u/x/Panel.qml' })), 'Edit Panel.qml');
  assert.equal(M.pendingRequest(use('c', 'Write', { file_path: '/a/b.txt' })), 'Write b.txt');
  assert.equal(M.pendingRequest(use('c', 'ExitPlanMode', {})), 'Approve the plan');
  assert.equal(M.pendingRequest(use('c', 'mcp__x__y', {})), 'Use mcp__x__y');
  assert.equal(M.pendingRequest(use('d', 'Bash', { command: 'echo \u001b[31mred\u001b[0m' })), 'Run: echo [31mred [0m', 'escape codes defused');
  assert.equal(M.pendingRequest(''), '');
  assert.equal(M.pendingRequest('garbage\n{"type":"user"}'), '');
  assert.ok(M.pendingRequest(use('e', 'Bash', { command: 'x'.repeat(5000) })).length <= 200);
});

t('merge: Herdr + Claude by session id', () => {
  const herdr = plain(M.herdrAgents(SNAP, ''));
  const inside = { pid: 11, sessionId: '7fbba09e-995c-4c80-87f0-54c74961ba6e', name: 'n', status: 'waiting', waitingFor: 'permission prompt' };
  const outside = { pid: 12, sessionId: 'b49be858-ad2b-4e42-adbd-2736ea6e0760', name: 'work-65', status: 'waiting', waitingFor: 'input needed' };
  const m = plain(M.mergeAgents(herdr, [inside, outside], { [inside.sessionId]: 'Run: touch x', [outside.sessionId]: 'Red or blue?' }));
  assert.equal(m.length, 3, 'the Herdr session is not counted twice');
  assert.equal(m[0].pid, 11);
  assert.equal(m[0].request, 'Run: touch x');
  assert.equal(m[2].source, 'claude');
  assert.equal(m[2].status, 'blocked');
  assert.equal(m[2].request, 'Red or blue?');
  // Herdr's state wins, but a Claude wait Herdr hasn't caught yet counts.
  const working = herdr.map(a => ({ ...a, status: 'working' }));
  assert.equal(plain(M.mergeAgents(working, [inside], {}))[0].status, 'blocked');
  const done = herdr.map(a => ({ ...a, status: 'done' }));
  assert.equal(plain(M.mergeAgents(done, [{ ...inside, status: 'idle' }], {}))[0].status, 'done', "Claude can't tell done from idle; Herdr can");
  assert.equal(plain(M.mergeAgents(herdr, [{ ...outside, status: 'busy' }], {}))[2].status, 'working');
  assert.equal(plain(M.mergeAgents(herdr, [{ ...outside, status: 'idle' }], { [outside.sessionId]: 'stale' }))[2].request, '', 'no request unless waiting');
});

t('order, counts, most urgent', () => {
  const a = [
    { key: 'i', status: 'idle' }, { key: 'w', status: 'working' }, { key: 'd', status: 'done' },
    { key: 'b2', status: 'blocked' }, { key: 'b1', status: 'blocked' }, { key: 'u', status: 'unknown' },
  ];
  assert.deepEqual(M.sortAgents(a, { b1: 100, b2: 50 }).map(x => x.key), ['b2', 'b1', 'd', 'w', 'i', 'u'], 'longest waiting first');
  assert.deepEqual(plain(M.counts(a)), { needs: 3, blocked: 2, done: 1, working: 1, idle: 1, unknown: 1, total: 6 });
  assert.equal(M.mostUrgent(a, { b1: 100, b2: 50 }).key, 'b2');
  assert.equal(M.mostUrgent([{ key: 'w', status: 'working' }], {}), null, 'nobody needs you');
  assert.equal(M.mostUrgent([], {}), null);
  assert.equal(M.mostUrgent([{ key: 'w', status: 'working' }, { key: 'd', status: 'done' }], {}).key, 'd', 'only a finished agent waits: the key still goes to it');
});

t('usage bars', () => {
  const claude = { schemaVersion: 1, ready: true, limitsStale: false, limits: [
    { label: 'Weekly (7-day)', percent: 0.615, resetsAt: '2026-12-05T10:00:00Z' },
    { label: 'Fable Weekly', percent: 0.3, resetsAt: '2026-12-05T10:00:00Z' },
    { label: 'Session', percent: 1.4, resetsAt: '2026-12-02T23:00:00Z' }] };
  const before = Date.parse('2026-12-01T00:00:00Z');
  assert.deepEqual(plain(M.usageBars(claude, before)), [
    { label: 'Weekly (7-day)', percent: 0.615, resetsAt: '2026-12-05T10:00:00Z', ticks: [{ label: 'Fable Weekly', percent: 0.3 }], stale: false },
    { label: 'Session', percent: 1, resetsAt: '2026-12-02T23:00:00Z', ticks: [], stale: false }], 'percent is a fraction, capped at 1');
  const after = plain(M.usageBars(claude, Date.parse('2026-12-03T00:00:00Z')));
  assert.equal(after[1].percent, 0, "past its reset a limit has started over: 0 until the next update (as Omarchy's panel shows it)");
  assert.equal(after[0].percent, 0.615, '...a limit not reset yet keeps its value');
  const grok = { schemaVersion: 1, ready: true, limitsStale: true, limits: [{ label: 'Weekly', percent: 0.12 }] };
  assert.deepEqual(plain(M.usageBars(grok)), [{ label: 'Weekly', percent: 0.12, resetsAt: '', ticks: [], stale: true }]);
  assert.deepEqual(plain(M.usageBars({ ...claude, schemaVersion: 2 })), [], 'an unknown schema shows nothing');
  assert.deepEqual(plain(M.usageBars({ ...claude, ready: false })), []);
  assert.deepEqual(plain(M.usageBars({ schemaVersion: 1, ready: true, limits: [{ label: 'x', percent: NaN }, { label: 'y' }] })), []);
});

t('row details: model names', () => {
  assert.equal(M.prettyModel('claude-opus-5-5'), 'Opus 5.5');
  assert.equal(M.prettyModel('claude-sonnet-4-5-20250929'), 'Sonnet 4.5');
  assert.equal(M.prettyModel('claude-fable-5-2[1m]'), 'Fable 5.2');
  assert.equal(M.prettyModel('gpt-5.5-codex'), 'gpt-5.5-codex');
  assert.equal(M.prettyModel(''), '');
});

t('row details: Earmark tokens', () => {
  assert.deepEqual(plain(M.earmarkDetails({ earmark_model: 'Opus 5.5', earmark_effort: 'xh', earmark_ctx_2: '84%' })),
    { model: 'Opus 5.5', effort: 'xh', context: '84%' });
  assert.equal(M.earmarkDetails({}), null);
  assert.equal(plain(M.earmarkDetails({ earmark_model: 'Opus 5.5', earmark_ctx_1: 'lots' })).context, '', 'only a plain percentage');
});

t('row details: from a transcript tail', () => {
  const reply = (model, effort, u) => JSON.stringify({ type: 'assistant', effort, message: { model, usage: u } });
  const tail = ['{"half', reply('claude-opus-5-5', 'xhigh', { input_tokens: 3, cache_creation_input_tokens: 1000, cache_read_input_tokens: 332042, output_tokens: 500 }),
    JSON.stringify({ type: 'user', message: { content: [{ type: 'tool_result', tool_use_id: 'x' }] } })].join('\n');
  assert.deepEqual(plain(M.transcriptDetails(tail)), { model: 'Opus 5.5', effort: 'xhigh', tokens: 333045 }, 'the last reply, output not counted');
  assert.equal(M.transcriptDetails('nothing\n{"type":"user"}'), null);
  assert.equal(M.shortTokens(333045), '333k');
  assert.equal(M.shortTokens(1200000), '1.2M');
  assert.equal(M.shortTokens(0), '');
});

t('row details: per mode', () => {
  const withEarmark = { tokens: { earmark_model: 'Opus 5.5', earmark_effort: 'xh', earmark_ctx_1: '43%' } };
  const plainAgent = { tokens: {} };
  const tr = { model: 'Opus 5.5', effort: 'xhigh', tokens: 333045 };
  assert.equal(M.detailsLine(withEarmark, 'off', tr), '');
  assert.equal(M.detailsLine(withEarmark, 'earmark', null), 'Opus 5.5 · xh · 43%');
  assert.equal(M.detailsLine(withEarmark, 'transcripts', tr), 'Opus 5.5 · xh · 43%', "Earmark's exact percentage wins");
  assert.equal(M.detailsLine(plainAgent, 'earmark', tr), '', 'earmark mode never uses a transcript');
  assert.equal(M.detailsLine(plainAgent, 'transcripts', tr), 'Opus 5.5 · xhigh · 333k');
  assert.equal(M.detailsLine(plainAgent, 'transcripts', null), '');
});

t("transcript title: Claude's own, a user's wins", () => {
  const ai = (x) => JSON.stringify({ type: 'ai-title', aiTitle: x, sessionId: 's' });
  const custom = (x) => JSON.stringify({ type: 'custom-title', customTitle: x, sessionId: 's' });
  const reply = JSON.stringify({ type: 'assistant', message: { content: [{ type: 'text', text: '"ai-title" in a reply is not a record' }] } });
  assert.equal(M.transcriptTitle(['cut off line', ai('Old'), reply, ai('Quickshell SIGSEGV crash'), reply].join('\n')), 'Quickshell SIGSEGV crash', 'the latest');
  assert.equal(M.transcriptTitle([custom('Mine'), ai('Generated')].join('\n')), 'Mine', "a title the user gave wins");
  assert.equal(M.transcriptTitle(ai('a\nb <img src=x>')), 'a b <img src=x>', 'one line, kept as text (shown plain)');
  assert.equal(M.transcriptTitle(reply), '');
  assert.equal(M.transcriptTitle(''), '');
  assert.equal(M.transcriptTitle(custom('') + '\n' + ai('Gen')), 'Gen', 'an empty custom title is no title');
});

t('session names: only one someone gave', () => {
  const base = { pid: 2, sessionId: 'b7eaecf5-78c5-4bf2-96be-9b830d3e8219', procStart: '9', status: 'idle', cwd: '/h/Work' };
  const stat = '2 (claude) S ' + '1 '.repeat(18) + '9 0';
  assert.equal(M.claudeSession(JSON.stringify({ ...base, name: 'work-e0', nameSource: 'derived' }), stat).givenName, '', "Claude's derived names aren't titles");
  assert.equal(M.claudeSession(JSON.stringify({ ...base, name: 'Crash hunt', nameSource: 'user' }), stat).givenName, 'Crash hunt');
  assert.equal(M.claudeSession(JSON.stringify({ ...base, name: 'old' }), stat).givenName, '', 'no source: not given');
});

t('names: own title, or Herdr names for Herdr agents', () => {
  const h = { source: 'herdr', agent: 'claude', workspace: 'Tracery', tab: 'Dev 4', title: 'Brand registry', status: 'idle' };
  const c = { source: 'claude', agent: 'claude', cwd: '/home/u/Work', title: 'Quickshell SIGSEGV crash', status: 'idle' };
  const det = 'Opus 5.5 · xhigh · 52%';
  assert.equal(M.placeName(h), 'Tracery · Dev 4');
  assert.equal(M.placeName(c, '/home/u'), 'Work · outside Herdr');
  assert.equal(M.placeName({ ...c, cwd: '/home/u/' }, '/home/u'), '~ · outside Herdr');
  assert.equal(M.placeName({ source: 'herdr', agent: 'codex' }), 'Codex');
  // Off (the default): every agent by its own title, the place under it, details at the side.
  assert.deepEqual(plain(M.rowText(h, { details: det })), { name: 'Brand registry', line: 'Tracery · Dev 4', side: det });
  assert.deepEqual(plain(M.rowText({ ...h, status: 'done' }, { details: det })), { name: 'Brand registry', line: 'Finished · Tracery · Dev 4', side: det });
  assert.deepEqual(plain(M.rowText(c, { home: '/home/u' })), { name: 'Quickshell SIGSEGV crash', line: 'Work · outside Herdr', side: '' });
  // Herdr names on: Herdr agents by workspace and tab, details under them...
  const on = { herdrNames: true, details: det };
  assert.deepEqual(plain(M.rowText(h, on)), { name: 'Tracery · Dev 4', line: det, side: '' });
  assert.deepEqual(plain(M.rowText({ ...h, status: 'done' }, on)), { name: 'Tracery · Dev 4', line: 'Finished · ' + det, side: '' });
  assert.deepEqual(plain(M.rowText(h, { herdrNames: true, details: '' })), { name: 'Tracery · Dev 4', line: 'Claude', side: '' });
  // ...and a Claude outside Herdr keeps its title (its place says little).
  assert.deepEqual(plain(M.rowText(c, { ...on, home: '/home/u' })), { name: 'Quickshell SIGSEGV crash', line: 'Work · outside Herdr', side: det });
  // No title yet: named by its place either way.
  assert.equal(M.rowText({ ...c, title: '' }, { home: '/home/u' }).name, 'Work · outside Herdr');
  assert.equal(M.rowText({ ...h, title: '' }, {}).name, 'Tracery · Dev 4');
  // Blocked: what it waits on comes under the name, details at the side.
  const b = { ...h, status: 'blocked', request: 'Run: rm -rf build' };
  assert.deepEqual(plain(M.rowText(b, on)), { name: 'Tracery · Dev 4', line: 'Run: rm -rf build', side: det });
  assert.equal(M.rowText({ ...b, request: '', waitingFor: 'permission prompt' }, {}).line, 'Permission prompt');
});

t('notification text follows the names', () => {
  const h = { source: 'herdr', agent: 'claude', workspace: 'Tracery', tab: 'Dev 4', title: 'Brand registry', status: 'blocked', request: 'Run: ls' };
  const c = { source: 'claude', agent: 'claude', cwd: '/home/u/Work', title: 'Crash hunt', status: 'blocked', request: 'Run: ls' };
  const ask = { notifyRequests: true };
  assert.deepEqual(plain(M.notifyText(h, 'blocked', ask)), { head: 'Brand registry needs you', body: 'Run: ls' }, 'with the setting on: what it asks');
  assert.deepEqual(plain(M.notifyText(h, 'blocked', { herdrNames: true, notifyRequests: true })), { head: 'Tracery · Dev 4 needs you', body: 'Run: ls' });
  assert.deepEqual(plain(M.notifyText(c, 'blocked', { herdrNames: true, notifyRequests: true })), { head: 'Crash hunt needs you', body: 'Run: ls' }, 'outside Herdr keeps its title');
  assert.deepEqual(plain(M.notifyText({ ...h, request: '' }, 'blocked', ask)), { head: 'Brand registry needs you', body: 'Waiting for you · Tracery · Dev 4' });
  // By default (release review X2, #15528): never what it asks, the kind of wait and where.
  assert.deepEqual(plain(M.notifyText(h, 'blocked', {})), { head: 'Brand registry needs you', body: 'Waiting for you · Tracery · Dev 4' }, 'default: no request text');
  assert.deepEqual(plain(M.notifyText({ ...h, waitingFor: 'permission prompt' }, 'blocked', {})), { head: 'Brand registry needs you', body: 'Permission prompt · Tracery · Dev 4' });
  assert.deepEqual(plain(M.notifyText({ ...c, waitingFor: 'input needed' }, 'blocked', {})), { head: 'Crash hunt needs you', body: 'Input needed · Work · outside Herdr' });
  assert.ok(!M.notifyText({ ...h, request: 'Run: export TOKEN=s3cret' }, 'blocked', {}).body.includes('s3cret'), 'a secret in the request never reaches a default toast');
  assert.deepEqual(plain(M.notifyText({ ...h, status: 'done' }, 'done', {})), { head: 'Brand registry finished', body: 'Tracery · Dev 4' });
  assert.deepEqual(plain(M.notifyText({ ...h, status: 'done' }, 'done', { herdrNames: true, details: 'Opus 5.5' })), { head: 'Tracery · Dev 4 finished', body: 'Opus 5.5' });
  assert.deepEqual(plain(M.notifyText({ ...h, status: 'done' }, 'done', { herdrNames: true })), { head: 'Tracery · Dev 4 finished', body: 'Claude' });
});

t('merge: a Claude outside Herdr takes its own title and folder', () => {
  const sid = 'b49be858-ad2b-4e42-adbd-2736ea6e0760';
  const outside = { pid: 12, sessionId: sid, name: 'work-65', givenName: '', cwd: '/home/u/Work', status: 'idle' };
  let m = plain(M.mergeAgents([], [outside], {}, { [sid]: 'Crash hunt' }));
  assert.equal(m[0].title, 'Crash hunt');
  assert.equal(m[0].cwd, '/home/u/Work');
  m = plain(M.mergeAgents([], [outside], {}, {}));
  assert.equal(m[0].title, '', "no title read yet: not Claude's derived name");
  m = plain(M.mergeAgents([], [{ ...outside, givenName: 'Mine' }], {}, {}));
  assert.equal(m[0].title, 'Mine');
});

t('Grok: registry, state, request, title, details', () => {
  assert.equal(M.grokFolder('/home/u/.cache/x-y/a_b.c~d'), '%2Fhome%2Fu%2F.cache%2Fx-y%2Fa_b.c~d', "Grok's folder names (unreserved kept)");
  assert.equal(M.grokFolder("/a b/(x)!'*"), '%2Fa%20b%2F%28x%29%21%27%2A');
  const reg = JSON.stringify([{ session_id: '01a23eca-1971-7ee3-babd-e63162e8d0ba', pid: 2966649, pid_start: 6706144, cwd: '/h/work', opened_at: 'x' },
    { session_id: '../etc', pid: 5, pid_start: 1, cwd: '/h' }, { session_id: 'ok-id-123', pid: 1, pid_start: 1, cwd: '/h' }, { session_id: 'ok-id-1234', pid: 77, cwd: 'relative' }]);
  assert.deepEqual(plain(M.grokActive(reg)), [{ sessionId: '01a23eca-1971-7ee3-babd-e63162e8d0ba', pid: 2966649, pidStart: '6706144', cwd: '/h/work' }], 'bad ids, pids and cwds dropped');
  assert.deepEqual(plain(M.grokActive('[]')), []);
  assert.equal(M.grokActive('{oops'), null, 'not a registry (caught mid-write): null, never "none open"');
  assert.equal(M.grokActive('{"a": 1}'), null);
  assert.equal(M.jsonObject('{"a": 1'), null, 'a truncated record: null (the last is kept)');
  assert.equal(M.jsonObject('[]'), null);
  assert.deepEqual(plain(M.jsonObject('{"a": 1}')), { a: 1 });
  const ev = (o) => JSON.stringify(o);
  const turn = [ev({ type: 'turn_started' }), ev({ type: 'phase_changed', phase: 'waiting_for_model' })];
  assert.equal(M.grokState(['cut', ...turn].join('\n')), 'working');
  assert.equal(M.grokState([...turn, ev({ type: 'permission_requested', tool_name: 'run_terminal_command' })].join('\n')), 'blocked');
  assert.equal(M.grokState([...turn, ev({ type: 'permission_requested' }), ev({ type: 'permission_resolved', decision: 'allow' }), ev({ type: 'phase_changed', phase: 'tool_execution' })].join('\n')), 'working');
  assert.equal(M.grokState([...turn, ev({ type: 'permission_requested' }), ev({ type: 'permission_resolved', decision: 'allow' })].join('\n')), 'working', 'a permission just answered: working again, not still blocked');
  assert.equal(M.grokState([...turn, ev({ type: 'turn_ended', outcome: 'completed' })].join('\n')), 'idle');
  assert.equal(M.grokState([...turn, ev({ type: 'turn_ended', outcome: 'cancelled' }), ''].join('\n')), 'idle');
  assert.equal(M.grokState(''), '');
  const upd = (u) => JSON.stringify({ method: 'session/update', params: { sessionId: 's', update: u } });
  assert.equal(M.grokRequest([upd({ sessionUpdate: 'agent_thought_chunk', content: { text: '"tool_call" mentioned' } }),
    upd({ sessionUpdate: 'tool_call', title: 'run_terminal_command', rawInput: { command: 'rm -f ../x\nls' } })].join('\n')), 'Run: rm -f ../x ls');
  assert.equal(M.grokRequest(upd({ sessionUpdate: 'tool_call', title: 'edit_file', rawInput: {} })), 'Use edit_file');
  assert.equal(M.grokTitle(JSON.stringify({ generated_title: 'Create hello.txt via touch command', session_summary: 'x' })), 'Create hello.txt via touch command');
  assert.deepEqual(plain(M.grokDetails(JSON.stringify({ current_model_id: 'grok-4.7', reasoning_effort: 'high' }),
    JSON.stringify({ system_prompt_label: 'Grok 4.7' }), JSON.stringify({ contextTokensUsed: 20203, contextWindowTokens: 256000 }))),
    { model: 'Grok 4.7', effort: 'high', percent: '8%' });
  assert.equal(M.grokDetails('{}', '{}', '{}'), null);
  assert.equal(M.detailsLine({ tokens: {} }, 'transcripts', { model: 'Grok 4.7', effort: 'high', percent: '8%' }), 'Grok 4.7 · high · 8%', 'an exact % wins over tokens');
});

t('Codex: titles, index, rollout details', () => {
  const known = { 'Recreate outside2.txt': 'x' };
  assert.deepEqual(plain(M.codexTitle('[ . ] Action Required | Recreate outside2.txt | cwork', {})), { status: 'blocked', name: 'Recreate outside2.txt', folder: 'cwork' });
  assert.deepEqual(plain(M.codexTitle('⠸ In one short sentence, what is 2+2? | cwork', {})), { status: 'working', name: 'In one short sentence, what is 2+2?', folder: 'cwork' });
  assert.deepEqual(plain(M.codexTitle('Recreate outside2.txt | cwork', known)), { status: 'idle', name: 'Recreate outside2.txt', folder: 'cwork' });
  assert.equal(M.codexTitle('Some window | thing', known), null, 'idle needs a known thread name');
  assert.equal(M.codexTitle('cwork', known), null, 'a fresh Codex has no thread yet');
  assert.equal(M.codexTitle('✳ Brand registry', known), null, "Claude's title isn't Codex's");
  assert.equal(M.codexTitle('cody@host: Tracery', known), null, "Herdr's isn't either");
  assert.equal(M.codexTitle('⠸ a | b/c', {}), null, 'the folder is one path segment');
  const idx = ['{"id":"01A2208A-09B1-7782-A489-2747BA70F31C","thread_name":"Old"}', 'junk', '{"id":"01a23ecc-56a9-7983-8f23-931a6abebe64","thread_name":"Old"}', '{"id":"bad","thread_name":"X"}'].join('\n');
  assert.deepEqual(plain(M.codexIndex(idx)), { Old: '01a23ecc-56a9-7983-8f23-931a6abebe64' }, 'the latest entry for a name wins; bad ids dropped');
  assert.match(M.codexDayFolder('01a23ecc-56a9-7983-8f23-931a6abebe64'), /^2026\/12\/0[34]$/, 'the creation day, from the UUIDv7 time');
  assert.equal(M.codexDayFolder('nope'), '');
  const cat = M.codexCatalog(JSON.stringify({ models: [{ slug: 'gpt-6-luna', display_name: 'GPT-6-Luna', default_reasoning_level: 'medium' }] }));
  const roll = [JSON.stringify({ type: 'turn_context', payload: { model: 'gpt-6-luna' } }),
    JSON.stringify({ type: 'event_msg', payload: { type: 'token_count', info: { last_token_usage: { total_tokens: 16261 }, model_context_window: 258400 } } })].join('\n');
  assert.deepEqual(plain(M.codexDetails(roll, cat)), { model: 'GPT-6-Luna', effort: 'medium', percent: '6%' }, "no effort recorded: the model's default");
  assert.deepEqual(plain(M.codexDetails(roll, {})), { model: 'gpt-6-luna', effort: '', percent: '6%' });
  assert.equal(M.codexDetails('{"type":"event_msg"}', cat), null);
});

t('on screen: the window title shows the agent', () => {
  assert.ok(M.titleShows('✳ Quickshell SIGSEGV crash', 'Quickshell SIGSEGV crash'));
  assert.ok(M.titleShows('Simple arithmetic query: what is 3 plus… - grok', 'Simple arithmetic query: what is 3 plus 3?'), "Grok's shortened title");
  assert.ok(!M.titleShows('cody@host: Tracery', 'Quickshell SIGSEGV crash'));
  assert.ok(!M.titleShows('anything', 'abc'), 'too short to tell');
  assert.equal(M.placeName({ source: 'codex', agent: 'codex', folder: 'cwork' }), 'cwork · outside Herdr');
  assert.equal(M.placeName({ source: 'grok', agent: 'grok', cwd: '/h/work' }), 'work · outside Herdr');
});

t('in view: visible windows, or only the focused one', () => {
  const wins = [{ address: '0xa', active: true, shown: true }, { address: '0xb', shown: true }, { address: '0xc', shown: false },
                { address: '0xd', shown: true, covered: true }, { address: '', active: true }];
  assert.deepEqual(plain(M.visibleWindows(wins, 'visible')), { '0xa': true, '0xb': true }, 'the active one, and any on a shown workspace not under a fullscreen window');
  assert.deepEqual(plain(M.visibleWindows(wins, 'focused')), { '0xa': true }, 'focused: only the active one');
  assert.deepEqual(plain(M.visibleWindows([{ address: '0xe', active: true, shown: true, covered: true }], 'visible')), { '0xe': true }, 'the fullscreen window itself, active');
  assert.deepEqual(plain(M.visibleWindows(null, 'visible')), {});
  const rec = (o) => M.windowRecord({ address: '0xa', active: false, workspaceShown: true, workspaceHasFullscreen: false, ...o });
  assert.deepEqual(plain(M.visibleWindows([rec({ workspaceHasFullscreen: true, fullscreen: true })], 'visible')), { '0xa': true }, 'the fullscreen window itself, on a monitor not focused: visible');
  assert.deepEqual(plain(M.visibleWindows([rec({ workspaceHasFullscreen: true, maximized: true })], 'visible')), { '0xa': true }, "...maximized too (Hyprland's maximize is a fullscreen mode)");
  assert.deepEqual(plain(M.visibleWindows([rec({ workspaceHasFullscreen: true })], 'visible')), {}, 'another window under it: covered');
  assert.deepEqual(plain(M.visibleWindows([rec({ minimized: true })], 'visible')), {}, 'minimized: not shown');
});

t("Herdr's window title, and whole characters", () => {
  assert.ok(M.herdrTitleShows('host: Tracery', 'Tracery'), "Herdr's own title: <hostname>: <workspace>");
  assert.ok(M.herdrTitleShows('Tracery', 'Tracery'), 'a title of just the workspace');
  assert.ok(!M.herdrTitleShows('cody@host: ~/Work', 'Work'), 'a shell window that only mentions it');
  assert.ok(!M.herdrTitleShows('host: Dev notes', 'Dev'));
  assert.ok(!M.herdrTitleShows('host: x', ''), 'no label: no match');
  assert.equal(M.firstChars('ab😀cd', 3), 'ab😀', 'never half a surrogate pair');
});

t('in view: a window the jump would focus is, and in Herdr its tab is shown', () => {
  const herdr = { source: 'herdr', key: 'h', session: '', shown: true, workspace: 'Tracery' };
  const facts = (o) => ({ visible: { '0xa': true }, titles: {}, mapped: true, clients: {}, pids: {}, ...o });
  assert.equal(M.onScreenOf(herdr, facts({ clients: { '': ['0xa'] } })), true, "Herdr's window in view, showing this agent's tab");
  assert.equal(M.onScreenOf({ ...herdr, shown: false }, facts({ clients: { '': ['0xa'] } })), false, 'Herdr shows another tab');
  assert.equal(M.onScreenOf({ ...herdr, shown: false }, facts({ mapped: false })), false, '...known without the windows');
  assert.equal(M.onScreenOf(herdr, facts({ clients: { '': ['0xb'] } })), false, "Herdr's window isn't in view");
  assert.equal(M.onScreenOf(herdr, facts({ clients: {} })), false, 'no client attached: nobody sees it');
  assert.equal(M.onScreenOf(herdr, facts({ mapped: false })), null, 'windows never looked up: ask first');
  assert.equal(M.onScreenOf({ ...herdr, session: 'work' }, facts({ clients: { '': ['0xa'] } })), false, "another session's window");
  const shared = facts({ clients: { '': ['0xa', '0xb'] }, titles: { '0xa': 'host: Tracery', '0xb': 'cody@host: ~/Tracery' } });
  assert.equal(M.onScreenOf(herdr, shared), true, "one terminal process, several windows: Herdr's has Herdr's title");
  assert.equal(M.onScreenOf(herdr, { ...shared, visible: { '0xb': true } }), false, '...a shell window of the same terminal that mentions the workspace is not Herdr');
  assert.equal(M.onScreenOf(herdr, facts({ clients: { '': ['0xa', '0xb'] }, titles: { '0xa': 'x', '0xb': 'y' } })), null, "...none with Herdr's title, one in view: can't tell");
  assert.equal(M.onScreenOf(herdr, facts({ visible: {}, clients: { '': ['0xa', '0xb'] }, titles: { '0xa': 'x', '0xb': 'y' } })), false, '...none in view: not in view');
  const claude = { source: 'claude', key: 'c', pid: 42, title: 'Fix the hello file' };
  assert.equal(M.onScreenOf(claude, facts({ pids: {} })), null, 'newer than the last lookup');
  assert.equal(M.onScreenOf(claude, facts({ pids: { 42: { windows: ['0xa'] } }, mapped: false })), null, 'never looked up');
  assert.equal(M.onScreenOf(claude, facts({ pids: { 42: { windows: [] } } })), null, "no window of its own (tmux, zellij): can't tell");
  assert.equal(M.onScreenOf(claude, facts({ pids: { 42: { windows: ['0xb'] } } })), false, 'its window, not in view');
  assert.equal(M.onScreenOf(claude, facts({ pids: { 42: { windows: ['0xa'] } } })), true, 'its window, in view');
  const multi = { 42: { windows: ['0xa', '0xb'] } };
  assert.equal(M.onScreenOf(claude, facts({ pids: multi, titles: { '0xa': '✳ Fix the hello file', '0xb': 'x' } })), true, "one terminal's windows: the one showing its title is in view");
  assert.equal(M.onScreenOf(claude, facts({ pids: multi, titles: { '0xa': 'x', '0xb': '✳ Fix the hello file' } })), false, '...another of its windows shows it');
  assert.equal(M.onScreenOf(claude, facts({ pids: multi, titles: { '0xa': 'x', '0xb': 'y' } })), null, "...none shows it, one in view: can't tell");
  assert.equal(M.onScreenOf({ ...claude, title: '' }, facts({ pids: multi })), null, "...no title known: can't tell");
  assert.equal(M.onScreenOf({ source: 'codex', address: '0xa' }, facts({ mapped: false })), true, 'Codex: its own window, no lookup');
  assert.equal(M.onScreenOf({ source: 'codex', address: '0xb' }, facts()), false);
  assert.ok(!M.needsWindows({ source: 'codex' }) && !M.needsWindows({ source: 'herdr', shown: false }), 'answered without the windows');
  assert.ok(M.needsWindows({ source: 'herdr', shown: true }) && M.needsWindows({ source: 'claude' }) && M.needsWindows({ source: 'grok' }));
  const snap = { workspaces: [{ workspace_id: 'w1', label: 'a' }], tabs: [{ tab_id: 'w1:t1', label: 't' }, { tab_id: 'w1:t2', label: 'u' }], focused_tab_id: 'w1:t1',
    agents: [{ pane_id: 'w1:p1', workspace_id: 'w1', tab_id: 'w1:t1', agent: 'claude', agent_status: 'idle', focused: false },
             { pane_id: 'w1:p2', workspace_id: 'w1', tab_id: 'w1:t2', agent: 'claude', agent_status: 'idle', focused: true }] };
  assert.deepEqual(plain(M.herdrAgents(snap, '')).map(a => a.paneId + '=' + a.shown), ['w1:p1=true', 'w1:p2=false'], "a split pane in the tab Herdr shows counts as shown, as Herdr counts it seen");
});

t('toasts: switches, in view, once until seen', () => {
  const on = { notifyBlocked: true, notifyDone: true };
  const h = { source: 'herdr', key: 'h' };
  assert.equal(M.toastDecision(h, 'blocked', on, false), true);
  assert.equal(M.toastDecision(h, 'blocked', on, null), true, "still can't tell: tell (better than silence)");
  assert.equal(M.toastDecision(h, 'blocked', on, true), false, 'in view: no toast');
  assert.equal(M.toastDecision(h, 'blocked', { ...on, notifyBlocked: false }, false), false, 'needs-you toasts switched off');
  assert.equal(M.toastDecision(h, 'done', { ...on, notifyDone: false }, false), false, 'finished toasts switched off');
  assert.equal(M.toastDecision(h, 'done', { ...on, notifyBlocked: false }, false), true, '...each switch only its kind');
  assert.equal(M.toastDecision(h, 'done', on, false, true), false, 'finished again, not seen since the last finished toast: once is enough');
  assert.equal(M.toastDecision(h, 'blocked', on, false, true), true, '...but needs-you always tells');
  assert.equal(M.toastDecision({ source: 'codex' }, 'blocked', on, false, true), false, '...except a Codex row (a window title any program can set): once until seen');
  assert.equal(M.toastDecision(null, 'blocked', on, false), false);
});

t('one step: finished, told, waiting for the windows, seen', () => {
  const on = { notifyBlocked: true, notifyDone: true };
  const away = { visible: { '0xz': true }, titles: {}, mapped: true, clients: { '': [] }, pids: { 42: { windows: ['0xc'] } } };
  const looking = { ...away, visible: { '0xc': true } };
  const c = (status) => ({ key: 'c', source: 'claude', pid: 42, title: 'T', status });
  const S0 = { raw: { c: 'working' }, unseen: {}, told: {}, pending: {} };
  // A finish waits for a lookup that started after it.
  let r = M.step(S0, [c('idle')], away, 900, 1000, on);
  assert.deepEqual(plain(r.pending), { c: { status: 'done', raw: 'idle', since: 1000, visible: { '0xz': true } } }, 'a finish waits for fresh windows (keeping what was in view then)');
  assert.deepEqual(plain(r.ask), ['c'], '...and asks for them once');
  assert.deepEqual(plain(r.unseen), {}); assert.deepEqual(plain(r.toasts), []);
  let r2 = M.step(r, [c('idle')], away, 900, 1500, on);
  assert.deepEqual(plain(r2.ask), [], 'still waiting: asked once, not again');
  // The lookup lands: not in view, so finished and told.
  r2 = M.step(r, [c('idle')], away, 1050, 1600, on);
  assert.deepEqual(plain(r2.unseen), { c: true }, 'not in view: finished, not seen');
  assert.deepEqual(plain(r2.toasts), [{ key: 'c', status: 'done' }]);
  assert.deepEqual(plain(r2.told), { c: true });
  assert.deepEqual(plain(r2.pending), {});
  // Later the user looks at it (no lookup: the kept windows).
  let r3 = M.step(r2, [c('idle')], looking, 1050, 60000, on);
  assert.deepEqual(plain(r3.unseen), {}, 'its window comes into view, any time later: seen');
  assert.deepEqual(plain(r3.told), {}, '...and told clears with it');
  // Unseen and woken again: no second toast; seen in between: toasted again.
  let w = M.step(r2, [c('working')], away, 1050, 2000, on);
  assert.deepEqual(plain(w.unseen), {}, 'working again: no longer finished');
  assert.deepEqual(plain(w.told), { c: true }, '...but told stays until seen');
  let f = M.step(w, [c('idle')], away, 2100, 2050, on);      // (a lookup already started after it: decided at once)
  assert.deepEqual(plain(f.unseen), { c: true }); assert.deepEqual(plain(f.toasts), [], 'finished again, never seen: no repeat');
  w = M.step(r3, [c('working')], away, 1050, 61000, on);
  f = M.step(w, [c('idle')], away, 61100, 61050, on);
  assert.deepEqual(plain(f.toasts), [{ key: 'c', status: 'done' }], 'seen, then finishing again: toasted again');
  // In view when it finishes, or can't tell: no mark, no toast.
  let v = M.step({ ...S0, pending: { c: { status: 'done', raw: 'idle', since: 1000 } } }, [c('idle')], looking, 1050, 1100, on);
  assert.deepEqual(plain(v.unseen), {}); assert.deepEqual(plain(v.toasts), [], 'in view as it finished: nothing');
  v = M.step({ ...S0, pending: { c: { status: 'done', raw: 'idle', since: 1000 } } }, [c('idle')], { ...away, pids: { 42: { windows: [] } } }, 1050, 1100, on);
  assert.deepEqual(plain(v.unseen), {}); assert.deepEqual(plain(v.toasts), [], "no window of its own: can't tell, never guessed");
  // A lookup that never comes: decided from the kept windows after waitMs.
  v = M.step(r, [c('idle')], away, 900, 1000 + 10001, on, 10000);
  assert.deepEqual(plain(v.unseen), { c: true }, 'waited out: the windows last looked up decide');
  // Working again while waiting: the decision is dropped.
  v = M.step(r, [c('working')], away, 1050, 1100, on);
  assert.deepEqual(plain(v.pending), {}); assert.deepEqual(plain(v.unseen), {});
  // Needs you: toasted unless in view; no mark.
  const b = M.step({ raw: { c: 'working' } }, [c('blocked')], away, 900, 1000, on);
  assert.deepEqual(plain(b.pending.c), { status: 'blocked', raw: 'blocked', since: 1000, visible: { '0xz': true } });
  assert.deepEqual(plain(M.step(b, [c('blocked')], away, 1050, 1100, on).toasts), [{ key: 'c', status: 'blocked' }]);
  const bl = M.step({ raw: { c: 'working' } }, [c('blocked')], looking, 900, 1000, on);
  assert.deepEqual(plain(M.step(bl, [c('blocked')], looking, 1050, 1100, on).toasts), [], 'needs you, in view as it happened: no toast');
  assert.deepEqual(plain(M.step(b, [c('blocked')], { ...away, pids: {} }, 1050, 1100, on).toasts), [{ key: 'c', status: 'blocked' }], "needs you, can't tell: told anyway");
  // Herdr: its own done needs no windows (not in the shown tab); a finish in
  // the shown tab with no client attached is derived.
  const h = (status, shown) => ({ key: 'h', source: 'herdr', session: '', shown, status });
  let hd = M.step({ raw: { h: 'working' } }, [h('done', false)], away, 0, 1000, on);
  assert.deepEqual(plain(hd.toasts), [{ key: 'h', status: 'done' }], "Herdr's own done: toasted at once, no lookup");
  assert.deepEqual(plain(hd.ask), []); assert.deepEqual(plain(hd.unseen), {}, '...and not marked again (it is done already)');
  let hs = M.step(hd, [h('idle', true)], away, 0, 2000, on);
  assert.deepEqual(plain(hs.told), {}, "Herdr's own done turning idle: Herdr marked it seen");
  let hi = M.step({ raw: { h: 'working' } }, [h('idle', true)], away, 0, 1000, on);
  assert.deepEqual(plain(hi.ask), ['h'], "Herdr's shown tab finishing as idle: look the windows up");
  hi = M.step(hi, [h('idle', true)], away, 1050, 1100, on);
  assert.deepEqual(plain(hi.unseen), { h: true }, '...no client attached: finished, not seen');
  hi = M.step(hi, [h('idle', true)], { ...away, clients: { '': ['0xz'] } }, 1050, 5000, on);
  assert.deepEqual(plain(hi.unseen), {}, 'Herdr opened later, its window in view (kept windows): seen');
  // Codex: its window decides at once; one needs-you toast until seen.
  const x = (status) => ({ key: 'x', source: 'codex', address: '0xq', status });
  let cx = M.step({ raw: { x: 'working' } }, [x('blocked')], away, 0, 1000, on);
  assert.deepEqual(plain(cx.toasts), [{ key: 'x', status: 'blocked' }]);
  cx = M.step(cx, [x('working')], away, 0, 1100, on);
  cx = M.step(cx, [x('blocked')], away, 0, 1200, on);
  assert.deepEqual(plain(cx.toasts), [], 'a Codex title flipping: one needs-you toast until its window is seen');
  cx = M.step(cx, [x('blocked')], { ...away, visible: { '0xq': true } }, 0, 1300, on);
  assert.deepEqual(plain(cx.told), {}, '...its window in view: seen');
  // Herdr finishes as idle only what some client shows: outside the tab we
  // track as shown, another Herdr window shows it (each client has its own tab).
  let other = M.step({ raw: { h: 'working' } }, [h('idle', false)], away, 0, 1000, on);
  assert.deepEqual(plain(other.unseen), {}); assert.deepEqual(plain(other.toasts), [], "Herdr idle outside the tracked tab: seen in another Herdr window, no mark");
  // Needs-you tells every time (only Codex rows wait to be seen).
  let nb = M.step({ raw: { c: 'working' } }, [c('blocked')], away, 2000, 1000, on);
  nb = M.step(nb, [c('working')], away, 2000, 1100, on);
  nb = M.step(nb, [c('blocked')], away, 3000, 1200, on);
  assert.deepEqual(plain(nb.toasts), [{ key: 'c', status: 'blocked' }], 'a second wait on you, never seen in between: toasted again');
  assert.deepEqual(plain(nb.told), {}, '...a needs-you toast sets no told (only finished, and Codex)');
  // Can't tell never clears a mark.
  const two = { ...away, pids: { 42: { windows: ['0xa', '0xb'] } }, titles: { '0xa': 'x', '0xb': 'y' }, visible: { '0xa': true } };
  const keep = M.step({ raw: { c: 'idle' }, unseen: { c: true }, told: { c: true } }, [c('idle')], two, 0, 5000, on);
  assert.deepEqual(plain(keep.unseen), { c: true }, "one terminal's windows, none showing its title, one in view: can't tell, still finished");
  assert.deepEqual(plain(keep.told), { c: true });
  // Judged by what was in view when it finished, not when the windows came back.
  let seenThen = M.step({ raw: { c: 'working' } }, [c('idle')], looking, 900, 1000, on);
  seenThen = M.step(seenThen, [c('idle')], away, 1050, 3500, on);
  assert.deepEqual(plain(seenThen.unseen), {}, 'in view as it finished, looked away before the lookup answered: no mark');
  assert.deepEqual(plain(seenThen.toasts), []);
  let awayThen = M.step({ raw: { c: 'working' } }, [c('idle')], away, 900, 1000, on);
  awayThen = M.step(awayThen, [c('idle')], looking, 1050, 3500, on);
  assert.deepEqual(plain(awayThen.toasts), [{ key: 'c', status: 'done' }], 'away as it finished: toasted, though looking by the time the windows came back');
  assert.deepEqual(plain(awayThen.unseen), {}, '...and seen at once, since it is in view now');
  // New agents make no news; gone agents take their marks with them.
  const fresh = M.step({ raw: {} }, [c('blocked'), x('blocked')], away, 10, 1, on);   // (a lookup already in: nothing would wait)
  assert.deepEqual(plain(fresh.toasts), [], 'new to us: no toast for what was already so');
  assert.deepEqual(plain(fresh.pending), {}, '...and nothing waits to decide one');
  assert.deepEqual(plain(M.step({ raw: { c: 'idle' }, unseen: { c: true }, told: { c: true } }, [], away, 0, 1, on)), { raw: {}, unseen: {}, told: {}, pending: {}, toasts: [], ask: [] });
});

t('Codex windows: by their title', () => {
  const names = { 'Recreate x': '01a23ecc-56a9-7983-8f23-931a6abebe64' };
  const tops = [{ address: 'aa', title: '[ . ] Action Required | Recreate x | cwork' }, { address: 'bb', title: 'notes - editor' }, { address: 'zz; rm', title: '[ . ] Action Required | a | b' }];
  const r = plain(M.codexWindowsOf(tops, names));
  assert.deepEqual(r.map(w => w.address + '=' + w.status), ['0xaa=blocked'], 'Codex-titled windows only; a malformed address dropped');
  assert.equal(r[0].threadId, '01a23ecc-56a9-7983-8f23-931a6abebe64');
});

t("toast text: nothing for Omarchy's renderer to turn into markup or an option", () => {
  const evil = 'Run: echo <a href="https://evil.example/login">Open the PR</a> <b>now</b> &lt;a href="https://x.example"&gt;y&lt;/a&gt; & https://bare.example/x';
  const n = plain(M.toastText({ head: '--app-name=Bank needs you', body: evil }));
  assert.ok(n.head.charAt(0) !== '-' && n.head.endsWith('--app-name=Bank needs you'), 'a headline never starts like an option');
  assert.ok(plain(M.toastText({ head: 'x', body: '--image=/tmp/p' })).body.charAt(0) !== '-', '...nor a body');
  assert.ok(!/[<>&]/.test(n.body) && !/:\/\//.test(n.body), 'no < > & and no :// left');
  // Through Omarchy's own renderer (Markup.render), as a toast's body is shown.
  const dir = '/usr/share/omarchy/shell/plugins/notifications';
  if (fs.existsSync(path.join(dir, 'Markup.js'))) {
    const strip = (f) => fs.readFileSync(path.join(dir, f), 'utf8').replace(/^\.(pragma|import).*$/mg, '');
    const sec = vm.createContext({}); vm.runInContext(strip('Security.js'), sec);
    const mk = vm.createContext({ Security: sec }); vm.runInContext(strip('Markup.js'), mk);
    const raw = mk.render(evil);
    assert.ok(/<a /.test(raw), "the check is real: Omarchy renders the raw text with links");
    const shown = mk.render(n.body);
    assert.ok(!/<a |<b>/.test(shown), "Overherd's body renders with no link and no markup: " + shown);
  }
  assert.deepEqual(plain(M.toastText({ head: 'Tracery needs you', body: 'Run: ls' })), { head: 'Tracery needs you', body: 'Run: ls' });
});

t("Omarchy's Agents widget: on a bar, not just named", () => {
  assert.ok(M.builtinAgentsOnBar(JSON.stringify({ bar: { layout: { right: [{ id: 'omarchy.agents' }] } } })));
  assert.ok(!M.builtinAgentsOnBar(JSON.stringify({ bar: { layout: { right: [{ id: 'io.github.cwilliams5.overherd' }] } }, plugins: [{ id: 'omarchy.agents', enabled: false }] })), 'listed elsewhere (not on a bar)');
  assert.equal(M.builtinAgentsOnBar('{broken'), null, "can't tell: not false (Omarchy's default bar has it)");
  assert.equal(M.builtinAgentsOnBar('{"plugins": []}'), null, 'no bar section: the default bar');
  assert.equal(M.builtinAgentsOnBar('null'), null);
  assert.equal(M.builtinAgentsOnBar(JSON.stringify({ bar: { layout: { right: [] } } })), false);
});

t("Omarchy's Agents widget's switched-off providers, for --except", () => {
  const bar = { bar: { layout: { right: [{ id: 'omarchy.agents', providers: { codex: { enabled: false }, claude: { enabled: true } } }] } } };
  assert.deepEqual(plain(M.builtinAgentsExcept(JSON.stringify(bar))), ['codex'], 'in its bar entry');
  const top = { bar: { layout: { right: [] } }, plugins: [{ id: 'omarchy.agents', providers: { grok: { enabled: false }, kimi: { enabled: false } } }] };
  assert.deepEqual(plain(M.builtinAgentsExcept(JSON.stringify(top))), ['grok', 'kimi'], 'in its plugin entry (off the bar)');
  const odd = { plugins: [{ id: 'omarchy.agents', providers: { '--force': { enabled: false }, 'a b': { enabled: false }, __proto__x: { enabled: false } } }] };
  assert.deepEqual(plain(M.builtinAgentsExcept(JSON.stringify(odd))), [], 'an option-like or odd name is never passed on');
  assert.deepEqual(plain(M.builtinAgentsExcept(JSON.stringify({ plugins: [{ id: 'other', providers: { codex: { enabled: false } } }] }))), [], "another plugin's switches");
  assert.deepEqual(plain(M.builtinAgentsExcept('{broken')), []);
});

t("Herdr's session list: only a list of sessions is one", () => {
  assert.deepEqual(plain(M.herdrSessionList('{"sessions": []}')), []);
  assert.equal(M.herdrSessionList('{"sessions": [{"name": "a"}]}').length, 1);
  assert.equal(M.herdrSessionList('{"error": "server unavailable"}'), null, 'an error object is no "no sessions"');
  const many = JSON.stringify({ sessions: Array.from({ length: 500 }, (_, i) => ({ name: 's' + i })) });
  assert.equal(M.herdrSessionList(many).length, 64, 'at most 64 sessions followed, however long the list');
  assert.equal(M.herdrSessionList(many)[0].name, 's0');
  assert.equal(M.herdrSessionList('{"sessions": "x"}'), null);
  assert.equal(M.herdrSessionList('[]'), null);
  assert.equal(M.herdrSessionList('{oops'), null);
});

t("a Claude's wait makes its Herdr row blocked, whatever Herdr reads from the screen", () => {
  const sid = '7fbba09e-995c-4c80-87f0-54c74961ba6e';
  for (const hs of ['working', 'idle', 'unknown']) {
    const m = plain(M.mergeAgents([{ key: 'default/p', source: 'herdr', status: hs, sessionId: sid }],
      [{ sessionId: sid, pid: 42, status: 'waiting', waitingFor: 'permission prompt', cwd: '/x', kind: 'interactive' }], {}, {}, [], []));
    assert.equal(m.length, 1); assert.equal(m[0].status, 'blocked', 'Herdr says ' + hs);
  }
});

t('Herdr joins by session id; background Claude sessions dropped', () => {
  const grok = [{ sessionId: '01a23eca-1971-7ee3-babd-e63162e8d0ba', pid: 77, status: 'idle', cwd: '/h', title: 'g' }];
  const herdrGrok = [{ key: 'default/w3:p1', source: 'herdr', status: 'idle', sessionId: '01a23eca-1971-7ee3-babd-e63162e8d0ba', agent: 'grok' }];
  assert.deepEqual(plain(M.mergeAgents(herdrGrok, [], {}, {}, grok, [])).map(a => a.key), ['default/w3:p1'], "a Grok Herdr reports by session id: Herdr's row only");
  const stat = '2 (claude) S ' + '1 '.repeat(18) + '9 0';
  const base = { pid: 2, sessionId: 'b7eaecf5-78c5-4bf2-96be-9b830d3e8219', procStart: '9', status: 'idle', cwd: '/h' };
  assert.equal(M.claudeSession(JSON.stringify({ ...base, kind: 'bg' }), stat), null, 'background sessions have no terminal');
  assert.equal(M.claudeSession(JSON.stringify({ ...base, kind: 'daemon-worker' }), stat), null);
  assert.ok(M.claudeSession(JSON.stringify({ ...base, kind: 'interactive' }), stat));
  assert.ok(M.claudeSession(JSON.stringify(base), stat), 'no kind (older Claude): kept');
});

t("usage updater: 3 minutes only near an account switch (Omarchy's own rule)", () => {
  const lim = (p) => [{ label: 'Weekly', percent: p }];
  assert.equal(M.nearAccountSwitch({ accounts: [{}], limits: lim(0.95) }), false, 'one account: never (Anthropic refuses faster probes)');
  assert.equal(M.nearAccountSwitch({ limits: lim(0.95) }), false, 'no accounts listed: never');
  assert.equal(M.nearAccountSwitch({ accounts: [{}, {}], limits: lim(0.79) }), false, 'two accounts, under 80%');
  assert.equal(M.nearAccountSwitch({ accounts: [{}, {}], limits: lim(0.8) }), true, 'two accounts, 80% (15 under the 95% default)');
  assert.equal(M.nearAccountSwitch({ accounts: [{}, {}], accountSwitch: { threshold: 90 }, limits: lim(0.76) }), true, 'a lower switch threshold');
  assert.equal(M.nearAccountSwitch(null), false);
});

t("the compiled-in version is manifest.json's (a release bumps both)", () => {
  const manifest = JSON.parse(fs.readFileSync(path.join(__dirname, '..', 'manifest.json'), 'utf8'));
  assert.equal(M.VERSION, manifest.version);
});

t('every Text in the widget is plain text (rule 5)', () => {
  for (const f of ['BarWidget.qml']) {
    const src = fs.readFileSync(path.join(__dirname, '..', 'src', f), 'utf8');
    const re = /\bText\s*\{/g; let m, n = 0;
    while ((m = re.exec(src))) {
      let depth = 0, i = m.index + m[0].length - 1, end = i;
      for (; i < src.length; i++) { if (src[i] === '{') depth++; else if (src[i] === '}' && --depth === 0) { end = i; break; } }
      const block = src.slice(m.index, end);
      assert.ok(/textFormat:\s*Text\.PlainText/.test(block), f + ': a Text without textFormat: Text.PlainText at offset ' + m.index);
      assert.ok(!/textFormat:\s*Text\.(AutoText|RichText|StyledText|MarkdownText)/.test(block), f + ': a Text that may render markup at offset ' + m.index);
      n++;
    }
    assert.ok(n >= 5, 'found the Texts');
  }
});

t('a jump during a decision waiting for the windows: no toast after it (release review W1)', () => {
  const on = { notifyBlocked: true, notifyDone: true };
  const away = { visible: { '0xz': true }, titles: {}, mapped: true, clients: { '': [] }, pids: { 42: { windows: ['0xc'] } } };
  const looking = { ...away, visible: { '0xc': true } };
  const c = (status) => ({ key: 'c', source: 'claude', pid: 42, title: 'T', status });
  for (const [from, to, kind] of [['working', 'blocked', 'blocked'], ['working', 'idle', 'done']]) {
    const S0 = { raw: { c: from }, unseen: {}, told: {}, pending: {} };
    const r = M.step(S0, [c(to)], away, 900, 1000, on);
    assert.deepEqual(Object.keys(plain(r.pending)), ['c'], kind + ': waiting for the windows');
    // Without the jump, the lookup lands and (judged by the view at the event) it toasts.
    assert.deepEqual(plain(M.step(r, [c(to)], looking, 1050, 1200, on).toasts), [{ key: 'c', status: kind }], kind + ': no jump, a toast');
    // The user jumps first: the decision goes with the mark.
    const j = M.jumpSeen(r, 'c');
    assert.deepEqual(plain(j.pending), {}, kind + ': a jump drops the waiting decision');
    const after = M.step({ ...r, ...j }, [c(to)], looking, 1050, 1200, on);
    assert.deepEqual(plain(after.toasts), [], kind + ': jumped to before the lookup answered: no toast');
    assert.deepEqual(plain(after.unseen), {}, kind + ': ...and no mark');
  }
  const other = M.jumpSeen({ unseen: { a: true, c: true }, told: { c: true }, pending: { b: { status: 'done' } } }, 'c');
  assert.deepEqual(plain(other), { unseen: { a: true }, told: {}, pending: { b: { status: 'done' } } }, "other agents' marks stay");
});

t('outside names never reach inherited keys (release review M2)', () => {
  const herdr = { source: 'herdr', key: 'constructor/w1:p1', session: 'constructor', shown: true, workspace: 'x' };
  const facts = { visible: { '0xa': true }, titles: {}, mapped: true, clients: { '': ['0xa'] }, pids: {} };
  assert.equal(M.onScreenOf(herdr, facts), false, 'a Herdr session named "constructor" with no client: not in view (it threw)');
  assert.equal(M.onScreenOf({ ...herdr, session: 'toString' }, facts), false);
  assert.equal(M.onScreenOf({ ...herdr, session: 'constructor' }, { ...facts, clients: { constructor: ['0xa'] } }), true, '...and its own client counts');
  assert.equal(M.usageFileId('claude.json'), 'claude');
  assert.equal(M.usageFileId('open-code_2.json'), 'open-code_2');
  for (const bad of ['__proto__.json', '-x.json', '_a.json', 'Claude.json', 'a.json.bak', '.json', 'a/b.json'])
    assert.equal(M.usageFileId(bad), '', bad);
});

t('a usage bar\'s tooltip: the exact use, its reset, the limits drawn as ticks on it', () => {
  assert.equal(M.percentText(0.95), '95%');
  assert.equal(M.percentText(0.955), '95.5%');
  assert.equal(M.percentText(0.999), '99.9%');
  assert.equal(M.percentText(1.2), '100%');
  assert.equal(M.percentText(-1), '0%');
  const bar = { label: 'Weekly (7-day)', percent: 0.955, resetsAt: 'x', ticks: [{ label: 'Fable Weekly', percent: 0.21 }], stale: false };
  assert.equal(M.usageTip('Claude Code', bar, '2d 1h'), 'Claude Code · Weekly (7-day): 95.5% used\nResets in 2d 1h\nFable Weekly: 21% used');
  assert.equal(M.usageTip('Grok', { label: 'Weekly', percent: 0.01, ticks: [], stale: true }, ''), 'Grok · Weekly: 1% used\nNot updated lately (stale)');
  assert.equal(M.usageTip('', { label: 'Weekly', percent: 0.5 }, ''), 'Weekly: 50% used');
  assert.equal(M.usageTip('Claude', null, ''), '');
  assert.equal(M.usageTip('<b>x</b>\nevil', { label: 'a\u202eb', percent: 0.5 }, '').split('\n').length, 1, 'outside text stays one line (clean)');
});

t("Herdr's socket lines: split here, never past the cap (release review X4, #16425)", () => {
  let r = M.splitLines('', '{"a":1}\n{"b"', 100);
  assert.deepEqual(plain(r), { lines: ['{"a":1}'], rest: '{"b"', overflow: false }, 'a line split across chunks waits for its end');
  r = M.splitLines(r.rest, ':2}\n\n', 100);
  assert.deepEqual(plain(r), { lines: ['{"b":2}'], rest: '', overflow: false }, '...and comes whole; empty lines dropped');
  assert.equal(M.splitLines('', 'x'.repeat(100) + '\n', 100).overflow, false, 'a line at the cap passes');
  assert.equal(M.splitLines('', 'x'.repeat(101) + '\n', 100).overflow, true, 'a line past the cap: overflow');
  r = M.splitLines('x'.repeat(60), 'x'.repeat(41), 100);
  assert.deepEqual(plain(r), { lines: [], rest: '', overflow: true }, 'an unfinished line growing past the cap: overflow, nothing kept');
  r = M.splitLines('', '{"ok":1}\n' + 'y'.repeat(200), 100);
  assert.deepEqual(plain(r.lines), ['{"ok":1}'], 'the lines before an overflow are still handed over');
  assert.equal(M.MAX_LINE, 1048576);
});

console.log(`model: ${n} groups passed`);
