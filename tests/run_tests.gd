extends SceneTree
## Tests for the Gamavas Passport Godot addon, run headless (no window, no network):
##   godot --headless --path sdks/godot --script res://tests/run_tests.gd
## Exits with 1 if anything fails.

const Result := preload("res://addons/gamavas_pass/core/result.gd")
const Urls := preload("res://addons/gamavas_pass/core/urls.gd")
const Pkce := preload("res://addons/gamavas_pass/core/pkce.gd")
const PassApi := preload("res://addons/gamavas_pass/core/pass_api.gd")
const PassClient := preload("res://addons/gamavas_pass/core/pass_client.gd")
const LoopbackReceiver := preload("res://addons/gamavas_pass/core/loopback_receiver.gd")
const ISSUER := "https://g.example/api/auth"

var _passed := 0
var _failed := 0
## Keeps running coroutines' helpers alive.
var _keep: Array = []


func _initialize() -> void:
	_run()


func _run() -> void:
	await process_frame
	unit_tests()
	await loopback_tests()
	await client_tests()
	await addon_tests()
	print("%d passed, %d failed" % [_passed, _failed])
	quit(0 if _failed == 0 else 1)


func check(name: String, ok: bool, detail: String = "") -> void:
	print(("PASS  " if ok else "FAIL  ") + name + ("  " + detail if detail != "" else ""))
	if ok:
		_passed += 1
	else:
		_failed += 1


## Runs a coroutine without waiting for it; wait() gives its result later.
class Later:
	signal finished
	var done := false
	var value = null

	func run(job: Callable) -> void:
		value = await job.call()
		done = true
		finished.emit()

	func wait() -> Variant:
		if not done:
			await finished
		return value


func later(job: Callable) -> Later:
	var l := Later.new()
	_keep.append(l)
	l.run(job)
	return l


func frames(n: int) -> void:
	for i in n:
		await process_frame


## A plain HTTP GET to the loopback, as a browser would make it. { status, body }
func http_get(url: String) -> Dictionary:
	var rest := url.trim_prefix("http://")
	var slash := rest.find("/")
	var port := int(rest.substr(0, slash).get_slice(":", 1))
	var peer := StreamPeerTCP.new()
	peer.connect_to_host("127.0.0.1", port)
	var until := Time.get_ticks_msec() + 5000
	while Time.get_ticks_msec() < until:
		peer.poll()
		if peer.get_status() != StreamPeerTCP.STATUS_CONNECTING:
			break
		await process_frame
	peer.put_data(("GET %s HTTP/1.1\r\nHost: 127.0.0.1\r\nConnection: close\r\n\r\n" % rest.substr(slash)).to_utf8_buffer())
	var data := PackedByteArray()
	while Time.get_ticks_msec() < until:
		peer.poll()
		if peer.get_status() != StreamPeerTCP.STATUS_CONNECTED:
			break
		var available := peer.get_available_bytes()
		if available > 0:
			data += peer.get_data(available)[1]
		await process_frame
	var text := data.get_string_from_utf8()
	return {"status": int(text.get_slice(" ", 1)), "body": text}


