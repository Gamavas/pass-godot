extends Node
## Sign in with Gamavas: player accounts, achievements and XP that carry across games.
## Added as the GamavasPass autoload when you enable the plugin. Call init() once, then await the
## methods. Each returns a result Dictionary: { ok, value, error, message } (see core/result.gd).
##
##   GamavasPass.init("YOUR_CLIENT_ID")
##   var r = await GamavasPass.sign_in()
##   if r.ok: print("Hi @", r.value.handle)
##
## Web exports use the Gamavas script in the page (a popup); Windows, macOS and Linux use the
## system browser, then come back to the game.

## The player signed in or out: { id, handle, displayName, avatarUrl, email }, or null.
signal player_changed(player)

const Result := preload("core/result.gd")
const Urls := preload("core/urls.gd")
const PassApi := preload("core/pass_api.gd")
const PassClient := preload("core/pass_client.gd")

const HEARTBEAT_SECONDS := 30.0

## The signed-in player, remembered between sessions, or null.
var player:
	get:
		return _backend.player if _backend != null else null

var _backend = null
var _unsupported := ""
var _focused := true
var _heartbeat: Timer


## Options (all optional):
##   issuer: Gamavas's address. Change only for testing against staging.
##   analytics: send play time for your app's analytics while a signed-in player plays (default true). Never earns XP.
##   test: test mode. owns(), purchase() and the item calls use free test purchases, for you and your testers only. Turn it off before you ship.
##   loopback_path: desktop, the path on http://127.0.0.1/ that sign-in returns to (default "/").
func init(client_id: String, options: Dictionary = {}) -> void:
	if _backend != null or _unsupported != "":
		return
	var issuer := str(options.get("issuer", Urls.DEFAULT_ISSUER))
	var analytics := bool(options.get("analytics", true))
	var test := bool(options.get("test", false))
	if OS.has_feature("web"):
		var WebBackend = load(get_script().resource_path.get_base_dir() + "/web/web_backend.gd")
		_backend = WebBackend.new(client_id, issuer, analytics, test)
	elif OS.has_feature("android") or OS.has_feature("ios"):
		_unsupported = "Gamavas Passport for Godot doesn't support Android and iOS yet."
		return
	else:
		var api = PassApi.new(client_id, issuer, _http, test)
		_backend = PassClient.new(api, PassClient.ConfigStore.new(), _open_browser, get_tree(), str(options.get("loopback_path", "/")))
		if analytics:
			_heartbeat = Timer.new()
			_heartbeat.wait_time = HEARTBEAT_SECONDS
			_heartbeat.timeout.connect(_beat)
			add_child(_heartbeat)
			_heartbeat.start()
	_backend.player_changed.connect(_on_player_changed)


## Done once Gamavas is ready (web: the script loaded and any full-page sign-in finished).
func wait_until_ready() -> void:
	if _backend != null and _backend.has_method("wait_until_ready"):
		await _backend.wait_until_ready()


## Signs the player in. Web: a Gamavas popup (call it from a click, or use GamavasSignInButton).
## Desktop: the system browser, then back to the game. value: the player.
func sign_in(ask_for_email: bool = false) -> Dictionary:
	if not _usable():
		return _not_ready()
	return await _backend.sign_in(ask_for_email)


## Stops waiting for an open sign-in on desktop (e.g. the player pressed Back). It returns "cancelled".
func cancel_sign_in() -> void:
	if _backend != null:
		_backend.cancel_sign_in()


## Signs the player out of your game. Their Gamavas account stays signed in.
func sign_out() -> Dictionary:
	if not _usable():
		return _not_ready()
	return await _backend.sign_out()


## Unlocks an achievement for the signed-in player. Calling it again is harmless. On the web,
## `notify` shows Gamavas's "Achievement unlocked" notice; on desktop show your own.
## value: { newlyUnlocked, xpAwarded, achievement: { key, name, iconUrl } }
func unlock(key: String, notify: bool = true) -> Dictionary:
	if not _usable():
		return _not_ready()
	if OS.has_feature("web"):
		return await _backend.unlock(key, notify)
	return await _backend.unlock(key)


