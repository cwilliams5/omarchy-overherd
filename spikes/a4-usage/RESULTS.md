# Spike A4: Omarchy's usage records (2026-12-02, read-only)

- `$XDG_STATE_HOME/omarchy/agents/usage/<agent>.json`, one per provider the
  built-in knows (23 here, most unused), all `schemaVersion: 1`, rewritten
  together by `omarchy-agent-usage-update` on the built-in widget's cadence
  (900 s; 180 s with `--limits-only` near a limit). Nothing else runs the
  updater: with the built-in widget off the bar, Overherd must run it.
- `limits` is a list of `{label, percent, resetsAt}`; **the labels vary**.
  Claude currently has `Weekly (7-day)` and `Fable Weekly` (a model-scoped
  allowance on the same clock), no 5-hour window; Codex has `Weekly (7-day)`;
  Grok has `Weekly` with `limitsStale: true` and no `resetsAt`. Also
  `ready`, `limitsStale`, `limitsFetchedAt`, `tierLabel`, local stats.
- **Design:** draw whatever limits a record lists (never a fixed "5 h /
  week"), mark stale ones as stale, show a model-scoped allowance on the same
  clock as a tick on that bar (the built-in's convention), and show only
  agents whose record is `ready` with limits (or the ones the user picks).