func unit_tests() -> void:
	check("pkce: matches the RFC 7636 example", Pkce.challenge("dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk") == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
	var token := Pkce.random_token()
	var url_safe := true
	for c in token:
		if not (c in "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"):
			url_safe = false
	check("pkce: random tokens are url-safe and differ", token.length() >= 43 and url_safe and token != Pkce.random_token())
	check("pkce: base64url round trip", Pkce.from_base64_url(Pkce.base64_url("héllo?>".to_utf8_buffer())).get_string_from_utf8() == "héllo?>")

	var auth := Urls.authorize(ISSUER, "c1", "http://127.0.0.1:5000/", ["openid", "progress"], "s", "n", "ch")
	check("urls: authorize asks for PKCE and escapes the redirect",
		auth.begins_with(ISSUER + "/oauth2/authorize?") and "code_challenge_method=S256" in auth
		and "redirect_uri=http%3A%2F%2F127.0.0.1%3A5000%2F" in auth and "scope=openid%20progress" in auth)
	check("urls: API sits next to the issuer", Urls.api_base(ISSUER + "/") == "https://g.example/api/pass/v1" and Urls.site(ISSUER) == "https://g.example")
	var q := Urls.parse_query("?state=a%20b&code=x+y&code=ignored&flag#frag")
	check("urls: reads a query", q.get("state") == "a b" and q.get("code") == "x y" and q.get("flag") == "")

	var p = Result.player_from({"sub": "u1", "preferred_username": "ace", "name": "", "picture": "https://x/a.png"})
	check("shapes: the player as every SDK shows it", p.id == "u1" and p.handle == "ace" and p.displayName == null and p.avatarUrl == "https://x/a.png" and p.email == null)
	var progress = Result.progress_from({"xp": 30.0, "level": 1.0, "title": "Rookie", "toNextLevel": 20.0})
	check("shapes: whole numbers are ints", progress.xp is int and progress.xp == 30 and progress.level is int)


func loopback_tests() -> void:
	var receiver = LoopbackReceiver.new(self)
	check("loopback: listens on 127.0.0.1 with a port", receiver.start() == OK and receiver.redirect_uri.begins_with("http://127.0.0.1:") and receiver.redirect_uri.ends_with("/"))
	var waiting := later(func(): return await receiver.wait_for_code("good", 10.0))
	var wrong := await http_get(receiver.redirect_uri + "?state=other&code=evil")
	check("loopback: another sign-in's state is turned away", wrong.status == 400 and not waiting.done)
	var right := await http_get(receiver.redirect_uri + "?state=good&code=abc123")
	var got: Dictionary = await waiting.wait()
	check("loopback: returns the code and tells the player to go back", got.ok and got.value == "abc123" and right.status == 200 and "close this window" in right.body)
	receiver.stop()

	receiver = LoopbackReceiver.new(self)
	receiver.start()
	waiting = later(func(): return await receiver.wait_for_code("s", 10.0))
	await http_get(receiver.redirect_uri + "?state=s&error=access_denied&error_description=No")
	got = await waiting.wait()
	check("loopback: a declined sign-in is reported", not got.ok and got.error == "access_denied")
	receiver.stop()

	receiver = LoopbackReceiver.new(self)
	receiver.start()
	got = await receiver.wait_for_code("s", 0.3)
	check("loopback: gives up after the timeout", not got.ok and got.error == "timeout")
	waiting = later(func(): return await receiver.wait_for_code("s", 10.0))
	await frames(3)
	receiver.cancel()
	got = await waiting.wait()
	check("loopback: the game can cancel", not got.ok and got.error == "cancelled")
	receiver.stop()

	receiver = LoopbackReceiver.new(self, "game/cb")
	receiver.start()
	check("loopback: uses the path it's given", receiver.redirect_uri.ends_with("/game/cb/"))
	receiver.stop()


## A fake Gamavas: answers token, userinfo and API calls, and records what was asked.
class FakeGamavas:
	var calls: Array = []
	var refresh_count := 0
	var disconnected := false
	var nonce := "n1"
	var entitlement_checks := 0
	## The game counts as owned after this many entitlement checks.
	var owned_after := 1000000
	var item_checks := 0
	## Potions held; the sword counts as bought after this many item checks.
	var potions := 3
	var sword_after := 1000000
	var last_body := ""

	func id_token(for_nonce: String) -> String:
		var claims := JSON.stringify({"iss": "https://g.example/api/auth", "aud": "c1", "nonce": for_nonce})
		return "x." + Pkce.base64_url(claims.to_utf8_buffer()) + ".y"

	func handle(method: int, url: String, headers: PackedStringArray, body: String) -> Dictionary:
		var path := url.get_slice("?", 0)
		calls.append(("POST " if method == HTTPClient.METHOD_POST else "GET ") + path.trim_prefix("https://g.example") + ("?" + url.get_slice("?", 1) if "?" in url else ""))
		if path.ends_with("/oauth2/token"):
			if "grant_type=refresh_token" in body:
				refresh_count += 1
				if disconnected:
					return {"status": 400, "body": "{\"error\":\"invalid_grant\"}"}
				return {"status": 200, "body": JSON.stringify({"access_token": "at%d" % refresh_count, "refresh_token": "rt%d" % refresh_count, "expires_in": 3600})}
			return {"status": 200, "body": JSON.stringify({"access_token": "at0", "refresh_token": "rt0", "expires_in": 1, "id_token": id_token(nonce)})}
		if path.ends_with("/oauth2/userinfo"):
			return {"status": 200, "body": "{\"sub\":\"u1\",\"preferred_username\":\"ace\",\"name\":\"Ace\",\"picture\":\"https://x/a.png\"}"}
		if path.ends_with("/achievements/boss/unlock"):
			return {"status": 403, "body": "{\"error\":\"Only your server can unlock this achievement.\"}"}
		if path.ends_with("/unlock"):
			return {"status": 200, "body": "{\"newlyUnlocked\":true,\"xpAwarded\":20,\"achievement\":{\"key\":\"win\",\"name\":\"Win\",\"iconUrl\":null}}"}
		if path.ends_with("/achievements"):
			return {"status": 200, "body": "{\"achievements\":[{\"key\":\"win\",\"name\":\"Win\",\"xp\":20,\"unlocked\":true}]}"}
		if path.ends_with("/me"):
			return {"status": 200, "body": "{\"id\":\"u1\",\"xp\":30,\"level\":1,\"title\":\"Rookie\",\"toNextLevel\":20}"}
		if path.ends_with("/sessions/beat"):
			return {"status": 200, "body": "{\"sessionId\":\"s1\"}"}
		if path.ends_with("/items/potion/consume"):
			last_body = body
			var n := int(JSON.parse_string(body).get("quantity", 1))
			if n > potions:
				return {"status": 409, "body": "{\"error\":\"The player doesn't have that many.\"}"}
			potions -= n
			return {"status": 200, "body": JSON.stringify({"key": "potion", "quantity": potions})}
		if path.ends_with("/items"):
			item_checks += 1
			var sword := 1 if item_checks > sword_after else 0
			return {"status": 200, "body": JSON.stringify({"livemode": true, "items": [
				{"key": "gold-sword", "name": "Gold sword", "description": "", "iconUrl": null, "priceGams": 500, "kind": "permanent", "onSale": true, "quantity": sword, "owned": sword > 0},
				{"key": "potion", "name": "Potion", "description": "Heals", "iconUrl": null, "priceGams": 50, "kind": "consumable", "onSale": true, "quantity": potions, "owned": potions > 0},
			]})}
		if path.ends_with("/entitlement"):
			entitlement_checks += 1
			return {"status": 200, "body": "{\"owned\":%s,\"free\":false,\"priceCents\":499}" % ("true" if entitlement_checks > owned_after else "false")}
		if path.ends_with("/oauth2/revoke"):
			return {"status": 200, "body": "{}"}
		return {"status": 404, "body": "{}"}


func new_client(fake: FakeGamavas, store = null, open_browser: Callable = Callable(), test: bool = false):
	# A Callable doesn't keep its object alive: hold the fake for the whole run.
	_keep.append(fake)
	var api = PassApi.new("c1", ISSUER, fake.handle, test)
	var browser := open_browser
	if not browser.is_valid():
		browser = func(_url): return true
	return PassClient.new(api, store if store != null else PassClient.MemoryStore.new(), browser, self)


## A browser that remembers the last address it was asked to open.
func remembering_browser(opened: Dictionary) -> Callable:
	return func(url):
		opened.url = url
		return true


func client_tests() -> void:
	var fake := FakeGamavas.new()
	var store = PassClient.MemoryStore.new()
	var client = new_client(fake, store)
	var changed := {"player": null}
	client.player_changed.connect(func(p): changed.player = p)

	var r: Dictionary = await client.finish("code", "verifier", "http://127.0.0.1:1/", "n1")
	check("client: sign-in gets the player", r.ok and r.value.id == "u1" and r.value.handle == "ace" and r.value.email == null and changed.player == r.value)
	check("client: remembers the player for next time", new_client(fake, store).player.handle == "ace")
	r = await client.finish("code", "v", "http://127.0.0.1:1/", "other-nonce")
	check("client: an ID token for another sign-in is refused", not r.ok and r.error == "bad_id_token", r.message)

	r = await client.unlock("win")
	check("client: an expired token is refreshed before calling", fake.refresh_count == 1 and r.ok and r.value.newlyUnlocked and r.value.xpAwarded == 20 and r.value.xpAwarded is int)
	r = await client.achievements()
	check("client: achievements", r.ok and r.value.size() == 1 and r.value[0].unlocked and r.value[0].xp == 20)
	r = await client.progress()
	check("client: progress", r.ok and r.value.xp == 30 and r.value.title == "Rookie")
	r = await client.unlock("boss")
	check("client: API errors keep Gamavas's message", not r.ok and r.error == "forbidden" and "server" in r.message)
	await client.beat()
	check("client: heartbeat", fake.calls.has("POST /api/pass/v1/sessions/beat"))

	# Disconnected in Gamavas settings: refreshing fails, so the player is signed out.
	var fake2 := FakeGamavas.new()
	var client2 = new_client(fake2)
	await client2.finish("code", "v", "http://127.0.0.1:1/", "n1")
	fake2.disconnected = true
	r = await client2.unlock("win")
	check("client: disconnected game is signed out", not r.ok and r.error == "signed_out")
	check("client: and forgets the player", client2.player == null)

	r = await client.access_token()
	check("client: the access token for your server is the current one", r.ok and r.value == "at1")
	await client.sign_out()
	r = await client.access_token()
	check("client: no access token once signed out", not r.ok and r.error == "signed_out")
	check("client: sign out revokes and forgets", client.player == null and store.read("player:c1") == "" and fake.calls.has("POST /api/auth/oauth2/revoke"))

	# Buying on desktop: the checkout opens in the browser, then it asks until the game is owned.
	var fake4 := FakeGamavas.new()
	fake4.owned_after = 2
	var opened := {"url": ""}
	var client4 = new_client(fake4, null, remembering_browser(opened))
	await client4.finish("code", "v", "http://127.0.0.1:1/", "n1")
	client4.purchase_poll = 0.05
	r = await client4.owns()
	check("purchase: not owned first", r.ok and r.value == false)
	r = await client4.purchase()
	check("purchase: opens the checkout and returns true once owned", r.ok and r.value == true and opened.url == "https://g.example/pass/checkout?client_id=c1")

	var fake_test := FakeGamavas.new()
	fake_test.owned_after = 1
	var client_test = new_client(fake_test, null, remembering_browser(opened), true)
	await client_test.finish("code", "v", "http://127.0.0.1:1/", "n1")
	client_test.purchase_poll = 0.05
	r = await client_test.purchase()
	check("purchase: test mode opens the test checkout", r.ok and opened.url.ends_with("&mode=test") and fake_test.calls.has("GET /api/pass/v1/entitlement?mode=test"))

	var client5 = new_client(FakeGamavas.new())
	await client5.finish("code", "v", "http://127.0.0.1:1/", "n1")
	client5.purchase_poll = 0.05
	client5.purchase_timeout = 0.3
	r = await client5.purchase()
	check("purchase: false if the player never buys", r.ok and r.value == false)
	client5.purchase_timeout = 300.0
	var buying := later(func(): return await client5.purchase())
	await create_timer(0.15).timeout
	client5.cancel_purchase()
	r = await buying.wait()
	check("purchase: false when the game cancels", r.ok and r.value == false)

	# Items: the inventory, using up consumables, and buying through Gamavas's checkout.
	var fake_items := FakeGamavas.new()
	fake_items.sword_after = 2
	var client_items = new_client(fake_items, null, remembering_browser(opened))
	await client_items.finish("code", "v", "http://127.0.0.1:1/", "n1")
	client_items.purchase_poll = 0.05
	r = await client_items.items()
	check("items: the inventory", r.ok and r.value.size() == 2 and r.value[1].key == "potion" and r.value[1].quantity == 3 and r.value[0].priceGams == 500 and r.value[1].quantity is int)
	r = await client_items.consume("potion", 2)
	check("items: consume returns what's left", r.ok and r.value == 1 and "\"quantity\":2" in fake_items.last_body)
	r = await client_items.consume("potion", 5)
	check("items: using more than they hold is a conflict", not r.ok and r.error == "conflict")
	r = await client_items.buy("gold-sword")
	check("items: buying opens the item checkout and returns true once held", r.ok and r.value == true and opened.url == "https://g.example/pass/checkout?client_id=c1&item=gold-sword&quantity=1")

	# The full desktop flow, with a fake browser that follows the authorize URL to the loopback.
	var fake3 := FakeGamavas.new()
	var seen := {"url": ""}
	var client3 = new_client(fake3, null, func(url):
		seen.url = url
		var query := Urls.parse_query(url.get_slice("?", 1))
		fake3.nonce = query["nonce"]
		later(func():
			await frames(5)
			return await http_get(query["redirect_uri"] + "?state=" + query["state"] + "&code=xyz"))
		return true)
	r = await client3.sign_in(true)
	check("desktop flow: browser opens, the loopback catches the code, the player is signed in", r.ok and r.value.handle == "ace" and "scope=openid%20profile%20offline_access%20progress%20email" in seen.url)

	var client6 = new_client(FakeGamavas.new())
	var signing := later(func(): return await client6.sign_in())
	await frames(3)
	client6.cancel_sign_in()
	r = await signing.wait()
	check("desktop flow: the game can cancel a sign-in", not r.ok and r.error == "cancelled")


## The autoload's own checks (no network), and every script parses.
func addon_tests() -> void:
	for path in ["core/result.gd", "core/urls.gd", "core/pkce.gd", "core/pass_api.gd", "core/loopback_receiver.gd",
			"core/pass_client.gd", "web/web_backend.gd", "gamavas_pass.gd", "sign_in_button.gd", "plugin.gd"]:
		var script = load("res://addons/gamavas_pass/" + path)
		check("addon: %s loads" % path, script is GDScript and script.can_instantiate())

	var node = load("res://addons/gamavas_pass/gamavas_pass.gd").new()
	root.add_child(node)
	var r: Dictionary = await node.sign_in()
	check("addon: asks for init first", not r.ok and r.error == "not_initialized")
	r = await node.access_token()
	check("addon: access_token asks for init first too", not r.ok and r.error == "not_initialized")
	var web_methods = load("res://addons/gamavas_pass/web/web_backend.gd").get_script_method_list().map(func(m): return m.name)
	check("addon: the web backend has access_token", web_methods.has("access_token"))
	node.init("c-test", {"analytics": false})
	check("addon: init picks the desktop client", node._backend != null and node.player == null)
	node.queue_free()
