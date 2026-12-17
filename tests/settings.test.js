// src/Settings.js in node. Run: node tests/settings.test.js
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const S = vm.createContext({});
vm.runInContext(fs.readFileSync(path.join(__dirname, '..', 'src', 'Settings.js'), 'utf8'), S);
const plain = v => JSON.parse(JSON.stringify(v));
let n = 0;
const t = (name, fn) => { fn(); n++; };

t('no file: defaults, no problem', () => {
  const r = plain(S.parse(null));
  assert.deepEqual(r.problems, []);
  assert.equal(r.settings.notifyBlocked, true);
  assert.equal(r.settings.refreshUsage, 'never', 'Refresh usage is opt-in (#18161)');
});
t('broken files are problems, never silent', () => {
  assert.deepEqual(plain(S.parse('')).problems, ['the file is empty']);
  assert.deepEqual(plain(S.parse('{oops')).problems, ['not valid JSON']);
  assert.deepEqual(plain(S.parse('[1]')).problems, ['not a JSON object']);
});
t('good values read; bad ones default and are reported', () => {
  const r = plain(S.parse(JSON.stringify({ notifyDone: false, refreshUsage: 'never', usageAgents: ['claude', 'codex'] })));
  assert.deepEqual(r.problems, []);
  assert.equal(r.settings.notifyDone, false);
  assert.deepEqual(r.settings.usageAgents, ['claude', 'codex']);
  const bad = plain(S.parse(JSON.stringify({ notifyDone: 'no', refreshUsage: 'sometimes', usageAgents: ['../x'] })));
  assert.equal(bad.problems.length, 3);
  assert.equal(bad.settings.notifyDone, true);
  assert.equal(bad.settings.refreshUsage, 'never');
});
t('unknown keys are kept through a save', () => {
  const r = plain(S.parse(JSON.stringify({ notifyDone: false, myNote: { a: 1 }, futureKey: 3 })));
  assert.deepEqual(r.extra, { myNote: { a: 1 }, futureKey: 3 });
  const out = JSON.parse(S.serialize(r.settings, r.extra));
  assert.deepEqual(out, { notifyDone: false, futureKey: 3, myNote: { a: 1 } }, 'only changed settings plus the unknown keys');
  assert.ok(S.serialize(r.settings, r.extra).endsWith('\n'));
});
t('a change is checked like a read', () => {
  const s = plain(S.defaults());
  assert.equal(plain(S.withChange(s, 'notifyDone', false)).notifyDone, false);
  assert.equal(S.withChange(s, 'notifyDone', 'false'), null);
  assert.equal(S.withChange(s, 'noSuchKey', 1), null);
  assert.equal(plain(S.withChange(s, 'details', 'off')).details, 'off');
  assert.equal(S.withChange(s, 'details', 'all'), null);
  assert.equal(s.notifyDone, true, 'the original is untouched');
});
t('safe start-up values switch nothing on', () => {
  const safe = plain(S.safe());
  assert.equal(safe.notifyBlocked, false);
  assert.equal(safe.notifyDone, false);
  assert.equal(safe.showRequests, false, 'no transcript reading on a broken file');
  assert.equal(safe.readTranscripts, false, '...none at all');
  assert.equal(plain(S.defaults()).readTranscripts, true);
  assert.equal(safe.refreshUsage, 'never');
  assert.equal(safe.details, 'earmark', 'no transcript reading for row details either');
  assert.deepEqual(Object.keys(safe).sort(), Object.keys(plain(S.defaults())).sort());
});
t('start-up on a broken file: the safe defaults, never full ones', () => {
  const good = plain(S.apply('{"notifyDone": false}', S.defaults(), {}, false));
  assert.equal(good.error, ''); assert.equal(good.read, true); assert.equal(good.settings.notifyDone, false);
  const first = plain(S.apply('{broken', S.defaults(), {}, false));
  assert.ok(first.error !== '' && first.read === false);
  assert.deepEqual(first.settings, plain(S.safe()), 'nothing read well yet: safe');
  const later = plain(S.apply('{broken', good.settings, { mine: 1 }, true));
  assert.equal(later.settings.notifyDone, false, 'broken later: keeps what was read well');
  assert.deepEqual(later.extra, { mine: 1 });
  assert.equal(plain(S.apply(null, S.defaults(), {}, false)).read, true, 'no file: the defaults, read');
});