## Your game's achievements, with which the player has unlocked.
## value: an Array of { key, name, description, iconUrl, xp, unlocked, unlockedAt }
func achievements() -> Dictionary:
	if not _usable():
		return _not_ready()
	return await _backend.achievements()


## The player's Gamavas level and XP. value: { id, handle, xp, level, title, toNextLevel }
func progress() -> Dictionary:
	if not _usable():
		return _not_ready()
	return await _backend.progress()


## Whether the player owns your game: bought it, or it's free. value: bool
func owns() -> Dictionary:
	if not _usable():
		return _not_ready()
	return await _backend.owns()


## Opens Gamavas's checkout (paid with Gams). value: true once the player owns the game.
## Web: a popup, so call it from a click. Desktop: the browser; it checks every few seconds until
## the game is owned, for up to 15 minutes, or until cancel_purchase().
func purchase() -> Dictionary:
	if not _usable():
		return _not_ready()
	return await _backend.purchase()


## Your game's items on sale, plus any the player still holds. value: an Array of
## { key, name, description, iconUrl, priceGams, kind, onSale, quantity, owned }
func items() -> Dictionary:
	if not _usable():
		return _not_ready()
	return await _backend.items()


## Whether the player holds the item with this key. value: bool
func owns_item(key: String) -> Dictionary:
	var r := await items()
	if r.ok:
		r.value = Result.quantity_of(r.value, key) > 0
	return r


## Opens Gamavas's checkout for one of your items: Gamavas shows the price and asks the player to
## confirm. value: true once they have it (or `quantity` more of a consumable). Web: a popup, so call
## it from a click. Desktop: the browser; it checks until then, for up to 15 minutes, or until
## cancel_purchase().
func buy(key: String, quantity: int = 1) -> Dictionary:
	if not _usable():
		return _not_ready()
	return await _backend.buy(key, quantity)


## Uses up some of a consumable the player holds. value: how many are left. Fails with conflict if
## they don't have that many.
func consume(key: String, quantity: int = 1) -> Dictionary:
	if not _usable():
		return _not_ready()
	return await _backend.consume(key, quantity)


## The player's access token, refreshed when needed. value: the token. Send it to your own server,
## which asks Gamavas who it belongs to (@gamavas/pass-server's verifyPlayer) instead of trusting a
## player ID from the game. Fails with signed_out when no one is signed in.
func access_token() -> Dictionary:
	if not _usable():
		return _not_ready()
	return await _backend.access_token()


## Stops a desktop purchase() that is waiting; it returns false.
func cancel_purchase() -> void:
	if _backend != null:
		_backend.cancel_purchase()


func _usable() -> bool:
	return _backend != null


func _not_ready() -> Dictionary:
	if _unsupported != "":
		return Result.failure("unsupported", _unsupported)
	return Result.failure("not_initialized", "Call GamavasPass.init(client_id) first.")


func _on_player_changed(value) -> void:
	player_changed.emit(value)
	if value != null and _heartbeat != null:
		_beat()


func _beat() -> void:
	if _focused and _backend != null and _backend.has_method("beat"):
		_backend.beat()


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_IN:
		_focused = true
	elif what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		_focused = false


func _open_browser(url: String) -> bool:
	return OS.shell_open(url) == OK


## The desktop client's HTTP, through an HTTPRequest node (certificates are checked).
func _http(method: int, url: String, headers: PackedStringArray, body: String) -> Dictionary:
	var request := HTTPRequest.new()
	request.timeout = 20.0
	add_child(request)
	if request.request(url, headers, method, body) != OK:
		request.queue_free()
		return {"status": 0, "body": ""}
	var res: Array = await request.request_completed
	request.queue_free()
	if res[0] != HTTPRequest.RESULT_SUCCESS:
		return {"status": 0, "body": ""}
	return {"status": int(res[1]), "body": (res[3] as PackedByteArray).get_string_from_utf8()}
