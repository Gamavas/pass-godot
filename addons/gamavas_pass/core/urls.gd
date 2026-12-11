extends RefCounted
## Gamavas addresses and URL encoding.

const DEFAULT_ISSUER := "https://gamavas.fun/api/auth"


## Gamavas's site, from the issuer: …/api/auth → the site.
static func site(issuer: String) -> String:
	var trimmed := issuer.rstrip("/")
	if trimmed.ends_with("/api/auth"):
		trimmed = trimmed.substr(0, trimmed.length() - "/api/auth".length())
	return trimmed


## The Gamavas Passport API next to the issuer: …/api/auth → …/api/pass/v1.
static func api_base(issuer: String) -> String:
	return site(issuer) + "/api/pass/v1"


## "a=1&b=two%20words", in the order given.
static func form(values: Dictionary) -> String:
	var parts := PackedStringArray()
	for key in values:
		parts.append(str(key).uri_encode() + "=" + str(values[key]).uri_encode())
	return "&".join(parts)


static func authorize(issuer: String, client_id: String, redirect_uri: String, scopes: Array, state: String, nonce: String, code_challenge: String) -> String:
	return issuer.rstrip("/") + "/oauth2/authorize?" + form({
		"response_type": "code",
		"client_id": client_id,
		"redirect_uri": redirect_uri,
		"scope": " ".join(PackedStringArray(scopes)),
		"state": state,
		"nonce": nonce,
		"code_challenge": code_challenge,
		"code_challenge_method": "S256",
	})


## A query string ("a=1&b=x+y", with or without "?") as a Dictionary. The first value of a key wins.
static func parse_query(query: String) -> Dictionary:
	var out := {}
	var text := query.trim_prefix("?")
	var fragment := text.find("#")
	if fragment >= 0:
		text = text.substr(0, fragment)
	for pair in text.split("&", false):
		var eq := pair.find("=")
		var key := _decode(pair if eq < 0 else pair.substr(0, eq))
		if not out.has(key):
			out[key] = "" if eq < 0 else _decode(pair.substr(eq + 1))
	return out


static func _decode(value: String) -> String:
	return value.replace("+", " ").uri_decode()
