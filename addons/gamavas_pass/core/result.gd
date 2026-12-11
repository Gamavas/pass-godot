extends RefCounted
## Every Gamavas Passport call returns a result Dictionary instead of throwing:
##   { ok = true,  value = <the answer>, error = "",     message = "" }
##   { ok = false, value = null,         error = "code", message = "what happened" }
## Error codes: signed_out, cancelled, timeout, network, browser, forbidden, conflict, rate_limited, unsupported,
## or one from Gamavas's sign-in (access_denied, …).


static func success(value = null) -> Dictionary:
	return {"ok": true, "value": value, "error": "", "message": ""}


static func failure(code: String, message: String = "") -> Dictionary:
	return {"ok": false, "value": null, "error": code, "message": message}


## The player as every Gamavas SDK shows it, from OpenID userinfo (or an already-shaped player).
static func player_from(info) -> Variant:
	if not (info is Dictionary) or info.is_empty():
		return null
	return {
		"id": _text(info.get("sub", info.get("id"))),
		"handle": _text(info.get("preferred_username", info.get("handle"))),
		"displayName": _text(info.get("name", info.get("displayName"))),
		"avatarUrl": _text(info.get("picture", info.get("avatarUrl"))),
		"email": _text(info.get("email")),
	}


## JSON numbers arrive as floats: whole-number fields become ints.
static func with_ints(data, keys: Array) -> Variant:
	if not (data is Dictionary):
		return data
	for key in keys:
		if data.get(key) is float:
			data[key] = int(data[key])
	return data


static func progress_from(data) -> Variant:
	return with_ints(data, ["xp", "level", "toNextLevel"])


static func achievements_from(list) -> Array:
	var out: Array = []
	if list is Array:
		for item in list:
			out.append(with_ints(item, ["xp"]))
	return out


## Items: Array of { key, name, description, iconUrl, priceGams, kind, onSale, quantity, owned }.
static func items_from(list) -> Array:
	var out: Array = []
	if list is Array:
		for item in list:
			out.append(with_ints(item, ["priceGams", "quantity"]))
	return out


## How many of `key` the player holds in an items list (0 if none).
static func quantity_of(list, key: String) -> int:
	if list is Array:
		for item in list:
			if item is Dictionary and item.get("key") == key:
				return int(item.get("quantity", 0))
	return 0


static func unlock_from(data) -> Variant:
	return with_ints(data, ["xpAwarded"])


static func _text(value) -> Variant:
	if value == null:
		return null
	var s := str(value)
	return null if s == "" else s
