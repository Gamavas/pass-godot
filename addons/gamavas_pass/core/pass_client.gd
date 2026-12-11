extends RefCounted
## Sign in with Gamavas for desktop games: opens the system browser (never a web view inside the
## game, so players can trust the page and use their saved passwords) and catches the return on a
## loopback address. Remembers the player between runs.

signal player_changed(player)
signal _refreshed

const Result := preload("result.gd")
const Urls := preload("urls.gd")
const Pkce := preload("pkce.gd")
const LoopbackReceiver := preload("loopback_receiver.gd")

## How long to wait for the player to finish in the browser (seconds).
var sign_in_timeout := 300.0
## How often purchase() asks whether the game is owned yet, and for how long (seconds).
var purchase_poll := 3.0
var purchase_timeout := 900.0

## The signed-in player ({ id, handle, displayName, avatarUrl, email }), or null.
var player = null

var _api
var _store
var _open_browser: Callable
var _tree: SceneTree
var _loopback_path: String
var _store_key: String
var _tokens := {}
var _session_id = null
var _refreshing := false
var _receiver = null
var _purchase_cancelled := false


## `store`: an object with read(key) -> String, write(key, value) and remove(key) (see ConfigStore).
## `open_browser`: func(url: String) -> bool.
func _init(api, store, open_browser: Callable, tree: SceneTree, loopback_path: String = "/") -> void:
	_api = api
	_store = store
	_open_browser = open_browser
	_tree = tree
	_loopback_path = loopback_path
	_store_key = "player:" + str(api.client_id)
	var saved: String = _store.read(_store_key)
	if saved == "":
		return
	var map = JSON.parse_string(saved)
	if map is Dictionary and map.get("refreshToken") != null:
		_tokens = {"refresh_token": map["refreshToken"]}
		player = Result.player_from(map.get("player"))
	else:
		_store.remove(_store_key)


## Opens the browser to sign in. value: the player, once they're back.
func sign_in(ask_for_email: bool = false) -> Dictionary:
	if _receiver != null:
		return Result.failure("busy", "A sign-in is already open.")
	var verifier := Pkce.random_token()
	var state := Pkce.random_token()
	var nonce := Pkce.random_token()
	var scopes := ["openid", "profile", "offline_access", "progress"]
	if ask_for_email:
		scopes.append("email")
	var receiver = LoopbackReceiver.new(_tree, _loopback_path)
	if receiver.start() != OK:
		return Result.failure("loopback", "Couldn't listen on 127.0.0.1 for the sign-in.")
	_receiver = receiver
	var url := Urls.authorize(_api.issuer, _api.client_id, receiver.redirect_uri, scopes, state, nonce, Pkce.challenge(verifier))
	if not _open_browser.call(url):
		receiver.stop()
		_receiver = null
		return Result.failure("browser", "Couldn't open the browser.")
	var got: Dictionary = await receiver.wait_for_code(state, sign_in_timeout)
	receiver.stop()
	_receiver = null
	if not got.ok:
		return got
	return await finish(got.value, verifier, receiver.redirect_uri, nonce)


## Stops waiting for an open sign-in (e.g. the player pressed Back). It returns "cancelled".
func cancel_sign_in() -> void:
	if _receiver != null:
		_receiver.cancel()


## The last steps of a sign-in, once a code is back. Public for tests and custom flows.
func finish(code: String, verifier: String, redirect_uri: String, nonce: String) -> Dictionary:
	var tokens: Dictionary = await _api.exchange_code(code, verifier, redirect_uri)
	if not tokens.ok:
		return tokens
	var problem: String = _api.check_id_token(tokens.value.get("id_token"), nonce)
	if problem != "":
		return Result.failure("bad_id_token", problem)
	_tokens = tokens.value
	var info: Dictionary = await _api.user_info(_tokens["access_token"])
	if not info.ok:
		return info
	_set_player(info.value)
	return Result.success(player)


## A valid access token, refreshed when needed. Fails with signed_out (and forgets the player)
## if Gamavas no longer accepts it, or network (keeping the player) if Gamavas can't be reached.
func access_token() -> Dictionary:
	if _fresh():
		return Result.success(_tokens["access_token"])
	while _refreshing:
		await _refreshed
	if _fresh():
		return Result.success(_tokens["access_token"])
	if _tokens.get("refresh_token") == null:
		return Result.failure("signed_out", "Sign the player in first.")
	_refreshing = true
	var fresh: Dictionary = await _api.refresh(_tokens["refresh_token"])
	_refreshing = false
	_refreshed.emit()
	if fresh.ok:
		if fresh.value.get("refresh_token") == null:
			fresh.value["refresh_token"] = _tokens["refresh_token"]
		_tokens = fresh.value
		_remember()
		return Result.success(_tokens["access_token"])
	if fresh.error == "network":
		return fresh
	# Disconnected in Gamavas settings, or expired.
	_sign_out_local()
	return Result.failure("signed_out", "Sign the player in first.")


func _fresh() -> bool:
	return _tokens.get("access_token") != null and Time.get_unix_time_from_system() < float(_tokens.get("expires_at", 0)) - 60.0


## An API answer: Gamavas no longer accepting the token signs the player out.
func _checked(r: Dictionary) -> Dictionary:
	if not r.ok and r.error == "signed_out":
		_sign_out_local()
	return r


