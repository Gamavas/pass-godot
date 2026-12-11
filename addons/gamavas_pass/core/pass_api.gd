extends RefCounted
## Gamavas Passport over HTTP: OAuth tokens and the Passport API. Plain GDScript; `transport` does the
## request, so tests can answer for Gamavas:
##   func(method: int, url: String, headers: PackedStringArray, body: String) -> { status: int, body: String }
## (status 0 means the request never got an answer).

const Result := preload("result.gd")
const Urls := preload("urls.gd")
const Pkce := preload("pkce.gd")

const API_ERRORS := {400: "bad_request", 401: "signed_out", 403: "forbidden", 404: "not_found", 409: "conflict", 429: "rate_limited"}

var issuer: String
var client_id: String
var api_base: String
## Test mode: ownership and checkout use test purchases.
var test: bool
var transport: Callable


func _init(p_client_id: String, p_issuer: String, p_transport: Callable, p_test: bool = false) -> void:
	client_id = p_client_id
	issuer = (p_issuer if p_issuer != "" else Urls.DEFAULT_ISSUER).rstrip("/")
	api_base = Urls.api_base(issuer)
	transport = p_transport
	test = p_test


## The page where a player buys the game with Gams (a test purchase in test mode).
func checkout_url() -> String:
	return Urls.site(issuer) + "/pass/checkout?client_id=" + client_id.uri_encode() + ("&mode=test" if test else "")


## The page where a player buys one of the game's items: Gamavas shows it and asks them to confirm.
func item_checkout_url(key: String, quantity: int) -> String:
	return Urls.site(issuer) + "/pass/checkout?client_id=" + client_id.uri_encode() + "&item=" + key.uri_encode() + "&quantity=%d" % quantity + ("&mode=test" if test else "")


func exchange_code(code: String, verifier: String, redirect_uri: String) -> Dictionary:
	return await _token({"grant_type": "authorization_code", "code": code, "code_verifier": verifier, "redirect_uri": redirect_uri, "client_id": client_id})


func refresh(refresh_token: String) -> Dictionary:
	return await _token({"grant_type": "refresh_token", "refresh_token": refresh_token, "client_id": client_id})


## value: { access_token, refresh_token, id_token, expires_at (unix seconds) }
func _token(form: Dictionary) -> Dictionary:
	var res := await _send(HTTPClient.METHOD_POST, issuer + "/oauth2/token", "", form)
	if res.status == 0:
		return Result.failure("network", "Couldn't reach Gamavas.")
	var data: Dictionary = res.data
	if res.status < 200 or res.status >= 300:
		return Result.failure(str(data.get("error", "token_%d" % res.status)), str(data.get("error_description", "")))
	var expires_in = data.get("expires_in", 3600)
	return Result.success({
		"access_token": data.get("access_token"),
		"refresh_token": data.get("refresh_token"),
		"id_token": data.get("id_token"),
		"expires_at": Time.get_unix_time_from_system() + float(expires_in if expires_in != null else 3600),
	})


## Checks an ID token is for this game and this sign-in (it came straight from Gamavas over TLS).
## Returns "" when it's fine, or what's wrong.
func check_id_token(id_token, nonce: String) -> String:
	var parts := str(id_token if id_token != null else "").split(".")
	if parts.size() < 2:
		return "Missing ID token"
	var claims = JSON.parse_string(Pkce.from_base64_url(parts[1]).get_string_from_utf8())
	if not (claims is Dictionary):
		return "Unreadable ID token"
	if str(claims.get("iss", "")) != issuer:
		return "Wrong token issuer"
	var aud = claims.get("aud")
	if not ((aud is String and aud == client_id) or (aud is Array and aud.has(client_id))):
		return "Token is for another game"
	if str(claims.get("nonce", "")) != nonce:
		return "Token is for another sign-in"
	return ""


func user_info(access_token: String) -> Dictionary:
	var res := await _send(HTTPClient.METHOD_GET, issuer + "/oauth2/userinfo", access_token)
	var failed := _failed(res)
	if not failed.is_empty():
		return failed
	return Result.success(Result.player_from(res.data))


