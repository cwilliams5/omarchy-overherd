.pragma library
// One Overherd service per shell does the work (subscriptions, notifications,
// IPC): the shell's own copy, or, when the widget sits on another plugin's
// bar (where the shell's copy can't be reached), the first copy made there.
// A .pragma library module is shared by every QML file in the engine and
// survives a plugin reload, so the owner is checked for life before reuse.
var owner = null

function alive(svc) {
  try { return svc !== null && svc !== undefined && svc.apiVersion > 0 } catch (e) { return false }
}

function claim(svc) {
  if (!alive(owner)) owner = svc
  return owner === svc
}

function release(svc) {
  if (owner === svc) owner = null
}

function current() {
  return alive(owner) ? owner : null
}

// The "restart the shell" notice, once per shell run (every plugin reload
// makes a new service; this module outlives them). True the first time.
var updateNoticed = false
function firstUpdateNotice() {
  if (updateNoticed) return false
  updateNoticed = true
  return true
}
