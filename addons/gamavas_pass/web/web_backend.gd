extends RefCounted
## Web exports: the Gamavas script (sdk/pass.js) in the page does the work, through
## JavaScriptBridge. Same methods and results as the desktop client.

signal player_changed(player)
signal _ready_now

const Result := preload("../core/result.gd")

## Kept in a GDScript string so it ships in the export (a .js file under res:// wouldn't).
const BRIDGE_JS := """
(function () {
  if (window.__gamavasGodot) return;
  var GP = { pass: null, queue: [], reply: null, changed: null };
  var send = function (cb, data) { if (cb) cb(JSON.stringify(data === undefined ? null : data)); };
  var flush = function (pass) { var q = GP.queue; GP.queue = []; q.forEach(function (fn) { fn(pass); }); };
  // Browsers only open popups from a click. Godot handles input on its next frame, still inside
  // the click's "transient activation" in current browsers, so go now when it's active; otherwise
  // on the player's next click or key.
  var onGesture = function (fn) {
    var activation = navigator.userActivation;
    if (!activation || activation.isActive) return fn();
    var events = ["pointerup", "touchend", "keyup"];
    var once = function () {
      events.forEach(function (t) { document.removeEventListener(t, once, true); });
      fn();
    };
    events.forEach(function (t) { document.addEventListener(t, once, true); });
  };
  var METHODS = { signIn: 1, signOut: 1, unlock: 1, achievements: 1, progress: 1, owns: 1, purchase: 1, getAccessToken: 1, items: 1, buy: 1, consume: 1 };
  var GESTURE = { signIn: 1, purchase: 1, buy: 1 };
  GP.init = function (clientId, issuer, analytics, test, reply, changed) {
    GP.reply = reply;
    GP.changed = changed;
    var start = function () {
      GP.pass = window.GamavasPass.create({
        clientId: clientId, issuer: issuer, analytics: !!analytics, test: !!test,
        redirectUri: location.origin + location.pathname,
      });
      GP.pass.onChange(function (player) { send(GP.changed, { player: player }); });
      GP.pass.ready.then(function () {
        send(GP.changed, { player: GP.pass.user, ready: true });
        flush(GP.pass);
      });
    };
    if (window.GamavasPass) return start();
    var script = document.createElement("script");
    script.src = issuer.replace(/\\/api\\/auth\\/?$/, "") + "/sdk/pass.js";
    script.onload = start;
    script.onerror = function () { send(GP.changed, { player: null, ready: true, error: "script" }); flush(null); };
    document.head.appendChild(script);
  };
  GP.invoke = function (id, method, argsJson) {
    var args = JSON.parse(argsJson || "[]");
    var run = function (pass) {
      var settle = function (promise) {
        Promise.resolve(promise).then(
          function (data) { send(GP.reply, { id: id, ok: true, data: data === undefined ? null : data }); },
          function (e) { send(GP.reply, { id: id, ok: false, code: (e && e.code) || "error", message: (e && e.message) || String(e) }); }
        );
      };
      if (!pass) return settle(Promise.reject({ code: "network", message: "Couldn't load the Gamavas script." }));
      if (!METHODS[method]) return settle(Promise.reject({ code: "bad_request", message: "Unknown method " + method }));
      var go = function () {
        try { settle(pass[method].apply(pass, args)); } catch (e) { settle(Promise.reject(e)); }
      };
      if (GESTURE[method]) onGesture(go); else go();
    };
    if (GP.pass) run(GP.pass); else GP.queue.push(run);
  };
  window.__gamavasGodot = GP;
})();
"""

var player = null
# JavaScriptObjects; untyped so the script parses on every platform.
var _gp = null
var _on_reply = null
var _on_changed = null
var _waiters := {}
var _next_id := 0
var _is_ready := false


func _init(client_id: String, issuer: String, analytics: bool, test: bool) -> void:
	JavaScriptBridge.eval(BRIDGE_JS, true)
	_gp = JavaScriptBridge.get_interface("__gamavasGodot")
	# Kept as members: JavaScriptBridge callbacks stop working once nothing holds them.
	_on_reply = JavaScriptBridge.create_callback(_reply)
	_on_changed = JavaScriptBridge.create_callback(_changed)
	_gp.init(client_id, issuer, analytics, test, _on_reply, _on_changed)


## Done once the script has loaded and any full-page sign-in has finished.
func wait_until_ready() -> void:
	if not _is_ready:
		await _ready_now


class _Waiter:
	signal done(result)


func _request(method: String, args: Array = []) -> Dictionary:
	_next_id += 1
	var id := _next_id
	var waiter := _Waiter.new()
	_waiters[id] = waiter
	_gp.invoke(id, method, JSON.stringify(args))
	var result: Dictionary = await waiter.done
	return result


func _reply(args: Array) -> void:
	var msg = JSON.parse_string(str(args[0]))
	if not (msg is Dictionary):
		return
	var id := int(msg.get("id", 0))
	var waiter = _waiters.get(id)
	if waiter == null:
		return
	_waiters.erase(id)
	if msg.get("ok", false):
		waiter.done.emit(Result.success(msg.get("data")))
	else:
		waiter.done.emit(Result.failure(str(msg.get("code", "error")), str(msg.get("message", ""))))


func _changed(args: Array) -> void:
	var msg = JSON.parse_string(str(args[0]))
	if not (msg is Dictionary):
		return
	var next = Result.player_from(msg.get("player"))
	if next != player:
		player = next
		player_changed.emit(player)
	if msg.get("ready", false) and not _is_ready:
		_is_ready = true
		_ready_now.emit()


func sign_in(ask_for_email: bool = false) -> Dictionary:
	var r := await _request("signIn", [{"email": ask_for_email}])
	if r.ok:
		r.value = Result.player_from(r.value)
	return r


func sign_out() -> Dictionary:
	return await _request("signOut")


func unlock(key: String, notify: bool = true) -> Dictionary:
	var r := await _request("unlock", [key, {"notify": notify}])
	if r.ok:
		r.value = Result.unlock_from(r.value)
	return r


func achievements() -> Dictionary:
	var r := await _request("achievements")
	if r.ok:
		r.value = Result.achievements_from(r.value)
	return r


func progress() -> Dictionary:
	var r := await _request("progress")
	if r.ok:
		r.value = Result.progress_from(r.value)
	return r


func owns() -> Dictionary:
	var r := await _request("owns")
	if r.ok:
		r.value = bool(r.value)
	return r


func purchase() -> Dictionary:
	var r := await _request("purchase")
	if r.ok:
		r.value = bool(r.value)
	return r


func items() -> Dictionary:
	var r := await _request("items")
	if r.ok:
		r.value = Result.items_from(r.value)
	return r


func buy(key: String, quantity: int = 1) -> Dictionary:
	var r := await _request("buy", [key, {"quantity": quantity}])
	if r.ok:
		r.value = bool(r.value)
	return r


func consume(key: String, quantity: int = 1) -> Dictionary:
	var r := await _request("consume", [key, quantity])
	if r.ok:
		r.value = int(r.value)
	return r


## Same result as the desktop client: the token, or signed_out.
func access_token() -> Dictionary:
	var r := await _request("getAccessToken")
	if r.ok and not (r.value is String and r.value != ""):
		return Result.failure("signed_out", "Sign the player in first.")
	return r


## The popups can't be cancelled from the game: the player closes them.
func cancel_sign_in() -> void:
	pass


func cancel_purchase() -> void:
	pass