## value: { id, handle, xp, level, title, toNextLevel }
func progress() -> Dictionary:
	var token := await access_token()
	if not token.ok:
		return token
	return _checked(await _api.progress(token.value))


## value: an Array of { key, name, description, iconUrl, xp, unlocked, unlockedAt }
func achievements() -> Dictionary:
	var token := await access_token()
	if not token.ok:
		return token
	return _checked(await _api.achievements(token.value))


## value: { newlyUnlocked, xpAwarded, achievement: { key, name, iconUrl } }
func unlock(key: String) -> Dictionary:
	var token := await access_token()
	if not token.ok:
		return token
	return _checked(await _api.unlock(token.value, key))


## value: true if the player owns the game (bought it, or it's free).
func owns() -> Dictionary:
	var token := await access_token()
	if not token.ok:
		return token
	return _checked(await _api.owns(token.value))


## Opens Gamavas's checkout in the browser. value: true once the player owns the game; false if
## the timeout passes or cancel_purchase() is called (a game can't see the browser tab close).
func purchase() -> Dictionary:
	var owned := await owns()
	if not owned.ok or owned.value:
		return owned
	if not _open_browser.call(_api.checkout_url()):
		return Result.failure("browser", "Couldn't open the browser.")
	_purchase_cancelled = false
	var until := Time.get_ticks_msec() + int(purchase_timeout * 1000.0)
	while Time.get_ticks_msec() < until and not _purchase_cancelled:
		await _tree.create_timer(purchase_poll).timeout
		if _purchase_cancelled:
			break
		var check := await owns()
		if check.ok and check.value:
			return check
		if not check.ok and check.error != "network":
			return check
	return Result.success(false)


## Stops a purchase() or buy() that is waiting; it returns false.
func cancel_purchase() -> void:
	_purchase_cancelled = true


## value: an Array of the game's items, with what the player holds.
func items() -> Dictionary:
	var token := await access_token()
	if not token.ok:
		return token
	return _checked(await _api.items(token.value))


## Uses up some of a consumable. value: how many are left.
func consume(key: String, quantity: int = 1) -> Dictionary:
	var token := await access_token()
	if not token.ok:
		return token
	return _checked(await _api.consume(token.value, key, quantity))


## Opens Gamavas's checkout for an item in the browser. value: true once the player holds
## `quantity` more of it; false if the timeout passes or cancel_purchase() is called.
func buy(key: String, quantity: int = 1) -> Dictionary:
	var before := await items()
	if not before.ok:
		return before
	var had := Result.quantity_of(before.value, key)
	if not _open_browser.call(_api.item_checkout_url(key, quantity)):
		return Result.failure("browser", "Couldn't open the browser.")
	_purchase_cancelled = false
	var until := Time.get_ticks_msec() + int(purchase_timeout * 1000.0)
	while Time.get_ticks_msec() < until and not _purchase_cancelled:
		await _tree.create_timer(purchase_poll).timeout
		if _purchase_cancelled:
			break
		var check := await items()
		if check.ok and Result.quantity_of(check.value, key) > had:
			return Result.success(true)
		if not check.ok and check.error != "network":
			return check
	return Result.success(false)


## Records play time for the developer's analytics. Called every 30 seconds while playing.
func beat() -> void:
	if player == null:
		return
	var token := await access_token()
	if not token.ok:
		return
	var r: Dictionary = await _api.beat(token.value, _session_id)
	if r.ok:
		_session_id = r.value


## Signs the player out of this game. Their Gamavas account stays signed in.
func sign_out() -> Dictionary:
	var refresh = _tokens.get("refresh_token")
	_sign_out_local()
	if refresh != null:
		await _api.revoke(refresh)
	return Result.success()


func _sign_out_local() -> void:
	_tokens = {}
	_session_id = null
	if player == null and _store.read(_store_key) == "":
		return
	_set_player(null)


func _set_player(value) -> void:
	player = value
	_remember()
	player_changed.emit(player)


func _remember() -> void:
	if player == null or _tokens.get("refresh_token") == null:
		_store.remove(_store_key)
		return
	_store.write(_store_key, JSON.stringify({"refreshToken": _tokens["refresh_token"], "player": player}))


## Remembers the player in user://gamavas_pass.cfg (per user, on this computer).
class ConfigStore:
	extends RefCounted
	const PATH := "user://gamavas_pass.cfg"
	var _file := ConfigFile.new()

	func _init() -> void:
		_file.load(PATH)

	func read(key: String) -> String:
		return str(_file.get_value("gamavas_pass", key, ""))

	func write(key: String, value: String) -> void:
		_file.set_value("gamavas_pass", key, value)
		_file.save(PATH)

	func remove(key: String) -> void:
		if _file.has_section_key("gamavas_pass", key):
			_file.erase_section_key("gamavas_pass", key)
			_file.save(PATH)


## For tests: remembers nothing between runs.
class MemoryStore:
	extends RefCounted
	var values := {}

	func read(key: String) -> String:
		return str(values.get(key, ""))

	func write(key: String, value: String) -> void:
		values[key] = value

	func remove(key: String) -> void:
		values.erase(key)