func progress(access_token: String) -> Dictionary:
	var r := await _api(HTTPClient.METHOD_GET, "/me", access_token)
	if not r.ok:
		return r
	return Result.success(Result.progress_from(r.value))


func achievements(access_token: String) -> Dictionary:
	var r := await _api(HTTPClient.METHOD_GET, "/achievements", access_token)
	if not r.ok:
		return r
	return Result.success(Result.achievements_from(r.value.get("achievements", [])))


func unlock(access_token: String, key: String) -> Dictionary:
	var r := await _api(HTTPClient.METHOD_POST, "/achievements/" + key.uri_encode() + "/unlock", access_token)
	if not r.ok:
		return r
	return Result.success(Result.unlock_from(r.value))


## Whether the player owns the game (bought it, or it's free). In test mode, test purchases only.
func owns(access_token: String) -> Dictionary:
	var r := await _api(HTTPClient.METHOD_GET, "/entitlement?mode=test" if test else "/entitlement", access_token)
	if not r.ok:
		return r
	return Result.success(bool(r.value.get("owned", false)))


## The game's items, with what the player holds. In test mode, the test inventory.
func items(access_token: String) -> Dictionary:
	var r := await _api(HTTPClient.METHOD_GET, "/items?mode=test" if test else "/items", access_token)
	if not r.ok:
		return r
	return Result.success(Result.items_from(r.value.get("items", [])))


## Uses up some of a consumable the player holds. value: how many are left.
func consume(access_token: String, key: String, quantity: int) -> Dictionary:
	var path := "/items/" + key.uri_encode() + "/consume" + ("?mode=test" if test else "")
	var r := await _api(HTTPClient.METHOD_POST, path, access_token, {"quantity": quantity})
	if not r.ok:
		return r
	return Result.success(int(r.value.get("quantity", 0)))


## Play time for the developer's analytics. value: the session ID to send next time.
func beat(access_token: String, session_id) -> Dictionary:
	var r := await _api(HTTPClient.METHOD_POST, "/sessions/beat", access_token, {"sessionId": session_id})
	if not r.ok:
		return r
	return Result.success(r.value.get("sessionId"))


func revoke(refresh_token: String) -> void:
	await _send(HTTPClient.METHOD_POST, issuer + "/oauth2/revoke", "", {"client_id": client_id, "token": refresh_token, "token_type_hint": "refresh_token"})


func _api(method: int, path: String, access_token: String, json = null) -> Dictionary:
	var res := await _send(method, api_base + path, access_token, {}, json)
	var failed := _failed(res)
	return failed if not failed.is_empty() else Result.success(res.data)


func _failed(res: Dictionary) -> Dictionary:
	if res.status == 0:
		return Result.failure("network", "Couldn't reach Gamavas.")
	if res.status >= 200 and res.status < 300:
		return {}
	return Result.failure(API_ERRORS.get(res.status, "api_%d" % res.status), str(res.data.get("error", "")))


## { status, data (the JSON body as a Dictionary, or {}) }
func _send(method: int, url: String, access_token: String = "", form: Dictionary = {}, json = null) -> Dictionary:
	var headers := PackedStringArray(["Accept: application/json"])
	var body := ""
	if access_token != "":
		headers.append("Authorization: Bearer " + access_token)
	if not form.is_empty():
		headers.append("Content-Type: application/x-www-form-urlencoded")
		body = Urls.form(form)
	elif json != null:
		headers.append("Content-Type: application/json")
		body = JSON.stringify(json)
	if not transport.is_valid():
		return {"status": 0, "data": {}}
	var res = await transport.call(method, url, headers, body)
	var status := int(res.get("status", 0)) if res is Dictionary else 0
	var text := str(res.get("body", "")) if res is Dictionary else ""
	var parsed = null
	if text != "":
		var json_parser := JSON.new()
		if json_parser.parse(text) == OK:
			parsed = json_parser.data
	return {"status": status, "data": parsed if parsed is Dictionary else {}}
