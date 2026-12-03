# Spike A1: Quickshell straight to Herdr's socket (2026-12-02)

**Result: yes, no helper process needed.** `Quickshell.Io`'s `Socket` with a
`SplitParser` talks to Herdr 0.9.5's socket (protocol 22) directly, and with
nothing happening it does nothing: 30 s idle, zero lines, no measurable CPU.

Run: `./run.sh` (a throwaway Herdr server in a scratch HOME with every
`HERDR_*` and `XDG_*_HOME` variable unset; the QML offscreen). It prints the
scratch folder; delete that exact path afterwards.

## What Herdr's socket actually does

- **One request per connection.** A plain request (`session.snapshot`)
  gets one reply, then Herdr closes the connection (`PeerClosedError`). Each
  request needs a fresh connection; the close is normal.
- **One subscription per connection.** After `events.subscribe` is
  acknowledged (`{"result":{"type":"subscription_started"}}`), any further
  request on that connection makes Herdr close it, with no reply.
- **Agent status needs per-pane subscriptions.** `pane.agent_status_changed`
  requires `pane_id` (schema), and a status change emits nothing global (no
  `pane.updated`). So: one connection for global lifecycle events, one for
  the agent panes' status, rebuilt when the set of agent panes changes.
- **A pane becoming an agent emits the global `pane.agent_detected`.** That,
  plus `pane.created` / `pane.closed` / `workspace.*` / `tab.*`, is the cue
  to take a snapshot and rebuild the per-pane subscription.
- **Pushed event names are inconsistent:** lifecycle events arrive as
  `tab_created`, `workspace_created`, `pane_agent_detected` (underscores),
  but status changes as `pane.agent_status_changed` (dotted). Match both
  forms.
- **The status event carries only** `agent`, `agent_status`, `pane_id`,
  `workspace_id`. The text given to `pane report-agent --message` is not in
  any API response (the schema has no message field): a waiting question
  has to come from the agent itself (Claude's session file).
- **`session.snapshot`** returns `snapshot.agents[]` (with `agent_status`,
  `agent_session` = the agent's own session id, `terminal_title`,
  `tokens`, `terminal_id`), `panes[]`, `tabs[]`, `workspaces[]`, `layouts[]`.
  62 workspaces made a 63 KB single-line reply; `SplitParser` handled it.
- **Server restart:** subscribed connections drop (`PeerClosedError`), then
  connects fail (`ServerNotFoundError`) until the server is back. A failed
  connect fires `error` but no `connected` change, so retries must hang off
  `error` as well as `connectedChanged`. After the restart Herdr restored the
  panes but not agent states reported by a non-official source.

## Design consequences (for B1)

1. Three roles: `life` (global events, long-lived), `agents` (per-pane
   status, long-lived, rebuilt on pane-set change), snapshot (a fresh
   connection per request; coalesce requests that arrive while one is in
   flight, debounce bursts by ~150 ms).
2. Backoff 0.5 s doubling to 8 s; reset it only after a connection has stayed
   up for a while (10 s), never on connect: resetting on connect turned a
   bad request into a reconnect every 0.5 s.
3. If the `agents` subscription is rejected (a pane gone between snapshot and
   subscribe: Herdr rejects the whole request and closes), take a new
   snapshot instead of retrying the same list.
4. On `life` (re)subscribed: take a snapshot (state may have changed while
   disconnected). On `events_lost` (not reproduced here): resubscribe and
   reconcile from a snapshot, per Herdr's docs.
5. `SplitParser` has no maximum line length. Acceptable for the user's own
   Herdr socket (whoever controls that server already controls the user);
   note it as a known limit rather than build a byte-level reader.