t('seen when: visible (default) or focused', () => {
  assert.equal(plain(S.defaults()).seenWhen, 'visible');
  assert.equal(plain(S.parse('{"seenWhen": "focused"}')).settings.seenWhen, 'focused');
  assert.equal(plain(S.parse('{"seenWhen": "always"}')).problems.length, 1);
  assert.equal(S.withChange(plain(S.defaults()), 'seenWhen', 'nearby'), null);
});
t("keys every object answers to aren't settings (constructor, toString)", () => {
  const r = plain(S.parse('{"constructor": "x", "toString": 1}'));
  assert.deepEqual(r.problems, [], 'not a problem: unknown keys, kept');
  assert.deepEqual(r.extra, { constructor: 'x', toString: 1 });
  assert.deepEqual(JSON.parse(S.serialize(S.parse('{"constructor": "x"}').settings, r.extra)), { constructor: 'x', toString: 1 }, '...and written back');
  assert.equal(S.withChange(plain(S.defaults()), 'constructor', 1), null);
});
t('usageAgents never starts like an option (they reach the updater as arguments)', () => {
  for (const v of ['--force', '-x', '_a']) assert.equal(plain(S.parse(JSON.stringify({ usageAgents: [v] }))).problems.length, 1, v);
  assert.deepEqual(plain(S.parse('{"usageAgents": ["claude", "open-code_2"]}')).problems, []);
});
t('the old launchCommand is an unknown key now: kept, never used', () => {
  const r = plain(S.parse('{"launchCommand": ["myterm", "herdr"]}'));
  assert.deepEqual(r.problems, []);
  assert.equal('launchCommand' in r.settings, false);
  assert.deepEqual(r.extra, { launchCommand: ['myterm', 'herdr'] });
});
t('an unknown "__proto__" key stays a key through a save (not the prototype)', () => {
  const r = S.parse('{"__proto__": {"x": 1}, "notifyDone": false}');
  assert.deepEqual(Object.keys(r.extra), ['__proto__']);
  assert.equal(r.extra.x, undefined, 'not made the prototype');
  assert.deepEqual(JSON.parse(S.serialize(r.settings, r.extra)), JSON.parse('{"notifyDone": false, "__proto__": {"x": 1}}'));
  assert.equal(S.serialize(r.settings, r.extra).includes('"__proto__"'), true);
});

t('byteLength counts UTF-8 bytes, as the read cap does', () => {
  for (const v of ['', 'abc', 'é', '€', '😀', 'a😀é€', '\ud800x', JSON.stringify({ x: '日本語 ✓' }, null, 2)])
    assert.equal(S.byteLength(v), Buffer.byteLength(v, 'utf8'), JSON.stringify(v));
});
t('fileOf: which file a read came from, the save bound to it (#18670)', () => {
  const sha = 'a'.repeat(64);
  assert.equal(S.fileOf(0, sha + '@56:20388456'), '56:20388456');
  assert.equal(S.fileOf(3, ''), '-', 'no file, no folder known');
  assert.equal(S.fileOf(3, '-@56:7'), '-@56:7', 'no file: the folder it was missing from');
  assert.equal(S.fileOf(3, '-@56:7x'), '-', 'a folder identity that isn\'t one: no folder known');
  for (const [code, digest] of [[0, sha], [0, ''], [0, sha + '@56'], [0, sha + '@56:1x'], [0, 'A'.repeat(64) + '@1:2'], [0, sha + '@1:2\n'], [4, sha + '@1:2'], [5, ''], [6, ''], [7, '']])
    assert.equal(S.fileOf(code, digest), '', `code ${code}, ${JSON.stringify(digest)}: not known, so never the file shown`);
});
t('a key the file sets stays written, even at its default (the user chose it)', () => {
  const r = plain(S.apply(JSON.stringify({ refreshUsage: 'never', notifyRequests: false, notifyDone: false }), S.defaults(), {}, true));
  assert.deepEqual(r.present.sort(), ['notifyDone', 'notifyRequests', 'refreshUsage']);
  const next = S.withChange(r.settings, 'notifyDone', true);
  const out = JSON.parse(S.serialize(next, r.extra, r.present));
  assert.deepEqual(out, { notifyDone: true, notifyRequests: false, refreshUsage: 'never' }, 'nothing the file set dropped, a click back to the default included');
  assert.deepEqual(JSON.parse(S.serialize(S.defaults(), {}, [])), {}, 'a file that set nothing gets nothing');
});
t('wellFormed: a lone surrogate written as its escape, pairs kept (QV4 leaves them raw)', () => {
  assert.equal(S.wellFormed('"a\ud800b"'), '"a\\ud800b"');
  assert.equal(S.wellFormed('"\udc00"'), '"\\udc00"');
  assert.equal(S.wellFormed('"😀"'), '"😀"', 'a pair as it is');
  assert.equal(S.wellFormed('"x\ud83d"'), '"x\\ud83d"', 'a high surrogate at the end');
  const t2 = S.wellFormed('{"k": "\ud800"}');
  assert.equal(JSON.parse(t2).k, '\ud800', 'the escape parses back to the same text');
  assert.equal(S.byteLength(t2), Buffer.byteLength(t2, 'utf8'), 'and counts as the bytes written');
  assert.ok(!/[\ud800-\udfff]/.test(S.wellFormed('"𐀀\udc00"').replace(/𐀀/g, '')), 'no lone surrogate left');
});

console.log(`settings: ${n} groups passed`);
