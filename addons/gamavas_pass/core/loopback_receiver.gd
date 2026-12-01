extends RefCounted
## Catches the sign-in's return on this computer (RFC 8252 loopback redirect): listens on
## 127.0.0.1 at a free port, which Gamavas accepts for an app that registered http://127.0.0.1/.
## Only this machine can reach it. Checked once a frame, so the game keeps running.

const Result := preload("result.gd")
const Urls := preload("urls.gd")

const MAX_REQUEST := 16384
const READ_TIMEOUT_MS := 5000

var redirect_uri := ""
var _tree: SceneTree
var _path: String
var _server := TCPServer.new()
var _cancelled := false


func _init(tree: SceneTree, path: String = "/") -> void:
	_tree = tree
	if not path.begins_with("/"):
		path = "/" + path
	if not path.ends_with("/"):
		path += "/"
	_path = path


## Starts listening. Returns OK, or why it couldn't.
func start() -> Error:
	var err := _server.listen(0, "127.0.0.1")
	if err != OK:
		return err
	redirect_uri = "http://127.0.0.1:%d%s" % [_server.get_local_port(), _path]
	return OK


## Ends a wait early (e.g. the player pressed Back in the game). It returns "cancelled".
func cancel() -> void:
	_cancelled = true


func stop() -> void:
	_server.stop()


## Waits for the browser to come back with this sign-in's `state`; value: the code. Requests with
## another state (or none) get an error page and are ignored.
func wait_for_code(state: String, timeout_seconds: float) -> Dictionary:
	var deadline := Time.get_ticks_msec() + int(timeout_seconds * 1000.0)
	var peers: Array = []
	while true:
		if _cancelled:
			_close_all(peers)
			return Result.failure("cancelled", "The sign-in was cancelled.")
		if Time.get_ticks_msec() > deadline:
			_close_all(peers)
			return Result.failure("timeout", "The sign-in wasn't finished in time.")
		while _server.is_connection_available():
			peers.append({"peer": _server.take_connection(), "data": PackedByteArray(), "since": Time.get_ticks_msec()})
		for entry in peers.duplicate():
			var peer: StreamPeerTCP = entry["peer"]
			peer.poll()
			if peer.get_status() != StreamPeerTCP.STATUS_CONNECTED:
				peers.erase(entry)
				continue
			var available := peer.get_available_bytes()
			if available > 0:
				var got: Array = peer.get_data(available)
				if got[0] == OK:
					entry["data"] = entry["data"] + got[1]
			var data: PackedByteArray = entry["data"]
			var text := data.get_string_from_utf8()
			if text.find("\r\n\r\n") < 0 and data.size() < MAX_REQUEST:
				if Time.get_ticks_msec() - int(entry["since"]) > READ_TIMEOUT_MS:
					peer.disconnect_from_host()
					peers.erase(entry)
				continue
			peers.erase(entry)
			var result = _handle(peer, text, state)
			if result != null:
				_close_all(peers)
				return result
		await _tree.process_frame
	return Result.failure("timeout")


## The result for a request to the redirect, or null to keep waiting.
func _handle(peer: StreamPeerTCP, request: String, state: String) -> Variant:
	var line := request.get_slice("\r\n", 0)
	var target := line.get_slice(" ", 1)
	var mark := target.find("?")
	var query := Urls.parse_query(target.substr(mark + 1)) if mark >= 0 else {}
	if str(query.get("state", "")) != state:
		_respond(peer, 400, "This sign-in link isn't for this game. Go back to the game and try again.")
		return null
	var error = query.get("error")
	_respond(peer, 200, "You're signed in. You can close this window and go back to the game." if error == null
		else "Sign-in was cancelled. You can close this window and go back to the game.")
	if error != null:
		return Result.failure(str(error), str(query.get("error_description", "")))
	var code := str(query.get("code", ""))
	if code == "":
		return Result.failure("no_code")
	return Result.success(code)


func _respond(peer: StreamPeerTCP, status: int, message: String) -> void:
	var html := "<!doctype html><meta charset=utf-8><meta name=viewport content=\"width=device-width,initial-scale=1\"><title>Gamavas</title>" \
		+ "<body style=\"font:16px system-ui;background:#dfdff0;display:grid;place-items:center;min-height:100vh;margin:0\">" \
		+ "<p style=\"max-width:360px;text-align:center\">" + message.xml_escape() + "</p>"
	var body := html.to_utf8_buffer()
	var head := "HTTP/1.1 %d %s\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: %d\r\nConnection: close\r\nCache-Control: no-store\r\n\r\n" \
		% [status, "OK" if status == 200 else "Bad Request", body.size()]
	peer.put_data(head.to_utf8_buffer() + body)
	peer.disconnect_from_host()


func _close_all(peers: Array) -> void:
	for entry in peers:
		(entry["peer"] as StreamPeerTCP).disconnect_from_host()
	peers.clear()
